using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace PfIrcBridge;

internal sealed class IpcEmitter : IDisposable
{
    private sealed record Delivery(long Order, DateTime CreatedUtc, string[] Fields, bool IsMessage);

    private sealed class Client
    {
        public readonly long Id;
        public readonly NamedPipeServerStream Pipe;
        public readonly Queue<Delivery> Control = new();
        public readonly SemaphoreSlim Wake = new(0, 1);
        public bool SnapshotPending = true;
        public long SnapshotThrough;
        public bool Overflow;

        public Client(long id, NamedPipeServerStream pipe)
        {
            Id = id;
            Pipe = pipe;
        }
    }

    private const int MaxBufferedMessages = 100;
    private const int MaxControlEvents = 4096;
    private static readonly TimeSpan MaxBufferedAge = TimeSpan.FromMinutes(5);
    private static readonly TimeSpan WriteTimeout = TimeSpan.FromSeconds(5);
    private readonly object gate = new();
    private readonly Queue<Delivery> messages = new();
    private Client? client;
    private long nextOrder;
    private int droppedExpired;
    private int droppedByLimit;
    private bool disposed;

    // The reader and this writer share the connection. Neither holds the
    // queue lock across I/O, so the IRC reader can always handle PING and EOF.
    public Task Attach(long id, NamedPipeServerStream pipe, string[] hello, CancellationToken cancellationToken)
    {
        var next = new Client(id, pipe);
        Client? previous;
        lock (gate)
        {
            if (disposed) throw new ObjectDisposedException(nameof(IpcEmitter));
            previous = client;
            client = next;
            next.Control.Enqueue(new Delivery(++nextOrder, DateTime.UtcNow, hello, false));
            if (previous != null) Signal(previous);
        }
        previous?.Pipe.Dispose();
        return WriteClientAsync(next, cancellationToken);
    }

    public bool IsAttached(long id)
    {
        lock (gate) return client?.Id == id;
    }

    public void Detach(long id)
    {
        Client? previous;
        lock (gate)
        {
            if (client?.Id != id) return;
            previous = client;
            client = null;
            Signal(previous);
        }
        previous.Pipe.Dispose();
    }

    public Task EmitAsync(string[] fields)
    {
        lock (gate)
        {
            if (disposed || fields.Length == 0) return Task.CompletedTask;
            if (fields[0] is "MESSAGE" or "PRIVATE_MESSAGE" or "NOTICE")
            {
                DateTime now = DateTime.UtcNow;
                PruneExpired(now);
                if (messages.Count == MaxBufferedMessages)
                {
                    messages.Dequeue();
                    droppedByLimit++;
                }
                messages.Enqueue(new Delivery(++nextOrder, now, fields, true));
            }
            else if (client != null && !client.Overflow)
            {
                if (client.Control.Count == MaxControlEvents) client.Overflow = true;
                else client.Control.Enqueue(new Delivery(++nextOrder, DateTime.UtcNow, fields, false));
            }
            if (client != null) Signal(client);
        }
        return Task.CompletedTask;
    }

    public void CompleteSnapshot(long id)
    {
        lock (gate)
        {
            if (client?.Id != id) return;
            // Everything queued for the snapshot goes before retained chat,
            // then new events return to their normal enqueue order.
            client.SnapshotThrough = nextOrder;
            client.SnapshotPending = false;
            Signal(client);
        }
    }

    private static void Signal(Client value)
    {
        if (value.Wake.CurrentCount == 0) value.Wake.Release();
    }

    private void PruneExpired(DateTime now)
    {
        DateTime cutoff = now - MaxBufferedAge;
        while (messages.TryPeek(out Delivery? delivery) && delivery.CreatedUtc < cutoff)
        {
            messages.Dequeue();
            droppedExpired++;
        }
    }

    private async Task WriteClientAsync(Client value, CancellationToken cancellationToken)
    {
        int replayed = 0;
        try
        {
            while (!cancellationToken.IsCancellationRequested)
            {
                Delivery? next;
                int expired = 0, overflow = 0, flushed = 0;
                lock (gate)
                {
                    if (client != value) return;
                    if (value.Overflow) throw new IOException("IPC control queue filled before the PDA could read it.");
                    PruneExpired(DateTime.UtcNow);
                    value.Control.TryPeek(out Delivery? control);
                    messages.TryPeek(out Delivery? message);
                    next = value.SnapshotPending ||
                        (control != null && (control.Order <= value.SnapshotThrough || message == null || control.Order < message.Order))
                        ? control : message;
                    if (!value.SnapshotPending && (next == null || next.Order > value.SnapshotThrough))
                    {
                        flushed = replayed;
                        expired = droppedExpired;
                        overflow = droppedByLimit;
                        replayed = droppedExpired = droppedByLimit = 0;
                    }
                }
                if (flushed != 0 || expired != 0 || overflow != 0)
                    DiagnosticLog.Write("ipc_backlog_flushed", $"client={value.Id} messages={flushed} dropped_expired={expired} dropped_limit={overflow}");
                if (next == null)
                {
                    await value.Wake.WaitAsync(cancellationToken);
                    continue;
                }

                using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                deadline.CancelAfter(WriteTimeout);
                byte[] line = Encoding.UTF8.GetBytes(Wire.Encode(next.Fields) + "\n");
                await value.Pipe.WriteAsync(line.AsMemory(), deadline.Token);
                lock (gate)
                {
                    if (client != value) return;
                    Queue<Delivery> queue = next.IsMessage ? messages : value.Control;
                    if (queue.TryPeek(out Delivery? head) && head == next) queue.Dequeue();
                    if (next.IsMessage && next.Order <= value.SnapshotThrough) replayed++;
                }
            }
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
        }
        catch (OperationCanceledException)
        {
            DiagnosticLog.Write("ipc_write_timeout", $"client={value.Id} timeout_seconds={WriteTimeout.TotalSeconds:0}");
        }
        catch (IOException error)
        {
            DiagnosticLog.Write("ipc_write_closed", $"client={value.Id} hresult=0x{error.HResult:X8}");
        }
        catch (ObjectDisposedException)
        {
        }
        finally
        {
            Detach(value.Id);
            value.Wake.Dispose();
        }
    }

    public void Dispose()
    {
        Client? previous;
        lock (gate)
        {
            disposed = true;
            previous = client;
            client = null;
            messages.Clear();
            if (previous != null) Signal(previous);
        }
        previous?.Pipe.Dispose();
    }
}
