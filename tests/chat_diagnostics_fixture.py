"""Loopback-only fixtures for game chat diagnostics; no system trust changes."""
from __future__ import annotations

import argparse
import base64
import hashlib
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import re
import socket
import ssl
import struct
import threading
import time

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", required=True)
    root = Path(parser.parse_args().root).resolve()
    root.mkdir(parents=True, exist_ok=True)
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "localhost")])
    now = datetime.now(timezone.utc)
    certificate = (
        x509.CertificateBuilder().subject_name(name).issuer_name(name)
        .public_key(key.public_key()).serial_number(x509.random_serial_number())
        .not_valid_before(now - timedelta(days=1)).not_valid_after(now + timedelta(days=1))
        .add_extension(x509.SubjectAlternativeName([x509.DNSName("localhost")]), critical=False)
        .sign(key, hashes.SHA256())
    )
    (root / "certificate.pem").write_bytes(certificate.public_bytes(serialization.Encoding.PEM))
    (root / "key.pem").write_bytes(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain(str(root / "certificate.pem"), str(root / "key.pem"))
    lock = threading.Lock()

    def log(mode: str, commands: list[str], nick_valid: bool = True) -> None:
        record = {"mode": mode, "commands": commands, "nick_valid": nick_valid}
        with lock, (root / "connections.jsonl").open("a", encoding="utf-8") as output:
            output.write(json.dumps(record) + "\n")

    def client(connection: socket.socket, mode: str) -> None:
        commands: list[str] = []
        nick_valid = True
        websocket = mode.startswith('ws_')
        ws_protocol = 'text.ircv3.net' if mode == 'ws_text' else 'binary.ircv3.net'
        ws_fragments = bytearray()

        def exact(size: int) -> bytes:
            result = b''
            while len(result) < size:
                piece = connection.recv(size - len(result))
                if not piece:
                    raise OSError('closed')
                result += piece
            return result

        def frame(opcode: int, data: bytes, final: bool = True) -> None:
            header = bytes([(128 if final else 0) | opcode])
            header += bytes([len(data)]) if len(data) < 126 else b'\x7e' + struct.pack('!H', len(data))
            connection.sendall(header + data)

        def send(data: bytes) -> None:
            if websocket:
                payload = data.rstrip(b'\r\n')
                if mode == 'ws_legacy':
                    payload += b'\r\n'
                opcode = 1 if ws_protocol == 'text.ircv3.net' else 2
                if mode == 'ws_fragment':
                    frame(opcode, payload[:3], False)
                    frame(9, b'ws-ping')
                    frame(0, payload[3:])
                else:
                    frame(opcode, payload)
            else:
                connection.sendall(data)

        def receive() -> bytes:
            if not websocket:
                return connection.recv(2048)
            while True:
                header = exact(2)
                if not header[1] & 128:
                    commands.append('UNMASKED_CLIENT_FRAME')
                    raise OSError('client mask required')
                size = header[1] & 127
                if size == 126:
                    size = struct.unpack('!H', exact(2))[0]
                if size > 8192 or size == 127:
                    raise OSError('frame limit')
                mask = exact(4)
                payload = bytes(b ^ mask[i % 4] for i, b in enumerate(exact(size)))
                opcode = header[0] & 15
                if opcode == 8:
                    return b''
                if opcode == 10:
                    commands.append('WS_PONG')
                    continue
                if opcode not in (1, 2):
                    raise OSError('unexpected client opcode')
                if b'\r' in payload or b'\n' in payload:
                    commands.append('EMBEDDED_WS_CRLF')
                    raise OSError('IRCv3 frames must not include CRLF')
                return payload + b'\r\n'
        try:
            connection.settimeout(3)
            if mode == "tls_untrusted":
                try:
                    connection = tls.wrap_socket(connection, server_side=True)
                except ssl.SSLError:
                    commands.append("TLS_REJECTED")
                    return
            if mode == "web_503":
                connection.recv(4096)
                connection.sendall(b"HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
                return
            if websocket:
                header = b''
                while not header.endswith(b'\r\n\r\n') and len(header) < 8192:
                    header += exact(1)
                lines = header.decode('ascii').split('\r\n')
                commands.append('UPGRADE')
                if mode == 'ws_rate_limit':
                    connection.sendall(b'HTTP/1.1 429 Too Many Requests\r\nContent-Length: 0\r\nConnection: close\r\n\r\n')
                    return
                if not lines[0].startswith('GET /irc?diagnostic=1 HTTP/1.1'):
                    commands.append('WRONG_WS_PATH')
                headers = dict(line.split(': ', 1) for line in lines[1:] if ': ' in line)
                accept = base64.b64encode(hashlib.sha1((headers['Sec-WebSocket-Key'] + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode()).digest()).decode()
                if mode == 'ws_bad_accept':
                    accept = 'invalid'
                if mode == 'ws_legacy':
                    ws_protocol = 'binary'
                if mode == 'ws_bad_protocol':
                    ws_protocol = 'unrequested'
                connection.sendall(('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ' + accept + '\r\nSec-WebSocket-Protocol: ' + ws_protocol + '\r\n\r\n').encode())
                if mode in ('ws_bad_accept', 'ws_bad_protocol'):
                    commands.append('DATA_AFTER_BAD_UPGRADE' if connection.recv(2048) else 'CLOSED_AFTER_BAD_UPGRADE')
                    return
                if mode == 'ws_oversize':
                    frame(2, b'x' * 9000)
                    return
            if mode != "silent":
                send(b"PING :fixture-check\r\n")
            buffer = b""
            nicks = 0
            registered = False
            got_user = False
            got_pong = False
            while True:
                chunk = receive()
                if not chunk:
                    break
                buffer += chunk
                while b"\n" in buffer:
                    raw, buffer = buffer.split(b"\n", 1)
                    line = raw.rstrip(b"\r").decode("ascii", errors="replace")
                    verb, _, payload = line.partition(" ")
                    commands.append(verb)
                    if verb == "QUIT":
                        return
                    if verb == "NICK":
                        nicks += 1
                        nick_valid &= bool(re.fullmatch(r"Diag_[a-f0-9]{8}", payload))
                        if mode == "nick_retry" and nicks == 1:
                            send(b":fixture 433 * Diagnostic :Nickname in use\r\n")
                    elif verb == "USER":
                        got_user = True
                    elif verb == "PONG":
                        got_pong = True
                    if got_user and mode == "reject" and not registered:
                        registered = True
                        send(b"ERROR :Too many connections\r\n")
                    elif got_user and mode in ('ban_notice', 'ws_ban') and not registered:
                        registered = True
                        send(b':fixture NOTICE * :You are temporarily banned from this network.\r\n')
                    elif got_user and mode == 'refuse' and not registered:
                        registered = True
                        send(b'ERROR :Unavailable during maintenance\r\n')
                    elif got_user and mode == "oversize" and not registered:
                        registered = True
                        send(b":" + b"x" * 9000 + b"\r\n")
                    elif got_user and got_pong and mode in {"success", "nick_retry", "ws_success", "ws_text", "ws_fragment", "ws_legacy"} and not registered and (mode != "nick_retry" or nicks >= 2):
                        registered = True
                        send(b":fixture 001 Diagnostic :Welcome\r\n")
        except (OSError, ssl.SSLError):
            pass
        finally:
            connection.close()
            log(mode, commands, nick_valid)

    listeners: list[socket.socket] = []
    ports: dict[str, int] = {}
    for mode in ("success", "nick_retry", "reject", "refuse", "ban_notice", "silent", "oversize", "tls_untrusted", "web_503", "ws_success", "ws_text", "ws_fragment", "ws_legacy", "ws_bad_accept", "ws_bad_protocol", "ws_oversize", "ws_ban", "ws_rate_limit"):
        listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        listener.bind(("127.0.0.1", 0))
        listener.listen(8)
        listener.settimeout(0.2)
        listeners.append(listener)
        ports[mode] = listener.getsockname()[1]

        def serve(server: socket.socket = listener, selected_mode: str = mode) -> None:
            while not (root / "stop").exists():
                try:
                    incoming, _ = server.accept()
                except socket.timeout:
                    continue
                except OSError:
                    break
                threading.Thread(target=client, args=(incoming, selected_mode), daemon=True).start()

        threading.Thread(target=serve, daemon=True).start()
    (root / "ports.json").write_text(json.dumps(ports), encoding="utf-8")
    deadline = time.monotonic() + 180
    while time.monotonic() < deadline and not (root / "stop").exists():
        time.sleep(0.1)
    for listener in listeners:
        listener.close()


if __name__ == "__main__":
    main()
