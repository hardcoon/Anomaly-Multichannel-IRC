# IRC configuration and PDA tab customization

A modder reference for Anomaly-Multichannel-IRC 0.2.3. It covers the existing
settings shared by the standard and SQLite variants: connections, channels,
history, notifications, Away text, the command menu, and the PDA tab.

All paths are relative to the addon folder. Example addresses, channels, and
keys are fictional; replace them before use.

## Configuration files

| File | Purpose |
| --- | --- |
| [pf_irc_chat_profiles.ltx](../gamedata/configs/pf_irc_chat_profiles.ltx) | Profiles, channels, history, and initial notification settings. |
| [pf_irc_chat_runtime.ltx](../gamedata/configs/pf_irc_chat_runtime.ltx) | Bridge settings and the command menu. |
| [Russian localization](../gamedata/configs/text/rus/st_pf_irc_chat.xml) | Russian tab name, hint, and labels. |
| [English localization](../gamedata/configs/text/eng/st_pf_irc_chat.xml) | English labels. |
| [modxml_pf_irc_pda.script](../gamedata/scripts/modxml_pf_irc_pda.script) | Injects and positions the tab without replacing the stock pda.xml. |
| [pda_irc_chat_16.xml](../gamedata/configs/ui/pda_irc_chat_16.xml) | Layout of the chat and settings pages. |

Use `true`/`false` for LTX switches and commas for lists. A semicolon `;`
starts a comment. Keep the technical parameter names unchanged.

For channel creation and ChanServ configuration, see the
[HybridIRC setup guide](HYBRIDIRC_SETUP_EN.md). Account registration has a
[separate guide](HYBRIDIRC_ACCOUNT_REGISTRATION_EN.md).

## General settings

IRC has its own RU/EN selector. After editing strings under
`gamedata/configs/text/rus` or `eng`, regenerate the bundled translations with
`python tools/update_pf_irc_localization.py` from the source directory. Python
is only needed to prepare such an edited addon; players do not need it.

File: `gamedata/configs/pf_irc_chat_profiles.ltx`, section `[general_default]`.

| Parameter | Purpose |
| --- | --- |
| `use_ipv6` | Global IP mode for all profiles, chat and registration: `false` — IPv4 only (default), `true` — IPv4 + IPv6 with IPv4 fallback. The button is next to TCP/WSS; the player choice is saved in `[general]` in `profiles.ltx`. |
| `auto_login` | Authorize automatically when the PDA is first opened after loading the game. Default: `false`. |
| `ui_language` | IRC interface language: `ru` or `en`. An empty value follows the game language until RU/EN is selected on the login page. Passwords are not stored in LTX; see [password sign-in](PASSWORD_LOGIN_EN.md). |
| `active_profile` | Initially selected profile name, such as `main-1`. |
| `registration_url` | Legacy 0.2.3 setting. Registration and its optional web fallback now use `pf_irc_chat_registration.ini`; see below. |
| `show_join_messages` | Show channel join events. Default: `true`. |
| `show_leave_messages` | Show channel leave events. Default: `true`. |
| `show_nick_changes` | Show nickname changes. Default: `true`. |
| `compact_messages` | `true`: nickname and text on one line; `false`: normal layout with the nickname above the text. Default: `false`. Both layouts are left-aligned. |
| `highlight_administrators` | Red `[Administrator]` badge before an operator's nickname in channel messages. Default: `true`. The role comes from the server's participant list, not message text. |
| `administrator_label_ru` | Russian badge text without brackets. Default: `Администратор`. |
| `administrator_label_en` | English badge text without brackets. Default: `Administrator`. |
| `notify_public_messages` | Notifications for channel messages. Default: `true`. |
| `sound_public_messages` | Sound for channel messages. Default: `false`. |
| `notify_private_messages` | Notifications for private messages and `@` mentions. Default: `true`. |
| `sound_private_messages` | Sound for private messages and `@` mentions. Default: `true`. |
| `history_window_messages` | Maximum messages in the loaded window: 50–1000, default 150. This does not limit the size of stored history. |
| `store_private_history` | Store private conversation history. Default: `true`. Setting it to `false` also deletes previously stored private history. |

Popup notifications and sounds are suppressed while the chat tab is open:
the player can already see the messages.

### Chat display

