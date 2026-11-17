using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net.Security;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Security.Authentication;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace PfIrcBridge;

internal sealed class IrcSession : IAsyncDisposable
{
	private static readonly TimeSpan WelcomeTimeout = TimeSpan.FromSeconds(30);
	private static readonly TimeSpan WriteTimeout = TimeSpan.FromSeconds(10);

	private sealed class WhoisPresence
	{
		public bool Away;
		public bool LiveUpdated;
	}

	private readonly ConnectionProfile profile;
	private readonly Encoding encoding;

	private readonly BridgeSettings settings;

	private readonly IReadOnlyList<string> serverSequence;

	private readonly Func<string[], Task> emit;
	private readonly SaslCredentials? credentials;
	private readonly Func<Task>? onAuthenticated;
	private SaslAuthenticator? sasl;

	private readonly CancellationTokenSource stop = new CancellationTokenSource();

	private readonly SemaphoreSlim sendLock = new SemaphoreSlim(1, 1);
	private readonly SemaphoreSlim channelPumpLock = new SemaphoreSlim(1, 1);
	private readonly ChannelCommandQueue channelCommands;

	private readonly object channelLock = new object();

	private readonly object presenceDebounceLock = new object();

	private readonly Dictionary<string, ChannelRuntime> channels = new Dictionary<string, ChannelRuntime>(StringComparer.OrdinalIgnoreCase);

	private readonly ConcurrentDictionary<string, Participant> participants = new(StringComparer.OrdinalIgnoreCase);

	private readonly Queue<ChannelRuntime> joinQueue = new();
	private sealed record GuardInfoRequest(ChannelRuntime Channel, int Generation, DateTime Expires);
	private readonly List<GuardInfoRequest> guardInfoRequests = new();

	private readonly LinkedList<string> whoisQueue = new LinkedList<string>();

	private readonly HashSet<string> whoisPending = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

	private readonly Dictionary<string, WhoisPresence> whoisPresence = new Dictionary<string, WhoisPresence>(StringComparer.OrdinalIgnoreCase);

	private Task? runTask;

	private volatile Stream? writer;

	private string currentNick;

	// INFO is a multiline private NOTICE response. Registration can be
	// confirmed by its header, but its remaining fields still belong to our
	// internal request even after the next channel starts verification.
	private int guardInfoRepliesPending;

	private DateTime guardInfoReplyDeadline = DateTime.MinValue;

	private bool registered;

	private bool ready;

	private string lastState = "starting";

	private string lastStateDetail = string.Empty;
	private string lastFailureCode = string.Empty;

	private volatile bool desiredAway;

	private bool? lastPresenceSent;

	private bool? pendingPresence;

	private CancellationTokenSource? presenceDebounceStop;

	private bool hasBeenReady;

	private DateTime readySinceUtc = DateTime.MinValue;

	private string activeServerAddress = string.Empty;

	private string connectionStage = "idle";

	private volatile bool stopping;

	public bool IsFinished => runTask?.IsCompleted ?? false;

	public IrcSession(ConnectionProfile profile, BridgeSettings settings, Func<string[], Task> emit)
		: this(profile, settings, emit, null, null) { }

	public IrcSession(ConnectionProfile profile, BridgeSettings settings, Func<string[], Task> emit,
		SaslCredentials? credentials, Func<Task>? onAuthenticated, Func<DateTime>? channelClock = null)
	{
		this.profile = profile;
		encoding = profile.CreateEncoding();
		this.settings = settings;
		this.emit = emit;
		this.credentials = credentials;
		this.onAuthenticated = onAuthenticated;
		channelCommands = new ChannelCommandQueue(channelClock);
		serverSequence = settings.ResolveServerSequence(profile.Address);
		currentNick = profile.Nick;
		foreach (ChannelProfile channel in profile.Channels)
		{
			channels[channel.Name] = new ChannelRuntime(channel);
		}
		DiagnosticLog.Write("session_created", $"server={profile.Address}:{profile.Port} transport={profile.Transport} tls={profile.UseTls} channels={string.Join(',', profile.Channels.Select((ChannelProfile value) => value.Name))} requested_nick={profile.Nick} failover_enabled={settings.FailoverEnabled} server_sequence={string.Join(',', serverSequence)}");
	}

	public void Start()
	{
		runTask = RunAsync(stop.Token);
	}

	public bool MatchesProfile(ConnectionProfile candidate)
	{
		return profile.EquivalentTo(candidate);
	}

	public bool MatchesCredentials(SaslCredentials? candidate) => credentials == null
		? candidate == null : credentials.Matches(candidate);

	public async Task EmitResumeSnapshotAsync()
	{
		if (IsFinished || lastFailureCode.Length != 0)
		{
			if (lastFailureCode.Length != 0)
				await emit(new[] { "ERROR", lastFailureCode, lastStateDetail });
			await emit(new[] { "SESSION", "none" });
			return;
		}
		await emit(new string[8]
		{
			"SESSION",
			"active",
			profile.Nick,
			currentNick,
			lastState,
			lastStateDetail,
			ready ? "true" : "false",
			credentials == null || registered || hasBeenReady ? "true" : "false"
		});
		ChannelRuntime[] array = ChannelSnapshot();
		bool connected = registered;
		foreach (ChannelRuntime channel in array)
		{
			await emit(new[]
			{
				"CHANNEL_STATE", channel.Definition.Name, connected ? channel.State : "connecting",
				connected ? channel.Detail : string.Empty
			});
			if (connected && channel.Topic.Length != 0)
			{
				await emit(new string[3]
				{
					"TOPIC",
					channel.Definition.Name,
					channel.Topic
				});
			}
			await EmitUsersSnapshotAsync(channel, connected);
		}
	}

	public Task SendChatAsync(string text)
	{
		return SendChannelAsync(profile.Channels[0].Name, text);
	}

	public async Task SendChannelAsync(string channelName, string text)
	{
		text = SanitizeText(text).Trim();
		ChannelRuntime channel = FindChannel(channelName);
		if (channel == null || !channel.Ready || writer == null)
		{
			await emit(new string[4] { "CHANNEL_ERROR", channelName, "channel_not_ready", "Channel is not ready." });
		}
		else if (text.Length != 0)
		{
			text = TruncateEncoded(text, profile.CreateEncoding(), 340);
			await SendRawAsync("PRIVMSG " + channel.Definition.Name + " :" + text, stop.Token);
			await emit(new string[6]
			{
				"MESSAGE",
				channel.Definition.Name,
				currentNick,
				"install:" + profile.InstallId.ToString("D"),
				text,
				"true"
			});
		}
	}

	public async Task SendPrivateAsync(string target, string text)
	{
		target = target.Trim();
		text = SanitizeText(text).Trim();
		if (!registered || writer == null)
		{
			await emit(new string[3] { "ERROR", "not_connected", "Chat is not connected." });
		}
		else if (!ConnectionProfile.IsValidNick(target))
		{
			await emit(new string[3] { "ERROR", "private_target_invalid", "Private-message target is invalid." });
		}
		else if (text.Length != 0)
		{
			text = TruncateEncoded(text, profile.CreateEncoding(), 340);
			await SendRawAsync("PRIVMSG " + target + " :" + text, stop.Token);
			Participant value;
			Participant participant = (participants.TryGetValue(target, out value) ? value : new Participant
			{
				Nick = target
			});
			await emit(new string[5]
			{
				"PRIVATE_MESSAGE",
				participant.Nick,
				participant.Identity(profile.Address),
				text,
				"true"
			});
		}
	}

	public async Task JoinChannelAsync(ChannelProfile definition)
	{
		bool partPrevious = false;
		bool reuse = false;
		ChannelRuntime channel;
		lock (channelLock)
		{
			if (channels.TryGetValue(definition.Name, out ChannelRuntime value))
			{
				channel = value;
				reuse = !channel.Removed && !channel.Parted && channel.Definition == definition &&
					(channel.Ready || channel.JoinQueued || channel.JoinInProgress);
				partPrevious = !reuse && (channel.Joined || channel.JoinSent);
				channel.Definition = definition;
				channel.Removed = false;
			}
			else
			{
				channel = new ChannelRuntime(definition);
				channels[definition.Name] = channel;
			}
			if (!reuse) channel.ResetForConnection();
		}
		if (!registered || writer == null)
		{
			await EmitChannelStateAsync(channel, "waiting", "Waiting for IRC registration.");
			return;
		}
		if (reuse)
		{
			await EmitChannelStateAsync(channel, channel.State, channel.Detail);
			return;
		}
		if (partPrevious)
		{
			await SendRawAsync("PART " + channel.Definition.Name + " :Channel settings changed", stop.Token);
		}
		await BeginChannelJoinAsync(channel, stop.Token);
	}

