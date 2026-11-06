using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace PfIrcBridge.Tests;

internal static class WebSocketTests
{
    private static int checks;
    private static void Check(bool value, string name) { if (!value) throw new Exception(name); checks++; }
    private static async Task Rejected<T>(Func<Task> action, string name) where T : Exception
    { try { await action(); } catch (T) { checks++; return; } throw new Exception(name); }

    private sealed class Socket : WebSocket
    {
        public readonly Queue<(byte[] Data, WebSocketMessageType Kind, bool End)> Incoming = new();
        public readonly List<(byte[] Data, WebSocketMessageType Kind)> Sent = new();
        private readonly string protocol;
        private int offset;
        public bool Aborted;
        public Socket(string protocol) { this.protocol = protocol; }
        public override string SubProtocol => protocol;
        public override WebSocketState State => Aborted ? WebSocketState.Aborted : WebSocketState.Open;
        public override WebSocketCloseStatus? CloseStatus => null;
        public override string CloseStatusDescription => null;
        public override void Abort() { Aborted = true; }
        public override void Dispose() { }
        public override Task CloseAsync(WebSocketCloseStatus code, string reason, CancellationToken token) => Task.CompletedTask;
        public override Task CloseOutputAsync(WebSocketCloseStatus code, string reason, CancellationToken token) => Task.CompletedTask;
        public override Task SendAsync(ArraySegment<byte> data, WebSocketMessageType kind, bool end, CancellationToken token)
        { token.ThrowIfCancellationRequested(); Check(end, "Outgoing frame was fragmented"); Sent.Add((data.ToArray(), kind)); return Task.CompletedTask; }
        public override async Task<WebSocketReceiveResult> ReceiveAsync(ArraySegment<byte> target, CancellationToken token)
        {
            token.ThrowIfCancellationRequested();
            if (Incoming.Count == 0) { await Task.Delay(Timeout.Infinite, token); throw new Exception("unreachable"); }
            var item = Incoming.Peek();
            int count = Math.Min(item.Data.Length - offset, target.Count);
            item.Data.AsSpan(offset, count).CopyTo(target.AsSpan());
            offset += count;
            bool consumed = offset == item.Data.Length;
            if (consumed) { Incoming.Dequeue(); offset = 0; }
            return new WebSocketReceiveResult(count, item.Kind, consumed && item.End);
        }
        public void Add(string value, WebSocketMessageType kind = WebSocketMessageType.Binary, bool end = true) => Incoming.Enqueue((Encoding.UTF8.GetBytes(value), kind, end));
    }

