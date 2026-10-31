# Configuring the registration window for modders

Since **0.2.4**, the existing Register link on the sign-in page opens an in-game
registration wizard. The normal sign-in form keeps its layout. The wizard
uses the language selected by that page's RU/EN switch.

Service commands, waiting times, reply recognition and the fallback web link
are configured in a separate file:

```text
gamedata/configs/pf_irc_chat_registration.ini
```

This guide is for mod-pack configuration. Players can follow the
[account registration walkthrough](HYBRIDIRC_ACCOUNT_REGISTRATION_EN.md).
Connection profiles and the PDA tab are covered by the
[general configuration reference](CONFIGURATION_EN.md).

## How the window works

1. **Nickname.** The player enters a nickname and clicks Check. Only then does
   the bridge connect and query its availability. Checking an edited nickname
   changes nicknames on the same connection; checking an unchanged nickname
   repeats the query.
2. **Password and email.** Continue after a successful check and choose a
   password. This field displays plain text. Email typing and pasting unlock
   after the countdown, which defaults to one minute after the server accepts
   the connection. Enter a valid address and click Register.
3. **Verification.** Copy the entire command from the email, paste it into
   the field and click Confirm. The bridge validates the format and nickname
   before sending the command to the service.
4. **Enter chat.** Successful verification enables normal SASL sign-in.
   Remember password stores the password only after successful authentication.

Registration uses a separate connection without joining channels. Service
replies do not create private conversations or enter chat history. Password
submission requires TLS. The connection status at the bottom turns green
when the server connection is established.

Later hides the window while retaining the registration process in the running
bridge. Fully closing the game ends that session. After restarting, finish an
incomplete registration through the fallback web client using the emailed
command, then sign in in-game. Do not register the same account again if the
server has already accepted its creation.

## 1. Map existing connection profiles

```ini
[profiles]
main-1 = hybridirc
main-2 = hybridirc
main-3-wss = hybridirc
```

The left side is an existing profile ID; the right side names its registration
rule set. `[profile_main-1_default]` has ID `main-1`, and
`[profile_main-2_default]` has ID `main-2`, and `[profile_main-3-wss_default]`
has ID `main-3-wss`. Multiple profiles can share one
rule set. Add a mapping for each new player-created profile; registration is
disabled for unmapped profiles.

The server, port, TLS and encoding come from the **active profile**. They live
in `pf_irc_chat_profiles.ltx` and the player's saved profiles, not in this INI.
Changing `service` therefore does not change the IRC server.

Rule-set names use ASCII letters, digits, `_` and `-`, up to 64 characters.
The `hybridirc` set uses `[hybridirc]`, `[hybridirc.commands]`,
`[hybridirc.replies]` and `[hybridirc.web_fallback]`.

## 2. Enable the wizard, choose the service and set timers

```ini
[hybridirc]
enabled = true
service = NickServ
service_sender_mask = NickServ!*@*
register_min_connection_seconds = 60
register_min_nickname_seconds = 0
reply_timeout_seconds = 15
```

| Setting | Effect |
| --- | --- |
| `enabled` | `true` enables the wizard for mapped profiles; `false` disables the sign-in page's Register link. |
| `service` | Nickname of the bot receiving commands, normally `NickServ`. |
| `service_sender_mask` | Accepted reply sender mask. `NickServ!*@*` accepts private replies from that service; `*` matches a fragment. A custom network can use an exact mask. Another user's messages do not count as service replies. |
| `register_min_connection_seconds` | Minimum connection age: integer 0–3600 seconds, default `60`. The countdown starts after the IRC server accepts the connection. Email typing and pasting remain disabled until it expires. |
| `register_min_nickname_seconds` | Additional minimum age of the accepted nickname: integer 0–3600 seconds, default `0`. Changing nicknames does not restart the connection-age countdown. |
| `reply_timeout_seconds` | Service reply timeout: integer 2–120 seconds, default `15`. This is separate from the wait before registration. |

When both age restrictions are set, both must be satisfied. A service reply
can extend the wait. Setting a zero client-side delay does not bypass the
server's own restriction.

To require 90 seconds, change only:

```ini
register_min_connection_seconds = 90
```

## 3. Commands and placeholders

```ini
[hybridirc.commands]
check_nickname = INFO {nick}
register = REGISTER {password} {email}
confirm = VERIFY REGISTER {nick} {code}
confirmation_input = /msg {service} {confirm_command}
```

| Setting | Purpose |
| --- | --- |
| `check_nickname` | Nickname availability query body. Must contain `{nick}`. |
| `register` | Account creation command body. Must contain `{password}`; the standard workflow also uses `{email}`. |
| `confirm` | Verification command body. Must contain `{nick}` and `{code}`. |
| `confirmation_input` | Expected full line from the email. `{confirm_command}` expands to the `confirm` template here. |

The first three values are **message bodies**, without `/msg NickServ`.
The bridge selects their recipient using `service`. Only `confirmation_input`
contains the complete `/msg ...` line to recognize the player's paste.

| Placeholder | Value |
| --- | --- |
| `{nick}` | Candidate nickname / new account name. |
| `{password}` | Password entered by the player. |
| `{email}` | Email address entered by the player. |
| `{code}` | Code extracted from the verification command. |
| `{service}` | The `service` setting, such as `NickServ`. |
| `{confirm_command}` | Only in `confirmation_input`: the `confirm` template. |

For example, `/msg NickServ VERIFY REGISTER ExampleStalker EXAMPLE_CODE`
matches the settings above. These are fictional values. Actual passwords,
email addresses and codes never belong in the INI. Commands for another
nickname, extra commands and control characters are rejected.

