using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;

namespace PfIrcBridge;

internal sealed record ConnectionProfile(string Address, int Port, bool UseTls, string EncodingName, string Nick, IReadOnlyList<ChannelProfile> Channels, Guid InstallId, string Transport = "tcp", string WebSocketPath = "/", bool UseIpv6 = false)
{
	public bool IsWebSocket => Transport == "wss";

	private static bool TryTransport(string[] fields, int offset, ref bool tls, out string transport, out string path, out bool useIpv6, out string error)
	{
		transport = "tcp"; path = "/"; useIpv6 = false; error = "";
		if (fields.Length == offset) return true;
		if (fields.Length != offset + 2 && fields.Length != offset + 3) { error = "Invalid transport options."; return false; }
		if (fields.Length == offset + 3 && !TryBool(fields[offset + 2], out useIpv6)) { error = "IPv6 option must be true or false."; return false; }
		transport = fields[offset].Trim().ToLowerInvariant();
		path = fields[offset + 1].Trim();
		if (transport == "") transport = "tcp";
		if (path == "") path = "/";
		if (transport != "tcp" && transport != "wss") { error = "Transport must be tcp or wss."; return false; }
		if (path.Length > 1024 || path[0] != '/' || path.Any(c => char.IsControl(c) || char.IsWhiteSpace(c) || c is '?' or '#' or '\\' or ';' or '='))
		{ error = "WebSocket path must start with / and contain no spaces, query or fragment."; return false; }
		if (transport == "wss") tls = true;
		return true;
	}

	public static bool TryRegistration(string[] fields, out ConnectionProfile? profile, out string error)
	{
		profile = null;
		error = "Invalid registration profile.";
		if ((fields.Length != 7 && fields.Length != 9 && fields.Length != 10) || !TryCommon(fields[2], fields[3], fields[4], fields[5], fields[6], Guid.Empty.ToString(),
			out string address, out int port, out bool tls, out string encoding, out string nick, out Guid id, out error, false)) return false;
		if (!TryTransport(fields, 7, ref tls, out string transport, out string path, out bool useIpv6, out error)) return false;
		profile = new ConnectionProfile(address, port, tls, encoding, nick, Array.Empty<ChannelProfile>(), id, transport, path, useIpv6);
		return true;
	}

	public static bool TryParse(string[] fields, out ConnectionProfile? profile, out string error)
	{
		profile = null;
		error = string.Empty;
		if ((fields.Length == 11 || fields.Length == 13 || fields.Length == 14) && fields[6].StartsWith("#", StringComparison.Ordinal))
		{
			if (!TryCommon(fields[1], fields[2], fields[3], fields[4], fields[5], fields[10], out string address, out int port, out bool tls, out string encoding, out string nick, out Guid installId, out error) || !TryChannel(fields[6], fields[7], fields[8], fields[9], out ChannelProfile channel, out error))
			{
				return false;
			}
			if (!TryTransport(fields, 11, ref tls, out string transport, out string path, out bool useIpv6, out error)) return false;
			profile = new ConnectionProfile(address, port, tls, encoding, nick, new ChannelProfile[1] { channel }, installId, transport, path, useIpv6);
			return true;
		}
		if (fields.Length < 12 || !int.TryParse(fields[7], NumberStyles.None, CultureInfo.InvariantCulture, out var result) || result < 1 || result > 16 || (fields.Length != 8 + result * 4 && fields.Length != 10 + result * 4 && fields.Length != 11 + result * 4))
		{
			error = "CONNECT requires server settings and 1 to 16 channel groups.";
			return false;
		}
		if (!TryCommon(fields[1], fields[2], fields[3], fields[4], fields[5], fields[6], out string address2, out int port2, out bool tls2, out string encoding2, out string nick2, out Guid installId2, out error))
		{
			return false;
		}
		List<ChannelProfile> list = new List<ChannelProfile>(result);
		HashSet<string> hashSet = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
		for (int i = 0; i < result; i++)
		{
			int num = 8 + i * 4;
			if (!TryChannel(fields[num], fields[num + 1], fields[num + 2], fields[num + 3], out ChannelProfile channel2, out error))
			{
				return false;
			}
			if (!hashSet.Add(channel2.Name))
			{
				error = "Channel names must be unique within a preset.";
				return false;
			}
			list.Add(channel2);
		}
		if (!TryTransport(fields, 8 + result * 4, ref tls2, out string transport2, out string path2, out bool useIpv62, out error)) return false;
		profile = new ConnectionProfile(address2, port2, tls2, encoding2, nick2, list, installId2, transport2, path2, useIpv62);
		return true;
	}