    public static async Task Main(string[] args)
    {
        if (args.Contains("--live")) { await Live(); return; }
        string id = Guid.NewGuid().ToString();
        for (int count = 1; count <= 16; count++)
        {
            var fields = new List<string> { "CONNECT", "irc.example.test", "6697", "true", "utf-8", "Tester", id, count.ToString() };
            for (int i = 0; i < count; i++) fields.AddRange(new[] { "#test" + i, "", "false", "" });
            Check(ConnectionProfile.TryParse(fields.ToArray(), out var tcp, out _) && tcp.Transport == "tcp" && tcp.WebSocketPath == "/", "Legacy profile changed");
            fields.AddRange(new[] { "wss", "/irc" });
            Check(ConnectionProfile.TryParse(fields.ToArray(), out var wss, out _) && wss.IsWebSocket && wss.WebSocketPath == "/irc", "Extended profile failed");
            Check(!tcp.EquivalentTo(wss), "TCP and WSS resumed the same connection");
            Check(!wss.EquivalentTo(wss with { WebSocketPath = "/other" }), "WSS path ignored on reconnect");
        }
        string[] legacy = { "CONNECT", "localhost", "6667", "false", "utf-8", "Tester", "#test", "", "false", "", id };
        Check(ConnectionProfile.TryParse(legacy, out var plain, out _) && !plain.UseTls, "Old single-channel IPC rejected");
        Check(ConnectionProfile.TryParse(legacy.Concat(new[] { "wss", "/" }).ToArray(), out var secure, out _) && secure.UseTls, "WSS permitted plaintext");
        Check(ConnectionProfile.TryRegistration(new[] { "REGISTRATION_CHECK", "primary", "localhost", "6697", "true", "utf-8", "Tester" }, out var reg, out _) && reg.Transport == "tcp", "Old registration IPC rejected");
        Check(ConnectionProfile.TryRegistration(new[] { "REGISTRATION_CHECK", "primary", "localhost", "7002", "false", "utf-8", "Tester", "wss", "/irc" }, out reg, out _) && reg.IsWebSocket && reg.UseTls, "WSS registration did not require TLS");
        foreach (string bad in new[] { "relative", "/a b", "/a\r\nNICK evil", "/?secret=x", "/#frag", "/\\host", new string('/', 1025) })
            Check(!ConnectionProfile.TryParse(legacy.Concat(new[] { "wss", bad }).ToArray(), out _, out _), "Invalid path accepted");
        Check(!ConnectionProfile.TryParse(legacy.Concat(new[] { "ws", "/" }).ToArray(), out _, out _), "Unencrypted ws transport accepted");

        foreach (int width in new[] { 1, 2, 3, 7, 1024 })
        {
            var socket = new Socket("binary.ircv3.net");
            string message = ":Nick!u@h PRIVMSG #test :Привет 😀 %\tтекст";
            byte[] data = Encoding.UTF8.GetBytes(message);
            socket.Incoming.Enqueue((data[..17], WebSocketMessageType.Binary, false));
            socket.Incoming.Enqueue((data[17..], WebSocketMessageType.Binary, true));
            using var stream = new WebSocketIrcStream(socket, "utf-8");
            var actual = new MemoryStream(); byte[] buffer = new byte[width];
            while (actual.Length < data.Length + 2) { int n = await stream.ReadAsync(buffer); actual.Write(buffer, 0, n); }
            Check(Encoding.UTF8.GetString(actual.ToArray()) == message + "\r\n", "Fragment or buffer boundary lost bytes");
            await stream.WriteAsync(Encoding.UTF8.GetBytes("PI"));
            Check(socket.Sent.Count == 0, "Partial line sent early");
            await stream.WriteAsync(Encoding.UTF8.GetBytes("NG :token\r\nPRIVMSG #test :" + message + "\r\n"));
            Check(socket.Sent.Count == 2 && Encoding.UTF8.GetString(socket.Sent[0].Data) == "PING :token", "CRLF framing changed");
            Check(socket.Sent.All(x => !x.Data.Contains((byte)10) && !x.Data.Contains((byte)13)), "CRLF leaked into WebSocket payload");
            stream.Dispose(); Check(socket.Aborted, "Disposal left a receive blocked");
        }
        Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
        var binary = new Socket("binary.ircv3.net");
        byte[] russian = Encoding.GetEncoding(1251).GetBytes("PRIVMSG #test :Привет");
        binary.Incoming.Enqueue((russian, WebSocketMessageType.Binary, true));
        using (var stream = new WebSocketIrcStream(binary, "windows-1251"))
        {
            using var reader = new StreamReader(stream, Encoding.GetEncoding(1251), false, 128, true);
            Check(await reader.ReadLineAsync() == "PRIVMSG #test :Привет", "CP1251 binary receive changed bytes");
            await stream.WriteAsync(russian.Concat(new byte[] { 13, 10 }).ToArray());
            Check(binary.Sent.Single().Data.SequenceEqual(russian), "CP1251 binary send changed bytes");
        }
        var text = new Socket("text.ircv3.net");
        byte[] emoji = Encoding.UTF8.GetBytes("PRIVMSG #test :😀");
        text.Incoming.Enqueue((emoji[..^2], WebSocketMessageType.Text, false)); text.Incoming.Enqueue((emoji[^2..], WebSocketMessageType.Text, true));
        using (var stream = new WebSocketIrcStream(text, "utf-8"))
        {
            using var reader = new StreamReader(stream, new UTF8Encoding(false, true), false, 128, true);
            Check(await reader.ReadLineAsync() == "PRIVMSG #test :😀", "UTF8 split inside codepoint failed");
            await stream.WriteAsync(emoji.Concat(new byte[] { 13, 10 }).ToArray());
            Check(text.Sent.Single().Kind == WebSocketMessageType.Text, "Text protocol sent binary frames");
        }
        foreach (string message in new[] { "PRIVMSG #test :one\r\nNICK fake", "one\0two", new string('x', WebSocketIrcStream.MaxLineBytes + 1) })
        {
            var socket = new Socket("binary.ircv3.net"); socket.Add(message);
            using var stream = new WebSocketIrcStream(socket, "utf-8");
            await Rejected<InvalidDataException>(async () => await stream.ReadAsync(new byte[16]), "Unbounded or multiline frame accepted");
        }
        var cancelled = new Socket("binary.ircv3.net");
        using (var stream = new WebSocketIrcStream(cancelled, "utf-8"))
        using (var stop = new CancellationTokenSource(50))
            await Rejected<OperationCanceledException>(async () => await stream.ReadAsync(new byte[16], stop.Token), "Receive ignored cancellation");

        await SaslFrames();
        await LoopbackFrames();
        await UntrustedCertificate();
        Console.WriteLine($"PASS WSS: {checks} checks; old IPC/config defaults, secure registration options, framing/fragmentation, UTF8/CP1251, bounds/cancellation, SASL frames, real WebSocket loopback and certificate rejection");
    }

