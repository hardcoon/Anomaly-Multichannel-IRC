[Русский](README.md) | [English](README_EN.md)

# Multichannel IRC chat for the PDA

This addon is intended for Anomaly 1.5.3 and installation through Mod
Organizer 2. Game resources are located in `gamedata`, while the external
bridge is provided as `bin/pf_irc_bridge.exe`.

## Addon variants

- [Standard version](https://github.com/hardcoon/Anomaly-Multichannel-IRC/releases/tag/v0.2.10), branch `main`: a separate `.log` for each channel and private conversation.
- [SQLite](https://github.com/hardcoon/Anomaly-Multichannel-IRC/releases/tag/v0.2.10-sqlite), branch `sqlite-history`: history in SQLite databases inside `appdata`. The library is included; no separate SQLite installation is needed.

Both variants provide the same chat features; history storage differs. Install
one variant. History is not transferred between variants automatically.

A global **IPv4 / IPv4 + IPv6** button next to TCP/WSS in PDA settings controls all profiles and registration. IPv4-only is the default. The bundled setting is `use_ipv6 = false` in `[general_default]`.

Click the icon beside a message to translate it into the game's language. Click again to see the original. Under **Auto-translation** in PDA settings you can choose a target language, exclude languages and turn on automatic translation of visible messages. Automatic translation is off by default. Message text, including private messages, is sent to Google for translation.

## Diagnostics for players

[Download Game chat diagnostics 1.0.4](https://github.com/hardcoon/Anomaly-Multichannel-IRC/releases/download/v0.2.10-sqlite/Game-Chat-Diagnostics-1.0.4.zip).
This optional standalone utility is primarily for players who cannot connect
to the chat. It supports both the standard and SQLite addon versions, checks
connectivity, looks for potential network restrictions and saves a TXT report
with recommendations. Checks TCP/TLS and WSS, spaces connection attempts and stops when the server reports a restriction. [Quick start](tools/irc_diagnostics/README_EN.md).

## Documentation

- [Registration window and INI settings for modders](docs/REGISTRATION_CONFIGURATION_EN.md).
- [Optional password sign-in and password storage](docs/PASSWORD_LOGIN_EN.md).
- [Configuration reference and PDA tab customization](docs/CONFIGURATION_EN.md).
- [WSS connection, WebSocket paths and fallback profiles](docs/CONFIGURATION_EN.md#secure-websocket-wss).
- [Registering a HybridIRC account](docs/HYBRIDIRC_ACCOUNT_REGISTRATION_EN.md).
- [Creating a protected channel and adding it to the addon](docs/HYBRIDIRC_SETUP_EN.md).

## Requirements

- Anomaly 1.5.3;
- the **MT version of [STALKER Anomaly Modded Exes by
  TheMrDemonized](https://github.com/themrdemonized/xray-monolith)**. The addon
  has been tested with `MT-TEST 2026.4.6` (`xrCore` build 9920). The stock
  Anomaly executables are not supported;
- installation through Mod Organizer 2, or manual placement of the addon while
  preserving the `gamedata` and `bin` directories;
- internet access for `pf_irc_bridge.exe`. Your firewall or antivirus may ask
  for permission to establish a network connection on the first launch;
- MCM is optional. Without it, only the hotkey for opening the IRC tab directly
  is unavailable.

The MT engine is required for the extended script callbacks, dynamic XML hook,
FFI calls, and safe input interception during game saves and loads used by the
addon.

## Self-contained components and limitations

The addon is self-contained in the sense that it includes the interface, Lua
scripts, textures, default profiles, and a ready-to-use IRC bridge. A separate
IRC client or a permanently running third-party application is not required.
This does not make the addon independent of the engine: the MT version of
Modded Exes is a mandatory part of the environment.

- the bridge starts for saved-password lookup or manual/automatic sign-in,
  and exits together with the game process that launched it;
- the bridge keeps servicing IRC while the game is paused, minimized or loading a save. It retries temporary server disconnects.
- if the PDA stops reading events, the bridge keeps up to 100 pending messages from the last five minutes and delivers them in order when the PDA reconnects. The queue is cleared when the bridge exits.
- one active profile creates one connection to an IRC server and can join
  multiple channels through that connection; up to four channels connect and
  pass checks concurrently, so a delayed channel does not block the others;
- every profile has its own server and its own set of channels, keys, and
  required modes;
- temporary channels created with the `+` button exist only for the current
  connection and are not added to the profile;
- user profiles, history, the mute list, and notification exceptions are stored
  in `$app_data_root$/pf_irc_chat_multichannel`;
- the bridge manages a stable client identifier and automatically recreates or
  repairs `identity.ltx` after deletion or manual modification;
- channel keys and connection settings are stored locally in unencrypted LTX
  files;
- bridge diagnostic logs are written to `$app_data_root$/logs`;
- after changing Lua, XML, or DDS files, fully restart the game: loading a save
  alone does not clear the entire interface cache.

## First launch

1. Enable `Anomaly-Multichannel-IRC` with the highest priority in your MO2
   profile.
2. Start the game, open the PDA, and select the `IRC` tab.
3. Press the gear button. Configure the IRC server on the “Profile” page and
   one or more channels belonging to that profile on the “Channels” page.
4. Save the profile, enter a nickname, and press “Authorize”.

The addon includes three default profiles: `main-1` uses
`nexus.hybridirc.com:6697` over TCP/TLS; `main-2` uses `irc.hybridirc.com:6697`
over TCP/TLS; `main-3-wss` uses `irc.hybridirc.com:7002/` over WSS. Each profile stores
the shared `#anomaly-main-cis` and `#anomaly-main-en` channels, their keys, and
their required modes independently. To use the WSS fallback, select
`main-3-wss` on the Profile settings page and save. Modpacks can use
`transport = tcp` or `wss` and `websocket_path = /` for WSS. The server
defines the path; an empty field means `/`. Set the host and port separately.
The chat server connection starts on
manual or automatic sign-in. The local bridge may start earlier to look up a
saved password.

All default profiles can be deleted (`deletable = true`). A deleted default
profile does not return after an ordinary restart, but remains defined in
`gamedata/configs/pf_irc_chat_profiles.ltx`. The “Reset settings” button in chat settings adds
all default profiles from that file again, including previously deleted ones,
without modifying user-created profiles. Setting `deletable = false` in a
profile section prevents deletion of both the profile and its channels.

Channels are displayed on the left together with private conversations.
Switching channels does not reconnect the IRC session. The top panel provides
separate buttons for quickly joining a temporary channel (`+`), disabling
notifications for the selected conversation, deleting the active channel or
private conversation, and opening connection settings. A temporary channel
only asks for its name and password: registration checks and required modes are
disabled, and the channel is not saved to the profile.

Public messages from `ChanServ` are displayed locally in a private `ChanServ`
conversation, preventing service greetings from cluttering channel history.

## Client identity and mute

Open the last settings page, “Blacklist”, to view locally blocked users.
“Unblock” removes a block immediately, even when the user is offline; saving
the settings or reconnecting is not required. The list uses the existing
`muted.ltx` in the addon data directory.

On startup, the bridge creates and synchronizes a stable client UUID. Its
working copy is stored in
`$app_data_root$/pf_irc_chat_multichannel/identity.ltx`; deleting or editing
that file causes the bridge to restore the correct value before the Lua client
connects. The mechanism works on Windows and when running the addon through
Wine/Proton.

Local mute entries use `install:<UUID>`, not the displayed nickname, so a
nickname or IRC account change does not bypass a mute. This is a stable client
identifier, not cryptographic device attestation: a modified bridge build can
still forge the advertised value.

The bridge does not trust the ID supplied by Lua during connection: it checks
it against its stable value and uses the latter for the IRC session. Manual
editing of `identity.ltx` therefore does not change the mute key.

MCM contains one optional setting: a hotkey that opens the IRC tab directly.
No hotkey is assigned by default. The chat continues to work without MCM; only
hotkey configuration is unavailable. User profiles, the mute list, per-
conversation notification settings, and history are stored in
`$app_data_root$/pf_irc_chat_multichannel`.

## Local history

History is stored in the SQLite database
`$app_data_root$/pf_irc_chat_multichannel/history/<history_namespace>/history.sqlite3`.
Channels and private conversations are separate records inside the database,
so their messages never mix. Opening a conversation reads only its latest 50
messages; scrolling loads additional pages of 50. The UI retains at most
`history_window_messages` messages at once (150 by default), so even a database
tens of megabytes in size is never loaded in full.

SQLite 3.53.4 is bundled as `bin/sqlite3.dll`; users do not need to install a
server, driver, or separate application. Old `history.txt`, `index.ltx`, and
`.log` histories are ignored and are not migrated.

History settings are intentionally LTX-only and are not exposed in the PDA:

```ini
[general_default]
history_window_messages = 150 ; accepted range: 50–1000
store_private_history = true

[profile_main-1_default]
history_namespace = hybridirc

[channels_main-1_default]
store_history_1 = true
store_history_2 = true
```

Profiles for the same IRC service can share a `history_namespace`; the bundled
`main-1` and `main-2` profiles therefore use the same HybridIRC database. A
new profile defaults to a namespace matching its profile name. New and
temporary channels do not store history by default. Disabling storage removes
messages for an unreferenced channel, while disabling `store_private_history`
removes private conversations from every existing database.

To clear a database manually, close the game and delete the namespace directory
or its `history.sqlite3`, `history.sqlite3-wal`, and `history.sqlite3-shm` files.
An empty database is created automatically on the next launch.

## Port details

- the tab is injected through a dynamic XML hook and does not replace the stock
  `pda.script`;
- callbacks use the Anomaly lifecycle (`actor_on_update`, `on_game_load`,
  `actor_on_net_destroy`);
- configuration files are read through `$game_config$`, and the helper is
  loaded from MO2's virtual `bin` directory;
- the helper receives the launching engine's `GetCurrentProcessId()` and
  monitors that PID; it does not require the process name to match `xrEngine`
  or `AnomalyDX*.exe`.
