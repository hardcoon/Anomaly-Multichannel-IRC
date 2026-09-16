# Registering a HybridIRC account and channel

This guide explains how to register a HybridIRC account from scratch, create
and protect your own channel, and then add it to the PDA IRC chat.

## What you need

- a working email address;
- an available IRC nickname, for example the fictional `ZoneFox_731`;
- an available channel name beginning with `#`, for example
  `#anomaly-my-community`;
- two different secrets: an account password and a channel key.

| Value | Purpose | Where to enter it in the addon |
| --- | --- | --- |
| NickServ password | Proves ownership of the HybridIRC account | Nowhere |
| Channel key | Allows the client to join a channel with mode `+k` | “Channel key” field |

Do not reuse your account password as the channel key. Channel keys are stored
locally in an unencrypted LTX file, so they must use a separate password.

## Where to run administrative commands

Open the [official HybridIRC webchat](https://webchat.hybridirc.com/) or connect
with a regular IRC client to `irc.hybridirc.com` on port `6697` with TLS
enabled.

Run NickServ, ChanServ, and `/mode` commands in the external IRC client. The
PDA input field only supports the addon's own commands and does not forward
arbitrary administrative commands to the server. The “Authorize” button in the
PDA starts the IRC connection; it does not log in to a NickServ account.

Replace every value inside angle brackets below with your own value. Do not
type the angle brackets themselves.

## 1. Register an account

1. Enter the webchat using the nickname you want. If it is already open under
   another nickname, change it:

   ```text
   /nick <NICKNAME>
   ```

2. Check whether the nickname is available:

   ```text
   /msg NickServ INFO <NICKNAME>
   ```

   Choose another nickname if NickServ reports that it is already registered.

3. Register the nickname using a strong password and a working email address:

   ```text
   /msg NickServ REGISTER <ACCOUNT_PASSWORD> <EMAIL>
   ```

4. Open the email from `HybridIRC Network Services` and follow its verification
   link. Check the spam folder if the message is missing. HybridIRC allows 24
   hours to complete verification and recommends allowing up to 15 minutes for
   delivery.

5. Identify to the account after reconnecting:

   ```text
   /msg NickServ IDENTIFY <ACCOUNT_PASSWORD>
   ```

   A web client may instead provide a separate password field while connecting.

## 2. Create and register a channel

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

## 3. Set a channel key and the recommended modes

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

## 4. Add the channel through the PDA settings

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

## 5. Add the channel to the addon's default profiles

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
```

Example of adding a third channel after two existing channels:

```ini
[channels_primary_default]
count = 3

channel_1 = #anomaly-main-cis
key_1 = FIRST_CHANNEL_KEY
require_registered_channel_1 = true
required_modes_1 = knst

channel_2 = #anomaly-main-en
key_2 = SECOND_CHANNEL_KEY
require_registered_channel_2 = true
required_modes_2 = knst

channel_3 = #anomaly-my-community
key_3 = MY_CHANNEL_KEY
require_registered_channel_3 = true
required_modes_3 = knst
```

Configuration rules:

- `count` must exactly match the number of channels;
- indices must be consecutive from `1` through `count`;
- every `channel_N` must have `key_N`, `require_registered_channel_N`, and
  `required_modes_N` entries using the same index;
- write only the mode letters in `required_modes_N`, without `+`;
- never store the NickServ password in this file;
- update both sections when `primary` and `backup` should join the same
  channels.

This file defines the settings shipped with the addon, but it does not overwrite
user profiles on every launch. The working copy is stored at:

```text
$app_data_root$/pf_irc_chat_multichannel/profiles.ltx
```

After editing the bundled LTX file, fully restart the game and press “Restore
profiles” in the IRC settings to load the bundled profiles again. Custom user
profiles are not deleted.

## Official HybridIRC documentation

- [HybridIRC help centre](https://www.hybridirc.com/help/);
- [nickname registration](https://www.hybridirc.com/help/registration/nick-reg/);
- [channel registration](https://www.hybridirc.com/help/registration/chan-reg/);
- [creating and configuring a channel](https://www.hybridirc.com/help/create-your-own-chat-room/);
- [channel modes](https://www.hybridirc.com/help/channel-modes/);
- [services commands, including ChanServ MLOCK](https://www.hybridirc.com/help/services/).

If a network command or behaviour changes, follow the official documentation
or ask for help in HybridIRC channel `#help`.
