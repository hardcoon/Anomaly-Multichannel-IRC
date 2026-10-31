using System;
using System.IO;
using System.Linq;
using System.Net.WebSockets;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace PfIrcBridge;

// Bounded IRC line framing over message-oriented WebSockets. Existing IRC/SASL
// readers keep their CRLF stream interface; CRLF is removed from outgoing frames.
internal sealed class WebSocketIrcStream : Stream
{
    internal const int MaxLineBytes = 16384;
    private readonly WebSocket socket;
    private readonly bool textMode, legacy, allowText;
    private readonly byte[] incoming = new byte[MaxLineBytes + 2], outgoing = new byte[MaxLineBytes + 2];
    private readonly UTF8Encoding strictUtf8 = new(false, true);
    private int readPosition, readLength, writeLength;
    private bool ended, disposed;

    internal WebSocketIrcStream(WebSocket socket, string encodingName)
    {
        this.socket = socket;
        allowText = encodingName == "utf-8";
        textMode = socket.SubProtocol == "text.ircv3.net";
        legacy = socket.SubProtocol is null or "" or "binary";
        if (textMode && encodingName != "utf-8") throw new InvalidDataException("Text WebSocket requires UTF-8.");
        if (!textMode && !legacy && socket.SubProtocol != "binary.ircv3.net")
            throw new InvalidDataException("Unsupported IRC WebSocket subprotocol.");
    }

    public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default)
    {
        if (disposed) throw new ObjectDisposedException(nameof(WebSocketIrcStream));
        if (buffer.Length == 0 || ended) return 0;
        while (readPosition == readLength)
        {
            int count = 0;
            WebSocketMessageType? kind = null;
            while (true)
            {
                if (count >= MaxLineBytes + 1) throw new InvalidDataException("IRC WebSocket message is too long.");
                var result = await socket.ReceiveAsync(incoming.AsMemory(count, MaxLineBytes + 1 - count), cancellationToken);
                if (result.MessageType == WebSocketMessageType.Close)
                {
                    ended = true;
                    if (count != 0) throw new IOException("WebSocket closed during an IRC message.");
                    return 0;
                }
                if (kind.HasValue && kind.Value != result.MessageType) throw new InvalidDataException("WebSocket fragment type changed.");
                kind = result.MessageType;
                count += result.Count;
                if (result.EndOfMessage) break;
            }
            if ((!legacy && kind != (textMode ? WebSocketMessageType.Text : WebSocketMessageType.Binary)) ||
                (kind != WebSocketMessageType.Text && kind != WebSocketMessageType.Binary))
                throw new InvalidDataException("Invalid IRC WebSocket message type.");
            if (kind == WebSocketMessageType.Text)
            {
                if (!allowText) throw new InvalidDataException("This encoding requires binary WebSocket messages.");
                strictUtf8.GetCharCount(incoming, 0, count);
            }
            if (legacy) while (count > 0 && (incoming[count - 1] == 13 || incoming[count - 1] == 10)) count--;
            if (count > MaxLineBytes) throw new InvalidDataException("IRC WebSocket line is too long.");
            for (int i = 0; i < count; i++)
                if (incoming[i] is 0 or 10 or 13) throw new InvalidDataException("IRC WebSocket message contains an embedded line break.");
            if (count == 0) continue;
            incoming[count++] = 13; incoming[count++] = 10;
            readPosition = 0; readLength = count;
        }
        int copied = Math.Min(buffer.Length, readLength - readPosition);
        incoming.AsMemory(readPosition, copied).CopyTo(buffer);
        readPosition += copied;
        return copied;
    }

    public override async ValueTask WriteAsync(ReadOnlyMemory<byte> buffer, CancellationToken cancellationToken = default)
    {
        if (disposed) throw new ObjectDisposedException(nameof(WebSocketIrcStream));
        // StreamWriter is serialized by each session's existing send lock.
        for (int i = 0; i < buffer.Length; i++)
        {
            byte value = buffer.Span[i];
            if (writeLength >= outgoing.Length) throw new InvalidDataException("Outgoing IRC line is too long.");
            outgoing[writeLength++] = value;
            if (value != 10) continue;
            if (writeLength < 2 || outgoing[writeLength - 2] != 13) throw new InvalidDataException("IRC line requires CRLF.");
            int length = writeLength - 2;
            if (length == 0 || outgoing.Take(length).Any(b => b is 0 or 10 or 13))
                throw new InvalidDataException("Invalid outgoing IRC line.");
            if (textMode) strictUtf8.GetCharCount(outgoing, 0, length);
            await socket.SendAsync(outgoing.AsMemory(0, length), textMode ? WebSocketMessageType.Text : WebSocketMessageType.Binary, true, cancellationToken);
            writeLength = 0;
        }
    }

    public override Task<int> ReadAsync(byte[] buffer, int offset, int count, CancellationToken cancellationToken) => ReadAsync(buffer.AsMemory(offset, count), cancellationToken).AsTask();
    public override Task WriteAsync(byte[] buffer, int offset, int count, CancellationToken cancellationToken) => WriteAsync(buffer.AsMemory(offset, count), cancellationToken).AsTask();
    public override int Read(byte[] buffer, int offset, int count) => ReadAsync(buffer, offset, count, CancellationToken.None).GetAwaiter().GetResult();
    public override void Write(byte[] buffer, int offset, int count) => WriteAsync(buffer, offset, count, CancellationToken.None).GetAwaiter().GetResult();
    public override void Flush() { }
    public override Task FlushAsync(CancellationToken cancellationToken) => Task.CompletedTask;
    protected override void Dispose(bool disposing)
    {
        if (!disposed) { disposed = true; socket.Abort(); socket.Dispose(); }
        base.Dispose(disposing);
    }
    public override bool CanRead => !disposed;
    public override bool CanWrite => !disposed;
    public override bool CanSeek => false;
    public override long Length => throw new NotSupportedException();
    public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
    public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
    public override void SetLength(long value) => throw new NotSupportedException();
}
