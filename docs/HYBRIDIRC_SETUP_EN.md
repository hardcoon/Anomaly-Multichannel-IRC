# Creating and configuring your own HybridIRC channel

This guide explains how to create and register your own HybridIRC channel,
protect it, and then add it to the PDA IRC chat.

You need a registered HybridIRC account before you begin. Account registration
is covered in a [separate guide](HYBRIDIRC_ACCOUNT_REGISTRATION_EN.md).

For all configuration parameters, Away settings, history, and PDA tab customization,
see the [modder configuration reference](CONFIGURATION_EN.md).

## What you need

- a verified HybridIRC account identified through NickServ;
- an available channel name beginning with `#`, for example
  `#anomaly-my-community`;
- a separate channel key.

The channel key allows the client to join a channel with mode `+k` and belongs
in the “Channel key” field. Keys are stored locally in an unencrypted LTX file,
so do not reuse an account password or a password from another service.

## Where to run administrative commands

Open the [official HybridIRC webchat](https://webchat.hybridirc.com/) or connect
with a regular IRC client to `irc.hybridirc.com` on port `6697` with TLS
enabled.

Run ChanServ and `/mode` commands in the external IRC client. The PDA input
field only supports the addon's own commands and does not forward arbitrary
administrative commands to the server.

Replace every value inside angle brackets below with your own value. Do not
type the angle brackets themselves.

## 1. Create and register a channel

Your account must be verified and the current nickname must be identified to
NickServ before you register a channel.

1. Check whether the channel name is available:

   ```text
   /msg ChanServ INFO #channel-name
   ```

2. Join the available channel. IRC creates a new channel when its first user
   joins it:

   ```text
   /join #channel-name
   ```

   The channel must be unregistered. If other users are already present and you
   did not receive operator status `@`, choose another name.

3. Register the channel:

   ```text
   /msg ChanServ REGISTER #channel-name
   ```

4. Verify the result:

   ```text
   /msg ChanServ INFO #channel-name
   ```

   The response should contain the founder, registration date, and channel
   settings.

## 2. Set a channel key and the recommended modes

The recommended mode set for a private addon channel is `+knst`:

| Mode | Meaning |
| --- | --- |
| `k` | requires the correct channel key to join |
| `n` | blocks channel messages from users who have not joined the channel |
| `s` | hides the channel from public `/LIST` and `/WHOIS` results |
| `t` | allows only operators and other privileged members to change the topic |

Apply the modes and key to the current channel session:

```text
/mode #channel-name +knst <CHANNEL_KEY>
```

Lock the modes with MLOCK so that ChanServ restores them after the channel
becomes empty or the server restarts:

```text
/msg ChanServ SET #channel-name MLOCK +knst <CHANNEL_KEY>
```

For maximum compatibility, use a key without spaces or non-ASCII characters.
Check the result after applying it:

```text
/mode #channel-name
/msg ChanServ INFO #channel-name
```

Mode `+k` does not encrypt messages. Connection encryption is provided by TLS
on port `6697`.

### Modes you should not enable

- Do not enable `+R` (“registered users only”): the current bridge does not send
  a NickServ password or perform SASL authentication, so the server may reject
  it from such a channel.
- Do not enable `+m` unless the in-game nickname is granted `+v` or `+o` in
  advance. An ordinary member cannot send messages in a moderated channel.
- For a public channel without a key or secret status, use `+nt`. Leave the
  channel key empty in the addon and set the required modes to `nt`.

The owner's account is required to administer the channel through
NickServ/ChanServ. Until the bridge supports SASL, use a separate available
nickname for the game connection, such as the fictional `ZoneFox_731_PDA`, and
make administrative changes from the webchat while identified to the owner's
account.

## 3. Add the channel through the PDA settings

1. Open the PDA, select the `IRC` tab, and press the gear button.
2. Open the “Channels” page and press “Add”.
3. Fill in the fields:

   - “Channel name” — the complete name including `#`;
   - “Channel key” — the key configured for mode `+k`;
   - “Do not join an unregistered channel” — enabled;
   - “Required modes” — `knst`, without `+` and without the key.

4. Press “Save and reconnect”.

When connecting, the bridge first asks ChanServ whether the channel is
registered, joins with the configured key, and then checks every letter from
the “Required modes” field. If the server key or modes do not match the addon
settings, the channel intentionally does not become ready.

## 4. Add the channel to the addon's default profiles

The bundled default profile file is:

```text
gamedata/configs/pf_irc_chat_profiles.ltx
```

Sections `[channels_primary_default]` and `[channels_backup_default]` contain
the channels for the two bundled HybridIRC connections. To provide the same
channel in both profiles, add the same block to both sections.

Example section containing one channel:

```ini
[channels_primary_default]
count = 1
channel_1 = #anomaly-my-community
key_1 = MY_CHANNEL_KEY
require_registered_channel_1 = true
required_modes_1 = knst
store_history_1 = false
```

Example of adding a third channel after two existing channels:

```ini
[channels_primary_default]
count = 3

channel_1 = #anomaly-main-cis
key_1 = FIRST_CHANNEL_KEY
require_registered_channel_1 = true
required_modes_1 = knst
store_history_1 = true

channel_2 = #anomaly-main-en
key_2 = SECOND_CHANNEL_KEY
require_registered_channel_2 = true
required_modes_2 = knst
store_history_2 = true

channel_3 = #anomaly-my-community
key_3 = MY_CHANNEL_KEY
require_registered_channel_3 = true
required_modes_3 = knst
store_history_3 = false
```

Configuration rules:

- `count` must exactly match the number of channels;
- indices must be consecutive from `1` through `count`;
- every `channel_N` must have `key_N`, `require_registered_channel_N`,
  `required_modes_N`, and `store_history_N` entries using the same index;
- write only the mode letters in `required_modes_N`, without `+`;
- never store the NickServ password in this file;
- update both sections when `primary` and `backup` should join the same
  channels.

`store_history_N = true` enables the local log for that channel; `false` keeps
only the bounded in-memory window for the current game session. Start new
channels with `false`. When `primary` and `backup` are fallback connections to
the same network, set `history_namespace = hybridirc` in both
`[profile_*_default]` sections so they share one channel log. The global
`history_window_messages` (50–1000) and `store_private_history` settings live
under `[general_default]`. See [Local history](../README_EN.md#local-history)
for the storage layout and paging behaviour.

This file defines the settings shipped with the addon, but it does not overwrite
user profiles on every launch. The working copy is stored at:

```text
$app_data_root$/pf_irc_chat_multichannel/profiles.ltx
```

After editing the bundled LTX file, fully restart the game and press “Restore
profiles” in the IRC settings to load the bundled profiles again. Custom user
profiles are not deleted.

## 5. Customize the Away text for your modpack

Modders can change the Away text seen by other IRC clients, for example in a
WHOIS response. This is not a channel message or a nickname change. Automatic
Online/Away switching continues to work as before.

Open the bridge configuration file, not the profile file:

```text
gamedata/configs/pf_irc_chat_runtime.ltx
```

Edit `away_message` in the existing `[bridge]` section:

```ini
[bridge]
away_message = Playing My Modpack
```

`Playing My Modpack` is a fictional example: replace it with your modpack name.
The shipped value is `Playing Anomaly`. This setting applies to every profile;
it does not require rebuilding the EXE, editing Lua, or configuring the IRC server.

Rules:

- save this file as UTF-8 when using non-ASCII characters;
- use one nonempty line, at most 300 UTF-8 bytes (not necessarily 300 letters);
- control characters are not allowed; `;` begins an LTX comment;
- a missing, empty, or invalid value falls back to `Playing Anomaly`; an empty
  string does not disable Away;
- edit the existing line instead of adding a second `[bridge]` section;
- this setting does not belong in `[general_default]` or `[profile_*_default]`.

Apply the change by manually disconnecting IRC with the power button and
authorizing again, or by fully restarting the game. The setting is read when
the bridge process starts: F9 and automatic reconnects do not reload it.
“Restore profiles” is not needed. Always fully restart the game after replacing
the bridge EXE during an addon update.

## Official HybridIRC documentation

- [HybridIRC help centre](https://www.hybridirc.com/help/);
- [channel registration](https://www.hybridirc.com/help/registration/chan-reg/);
- [creating and configuring a channel](https://www.hybridirc.com/help/create-your-own-chat-room/);
- [channel modes](https://www.hybridirc.com/help/channel-modes/);
- [services commands, including ChanServ MLOCK](https://www.hybridirc.com/help/services/).

If a network command or behaviour changes, follow the official documentation
or ask for help in HybridIRC channel `#help`.
