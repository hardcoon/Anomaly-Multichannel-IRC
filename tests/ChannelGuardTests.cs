using System;
using System.Collections.Generic;
using System.Collections.Concurrent;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace PfIrcBridge.Tests;

internal static class ChannelGuardTests
{
    private static int checks;
    private static void Check(bool value, string reason)
    {
        if (!value) throw new Exception(reason);
        checks++;
    }
    private sealed class Fixture : IAsyncDisposable
    {
        public readonly List<string[]> Events = new();
        public readonly IrcSession Session;
        public DateTime Now = DateTime.UtcNow;
        private readonly MemoryStream stream = new();
        private readonly StreamWriter writer;
        private const BindingFlags Flags = BindingFlags.Instance | BindingFlags.NonPublic;
        public Fixture(int channels, bool guarded = true)
        {
            var profile = new ConnectionProfile("irc.example.test", 6697, true, "utf-8", "Tester",
                Enumerable.Range(1, channels).Select(i => new ChannelProfile("#test" + i, "", guarded, "nt")).ToArray(), Guid.NewGuid());
            Session = new IrcSession(profile, BridgeSettings.Defaults, fields => { Events.Add(fields); return Task.CompletedTask; }, null, null, () => Now);
            writer = new StreamWriter(stream, new UTF8Encoding(false), 1024, true) { AutoFlush = true, NewLine = "\r\n" };
            typeof(IrcSession).GetField("writer", Flags)!.SetValue(Session, writer);
        }
        public async Task Receive(string line)
        {
            Check(IrcMessage.TryParse(line, out var message), "bad fixture message");
            await (Task)typeof(IrcSession).GetMethod("HandleMessageAsync", Flags)!.Invoke(Session,
                new object[] { message!, CancellationToken.None })!;
        }
        public Task Notice(string body, string nick = "ChanServ", string target = "Tester") =>
            Receive($":{nick}!service@services.example.test NOTICE {target} :{body}");
        public string[] Sent => Encoding.UTF8.GetString(stream.ToArray()).Split("\r\n", StringSplitOptions.RemoveEmptyEntries);
        public void ExpireCapture() => typeof(IrcSession).GetField("guardInfoReplyDeadline", Flags)!.SetValue(Session, Now.AddSeconds(-1));
        public ChannelRuntime Channel(string name) => ((Dictionary<string, ChannelRuntime>)typeof(IrcSession).GetField("channels", Flags)!.GetValue(Session)!)[name];
        public Task Pump() => (Task)typeof(IrcSession).GetMethod("CheckChannelTimeoutsAsync", Flags)!.Invoke(Session,
            new object[] { Now, CancellationToken.None })!;
        public async Task Advance(int milliseconds = 100)
        {
            Now = Now.AddMilliseconds(milliseconds);
            await Pump();
        }
        public async Task WaitFor(Func<bool> condition, string reason)
        {
            for (int i = 0; i < 300 && !condition(); i++) await Advance();
            Check(condition(), reason);
        }
        public Task WaitSent(string line, int count = 1) => WaitFor(() => Sent.Count(value => value == line) >= count, "missing command: " + line);
        public async Task CompleteJoin(string channel, string modes = "+nt")
        {
            await WaitSent("JOIN " + channel);
            await Receive(":Tester!user@host JOIN " + channel);
            await WaitSent("MODE " + channel);
            await Receive(":server 324 Tester " + channel + " " + modes);
        }
        public async Task ExpireModes(string channel)
        {
            var map = (Dictionary<string, ChannelRuntime>)typeof(IrcSession).GetField("channels", Flags)!.GetValue(Session)!;
            map[channel].ModeDeadline = Now.AddSeconds(-1);
            await (Task)typeof(IrcSession).GetMethod("CheckChannelTimeoutsAsync", Flags)!.Invoke(Session,
                new object[] { Now, CancellationToken.None })!;
        }
        public async ValueTask DisposeAsync()
        {
            await Session.DisposeAsync();
            writer.Dispose(); stream.Dispose();
        }
    }

