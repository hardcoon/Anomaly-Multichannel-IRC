# Game chat diagnostics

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
   up to two minutes.
5. After the check: **2** opens details; **3** opens the TXT report folder.
   Attach the latest TXT report when requesting help.

HybridIRC checks cover nexus, irc, sirius, ipv4 and ipv6: `6697` with TLS,
plus `6660–6669` and `7000` without TLS. The ipv6 address requires IPv6 connectivity.
If TLS fails, the utility tests guest sign-in on reachable ports.
Only a successful sign-in produces in-game profile, port and TLS-off steps.
This option works without a password; SASL and registration require TLS.

**1** — repeat checks · **5** — change folder or mode ·
**9** — RU/EN · **0** — exit. No Enter key is needed after a digit.
