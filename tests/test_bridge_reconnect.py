"""Exercise the packaged Windows bridge against a loopback IRC server."""
import ctypes
from ctypes import wintypes
import msvcrt
import os
from pathlib import Path
import select
import socket
import subprocess
import sys
import tempfile
import time
import uuid


peek = ctypes.WinDLL("kernel32", use_last_error=True).PeekNamedPipe
peek.argtypes = [wintypes.HANDLE, wintypes.LPVOID, wintypes.DWORD,
                 ctypes.POINTER(wintypes.DWORD), ctypes.POINTER(wintypes.DWORD),
                 ctypes.POINTER(wintypes.DWORD)]
peek.restype = wintypes.BOOL


class Scenario:
    def __init__(self, bridge, workspace):
        self.listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.listener.bind(("127.0.0.1", 0))
        self.listener.listen()
        self.port = self.listener.getsockname()[1]
        config = workspace / "bridge.ltx"
        config.write_text(
            "[bridge]\nheartbeat_idle_seconds=1\nheartbeat_reply_timeout_seconds=1\n"
            "heartbeat_missed_limit=2\nreconnect_delays_seconds=1\nconnect_timeout_seconds=2\n",
            encoding="ascii",
        )
        self.logfile = workspace / "bridge.log"
        self.pipe_name = "pf_irc_chat_reconnect_" + uuid.uuid4().hex
        self.process = subprocess.Popen(
            [str(bridge), "--pipe", self.pipe_name, "--parent-pid", str(os.getpid()),
             "--config", str(config), "--log", str(self.logfile)],
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            creationflags=subprocess.CREATE_NO_WINDOW,
        )
        self.fd = None
        self.connections = {}
        self.events = []
        self.commands = []
        self.ipc_partial = b""
        self.irc_partial = {}
        self.welcome = True
        self.ban = False
        self.attempts = 0

    def attach(self):
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            try:
                self.fd = os.open("\\\\.\\pipe\\" + self.pipe_name,
                                  os.O_RDWR | os.O_BINARY)
            except OSError:
                assert self.process.poll() is None, self.log()
                time.sleep(0.03)
            else:
                self.ipc_partial = b""
                return
        raise AssertionError("bridge pipe unavailable")

    def detach(self):
        if self.fd is not None:
            os.close(self.fd)
            self.fd = None

    def send(self, *fields):
        os.write(self.fd, ("\t".join(fields) + "\n").encode("ascii"))

    def log(self):
        return self.logfile.read_text(encoding="utf-8") if self.logfile.exists() else ""

    def reply(self, sock, line):
        sock.sendall((line + "\r\n").encode("ascii"))

    def disconnect_peer(self, attempt):
        self.connections.pop(attempt).close()

    def process_irc(self, attempt, sock, line):
        self.commands.append((attempt, line))
        if line == b"CAP END":
            if self.ban:
                self.reply(sock, "ERROR :Closing link [Z-lined: excessive connections]")
            elif self.welcome:
                self.reply(sock, ":local 001 BridgeAudit :Welcome")
        elif line == b"JOIN #audit":
            self.reply(sock, ":BridgeAudit!test@local JOIN #audit")
        elif line == b"MODE #audit":
            self.reply(sock, ":local 324 BridgeAudit #audit +nt")
        elif line.startswith(b"PING "):
            self.reply(sock, ":local PONG local " + line[5:].decode("ascii"))

    def pump(self, seconds, *, drain=True, until=lambda: False):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            if drain and self.fd is not None:
                available = wintypes.DWORD()
                handle = msvcrt.get_osfhandle(self.fd)
                if not peek(handle, None, 0, None, ctypes.byref(available), None):
                    self.detach()
                elif available.value:
                    parts = (self.ipc_partial + os.read(self.fd, available.value)).split(b"\n")
                    self.ipc_partial = parts.pop()
                    self.events.extend(parts)
            if until():
                return True
            sockets = {sock: attempt for attempt, sock in self.connections.items()}
            for sock in select.select([self.listener, *sockets], [], [], 0.02)[0]:
                if sock is self.listener:
                    peer, _ = self.listener.accept()
                    peer.settimeout(2)
                    self.attempts += 1
                    self.connections[self.attempts] = peer
                    self.irc_partial[self.attempts] = b""
                    continue
                attempt = sockets[sock]
                chunk = sock.recv(65536)
                if not chunk:
                    self.disconnect_peer(attempt)
                    continue
                parts = (self.irc_partial[attempt] + chunk).split(b"\r\n")
                self.irc_partial[attempt] = parts.pop()
                for line in parts:
                    self.process_irc(attempt, sock, line)
        return until()

    def close(self):
        self.detach()
        for sock in self.connections.values():
            sock.close()
        self.listener.close()
        if self.process.poll() is None:
            self.process.kill()
        self.process.wait(timeout=5)


