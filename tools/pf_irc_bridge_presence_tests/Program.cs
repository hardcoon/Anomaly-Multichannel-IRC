using System.Collections.Concurrent;
using System.Diagnostics;
using System.Globalization;
using System.IO.Pipes;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading.Channels;

var bridgePath = Path.GetFullPath(args[0]);
var baseline = args.Contains("--baseline");
var awayOption = Array.IndexOf(args, "--away-message");
var expectedAway = awayOption >= 0 ? args[awayOption + 1] : "Playing Anomaly";
var runRoot = Path.Combine(Path.GetDirectoryName(typeof(Program).Assembly.Location)!, "runs", Guid.NewGuid().ToString("N"));
Directory.CreateDirectory(runRoot);
var configPath = Path.Combine(runRoot, "runtime.ltx");
File.WriteAllText(configPath, "[bridge]\npresence_debounce_ms = 100\n" +
    (awayOption >= 0 ? "away_message = " + expectedAway + "\n" : ""), new UTF8Encoding(false));
var pipeName = "pf_irc_chat_presence_" + Guid.NewGuid().ToString("N");
using var stop = new CancellationTokenSource(TimeSpan.FromSeconds(60));
var listener = new TcpListener(IPAddress.Loopback, 0);
listener.Start();
var port = ((IPEndPoint)listener.LocalEndpoint).Port;
var serverReady = new TaskCompletionSource<StreamWriter>(TaskCreationOptions.RunContinuationsAsynchronously);
var serverWriteLock = new SemaphoreSlim(1, 1);
var received = new ConcurrentQueue<string>();
var events = Channel.CreateUnbounded<string[]>();
bool deferWhois = false;
string names = "Tester AwayPeer OnlinePeer";
int checks = 0;

static string Encode(params string[] fields) => string.Join('\t', fields.Select(Uri.EscapeDataString));
static string[] Decode(string line) => line.Split('\t').Select(Uri.UnescapeDataString).ToArray();

async Task Irc(string line)
{
    var writer = await serverReady.Task.WaitAsync(stop.Token);
    await serverWriteLock.WaitAsync(stop.Token);
    try { await writer.WriteLineAsync(line); }
    finally { serverWriteLock.Release(); }
}

var serverTask = Task.Run(async () =>
{
    using var client = await listener.AcceptTcpClientAsync().WaitAsync(stop.Token);
    using var stream = client.GetStream();
    using var reader = new StreamReader(stream, new UTF8Encoding(false), false, 4096, true);
    await using var writer = new StreamWriter(stream, new UTF8Encoding(false), 4096, true)
        { AutoFlush = true, NewLine = "\r\n" };
    serverReady.SetResult(writer);
    while (await reader.ReadLineAsync().WaitAsync(stop.Token) is { } line)
    {
        received.Enqueue(line);
        if (line == "CAP END") await Irc(":fake.server 001 Tester :Welcome");
        else if (line.StartsWith("JOIN #"))
        {
            var channel = line[5..].Split(' ')[0];
            await Irc($":Tester!user@localhost JOIN :{channel}");
            await Irc($":fake.server 353 Tester = {channel} :{Volatile.Read(ref names)}");
            await Irc($":fake.server 366 Tester {channel} :End of NAMES");
        }
        else if (line.StartsWith("MODE #"))
            await Irc($":fake.server 324 Tester {line[5..]} +nt");
        else if (line.StartsWith("NAMES #"))
        {
            await Irc($":fake.server 353 Tester = {line[6..]} :{Volatile.Read(ref names)}");
            await Irc($":fake.server 366 Tester {line[6..]} :End of NAMES");
        }
        else if (line.StartsWith("WHOIS ") && !Volatile.Read(ref deferWhois))
        {
            var nick = line[6..];
            await Irc($":fake.server 311 Tester {nick} user localhost * :{nick}");
            if (nick == "AwayPeer") await Irc(":fake.server 301 Tester AwayPeer :Playing");
            await Irc($":fake.server 318 Tester {nick} :End of WHOIS");
        }
        else if (line.StartsWith("PING :")) await Irc("PONG :" + line[6..]);
    }
}, stop.Token);

using var process = Process.Start(new ProcessStartInfo(bridgePath)
{
    UseShellExecute = false, CreateNoWindow = true,
    ArgumentList = { "--pipe", pipeName, "--identity", Path.Combine(runRoot, "identity.ltx"),
        "--log", Path.Combine(runRoot, "bridge.log"), "--config", configPath }
}) ?? throw new Exception("Could not launch bridge");

