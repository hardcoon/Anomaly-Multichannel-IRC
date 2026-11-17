using System;
using System.Collections.Concurrent;
using System.Collections.Generic;

namespace PfIrcBridge;

internal sealed class ChannelRuntime
{
	public ChannelProfile Definition { get; set; }

	public ConcurrentDictionary<string, string> Users { get; } = new(StringComparer.OrdinalIgnoreCase);

	public Dictionary<string, string>? NamesSnapshot { get; set; }

	public bool Removed { get; set; }

	public bool Parted { get; set; }

	public bool WaitingGuard { get; set; }

	public bool JoinSent { get; set; }

	public bool Joined { get; set; }

	public bool ModeVerified { get; set; }
	public int ModeVerificationAttempts { get; set; }
	public bool ModeQueryPending { get; set; }
	public bool GuardVerified { get; set; }
	public bool JoinQueued { get; set; }
	public bool JoinInProgress { get; set; }
	public int WorkGeneration { get; set; }

	public bool Ready { get; set; }

	public DateTime GuardDeadline { get; set; } = DateTime.MaxValue;

	public DateTime JoinDeadline { get; set; } = DateTime.MaxValue;

	public DateTime ModeDeadline { get; set; } = DateTime.MaxValue;

	public string Topic { get; set; } = string.Empty;

	public string State { get; set; } = "starting";

	public string Detail { get; set; } = string.Empty;

	public ChannelRuntime(ChannelProfile definition)
	{
		Definition = definition;
	}

	public void ResetForConnection()
	{
		WorkGeneration++;
		ModeQueryPending = false;
		GuardVerified = false;
		JoinQueued = false;
		JoinInProgress = false;
		Users.Clear();
		NamesSnapshot = null;
		Parted = false;
		WaitingGuard = false;
		JoinSent = false;
		Joined = false;
		ModeVerified = false;
		ModeVerificationAttempts = 0;
		Ready = false;
		GuardDeadline = DateTime.MaxValue;
		JoinDeadline = DateTime.MaxValue;
		ModeDeadline = DateTime.MaxValue;
		Topic = string.Empty;
		State = "connecting";
		Detail = string.Empty;
	}
}
