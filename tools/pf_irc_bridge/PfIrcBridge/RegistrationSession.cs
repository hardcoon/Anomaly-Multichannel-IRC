using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Mail;
using System.Net.Security;
using System.Net.Sockets;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace PfIrcBridge;

// A channel-free IRC connection. No service reply enters the chat/history emitter.
internal sealed class RegistrationSession : IAsyncDisposable
{
    public ConnectionProfile Profile { get; }
    public string ProfileName { get; }
    private readonly RegistrationRules rules;
    private readonly Func<string[], Task> emit;
    private readonly Func<long> clock;
    private readonly Func<string, Task>? testSend;
    private readonly CancellationTokenSource stop = new();
    private readonly SemaphoreSlim gate = new(1, 1), sendGate = new(1, 1);
    private TcpClient? client;
    private StreamWriter? writer;
    private Task? run, ticker;
    private long connectedAt, nickAt, extraWaitUntil, deadline;
    private int lastRemaining = -1, revision;
    private string nick = "", currentNick = "", phase = "nickname", status = "", operation = "", password = "", email = "";
    private string lastReply = "", verificationCode = "";
    private int operationReplies;
    private bool connected, available, submitted, confirmed, remember, nickRejected, disposed;
    public bool Confirmed => confirmed;

    public RegistrationSession(ConnectionProfile profile, string profileName, RegistrationRules rules, Func<string[], Task> emit,
        Func<long>? clock = null, Func<string, Task>? testSend = null)
    {
        Profile = profile; ProfileName = profileName; this.rules = rules; this.emit = emit;
        this.clock = clock ?? (() => Environment.TickCount64); this.testSend = testSend;
        nick = profile.Nick;
    }

    public bool Matches(ConnectionProfile profile, string name) => !disposed && ProfileName == name &&
        Profile.Address.Equals(profile.Address, StringComparison.OrdinalIgnoreCase) && Profile.Port == profile.Port &&
        Profile.UseTls == profile.UseTls && Profile.EncodingName == profile.EncodingName;

    public int Remaining => !connected ? rules.ConnectionDelay : (int)Math.Max(0,
        Math.Ceiling((Math.Max(Math.Max(connectedAt + rules.ConnectionDelay * 1000L,
            nickAt + rules.NicknameDelay * 1000L), extraWaitUntil) - clock()) / 1000.0));

    private async Task PublishAsync()
    {
        if (disposed) return;
        lastRemaining = Remaining;
        await emit(new[] { "REGISTRATION_STATE", "active", ProfileName, phase, nick,
            available ? "true" : "false", connected ? "true" : "false", Remaining.ToString(),
            Math.Max(rules.ConnectionDelay, rules.NicknameDelay).ToString(), email, remember ? "true" : "false", status, (++revision).ToString(), lastReply });
    }

    public async Task SnapshotAsync()
    {
        await gate.WaitAsync();
        try { await PublishAsync(); } finally { gate.Release(); }
    }

    public async Task CheckAsync(string candidate)
    {
        await gate.WaitAsync();
        try
        {
            if (submitted) { status = "reg_already_submitted"; await PublishAsync(); return; }
            if (!ConnectionProfile.IsValidNick(candidate)) { status = "reg_invalid_nickname"; await PublishAsync(); return; }
            if (operation.Length != 0 && deadline > clock()) return;
            nick = candidate; available = false; nickRejected = false; phase = "nickname";
            operationReplies = 0; lastReply = "";
            if (!connected) { status = "reg_connecting"; StartConnection(); }
            else await BeginCheckAsync();
            await PublishAsync();
        }
        finally { gate.Release(); }
    }

    public async Task StepAsync(string step)
    {
        await gate.WaitAsync();
        try
        {
            if (!submitted && operation.Length == 0 && (step == "nickname" || step == "details" && available))
            { phase = step; status = available ? "reg_nickname_available" : ""; await PublishAsync(); }
        }
        finally { gate.Release(); }
    }

