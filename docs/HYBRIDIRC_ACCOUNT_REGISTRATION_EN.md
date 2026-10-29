# Registering a new HybridIRC account

## Register inside the game

Since version `0.2.4`, click Register on the existing sign-in
form to open a separate window:

1. Enter a new nickname and click Check. The game connects using the active
   profile and reports availability. Checking an edited nickname reuses the
   same connection.
2. Continue, choose a password and wait for the countdown. The default is one
   minute after connecting; email typing and pasting remain disabled until then.
   Enter or paste a valid email, choose Remember password if wanted, and click
   Register.
3. Open the HybridIRC Network Services email. Copy the **entire verification
   command**, paste it into the game and click Confirm.
4. After verification, click Enter chat. The game signs in using SASL; the
   password is saved as selected only after successful authentication.

The registration form shows the password as plain text. Passwords and verification commands do not enter chat history. Registration
requires TLS. Check Spam if the email is delayed; delivery may take up to
15 minutes and verification expires after 24 hours. An optional fallback
web-client link appears at the bottom when enabled by the mod pack.

See the [modder guide](REGISTRATION_CONFIGURATION_EN.md)
for service commands, the countdown and the fallback link. The manual web-client
method follows below.

## 1. Connect using the web client

Open any IRC client, such as [HybridIRC WebChat](https://webchat.hybridirc.com/).

Enter the following connection details:

- **Nickname** — your new nickname;
- **Password** — may be left blank;
- **Channel** — may be left blank.

> If the web client automatically signs in to an older account, open it in a private browser window.

## 2. Check whether the nickname is available

```irc
/msg NickServ INFO NEW_NICKNAME
```

If the nickname is already registered, choose a different one.

## 3. Register the account

```irc
/msg NickServ REGISTER NEW_PASSWORD EMAIL
```

Example:

```irc
/msg NickServ REGISTER StrongPassword user@example.com
```

> Use a working email address. You must confirm the nickname within 24 hours. Never share your password with anyone.

## 4. Confirm the registration

Open the email from **HybridIRC Network Services**.

Copy the confirmation command from the email and send it in your IRC client. If the email is not in your inbox, check the spam folder.

## 5. Identify to your account

The current session may already be identified after confirmation. On subsequent connections, use:

```irc
/msg NickServ IDENTIFY PASSWORD
```

## 6. Check your identification status

```irc
/msg NickServ STATUS
```

## 7. Join a channel

For a channel protected by a key:

```irc
/join #your-channel CHANNEL-KEY
```

For a channel without a key:

```irc
/join #your-channel
```

---

# Granting channel operator privileges

The channel owner or another user with permission to manage access must run this command:

```irc
/msg ChanServ FLAGS #your-channel NEW_NICKNAME +oO
```

Flags:

- `+o` — allows the user to run channel operator commands;
- `+O` — automatically grants operator status when the user joins.

## Check the access list

```irc
/msg ChanServ FLAGS #your-channel
```

## Revoke channel operator privileges

```irc
/msg ChanServ FLAGS #your-channel NEW_NICKNAME -oO
```

## Official HybridIRC documentation

- [HybridIRC help centre](https://www.hybridirc.com/help/);
- [nickname registration](https://www.hybridirc.com/help/registration/nick-reg/);
- [NickServ and ChanServ service commands](https://www.hybridirc.com/help/services/).

If a network command or behaviour changes, follow the official documentation
or ask for help in HybridIRC channel `#help`.
