using System;
using System.Text;

namespace PfIrcBridge;

// Secrets are deliberately kept out of ConnectionProfile (a printable record),
// diagnostic messages, session snapshots, and chat/history events.
internal sealed class SaslCredentials
{
	public string Account { get; }
	public string Password { get; }
	public bool Remember { get; }

	public SaslCredentials(string account, string password, bool remember)
	{
		if (!ConnectionProfile.IsValidNick(account) || !IsValidPassword(password))
			throw new PermanentIrcException("sasl_password_invalid", "The account password is invalid or too long.");
		Account = account;
		Password = password;
		Remember = remember;
	}

	public static bool IsValidPassword(string value)
	{
		if (string.IsNullOrEmpty(value) || Encoding.UTF8.GetByteCount(value) > 512) return false;
		foreach (char c in value) if (char.IsControl(c)) return false;
		return true;
	}

	public bool Matches(SaslCredentials? other) => other != null && Account == other.Account &&
		Password == other.Password && Remember == other.Remember;

	public override string ToString() => "SASL credentials [redacted]";
}