    public async Task SubmitAsync(string secret, string address, bool save)
    {
        await gate.WaitAsync();
        try
        {
            if (submitted || operation.Length != 0) return;
            status = "";
            if (!connected || !available) status = "reg_check_required";
            else if (Remaining > 0) status = "reg_wait_required";
            else if (!Profile.UseTls) status = "sasl_tls_required";
            else if (secret.Length == 0 || secret.Length > 256 || secret.Any(c => char.IsWhiteSpace(c) || char.IsControl(c))) status = "reg_password_invalid";
            else
            {
                try { if (address.Any(c => char.IsWhiteSpace(c) || char.IsControl(c)) || new MailAddress(address).Address != address) status = "reg_email_invalid"; }
                catch { status = "reg_email_invalid"; }
            }
            if (status.Length != 0) { await PublishAsync(); return; }
            string command;
            try
            {
                command = rules.Expand(rules.RegisterCommand, nick, secret, address);
                ValidateLine("PRIVMSG " + rules.Service + " :" + command);
            }
            catch { status = "reg_command_invalid"; await PublishAsync(); return; }
            password = secret; email = address; remember = save; submitted = true;
            operationReplies = 0; lastReply = "";
            operation = "register"; phase = "registering"; status = "reg_registering"; deadline = clock() + rules.TimeoutSeconds * 1000L;
            await SendServiceAsync(command);
            DiagnosticLog.Write("registration_tx", "operation=register payload=redacted");
            await PublishAsync();
        }
        finally { gate.Release(); }
    }

    public async Task ConfirmAsync(string input)
    {
        await gate.WaitAsync();
        try
        {
            if (!submitted || confirmed || operation.Length != 0) return;
            string? code;
            try { code = rules.ExtractCode(input, nick); } catch { code = null; }
            if (code == null) { status = "reg_confirmation_invalid"; await PublishAsync(); return; }
            if (!connected) { status = "reg_connecting"; StartConnection(); await PublishAsync(); return; }
            string command;
            try
            {
                command = rules.Expand(rules.ConfirmCommand, nick, code: code);
                ValidateLine("PRIVMSG " + rules.Service + " :" + command);
            }
            catch { status = "reg_confirmation_invalid"; await PublishAsync(); return; }
            verificationCode = code; operationReplies = 0; lastReply = "";
            operation = "confirm"; phase = "verifying"; status = "reg_verifying"; deadline = clock() + rules.TimeoutSeconds * 1000L;
            await SendServiceAsync(command);
            DiagnosticLog.Write("registration_tx", "operation=confirm payload=redacted");
            await PublishAsync();
        }
        finally { gate.Release(); }
    }

    public SaslCredentials Credentials(ConnectionProfile target)
    {
        if (!confirmed || password.Length == 0 || !Profile.Address.Equals(target.Address, StringComparison.OrdinalIgnoreCase) ||
            Profile.Port != target.Port || Profile.UseTls != target.UseTls || !nick.Equals(target.Nick, StringComparison.OrdinalIgnoreCase))
            throw new PermanentIrcException("reg_not_confirmed", "The account registration is not confirmed for this profile.");
        return new SaslCredentials(nick, password, remember);
    }

    private void StartConnection()
    {
        if (run != null && !run.IsCompleted) return;
        if (ticker == null && testSend == null) ticker = TickLoopAsync();
        if (testSend == null) run = RunAsync();
    }

    private async Task BeginCheckAsync()
    {
        operationReplies = 0; lastReply = "";
        operation = "nickname"; status = "reg_checking"; deadline = clock() + rules.TimeoutSeconds * 1000L;
        if (currentNick.Equals(nick, StringComparison.OrdinalIgnoreCase)) await SendServiceAsync(rules.Expand(rules.CheckCommand, nick));
        else await SendAsync("NICK " + nick);
    }

    private Task SendServiceAsync(string body) => SendAsync("PRIVMSG " + rules.Service + " :" + body);
    private void ValidateLine(string line)
    {
        Encoding encoding = Profile.CreateEncoding();
        byte[] bytes = encoding.GetBytes(line);
        if (line.Any(char.IsControl) || bytes.Length > 510 || encoding.GetString(bytes) != line)
            throw new InvalidDataException("Invalid registration line or encoding.");
    }

    private async Task SendAsync(string line)
    {
        ValidateLine(line);
        if (testSend != null) { await testSend(line); return; }
        await sendGate.WaitAsync(stop.Token);
        try
        {
            if (writer == null) throw new IOException("Registration connection is not ready.");
            await writer.WriteLineAsync(line).WaitAsync(TimeSpan.FromSeconds(5), stop.Token);
        }
        finally { sendGate.Release(); }
    }