def test(s):
    s.attach()
    s.send("CONNECT", "127.0.0.1", str(s.port), "false", "utf-8", "BridgeAudit",
           str(uuid.uuid4()), "1", "#audit", "", "false", "nt")
    assert s.pump(10, until=lambda: any(e.startswith(b"STATE\tready\t") for e in s.events)), s.log()

    current = s.connections[1]
    flood = b":Peer!test@local PRIVMSG #audit :" + b"x" * 450 + b"\r\n"
    current.sendall(flood * 150 + b"PING :pda_paused\r\n")
    assert s.pump(2, drain=False, until=lambda: (1, b"PONG :pda_paused") in s.commands), s.log()
    assert s.pump(8, drain=False, until=lambda: "event=ipc_write_timeout " in s.log()), s.log()
    assert s.attempts == 1 and s.process.poll() is None
    print("PASS: full PDA pipe still allows IRC PONG; write timeout only ends IPC", flush=True)

    s.detach()
    for index in range(120):
        s.reply(current, f":Peer!test@local PRIVMSG #audit :offline{index:03}")
    s.reply(current, "PING :after_messages")
    assert s.pump(3, until=lambda: (1, b"PONG :after_messages") in s.commands)
    s.events.clear()
    s.attach()
    assert s.pump(5, until=lambda: any(b"offline119" in e for e in s.events)), s.log()
    retained = [e.split(b"\t")[4] for e in s.events if e.startswith(b"MESSAGE\t")]
    assert retained == [f"offline{i:03}".encode("ascii") for i in range(20, 120)], retained
    assert s.events[0].startswith(b"HELLO\t5\t")
    assert s.events[1].startswith(b"SESSION\tactive\t")
    assert s.attempts == 1
    print("PASS: reattach restores the same session before replaying the last 100 messages in order", flush=True)

    s.events.clear()
    s.welcome = False
    s.disconnect_peer(1)
    assert s.pump(6, until=lambda: (2, b"CAP END") in s.commands), s.log()
    s.welcome = True
    assert s.pump(37, until=lambda: s.attempts == 3 and any(e.startswith(b"STATE\tready\t") for e in s.events)), s.log()
    assert "stage=irc_registration code=connection_timeout transient=True" in s.log(), s.log()
    print("PASS: remote EOF reconnects; missing 001 times out and the next attempt rejoins", flush=True)

    s.events.clear()
    s.ban = True
    s.disconnect_peer(3)
    assert s.pump(6, until=lambda: any(e.startswith(b"ERROR\tserver_banned\t") for e in s.events)), s.log()
    s.pump(2)
    assert s.attempts == 4, s.log()
    print("PASS: explicit server ban stops auto-retry", flush=True)
    s.send("QUIT")
    assert s.process.wait(timeout=5) == 0, s.log()


if __name__ == "__main__":
    executable = Path(sys.argv[1] if len(sys.argv) > 1 else "bin/pf_irc_bridge.exe").resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="pf-irc-test-") as temp:
        scenario = Scenario(executable, Path(temp))
        try:
            test(scenario)
        finally:
            scenario.close()