	public async Task PartChannelAsync(string channelName)
	{
		ChannelRuntime channel = FindChannel(channelName);
		if (channel == null)
		{
			await emit(new string[4] { "CHANNEL_ERROR", channelName, "channel_missing", "Channel is not configured." });
			return;
		}
		channel.Parted = true;
		channel.Ready = false;
		channel.WaitingGuard = false;
		if ((channel.Joined || channel.JoinSent) && writer != null)
		{
			await SendRawAsync("PART " + channel.Definition.Name + " :Left from IRC client", stop.Token);
		}
		channel.Joined = false;
		channel.Users.Clear();
		channel.NamesSnapshot = null;
		await emit(new string[2]
		{
			"USERS_CLEAR",
			channel.Definition.Name
		});
		await EmitChannelStateAsync(channel, "parted", "PART");
		CancelChannelJoin(channel);
		await PumpChannelWorkAsync(stop.Token);
		await RecomputeReadyAsync();
	}

	public async Task RemoveChannelAsync(string channelName)
	{
		ChannelRuntime channel;
		lock (channelLock)
		{
			channels.TryGetValue(channelName, out channel);
		}
		if (channel == null)
		{
			await emit(new string[4] { "CHANNEL_ERROR", channelName, "channel_missing", "Channel is not configured." });
			return;
		}
		channel.Removed = true;
		channel.Parted = true;
		channel.Ready = false;
		channel.WaitingGuard = false;
		if ((channel.Joined || channel.JoinSent) && writer != null)
		{
			await SendRawAsync("PART " + channel.Definition.Name + " :Removed from IRC profile", stop.Token);
		}
		lock (channelLock)
		{
			channels.Remove(channel.Definition.Name);
		}
		CancelChannelJoin(channel);
		await emit(new string[2]
		{
			"USERS_CLEAR",
			channel.Definition.Name
		});
		await emit(new string[4]
		{
			"CHANNEL_STATE",
			channel.Definition.Name,
			"removed",
			string.Empty
		});
		await PumpChannelWorkAsync(stop.Token);
		await RecomputeReadyAsync();
	}

	public Task RequestUserSyncAsync()
	{
		return RequestUserSyncAsync(profile.Channels[0].Name);
	}

	public async Task RequestUserSyncAsync(string channelName)
	{
		ChannelRuntime channelRuntime = FindChannel(channelName);
		if (channelRuntime == null || !channelRuntime.Joined || writer == null)
		{
			await emit(new string[4] { "CHANNEL_ERROR", channelName, "channel_not_ready", "Participant synchronization requires a joined channel." });
		}
		else
		{
			channelRuntime.NamesSnapshot = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
			await SendRawAsync("NAMES " + channelRuntime.Definition.Name, stop.Token);
		}
	}

	public Task SetPresenceAsync(bool away)
	{
		desiredAway = away;
		CancellationTokenSource debounce;
		lock (presenceDebounceLock)
		{
			if (lastPresenceSent == away)
			{
				presenceDebounceStop?.Cancel();
				pendingPresence = null;
				return Task.CompletedTask;
			}
			if (presenceDebounceStop != null && pendingPresence == away)
			{
				return Task.CompletedTask;
			}
			presenceDebounceStop?.Cancel();
			debounce = (presenceDebounceStop = CancellationTokenSource.CreateLinkedTokenSource(stop.Token));
			pendingPresence = away;
		}
		_ = ApplyPresenceAfterDebounceAsync(away, debounce);
		return Task.CompletedTask;
	}