IRC settings include a “Chat display” page after “Notifications”. Its five
checkboxes map to the parameters above. `[general_default]` defines the initial
modpack settings; player choices are stored in `[general]` in the user's
`profiles.ltx` and are retained during updates.

Disabling join, leave, or nickname-change messages hides them in the interface
without removing them from history, including paged history. Compact mode puts
the nickname and text on one line; normal mode puts the nickname above the text.
Both layouts remain left-aligned.

The `[Administrator]` badge identifies a channel operator when the message was
received. It always uses ChanServ's red shade, independently of the nickname
color. Message text cannot enable the badge, and the badge grants no server
privileges. Older messages without stored role information are not relabeled.

The label appears before the nickname: `[Administrator] Nick:`. To change its wording, edit `administrator_label_ru` and `administrator_label_en` in `[general_default]`, without brackets, and restart the game. Existing player preferences do not override these bundled labels.

### Example of the new modpack defaults

Add or edit these entries in the existing `[general_default]` section of
`gamedata/configs/pf_irc_chat_profiles.ltx`:

```ini
ui_language =
show_join_messages = true
show_leave_messages = true
show_nick_changes = true
compact_messages = false
highlight_administrators = true
administrator_label_ru = Администратор
administrator_label_en = Administrator
```

An empty `ui_language` follows the game's language; set `ru` or `en` to choose
an initial language. Both administrator labels are read
from the bundled file. Players can change the five display switches and the
language in the UI; their saved choices override initial defaults.
Do not duplicate `[general_default]` or delete the user's `profiles.ltx` for
an update: it also contains personal profiles and channels. Use separate test
appdata when checking a clean first launch.

Do not add a SASL password to LTX. Players enter it and optionally save it on
the sign-in page; see [password sign-in](PASSWORD_LOGIN_EN.md) for storage and
usage details.

## Connection profiles

A profile section is named `[profile_NAME_default]`, for example
`[profile_main-1_default]` or `[profile_community_default]`.

| Parameter | Purpose |
| --- | --- |
| `deletable` | Allow deleting the profile and its channels through the UI. `false` blocks UI deletion, not manual file editing. |
| `address` | Server hostname without a scheme (`https://`, `wss://`), port, path, or channel name. |
| `port` | Connection port, 1–65535. Bundled TCP/TLS profiles use 6697; WSS uses 7002. |
| `tls` | Encrypt the TCP connection and validate the certificate. Always enabled for WSS. |
| `transport` | Optional connection type: `tcp` (default) or `wss`. An old profile without this option keeps its existing behavior. |
| `websocket_path` | Path to the server's WebSocket handler. An empty or omitted value means `/`. Starts with `/`, without spaces, a query or fragment. Not used for TCP. |
| `encoding` | IRC message encoding: `utf-8`/`utf8` or `windows-1251`/`cp1251`. Normally keep `utf-8`. This does not set the LTX file encoding. |
| `nick` | Initial profile nickname. Leave blank so players choose their own names; do not assign one shared nickname to everyone. |
| `history_namespace` | History storage namespace. Use Latin letters, digits, `_` and `-`; names are normalized to lowercase. Example: `my-modpack`. |

The same namespace lets fallback profiles for one network share history.
Use different namespaces for unrelated networks, otherwise identically named
conversations share the same storage space. A missing namespace defaults to
the profile name.

`main-1` (nexus, TCP/TLS 6697), `main-2` (irc, TCP/TLS 6697) and
`main-3-wss` (irc, WSS 7002, path `/`) are three separate default profiles.
`main-1` is initially selected. These names do not enable automatic transport switching.
Configure automatic server rotation with `failover_*`.

| Profile | Hostname | Port | Connection | Path |
| --- | --- | --- | --- | --- |
| `main-1` | `nexus.hybridirc.com` | `6697` | TCP with TLS | — |
| `main-2` | `irc.hybridirc.com` | `6697` | TCP with TLS | — |
| `main-3-wss` | `irc.hybridirc.com` | `7002` | WSS | `/` |

All three profiles use the same default channels with history enabled and
`history_namespace = hybridirc`. Select a fallback profile manually.

### Secure WebSocket (WSS)

In the Profile settings, click Connection to switch between TCP and WSS.
WSS reveals the WSS path field and keeps TLS enabled. Switching transport does
not automatically change the hostname or port. Save stores the transport with
the other profile settings.

