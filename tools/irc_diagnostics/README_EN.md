# Game chat diagnostics 1.0.4

Primarily for players troubleshooting game chat connection problems.
This Windows 10/11 utility checks server connectivity, network filters and
addon files, then shows results and recommendations. Supports both standard
and SQLite addon versions. No additional software is required.

## Start

1. Fully extract the archive. Keep the `.cmd` and `.ps1` files together.
2. Run **Check Game Chat.cmd** and accept the administrator prompt.
3. Choose **1** and select the game or addon folder (for MO2, the mod folder).
   Choose **2** to check connectivity without the addon.
4. Wait for the result and follow the recommendations. Checks may take
   up to four minutes: the delays between connections are intentional.
5. After the check: **2** opens details; **3** opens the TXT report folder.
   Attach the latest TXT report when requesting help.

Configured profiles are checked, including **main-3-wss**:
`wss://irc.hybridirc.com:7002/`. WSS checks validate the certificate,
WebSocket upgrade and guest sign-in. Without an addon folder, the defaults
are main-1, main-2 and main-3-wss. Additional HybridIRC addresses are tested
only when needed, without repeating connections to the same IP and port.
If secure routes fail, plaintext ports `6667` and `7000` are compared.
In-game settings advice requires a successful guest sign-in.
Password sign-in and registration are unavailable without TLS.

Connections run sequentially, at least **5 seconds** apart; errors increase
the delay to 10–20 seconds. Repeating requires a one-minute pause, with at
most 12 attempts per 10 minutes. A server ban response stops all checks for
**10 minutes**, including after restart. Close other auto-reconnecting
clients and wait until the displayed time. This reduces the risk of a ban;
network limits may also count other programs and users sharing your IP.

**1** — repeat checks · **5** — change folder or mode ·
**9** — RU/EN · **0** — exit. No Enter key is needed after a digit.