    public static async Task Main()
    {
        foreach (int count in new[] { 1, 2, 10, 16 })
        {
            await using var f = new Fixture(count);
            await f.Receive(":server 001 Tester :Welcome");
            for (int i = 1; i <= count; i++)
            {
                string channel = "#test" + i;
                await f.WaitSent("PRIVMSG ChanServ :INFO " + channel);
                Check(f.Sent.Count(line => line == "PRIVMSG ChanServ :INFO " + channel) == 1, "missing/duplicate automatic INFO");
                await f.Notice("Information on \x02" + channel + "\x02:");
                await f.WaitSent("JOIN " + channel);
                if (i < count) Check(!f.Sent.Contains("JOIN #test" + (i + 1)), "channel joined without its own registration confirmation");
                await f.CompleteJoin(channel);
                await f.Notice("Account authentication reminder " + i, "NickServ");
                await f.Notice("Access denied for an unrelated operation " + i);
                await f.Notice("[" + channel + "] Welcome " + i);
                await f.Notice("Channel announcement " + i, "ChanServ", channel);
                await f.Notice("Network announcement " + i, "InfoServ");
                await f.Notice("Founder    : visible ordinary-user notice " + i, "AnotherUser");
                foreach (string field in new[] { "Founder    : ", "Successor  : ", "Registered : ", "Last used  : ",
                    "Mode Lock  : ", "Flags      : ", "Prefix     : ", "URL        : ", "Email      : ",
                    "Entrymsg   : ", "Metadata   : ", "AntiFlood  : ", "Topic      : ", "Custom Key : " })
                    await f.Notice(field + "internal-field-" + i);
                await f.Notice("2 custom metadata entries not shown.");
                await f.Notice("Use /msg ChanServ TAXONOMY " + channel + " to view them.");
                await f.Notice("Mode lock is too long, not entirely shown");
                await f.Notice("\x02*** End of Info ***\x02");
            }
            Check(f.Sent.Count(line => line.StartsWith("PRIVMSG ChanServ :INFO ")) == count, "channel count changed verification order");
            Check(f.Sent.Count(line => line.StartsWith("JOIN ")) == count, "some guarded channels did not join");
            Check(!f.Events.Any(e => e.Any(s => s.Contains("internal-field-") || s.Contains("End of Info") ||
                s.Contains("custom metadata entries") || s.StartsWith("Use /msg ChanServ TAXONOMY") ||
                s.StartsWith("Mode lock is too long"))), "internal report leaked into UI/history");
            var notices = f.Events.Where(e => e[0] == "NOTICE").ToArray();
            Check(notices.Count(e => e[2] == "NickServ") == count, "NickServ warning was hidden");
            Check(notices.Count(e => e[2] == "InfoServ") == count, "network announcements were hidden");
            Check(notices.Count(e => e[2] == "ChanServ") == 3 * count, "ordinary ChanServ private/channel notices were hidden");
            Check(notices.Count(e => e[2] == "AnotherUser") == count, "other users were filtered by report text");
            await f.Notice("Founder    : explicit-info-after-verification");
            Check(f.Events.Last()[^1] == "Founder    : explicit-info-after-verification", "filter remained active after End of Info");
            Console.WriteLine($"PASS {count} channels: full automatic reports hidden, every JOIN preserved, service/user notices forwarded");
        }

        await using (var f = new Fixture(2))
        {
            await f.Receive(":server 001 Tester :Welcome");
            await f.Notice("Information on #test10:");
            Check(!f.Sent.Contains("JOIN #test1"), "prefix channel name matched the wrong guard");
            Check(f.Events.Last()[^1] == "Information on #test10:", "unrequested report was hidden");
            await f.Notice("#another is not registered.");
            Check(!f.Events.Any(e => e[0] == "CHANNEL_ERROR"), "unrelated failure rejected our channel");
            await f.Notice("#test1 is not registered.");
            Check(f.Events.Any(e => e[0] == "CHANNEL_ERROR" && e[1] == "#test1" && e[2] == "channel_unregistered"), "negative guard result lost");
            await f.WaitSent("PRIVMSG ChanServ :INFO #test2");
        }
        await using (var f = new Fixture(1))
        {
            await f.Receive(":server 001 Tester :Welcome");
            await f.Notice("Information on #test1:");
            f.ExpireCapture();
            await f.Notice("Founder    : visible-after-missing-terminator");
            Check(f.Events.Last()[^1].Contains("visible-after-missing-terminator"), "missing terminator created a persistent service mute");
        }
        // Even if response headers arrive before their terminators, drain
        // every report and release the filter after the final end marker.
        await using (var f = new Fixture(10))
        {
            await f.Receive(":server 001 Tester :Welcome");
            for (int i = 1; i <= 10; i++)
            {
                await f.WaitSent("PRIVMSG ChanServ :INFO #test" + i);
                await f.Notice("Information on #test" + i + ":");
                await f.CompleteJoin("#test" + i);
            }
            for (int i = 1; i <= 10; i++)
            {
                await f.Notice("Founder : internal-overlapped-report");
                await f.Notice("*** End of Info ***");
            }
            Check(!f.Events.Any(e => e.Any(v => v.Contains("internal-overlapped-report"))), "overlapping INFO tails leaked");
            await f.Notice("Registered : ordinary-info-after-all-replies");
            Check(f.Events.Last()[^1].Contains("ordinary-info-after-all-replies"), "overlapped capture did not end");
        }
        await using (var f = new Fixture(3, false))
        {
            await f.Receive(":server 001 Tester :Welcome");
            Check(f.Sent.Count(v => v.StartsWith("JOIN ")) == 3, "small JOIN burst was serialized behind MODE replies");
            await f.Receive(":Tester!user@host JOIN #test1");
            Check(!f.Sent.Any(v => v.StartsWith("NAMES ")), "initial JOIN sent duplicate NAMES");
            await f.WaitSent("MODE #test1");
            await f.ExpireModes("#test1");
            await f.WaitSent("MODE #test1", 2);
            Check(f.Sent.Count(v => v == "MODE #test1") == 2 && !f.Events.Any(e => e[0] == "CHANNEL_ERROR"), "slow MODE response immediately rejected a channel");
            await f.Receive(":server 324 Tester #test1 +nt");
            await f.Receive(":Tester!user@host JOIN #test2");
            await f.WaitSent("MODE #test2");
            for (int i = 0; i < 2; i++) { await f.ExpireModes("#test2"); await f.WaitSent("MODE #test2", i + 2); }
            await f.ExpireModes("#test2");
            Check(f.Sent.Count(v => v == "MODE #test2") == 3, "MODE retries are not bounded");
            Check(f.Events.Any(e => e[0] == "CHANNEL_ERROR" && e[1] == "#test2" && e[2] == "mode_unverified"), "exhausted retries were silently ignored");
            Check(f.Sent.Contains("JOIN #test3"), "one failed channel prevented later joins");
            await f.CompleteJoin("#test3", "+n");
            Check(f.Events.Any(e => e[0] == "CHANNEL_ERROR" && e[1] == "#test3" && e[2] == "required_modes_missing"), "required mode validation was bypassed");
        }
        foreach (bool remove in new[] { false, true })
        {
            await using var f = new Fixture(2);
            await f.Receive(":server 001 Tester :Welcome");
            if (remove) await f.Session.RemoveChannelAsync("#test1"); else await f.Session.PartChannelAsync("#test1");
            await f.WaitSent("PRIVMSG ChanServ :INFO #test2");
        }
        await PipelineRegressions();
        RateBudgetRegressions();
        Console.WriteLine($"PASS: {checks} checks; channel boundaries, negative/unrelated replies, bounded capture and overlapping reports");
        await DelayedThreeChannelConnection();
    }

