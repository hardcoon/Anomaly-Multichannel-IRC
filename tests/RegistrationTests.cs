using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using PfIrcBridge;

internal static class RegistrationTests
{
    private static int checks;
    private static void Check(bool valid, string description) { checks++; if (!valid) throw new Exception(description); }
    public static async Task Main(string[] args)
    {
        var root = Path.GetFullPath(args[0]);
        string runtimePath = Path.Combine(root, "gamedata/configs/pf_irc_chat_runtime.ltx");
        var rules = RegistrationRules.Load(runtimePath, "main-1");
        foreach (string name in new[] { "main-1", "main-2", "main-3-wss" })
            Check(RegistrationRules.Load(runtimePath, name).Service == "NickServ", "Shipped registration mapping: " + name);
        Check(rules.ConnectionDelay == 60 && rules.NicknameDelay == 0, "Shipped waiting policy");
        bool unknownRejected = false;
        try { RegistrationRules.Load(Path.Combine(root, "gamedata/configs/pf_irc_chat_runtime.ltx"), "unknown"); }
        catch (InvalidDataException) { unknownRejected = true; }
        Check(unknownRejected, "Unknown profile inherited another network's commands");
        var profile = new ConnectionProfile("irc.example.test", 6697, true, "utf-8", "Explorer", Array.Empty<ChannelProfile>(), Guid.NewGuid());
        long now = 0;
        var sent = new List<string>(); var events = new List<string[]>();
        await using var session = new RegistrationSession(profile, "main-1", rules,
            fields => { events.Add(fields); return Task.CompletedTask; }, () => now,
            line => { sent.Add(line); return Task.CompletedTask; });
        Task Receive(string body) => session.ReceiveAsync(body);
        string[] Last() => events.Last();
        await session.CheckAsync("Explorer");
        Check(Last()[11] == "reg_connecting", "Check did not start hidden connection");
        await Receive(":server 001 Explorer :Welcome");
        Check(sent.Last() == "PRIVMSG NickServ :INFO Explorer", "Configured INFO not sent");
        await Receive(":Someone!user@host NOTICE Explorer :Explorer is not registered.");
        Check(Last()[5] == "false", "User text forged an available nickname");
        await Receive(":NickServ!service@services.test NOTICE Explorer :Explorer_1 is not registered.");
        Check(Last()[5] == "false", "Another nickname matched INFO request");
        await Receive(":NickServ!service@services.test NOTICE Explorer :\u0002Explorer\u0002 is not registered.");
        Check(Last()[5] == "true" && session.Remaining == 60, "Availability/format normalization failed");
        await session.StepAsync("details");
        Check(Last()[3] == "details", "Details step did not persist in bridge snapshot");
        await session.SubmitAsync("ExamplePassword42", "player@example.com", true);
        Check(Last()[11] == "reg_wait_required" && !sent.Any(line => line.Contains("REGISTER Example")), "Early registration bypassed waiting gate");
        now = 59999;
        Check(session.Remaining == 1, "Timer expired a millisecond early");
        now = 20000;
        await session.CheckAsync("ExplorerTwo");
        Check(sent.Last() == "NICK ExplorerTwo", "Second check did not reuse NICK connection");
        await Receive(":Explorer!user@host NICK :ExplorerTwo");
        Check(sent.Last() == "PRIVMSG NickServ :INFO ExplorerTwo", "INFO was not ordered after accepted nickname");
        await Receive(":NickServ!service@services.test NOTICE ExplorerTwo :ExplorerTwo is not registered.");
        Check(session.Remaining == 40, "Nickname change restarted connection countdown");
        await session.SnapshotAsync();
        Check(Last()[4] == "ExplorerTwo" && Last()[7] == "40", "Resume lost candidate/time");
        now = 60000;
        await session.TickAsync();
        Check(session.Remaining == 0, "Timer never unlocked");
        await session.SubmitAsync("ExamplePassword42", "bad address", true);
        Check(Last()[11] == "reg_email_invalid", "Bad email was sent");
        await session.SubmitAsync("bad password", "player@example.com", true);
        Check(Last()[11] == "reg_password_invalid", "Split password was sent");
        await session.SubmitAsync("ExamplePassword42", "player@example.com", true);
        Check(sent.Last() == "PRIVMSG NickServ :REGISTER ExamplePassword42 player@example.com", "Configured registration template was not used");
        int count = sent.Count;
        await session.SubmitAsync("ExamplePassword42", "player@example.com", true);
        Check(sent.Count == count, "Double click repeated registration/email");
        await Receive(":NickServ!service@services.test NOTICE ExplorerTwo :An email containing nickname activation instructions has been sent to player@example.com.");
        Check(Last()[3] == "confirmation", "Email step was not acknowledged");
        await session.ConfirmAsync("/msg NickServ VERIFY REGISTER WrongNick CODE123");
        Check(sent.Count == count && Last()[11] == "reg_confirmation_invalid", "Confirmation for another account accepted");
        await session.ConfirmAsync("/msg NickServ VERIFY REGISTER ExplorerTwo CODE123\r\nQUIT");
        Check(sent.Count == count, "Pasted IRC command injection was sent");
        await session.ConfirmAsync("/msg NickServ VERIFY REGISTER ExplorerTwo CODE123");
        Check(sent.Last() == "PRIVMSG NickServ :VERIFY REGISTER ExplorerTwo CODE123", "Full email command was not parsed");
        await Receive(":NickServ!service@services.test NOTICE ExplorerTwo :\u0002ExplorerTwo\u0002 is not registered.");
        Check(Last()[11] == "reg_account_not_found" && Last()[3] == "confirmation", "Missing account was ignored until timeout");
        await session.ConfirmAsync("/msg NickServ VERIFY REGISTER ExplorerTwo CODE123");
        await Receive(":NickServ!service@services.test NOTICE ExplorerTwo :Verification failed. Invalid key for \u0002ExplorerTwo\u0002.");
        Check(Last()[11] == "reg_confirmation_rejected", "Invalid key was ignored until timeout");
        await session.ConfirmAsync("/msg NickServ VERIFY REGISTER ExplorerTwo CODE123");
        await Receive(":NickServ!service@services.test NOTICE ExplorerTwo :Unknown result CODE123 ExamplePassword42 player@example.com");
        now += 16000; await session.TickAsync();
        Check(Last()[11] == "reg_reply_unrecognized" && Last()[13].Contains("Unknown result"), "Unknown reply became a false no-response timeout");
        Check(!Last()[13].Contains("CODE123") && !Last()[13].Contains("ExamplePassword42") && !Last()[13].Contains("player@example.com"), "Displayed service reply exposed secrets");
        await Receive(":Someone!user@host NOTICE ExplorerTwo :ExplorerTwo has now been verified.");
        Check(!session.Confirmed, "Spoofed user verification accepted");
        await Receive(":NickServ!service@services.test NOTICE ExplorerTwo :\u0002ExplorerTwo\u0002 has now been verified.");
        Check(session.Confirmed && Last()[3] == "confirmed", "Service verification failed");
        var credentials = session.Credentials(profile with { Nick = "ExplorerTwo" });
        Check(credentials.Account == "ExplorerTwo" && credentials.Remember && credentials.Password == "ExamplePassword42", "Authenticated completion lost credentials");
        Check(!events.Any(fields => fields.Any(value => value.Contains("ExamplePassword42") || value.Contains("CODE123"))), "Secret reached UI/history snapshot");
        Check(events.All(fields => fields[0] == "REGISTRATION_STATE"), "Registration emitted a chat event");
        Check(!sent.Any(line => line.StartsWith("JOIN ")), "Registration joined a channel");
        bool scopeRejected = false;
        try { session.Credentials(profile with { Address = "other.example.test", Nick = "ExplorerTwo" }); }
        catch (PermanentIrcException) { scopeRejected = true; }
        Check(scopeRejected, "Registration password crossed server scope");

        var customValues = new Dictionary<string, string>(rules.Values, StringComparer.OrdinalIgnoreCase)
        { ["service"] = "AccountBot", ["service_sender_mask"] = "AccountBot!*@*", ["register_min_connection_seconds"] = "5", ["commands.check_nickname"] = "CHECK {nick}" };
        var custom = new RegistrationRules(customValues);
        var customSent = new List<string>(); long customNow = 0;
        await using var second = new RegistrationSession(profile, "custom", custom, _ => Task.CompletedTask, () => customNow,
            line => { customSent.Add(line); return Task.CompletedTask; });
        await second.CheckAsync("Explorer");
        await second.ReceiveAsync(":server 001 Explorer :Welcome");
        Check(customSent.Last() == "PRIVMSG AccountBot :CHECK Explorer" && second.Remaining == 5, "Custom service/commands/timer were hardcoded");
        customNow = 16000; await second.TickAsync();
        Check(!customSent.Any(line => line.Contains("REGISTER")), "Timeout automatically registered account");
        var legacySent = new List<string>(); var legacyEvents = new List<string[]>();
        var legacyRules = new RegistrationRules(new Dictionary<string, string>(rules.Values, StringComparer.OrdinalIgnoreCase)
            { ["register_min_connection_seconds"] = "0" });
        await using var legacy = new RegistrationSession(profile with { EncodingName = "windows-1251" }, "legacy", legacyRules,
            fields => { legacyEvents.Add(fields); return Task.CompletedTask; }, () => 0,
            line => { legacySent.Add(line); return Task.CompletedTask; });
        await legacy.CheckAsync("Explorer");
        await legacy.ReceiveAsync(":fixture 001 Explorer :Welcome");
        await legacy.ReceiveAsync(":NickServ!service@services.test NOTICE Explorer :Explorer is not registered.");
        await legacy.SubmitAsync("Example\U0001F680Password", "player@example.com", true);
        Check(legacyEvents.Last()[11] == "reg_command_invalid" && !legacySent.Any(line => line.Contains("REGISTER ")),
            "Unsupported password characters were silently replaced");
        await legacy.SubmitAsync("ExamplePassword42", "player@example.com", true);
        Check(legacySent.Last() == "PRIVMSG NickServ :REGISTER ExamplePassword42 player@example.com",
            "Encoding validation prevented correcting the password");
        await legacy.ReceiveAsync(":NickServ!service@services.test NOTICE Explorer :Sorry, disposable addresses are not permitted.");
        Check(legacyEvents.Last()[11] == "reg_email_invalid" && legacyEvents.Last()[3] == "details", "Disposable email refusal was ignored");
        await legacy.SubmitAsync("ExamplePassword42", "player@example.com", true);
        await legacy.ReceiveAsync(":NickServ!service@services.test NOTICE Explorer :An email containing nickname activation instructions has been sent to player@example.com.");
        await legacy.ConfirmAsync("/msg NickServ VERIFY REGISTER Explorer CODE456");
        await legacy.ReceiveAsync(":NickServ!service@services.test NOTICE Explorer :\u0002Explorer\u0002 is not awaiting verification.");
        Check(legacy.Confirmed && legacyEvents.Last()[11] == "reg_already_confirmed", "Previously verified account became a timeout");
        if (args.Length > 2) await RegistrationPackagedTests.Run(root,Path.GetFullPath(args[1]),Path.GetFullPath(args[2]));
        Console.WriteLine($"PASS: {checks} registration checks: hidden session, NICK reuse, exact countdown, configured commands, trusted replies, safe email verification, secrets/scopes and no channel history.");
    }
}
