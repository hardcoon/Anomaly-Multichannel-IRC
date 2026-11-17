using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace PfIrcBridge;

internal sealed class SaslTimeoutException : TimeoutException
{
	public SaslTimeoutException() : base("Account authentication timed out.") { }
}

internal sealed class SaslAuthenticator
{
	private readonly SaslCredentials credentials;
	private readonly Func<string, CancellationToken, Task> send;
	private readonly Func<Task> authenticated;
	private readonly List<string> capabilities = new();
	private string stage = "ls";
	private readonly DateTime deadline;
	public bool Complete => stage == "complete";

	public SaslAuthenticator(SaslCredentials credentials, Func<string, CancellationToken, Task> send,
		Func<Task> authenticated)
	{
		this.credentials = credentials; this.send = send; this.authenticated = authenticated;
		deadline = DateTime.UtcNow.AddSeconds(30);
	}

	public void CheckTimeout(DateTime now)
	{
		if (!Complete && now >= deadline)
			throw new SaslTimeoutException();
	}

	public async Task<bool> HandleAsync(IrcMessage message, CancellationToken token)
	{
		CheckTimeout(DateTime.UtcNow);
		if (message.Command == "CAP" && message.Parameters.Count >= 3)
		{
			string operation = message.Parameters[1].ToUpperInvariant();
			string[] values = message.Parameters.Last().Split(' ', StringSplitOptions.RemoveEmptyEntries);
			if (operation == "LS" && stage == "ls")
			{
				capabilities.AddRange(values);
				if (capabilities.Count > 512) Fail("sasl_unavailable");
				if (message.Parameters.Count >= 4 && message.Parameters[2] == "*") return true;
				string? capability = capabilities.FirstOrDefault(c => c == "sasl" || c.StartsWith("sasl="));
				if (capability == null || (capability.Contains('=') &&
					!capability.Substring(5).Split(',').Contains("PLAIN", StringComparer.OrdinalIgnoreCase)))
					Fail("sasl_unavailable");
				stage = "ack";
				await send("CAP REQ :sasl" + (capabilities.Contains("away-notify") ? " away-notify" : ""), token);
				return true;
			}
			if (operation == "NAK" && stage == "ack") Fail("sasl_unavailable");
			if (operation == "ACK" && stage == "ack" && values.Any(c => c == "sasl" || c.StartsWith("sasl=")))
			{
				stage = "challenge";
				await send("AUTHENTICATE PLAIN", token);
				return true;
			}
		}
		if (message.Command == "AUTHENTICATE")
		{
			if (stage != "challenge" || message.Parameters.Count != 1 || message.Parameters[0] != "+")
				Fail("sasl_failed");
			byte[] raw = Encoding.UTF8.GetBytes("\0" + credentials.Account + "\0" + credentials.Password);
			string payload;
			try { payload = Convert.ToBase64String(raw); }
			finally { CryptographicOperations.ZeroMemory(raw); }
			stage = "result";
			for (int offset = 0; offset < payload.Length; offset += 400)
				await send("AUTHENTICATE " + payload.Substring(offset, Math.Min(400, payload.Length - offset)), token);
			if (payload.Length % 400 == 0) await send("AUTHENTICATE +", token);
			return true;
		}
		if (message.Command == "903")
		{
			if (Complete) return true;
			if (stage != "result") Fail("sasl_failed");
			stage = "complete";
			await authenticated();
			await send("CAP END", token);
			return true;
		}
		if (message.Command is "902" or "904" or "905" or "906" or "907") Fail("sasl_failed");
		if (message.Command == "001" && !Complete) Fail("sasl_failed");
		return false;
	}

	private static void Fail(string code) => throw new PermanentIrcException(code,
		code == "sasl_unavailable" ? "This server does not offer SASL PLAIN authentication." :
		"Account authentication failed. Check the login and password.");
}