    private static async Task PipelineRegressions()
    {
        await using (var f = new Fixture(6))
        {
            await f.Receive(":server 001 Tester :Welcome");
            await f.WaitSent("PRIVMSG ChanServ :INFO #test4");
            Check(!f.Sent.Contains("PRIVMSG ChanServ :INFO #test5"), "more than four channels entered verification");
            await f.Notice("Information on #test4:");
            await f.CompleteJoin("#test4");
            await f.WaitSent("PRIVMSG ChanServ :INFO #test5");
            Check(f.Channel("#test1").WaitingGuard && f.Channel("#test4").Ready,
                "missing first ChanServ reply held every later channel");
            Check(!f.Sent.Contains("JOIN #test1"), "another channel's INFO authorized the missing channel");
            await f.Notice("Information on #test2:");
            await f.CompleteJoin("#test2");
            await f.Notice("#test1 is not registered.");
            Check(f.Events.Count(e => e[0] == "CHANNEL_ERROR" && e[1] == "#test1") == 1,
                "out-of-order negative response was attributed to the wrong channel");
            Check(f.Channel("#test2").Ready && f.Channel("#test4").Ready,
                "one registration refusal disconnected verified channels");
        }
        await using (var f = new Fixture(5))
        {
            await f.Receive(":server 001 Tester :Welcome");
            await f.WaitSent("PRIVMSG ChanServ :INFO #test4");
            await f.Advance(6000);
            Check(f.Events.Any(e => e[0] == "CHANNEL_ERROR" && e[1] == "#test1" && e[2] == "channel_unverified"),
                "missing registration result did not time out");
            await f.WaitSent("PRIVMSG ChanServ :INFO #test5");
            await f.Notice("Information on #test1:");
            Check(!f.Sent.Contains("JOIN #test1"), "late positive registration resurrected a failed channel");
            await f.Notice("Founder : late-internal-report");
            await f.Notice("*** End of Info ***");
            Check(!f.Events.Any(e => e.Any(v => v.Contains("late-internal-report"))), "late automatic INFO leaked into chat");
        }
        foreach (bool remove in new[] { false, true })
        {
            await using var f = new Fixture(4);
            await f.Receive(":server 001 Tester :Welcome");
            if (remove) await f.Session.RemoveChannelAsync("#test1"); else await f.Session.PartChannelAsync("#test1");
            await f.Notice("Information on #test1:");
            await f.Notice("Founder : cancelled-internal-report");
            await f.Notice("*** End of Info ***");
            Check(!f.Sent.Contains("JOIN #test1"), "cancelled channel was joined by a delayed guard reply");
            Check(!f.Events.Any(e => e.Any(v => v.Contains("cancelled-internal-report"))), "cancelled report leaked");
            await f.WaitSent("PRIVMSG ChanServ :INFO #test4");
        }
        await using (var f = new Fixture(1))
        {
            await f.Receive(":server 001 Tester :Welcome");
            await f.Session.PartChannelAsync("#test1");
            await f.Session.JoinChannelAsync(new ChannelProfile("#test1", "", true, "nt"));
            await f.WaitSent("PRIVMSG ChanServ :INFO #test1", 2);
            await f.Notice("Information on #test1:");
            Check(!f.Sent.Contains("JOIN #test1"), "old generation's registration authorized the rejoin");
            await f.Notice("*** End of Info ***");
            await f.Notice("Information on #test1:");
            await f.CompleteJoin("#test1");
            Check(f.Sent.Count(v => v == "JOIN #test1") == 1 && f.Channel("#test1").Ready,
                "new generation did not complete exactly once");
        }
        await using (var f = new Fixture(4, false))
        {
            await f.Receive(":server 001 Tester :Welcome");
            Check(f.Sent.Count(v => v.StartsWith("JOIN ")) == 4, "initial JOIN burst was not pipelined");
            await f.Receive(":Tester!u@h JOIN #test1");
            Check(f.Channel("#test1").ModeQueryPending && f.Channel("#test1").ModeVerificationAttempts == 0,
                "queued MODE was counted as an already sent request");
            await f.Receive(":server 324 Tester #test1 +nt");
            Check(!f.Channel("#test1").Ready, "unsolicited MODE bypassed the current request");
            await f.Advance(300);
            Check(f.Channel("#test1").ModeDeadline == DateTime.MaxValue, "MODE deadline started while still queued");
            await f.Advance(200);
            Check(f.Channel("#test1").ModeVerificationAttempts == 1 && f.Channel("#test1").ModeDeadline == f.Now.AddSeconds(8),
                "MODE timeout was not anchored to its actual transmission");
            await f.Receive(":server 324 Tester #test1 +nt");
            await f.Receive(":server 324 Tester #test1 +n");
            Check(f.Channel("#test1").Ready && !f.Events.Any(e => e[0] == "CHANNEL_ERROR"), "duplicate MODE invalidated a completed channel");
        }
        await using (var f = new Fixture(4, false))
        {
            await f.Receive(":server 001 Tester :Welcome");
            await f.Receive(":Tester!u@h JOIN #test1");
            await f.Session.PartChannelAsync("#test1");
            await f.Advance(500);
            Check(!f.Sent.Contains("MODE #test1"), "queued MODE survived cancellation");
            await f.Receive(":server 324 Tester #test1 +nt");
            Check(!f.Channel("#test1").Ready, "late MODE revived a parted channel");
        }
        await using (var f = new Fixture(1))
        {
            await f.Receive(":server 001 Tester :Welcome");
            await f.Session.JoinChannelAsync(new ChannelProfile("#test1", "", true, "nt"));
            await f.Advance(500);
            Check(f.Sent.Count(v => v == "PRIVMSG ChanServ :INFO #test1") == 1,
                "duplicate UI join restarted an in-progress guard");
        }
        Console.WriteLine("PASS pipeline: independent/out-of-order guards, four-channel bound, late/cancelled generations, queued deadlines and duplicate requests");
    }