	public async Task StopAsync()
	{
		if (stop.IsCancellationRequested)
		{
			return;
		}
		stopping = true;
		DiagnosticLog.Write("session_stop", $"ready={ready} nick={currentNick}");
		try
		{
			if (writer != null)
			{
				using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(2));
				await SendRawAsync("QUIT :IRC client closed", deadline.Token);
			}
		}
		catch
		{
		}
		stop.Cancel();
		if (runTask == null)
		{
			return;
		}
		try
		{
			await runTask.WaitAsync(TimeSpan.FromSeconds(3.0));
		}
		catch
		{
		}
	}

	private ChannelRuntime[] ChannelSnapshot()
	{
		lock (channelLock)
		{
			return channels.Values.Where((ChannelRuntime value) => !value.Removed).ToArray();
		}
	}

	private ChannelRuntime? FindChannel(string channelName)
	{
		lock (channelLock)
		{
			ChannelRuntime value;
			return (channels.TryGetValue(channelName.Trim(), out value) && !value.Removed) ? value : null;
		}
	}

	private async Task RunAsync(CancellationToken cancellationToken)
	{
		IReadOnlyList<int> retryDelays = settings.ReconnectDelaysSeconds;
		int retryIndex = 0;
		int serverIndex = 0;
		int attempt = 0;
		int initialRetriesUsed = 0;
		while (!cancellationToken.IsCancellationRequested)
		{
			attempt++;
			string text = serverSequence[serverIndex];
			DiagnosticLog.Write("connection_attempt", $"attempt={attempt} previously_ready={hasBeenReady} server={text}:{profile.Port} server_index={serverIndex + 1}/{serverSequence.Count} initial_retries_used={initialRetriesUsed}/{settings.InitialConnectRetryCount}");
			try
			{
				await ConnectOnceAsync(text, cancellationToken);
				if (stopping || cancellationToken.IsCancellationRequested)
				{
					ready = false;
					registered = false;
					writer = null;
					break;
				}
				ready = false;
				registered = false;
				writer = null;
				await EmitStateAsync("disconnected", "Connection closed by the IRC server.");
				if (!hasBeenReady)
				{
					DiagnosticLog.Write("connection_closed", $"stage={connectionStage} before_ready=true attempt={attempt}");
					if (initialRetriesUsed < settings.InitialConnectRetryCount)
					{
						initialRetriesUsed++;
						DiagnosticLog.Write("initial_retry_scheduled", $"reason={"connection_closed"} retry={initialRetriesUsed}/{settings.InitialConnectRetryCount} delay_seconds={settings.InitialConnectRetryDelay.TotalSeconds:0}");
						await EmitStateAsync("reconnecting", settings.InitialConnectRetryDelay.TotalSeconds.ToString("0"));
						try
						{
							await Task.Delay(settings.InitialConnectRetryDelay, cancellationToken);
						}
						catch (OperationCanceledException)
						{
							break;
						}
						continue;
					}
					DiagnosticLog.Write("initial_retry_exhausted", $"reason={"connection_closed"} attempts={attempt}");
					lastStateDetail = "Connection closed before authorization completed.";
					lastFailureCode = "connection_closed";
					await emit(new string[3] { "ERROR", lastFailureCode, lastStateDetail });
					break;
				}
			}
			catch (PermanentIrcException ex2)
			{
				lastStateDetail = ex2.Message;
				lastFailureCode = ex2.Code;
				ready = false;
				registered = false;
				writer = null;
				DiagnosticLog.Write("connection_blocked", "code=" + ex2.Code + " detail=" + SafeError(ex2));
				await emit(new string[3] { "ERROR", ex2.Code, ex2.Message });
				await EmitStateAsync("blocked", ex2.Message);
				break;
			}
			catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
			{
				break;
			}
			catch (Exception ex4) when (stopping)
			{
				ready = false;
				registered = false;
				writer = null;
				DiagnosticLog.Write("connection_closed", "reason=manual_stop exception=" + ex4.GetType().Name);
				break;
			}
			catch (Exception ex5)
			{
				ready = false;
				registered = false;
				writer = null;
				var (text2, flag) = ClassifyConnectionFailure(ex5, connectionStage);
				DiagnosticLog.Write("connection_error", $"stage={connectionStage} code={text2} transient={flag} type={ex5.GetType().Name} hresult=0x{ex5.HResult:X8} inner_type={ex5.InnerException?.GetType().Name ?? "none"} detail={SafeError(ex5)}");
				if (!hasBeenReady)
				{
					if (flag && initialRetriesUsed < settings.InitialConnectRetryCount)
					{
						initialRetriesUsed++;
						DiagnosticLog.Write("initial_retry_scheduled", $"reason={text2} retry={initialRetriesUsed}/{settings.InitialConnectRetryCount} delay_seconds={settings.InitialConnectRetryDelay.TotalSeconds:0}");
						await EmitStateAsync("reconnecting", settings.InitialConnectRetryDelay.TotalSeconds.ToString("0"));
						try
						{
							await Task.Delay(settings.InitialConnectRetryDelay, cancellationToken);
						}
						catch (OperationCanceledException)
						{
							break;
						}
						continue;
					}
					DiagnosticLog.Write("initial_retry_exhausted", $"reason={text2} attempts={attempt} transient={flag}");
					lastStateDetail = SafeError(ex5);
					lastFailureCode = text2;
					await emit(new string[3]
					{
						"ERROR",
						text2,
						lastStateDetail
					});
					break;
				}
				await EmitStateAsync("disconnected", text2);
			}
			if (cancellationToken.IsCancellationRequested)
			{
				break;
			}
			if (readySinceUtc != DateTime.MinValue && DateTime.UtcNow - readySinceUtc >= settings.StableConnectionInterval)
			{
				retryIndex = 0;
			}
			if (serverSequence.Count > 1)
			{
				serverIndex = (serverIndex + 1) % serverSequence.Count;
				DiagnosticLog.Write("failover_advance", $"next_server={serverSequence[serverIndex]}:{profile.Port} server_index={serverIndex + 1}/{serverSequence.Count}");
			}
			int retrySeconds = retryDelays[Math.Min(retryIndex, retryDelays.Count - 1)];
			retryIndex = Math.Min(retryIndex + 1, retryDelays.Count - 1);
			DiagnosticLog.Write("reconnect_scheduled", $"delay_seconds={retrySeconds} next_attempt={attempt + 1}");
			await EmitStateAsync("reconnecting", retrySeconds.ToString());
			try
			{
				await Task.Delay(TimeSpan.FromSeconds(retrySeconds), cancellationToken);
			}
			catch (OperationCanceledException)
			{
				break;
			}
		}
	}

	private async Task ConnectOnceAsync(string serverAddress, CancellationToken cancellationToken)
	{
		if (credentials != null && !profile.UseTls)
			throw new PermanentIrcException("sasl_tls_required", "Password login requires a TLS connection.");
		sasl = null;
		ready = false;
		registered = false;
		readySinceUtc = DateTime.MinValue;
		participants.Clear();
		whoisQueue.Clear();
		whoisPending.Clear();
		whoisPresence.Clear();
		lock (channelLock)
		{
			joinQueue.Clear();
			channelCommands.Clear();
			guardInfoRequests.Clear();
		}
		guardInfoRepliesPending = 0;
		guardInfoReplyDeadline = DateTime.MinValue;
		ChannelRuntime[] array = ChannelSnapshot();
		foreach (ChannelRuntime channel in array)
		{
			channel.ResetForConnection();
			await emit(new string[2]
			{
				"USERS_CLEAR",
				channel.Definition.Name
			});
			await EmitChannelStateAsync(channel, "connecting", string.Empty);
		}
		activeServerAddress = serverAddress;
		await EmitStateAsync("connecting", $"{serverAddress}:{profile.Port}");
		if (!profile.UseTls)
		{
			await emit(new string[3] { "WARNING", "plaintext", "IRC connection is not protected by TLS." });
		}
		using IrcConnection connection = await IrcConnection.OpenAsync(profile, serverAddress,
			settings.ConnectTimeout, cancellationToken, stage => connectionStage = stage, EmitStateAsync);
		Stream transport = connection.Stream;
		using StreamReader reader = new StreamReader(transport, encoding, detectEncodingFromByteOrderMarks: false, 4096, leaveOpen: true);
		writer = transport;
		connectionStage = "irc_registration";
		Stopwatch welcome = Stopwatch.StartNew();
		DiagnosticLog.Write("irc_registration_start", $"server={serverAddress}:{profile.Port} requested_nick={profile.Nick}");
		lastPresenceSent = null;
		currentNick = profile.Nick;
		sasl = credentials == null ? null : new SaslAuthenticator(credentials, SendRawAsync, async () =>
		{
			if (onAuthenticated != null) await onAuthenticated();
			await emit(new[] { "AUTH", "authenticated" });
		});
		await SendRawAsync("CAP LS 302", cancellationToken);
		if (sasl == null) await SendRawAsync("CAP REQ :away-notify", cancellationToken);
		await SendRawAsync("NICK " + currentNick, cancellationToken);
		await SendRawAsync($"USER anomaly_irc 0 * :Anomaly IRC [COPID:{profile.InstallId:D}]", cancellationToken);
		if (sasl == null) await SendRawAsync("CAP END", cancellationToken);
		else await EmitStateAsync("authenticating", "Authenticating the account.");
		DateTime nextWhoisUtc = DateTime.MinValue;
		DateTime utcNow = DateTime.UtcNow;
		DateTime nextHeartbeatUtc = utcNow + settings.HeartbeatIdleInterval;
		DateTime heartbeatSentUtc = DateTime.MinValue;
		string heartbeatToken = null;
		int heartbeatSequence = 0;
		int heartbeatMissed = 0;
		Task<string?> pendingRead = reader.ReadLineAsync();
		while (!cancellationToken.IsCancellationRequested)
		{
			sasl?.CheckTimeout(DateTime.UtcNow);
			if (!registered && welcome.Elapsed >= WelcomeTimeout)
			{
				if (sasl != null && !sasl.Complete)
					throw new SaslTimeoutException();
				throw new TimeoutException("IRC server did not send its welcome (001).");
			}
			await CheckChannelTimeoutsAsync(channelCommands.Now, cancellationToken);
			if (await Task.WhenAny(pendingRead, Task.Delay(100, cancellationToken)) != pendingRead)
			{
				DateTime now = DateTime.UtcNow;
				if (settings.HeartbeatEnabled && registered && heartbeatToken != null && now - heartbeatSentUtc >= settings.HeartbeatReplyTimeout)
				{
					heartbeatMissed++;
					heartbeatToken = null;
					heartbeatSentUtc = DateTime.MinValue;
					nextHeartbeatUtc = now;
					if (heartbeatMissed >= settings.HeartbeatMissedLimit)
					{
						throw new IOException("IRC heartbeat timed out after repeated silent probes.");
					}
				}
				if (settings.HeartbeatEnabled && registered && heartbeatToken == null && now >= nextHeartbeatUtc)
				{
					heartbeatSequence++;
					heartbeatToken = $"pf_irc_bridge_{Environment.ProcessId}_{heartbeatSequence}";
					heartbeatSentUtc = now;
					await SendRawAsync("PING :" + heartbeatToken, cancellationToken);
				}
				if (ready && !HasPendingChannelWork() && now >= nextWhoisUtc && whoisQueue.Count > 0)
				{
					string value = whoisQueue.First.Value;
					whoisQueue.RemoveFirst();
					if (whoisPending.Contains(value) && ParticipantIsVisible(value) && !value.Equals(currentNick, StringComparison.OrdinalIgnoreCase))
					{
						// Track only an actually sent WHOIS, without resetting confirmed presence.
						whoisPresence[value] = new WhoisPresence();
						await SendRawAsync("WHOIS " + value, cancellationToken);
					}
					else
					{
						ForgetWhois(value);
					}
					nextWhoisUtc = now.AddMilliseconds(1100.0);
				}
				continue;
			}
			string text = await pendingRead;
			if (text == null)
			{
				break;
			}
			pendingRead = reader.ReadLineAsync();
			DateTime utcNow2 = DateTime.UtcNow;
			nextHeartbeatUtc = utcNow2 + settings.HeartbeatIdleInterval;
			if (text.StartsWith("PING ", StringComparison.OrdinalIgnoreCase))
			{
				heartbeatToken = null;
				heartbeatSentUtc = DateTime.MinValue;
				heartbeatMissed = 0;
				IrcSession ircSession = this;
				string text2 = text;
				await ircSession.SendRawAsync("PONG " + text2.Substring(5, text2.Length - 5), cancellationToken);
			}
			else
			{
				if (!IrcMessage.TryParse(text, out IrcMessage message) || message == null)
				{
					continue;
				}
				if (message.Command == "PONG" && heartbeatToken != null && message.Parameters.Any((string parameter) => parameter.Equals(heartbeatToken, StringComparison.Ordinal)))
				{
					heartbeatToken = null;
					heartbeatSentUtc = DateTime.MinValue;
					heartbeatMissed = 0;
					continue;
				}
				if (heartbeatToken != null)
				{
					heartbeatToken = null;
					heartbeatSentUtc = DateTime.MinValue;
					heartbeatMissed = 0;
				}
				await HandleMessageAsync(message, cancellationToken);
			}
		}
	}

	private async Task HandleMessageAsync(IrcMessage message, CancellationToken cancellationToken)
	{
		if (message.Command == "465" || (message.Command == "ERROR" && IsServerBan(message.Parameters.LastOrDefault())))
			throw new PermanentIrcException("server_banned", "The IRC server blocked this connection. Check the server restriction before retrying.");
		if (message.Command == "ERROR")
			throw new IOException("The IRC server closed the connection.");

		if (sasl != null && await sasl.HandleAsync(message, cancellationToken)) return;
		if (message.Command == "433")
		{
			if (credentials != null)
				throw new PermanentIrcException("sasl_nick_in_use", "This nickname is already in use by another connection.");
			currentNick = AlternateNick(profile.Nick);
			await SendRawAsync("NICK " + currentNick, cancellationToken);
			await emit(new string[3] { "NICK_FALLBACK", profile.Nick, currentNick });
			return;
		}
		if (message.Command == "001")
		{
			registered = true;
			connectionStage = "channel_join";
			DiagnosticLog.Write("irc_registered", $"server={activeServerAddress}:{profile.Port} effective_nick={currentNick}");
			await emit(new string[2] { "SELF_NICK", currentNick });
			await EmitStateAsync("registered", message.Prefix);
			ChannelRuntime[] array = ChannelSnapshot();
			foreach (ChannelRuntime channel in array)
			{
				await BeginChannelJoinAsync(channel, cancellationToken);
			}
			return;
		}
		if (await TryConsumeGuardInfoNoticeAsync(message, cancellationToken)) return;
		switch (message.Command)
		{
		case "471":
		case "473":
		case "474":
		case "475":
		case "477":
		{
			string channelName = message.Parameters.FirstOrDefault((string text10) => text10.StartsWith('#')) ?? string.Empty;
			ChannelRuntime channelRuntime2 = FindChannel(channelName);
			if (channelRuntime2 != null)
			{
				await FailChannelAsync(channelRuntime2, (message.Command == "475") ? "bad_channel_key" : "join_rejected", SanitizeText(message.Parameters.LastOrDefault() ?? "Channel join was rejected."));
			}
			return;
		}
		}
		if (message.Command == "JOIN" && message.Parameters.Count >= 1)
		{
			IrcSession ircSession = this;
			IReadOnlyList<string> parameters2 = message.Parameters;
			ChannelRuntime channel3 = ircSession.FindChannel(parameters2[parameters2.Count - 1]);
			if (channel3 != null)
			{
				UpsertFromPrefix(message.Prefix);
				if (message.Nick.Equals(currentNick, StringComparison.OrdinalIgnoreCase))
				{
					if (channel3.Removed || channel3.Parted || !channel3.JoinSent)
					{
						await SendRawAsync("PART " + channel3.Definition.Name + " :Cancelled channel join", cancellationToken);
						return;
					}
					channel3.Joined = true;
					channel3.JoinDeadline = DateTime.MaxValue;
					await EmitChannelStateAsync(channel3, "joined", channel3.Definition.Name);
					await RequestChannelModesAsync(channel3, cancellationToken);
					channel3.NamesSnapshot = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
					// The server sends initial NAMES as part of JOIN.
				}
				else
				{
					channel3.Users[message.Nick] = string.Empty;
					await EmitUserAsync(channel3, message.Nick, "upsert");
					Participant orCreateParticipant = GetOrCreateParticipant(message.Nick);
					await emit(new string[5]
					{
						"PRESENCE",
						channel3.Definition.Name,
						"join",
						orCreateParticipant.Nick,
						orCreateParticipant.Identity(profile.Address)
					});
					QueueWhois(message.Nick, highPriority: true);
				}
			}
			return;
		}
		if (message.Command == "324" && message.Parameters.Count >= 3)
		{
			ChannelRuntime channel3 = FindChannel(message.Parameters[1]);
			if (channel3 == null || !channel3.Joined || channel3.Removed || channel3.Parted ||
				channel3.ModeVerified || channel3.ModeVerificationAttempts == 0)
			{
				return;
			}
			string text2 = message.Parameters[2].TrimStart('+');
			DiagnosticLog.Write("channel_modes_received", $"channel={channel3.Definition.Name} modes={text2}");
			if (!channel3.Definition.RequiredModes.All(text2.Contains))
			{
				await FailChannelAsync(channel3, "required_modes_missing", $"Channel modes +{channel3.Definition.RequiredModes} are required but server reported +{text2}.");
				if (writer != null)
				{
					await SendRawAsync("PART " + channel3.Definition.Name + " :Required modes missing", cancellationToken);
				}
				return;
			}
			channel3.ModeVerified = true;
			channel3.ModeQueryPending = false;
			channel3.ModeDeadline = DateTime.MaxValue;
			channel3.Ready = true;
			GetOrCreateParticipant(currentNick).InstallId = profile.InstallId;
			channel3.Users[currentNick] = (channel3.Users.TryGetValue(currentNick, out string value) ? value : string.Empty);
			await ApplyDesiredPresenceAsync(cancellationToken);
			await EmitUserAsync(channel3, currentNick, "upsert");
			await EmitChannelStateAsync(channel3, "ready", profile.UseTls ? "tls" : "plaintext");
			string[] array2 = channel3.Users.Keys.ToArray();
			foreach (string nick in array2)
			{
				QueueWhois(nick);
			}
			await RecomputeReadyAsync();
			ReleaseChannelJoin(channel3);
			await PumpChannelWorkAsync(cancellationToken);
			return;
		}
		if (message.Command == "353" && message.Parameters.Count >= 4)
		{
			ChannelRuntime channelRuntime3 = FindChannel(message.Parameters[2]);
			if (channelRuntime3 == null)
			{
				return;
			}
			ChannelRuntime channel2 = channelRuntime3;
			if (channel2.NamesSnapshot == null)
			{
				channel2.NamesSnapshot = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
			}
			IReadOnlyList<string> parameters3 = message.Parameters;
			string[] array2 = parameters3[parameters3.Count - 1].Split(' ', StringSplitOptions.RemoveEmptyEntries);
			foreach (string text3 in array2)
			{
				string text4 = text3.TrimStart('~', '&', '@', '%', '+');
				GetOrCreateParticipant(text4);
				channelRuntime3.NamesSnapshot[text4] = NormalizePrefix(text3);
				if (!text4.Equals(currentNick, StringComparison.OrdinalIgnoreCase))
				{
					QueueWhois(text4);
				}
			}
			return;
		}
		if (message.Command == "366" && message.Parameters.Count >= 2)
		{
			ChannelRuntime channelRuntime4 = FindChannel(message.Parameters[1]);
			if (channelRuntime4 != null)
			{
				await CompleteNamesSnapshotAsync(channelRuntime4);
			}
			return;
		}
		if (message.Command == "311" && message.Parameters.Count >= 4)
		{
			Participant orCreateParticipant2 = GetOrCreateParticipant(message.Parameters[1]);
			orCreateParticipant2.UserHost = message.Parameters[2] + "@" + message.Parameters[3];
			IReadOnlyList<string> parameters4 = message.Parameters;
			Guid? installId = ParseAdvertisedInstallId(parameters4[parameters4.Count - 1]);
			if (installId.HasValue)
			{
				orCreateParticipant2.InstallId = installId;
			}
			return;
		}
		if (message.Command == "301" && message.Parameters.Count >= 3)
		{
			// Keep partial WHOIS results out of NAMES snapshots until 318.
			if (whoisPresence.TryGetValue(message.Parameters[1], out WhoisPresence pending))
			{
				pending.Away = true;
			}
			else if (participants.TryGetValue(message.Parameters[1], out Participant participant))
			{
				// A standalone 301 can also be a reply to a private message.
				participant.Away = true;
			}
			return;
		}
		if (message.Command == "330" && message.Parameters.Count >= 3)
		{
			GetOrCreateParticipant(message.Parameters[1]).Account = message.Parameters[2];
			return;
		}
		if (message.Command == "318" && message.Parameters.Count >= 2)
		{
			string text5 = message.Parameters[1];
			whoisPending.Remove(text5);
			if (whoisPresence.Remove(text5, out WhoisPresence completed) && !completed.LiveUpdated &&
				participants.TryGetValue(text5, out Participant participant))
			{
				// A completed WHOIS without 301 confirms Online even without away-notify.
				participant.Away = completed.Away;
			}
			await EmitUserEverywhereAsync(text5);
			return;
		}
		if (message.Command == "AWAY" && !string.IsNullOrWhiteSpace(message.Nick))
		{
			UpsertFromPrefix(message.Prefix);
			Participant orCreateParticipant3 = GetOrCreateParticipant(message.Nick);
			int away;
			if (message.Parameters.Count > 0)
			{
				IReadOnlyList<string> parameters5 = message.Parameters;
				away = ((!string.IsNullOrWhiteSpace(parameters5[parameters5.Count - 1])) ? 1 : 0);
			}
			else
			{
				away = 0;
			}
			orCreateParticipant3.Away = (byte)away != 0;
			if (whoisPresence.TryGetValue(message.Nick, out WhoisPresence pending))
			{
				// A live notification is newer than the in-flight WHOIS result.
				pending.LiveUpdated = true;
			}
			await EmitUserEverywhereAsync(message.Nick);
			return;
		}
		string command = message.Command;
		if (command == "305" || command == "306")
		{
			Participant orCreateParticipant4 = GetOrCreateParticipant(currentNick);
			orCreateParticipant4.Away = message.Command == "306";
			lastPresenceSent = orCreateParticipant4.Away;
			await EmitUserEverywhereAsync(currentNick);
			return;
		}
		if (message.Command == "332" && message.Parameters.Count >= 3)
		{
			ChannelRuntime channelRuntime5 = FindChannel(message.Parameters[1]);
			if (channelRuntime5 != null)
			{
				IrcSession ircSession2 = this;
				IReadOnlyList<string> parameters6 = message.Parameters;
				await ircSession2.EmitTopicAsync(channelRuntime5, SanitizeText(parameters6[parameters6.Count - 1]));
			}
			return;
		}
		if (message.Command == "TOPIC" && message.Parameters.Count >= 2)
		{
			ChannelRuntime channelRuntime6 = FindChannel(message.Parameters[0]);
			if (channelRuntime6 != null)
			{
				IrcSession ircSession3 = this;
				IReadOnlyList<string> parameters7 = message.Parameters;
				await ircSession3.EmitTopicAsync(channelRuntime6, SanitizeText(parameters7[parameters7.Count - 1]));
			}
			return;
		}
		if (message.Command == "MODE" && message.Parameters.Count >= 2)
		{
			ChannelRuntime channelRuntime7 = FindChannel(message.Parameters[0]);
			if (channelRuntime7 != null && message.Parameters[1].IndexOfAny(new char[5] { 'q', 'a', 'o', 'h', 'v' }) >= 0)
			{
				channelRuntime7.NamesSnapshot = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
				await SendRawAsync("NAMES " + channelRuntime7.Definition.Name, cancellationToken);
			}
			return;
		}
		if (message.Command == "PART" && message.Parameters.Count >= 1)
		{
			ChannelRuntime channelRuntime8 = FindChannel(message.Parameters[0]);
			if (channelRuntime8 != null)
			{
				await RemoveVisibleParticipantAsync(channelRuntime8, message.Nick, announce: true);
			}
			return;
		}
		if (message.Command == "QUIT")
		{
			ChannelRuntime[] array = ChannelSnapshot();
			foreach (ChannelRuntime channelRuntime9 in array)
			{
				if (channelRuntime9.Users.ContainsKey(message.Nick))
				{
					await RemoveVisibleParticipantAsync(channelRuntime9, message.Nick, announce: true);
				}
			}
			participants.TryRemove(message.Nick, out _);
			ForgetWhois(message.Nick);
			return;
		}
		if (message.Command == "KICK" && message.Parameters.Count >= 2)
		{
			ChannelRuntime channelRuntime10 = FindChannel(message.Parameters[0]);
			if (channelRuntime10 != null)
			{
				string text6 = message.Parameters[1];
				if (text6.Equals(currentNick, StringComparison.OrdinalIgnoreCase))
				{
					await FailChannelAsync(channelRuntime10, "kicked", SanitizeText(message.Parameters.LastOrDefault() ?? "Removed from the channel."));
				}
				else
				{
					await RemoveVisibleParticipantAsync(channelRuntime10, text6, announce: true);
				}
			}
			return;
		}
		if (message.Command == "NICK" && message.Parameters.Count >= 1)
		{
			string oldNick = message.Nick;
			IReadOnlyList<string> parameters8 = message.Parameters;
			string newNick = parameters8[parameters8.Count - 1];
			Participant participant;
			if (participants.TryRemove(oldNick, out Participant value2))
			{
				participant = value2;
				participant.Nick = newNick;
			}
			else
			{
				participant = new Participant
				{
					Nick = newNick
				};
			}
			participants[newNick] = participant;
			ChannelRuntime[] array3 = ChannelSnapshot();
			foreach (ChannelRuntime channelRuntime11 in array3)
			{
				if (channelRuntime11.Users.TryRemove(oldNick, out string value3))
				{
					channelRuntime11.Users[newNick] = value3;
				}
				if (channelRuntime11.NamesSnapshot != null && channelRuntime11.NamesSnapshot.Remove(oldNick, out value3))
				{
					channelRuntime11.NamesSnapshot[newNick] = value3;
				}
			}
			ForgetWhois(oldNick);
			await emit(new string[5]
			{
				"NICK",
				oldNick,
				newNick,
				participant.Identity(profile.Address),
				participant.Away ? "away" : "online"
			});
			if (oldNick.Equals(currentNick, StringComparison.OrdinalIgnoreCase))
			{
				currentNick = newNick;
				await emit(new string[2] { "SELF_NICK", currentNick });
			}
			return;
		}
		command = message.Command;
		bool flag = (command == "NOTICE" || command == "PRIVMSG") && message.Parameters.Count >= 2;
		if (flag)
		{
			flag = await TryHandleIdentityNoticeAsync(message);
		}
		if (flag)
		{
			return;
		}
		if (message.Command == "NOTICE" && message.Parameters.Count >= 2)
		{
			IReadOnlyList<string> parameters9 = message.Parameters;
			string text7 = SanitizeText(parameters9[parameters9.Count - 1]);
			ChannelRuntime channelRuntime12 = null;
			if (ChannelTarget(message.Parameters[0], out ChannelRuntime channel4))
			{
				channelRuntime12 = channel4;
			}
			if (channelRuntime12 == null && message.Nick.Equals("ChanServ", StringComparison.OrdinalIgnoreCase))
			{
				ChannelRuntime[] array3 = ChannelSnapshot();
				foreach (ChannelRuntime channelRuntime13 in array3)
				{
					string text8 = "[" + channelRuntime13.Definition.Name + "]";
					if (text7.StartsWith(text8, StringComparison.OrdinalIgnoreCase))
					{
						channelRuntime12 = channelRuntime13;
						command = text7;
						int length = text8.Length;
						text7 = command.Substring(length, command.Length - length).TrimStart();
						break;
					}
				}
			}
			if (channelRuntime12 != null && text7.Length != 0)
			{
				UpsertFromPrefix(message.Prefix);
				Participant orCreateParticipant5 = GetOrCreateParticipant(message.Nick);
				await emit(new string[5]
				{
					"NOTICE",
					channelRuntime12.Definition.Name,
					orCreateParticipant5.Nick,
					orCreateParticipant5.Identity(profile.Address),
					text7
				});
			}
			else if (text7.Length != 0 && message.Parameters[0].Equals(currentNick, StringComparison.OrdinalIgnoreCase))
			{
				// Account-service notices addressed to us belong in a private dialog.
				UpsertFromPrefix(message.Prefix);
				Participant service = GetOrCreateParticipant(message.Nick);
				await emit(new[] { "NOTICE", currentNick, service.Nick, service.Identity(profile.Address), text7 });
			}
			return;
		}
		if (!(message.Command == "PRIVMSG") || message.Parameters.Count < 2)
		{
			return;
		}
		IReadOnlyList<string> parameters10 = message.Parameters;
		string text9 = SanitizeText(parameters10[parameters10.Count - 1]);
		if (text9.Length != 0 && !message.Nick.Equals(currentNick, StringComparison.OrdinalIgnoreCase))
		{
			UpsertFromPrefix(message.Prefix);
			Participant orCreateParticipant6 = GetOrCreateParticipant(message.Nick);
			ChannelRuntime channelRuntime14 = FindChannel(message.Parameters[0]);
			if (channelRuntime14 != null)
			{
				await emit(new string[6]
				{
					"MESSAGE",
					channelRuntime14.Definition.Name,
					orCreateParticipant6.Nick,
					orCreateParticipant6.Identity(profile.Address),
					text9,
					"false"
				});
			}
			else if (message.Parameters[0].Equals(currentNick, StringComparison.OrdinalIgnoreCase))
			{
				await emit(new string[5]
				{
					"PRIVATE_MESSAGE",
					orCreateParticipant6.Nick,
					orCreateParticipant6.Identity(profile.Address),
					text9,
					"false"
				});
			}
		}
	}

	private bool ChannelTarget(string target, out ChannelRuntime? channel)
	{
		channel = (target.StartsWith('#') ? FindChannel(target) : null);
		return channel != null;
	}

	private async Task<bool> TryConsumeGuardInfoNoticeAsync(IrcMessage message, CancellationToken token)
	{
		if (message.Command != "NOTICE" || message.Parameters.Count < 2 ||
			!message.Nick.Equals("ChanServ", StringComparison.OrdinalIgnoreCase) ||
			!message.Parameters[0].Equals(currentNick, StringComparison.OrdinalIgnoreCase)) return false;

		DateTime now = channelCommands.Now;
		if (now > guardInfoReplyDeadline) guardInfoRepliesPending = 0;
		string text = SanitizeText(message.Parameters[^1]).Trim();
		string lowered = text.ToLowerInvariant();
		bool negative = lowered.Contains("не зарегистрирован") || lowered.Contains("not registered") ||
			lowered.Contains("isn't registered") || lowered.Contains("not been registered");
		bool header = !negative && (lowered.Contains("информация") || lowered.Contains("information") || lowered.Contains("registered"));
		GuardInfoRequest? request = null;
		lock (channelLock)
		{
			guardInfoRequests.RemoveAll(item => item.Expires < now);
			if (negative || header)
			{
				int index = guardInfoRequests.FindIndex(item => MentionsChannel(text, item.Channel.Definition.Name));
				if (index >= 0) { request = guardInfoRequests[index]; guardInfoRequests.RemoveAt(index); }
			}
		}
		if (request != null)
		{
			if (header)
			{
				guardInfoRepliesPending = Math.Min(64, guardInfoRepliesPending + 1);
				guardInfoReplyDeadline = now.AddSeconds(10);
			}
			ChannelRuntime channel = request.Channel;
			if (ReferenceEquals(FindChannel(channel.Definition.Name), channel) &&
				channel.WorkGeneration == request.Generation && channel.WaitingGuard && !channel.Parted && !channel.Removed)
				await CompleteGuardAsync(channel, !negative, negative ? "channel_unregistered" : string.Empty,
					negative ? "The configured channel is not registered; JOIN was intentionally cancelled." : string.Empty, token);
			return true;
		}
		if (guardInfoRepliesPending == 0) return false;
		string marker = text.Trim('*', ' ', '\t');
		if (marker.Equals("End of Info", StringComparison.OrdinalIgnoreCase) ||
			marker.Equals("Конец информации", StringComparison.OrdinalIgnoreCase))
		{
			guardInfoRepliesPending--;
			return true;
		}
		// Consume report rows only. Other ChanServ notices, channel welcomes,
		// NickServ warnings and network announcements must still reach the UI.
		int separator = text.IndexOf(':');
		if (separator > 0 && separator <= 32 && text[..separator].All(c => char.IsLetterOrDigit(c) || c == ' ' || c == '-'))
		{
			string key = lowered[..separator].Replace(" ", "");
			if (char.IsWhiteSpace(text[separator - 1]) || key is "founder" or "successor" or "registered" or
				"lastused" or "modelock" or "url" or "email" or "entrymsg" or "metadata" or "flags" or
				"prefix" or "antiflood" or "topic") return true;
		}
		return lowered.StartsWith("mode lock is too long") || lowered.Contains("custom metadata entr") ||
			lowered.StartsWith("use /msg chanserv taxonomy");
	}

	private static bool MentionsChannel(string text, string channel)
	{
		int index = text.IndexOf(channel, StringComparison.OrdinalIgnoreCase);
		if (index < 0) return false;
		int end = index + channel.Length;
		return end == text.Length || char.IsWhiteSpace(text[end]) || text[end] is ':' or ',';
	}

	private async Task BeginChannelJoinAsync(ChannelRuntime channel, CancellationToken token)
	{
		lock (channelLock)
		{
			if (channel.Removed || channel.Parted || channel.Ready || channel.JoinSent || channel.WaitingGuard || channel.JoinQueued || channel.JoinInProgress) return;
			channel.JoinQueued = true;
			joinQueue.Enqueue(channel);
		}
		await EmitChannelStateAsync(channel, "waiting", channel.Definition.Name);
		await PumpChannelWorkAsync(token);
	}

	private async Task PumpChannelWorkAsync(CancellationToken token)
	{
		await channelPumpLock.WaitAsync(token);
		try
		{
			while (true)
			{
				ChannelCommand? command;
				lock (channelLock)
				{
					if (!registered || writer == null) return;
					int active = channels.Values.Count(value => value.JoinInProgress && !value.Removed && !value.Parted);
					while (active < ChannelCommandQueue.ConcurrentChannels && joinQueue.Count > 0)
					{
						ChannelRuntime channel = joinQueue.Dequeue();
						if (!channels.TryGetValue(channel.Definition.Name, out var current) || !ReferenceEquals(current, channel) ||
							!channel.JoinQueued || channel.Removed || channel.Parted || channel.Ready || channel.JoinInProgress) continue;
						channel.JoinQueued = false;
						channel.JoinInProgress = true;
						channel.GuardVerified = !channel.Definition.RequireRegisteredChannel;
						active++;
						channelCommands.Enqueue(channel, channel.GuardVerified ? ChannelCommandKind.Join : ChannelCommandKind.Guard);
					}
					if (!channelCommands.TryTake(IsChannelCommandValid, out command)) return;
				}
				await SendChannelCommandAsync(command!, token);
			}
		}
		finally { channelPumpLock.Release(); }
	}

	private bool IsChannelCommandValid(ChannelCommand command)
	{
		ChannelRuntime channel = command.Channel;
		if (channel.WorkGeneration != command.Generation || channel.Removed || channel.Parted ||
			!channels.TryGetValue(channel.Definition.Name, out var current) || !ReferenceEquals(current, channel)) return false;
		return command.Kind switch
		{
			ChannelCommandKind.Guard => channel.JoinInProgress && !channel.GuardVerified && !channel.WaitingGuard && !channel.JoinSent,
			ChannelCommandKind.Join => channel.JoinInProgress && channel.GuardVerified && !channel.JoinSent && !channel.Joined,
			_ => channel.Joined && !channel.ModeVerified && channel.ModeQueryPending
		};
	}

	private async Task SendChannelCommandAsync(ChannelCommand command, CancellationToken token)
	{
		ChannelRuntime channel = command.Channel;
		string line;
		await sendLock.WaitAsync(token);
		try
		{
			Stream currentWriter;
			lock (channelLock)
			{
				if (!registered || writer is not Stream activeWriter || !IsChannelCommandValid(command)) return;
				currentWriter = activeWriter;
				DateTime now = channelCommands.Now;
				switch (command.Kind)
				{
				case ChannelCommandKind.Guard:
					channel.WaitingGuard = true;
					channel.GuardDeadline = now.AddSeconds(7);
					guardInfoRequests.RemoveAll(item => item.Expires < now);
					guardInfoRequests.Add(new GuardInfoRequest(channel, command.Generation, now.AddSeconds(30)));
					DiagnosticLog.Write("channel_guard_query", "channel=" + channel.Definition.Name);
					line = "PRIVMSG ChanServ :INFO " + channel.Definition.Name;
					break;
				case ChannelCommandKind.Join:
					channel.JoinSent = true;
					channel.JoinDeadline = now.AddSeconds(12);
					line = "JOIN " + channel.Definition.Name + (string.IsNullOrEmpty(channel.Definition.Key) ? string.Empty : " " + channel.Definition.Key);
					break;
				default:
					channel.ModeQueryPending = false;
					channel.ModeVerificationAttempts++;
					channel.ModeDeadline = now.AddSeconds(8);
					DiagnosticLog.Write("channel_modes_query", $"channel={channel.Definition.Name} attempt={channel.ModeVerificationAttempts}");
					line = "MODE " + channel.Definition.Name;
					break;
				}
			}
			await WriteRawLockedAsync(currentWriter, line, token);
		}
		finally { sendLock.Release(); }
		string[]? state = null;
		lock (channelLock)
		{
			if (channel.WorkGeneration == command.Generation && !channel.Removed && !channel.Parted &&
				(command.Kind == ChannelCommandKind.Guard && channel.WaitingGuard || command.Kind == ChannelCommandKind.Join && !channel.Joined))
			{
				channel.State = command.Kind == ChannelCommandKind.Guard ? "verifying_channel" : "joining";
				channel.Detail = channel.Definition.Name;
				state = new[] { "CHANNEL_STATE", channel.Definition.Name, channel.State, channel.Detail };
			}
		}
		if (state != null) await emit(state);
	}

	private async Task CompleteGuardAsync(ChannelRuntime channel, bool success, string code, string detail, CancellationToken token)
	{
		channel.WaitingGuard = false;
		channel.GuardDeadline = DateTime.MaxValue;
		DiagnosticLog.Write("channel_guard_result", $"channel={channel.Definition.Name} success={success} code={code}");
		if (!success) await FailChannelAsync(channel, code, detail);
		else
		{
			lock (channelLock)
			{
				channel.GuardVerified = true;
				channelCommands.Enqueue(channel, ChannelCommandKind.Join);
			}
			await PumpChannelWorkAsync(token);
		}
	}

	private async Task CheckChannelTimeoutsAsync(DateTime now, CancellationToken token)
	{
		ChannelRuntime[] array = ChannelSnapshot();
		foreach (ChannelRuntime channelRuntime2 in array)
		{
			if (channelRuntime2.Removed || channelRuntime2.Parted) continue;
			if (channelRuntime2.WaitingGuard && channelRuntime2.GuardDeadline < now)
			{
				await CompleteGuardAsync(channelRuntime2, false, "channel_unverified", "ChanServ did not confirm that the configured channel is registered.", token);
				continue;
			}
			if (channelRuntime2.JoinSent && !channelRuntime2.Joined && channelRuntime2.JoinDeadline < now)
			{
				await FailChannelAsync(channelRuntime2, "join_timeout", "Timed out while joining the channel.");
			}
			else if (channelRuntime2.Joined && !channelRuntime2.ModeVerified && !channelRuntime2.ModeQueryPending && channelRuntime2.ModeDeadline < now)
			{
				if (channelRuntime2.ModeVerificationAttempts < 3 && writer != null)
					await RequestChannelModesAsync(channelRuntime2, token);
				else
					await FailChannelAsync(channelRuntime2, "mode_unverified", "The required channel modes could not be verified.");
			}
		}
		await PumpChannelWorkAsync(token);
	}

	private void ReleaseChannelJoin(ChannelRuntime channel)
	{
		lock (channelLock)
		{
			channel.JoinInProgress = false;
		}
	}

	private void CancelChannelJoin(ChannelRuntime channel)
	{
		lock (channelLock)
		{
			channel.WorkGeneration++;
			channel.JoinInProgress = false;
			channel.JoinQueued = false;
			channel.ModeQueryPending = false;
		}
	}

	private bool HasPendingChannelWork()
	{
		lock (channelLock) return channels.Values.Any(channel => channel.JoinQueued || channel.JoinInProgress);
	}

	private async Task RequestChannelModesAsync(ChannelRuntime channel, CancellationToken token)
	{
		lock (channelLock)
		{
			if (channel.Removed || channel.Parted || !channel.Joined || channel.ModeVerified || channel.ModeQueryPending) return;
			channel.ModeQueryPending = true;
			channelCommands.Enqueue(channel, ChannelCommandKind.Modes);
		}
		await PumpChannelWorkAsync(token);
	}

	private async Task FailChannelAsync(ChannelRuntime channel, string code, string detail)
	{
		DiagnosticLog.Write("channel_failed", $"channel={channel.Definition.Name} code={code}");
		channel.Ready = false;
		channel.Joined = false;
		channel.WaitingGuard = false;
		channel.JoinSent = false;
		channel.GuardDeadline = DateTime.MaxValue;
		channel.JoinDeadline = DateTime.MaxValue;
		channel.ModeDeadline = DateTime.MaxValue;
		channel.Users.Clear();
		channel.NamesSnapshot = null;
		await emit(new string[2]
		{
			"USERS_CLEAR",
			channel.Definition.Name
		});
		await emit(new string[4]
		{
			"CHANNEL_ERROR",
			channel.Definition.Name,
			code,
			detail
		});
		await EmitChannelStateAsync(channel, "blocked", detail);
		CancelChannelJoin(channel);
		await RecomputeReadyAsync();
		await PumpChannelWorkAsync(stop.Token);
	}

	private async Task RecomputeReadyAsync()
	{
		ChannelRuntime[] array = ChannelSnapshot();
		int readyChannels = array.Count((ChannelRuntime value) => value.Ready);
		int totalChannels = array.Length;
		bool flag = totalChannels > 0 && array.All((ChannelRuntime value) => value.Parted);
		bool flag2 = ready;
		ready = readyChannels > 0 || (registered && hasBeenReady && flag);
		if (ready && !flag2)
		{
			hasBeenReady = true;
			readySinceUtc = DateTime.UtcNow;
			connectionStage = "ready";
			DiagnosticLog.Write("session_ready", $"server={activeServerAddress}:{profile.Port} channels_ready={readyChannels}/{totalChannels}");
			await ApplyDesiredPresenceAsync(stop.Token);
			await EmitStateAsync("ready", $"{readyChannels}/{totalChannels}");
		}
		else if (ready && flag2)
		{
			await EmitStateAsync("ready", $"{readyChannels}/{totalChannels}");
		}
		else if (flag2 && registered)
		{
			await EmitStateAsync("registered", $"0/{totalChannels}");
		}
	}

	private Participant GetOrCreateParticipant(string nick)
	{
		return participants.GetOrAdd(nick, static value => new Participant { Nick = value });
	}

	private bool ParticipantIsVisible(string nick)
	{
		return ChannelSnapshot().Any((ChannelRuntime channel) => channel.Users.ContainsKey(nick) || (channel.NamesSnapshot?.ContainsKey(nick) ?? false));
	}

	private void QueueWhois(string nick, bool highPriority = false)
	{
		if (!string.IsNullOrWhiteSpace(nick) && !nick.Equals(currentNick, StringComparison.OrdinalIgnoreCase) && whoisPending.Add(nick))
		{
			GetOrCreateParticipant(nick);
			if (highPriority)
			{
				whoisQueue.AddFirst(nick);
			}
			else
			{
				whoisQueue.AddLast(nick);
			}
		}
	}

	private void ForgetWhois(string nick)
	{
		whoisPending.Remove(nick);
		whoisPresence.Remove(nick);
		for (LinkedListNode<string> node = whoisQueue.First; node != null;)
		{
			LinkedListNode<string> next = node.Next;
			if (node.Value.Equals(nick, StringComparison.OrdinalIgnoreCase))
			{
				whoisQueue.Remove(node);
			}
			node = next;
		}
	}

	private async Task CompleteNamesSnapshotAsync(ChannelRuntime channel)
	{
		Dictionary<string, string> namesSnapshot = channel.NamesSnapshot;
		channel.NamesSnapshot = null;
		if (namesSnapshot == null)
		{
			return;
		}
		channel.Users.Clear();
		foreach (KeyValuePair<string, string> item in namesSnapshot)
		{
			channel.Users[item.Key] = item.Value;
		}
		await EmitUsersSnapshotAsync(channel);
	}

	private async Task EmitUsersSnapshotAsync(ChannelRuntime channel, bool includeUsers = true)
	{
		await emit(new string[2]
		{
			"USERS_SNAPSHOT_BEGIN",
			channel.Definition.Name
		});
		if (includeUsers)
		{
			foreach (string item in channel.Users.Keys.OrderBy(static value => value, StringComparer.OrdinalIgnoreCase))
			{
				await EmitUserAsync(channel, item, "upsert");
			}
		}
		await emit(new string[2]
		{
			"USERS_SNAPSHOT_END",
			channel.Definition.Name
		});
	}

	private async Task EmitUserAsync(ChannelRuntime channel, string nick, string action)
	{
		Participant orCreateParticipant = GetOrCreateParticipant(nick);
		channel.Users.TryGetValue(nick, out string value);
		await emit(new string[7]
		{
			"USER",
			channel.Definition.Name,
			action,
			orCreateParticipant.Nick,
			orCreateParticipant.Identity(profile.Address),
			value ?? string.Empty,
			orCreateParticipant.Away ? "away" : "online"
		});
	}

	private async Task EmitUserEverywhereAsync(string nick)
	{
		ChannelRuntime[] array = ChannelSnapshot();
		foreach (ChannelRuntime channelRuntime in array)
		{
			if (channelRuntime.Users.ContainsKey(nick))
			{
				await EmitUserAsync(channelRuntime, nick, "upsert");
			}
		}
	}

	private async Task RemoveVisibleParticipantAsync(ChannelRuntime channel, string nick, bool announce)
	{
		if (channel.Users.TryRemove(nick, out _))
		{
			channel.NamesSnapshot?.Remove(nick);
			Participant participant = GetOrCreateParticipant(nick);
			if (announce)
			{
				await emit(new string[5]
				{
					"PRESENCE",
					channel.Definition.Name,
					"leave",
					participant.Nick,
					participant.Identity(profile.Address)
				});
			}
			await emit(new string[7]
			{
				"USER",
				channel.Definition.Name,
				"remove",
				participant.Nick,
				participant.Identity(profile.Address),
				string.Empty,
				participant.Away ? "away" : "online"
			});
		}
	}

	private static string NormalizePrefix(string listedNick)
	{
		if (listedNick.Length == 0)
		{
			return string.Empty;
		}
		switch (listedNick[0])
		{
		case '&':
		case '@':
		case '~':
			return "@";
		case '%':
		case '+':
			return "+";
		default:
			return string.Empty;
		}
	}

	private void UpsertFromPrefix(string prefix)
	{
		if (string.IsNullOrWhiteSpace(prefix))
		{
			return;
		}
		int num = prefix.IndexOf('!');
		string text = ((num >= 0) ? prefix.Substring(0, num) : prefix);
		if (!string.IsNullOrWhiteSpace(text))
		{
			Participant orCreateParticipant = GetOrCreateParticipant(text);
			string userHost;
			if (num < 0 || num + 1 >= prefix.Length)
			{
				userHost = prefix;
			}
			else
			{
				int num2 = num + 1;
				userHost = prefix.Substring(num2, prefix.Length - num2);
			}
			orCreateParticipant.UserHost = userHost;
		}
	}

	private async Task ApplyPresenceAfterDebounceAsync(bool away, CancellationTokenSource debounce)
	{
		_ = 1;
		try
		{
			await Task.Delay(settings.PresenceDebounceInterval, debounce.Token);
			if (registered && writer != null && desiredAway == away && lastPresenceSent != away)
			{
				await ApplyPresenceAsync(away, stop.Token);
			}
		}
		catch (OperationCanceledException) when (debounce.IsCancellationRequested)
		{
		}
		catch (Exception ex2)
		{
			DiagnosticLog.Write("presence_update_failed", "type=" + ex2.GetType().Name + " message=" + ex2.Message);
		}
		finally
		{
			lock (presenceDebounceLock)
			{
				if (presenceDebounceStop == debounce)
				{
					presenceDebounceStop = null;
					pendingPresence = null;
				}
			}
			debounce.Dispose();
		}
	}

	private Task ApplyDesiredPresenceAsync(CancellationToken cancellationToken)
	{
		return ApplyPresenceAsync(desiredAway, cancellationToken);
	}

	private async Task ApplyPresenceAsync(bool away, CancellationToken cancellationToken)
	{
		if (registered && writer != null && lastPresenceSent != away)
		{
			await SendRawAsync(away ? "AWAY :" + settings.AwayMessage : "AWAY", cancellationToken);
			lastPresenceSent = away;
			GetOrCreateParticipant(currentNick).Away = away;
		}
	}

	private static Guid? ParseAdvertisedInstallId(string realName)
	{
		int num = realName.IndexOf("[COPID:", StringComparison.Ordinal);
		if (num < 0)
		{
			return null;
		}
		num += "[COPID:".Length;
		int num2 = realName.IndexOf(']', num);
		if (num2 <= num)
		{
			return null;
		}
		int num3 = num;
		if (!Guid.TryParse(realName.Substring(num3, num2 - num3), out var result) || !(result != Guid.Empty))
		{
			return null;
		}
		return result;
	}

	private async Task<bool> TryHandleIdentityNoticeAsync(IrcMessage message)
	{
		IReadOnlyList<string> parameters = message.Parameters;
		string text = parameters[parameters.Count - 1];
		if (text.Equals("\u0001COPID? 1\u0001", StringComparison.Ordinal))
		{
			return true;
		}
		if (!text.StartsWith("\u0001COPID 1 ", StringComparison.Ordinal) || !text.EndsWith('\u0001'))
		{
			return false;
		}
		string text2 = text;
		if (!Guid.TryParse(text2.Substring(9, text2.Length - 1 - 9).Trim(), out var result) || result == Guid.Empty)
		{
			return true;
		}
		UpsertFromPrefix(message.Prefix);
		GetOrCreateParticipant(message.Nick).InstallId = result;
		await EmitUserEverywhereAsync(message.Nick);
		return true;
	}

	private async Task EmitStateAsync(string state, string detail)
	{
		lastState = state;
		lastStateDetail = detail;
		await emit(new string[3] { "STATE", state, detail });
	}

	private async Task EmitChannelStateAsync(ChannelRuntime channel, string state, string detail)
	{
		channel.State = state;
		channel.Detail = detail;
		await emit(new string[4]
		{
			"CHANNEL_STATE",
			channel.Definition.Name,
			state,
			detail
		});
	}

	private async Task EmitTopicAsync(ChannelRuntime channel, string topic)
	{
		channel.Topic = topic;
		await emit(new string[3]
		{
			"TOPIC",
			channel.Definition.Name,
			topic
		});
	}

	private async Task SendRawAsync(string line, CancellationToken cancellationToken)
	{
		Stream currentWriter = writer ?? throw new IOException("IRC writer is not available.");
		await sendLock.WaitAsync(cancellationToken);
		try
		{
			if (writer != currentWriter) throw new IOException("IRC connection changed before the command was sent.");
			await WriteRawLockedAsync(currentWriter, line, cancellationToken);
		}
		finally
		{
			sendLock.Release();
		}
	}

	private async Task WriteRawLockedAsync(Stream currentWriter, string line, CancellationToken cancellationToken)
	{
		if (line.IndexOfAny(new[] { '\r', '\n', '\0' }) >= 0)
			throw new InvalidDataException("IRC line contains a prohibited control character.");
		DiagnosticLog.Write("irc_tx", DescribeOutboundCommand(line));
		using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
		deadline.CancelAfter(WriteTimeout);
		try
		{
			await currentWriter.WriteAsync(encoding.GetBytes(line + "\r\n").AsMemory(), deadline.Token);
		}
		catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
		{
			// A write can time out in an IPC command, not just in the IRC
			// read loop. Close that exact transport to wake the IRC reader.
			currentWriter.Dispose();
			throw new TimeoutException("IRC socket write timed out.");
		}
	}

	private static bool IsServerBan(string? detail)
	{
		return detail != null && (detail.Contains("banned", StringComparison.OrdinalIgnoreCase) ||
			detail.Contains("Z-lined", StringComparison.OrdinalIgnoreCase) ||
			detail.Contains("G-lined", StringComparison.OrdinalIgnoreCase) ||
			detail.Contains("K-lined", StringComparison.OrdinalIgnoreCase));
	}

	private string DescribeOutboundCommand(string line)
	{
		int num = line.IndexOf(' ');
		string text = ((num < 0) ? line : line.Substring(0, num)).ToUpperInvariant();
		string text2 = "server=" + activeServerAddress + " command=" + text;
		string text3;
		if (num >= 0)
		{
			int num2 = num + 1;
			text3 = line.Substring(num2, line.Length - num2).TrimStart();
		}
		else
		{
			text3 = string.Empty;
		}
		string text4 = text3;
		int num3 = text4.IndexOf(' ');
		string text5 = ((num3 < 0) ? text4 : text4.Substring(0, num3));
		if (text5.Length != 0)
		{
			switch (text)
			{
			case "JOIN":
			case "PART":
			case "MODE":
			case "NAMES":
			case "WHOIS":
			case "PRIVMSG":
			case "NOTICE":
				text2 = text2 + " target=" + text5;
				break;
			}
		}
		if (text == "PRIVMSG" || text == "NOTICE")
		{
			text2 += " payload=redacted";
		}
		if (text == "JOIN" && num3 >= 0)
		{
			text2 += " key=redacted";
		}
		return text2;
	}

	private static string AlternateNick(string requested)
	{
		string text = "_" + Random.Shared.Next(4096, 65535).ToString("x4");
		return requested[..Math.Max(1, Math.Min(requested.Length, 30 - text.Length))] + text;
	}

	private static string SanitizeText(string text)
	{
		StringBuilder stringBuilder = new StringBuilder(Math.Min(text.Length, 2048));
		foreach (char c in text)
		{
			if (!char.IsControl(c))
			{
				stringBuilder.Append(c);
			}
			if (stringBuilder.Length >= 2048)
			{
				break;
			}
		}
		return stringBuilder.ToString();
	}

	private static string TruncateEncoded(string text, Encoding encoding, int maxBytes)
	{
		if (encoding.GetByteCount(text) <= maxBytes)
		{
			return text;
		}
		StringBuilder stringBuilder = new StringBuilder(text.Length);
		foreach (Rune item in text.EnumerateRunes())
		{
			string s = stringBuilder.ToString() + item;
			if (encoding.GetByteCount(s) > maxBytes)
			{
				break;
			}
			stringBuilder.Append(item.ToString());
		}
		return stringBuilder.ToString();
	}

	private static (string Code, bool IsTransient) ClassifyConnectionFailure(Exception error, string stage)
	{
		if (error is SaslTimeoutException) return ("sasl_timeout", true);
		if (error is TimeoutException)
		{
			return (Code: "connection_timeout", IsTransient: true);
		}
		if (stage == "tls_handshake")
		{
			if (ContainsException<IOException>(error) || ContainsException<SocketException>(error))
			{
				return (Code: "tls_interrupted", IsTransient: true);
			}
			if (ContainsException<AuthenticationException>(error))
			{
				return (Code: "tls_failed", IsTransient: false);
			}
		}
		if (stage == "websocket_handshake")
		{
			if (ContainsException<AuthenticationException>(error)) return ("tls_failed", false);
			if (!ContainsException<SocketException>(error) && !ContainsException<IOException>(error))
				return ("websocket_failed", true);
		}
		if (error is WebSocketException) return ("connection_interrupted", true);
		if (ContainsException<SocketException>(error))
		{
			return (Code: "network_failed", IsTransient: true);
		}
		if (ContainsException<IOException>(error))
		{
			return (Code: "connection_interrupted", IsTransient: true);
		}
		return (Code: "connection_failed", IsTransient: false);
	}

	private static bool ContainsException<TException>(Exception error) where TException : Exception
	{
		for (Exception ex = error; ex != null; ex = ex.InnerException)
		{
			if (ex is TException)
			{
				return true;
			}
		}
		return false;
	}

	private static string SafeError(Exception error)
	{
		List<string> list = new List<string>();
		Exception ex = error;
		while (ex != null && list.Count < 3)
		{
			string text = ex.Message.Replace('\r', ' ').Replace('\n', ' ').Trim();
			if (text.Length != 0 && !list.Contains<string>(text, StringComparer.Ordinal))
			{
				list.Add(text);
			}
			ex = ex.InnerException;
		}
		string text2 = string.Join(": ", list);
		if (text2.Length > 300)
		{
			return text2.Substring(0, 300);
		}
		return text2;
	}

	public async ValueTask DisposeAsync()
	{
		await StopAsync();
		stop.Dispose();
		sendLock.Dispose();
	}
}
