namespace PfIrcBridge;

internal sealed record ChannelProfile(string Name, string Key, bool RequireRegisteredChannel, string RequiredModes);