## 4. Recognize service replies

`[hybridirc.replies]` maps bot replies to window states. When changing
networks, update these patterns as well as the commands. The bundled INI
contains a complete working set.

| Setting | Recognized result |
| --- | --- |
| `nickname_available` | Nickname is available to register. |
| `nickname_registered` | Nickname is already registered. |
| `email_sent` | Registration was accepted and an email was sent; opens verification. |
| `confirmed` | Account is verified; enables sign-in. |
| `already_confirmed` | Verification has already finished / is no longer pending; enables normal sign-in. SASL still checks the password. |
| `account_not_found` | Service cannot find the account named in the verification command. |
| `invalid_confirmation` | Verification code was rejected. |
| `invalid_email` | Email was rejected, including disposable-address restrictions; returns to registration details. |
| `invalid_password` | Password does not meet the service's requirements. |
| `registration_denied` | Other explicit refusals, such as account limits or a busy service. |
| `wait_min_connection` | Service requires a minimum connection age; `{seconds}` specifies that age. |
| `wait_retry` | Service requires another `{seconds}` seconds starting from the reply. |

Pattern syntax:

- ordinary characters match literally; these are **not regular expressions**;
- `*` matches a fragment, and `||` separates alternatives;
- `{nick}` substitutes the candidate nickname, while `{seconds}` captures seconds;
- matching ignores letter case and strips IRC colors/control formatting.

Example:

```ini
[hybridirc.replies]
confirmed = {nick} has now been verified.*
already_confirmed = *{nick} is not awaiting verification.* || *{nick} is already verified.*
account_not_found = *{nick} is not registered.*
invalid_email = *is not a valid e-mail address* || *disposable* || *temporary*email*
```

The dot in `verified.*` is a literal dot followed by a wildcard. The first
four keys in the table (`nickname_available`, `nickname_registered`,
`email_sent`, `confirmed`) are mandatory and cannot be empty. Add the others
as required by the network.

No reply produces a timeout. An unrecognized reply is displayed with the
password, email address and verification code removed. Use that text to
adjust a pattern; it is not treated as successful registration. Never set
`confirmed` to a lone `*`, which would treat every bot reply as success.

## 5. Configure the fallback link

```ini
[hybridirc.web_fallback]
enabled = true
url = https://webchat.hybridirc.com/
```

`enabled = false` completely hides the browser registration link at the bottom.
`url` sets its destination; HTTP(S) addresses are accepted. The browser opens
only after a separate click. These settings do not disable the wizard itself.

The legacy `[general_default] registration_url` from 0.2.3 no longer controls
the new window or its fallback link. Use this INI instead.

## 6. Add another network

1. Create its connection profile in the bundled configuration or addon settings.
2. Copy **all four** `hybridirc` sections and rename their prefix, for example
   to `custom_network`.
3. Map the profile ID in `[profiles]`:

   ```ini
   [profiles]
   main-1 = hybridirc
   main-2 = hybridirc
   main-3-wss = hybridirc
   custom = custom_network
   ```

4. Set its bot, trusted sender mask and delays under `[custom_network]`.
5. Configure commands in `[custom_network.commands]` using that network's docs.
6. Configure its **actual** replies in `[custom_network.replies]`, including
   success, refusals, invalid verification and email restrictions.
7. Set or disable `[custom_network.web_fallback]`.
8. Fully restart the game and bridge, then test the new profile.

The wizard follows "nickname check → password/email → emailed verification
command". CAPTCHA, link-only verification, account names different from
nicknames, or a different step order may need client changes as well as
configuration.

## 7. Appearance and localization

The INI controls behavior, not element coordinates.

| Change | Location |
| --- | --- |
| Window/field positions, sizes and background | `gamedata/configs/ui/pda_irc_chat_16.xml`: `registration_shade` and `registration_window`. |
| Russian labels, hints and messages | `gamedata/configs/text/rus/st_pf_irc_registration.xml`. |
| English labels, hints and messages | `gamedata/configs/text/eng/st_pf_irc_registration.xml`. |
| Buttons and their states | Existing atlas references in the XML; texture definitions are in `gamedata/configs/ui/textures_descr/ui_pf_irc_controls.xml`. |
| Page logic and enabled controls | `gamedata/scripts/pf_irc_registration_view.script`. |

Keep game string tables in **Windows-1251**. After changing translations, run
`python tools/update_pf_irc_localization.py` from the source repository. It
updates `pf_irc_localization_data.script` for the independent RU/EN selector.
Do not rename XML nodes without updating their script bindings. Registration
does not have another language switch.

## 8. Testing and diagnostics

Fully restart the game and bridge after editing the INI. F9 does not replace
a running EXE or guarantee that rules are reloaded. Test both addon variants
using the same checks:

- available/registered nicknames and rechecking after a nickname edit;
- email typing/pasting disabled until the countdown finishes;
- valid/rejected email addresses and invalid passwords;
- valid/invalid codes and an email command for another nickname;
- missing/already verified accounts and an unknown bot reply;
- fallback link enabled/disabled and both languages;
- successful SASL sign-in, with password storage only afterwards.

Log: `$app_data_root$/logs/pf_irc_chat_multichannel_bridge.log`.
`registration_tx`, `registration_rx`, `registration_rx_ignored` and
`registration_timeout` record the operation, recognition and reply count.
Message bodies, passwords and verification codes are not written there.
A successful availability check alone does not mean registration was accepted.

HybridIRC documentation: [nickname registration](https://www.hybridirc.com/help/registration/nick-reg/)
and [service commands](https://www.hybridirc.com/help/services/). HybridIRC
rejects disposable email addresses and requires a valid address and email
verification.
