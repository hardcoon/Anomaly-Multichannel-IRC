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

Run the device identity and mute-key regression tests:

```powershell
.\tools\test_pf_irc_bridge_identity.ps1
```

After packaging, test the real executable, named pipe handshake, and identity repair:

```powershell
.\tools\test_pf_irc_bridge_packaged_identity.ps1
```
