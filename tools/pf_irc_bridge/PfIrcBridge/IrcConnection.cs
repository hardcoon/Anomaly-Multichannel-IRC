using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography.X509Certificates;
using System.Threading;
using System.Threading.Tasks;

namespace PfIrcBridge;

// Chat and registration share an explicit address-family policy, including WSS.
internal sealed class IrcConnection : IDisposable
{
    public Stream Stream { get; }
    private readonly TcpClient tcp;
    private IrcConnection(Stream stream, TcpClient tcp) { Stream = stream; this.tcp = tcp; }

    internal static async Task<TcpClient> ConnectTcpAsync(string host, int port, bool useIpv6,
        TimeSpan timeout, CancellationToken cancellationToken)
    {
        var clock = Stopwatch.StartNew();
        IPAddress[] resolved = IPAddress.TryParse(host, out var literal) ? new[] { literal } :
            await Dns.GetHostAddressesAsync(host).WaitAsync(timeout, cancellationToken);
        var addresses = resolved.Select(ip => ip.IsIPv4MappedToIPv6 ? ip.MapToIPv4() : ip)
            .Where(ip => ip.AddressFamily == AddressFamily.InterNetwork ||
                (useIpv6 && ip.AddressFamily == AddressFamily.InterNetworkV6))
            .Distinct().OrderBy(ip => ip.AddressFamily == AddressFamily.InterNetworkV6 ? 0 : 1).ToArray();
        DiagnosticLog.Write("network_address_policy", $"host={host} mode={(useIpv6 ? "ipv4_ipv6" : "ipv4")} addresses={string.Join(',', addresses.Select(ip => ip.ToString()))}");
        if (addresses.Length == 0) throw new SocketException((int)SocketError.AddressFamilyNotSupported);
        Exception? lastError = null;
        for (int i = 0; i < addresses.Length; i++)
        {
            cancellationToken.ThrowIfCancellationRequested();
            double remaining = timeout.TotalMilliseconds - clock.Elapsed.TotalMilliseconds;
            if (remaining <= 0) throw new TimeoutException("Server connection timed out.");
            TimeSpan attemptTimeout = TimeSpan.FromMilliseconds(Math.Max(1, remaining / (addresses.Length - i)));
            TcpClient? candidate = null;
            try
            {
                IPAddress ip = addresses[i];
                candidate = new TcpClient(ip.AddressFamily) { NoDelay = true, SendTimeout = 10000, ReceiveTimeout = 0 };
                if (ip.AddressFamily == AddressFamily.InterNetworkV6) candidate.Client.DualMode = false;
                DiagnosticLog.Write("tcp_address_attempt", $"host={host} address={ip} port={port} address_family={ip.AddressFamily}");
                await candidate.ConnectAsync(ip, port).WaitAsync(attemptTimeout, cancellationToken);
                DiagnosticLog.Write("tcp_connected", $"server={host}:{port} remote={candidate.Client.RemoteEndPoint} address_family={candidate.Client.AddressFamily} elapsed_ms={clock.ElapsedMilliseconds}");
                return candidate;
            }
            catch (Exception error) when (error is SocketException || error is TimeoutException)
            {
                candidate?.Dispose(); lastError = error;
                DiagnosticLog.Write("tcp_address_failed", $"host={host} address={addresses[i]} socket_error={(error is SocketException se ? se.SocketErrorCode.ToString() : "Timeout")} remaining_addresses={addresses.Length-i-1}");
            }
            catch { candidate?.Dispose(); throw; }
        }
        throw lastError ?? new IOException("No usable server address.");
    }

    public static async Task<IrcConnection> OpenAsync(ConnectionProfile profile, string address,
        TimeSpan timeout, CancellationToken cancellationToken, Action<string>? stage = null,
        Func<string, string, Task>? status = null)
    {
        TcpClient? tcp = null; Stream? stream = null;
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(timeout);
        try
        {
            stage?.Invoke("tcp_connect");
            if (profile.IsWebSocket && status != null) await status("websocket", "Connecting to secure WebSocket.");
            DiagnosticLog.Write("tcp_connect_start", $"server={address}:{profile.Port} mode={(profile.UseIpv6 ? "ipv4_ipv6" : "ipv4")} timeout_seconds={timeout.TotalSeconds:0}");
            tcp = await ConnectTcpAsync(address, profile.Port, profile.UseIpv6, timeout, deadline.Token);
            stream = tcp.GetStream();
            if (profile.UseTls)
            {
                stage?.Invoke("tls_handshake");
                if (status != null) await status("tls", "Validating server certificate.");
                var ssl = new SslStream(stream, false); stream = ssl;
                var timer = Stopwatch.StartNew();
                DiagnosticLog.Write("tls_handshake_start", $"target={address} protocols=Tls12,Tls13 revocation=Online timeout_seconds={timeout.TotalSeconds:0}");
                await ssl.AuthenticateAsClientAsync(new SslClientAuthenticationOptions {
                    TargetHost = address, EnabledSslProtocols = SslProtocols.Tls12 | SslProtocols.Tls13,
                    CertificateRevocationCheckMode = X509RevocationMode.Online }, deadline.Token);
                if (!ssl.IsAuthenticated || !ssl.IsEncrypted) throw new AuthenticationException("TLS authentication did not complete.");
                DiagnosticLog.Write("tls_ready", $"protocol={ssl.SslProtocol} cipher={ssl.NegotiatedCipherSuite} elapsed_ms={timer.ElapsedMilliseconds} certificate_subject={ssl.RemoteCertificate?.Subject ?? "none"}");
            }
            if (profile.IsWebSocket)
            {
                stage?.Invoke("websocket_handshake");
                var uri = new UriBuilder("wss", address, profile.Port, profile.WebSocketPath).Uri;
                DiagnosticLog.Write("websocket_connect_start", $"server={address}:{profile.Port} path={profile.WebSocketPath} mode={(profile.UseIpv6 ? "ipv4_ipv6" : "ipv4")} tls=true");
                var socket = await WebSocketUpgrade.OpenAsync(stream, uri, profile.EncodingName == "utf-8", deadline.Token);
                stream = new WebSocketIrcStream(socket, profile.EncodingName);
                DiagnosticLog.Write("websocket_ready", $"server={address}:{profile.Port} subprotocol={socket.SubProtocol ?? "legacy"} remote={tcp.Client.RemoteEndPoint} address_family={tcp.Client.AddressFamily}");
            }
            return new IrcConnection(stream, tcp);
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested && deadline.IsCancellationRequested)
        { stream?.Dispose(); tcp?.Dispose(); throw new TimeoutException("Server connection timed out."); }
        catch { stream?.Dispose(); tcp?.Dispose(); throw; }
    }

    public void Dispose() { try { Stream.Dispose(); } finally { tcp.Dispose(); } }
}
