using System;
using System.IO;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

namespace PfIrcBridge;

internal sealed class CredentialStore
{
	private readonly string root;
	public CredentialStore(string? directory = null)
	{
		string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData,
			Environment.SpecialFolderOption.DoNotVerify);
		if (string.IsNullOrWhiteSpace(local)) local = Environment.GetEnvironmentVariable("LOCALAPPDATA") ?? "";
		if (directory == null && string.IsNullOrWhiteSpace(local))
			throw new IOException("The Windows user data folder is unavailable.");
		root = directory ?? Path.Combine(local, "AnomalyMultichannelIRC", "credentials");
		if (!Path.IsPathFullyQualified(root)) throw new IOException("The credential folder must be an absolute path.");
	}

	// Scope to the selected server and account, never a user-editable history namespace.
	private static byte[] Scope(string address, int port, string account)
	{
		if (address.Length < 1 || address.Length > 253 || port < 1 || port > 65535 ||
			!ConnectionProfile.IsValidNick(account)) throw new IOException("Invalid credential scope.");
		return SHA256.HashData(Encoding.UTF8.GetBytes("AMCIRC-SASL-1\n" +
			address.Trim().ToLowerInvariant() + "\n" + port + "\n" +
			account.ToLowerInvariant().Replace('[', '{').Replace(']', '}').Replace('\\', '|').Replace('^', '~')));
	}

	private string FileName(byte[] scope) => Path.Combine(root, Convert.ToHexString(scope).ToLowerInvariant() + ".bin");

	public string? Load(string address, int port, string account)
	{
		byte[] scope = Scope(address, port, account);
		string path = FileName(scope);
		if (!File.Exists(path)) return null;
		if (new FileInfo(path).Length > 16384) throw new IOException("Invalid credential file.");
		byte[] clear = Protect(File.ReadAllBytes(path), scope, decrypt: true);
		try
		{
			string password = new UTF8Encoding(false, true).GetString(clear);
			if (!SaslCredentials.IsValidPassword(password)) throw new IOException("Invalid stored credential.");
			return password;
		}
		finally { CryptographicOperations.ZeroMemory(clear); }
	}

	public void Save(string address, int port, string account, string password)
	{
		if (!SaslCredentials.IsValidPassword(password)) throw new IOException("Invalid credential.");
		byte[] scope = Scope(address, port, account);
		byte[] clear = Encoding.UTF8.GetBytes(password);
		byte[] encrypted;
		try { encrypted = Protect(clear, scope, decrypt: false); }
		finally { CryptographicOperations.ZeroMemory(clear); }
		Directory.CreateDirectory(root);
		string destination = FileName(scope);
		string temporary = destination + "." + Guid.NewGuid().ToString("N") + ".tmp";
		try
		{
			File.WriteAllBytes(temporary, encrypted);
			File.Move(temporary, destination, overwrite: true);
		}
		finally { if (File.Exists(temporary)) File.Delete(temporary); }
	}

	public void Delete(string address, int port, string account) => File.Delete(FileName(Scope(address, port, account)));

	public static void LogFailure(string operation, Exception error)
	{
		// Never log exception messages, paths, account names, or secret values.
		Exception cause = error.InnerException ?? error;
		DiagnosticLog.Write("credential_" + operation + "_failed",
			$"type={error.GetType().Name} hresult=0x{error.HResult:X8} " +
			$"site={error.TargetSite?.DeclaringType?.Name}.{error.TargetSite?.Name} " +
			$"inner={cause.GetType().Name} inner_hresult=0x{cause.HResult:X8} " +
			$"win32={(cause is Win32Exception native ? native.NativeErrorCode : 0)}");
	}

	[StructLayout(LayoutKind.Sequential)]
	private struct DataBlob { public int Length; public IntPtr Data; }
	[DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static extern bool CryptProtectData(ref DataBlob input, string? description,
		ref DataBlob entropy, IntPtr reserved, IntPtr prompt, int flags, out DataBlob output);
	[DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static extern bool CryptUnprotectData(ref DataBlob input, IntPtr description,
		ref DataBlob entropy, IntPtr reserved, IntPtr prompt, int flags, out DataBlob output);
	[DllImport("kernel32.dll")]
	private static extern IntPtr LocalFree(IntPtr memory);

	private static byte[] Protect(byte[] data, byte[] entropy, bool decrypt)
	{
		GCHandle inputPin = GCHandle.Alloc(data, GCHandleType.Pinned);
		GCHandle entropyPin = GCHandle.Alloc(entropy, GCHandleType.Pinned);
		DataBlob output = default;
		try
		{
			var input = new DataBlob { Length = data.Length, Data = inputPin.AddrOfPinnedObject() };
			var salt = new DataBlob { Length = entropy.Length, Data = entropyPin.AddrOfPinnedObject() };
			bool ok = decrypt
				? CryptUnprotectData(ref input, IntPtr.Zero, ref salt, IntPtr.Zero, IntPtr.Zero, 1, out output)
				: CryptProtectData(ref input, null, ref salt, IntPtr.Zero, IntPtr.Zero, 1, out output);
			if (!ok) throw new IOException("Windows credential protection is unavailable.",
				new Win32Exception(Marshal.GetLastWin32Error()));
			byte[] result = new byte[output.Length];
			Marshal.Copy(output.Data, result, 0, result.Length);
			return result;
		}
		finally
		{
			if (output.Data != IntPtr.Zero)
			{
				if (decrypt) for (int i = 0; i < output.Length; i++) Marshal.WriteByte(output.Data, i, 0);
				LocalFree(output.Data);
			}
			inputPin.Free(); entropyPin.Free();
		}
	}
}
