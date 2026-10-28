using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Diagnostics;
using System.IO.Pipes;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace PfIrcBridge.Tests;

internal static class AuthenticationTests
{
    private static int checks;
    private static void Check(bool value, string reason)
    {
        if (!value) throw new Exception(reason);
        checks++;
    }
    private static IrcMessage Parse(string line)
    {
        if (!IrcMessage.TryParse(line, out var message) || message == null) throw new Exception("Bad test message.");
        return message;
    }
    private static async Task Reject(Func<Task> operation, string code)
    {
        try { await operation(); throw new Exception("Expected rejection: " + code); }
        catch (PermanentIrcException error) { Check(error.Code == code, "Wrong authentication failure."); }
    }

    public static async Task Main(string[] args)
    {
        string root = Path.GetFullPath(args[0]);
        Directory.CreateDirectory(root);
        string secret = "Example % pass \u041f\u0430\u0440\u043e\u043b\u044c \U0001F600";
        var credentials = new SaslCredentials("Tester", secret, true);
        Check(!credentials.ToString().Contains(secret), "Printable credentials exposed a password.");
        Check(SaslCredentials.IsValidPassword(new string('a', 512)), "512-byte boundary rejected.");
        Check(!SaslCredentials.IsValidPassword(new string('a', 513)), "Oversize password accepted.");
        Check(!SaslCredentials.IsValidPassword("a\r\nJOIN #other"), "Control injection accepted.");
        Check(!SaslCredentials.IsValidPassword("a\0b"), "NUL password accepted.");
        Check(SaslCredentials.IsValidPassword(new string('\u042f', 256)), "UTF8 boundary rejected.");
        Check(!SaslCredentials.IsValidPassword(new string('\u042f', 257)), "UTF8 byte limit missing.");

        var output = new List<string>();
        int accepted = 0;
        var auth = new SaslAuthenticator(credentials, (line, _) => { output.Add(line); return Task.CompletedTask; },
            () => { accepted++; return Task.CompletedTask; });
        async Task Receive(string line) => await auth.HandleAsync(Parse(line), CancellationToken.None);
        await Receive(":test CAP * LS * :message-tags away-notify");
        Check(output.Count == 0, "Multiline LS handled prematurely.");
        await Receive(":test CAP * LS :sasl=EXTERNAL,PLAIN");
        Check(output.SequenceEqual(new[] { "CAP REQ :sasl away-notify" }), "Wrong capability negotiation.");
        await Receive(":test CAP Tester ACK :sasl away-notify");
        Check(output.Last() == "AUTHENTICATE PLAIN", "PLAIN negotiation missing.");
        Check(!output.Contains("CAP END"), "Registration released before authentication.");
        await Receive("AUTHENTICATE +");
        string payload = string.Concat(output.Where(x => x.StartsWith("AUTHENTICATE ") && x != "AUTHENTICATE PLAIN")
            .Select(x => x.Substring(13)).Where(x => x != "+"));
        Check(Encoding.UTF8.GetString(Convert.FromBase64String(payload)) == "\0Tester\0" + secret,
            "UTF8 SASL payload was altered.");
        Check(accepted == 0 && !auth.Complete, "Account accepted without server success.");
        await Receive(":test 903 Tester :SASL authentication successful");
        Check(accepted == 1 && auth.Complete && output.Last() == "CAP END", "Success did not finish CAP.");
        await Receive(":test 903 Tester :duplicate");
        Check(accepted == 1, "Duplicate result repeated credential persistence.");
        Check(!output.Any(x => x.StartsWith("PRIVMSG")), "Credentials entered the chat message path.");

        foreach (string caps in new[] { "away-notify", "sasl=EXTERNAL" })
        {
            var unsupported = new SaslAuthenticator(credentials, (_, _) => Task.CompletedTask, () => Task.CompletedTask);
            await Reject(() => unsupported.HandleAsync(Parse(":test CAP * LS :" + caps), CancellationToken.None), "sasl_unavailable");
        }
        var missingValue = new SaslAuthenticator(credentials, (_, _) => Task.CompletedTask, () => Task.CompletedTask);
        await missingValue.HandleAsync(Parse(":test CAP * LS :sasl"), CancellationToken.None);
        await Reject(() => missingValue.HandleAsync(Parse(":test CAP Tester NAK :sasl"), CancellationToken.None), "sasl_unavailable");
        foreach (string numeric in new[] { "902", "904", "905", "906", "907", "001", "903" })
        {
            var failed = new SaslAuthenticator(credentials, (_, _) => Task.CompletedTask, () => Task.CompletedTask);
            await Reject(() => failed.HandleAsync(Parse(":test " + numeric + " Tester :result"), CancellationToken.None), "sasl_failed");
        }
        var timeout = new SaslAuthenticator(credentials, (_, _) => Task.CompletedTask, () => Task.CompletedTask);
        await Reject(() => { timeout.CheckTimeout(DateTime.UtcNow.AddSeconds(31)); return Task.CompletedTask; }, "sasl_timeout");

        output.Clear();
        var chunks = new SaslAuthenticator(new SaslCredentials("Tester", new string('a', 292), false),
            (line, _) => { output.Add(line); return Task.CompletedTask; }, () => Task.CompletedTask);
        await chunks.HandleAsync(Parse(":test CAP * LS :sasl"), CancellationToken.None);
        await chunks.HandleAsync(Parse(":test CAP Tester ACK :sasl"), CancellationToken.None);
        await chunks.HandleAsync(Parse("AUTHENTICATE +"), CancellationToken.None);
        Check(output[^2].Length == 413 && output.Last() == "AUTHENTICATE +", "Exact 400-byte chunk terminator missing.");

        var store = new CredentialStore(Path.Combine(root, "credentials"));
        Check(store.Load("irc.example.test", 6697, "Tester") == null, "Clean store not empty.");
        store.Save("irc.example.test", 6697, "Tester", secret);
        Check(store.Load("IRC.EXAMPLE.TEST", 6697, "tester") == secret, "Account scope casing inconsistent.");
        Check(store.Load("other.example.test", 6697, "Tester") == null, "Password crossed server scope.");
        Check(store.Load("irc.example.test", 6698, "Tester") == null, "Password crossed port scope.");
        Check(store.Load("irc.example.test", 6697, "Other") == null, "Password crossed account scope.");
        string encryptedFile = Directory.GetFiles(Path.Combine(root, "credentials")).Single();
        byte[] protectedData = File.ReadAllBytes(encryptedFile);
        Check(!Encoding.UTF8.GetString(protectedData).Contains(secret), "Password persisted as plaintext.");
        Check(!Directory.GetFiles(Path.Combine(root, "credentials"), "*.tmp").Any(), "Temporary credential file leaked.");
        store.Save("irc.example.test", 6697, "Other", "Different example password");
        string otherFile = Directory.GetFiles(Path.Combine(root, "credentials")).Single(p => p != encryptedFile);
        File.WriteAllBytes(otherFile, protectedData);
        bool tamperRejected = false;
        try { store.Load("irc.example.test", 6697, "Other"); } catch (IOException) { tamperRejected = true; }
        Check(tamperRejected, "Encrypted credential accepted under another account.");
        store.Delete("irc.example.test", 6697, "Tester");
        Check(!File.Exists(encryptedFile) && File.Exists(otherFile), "Forgetting a password affected another account.");

        var profile = new ConnectionProfile("irc.example.test", 6697, true, "utf-8", "Tester",
            new[] { new ChannelProfile("#test", "", false, "") }, Guid.NewGuid());
        var events = new List<string[]>();
        var session = new IrcSession(profile, BridgeSettings.Defaults, fields => { events.Add(fields); return Task.CompletedTask; }, credentials, null);
        var memory = new MemoryStream();
        var writer = new StreamWriter(memory, new UTF8Encoding(false), 1024, true) { NewLine = "\r\n", AutoFlush = true };
        var flags = BindingFlags.Instance | BindingFlags.NonPublic;
        typeof(IrcSession).GetField("writer", flags)!.SetValue(session, writer);
        Task Send(string line, CancellationToken token) => (Task)typeof(IrcSession).GetMethod("SendRawAsync", flags)!.Invoke(session, new object[] { line, token })!;
        typeof(IrcSession).GetField("sasl", flags)!.SetValue(session,
            new SaslAuthenticator(credentials, Send, () => Task.CompletedTask));
        await session.EmitResumeSnapshotAsync();
        Check(events.Any(e => e[0] == "SESSION" && e[7] == "false"), "F9 opened the chat before account authentication.");
        async Task SessionReceive(string line)
        {
            try { await (Task)typeof(IrcSession).GetMethod("HandleMessageAsync", flags)!.Invoke(session, new object[] { Parse(line), CancellationToken.None })!; }
            catch (TargetInvocationException error) { throw error.InnerException!; }
        }
        await SessionReceive(":test CAP * LS :sasl away-notify");
        await SessionReceive(":test CAP Tester ACK :sasl away-notify");
        await SessionReceive("AUTHENTICATE +");
        Check(!Encoding.UTF8.GetString(memory.ToArray()).Contains("JOIN "), "Channel joined before account authentication.");
        await SessionReceive(":test 903 Tester :successful");
        await SessionReceive(":test 001 Tester :welcome");
        string transmitted = Encoding.UTF8.GetString(memory.ToArray());
        Check(transmitted.IndexOf("CAP END", StringComparison.Ordinal) < transmitted.IndexOf("JOIN #test", StringComparison.Ordinal), "JOIN/CAP ordering broken.");
        Check(transmitted.Contains("JOIN #test"), "Authenticated account never joined.");
        await session.EmitResumeSnapshotAsync();
        Check(events.Last(e => e[0] == "SESSION")[7] == "true", "F9 lost authenticated registration state.");
        await SessionReceive(":NickServ!service@services.example.test NOTICE Tester :Account authentication reminder");
        Check(events.Any(e => e.Length == 5 && e[0] == "NOTICE" && e[1] == "Tester" && e[2] == "NickServ"),
            "Private account service notice was discarded.");
        Check(!events.Any(e => e.Any(v => v.Contains(secret))), "Secret in UI/history event.");
        string description = (string)typeof(IrcSession).GetMethod("DescribeOutboundCommand", flags)!.Invoke(session, new object[] { "AUTHENTICATE " + Convert.ToBase64String(Encoding.UTF8.GetBytes(secret)) })!;
        Check(!description.Contains(secret) && !description.Contains(Convert.ToBase64String(Encoding.UTF8.GetBytes(secret))), "Secret in diagnostic output.");
        typeof(IrcSession).GetField("runTask", flags)!.SetValue(session, Task.CompletedTask);
        typeof(IrcSession).GetField("lastFailureCode", flags)!.SetValue(session, "sasl_failed");
        events.Clear();
        await session.EmitResumeSnapshotAsync();
        Check(events.Any(e => e[0] == "ERROR" && e[1] == "sasl_failed") &&
            events.Last()[0] == "SESSION" && events.Last()[1] == "none", "F9 restored a failed login as an active session.");
        await session.DisposeAsync();
        writer.Dispose(); memory.Dispose();
        await ProgramPersistenceTests.Run(root);
        if (args.Length > 1) await TestPackagedBridge(Path.GetFullPath(args[1]), root);
        Console.WriteLine($"PASS: {checks} SASL/DPAPI checks; TLS capability negotiation, UTF8, failure paths, 400-byte framing, pre-JOIN authentication, secret redaction, scoped encrypted persistence.");
    }

