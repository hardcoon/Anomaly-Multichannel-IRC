using System;
using System.Diagnostics;
using System.IO;
using System.Net.Security;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Security.Authentication;
using System.Security.Cryptography.X509Certificates;
using System.Threading;
using System.Threading.Tasks;

namespace PfIrcBridge;

// Chat and the channel-free registration wizard use the same transport.
internal sealed class IrcConnection : IDisposable
{
    public Stream Stream { get; }
    private readonly TcpClient? tcp;
    private IrcConnection(Stream stream, TcpClient? tcp = null) { Stream = stream; this.tcp = tcp; }

    public static async Task<IrcConnection> OpenAsync(ConnectionProfile profile, string address,
        TimeSpan timeout, CancellationToken cancellationToken, Action<string>? stage = null,
        Func<string, string, Task>? status = null)
    {
        if (profile.IsWebSocket)
        {
            stage?.Invoke("websocket_handshake");
            if (status != null) await status("websocket", "Connecting to secure WebSocket.");
            var uri = new UriBuilder("wss", address, profile.Port, profile.WebSocketPath).Uri;
            var socket = new ClientWebSocket();
            socket.Options.AddSubProtocol("binary.ircv3.net");
            if (profile.EncodingName == "utf-8") socket.Options.AddSubProtocol("text.ircv3.net");
            socket.Options.AddSubProtocol("binary"); // Legacy IRC WebSocket servers.
            socket.Options.KeepAliveInterval = TimeSpan.FromSeconds(30);
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            deadline.CancelAfter(timeout);
            var timer = Stopwatch.StartNew();
            DiagnosticLog.Write("websocket_connect_start", $"server={address}:{profile.Port} path={profile.WebSocketPath} tls=true timeout_seconds={timeout.TotalSeconds:0}");
            try
            {
                // Certificate and hostname validation are performed by ClientWebSocket.
                // There is no configurable bypass and no fallback to ws:// or plaintext.
                await socket.ConnectAsync(uri, deadline.Token);
                DiagnosticLog.Write("websocket_ready", $"server={address}:{profile.Port} subprotocol={socket.SubProtocol ?? "legacy"} elapsed_ms={timer.ElapsedMilliseconds}");
                return new IrcConnection(new WebSocketIrcStream(socket, profile.EncodingName));
            }
            catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested && deadline.IsCancellationRequested)
            { socket.Dispose(); throw new TimeoutException("WebSocket handshake timed out."); }
            catch { socket.Dispose(); throw; }
        }

        stage?.Invoke("tcp_connect");
        var tcp = new TcpClient { NoDelay = true, SendTimeout = 10000, ReceiveTimeout = 0 };
        Stream? stream = null;
        try
        {
            var timer = Stopwatch.StartNew();
            DiagnosticLog.Write("tcp_connect_start", $"server={address}:{profile.Port} timeout_seconds={timeout.TotalSeconds:0}");
            await tcp.ConnectAsync(address, profile.Port).WaitAsync(timeout, cancellationToken);
            DiagnosticLog.Write("tcp_connected", $"server={address}:{profile.Port} remote={tcp.Client.RemoteEndPoint} address_family={tcp.Client.AddressFamily} elapsed_ms={timer.ElapsedMilliseconds}");
            stream = tcp.GetStream();
            if (profile.UseTls)
            {
                stage?.Invoke("tls_handshake");
                if (status != null) await status("tls", "Validating server certificate.");
                var ssl = new SslStream(stream, false);
                stream = ssl;
                using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                deadline.CancelAfter(timeout);
                timer.Restart();
                DiagnosticLog.Write("tls_handshake_start", $"target={address} protocols=Tls12,Tls13 revocation=Online timeout_seconds={timeout.TotalSeconds:0}");
                try
                {
                    await ssl.AuthenticateAsClientAsync(new SslClientAuthenticationOptions {
                        TargetHost = address, EnabledSslProtocols = SslProtocols.Tls12 | SslProtocols.Tls13,
                        CertificateRevocationCheckMode = X509RevocationMode.Online }, deadline.Token);
                }
                catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested && deadline.IsCancellationRequested)
                { throw new TimeoutException("TLS handshake timed out."); }
                if (!ssl.IsAuthenticated || !ssl.IsEncrypted) throw new AuthenticationException("TLS authentication did not complete.");
                DiagnosticLog.Write("tls_ready", $"protocol={ssl.SslProtocol} cipher={ssl.NegotiatedCipherSuite} elapsed_ms={timer.ElapsedMilliseconds} certificate_subject={ssl.RemoteCertificate?.Subject ?? "none"} certificate_expires={ssl.RemoteCertificate?.GetExpirationDateString() ?? "none"}");
            }
            return new IrcConnection(stream, tcp);
        }
        catch { stream?.Dispose(); tcp.Dispose(); throw; }
    }

    public void Dispose() { try { Stream.Dispose(); } finally { tcp?.Dispose(); } }
}