	public bool EquivalentTo(ConnectionProfile candidate)
	{
		if (!Address.Equals(candidate.Address, StringComparison.OrdinalIgnoreCase) || Port != candidate.Port || UseTls != candidate.UseTls || UseIpv6 != candidate.UseIpv6 || Transport != candidate.Transport || (IsWebSocket && WebSocketPath != candidate.WebSocketPath) || !EncodingName.Equals(candidate.EncodingName, StringComparison.OrdinalIgnoreCase) || Nick != candidate.Nick || InstallId != candidate.InstallId || Channels.Count != candidate.Channels.Count)
		{
			return false;
		}
		for (int i = 0; i < Channels.Count; i++)
		{
			ChannelProfile channelProfile = Channels[i];
			ChannelProfile channelProfile2 = candidate.Channels[i];
			if (!channelProfile.Name.Equals(channelProfile2.Name, StringComparison.OrdinalIgnoreCase) || channelProfile.Key != channelProfile2.Key || channelProfile.RequireRegisteredChannel != channelProfile2.RequireRegisteredChannel || !channelProfile.RequiredModes.Equals(channelProfile2.RequiredModes, StringComparison.OrdinalIgnoreCase))
			{
				return false;
			}
		}
		return true;
	}

	public static bool TryChannel(string rawName, string rawKey, string rawGuard, string rawModes, out ChannelProfile? channel, out string error)
	{
		channel = null;
		error = string.Empty;
		string text = rawName.Trim();
		string text2 = rawKey.Trim();
		bool parsed;
		if (!IsValidChannel(text))
		{
			error = "Channel must start with # and contain no spaces or control characters.";
		}
		else if (text2.Length > 64 || text2.Any(char.IsWhiteSpace) || text2.Any(char.IsControl))
		{
			error = "Channel key is invalid.";
		}
		else if (!TryBool(rawGuard, out parsed))
		{
			error = "Registered-channel guard must be true or false.";
		}
		else
		{
			if (!rawModes.Any((char c) => !char.IsLetter(c)))
			{
				channel = new ChannelProfile(text, text2, parsed, rawModes.ToLowerInvariant());
				return true;
			}
			error = "Required modes must contain letters only.";
		}
		return false;
	}

	private static bool TryCommon(string rawAddress, string rawPort, string rawTls, string rawEncoding, string rawNick, string rawInstallId, out string address, out int port, out bool tls, out string encoding, out string nick, out Guid installId, out string error, bool requireIdentity = true)
	{
		address = rawAddress.Trim();
		nick = rawNick.Trim();
		port = 0;
		tls = false;
		encoding = string.Empty;
		installId = Guid.Empty;
		error = string.Empty;
		int length = address.Length;
		if (length < 1 || length > 253 || address.Any(char.IsWhiteSpace))
		{
			error = "Server address is invalid.";
		}
		else
		{
			if (int.TryParse(rawPort, NumberStyles.None, CultureInfo.InvariantCulture, out port))
			{
				length = port;
				if (length >= 1 && length <= 65535)
				{
					if (!TryBool(rawTls, out tls))
					{
						error = "TLS must be true or false.";
					}
					else if (!IsEncodingSupported(rawEncoding))
					{
						error = "Encoding must be utf-8 or windows-1251.";
					}
					else if (!IsValidNick(nick))
					{
						error = "Nickname is invalid.";
					}
					else
					{
						if (Guid.TryParse(rawInstallId, out installId) && (!requireIdentity || installId != Guid.Empty))
						{
							encoding = NormalizeEncoding(rawEncoding);
							return true;
						}
						error = "Install ID must be a non-empty UUID.";
					}
					goto IL_0106;
				}
			}
			error = "Port must be between 1 and 65535.";
		}
		goto IL_0106;
		IL_0106:
		return false;
	}

	public Encoding CreateEncoding()
	{
		if (EncodingName == "windows-1251")
		{
			Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
			return Encoding.GetEncoding(1251, EncoderFallback.ReplacementFallback, DecoderFallback.ReplacementFallback);
		}
		return new UTF8Encoding(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: false);
	}

	public static bool IsValidNick(string nick)
	{
		int length = nick.Length;
		if (length >= 1 && length <= 30 && "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz[]\\`_^{|}".Contains(nick[0]))
		{
			return nick.Skip(1).All((char c) => char.IsLetterOrDigit(c) || "-[]\\`_^{|}".Contains(c));
		}
		return false;
	}

	public static bool IsValidChannel(string channel)
	{
		int length = channel.Length;
		if (length >= 2 && length <= 64 && channel[0] == '#')
		{
			return channel.Skip(1).All((char c) => !char.IsWhiteSpace(c) && !char.IsControl(c) && c != ',' && c != ':');
		}
		return false;
	}

	public static bool TryBool(string value, out bool parsed)
	{
		if (value.Equals("true", StringComparison.OrdinalIgnoreCase) || value == "1")
		{
			parsed = true;
			return true;
		}
		if (value.Equals("false", StringComparison.OrdinalIgnoreCase) || value == "0")
		{
			parsed = false;
			return true;
		}
		parsed = false;
		return false;
	}

	private static string NormalizeEncoding(string value)
	{
		switch (value.Trim().ToLowerInvariant())
		{
		case "utf8":
		case "utf-8":
			return "utf-8";
		case "cp1251":
		case "windows-1251":
			return "windows-1251";
		default:
			return string.Empty;
		}
	}

	private static bool IsEncodingSupported(string value)
	{
		return NormalizeEncoding(value).Length != 0;
	}
}
