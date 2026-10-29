using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;

namespace PfIrcBridge;

internal sealed class RegistrationRules
{
    internal readonly Dictionary<string, string> Values;
    public string Service => Get("service", "NickServ");
    public string SenderMask => Get("service_sender_mask", Service + "!*@*");
    public int ConnectionDelay => Number("register_min_connection_seconds", 60, 0, 3600);
    public int NicknameDelay => Number("register_min_nickname_seconds", 0, 0, 3600);
    public int TimeoutSeconds => Number("reply_timeout_seconds", 15, 2, 120);
    public string CheckCommand => Required("commands.check_nickname");
    public string RegisterCommand => Required("commands.register");
    public string ConfirmCommand => Required("commands.confirm");
    public string ConfirmationInput => Get("commands.confirmation_input", "/msg {service} {confirm_command}");

    internal RegistrationRules(Dictionary<string, string> values)
    {
        Values = values;
        if (!ConnectionProfile.IsValidNick(Service) ||
            !CheckCommand.Contains("{nick}") || !RegisterCommand.Contains("{password}") ||
            !ConfirmCommand.Contains("{code}") || !ConfirmCommand.Contains("{nick}"))
            throw new InvalidDataException("Invalid registration command configuration.");
        foreach (string command in new[] { CheckCommand, RegisterCommand, ConfirmCommand, ConfirmationInput })
            if (command.Length > 512 || command.Any(char.IsControl)) throw new InvalidDataException("Invalid registration template.");
        foreach (string key in new[] { "nickname_available", "nickname_registered", "email_sent", "confirmed" })
            _ = Required("replies." + key);
    }

    public static RegistrationRules Load(string? runtimePath, string profileName)
    {
        if (runtimePath == null || string.IsNullOrWhiteSpace(profileName)) throw new InvalidDataException("Registration configuration unavailable.");
        string path = Path.Combine(Path.GetDirectoryName(Path.GetFullPath(runtimePath))!, "pf_irc_chat_registration.ini");
        var info = new FileInfo(path);
        if (!info.Exists || info.Length > 65536) throw new InvalidDataException("Registration configuration unavailable.");
        var sections = new Dictionary<string, Dictionary<string, string>>(StringComparer.OrdinalIgnoreCase);
        Dictionary<string, string>? section = null;
        foreach (string raw in File.ReadLines(path))
        {
            string line = raw.Trim().TrimStart('\uFEFF');
            if (line.Length == 0 || line.StartsWith(';')) continue;
            if (line.StartsWith('[') && line.EndsWith(']'))
            {
                string sectionName = line[1..^1].Trim();
                if (!sections.TryGetValue(sectionName, out section)) sections[sectionName] = section = new(StringComparer.OrdinalIgnoreCase);
                continue;
            }
            int equal = line.IndexOf('=');
            if (section != null && equal > 0) section[line[..equal].Trim()] = line[(equal + 1)..].Trim();
        }
        if (!sections.TryGetValue("profiles", out var profiles) || !profiles.TryGetValue(profileName, out string? name) ||
            !Regex.IsMatch(name, @"\A[a-zA-Z0-9_-]{1,64}\z") || !sections.TryGetValue(name, out var basic) ||
            !basic.TryGetValue("enabled", out string? enabled) || !ConnectionProfile.TryBool(enabled, out bool active) || !active)
            throw new InvalidDataException("Registration is not configured for this profile.");
        var values = new Dictionary<string, string>(basic, StringComparer.OrdinalIgnoreCase);
        foreach (string suffix in new[] { "commands", "replies", "web_fallback" })
            if (sections.TryGetValue(name + "." + suffix, out var children))
                foreach (var item in children) values[suffix + "." + item.Key] = item.Value;
        return new RegistrationRules(values);
    }

    private string Get(string key, string fallback) => Values.TryGetValue(key, out string? value) ? value : fallback;
    private string Required(string key) => Values.TryGetValue(key, out string? value) && value.Length > 0
        ? value : throw new InvalidDataException("Missing registration setting: " + key);
    private int Number(string key, int fallback, int min, int max) =>
        int.TryParse(Get(key, ""), out int value) && value >= min && value <= max ? value : fallback;

    public string Expand(string template, string nick, string password = "", string email = "", string code = "")
    {
        string result = Regex.Replace(template, @"\{(nick|password|email|code|service)\}", match => match.Groups[1].Value switch
        { "nick" => nick, "password" => password, "email" => email, "code" => code, _ => Service });
        if (result.Any(char.IsControl) || System.Text.Encoding.UTF8.GetByteCount(result) + Service.Length + 12 > 510)
            throw new InvalidDataException("Registration command exceeds protocol limits.");
        return result;
    }

    public string? ExtractCode(string input, string nick)
    {
        if (input.Length > 512 || input.Any(char.IsControl)) return null;
        string template = ConfirmationInput.Replace("{confirm_command}", ConfirmCommand);
        string pattern = Regex.Escape(Expand(template.Replace("{code}", "REGTOKENPLACEHOLDER"), nick));
        pattern = pattern.Replace("REGTOKENPLACEHOLDER", @"(?<code>[^\s\x00-\x1f\x7f]{1,128})");
        Match match = Regex.Match(input.Trim(), "\\A" + pattern + "\\z", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(20));
        return match.Success ? match.Groups["code"].Value : null;
    }

    public bool Reply(string key, string text, string nick, out int seconds)
    {
        seconds = 0;
        if (text.Length > 4096 || !Values.TryGetValue("replies." + key, out string? rules)) return false;
        text = NormalizeReply(text);
        foreach (string rule in rules.Split("||", StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries).Take(16))
        {
            string pattern = Regex.Escape(rule).Replace(@"\*", @".{0,4096}?");
            pattern = pattern.Replace(@"\{nick}", Regex.Escape(nick) + @"(?![A-Za-z0-9_\-\[\]\\`^{}|])")
                .Replace(@"\{seconds}", @"(?<seconds>\d{1,4})");
            try
            {
                Match match = Regex.Match(text, "\\A" + pattern + "\\z", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(20));
                if (!match.Success) continue;
                int.TryParse(match.Groups["seconds"].Value, out seconds);
                return true;
            }
            catch (RegexMatchTimeoutException) { return false; }
        }
        return false;
    }

    public static string NormalizeReply(string text) => Regex.Replace(text,
        @"\x03(?:\d{1,2}(?:,\d{1,2})?)?|[\x00-\x1f\x7f]", "");

    public bool IsService(IrcMessage message)
    {
        if (!message.Nick.Equals(Service, StringComparison.OrdinalIgnoreCase) || !message.Prefix.Contains('!')) return false;
        string pattern = "\\A" + Regex.Escape(SenderMask).Replace(@"\*", ".{0,256}?") + "\\z";
        return Regex.IsMatch(message.Prefix, pattern, RegexOptions.IgnoreCase | RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(20));
    }
}
