# Password sign-in

Available since release `0.2.3` in both the standard and SQLite variants.

Enter your login (registered IRC nickname) and account password on the sign-in
page. In this first iteration, the account login and chat nickname are the same.
The bridge authenticates with SASL PLAIN over TLS before joining channels.
There is no need to send an `IDENTIFY` private message. An incorrect password,
an occupied nickname, or unavailable SASL stops sign-in and displays an error.

The password is optional: leave the field empty for a normal connection without
account authentication. The eye button shows or hides your password; leaving
the field hides it again. Enter in the login field moves to the password;
Enter in the password field or the Sign in button starts the connection.
Tab switches between the fields. The caret blinks only in the active field;
the chat composer toggles a separate caret without rebuilding messages.

Manually clearing the field prevents delayed autofill and allows a connection
without SASL. If the empty field is untouched and saved-password lookup is still
pending, Sign in waits for it to finish. A storage error does not automatically
start a guest connection. Filled passwords are masked with asterisks.

A manually entered password survives login-name corrections and failed sign-in
attempts. The field is cleared after a confirmed chat connection. An untouched
password loaded from another account's vault is cleared when switching logins.

Disconnect does not delete a saved password. When the sign-in page returns,
it reloads the password from storage, displays asterisks, and enables Remember
password. If the helper is still shutting down, the form retries after a delay,
with at most three attempts. Manual typing or clearing cancels pending autofill.
A password that was not saved must be entered again after disconnecting.

Remember password sits below the password field on the left, with a plain
Register text link on the right. In this interim version it opens
`https://webchat.hybridirc.com/` in the default browser. Change `registration_url`
under `[general_default]` in `gamedata/configs/pf_irc_chat_profiles.ltx` to use
another address, or leave it empty to disable the link. Registration takes place
in the external webchat; the game does not create an account. The guide below
explains the steps. The Sign in button is centered below
this row, with Automatic login underneath. The checkbox and its caption are
centered together for each language. Clicking a checkbox caption also toggles
the option. Hovering over its square or caption subtly highlights the text.

Saved-password lookup starts the helper without waiting for it in a game
frame. The form remains responsive while the bridge opens the local connection.
This does not sign in automatically when Automatic login is disabled.

Automatic login connects when the PDA is first opened after loading the game.
If a password has been saved for the selected server, port, and login, the bridge
uses it automatically. Otherwise, it connects without account authentication.
Switching servers or accounts does not transfer passwords to the other scope.

Remember password saves the password only after the server confirms successful
authentication. Storage is `%LOCALAPPDATA%\AnomalyMultichannelIRC\credentials`,
outside the game, its `appdata`, chat history, and `profiles.ltx`.
Windows protects each password for the current user; these files contain no
plaintext password. Saved passwords populate the masked field on the next
opening of the form. To forget one, uncheck Remember password and sign in with a password.
Alternatively, close the game and delete the `credentials` folder; this does
not delete message history.

Under Wine/Proton, saving depends on the availability of the system credential
protection API. If it is unavailable, the program reports the error and does
not fall back to plaintext storage. You can still enter the password on each
launch without remembering it.

The RU / EN selector at the top left changes the IRC interface, settings, and
tooltips. Your choice is saved in the user `profiles.ltx` as `ui_language = ru`
or `ui_language = en`. Without a saved choice, it follows the game language.
Other PDA tabs retain the game's language.

Fully close the game before replacing the addon files, including
`bin/pf_irc_bridge.exe`. F9 does not update a running bridge process.

Account creation still uses the separate
[registration guide](HYBRIDIRC_ACCOUNT_REGISTRATION_EN.md).
Protocol reference: [SASL on HybridIRC](https://www.hybridirc.com/help/sasl/).

If Sign in is clicked before saved-password lookup completes, the form waits
with “Loading saved password...”. A vault error does not silently connect as
a guest. Explicitly clearing the field still allows passwordless sign-in.
A guest connection does not delete an already saved password.
