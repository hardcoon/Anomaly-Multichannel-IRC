using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;

namespace PfIrcBridge;

internal static class Wire
{
	public const string Version = "5";

	public static string Encode(params string?[] fields)
	{
		return string.Join('\t', fields.Select(Escape));
	}

	public static string[] Decode(string line)
	{
		return line.Split('\t').Select(Unescape).ToArray();
	}

	private static string Escape(string? value)
	{
		if (string.IsNullOrEmpty(value))
		{
			return string.Empty;
		}
		byte[] bytes = Encoding.UTF8.GetBytes(value);
		StringBuilder stringBuilder = new StringBuilder(bytes.Length);
		byte[] array = bytes;
		for (int i = 0; i < array.Length; i++)
		{
			byte b = array[i];
			if ((b >= 97 && b <= 122) || (b >= 65 && b <= 90) || (b >= 48 && b <= 57) || b == 45 || b == 95 || b == 46 || b == 35 || b == 32)
			{
				stringBuilder.Append((char)b);
				continue;
			}
			stringBuilder.Append('%');
			stringBuilder.Append(b.ToString("X2", CultureInfo.InvariantCulture));
		}
		return stringBuilder.ToString();
	}

	private static string Unescape(string value)
	{
		if (value.IndexOf('%') < 0)
		{
			return value;
		}
		using MemoryStream memoryStream = new MemoryStream(value.Length);
		for (int i = 0; i < value.Length; i++)
		{
			if (value[i] == '%' && i + 2 < value.Length && byte.TryParse(value.AsSpan(i + 1, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var result))
			{
				memoryStream.WriteByte(result);
				i += 2;
				continue;
			}
			byte[] bytes = Encoding.UTF8.GetBytes(value[i].ToString());
			foreach (byte value2 in bytes)
			{
				memoryStream.WriteByte(value2);
			}
		}
		return Encoding.UTF8.GetString(memoryStream.ToArray());
	}
}