The default `main-3-wss` profile is already configured for HybridIRC WSS.
In the game, open the in-game chat tab → gear → Profile → Profiles →
`main-3-wss` → Save, then sign in. To select WSS by default in a modpack,
set `active_profile = main-3-wss` under `[general_default]`.

To configure another profile, change only these lines, retaining
its other options and channel section:

```ini
address = irc.hybridirc.com
port = 7002
tls = true
transport = wss
websocket_path = /
```

Use only the hostname in `address`, without `wss://` or a path. This maps to
`wss://irc.hybridirc.com:7002/`, documented in the
[official HybridIRC MOTD](https://motd.hybridirc.com/).
The WSS path field is the path from the server root to its WebSocket handler.
For example, `websocket_path = /irc` means
`wss://irc.example.org:7002/irc`; `/websocket` is another possible example.
The server administrator determines this path. Keep `/` for the listed
HybridIRC endpoint. This is not a game file path; clearing the field uses `/`.

Old LTX files need no migration: omitted options mean TCP and `/`.
History, channel, notification and registration options are unchanged.
SASL and the registration wizard use the selected transport. WSS validates the
server certificate and never automatically falls back to an unencrypted connection.

Saved passwords are scoped to a hostname and port. Enter the password again on
the first sign-in after switching to port `7002`; the old port's saved value remains.
UTF-8 is recommended for WSS. Windows-1251 requires the server's binary
WebSocket subprotocol. Diagnostics 1.0.3 tests ordinary IRC/TCP and does not
validate WSS connections.
A successful TCP port test alone does not validate the TLS handshake, path,
or WebSocket response. For WSS errors, check the profile hostname, port, path and
the bridge log; do not disable TLS for WSS.

### Adding your own profile

Add the following to the same file:

```ini
[profile_community_default]
deletable = true
address = irc.example.org
port = 6697
tls = true
encoding = utf-8
nick =
history_namespace = my-modpack

[channels_community_default]
count = 1
channel_1 = #my-modpack
key_1 = CHANGE_ME
require_registered_channel_1 = true
required_modes_1 = knst
store_history_1 = true
```

Select it initially by setting `active_profile = community` in
`[general_default]`. The hostname `irc.example.org` and key `CHANGE_ME` are
placeholders, not working connection settings.

## Profile channels

Use the matching profile name in `[channels_NAME_default]`.
In the parameters below, `N` is the channel index.

| Parameter | Purpose |
| --- | --- |
| `count` | Number of channels, up to 16. Initial connection requires at least one channel. Number entries consecutively from 1 through count. |
| `channel_N` | Channel name including `#`. |
| `key_N` | Join key. Leave blank for a channel without a key. This is not a NickServ password. |
| `require_registered_channel_N` | Check channel registration with ChanServ and refuse unregistered channels. This does not require players to register their nicknames. |
| `required_modes_N` | Modes the channel must have. Use letters only, without `+` or a key. |
| `store_history_N` | Store channel history locally. `false` retains only the bounded window for the current session. |

Every index needs `channel_N`, `key_N`, `require_registered_channel_N`,
`required_modes_N`, and `store_history_N`.

| Mode | Meaning |
| --- | --- |
| `k` | Join key required. |
| `n` | No messages from users outside the channel. |
| `s` | Secret channel. |
| `t` | Only privileged members can change the topic. |

`required_modes_N = knst` checks modes; it does not set them on the server.
Configure the channel through ChanServ and an external IRC client first.

Up to four channels connect concurrently. Each independently passes its
registration check, JOIN, and actual mode verification; a delayed channel does
not block the others. The bridge limits service command frequency and retries
a delayed MODE request up to twice while ready channels continue working.
No extra option is needed: `count` sets the number of channels.

Keys are stored locally without encryption. Do not reuse an account password
or another service's password as a channel key.

## Message history

The standard variant uses separate `.log` files, while the SQLite variant uses
a database. Storage options are the same; switching variants does not migrate
old logs.

- `history_window_messages` limits the loaded window, not all saved history.
- Pages contain 50 messages.
- Matching `history_namespace` values share history between profiles.
- All manually added channels, including temporary channels, store history by default. Re-adding a temporary channel restores its saved history. The conversation can be cleared manually. An explicit `store_history_N = false` keeps storage disabled.
- Disabling `store_history_N` deletes the saved channel history when no profile
  in the same namespace still enables storage for that channel.
- `store_private_history = false` deletes saved private conversation history.

Back up any history you want to retain before disabling storage.

## Away status

File: `gamedata/configs/pf_irc_chat_runtime.ltx`, existing `[bridge]` section:

```ini
[bridge]
away_message = Playing My Modpack
presence_debounce_ms = 3000
```

| Parameter | Purpose |
| --- | --- |
| `away_message` | Away text visible to other IRC clients. Default: `Playing Anomaly`. |
| `presence_debounce_ms` | Presence update delay: 100–60000 ms, default 3000. Rapid changes are combined into the final status. |

The client goes Online while the player views the chat and Away after leaving
it. Custom text does not disable this behavior or send a channel message.

Use one nonempty line of at most 300 UTF-8 bytes without control characters.
A semicolon starts a comment. Missing, empty, or invalid values fall back to
`Playing Anomaly`; an empty line does not disable Away.

Save the runtime LTX as UTF-8 when using non-ASCII characters. Do not put this
setting in the profile file or add a second `[bridge]` section.

Manually disconnect IRC with the power button and authorize again, or fully
restart the game. F9 and automatic reconnects do not reload settings in an
already running bridge process.

## Fallback servers

Use the same `[bridge]` section.

| Parameter | Purpose |
| --- | --- |
| `failover_enabled` | Rotate through fallback servers automatically. Default: `false`. |
| `failover_primary` | Primary hostname for which rotation is allowed. Must match the active profile hostname. |
| `failover_nodes` | Comma-separated fallback hostnames, up to 16 unique entries. |

Fallbacks must belong to the same IRC network: port, TLS, nickname, channels,
and keys remain those of the active profile. Explicitly fill in the primary
and fallback hosts when enabling failover. Empty or invalid values may fall
back to built-in default hosts; use `failover_enabled = false` to disable it.

## Connection monitoring and reconnects

These `[bridge]` options can normally keep their shipped values.

| Parameter | Purpose and accepted values |
| --- | --- |
| `heartbeat_enabled` | Check the connection using service PINGs. Default: `true`. |
| `heartbeat_idle_seconds` | Seconds without incoming traffic before sending a PING: 1–3600, default 60. |
| `heartbeat_reply_timeout_seconds` | Seconds to wait for the reply: 1–3600, default 60. |
| `heartbeat_missed_limit` | Missed control replies before reconnecting: 1–10, default 3. |
| `reconnect_delays_seconds` | Reconnection delays: 1–16 comma-separated values of 1–3600 seconds each. Default: `15, 30, 60, 120, 300`; the last repeats. |
| `stable_connection_seconds` | Seconds a ready session must remain stable to reset the delay ladder: 1–3600, default 300. |
| `connect_timeout_seconds` | Timeout of one TCP connection attempt: 1–300 seconds, default 15. Not a channel-verification timeout. |
| `initial_connect_retries` | Extra attempts after a temporary failure before the first successful connection: 0–5, default 1. |
| `initial_connect_retry_delay_seconds` | Delay between those initial attempts: 1–30 seconds, default 1. |

Heartbeat does not publish channel messages. Server PINGs receive replies
regardless of whether the client's own heartbeat is enabled. More retries
do not fix certificate errors or invalid connection settings.

## Command menu

File: `gamedata/configs/pf_irc_chat_runtime.ltx`.

```ini
[commands]
order = channel, query, unmute, mute, close, clear
```

| ID | Action |
| --- | --- |
| `channel` | Return from a private conversation to a channel. |
| `query` | Open a private conversation with a nickname. |
| `unmute` | Remove a local mute. |
| `mute` | Apply a local mute. |
| `close` | Close the current private conversation. |
| `clear` | Clear the selected conversation's local history. |

`order` sets the menu sequence. Omitted known IDs are appended; unknown IDs
are ignored. Hide a menu item using `enabled = false`.

```ini
[command_query]
enabled = true
scope = all
insert = /query
append_space = true
```

| Parameter in command_ID | Purpose |
| --- | --- |
| `enabled` | Show the menu item. |
| `scope` | `all` for channels and private conversations; `private` for private conversations only. No other scope is currently supported. |
| `insert` | Text inserted into the composer. Must start with the matching command, such as `/query`. |
| `append_space` | Append a space so an argument can be entered conveniently. |

These configure the menu, not server permissions or manual command availability.
An LTX section alone cannot add a new executable command.

## PDA tab name

In `gamedata/configs/text/rus/st_pf_irc_chat.xml`, change only the text content:

```xml
<string id="pf_irc_tab"><text>Общий чат</text></string>
<string id="pf_irc_tab_hint"><text>Чат сообщества сборки</text></string>
```

In `gamedata/configs/text/eng/st_pf_irc_chat.xml`:

```xml
<string id="pf_irc_tab"><text>Community Chat</text></string>
<string id="pf_irc_tab_hint"><text>Modpack community chat</text></string>
```

`pf_irc_tab` is the button name and `pf_irc_tab_hint` its tooltip. Preserve
the string IDs and choose a short name. Save localization XML as Windows-1251,
matching its declaration; do not write UTF-8 under a windows-1251 declaration.

Renaming does not require editing Lua or the stock `pda.xml`.

## PDA tab position

In `gamedata/scripts/modxml_pf_irc_pda.script`, `CHAT_BUTTON` defines the button:

| Attribute | Current value | Purpose |
| --- | --- | --- |
| `x` | 539 | Horizontal position within the tab strip. |
| `y` | 0 | Vertical position. |
| `width` | 88 | Button width. |
| `height` | 27 | Button height. |

When resizing the button, adjust its nested `<text>` dimensions too.
When rearranging tabs, account for `BUTTON_LAYOUT` positions of other buttons
and the outer `tab` container dimensions. These are script values, not LTX options.

Keep the technical ID `eptChat` unchanged: scripts use it to identify the chat
page. Edit the page content in `gamedata/configs/ui/pda_irc_chat_16.xml`.

## Checkbox atlas

All 16 sign-in, settings and registration checkboxes use the standalone
`gamedata/textures/ui/ui_pf_irc_checkboxes.dds` texture, sized `256×64`.
States run left to right: normal (`e`), hover (`h`), checked (`t`), disabled
(`d`). Each state has a `64×64` tile; its `56×50` sprite begins at an offset
of `4` pixels from the left and `7` from the top of the tile.

The editable PNG is included in the sources at
`tools/assets/pf_irc_checkbox_states.png`. Build the DDS with Python and Pillow:

```powershell
python tools/build_pf_irc_checkboxes.py
```

Keep the atlas size and state positions. UV coordinates are defined in
`gamedata/configs/ui/textures_descr/ui_pf_irc_controls.xml` as
`ui_pf_irc_checkbox_e/h/t/d`. The PNG and build tool are needed only for editing;
the installed addon uses the DDS. Fully restart the game after replacing the
texture. Stock fonts and other interface resources are configured separately.

## Applying changes

| Change | How to apply |
| --- | --- |
| Bundled profiles and channels | Fully restart, then use Restore profiles for an existing user configuration. |
| Initial general switches and language | Existing player choices take priority. Check new defaults with separate test appdata. |
| administrator_label_ru/en | Read from the bundled file; fully restart the game. |
| Bridge settings | Manually disconnect IRC and authorize again, or fully restart the game. F9 and automatic reconnects are not enough. |
| Command menu | Close and reopen the Commands menu. |
| Localization, XML, Lua, textures, or EXE | Fully restart the game. |

Working user preferences are stored at:

```text
$app_data_root$/pf_irc_chat_multichannel/profiles.ltx
```

These take precedence over bundled defaults. Restore profiles restores bundled
connections and channels but retains general preferences, custom profiles,
and previously chosen nicknames. The user file uses `[general]` and profile/channel
sections without the `_default` suffix. Edit working files only with the game
closed and after making a backup.

Use a separate test appdata for first-launch checks. Do not distribute personal
settings, history, mute lists, or other user data.

History page size, the F9 queue limit, and technical identifiers are not
separate configurable LTX settings.

## In-game account registration

Configure the wizard separately in `gamedata/configs/pf_irc_chat_registration.ini`.
All settings, reply patterns, profile mappings, another-network setup and
window appearance files are covered by the
[dedicated modder guide](REGISTRATION_CONFIGURATION_EN.md).

Server, port, TLS and encoding come from the active connection profile.
Players can follow the [registration walkthrough](HYBRIDIRC_ACCOUNT_REGISTRATION_EN.md).
