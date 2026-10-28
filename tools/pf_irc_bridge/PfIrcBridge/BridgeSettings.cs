using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Text;

namespace PfIrcBridge;

internal sealed record BridgeSettings(bool FailoverEnabled, string FailoverPrimary, IReadOnlyList<string> FailoverNodes, bool HeartbeatEnabled, TimeSpan HeartbeatIdleInterval, TimeSpan HeartbeatReplyTimeout, int HeartbeatMissedLimit, TimeSpan PresenceDebounceInterval, IReadOnlyList<int> ReconnectDelaysSeconds, TimeSpan StableConnectionInterval, TimeSpan ConnectTimeout, int InitialConnectRetryCount, TimeSpan InitialConnectRetryDelay)
{
	public string AwayMessage { get; init; } = "Playing Anomaly";

	public static BridgeSettings Defaults { get; } = new BridgeSettings(FailoverEnabled: false, "nexus.hybridirc.com", new string[2] { "sirius.hybridirc.com", "irc.hybridirc.com" }, HeartbeatEnabled: true, TimeSpan.FromSeconds(60.0), TimeSpan.FromSeconds(60.0), 3, TimeSpan.FromSeconds(3.0), new int[5] { 15, 30, 60, 120, 300 }, TimeSpan.FromSeconds(300.0), TimeSpan.FromSeconds(15.0), 1, TimeSpan.FromSeconds(1.0));

	private const int MinimumSeconds = 1;

	private const int MaximumSeconds = 3600;

	public static BridgeSettings Load(string? path)
	{
		if (string.IsNullOrWhiteSpace(path))
		{
			DiagnosticLog.Write("bridge_config_default", "no config path supplied");
			return Defaults;
		}
		try
		{
			string fullPath = Path.GetFullPath(path.Trim());
			if (!File.Exists(fullPath))
			{
				DiagnosticLog.Write("bridge_config_default", "config_missing path=" + fullPath);
				return Defaults;
			}
			Dictionary<string, string> values = ReadSection(fullPath, "bridge");
			BridgeSettings bridgeSettings = new BridgeSettings(ReadBool(values, "failover_enabled", Defaults.FailoverEnabled), ReadServer(values, "failover_primary", Defaults.FailoverPrimary), ReadServers(values, "failover_nodes", Defaults.FailoverNodes), ReadBool(values, "heartbeat_enabled", Defaults.HeartbeatEnabled), TimeSpan.FromSeconds(ReadInt(values, "heartbeat_idle_seconds", (int)Defaults.HeartbeatIdleInterval.TotalSeconds, 1, 3600)), TimeSpan.FromSeconds(ReadInt(values, "heartbeat_reply_timeout_seconds", (int)Defaults.HeartbeatReplyTimeout.TotalSeconds, 1, 3600)), ReadInt(values, "heartbeat_missed_limit", Defaults.HeartbeatMissedLimit, 1, 10), TimeSpan.FromMilliseconds(ReadInt(values, "presence_debounce_ms", (int)Defaults.PresenceDebounceInterval.TotalMilliseconds, 100, 60000)), ReadDelays(values, "reconnect_delays_seconds", Defaults.ReconnectDelaysSeconds), TimeSpan.FromSeconds(ReadInt(values, "stable_connection_seconds", (int)Defaults.StableConnectionInterval.TotalSeconds, 1, 3600)), TimeSpan.FromSeconds(ReadInt(values, "connect_timeout_seconds", (int)Defaults.ConnectTimeout.TotalSeconds, 1, 300)), ReadInt(values, "initial_connect_retries", Defaults.InitialConnectRetryCount, 0, 5), TimeSpan.FromSeconds(ReadInt(values, "initial_connect_retry_delay_seconds", (int)Defaults.InitialConnectRetryDelay.TotalSeconds, 1, 30)));
			bridgeSettings = bridgeSettings with { AwayMessage = ReadAwayMessage(values) };
			DiagnosticLog.Write("bridge_config_loaded", $"path={fullPath} failover={bridgeSettings.FailoverEnabled} failover_primary={bridgeSettings.FailoverPrimary} failover_nodes={string.Join(',', bridgeSettings.FailoverNodes)} heartbeat={bridgeSettings.HeartbeatEnabled} idle_seconds={bridgeSettings.HeartbeatIdleInterval.TotalSeconds:0} timeout_seconds={bridgeSettings.HeartbeatReplyTimeout.TotalSeconds:0} missed_limit={bridgeSettings.HeartbeatMissedLimit} presence_debounce_ms={bridgeSettings.PresenceDebounceInterval.TotalMilliseconds:0} reconnect_delays={string.Join(',', bridgeSettings.ReconnectDelaysSeconds)} stable_seconds={bridgeSettings.StableConnectionInterval.TotalSeconds:0} connect_timeout_seconds={bridgeSettings.ConnectTimeout.TotalSeconds:0} initial_connect_retries={bridgeSettings.InitialConnectRetryCount} initial_connect_retry_delay_seconds={bridgeSettings.InitialConnectRetryDelay.TotalSeconds:0}");
			return bridgeSettings;
		}
		catch (Exception ex)
		{
			DiagnosticLog.Write("bridge_config_default", "config_error=" + ex.GetType().Name + ": " + ex.Message);
			return Defaults;
		}
	}

