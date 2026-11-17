# pf_irc_bridge source

Bridge **1.4.5**, included with addon **0.2.10**. Optional account sign-in uses
SASL PLAIN over TLS before channel joins. Saved credentials live outside the
game in `%LOCALAPPDATA%\AnomalyMultichannelIRC\credentials`, protected for
the current Windows user. Passwords are excluded from diagnostics and history.
Guest sign-in preserves an existing saved password.

Profiles default to raw IRC TCP with the existing TLS flag. Optional `transport = wss`
and `websocket_path = /` enable secure WebSocket for both chat and registration.
New IPC requests append transport, path and the global IPv6 flag. Old requests
without the flag default to IPv4-only. CONNECT, CONNECT_AUTH, REGISTRATION_LOGIN
and REGISTRATION_CHECK share this policy. Framing requests
binary.ircv3.net, text.ircv3.net (UTF-8 only), and legacy binary; message sizes are
bounded, fragmented frames are reassembled, and CRLF is kept outside WebSocket messages.
Certificate verification remains enabled; no plaintext downgrade is used.

The global `use_ipv6 = false` setting creates only IPv4 sockets, including WSS.
When enabled, explicit IPv6 sockets are allowed with IPv4 fallback. DNS, address
attempts, TLS and WSS share a bounded deadline; failed sockets are disposed.
The original server name remains the TLS validation/SNI target. This setting
is stored in general settings, never in individual server sections.

The bundled profiles are `main-1` (nexus, TCP/TLS 6697), `main-2` (irc,
TCP/TLS 6697), and `main-3-wss` (irc, WSS 7002, path `/`). The first profile
is initially selected. Selecting a different transport does not change the
host or port automatically. The WebSocket path is server-defined, such as
`/` or `/irc`, rather than a local file path. Empty paths default to `/`.

Up to four channels can pass registration, JOIN and MODE verification at the
same time. A slow or missing response for one channel does not hold every
other channel. Channel commands allow an initial burst of four, then refill
at two per second; ChanServ INFO queries are spaced by at least 500 ms.
Their deadlines start when sent, and cancelled generations are discarded.
Registration and required modes still gate each channel independently.
Delayed MODE replies receive up to two retries. Initial NAMES comes from JOIN;
WHOIS enrichment waits until queued joins finish. Ordinary NickServ/ChanServ
notices remain visible; only owned automatic INFO report replies are hidden.

See the [RU](../../docs/CONFIGURATION_RU.md) /
[EN](../../docs/CONFIGURATION_EN.md) configuration reference and
[password sign-in](../../docs/PASSWORD_LOGIN_EN.md).

The bridge keeps the IRC connection alive while the Lua side reconnects after an F9 reload.
Incoming `MESSAGE`, `PRIVATE_MESSAGE`, and `NOTICE` events received without an IPC client are
held in memory and replayed after the reconnect snapshot.

- maximum backlog: 100 events;
- maximum event age: 5 minutes;
- overflow policy: discard the oldest event;
- lifetime: memory only, until the bridge process exits.

The bridge also owns the stable installation identity. Before opening the game IPC pipe, it
atomically creates or repairs the add-on's `identity.ltx`. The ID supplied by Lua in
`CONNECT` is treated only as a compatibility field: the bridge re-synchronizes its identity
and replaces any mismatching value before opening an IRC session. Local mute keys therefore
continue to use the bridge-managed `install:<UUID>`.

The IPC pipe is keyed by the game process ID rather than by the installation identity. This
lets the bridge repair `identity.ltx` before Lua reads it and keeps the same pipe name across
an F9 script reload.

Build and replace the add-on executable from the repository root:

```powershell
.\tools\build_pf_irc_bridge.ps1
```

Run the queue regression tests:

```powershell
.\tools\test_pf_irc_bridge_queue.ps1
```

Run WebSocket framing, compatibility, SASL and loopback transport tests:

```powershell
dotnet run --project tests/WebSocketTests.csproj -c Release
```

The tests include a real HTTP WebSocket upgrade, fragmented messages and TLS
certificate rejection. A live server probe is separate and optional:

```powershell
dotnet run --project tests/WebSocketTests.csproj -c Release -- --live
```

It uses a temporary guest nickname, joins no channels and quits after welcome.

Run participant-presence regression tests against the packaged executable:

```powershell
.\tools\test_pf_irc_bridge_presence.ps1
```

The bridge reads `[bridge] away_message` from
`gamedata/configs/pf_irc_chat_runtime.ltx` (default: `Playing Anomaly`). The value
must be one nonempty UTF-8 line of at most 300 bytes with no control characters.
Manually disconnect/authorize or fully restart the game after editing it;
automatic reconnects and F9 do not reload this process-level setting.
Test configuration validation and outgoing commands:

```powershell
.\tools\test_pf_irc_bridge_away.ps1
.\tools\test_pf_irc_bridge_presence.ps1 -AwayMessage 'Playing Example Pack'
```

The tests use only a loopback IRC server and a separate named pipe. Repeated
NAMES refreshes must keep confirmed Away states while WHOIS replies are pending.
WHOIS presence is applied after numeric 318; a completed reply without 301
confirms Online. Live AWAY notifications take priority over an older WHOIS result.
Pending queries are discarded on reconnect, QUIT, nickname changes, and skipped users.

Run the device identity and mute-key regression tests:

```powershell
.\tools\test_pf_irc_bridge_identity.ps1
```

After packaging, test the real executable, named pipe handshake, and identity repair:

```powershell
.\tools\test_pf_irc_bridge_packaged_identity.ps1
```

In-game registration rules and reply templates: [EN](../../docs/REGISTRATION_CONFIGURATION_EN.md) / [RU](../../docs/REGISTRATION_CONFIGURATION_RU.md).