    private async Task RunAsync()
    {
        try
        {
            client?.Dispose(); client = new TcpClient();
            await client.ConnectAsync(Profile.Address, Profile.Port).WaitAsync(TimeSpan.FromSeconds(15), stop.Token);
            System.IO.Stream stream = client.GetStream();
            if (Profile.UseTls)
            {
                var tls = new SslStream(stream, false);
                await tls.AuthenticateAsClientAsync(Profile.Address).WaitAsync(TimeSpan.FromSeconds(15), stop.Token);
                stream = tls;
            }
            using (stream)
            using (var reader = new StreamReader(stream, Profile.CreateEncoding(), false, 4096, true))
            using (writer = new StreamWriter(stream, Profile.CreateEncoding(), 4096, true) { NewLine = "\r\n", AutoFlush = true })
            {
                currentNick = submitted ? TemporaryNick() : nick;
                await SendAsync("NICK " + currentNick);
                await SendAsync("USER anomaly_irc 0 * :Anomaly IRC registration");
                deadline = clock() + 20000;
                while (!stop.IsCancellationRequested)
                {
                    string? line = await reader.ReadLineAsync().WaitAsync(stop.Token);
                    if (line == null) throw new IOException("Registration connection closed.");
                    if (line.Length > 8192) throw new IOException("Registration line too long.");
                    await ReceiveAsync(line);
                }
            }
        }
        catch (OperationCanceledException) when (stop.IsCancellationRequested) { }
        catch (Exception error)
        {
            if (stop.IsCancellationRequested) return;
            DiagnosticLog.Write("registration_connection_failed", error.GetType().Name);
            await gate.WaitAsync();
            try
            {
                connected = false; available = false; operation = ""; status = "reg_connection_failed";
                phase = confirmed ? "confirmed" : submitted ? "confirmation" : "nickname";
                await PublishAsync();
            }
            finally { gate.Release(); }
        }
        finally { writer = null; }
    }

    internal async Task ReceiveAsync(string line)
    {
        if (!IrcMessage.TryParse(line, out IrcMessage? message) || message == null) return;
        await gate.WaitAsync();
        try
        {
            if (message.Command == "PING" && message.Parameters.Count > 0) { await SendAsync("PONG :" + message.Parameters[^1]); return; }
            if (message.Command == "001")
            {
                connected = true; connectedAt = nickAt = clock(); currentNick = message.Parameters[0];
                if (submitted) { phase = confirmed ? "confirmed" : "confirmation"; status = "reg_email_sent"; operation = ""; }
                else if (!nickRejected) await BeginCheckAsync();
                await PublishAsync(); return;
            }
            if (message.Command is "433" or "432" or "437")
            {
                available = false; nickRejected = true; operation = ""; status = message.Command == "432" ? "reg_invalid_nickname" : "reg_nickname_in_use";
                if (!connected) { currentNick = TemporaryNick(); await SendAsync("NICK " + currentNick); }
                await PublishAsync(); return;
            }
            if (message.Command == "NICK" && message.Parameters.Count > 0 && message.Nick.Equals(currentNick, StringComparison.OrdinalIgnoreCase))
            {
                currentNick = message.Parameters[^1]; nickAt = clock();
                if (!submitted && currentNick.Equals(nick, StringComparison.OrdinalIgnoreCase) && operation == "nickname")
                    await SendServiceAsync(rules.Expand(rules.CheckCommand, nick));
                else if (!submitted) { available = false; operation = ""; status = "reg_nickname_changed"; }
                await PublishAsync(); return;
            }
            if (message.Command is not ("NOTICE" or "PRIVMSG") || message.Parameters.Count < 2) return;
            if (!rules.IsService(message))
            {
                if (message.Nick.Equals(rules.Service, StringComparison.OrdinalIgnoreCase))
                    DiagnosticLog.Write("registration_rx_ignored", "reason=sender_mask");
                return;
            }
            if (!message.Parameters[0].Equals(currentNick, StringComparison.OrdinalIgnoreCase))
            { DiagnosticLog.Write("registration_rx_ignored", "reason=recipient"); return; }
            string text = message.Parameters[^1];
            if (operation.Length != 0) { operationReplies++; lastReply = DisplayReply(text); }
            bool Match(string key) => rules.Reply(key, text, nick, out _);
            string previousOperation = operation;
            bool confirmationReply = submitted && !confirmed && (operation == "confirm" || phase == "confirmation");
            if (confirmationReply && (Match("confirmed") || Match("already_confirmed")))
            {
                bool already = !Match("confirmed");
                confirmed = true; operation = ""; phase = "confirmed";
                status = already ? "reg_already_confirmed" : "reg_confirmed";
            }
            else if (confirmationReply && Match("account_not_found"))
            { operation = ""; phase = "confirmation"; status = "reg_account_not_found"; }
            else if (confirmationReply && Match("invalid_confirmation"))
            { operation = ""; phase = "confirmation"; status = "reg_confirmation_rejected"; }
            else if (operation == "nickname")
            {
                if (Match("nickname_available")) { available = true; operation = ""; status = "reg_nickname_available"; }
                else if (Match("nickname_registered")) { available = false; operation = ""; status = "reg_nickname_registered"; }
            }
            else if (operation == "register")
            {
                if (Match("email_sent")) { operation = ""; phase = "confirmation"; status = "reg_email_sent"; }
                else if (rules.Reply("wait_min_connection", text, nick, out int age))
                { extraWaitUntil = Math.Max(extraWaitUntil, connectedAt + Math.Clamp(age, 1, 3600) * 1000L); ResetRejected("reg_wait_required"); }
                else if (rules.Reply("wait_retry", text, nick, out int retry))
                { extraWaitUntil = clock() + Math.Clamp(retry, 1, 3600) * 1000L; ResetRejected("reg_wait_required"); }
                else if (Match("invalid_email")) ResetRejected("reg_email_invalid");
                else if (Match("invalid_password")) ResetRejected("reg_password_invalid");
                else if (Match("registration_denied")) ResetRejected("reg_registration_denied");
            }
            DiagnosticLog.Write("registration_rx", $"operation={previousOperation} command={message.Command} recognized={operation != previousOperation} chars={text.Length}");
            await PublishAsync();
        }
        finally { gate.Release(); }
    }

