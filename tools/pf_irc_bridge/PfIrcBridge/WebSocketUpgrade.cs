using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace PfIrcBridge;

// Upgrade the existing TLS stream. Managed WebSocket owns framing and ping/pong;
// it cannot open a second socket outside the selected address-family policy.
internal static class WebSocketUpgrade
{
    internal static async Task<WebSocket> OpenAsync(Stream stream, Uri uri, bool utf8, CancellationToken token)
    {
        string key = Convert.ToBase64String(RandomNumberGenerator.GetBytes(16));
        string[] protocols = utf8 ? new[] { "binary.ircv3.net", "text.ircv3.net", "binary" } : new[] { "binary.ircv3.net", "binary" };
        string request = $"GET {uri.PathAndQuery} HTTP/1.1\r\nHost: {uri.Authority}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Protocol: {string.Join(", ", protocols)}\r\n\r\n";
        await stream.WriteAsync(Encoding.ASCII.GetBytes(request), token);
        byte[] header = new byte[8192], one = new byte[1]; int length = 0;
        while (true)
        {
            if (length == header.Length) throw new WebSocketException("WebSocket response headers exceed the limit.");
            if (await stream.ReadAsync(one, token) == 0) throw new WebSocketException("Server closed during WebSocket upgrade.");
            header[length++] = one[0];
            if (length >= 4 && header[length-4] == 13 && header[length-3] == 10 && header[length-2] == 13 && header[length-1] == 10) break;
        }
        string[] lines = Encoding.ASCII.GetString(header, 0, length).Split("\r\n");
        string[] status = lines[0].Split(' ', 3);
        if (status.Length < 2 || status[0] != "HTTP/1.1" || status[1] != "101") throw new WebSocketException("Server refused WebSocket upgrade.");
        var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (string line in lines.Skip(1).Where(value => value.Length != 0))
        {
            int colon = line.IndexOf(':');
            if (colon <= 0 || char.IsWhiteSpace(line[0]) || line.Any(c => char.IsControl(c) && c != '\t')) throw new WebSocketException("Invalid WebSocket header.");
            string name = line[..colon], value = line[(colon+1)..].Trim();
            if (name.Any(c => c <= 32 || c >= 127 || "()<>@,;:\\\"/[]?={}".Contains(c))) throw new WebSocketException("Invalid WebSocket header name.");
            if (!headers.TryAdd(name, value))
            {
                if (name.StartsWith("Sec-WebSocket-", StringComparison.OrdinalIgnoreCase)) throw new WebSocketException("Duplicate WebSocket security header.");
                headers[name] += "," + value;
            }
        }
        string expected = Convert.ToBase64String(SHA1.HashData(Encoding.ASCII.GetBytes(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11")));
        if (!headers.TryGetValue("Upgrade", out string? upgrade) || !upgrade.Equals("websocket", StringComparison.OrdinalIgnoreCase) ||
            !headers.TryGetValue("Connection", out string? connection) || !connection.Split(',').Any(value => value.Trim().Equals("Upgrade", StringComparison.OrdinalIgnoreCase)) ||
            !headers.TryGetValue("Sec-WebSocket-Accept", out string? accept) || accept != expected)
            throw new WebSocketException("WebSocket upgrade validation failed.");
        if (headers.TryGetValue("Sec-WebSocket-Extensions", out string? extensions) && extensions.Length != 0)
            throw new WebSocketException("Server returned unrequested WebSocket extensions.");
        headers.TryGetValue("Sec-WebSocket-Protocol", out string? protocol);
        if (protocol != null && !protocols.Contains(protocol)) throw new WebSocketException("Server selected an unrequested IRC subprotocol.");
        return WebSocket.CreateFromStream(stream, false, protocol, TimeSpan.FromSeconds(30));
    }
}