    private static void RateBudgetRegressions()
    {
        DateTime now = DateTime.UtcNow;
        var queue = new ChannelCommandQueue(() => now);
        var channel = new ChannelRuntime(new ChannelProfile("#rate", "", false, "nt"));
        for (int i = 0; i < 6; i++) queue.Enqueue(channel, ChannelCommandKind.Join);
        for (int i = 0; i < 4; i++) Check(queue.TryTake(_ => true, out _), "initial command burst too small");
        Check(!queue.TryTake(_ => true, out _), "channel command burst is unbounded");
        now = now.AddMilliseconds(499);
        Check(!queue.TryTake(_ => true, out _), "channel commands exceeded the refill rate");
        now = now.AddMilliseconds(1);
        Check(queue.TryTake(_ => true, out _), "channel command was not released when budget refilled");
        queue.Clear();
        queue.Enqueue(channel, ChannelCommandKind.Guard);
        queue.Enqueue(channel, ChannelCommandKind.Guard);
        queue.Enqueue(channel, ChannelCommandKind.Modes);
        Check(queue.TryTake(_ => true, out var first) && first!.Kind == ChannelCommandKind.Guard, "guard was not scheduled");
        Check(queue.TryTake(_ => true, out var second) && second!.Kind == ChannelCommandKind.Modes, "paced guard blocked unrelated MODE work");
        Check(!queue.TryTake(_ => true, out _), "ChanServ INFO burst bypassed its own spacing");
        now = now.AddMilliseconds(500);
        Check(queue.TryTake(_ => true, out var third) && third!.Kind == ChannelCommandKind.Guard, "ChanServ spacing did not release next query");
        queue.Clear();
        queue.Enqueue(channel, ChannelCommandKind.Join);
        Check(!queue.TryTake(_ => false, out _), "obsolete channel command was sent");
        Console.WriteLine("PASS command budget: initial burst 4, refill 2/sec, spaced INFO, no sleeps or stale sends");
    }