    private void ResetRejected(string code)
    { submitted = false; password = ""; email = ""; operation = ""; phase = "details"; status = code; }
    private string DisplayReply(string text)
    {
        text = RegistrationRules.NormalizeReply(text);
        foreach (string secret in new[] { password, email, verificationCode })
            if (secret.Length != 0) text = text.Replace(secret, "[redacted]", StringComparison.OrdinalIgnoreCase);
        text = Regex.Replace(text, @"[^\s@]+@[^\s@]+", "[email]");
        text = text.Replace('%', '#').Trim();
        return text.Length > 100 ? text[..100] + "..." : text;
    }
    private static string TemporaryNick() => "IRCReg_" + Guid.NewGuid().ToString("N")[..10];

    internal async Task TickAsync()
    {
        await gate.WaitAsync();
        try
        {
            if (deadline > 0 && clock() >= deadline && (operation.Length > 0 || !connected && run?.IsCompleted == false))
            {
                string previous = operation; operation = ""; deadline = 0;
                if (!connected) client?.Dispose();
                phase = submitted ? "confirmation" : phase == "details" ? "details" : "nickname";
                status = operationReplies > 0 ? "reg_reply_unrecognized" : previous == "register" ? "reg_registration_unknown" : "reg_reply_timeout";
                DiagnosticLog.Write("registration_timeout", $"operation={previous} replies={operationReplies} recognized=false");
                await PublishAsync();
            }
            else if (connected && !submitted && Remaining != lastRemaining) await PublishAsync();
        }
        finally { gate.Release(); }
    }

    private async Task TickLoopAsync()
    {
        try { while (!stop.IsCancellationRequested) { await Task.Delay(250, stop.Token); await TickAsync(); } }
        catch (OperationCanceledException) { }
    }

    public async ValueTask DisposeAsync()
    {
        if (disposed) return;
        disposed = true;
        if (connected && writer != null) { try { await SendAsync("QUIT :Registration client closed"); } catch { } }
        stop.Cancel(); client?.Dispose();
        try { if (run != null) await run; if (ticker != null) await ticker; } catch (OperationCanceledException) { }
        password = ""; email = ""; verificationCode = ""; lastReply = "";
    }
}