try
{
    await using var pipe = new NamedPipeClientStream(".", pipeName, PipeDirection.InOut, PipeOptions.Asynchronous);
    await pipe.ConnectAsync(8000, stop.Token);
    using var reader = new StreamReader(pipe, new UTF8Encoding(false), false, 4096, true);
    await using var writer = new StreamWriter(pipe, new UTF8Encoding(false), 4096, true) { AutoFlush = true, NewLine = "\n" };
    var readTask = Task.Run(async () =>
    {
        while (await reader.ReadLineAsync().WaitAsync(stop.Token) is { } line)
            await events.Writer.WriteAsync(Decode(line), stop.Token);
    }, stop.Token);

    async Task<string[]> Until(Func<string[], bool> match)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(stop.Token);
        timeout.CancelAfter(10000);
        while (true)
        {
            var item = await events.Reader.ReadAsync(timeout.Token);
            if (item[0] == "ERROR") throw new Exception("Bridge error: " + string.Join(" | ", item));
            if (match(item)) return item;
        }
    }

    async Task Barrier()
    {
        var marker = Guid.NewGuid().ToString("N");
        await Irc($":OnlinePeer!user@localhost PRIVMSG #one :{marker}");
        await Until(e => e[0] == "MESSAGE" && e[^2] == marker);
    }

    async Task WhoisRequest(string nick, int expectedCount)
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (received.Count(line => line == "WHOIS " + nick) < expectedCount)
        {
            if (DateTime.UtcNow >= deadline) throw new Exception("Expected WHOIS request was not sent: " + nick);
            await Task.Delay(10, stop.Token);
        }
    }

    async Task OutgoingCommand(string command, int expectedCount)
    {
        var deadline = DateTime.UtcNow.AddSeconds(5);
        while (received.Count(line => line == command) < expectedCount)
        {
            if (DateTime.UtcNow >= deadline) throw new Exception("Missing outgoing command: " + command);
            await Task.Delay(10, stop.Token);
        }
        checks++;
    }

    async Task ExpectPresence(string nick, string expected)
    {
        var rooms = new HashSet<string>();
        while (rooms.Count < 2)
        {
            var e = await Until(e => e.Length == 7 && e[0] == "USER" && e[3] == nick);
            if (e[6] != expected) throw new Exception($"{nick} in {e[1]}: expected {expected}, got {e[6]}");
            rooms.Add(e[1]);
            checks++;
        }
    }

    async Task Snapshot(string room, string awayExpected, string awayNick = "AwayPeer")
    {
        await writer.WriteLineAsync(Encode("SYNC_USERS", room));
        await Until(e => e[0] == "USERS_SNAPSHOT_BEGIN" && e[1] == room);
        var seen = new HashSet<string>();
        while (true)
        {
            var e = await Until(e => e.Length > 1 && e[1] == room && (e[0] == "USER" || e[0] == "USERS_SNAPSHOT_END"));
            if (e[0] == "USERS_SNAPSHOT_END") break;
            var expected = e[3] == awayNick ? awayExpected : "online";
            if (e[6] != expected) throw new Exception($"snapshot {room}: {e[3]} expected {expected}, got {e[6]}");
            seen.Add(e[3]);
            checks++;
        }
        if (!seen.SetEquals(new[] { "Tester", awayNick, "OnlinePeer" })) throw new Exception("Incomplete participant snapshot");
    }

    var hello = await Until(e => e[0] == "HELLO");
    if (hello[1] != "5") throw new Exception("Unexpected IPC version");
    await writer.WriteLineAsync(Encode("CONNECT", "127.0.0.1", port.ToString(CultureInfo.InvariantCulture), "false",
        "utf-8", "Tester", Guid.NewGuid().ToString("D"), "2", "#one", "", "false", "", "#two", "", "false", ""));
    await Until(e => e[0] == "STATE" && e[1] == "ready");
    var initiallyAway = new HashSet<string>();
    while (initiallyAway.Count < 2)
    {
        var item = await Until(e => e.Length == 7 && e[0] == "USER" && e[3] == "AwayPeer" && e[6] == "away");
        initiallyAway.Add(item[1]);
    }
    await ExpectPresence("OnlinePeer", "online");
    await Barrier();
    Volatile.Write(ref deferWhois, true);

    // Opening the PDA refreshes NAMES while WHOIS replies arrive later.
    // The confirmed Away state must survive every intermediate snapshot.
    for (int cycle = 0; cycle < 3; cycle++)
    {
        await Snapshot("#one", "away");
        await Snapshot("#two", "away");
    }
    if (baseline) throw new Exception("Baseline unexpectedly passed");

    // A full WHOIS response with no 301 confirms a real return to Online,
    // even if away-notify is unavailable.
    await WhoisRequest("AwayPeer", 2);
    await Irc(":fake.server 311 Tester AwayPeer user localhost * :AwayPeer");
    await Irc(":fake.server 318 Tester AwayPeer :End of WHOIS");
    await ExpectPresence("AwayPeer", "online");
    await WhoisRequest("OnlinePeer", 2);
    await Irc(":fake.server 318 Tester OnlinePeer :End of WHOIS");
    await Barrier();

    // An explicit AWAY is authoritative while an older WHOIS is pending.
    await Irc(":AwayPeer!user@localhost AWAY :Playing");
    await ExpectPresence("AwayPeer", "away");
    await Snapshot("#one", "away");
    await WhoisRequest("AwayPeer", 3);
    await Irc(":AwayPeer!user@localhost AWAY");
    await ExpectPresence("AwayPeer", "online");
    await Irc(":fake.server 301 Tester AwayPeer :stale Playing response");
    await Irc(":fake.server 318 Tester AwayPeer :End of WHOIS");
    await ExpectPresence("AwayPeer", "online");
    await Barrier();

    await Snapshot("#one", "online");
    await WhoisRequest("AwayPeer", 4);
    await Irc(":AwayPeer!user@localhost AWAY :Playing again");
    await ExpectPresence("AwayPeer", "away");
    await Irc(":fake.server 318 Tester AwayPeer :End of WHOIS without 301");
    await ExpectPresence("AwayPeer", "away");
    await Barrier();
    await Snapshot("#one", "away");
    await Snapshot("#two", "away");

    // A partial 301 must not leak into a snapshot before WHOIS completes.
    await WhoisRequest("OnlinePeer", 3);
    await Irc(":fake.server 301 Tester OnlinePeer :Playing");
    await Snapshot("#two", "away");
    await Irc(":fake.server 318 Tester OnlinePeer :End of WHOIS");
    await ExpectPresence("OnlinePeer", "away");
    await Irc(":OnlinePeer!user@localhost AWAY");
    await ExpectPresence("OnlinePeer", "online");
    await Barrier();

    // A nickname change retains confirmed presence and cancels the old query.
    await WhoisRequest("AwayPeer", 5);
    await Irc(":AwayPeer!user@localhost NICK :RenamedPeer");
    var renamed = await Until(e => e[0] == "NICK" && e[1] == "AwayPeer");
    if (renamed[2] != "RenamedPeer" || renamed[4] != "away")
        throw new Exception("Nickname change lost confirmed Away");
    checks++;
    Volatile.Write(ref names, "Tester RenamedPeer OnlinePeer");
    await Irc(":fake.server 318 Tester AwayPeer :old nickname response");
    await Snapshot("#one", "away", "RenamedPeer");
    await WhoisRequest("RenamedPeer", 1);
    await Irc(":fake.server 318 Tester RenamedPeer :End of WHOIS without 301");
    await ExpectPresence("RenamedPeer", "online");
    await Barrier();

    // QUIT cancels an in-flight query; stale replies cannot recreate the peer.
    await Snapshot("#one", "online", "RenamedPeer");
    await WhoisRequest("RenamedPeer", 2);
    await Irc(":RenamedPeer!user@localhost QUIT :test");
    var removed = new HashSet<string>();
    while (removed.Count < 2)
    {
        var item = await Until(e => e.Length == 7 && e[0] == "USER" &&
            e[2] == "remove" && e[3] == "RenamedPeer");
        removed.Add(item[1]);
        checks++;
    }
    await Irc(":fake.server 301 Tester RenamedPeer :stale Playing");
    await Irc(":fake.server 318 Tester RenamedPeer :stale End of WHOIS");
    await Barrier();
    await Irc(":RenamedPeer!user@localhost JOIN :#one");
    await Irc(":RenamedPeer!user@localhost JOIN :#two");
    await ExpectPresence("RenamedPeer", "online");
    await Snapshot("#two", "online", "RenamedPeer");
    await WhoisRequest("RenamedPeer", 3);
    await Irc(":fake.server 318 Tester RenamedPeer :End of WHOIS");
    await ExpectPresence("RenamedPeer", "online");
    await writer.WriteLineAsync(Encode("SET_PRESENCE", "away"));
    await OutgoingCommand("AWAY :" + expectedAway, 1);
    await writer.WriteLineAsync(Encode("SET_PRESENCE", "online"));
    await OutgoingCommand("AWAY", 2); // initial Online registration plus this return
    await writer.WriteLineAsync(Encode("SET_PRESENCE", "away"));
    await OutgoingCommand("AWAY :" + expectedAway, 2);
    if (received.Any(line => line == "AWAY :Playing GRA")) throw new Exception("Legacy hardcoded Away reason was sent");
    Console.WriteLine($"PASS: {checks} packaged IPC presence checks; snapshots, two channels, WHOIS/AWAY races, NICK/QUIT cleanup and configured Away reason. Logs: {runRoot}");
}
catch (Exception e) when (baseline && e.Message.Contains("expected away, got online"))
{
    Console.WriteLine("REPRODUCED original bridge bug: " + e.Message);
}
finally
{
    stop.Cancel();
    listener.Stop();
    if (!process.HasExited) process.Kill(true);
    await process.WaitForExitAsync();
    try { await serverTask; } catch (OperationCanceledException) { } catch (IOException) { } catch (SocketException) { }
}
