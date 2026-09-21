using System;
using System.IO;
using System.Text;

namespace PfIrcBridge;

internal static class DiagnosticLog
{
	private const long MaximumBytes = 2097152L;

	private static readonly object Sync = new object();

	private static string? path;

	public static void Initialize(string? requestedPath)
	{
		if (string.IsNullOrWhiteSpace(requestedPath))
		{
			return;
		}
		try
		{
			path = Path.GetFullPath(requestedPath);
			string directoryName = Path.GetDirectoryName(path);
			if (!string.IsNullOrEmpty(directoryName))
			{
				Directory.CreateDirectory(directoryName);
			}
			RotateIfNeeded();
			Write("log_ready", "diagnostics enabled; secrets and message text are excluded");
		}
		catch
		{
			path = null;
		}
	}

	public static void Write(string eventName, string? detail = null)
	{
		string text = path;
		if (text == null)
		{
			return;
		}
		try
		{
			lock (Sync)
			{
				RotateIfNeeded();
				string value = Clean(eventName, 64);
				string text2 = Clean(detail ?? string.Empty, 900);
				string text3 = $"{DateTimeOffset.UtcNow:O} pid={Environment.ProcessId} event={value}";
				if (text2.Length != 0)
				{
					text3 = text3 + " " + text2;
				}
				File.AppendAllText(text, text3 + Environment.NewLine, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: false));
			}
		}
		catch
		{
		}
	}

	private static void RotateIfNeeded()
	{
		if (path != null && File.Exists(path) && new FileInfo(path).Length >= 2097152)
		{
			string destFileName = path + ".1";
			File.Move(path, destFileName, overwrite: true);
		}
	}

	private static string Clean(string value, int limit)
	{
		StringBuilder stringBuilder = new StringBuilder(Math.Min(value.Length, limit));
		foreach (char c in value)
		{
			stringBuilder.Append(char.IsControl(c) ? ' ' : c);
			if (stringBuilder.Length >= limit)
			{
				break;
			}
		}
		return stringBuilder.ToString().Trim();
	}
}
