using System;
using System.Security.Cryptography;
using System.Text;

namespace PfIrcBridge;

internal static class Identity
{
	public static string HostHash(string userHost)
	{
		byte[] array = SHA256.HashData(Encoding.UTF8.GetBytes(userHost.Trim().ToLowerInvariant()));
		return "host:" + Convert.ToHexString(array.AsSpan(0, 8)).ToLowerInvariant();
	}
}