	public IReadOnlyList<string> ResolveServerSequence(string profileAddress)
	{
		List<string> list = new List<string> { profileAddress };
		if (!FailoverEnabled || !profileAddress.Equals(FailoverPrimary, StringComparison.OrdinalIgnoreCase))
		{
			return list;
		}
		foreach (string failoverNode in FailoverNodes)
		{
			if (!list.Contains<string>(failoverNode, StringComparer.OrdinalIgnoreCase))
			{
				list.Add(failoverNode);
			}
		}
		return list;
	}

	private static Dictionary<string, string> ReadSection(string path, string requestedSection)
	{
		Dictionary<string, string> dictionary = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
		string text = string.Empty;
		foreach (string item in File.ReadLines(path))
		{
			string text2 = item.TrimStart('\ufeff');
			int num = text2.IndexOf(';');
			if (num >= 0)
			{
				text2 = text2.Substring(0, num);
			}
			text2 = text2.Trim();
			if (text2.Length == 0)
			{
				continue;
			}
			if (text2.StartsWith('[') && text2.EndsWith(']'))
			{
				string text3 = text2;
				text = text3.Substring(1, text3.Length - 1 - 1).Trim();
			}
			else
			{
				if (!text.Equals(requestedSection, StringComparison.OrdinalIgnoreCase))
				{
					continue;
				}
				int num2 = text2.IndexOf('=');
				if (num2 > 0)
				{
					string text4 = text2.Substring(0, num2).Trim();
					string text3 = text2;
					int num3 = num2 + 1;
					string value = text3.Substring(num3, text3.Length - num3).Trim();
					if (text4.Length != 0)
					{
						dictionary[text4] = value;
					}
				}
			}
		}
		return dictionary;
	}

	private static string ReadAwayMessage(IReadOnlyDictionary<string, string> values)
	{
		if (!values.TryGetValue("away_message", out string value)) return Defaults.AwayMessage;
		if (!string.IsNullOrWhiteSpace(value) && !value.Any(char.IsControl) &&
			Encoding.UTF8.GetByteCount(value) <= 300) return value;
		DiagnosticLog.Write("bridge_config_value_ignored", "key=away_message value=empty_control_or_too_long");
		return Defaults.AwayMessage;
	}

	private static bool ReadBool(IReadOnlyDictionary<string, string> values, string key, bool fallback)
	{
		if (!values.TryGetValue(key, out string value))
		{
			return fallback;
		}
		if (value.Equals("true", StringComparison.OrdinalIgnoreCase) || value == "1" || value.Equals("yes", StringComparison.OrdinalIgnoreCase))
		{
			return true;
		}
		if (value.Equals("false", StringComparison.OrdinalIgnoreCase) || value == "0" || value.Equals("no", StringComparison.OrdinalIgnoreCase))
		{
			return false;
		}
		DiagnosticLog.Write("bridge_config_value_ignored", "key=" + key + " value=" + value);
		return fallback;
	}