    private static async Task TestPackagedBridge(string executable, string root)
    {
        string pipeName = "pf_irc_chat_auth_test_" + Guid.NewGuid().ToString("N");
        string log = Path.Combine(root, "packaged-bridge.log");
        string config = Path.Combine(root, "packaged-bridge.ltx");
        File.WriteAllText(config, "[bridge]\nfailover_enabled = false\ninitial_connect_retries = 0\n");
        var launch = new ProcessStartInfo(executable) { CreateNoWindow = true, UseShellExecute = false };
        foreach (string argument in new[] { "--pipe", pipeName, "--log", log, "--config", config }) launch.ArgumentList.Add(argument);
        foreach (string argument in new[] { "--identity", Path.Combine(root, "test-identity.ltx"),
            "--parent-pid", Environment.ProcessId.ToString() }) launch.ArgumentList.Add(argument);
        using var process = Process.Start(launch) ?? throw new Exception("Cannot start packaged bridge.");
        string host = "auth-fixture-" + Guid.NewGuid().ToString("N") + ".invalid";
        string password = "Example IPC % password " + Guid.NewGuid().ToString("N");
        var store = new CredentialStore();
        string? blockedCredential = null;
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        int port = ((IPEndPoint)listener.LocalEndpoint).Port;
        try
        {
            using var pipe = new NamedPipeClientStream(".", pipeName, PipeDirection.InOut, PipeOptions.Asynchronous);
            await pipe.ConnectAsync(10000);
            using var input = new StreamReader(pipe, new UTF8Encoding(false), false, 4096, true);
            await using var output = new StreamWriter(pipe, new UTF8Encoding(false), 4096, true) { NewLine = "\n", AutoFlush = true };
            async Task<string[]> Until(string command)
            {
                for (int count = 0; count < 80; count++)
                {
                    string? line = await input.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(10));
                    if (line == null) throw new Exception("Bridge closed IPC unexpectedly.");
                    string[] fields = Wire.Decode(line);
                    if (fields[0] == command) return fields;
                    Check(fields[0] != "PRIVATE_MESSAGE", "Secret entered a private conversation.");
                }
                throw new Exception("Expected IPC event missing: " + command);
            }
            await Until("HELLO");
            await Until("SESSION");
            store.Save(host, 6697, "Tester", password);
            await output.WriteLineAsync(Wire.Encode("CREDENTIALS_LOAD", "fixture", host, "6697", "Tester"));
            string[] reply = await Until("CREDENTIALS");
            Check(reply[1] == "fixture" && reply[2] == password && reply[3] == "", "Packaged credential load failed.");
            await output.WriteLineAsync(Wire.Encode("CREDENTIALS_LOAD", "other", host, "6697", "Other"));
            reply = await Until("CREDENTIALS");
            Check(reply[1] == "other" && reply[2] == "", "Packaged credential scope isolation failed.");
            string[] connect = { "CONNECT_AUTH", "127.0.0.1", port.ToString(), "false", "utf-8", "Tester",
                Guid.NewGuid().ToString(), "1", "#test", "", "false", "", password, "memory" };
            await output.WriteLineAsync(Wire.Encode(connect));
            string[] error = await Until("ERROR");
            Check(error[1] == "sasl_tls_required" && !listener.Pending(), "Password attempted without TLS.");
            // A path collision forces vault deletion to fail. Empty-password
            // sign-in must still connect without SASL or reading saved secrets.
            byte[] scope = (byte[])typeof(CredentialStore).GetMethod("Scope", BindingFlags.Static | BindingFlags.NonPublic)!
                .Invoke(null, new object[] { "127.0.0.1", port, "Tester" })!;
            blockedCredential = (string)typeof(CredentialStore).GetMethod("FileName", BindingFlags.Instance | BindingFlags.NonPublic)!
                .Invoke(store, new object[] { scope })!;
            if (File.Exists(blockedCredential) || Directory.Exists(blockedCredential)) throw new Exception("Unexpected test credential collision.");
            Directory.CreateDirectory(blockedCredential);
            connect[^2] = ""; connect[^1] = "none";
            await output.WriteLineAsync(Wire.Encode(connect));
            using TcpClient socket = await listener.AcceptTcpClientAsync().WaitAsync(TimeSpan.FromSeconds(10));
            using var serverInput = new StreamReader(socket.GetStream(), new UTF8Encoding(false), false, 4096, true);
            await using var serverOutput = new StreamWriter(socket.GetStream(), new UTF8Encoding(false), 4096, true)
                { NewLine = "\r\n", AutoFlush = true };
            var registration = new List<string>();
            for (int count = 0; count < 8; count++)
            {
                string line = (await serverInput.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(10)))!;
                registration.Add(line);
                if (line == "CAP END") break;
            }
            Check(registration.Contains("NICK Tester") && registration.Contains("CAP END") &&
                !registration.Any(l => l.StartsWith("AUTHENTICATE")), "Normal passwordless login changed.");
            await serverOutput.WriteLineAsync(":test 001 Tester :welcome");
            bool joined = false;
            for (int count = 0; count < 6; count++)
            {
                string line = (await serverInput.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(10)))!;
                if (line.StartsWith("JOIN #test")) { joined = true; break; }
            }
            Check(joined, "Passwordless client failed to join a channel.");
            Directory.Delete(blockedCredential);
            store.Save("127.0.0.1", port, "Tester", password);
            await output.WriteLineAsync(Wire.Encode(connect));
            await output.WriteLineAsync(Wire.Encode("CREDENTIALS_LOAD", "guest-preserved", "127.0.0.1", port.ToString(), "Tester"));
            reply = await Until("CREDENTIALS");
            Check(reply[1] == "guest-preserved" && reply[2] == password && reply[3] == "",
                "Guest login erased the saved account password.");
            await output.WriteLineAsync(Wire.Encode("QUIT"));
            await process.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(10));
            string diagnostics = File.ReadAllText(log);
            Check(!diagnostics.Contains(password) && !diagnostics.Contains(Convert.ToBase64String(Encoding.UTF8.GetBytes(password))), "Packaged bridge logged a secret.");
        }
        finally
        {
            listener.Stop();
            if (blockedCredential != null && Directory.Exists(blockedCredential)) Directory.Delete(blockedCredential);
            store.Delete(host, 6697, "Tester");
            store.Delete("127.0.0.1", port, "Tester");
            if (!process.HasExited) { process.Kill(); await process.WaitForExitAsync(); }
        }
    }
}
