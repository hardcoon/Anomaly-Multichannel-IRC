# pf_irc_bridge source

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