	private static int ReadInt(IReadOnlyDictionary<string, string> values, string key, int fallback, int minimum, int maximum)
	{
		if (!values.TryGetValue(key, out string value))
		{
			return fallback;
		}
		if (int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out var result) && result >= minimum && result <= maximum)
		{
			return result;
		}
		DiagnosticLog.Write("bridge_config_value_ignored", "key=" + key + " value=" + value);
		return fallback;
	}

	private static IReadOnlyList<int> ReadDelays(IReadOnlyDictionary<string, string> values, string key, IReadOnlyList<int> fallback)
	{
		if (!values.TryGetValue(key, out string value))
		{
			return fallback;
		}
		List<int> list = new List<int>();
		string[] array = value.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
		for (int i = 0; i < array.Length; i++)
		{
			if (!int.TryParse(array[i], NumberStyles.None, CultureInfo.InvariantCulture, out var result) || result < 1 || result > 3600)
			{
				DiagnosticLog.Write("bridge_config_value_ignored", "key=" + key + " value=" + value);
				return fallback;
			}
			list.Add(result);
			if (list.Count > 16)
			{
				DiagnosticLog.Write("bridge_config_value_ignored", "key=" + key + " value=too_many_entries");
				return fallback;
			}
		}
		if (list.Count == 0)
		{
			DiagnosticLog.Write("bridge_config_value_ignored", "key=" + key + " value=empty");
			return fallback;
		}
		return list;
	}

	private static string ReadServer(IReadOnlyDictionary<string, string> values, string key, string fallback)
	{
		if (!values.TryGetValue(key, out string value))
		{
			return fallback;
		}
		value = value.Trim();
		if (IsValidServer(value))
		{
			return value;
		}
		DiagnosticLog.Write("bridge_config_value_ignored", "key=" + key + " value=" + value);
		return fallback;
	}

	private static IReadOnlyList<string> ReadServers(IReadOnlyDictionary<string, string> values, string key, IReadOnlyList<string> fallback)
	{
		if (!values.TryGetValue(key, out string value))
		{
			return fallback;
		}
		List<string> list = new List<string>();
		string[] array = value.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
		foreach (string text in array)
		{
			if (!IsValidServer(text) || list.Contains<string>(text, StringComparer.OrdinalIgnoreCase))
			{
				DiagnosticLog.Write("bridge_config_value_ignored", "key=" + key + " value=" + value);
				return fallback;
			}
			list.Add(text);
			if (list.Count > 16)
			{
				DiagnosticLog.Write("bridge_config_value_ignored", "key=" + key + " value=too_many_entries");
				return fallback;
			}
		}
		if (list.Count == 0)
		{
			DiagnosticLog.Write("bridge_config_value_ignored", "key=" + key + " value=empty");
			return fallback;
		}
		return list;
	}

	private static bool IsValidServer(string value)
	{
		int length = value.Length;
		if (length >= 1 && length <= 253 && !value.Any(char.IsWhiteSpace) && !value.Any(char.IsControl) && !value.Contains("://", StringComparison.Ordinal) && value.IndexOfAny(new char[5] { '/', '\\', ':', ',', ';' }) < 0)
		{
			return Uri.CheckHostName(value) != UriHostNameType.Unknown;
		}
		return false;
	}

	[CompilerGenerated]
	private BridgeSettings(BridgeSettings original)
	{
		FailoverEnabled = original.FailoverEnabled;
		FailoverPrimary = original.FailoverPrimary;
		FailoverNodes = original.FailoverNodes;
		HeartbeatEnabled = original.HeartbeatEnabled;
		HeartbeatIdleInterval = original.HeartbeatIdleInterval;
		HeartbeatReplyTimeout = original.HeartbeatReplyTimeout;
		HeartbeatMissedLimit = original.HeartbeatMissedLimit;
		PresenceDebounceInterval = original.PresenceDebounceInterval;
		AwayMessage = original.AwayMessage;
		ReconnectDelaysSeconds = original.ReconnectDelaysSeconds;
		StableConnectionInterval = original.StableConnectionInterval;
		ConnectTimeout = original.ConnectTimeout;
		InitialConnectRetryCount = original.InitialConnectRetryCount;
		InitialConnectRetryDelay = original.InitialConnectRetryDelay;
	}
}
