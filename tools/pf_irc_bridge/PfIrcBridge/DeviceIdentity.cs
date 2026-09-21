using System;
using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32;

namespace PfIrcBridge;

internal static class DeviceIdentity
{
	internal sealed record SyncResult(Guid Id, string Source, bool Rewritten);

	private const string CryptographyKey = @"SOFTWARE\Microsoft\Cryptography";

	private const string Namespace = "Anomaly-Multichannel-IRC/device/v1";

	public static SyncResult Synchronize(string identityPath)
	{
		string? machineGuid = ReadMachineGuid();
		Guid id;
		string source;
		if (!string.IsNullOrWhiteSpace(machineGuid))
		{
			id = Derive(machineGuid);
			source = "machine_guid";
		}
		else if (TryReadIdentity(identityPath, out Guid storedId, out _))
		{
			id = storedId;
			source = "existing_file";
		}
		else
		{
			id = Guid.NewGuid();
			source = "random_fallback";
		}
		bool rewritten = WriteIfNeeded(identityPath, id, DateTime.UtcNow);
		return new SyncResult(id, source, rewritten);
	}

	internal static Guid Derive(string machineGuid)
	{
		string normalized = NormalizeMachineGuid(machineGuid);
		byte[] digest = SHA256.HashData(Encoding.UTF8.GetBytes(Namespace + "\0" + normalized));
		string hex = Convert.ToHexString(digest).ToLowerInvariant();
		char variant = "89ab"[digest[8] & 3];
		string value = $"{hex.Substring(0, 8)}-{hex.Substring(8, 4)}-4{hex.Substring(13, 3)}-" +
			$"{variant}{hex.Substring(17, 3)}-{hex.Substring(20, 12)}";
		return Guid.ParseExact(value, "D");
	}

	internal static bool SynchronizeForTest(string identityPath, string machineGuid, DateTime nowUtc)
	{
		return WriteIfNeeded(identityPath, Derive(machineGuid), nowUtc);
	}

	private static string NormalizeMachineGuid(string value)
	{
		string trimmed = value.Trim();
		if (Guid.TryParse(trimmed, out Guid parsed) && parsed != Guid.Empty)
		{
			return parsed.ToString("D").ToLowerInvariant();
		}
		if (trimmed.Length < 8 || trimmed.Length > 128 || trimmed.IndexOfAny(new[] { '\r', '\n', '\0' }) >= 0)
		{
			throw new InvalidDataException("Windows MachineGuid is invalid.");
		}
		return trimmed.ToLowerInvariant();
	}

	private static string? ReadMachineGuid()
	{
		foreach (RegistryView view in new[] { RegistryView.Registry64, RegistryView.Registry32 })
		{
			try
			{
				using RegistryKey baseKey = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, view);
				using RegistryKey? key = baseKey.OpenSubKey(CryptographyKey, writable: false);
				string? value = key?.GetValue("MachineGuid") as string;
				if (!string.IsNullOrWhiteSpace(value))
				{
					return value;
				}
			}
			catch (Exception exception) when (exception is UnauthorizedAccessException || exception is IOException || exception is System.Security.SecurityException)
			{
			}
		}
		return null;
	}

	private static bool WriteIfNeeded(string identityPath, Guid id, DateTime nowUtc)
	{
		bool validExisting = TryReadIdentity(identityPath, out Guid storedId, out string? createdAt);
		if (validExisting && storedId == id)
		{
			return false;
		}
		if (!IsTimestamp(createdAt))
		{
			createdAt = nowUtc.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);
		}
		string content = "[identity]\r\ninstall_id = " + id.ToString("D") + "\r\ncreated_at_utc = " + createdAt + "\r\n";
		WriteAtomic(identityPath, content);
		return true;
	}

	private static bool TryReadIdentity(string identityPath, out Guid id, out string? createdAt)
	{
		id = Guid.Empty;
		createdAt = null;
		try
		{
			if (!File.Exists(identityPath))
			{
				return false;
			}
			foreach (string rawLine in File.ReadLines(identityPath, Encoding.UTF8))
			{
				string line = rawLine.Trim();
				int separator = line.IndexOf('=');
				if (separator <= 0)
				{
					continue;
				}
				string key = line.Substring(0, separator).Trim();
				string value = line.Substring(separator + 1).Trim();
				if (key.Equals("install_id", StringComparison.OrdinalIgnoreCase))
				{
					Guid.TryParse(value, out id);
				}
				else if (key.Equals("created_at_utc", StringComparison.OrdinalIgnoreCase))
				{
					createdAt = value;
				}
			}
		}
		catch (Exception exception) when (exception is IOException || exception is UnauthorizedAccessException)
		{
			return false;
		}
		return IsSupportedId(id);
	}

	private static bool IsSupportedId(Guid id)
	{
		if (id == Guid.Empty)
		{
			return false;
		}
		string value = id.ToString("D");
		return value[14] == '4' && "89ab".IndexOf(value[19]) >= 0;
	}

	private static bool IsTimestamp(string? value)
	{
		return DateTime.TryParseExact(value, "yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture,
			DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out _);
	}

	private static void WriteAtomic(string identityPath, string content)
	{
		string fullPath = Path.GetFullPath(identityPath);
		string? directory = Path.GetDirectoryName(fullPath);
		if (string.IsNullOrWhiteSpace(directory))
		{
			throw new InvalidDataException("Identity file path has no parent directory.");
		}
		Directory.CreateDirectory(directory);
		string temporaryPath = fullPath + "." + Environment.ProcessId.ToString(CultureInfo.InvariantCulture) + ".tmp";
		try
		{
			File.WriteAllText(temporaryPath, content, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
			File.Move(temporaryPath, fullPath, overwrite: true);
		}
		finally
		{
			try
			{
				if (File.Exists(temporaryPath))
				{
					File.Delete(temporaryPath);
				}
			}
			catch
			{
			}
		}
	}
}
