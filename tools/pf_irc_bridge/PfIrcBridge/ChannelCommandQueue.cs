using System;
using System.Collections.Generic;

namespace PfIrcBridge;

internal enum ChannelCommandKind { Guard, Join, Modes }

internal sealed record ChannelCommand(ChannelRuntime Channel, int Generation, ChannelCommandKind Kind);

// Never sleep on the socket reader. A small initial burst is followed by
// two channel commands per second; ChanServ INFO also has its own spacing.
internal sealed class ChannelCommandQueue
{
    internal const int ConcurrentChannels = 4;
    private const double Burst = 4;
    private static readonly TimeSpan Refill = TimeSpan.FromMilliseconds(500);
    private readonly Func<DateTime> clock;
    private readonly Queue<ChannelCommand> guards = new();
    private readonly Queue<ChannelCommand> joins = new();
    private readonly Queue<ChannelCommand> modes = new();
    private double tokens = Burst;
    private DateTime refilledAt;
    private DateTime nextGuard = DateTime.MinValue;

    internal DateTime Now => clock();

    internal ChannelCommandQueue(Func<DateTime>? clock = null)
    {
        this.clock = clock ?? (() => DateTime.UtcNow);
        refilledAt = Now;
    }

    internal void Clear()
    {
        guards.Clear(); joins.Clear(); modes.Clear();
        tokens = Burst; refilledAt = Now; nextGuard = DateTime.MinValue;
    }

    internal void Enqueue(ChannelRuntime channel, ChannelCommandKind kind)
    {
        var command = new ChannelCommand(channel, channel.WorkGeneration, kind);
        (kind == ChannelCommandKind.Guard ? guards : kind == ChannelCommandKind.Join ? joins : modes).Enqueue(command);
    }

    internal bool TryTake(Func<ChannelCommand, bool> valid, out ChannelCommand? command)
    {
        Prune(guards, valid); Prune(joins, valid); Prune(modes, valid);
        DateTime now = Now;
        tokens = Math.Min(Burst, tokens + Math.Max(0, (now - refilledAt).TotalMilliseconds) / Refill.TotalMilliseconds);
        refilledAt = now;
        command = null;
        if (tokens < 1) return false;
        Queue<ChannelCommand>? queue = joins.Count > 0 ? joins :
            guards.Count > 0 && now >= nextGuard ? guards : modes.Count > 0 ? modes : null;
        if (queue == null) return false;
        command = queue.Dequeue();
        tokens--;
        if (command.Kind == ChannelCommandKind.Guard) nextGuard = now + Refill;
        return true;
    }

    private static void Prune(Queue<ChannelCommand> queue, Func<ChannelCommand, bool> valid)
    {
        while (queue.Count > 0 && !valid(queue.Peek())) queue.Dequeue();
    }
}
