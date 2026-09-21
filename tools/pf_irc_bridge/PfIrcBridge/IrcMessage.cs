using System;
using System.Collections.Generic;

namespace PfIrcBridge;

internal sealed class IrcMessage
{
	public string Prefix { get; private init; } = string.Empty;

	public string Command { get; private init; } = string.Empty;

	public IReadOnlyList<string> Parameters { get; private init; } = Array.Empty<string>();

	public string Nick => Prefix.Split('!', 2)[0];

	public string UserHost
	{
		get
		{
			int num = Prefix.IndexOf('!');
			if (num < 0 || num + 1 >= Prefix.Length)
			{
				return Prefix;
			}
			string prefix = Prefix;
			int num2 = num + 1;
			return prefix.Substring(num2, prefix.Length - num2);
		}
	}

	public static bool TryParse(string line, out IrcMessage? message)
	{
		message = null;
		if (string.IsNullOrEmpty(line) || line.Length > 8192)
		{
			return false;
		}
		int i = 0;
		string prefix = string.Empty;
		if (line[0] == ':')
		{
			int num = line.IndexOf(' ');
			if (num <= 1)
			{
				return false;
			}
			prefix = line.Substring(1, num - 1);
			i = num + 1;
		}
		for (; i < line.Length && line[i] == ' '; i++)
		{
		}
		int num2 = line.IndexOf(' ', i);
		string text2;
		if (num2 < 0)
		{
			string text = line;
			int num3 = i;
			text2 = text.Substring(num3, text.Length - num3);
			i = line.Length;
		}
		else
		{
			int num3 = i;
			text2 = line.Substring(num3, num2 - num3);
			i = num2 + 1;
		}
		if (text2.Length == 0)
		{
			return false;
		}
		List<string> list = new List<string>();
		while (i < line.Length)
		{
			for (; i < line.Length && line[i] == ' '; i++)
			{
			}
			if (i >= line.Length)
			{
				break;
			}
			int num3;
			if (line[i] == ':')
			{
				string text = line;
				num3 = i + 1;
				list.Add(text.Substring(num3, text.Length - num3));
				break;
			}
			int num4 = line.IndexOf(' ', i);
			if (num4 < 0)
			{
				string text = line;
				num3 = i;
				list.Add(text.Substring(num3, text.Length - num3));
				break;
			}
			num3 = i;
			list.Add(line.Substring(num3, num4 - num3));
			i = num4 + 1;
		}
		message = new IrcMessage
		{
			Prefix = prefix,
			Command = text2.ToUpperInvariant(),
			Parameters = list
		};
		return true;
	}
}