    private static async Task LoopbackFrames()
    {
        // The plaintext URL is restricted to this loopback test. Production
        // profiles only accept wss; UntrustedCertificate checks its TLS boundary.
        var listener = new TcpListener(IPAddress.Loopback, 0); listener.Start();
        int port = ((IPEndPoint)listener.LocalEndpoint).Port;
        using var stop = new CancellationTokenSource(TimeSpan.FromSeconds(8));
        var received = new List<string>();
        Task server = Task.Run(async () => {
            using var tcp = await listener.AcceptTcpClientAsync().WaitAsync(stop.Token);
            using var stream = tcp.GetStream();
            var header = new StringBuilder(); byte[] one = new byte[1];
            while (!header.ToString().EndsWith("\r\n\r\n"))
            {
                if (await stream.ReadAsync(one, stop.Token) == 0 || header.Length > 8192) throw new IOException("Invalid upgrade");
                header.Append((char)one[0]);
            }
            Check(header.ToString().StartsWith("GET /irc HTTP/1.1"), "WSS path was lost");
            string key = header.ToString().Split("\r\n").Single(x => x.StartsWith("Sec-WebSocket-Key:", StringComparison.OrdinalIgnoreCase)).Split(':', 2)[1].Trim();
            string accept = Convert.ToBase64String(SHA1.HashData(Encoding.ASCII.GetBytes(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11")));
            await stream.WriteAsync(Encoding.ASCII.GetBytes("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + accept + "\r\nSec-WebSocket-Protocol: binary.ircv3.net\r\n\r\n"), stop.Token);
            using var socket = WebSocket.CreateFromStream(stream, true, "binary.ircv3.net", TimeSpan.FromSeconds(30));
            byte[] ping = Encoding.UTF8.GetBytes("PING :loopback");
            await socket.SendAsync(ping.AsMemory(0, 5), WebSocketMessageType.Binary, false, stop.Token);
            await socket.SendAsync(ping.AsMemory(5), WebSocketMessageType.Binary, true, stop.Token);
            byte[] frame = new byte[1024];
            for (int i = 0; i < 3; i++)
            {
                var result = await socket.ReceiveAsync(frame, stop.Token);
                Check(result.EndOfMessage && result.MessageType == WebSocketMessageType.Binary, "Outgoing IRC line split on the network");
                received.Add(Encoding.UTF8.GetString(frame, 0, result.Count));
            }
        });
        try
        {
            using var socket = new ClientWebSocket(); socket.Options.AddSubProtocol("binary.ircv3.net");
            await socket.ConnectAsync(new Uri($"ws://127.0.0.1:{port}/irc"), stop.Token);
            using var stream = new WebSocketIrcStream(socket, "utf-8");
            using var reader = new StreamReader(stream, new UTF8Encoding(false), false, 128, true);
            using var writer = new StreamWriter(stream, new UTF8Encoding(false), 128, true) { NewLine="\r\n", AutoFlush=true };
            Check(await reader.ReadLineAsync().WaitAsync(stop.Token) == "PING :loopback", "Real fragmented WebSocket message lost");
            await writer.WriteLineAsync("PONG :loopback"); await writer.WriteLineAsync("PRIVMSG #test :Привет 😀"); await writer.WriteLineAsync("QUIT :done");
            await server;
            Check(received.SequenceEqual(new[] {"PONG :loopback", "PRIVMSG #test :Привет 😀", "QUIT :done"}), "Real WebSocket framing changed IRC messages");
        }
        finally { listener.Stop(); }
    }

    private static async Task SaslFrames()
    {
        var socket = new Socket("binary.ircv3.net");
        foreach (string line in new[] { ":test CAP * LS :sasl=PLAIN away-notify", ":test CAP Tester ACK :sasl away-notify", "AUTHENTICATE +", ":test 903 Tester :SASL authentication successful" }) socket.Add(line);
        using var stream = new WebSocketIrcStream(socket, "utf-8");
        using var reader = new StreamReader(stream, new UTF8Encoding(false), false, 128, true);
        using var writer = new StreamWriter(stream, new UTF8Encoding(false), 128, true) { NewLine = "\r\n", AutoFlush = true };
        bool accepted = false;
        var auth = new SaslAuthenticator(new SaslCredentials("Tester", "dummy-test-password", false),
            (line, _) => writer.WriteLineAsync(line), () => { accepted = true; return Task.CompletedTask; });
        for (int i = 0; i < 4; i++) { Check(IrcMessage.TryParse(await reader.ReadLineAsync(), out var msg), "Bad SASL fixture"); await auth.HandleAsync(msg, CancellationToken.None); }
        Check(accepted && auth.Complete && Encoding.UTF8.GetString(socket.Sent.Last().Data) == "CAP END", "SASL did not finish over WebSocket frames");
        Check(!socket.Sent.Any(x => Encoding.UTF8.GetString(x.Data).StartsWith("PRIVMSG")), "SASL entered chat path");
    }

    private static async Task UntrustedCertificate()
    {
        using var rsa = RSA.Create(2048);
        var request = new CertificateRequest("CN=localhost", rsa, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        var names = new SubjectAlternativeNameBuilder(); names.AddDnsName("localhost"); request.CertificateExtensions.Add(names.Build());
        using var cert = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddMinutes(-1), DateTimeOffset.UtcNow.AddDays(1));
        var listener = new TcpListener(IPAddress.Loopback, 0); listener.Start();
        int port = ((IPEndPoint)listener.LocalEndpoint).Port;
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(8));
        var server = Task.Run(async () => {
            using var client = await listener.AcceptTcpClientAsync().WaitAsync(deadline.Token);
            using var ssl = new SslStream(client.GetStream());
            try { await ssl.AuthenticateAsServerAsync(new SslServerAuthenticationOptions { ServerCertificate = cert, EnabledSslProtocols = SslProtocols.Tls12 }, deadline.Token); await ssl.ReadAsync(new byte[4096], deadline.Token); }
            catch (Exception e) when (e is AuthenticationException or IOException or OperationCanceledException) { }
        });
        try
        {
            var profile = new ConnectionProfile("localhost", port, true, "utf-8", "Tester", Array.Empty<ChannelProfile>(), Guid.NewGuid(), "wss");
            bool rejected = false;
            try { using var connection = await IrcConnection.OpenAsync(profile, "localhost", TimeSpan.FromSeconds(5), deadline.Token); }
            catch (AuthenticationException) { rejected = true; }
            catch (IOException) { rejected = true; } // Schannel can close an untrusted handshake with EOF.
            Check(rejected, "Untrusted WSS TLS connection accepted");
        }
        finally { listener.Stop(); await server; }
    }

    private static async Task Live()
    {
        using var stop = new CancellationTokenSource(TimeSpan.FromSeconds(25));
        string nick = "IrcTest" + Guid.NewGuid().ToString("N")[..8];
        var profile = new ConnectionProfile("irc.hybridirc.com", 7002, true, "utf-8", nick, Array.Empty<ChannelProfile>(), Guid.NewGuid(), "wss");
        try
        {
            using var connection = await IrcConnection.OpenAsync(profile, profile.Address, TimeSpan.FromSeconds(15), stop.Token);
            using var reader = new StreamReader(connection.Stream, profile.CreateEncoding(), false, 4096, true);
            using var writer = new StreamWriter(connection.Stream, profile.CreateEncoding(), 4096, true) { NewLine = "\r\n", AutoFlush = true };
            await writer.WriteLineAsync("NICK " + nick); await writer.WriteLineAsync("USER anomaly_test 0 * :Local WSS connectivity test");
            while (true)
            {
                var line = await reader.ReadLineAsync().WaitAsync(stop.Token);
                if (line == null) throw new IOException("Server closed before welcome");
                if (line.StartsWith("PING ")) await writer.WriteLineAsync("PONG " + line[5..]);
                if (IrcMessage.TryParse(line, out var message) && message.Command == "001")
                { await writer.WriteLineAsync("QUIT :Local WSS test complete"); Console.WriteLine("PASS LIVE WSS: certificate validated and guest 001 received; no channels joined"); return; }
            }
        }
        catch (Exception error)
        { for (Exception e = error; e != null; e = e.InnerException) Console.WriteLine(e.GetType().Name + ": " + e.Message); Environment.ExitCode = 2; }
    }
}