    private static async Task DelayedThreeChannelConnection()
    {
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        try
        {
            int port = ((IPEndPoint)listener.LocalEndpoint).Port;
            var events = new ConcurrentQueue<string[]>();
            var profile = new ConnectionProfile("127.0.0.1", port, false, "utf-8", "Tester",
                Enumerable.Range(1, 3).Select(i => new ChannelProfile("#join" + i, "", false, "nt")).ToArray(), Guid.NewGuid());
            await using var session = new IrcSession(profile, BridgeSettings.Defaults,
                value => { events.Enqueue(value); return Task.CompletedTask; });
            session.Start();
            using var socket = await listener.AcceptTcpClientAsync().WaitAsync(TimeSpan.FromSeconds(5));
            using var input = new StreamReader(socket.GetStream(), new UTF8Encoding(false), false, 4096, true);
            await using var output = new StreamWriter(socket.GetStream(), new UTF8Encoding(false), 4096, true)
                { AutoFlush = true, NewLine = "\r\n" };
            var joins = new List<string>();
            var modes = new Dictionary<string, int>();
            bool welcomed = false;
            var deadline = DateTime.UtcNow.AddSeconds(20);
            Task<string?> read = input.ReadLineAsync();
            while (DateTime.UtcNow < deadline)
            {
                if (events.Count(e => e[0] == "CHANNEL_STATE" && e[2] == "ready") == 3) break;
                if (await Task.WhenAny(read, Task.Delay(40)) != read) continue;
                string? line = await read;
                Check(line != null, "loopback connection closed during delayed verification");
                read = input.ReadLineAsync();
                if (line!.StartsWith("CAP LS")) await output.WriteLineAsync(":server CAP * LS :away-notify");
                if (line.StartsWith("USER ") && !welcomed)
                {
                    welcomed = true;
                    await output.WriteLineAsync(":server 001 Tester :Welcome");
                }
                if (line.StartsWith("JOIN "))
                {
                    string channel = line.Split(' ')[1];
                    joins.Add(channel);
                    Check(joins.Count <= ChannelCommandQueue.ConcurrentChannels,
                        "in-flight channel bound was exceeded");
                    await output.WriteLineAsync(":Tester!user@host JOIN " + channel);
                    await output.WriteLineAsync(":server 353 Tester = " + channel + " :Tester OtherUser");
                    await output.WriteLineAsync(":server 366 Tester " + channel + " :End of NAMES");
                }
                if (line.StartsWith("MODE "))
                {
                    string channel = line.Split(' ')[1];
                    modes.TryGetValue(channel, out int count);
                    modes[channel] = ++count;
                    if (channel != "#join1" || count > 1)
                        await output.WriteLineAsync(":server 324 Tester " + channel + " +nt");
                    if (channel == "#join1" && count > 1)
                        Check(events.Count(e => e[0] == "CHANNEL_STATE" && e[2] == "ready") >= 2,
                            "other channels waited for the missing first MODE reply");
                    // The first response is intentionally lost. The real read
                    // loop must retry after its deadline and keep all joins alive.
                }
                if (line.StartsWith("WHOIS "))
                    Check(events.Count(e => e[0] == "CHANNEL_STATE" && e[2] == "ready") == 3,
                        "WHOIS enrichment competed with pending channel work");
            }
            Check(joins.SequenceEqual(new[] { "#join1", "#join2", "#join3" }), "three channels did not join in order");
            Check(modes["#join1"] == 2, "missing MODE response was not retried by the real connection loop");
            Check(events.Count(e => e[0] == "CHANNEL_STATE" && e[2] == "ready") == 3,
                "delayed first response prevented three ready channels");
            Check(!events.Any(e => e[0] == "CHANNEL_ERROR"), "delayed MODE falsely blocked a channel");
            Console.WriteLine("PASS real loopback connection: three channels ready, first MODE reply dropped/retried, no false disconnect");
        }
        finally { listener.Stop(); }
    }
}
