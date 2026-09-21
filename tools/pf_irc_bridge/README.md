# pf_irc_bridge source

The bridge keeps the IRC connection alive while the Lua side reconnects after an F9 reload.
Incoming `MESSAGE`, `PRIVATE_MESSAGE`, and `NOTICE` events received without an IPC client are
held in memory and replayed after the reconnect snapshot.

- maximum backlog: 100 events;
- maximum event age: 5 minutes;
- overflow policy: discard the oldest event;
- lifetime: memory only, until the bridge process exits.

Build and replace the add-on executable from the repository root:

```powershell
.\tools\build_pf_irc_bridge.ps1
```

Run the queue regression tests:

```powershell
.\tools\test_pf_irc_bridge_queue.ps1
```
