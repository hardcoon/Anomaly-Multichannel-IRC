"""Loopback-only fixtures for game chat diagnostics; no system trust changes."""
from __future__ import annotations

import argparse
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import re
import socket
import ssl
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
            if mode != "silent":
                connection.sendall(b"PING :fixture-check\r\n")
            buffer = b""
            nicks = 0
            registered = False
            got_user = False
            got_pong = False
            while True:
                chunk = connection.recv(2048)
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
                            connection.sendall(b":fixture 433 * Diagnostic :Nickname in use\r\n")
                    elif verb == "USER":
                        got_user = True
                    elif verb == "PONG":
                        got_pong = True
                    if got_user and mode == "reject" and not registered:
                        registered = True
                        connection.sendall(b"ERROR :Too many connections\r\n")
                    elif got_user and mode == "oversize" and not registered:
                        registered = True
                        connection.sendall(b":" + b"x" * 9000 + b"\r\n")
                    elif got_user and got_pong and mode in {"success", "nick_retry"} and not registered and (mode != "nick_retry" or nicks >= 2):
                        registered = True
                        connection.sendall(b":fixture 001 Diagnostic :Welcome\r\n")
        except (OSError, ssl.SSLError):
            pass
        finally:
            connection.close()
            log(mode, commands, nick_valid)

    listeners: list[socket.socket] = []
    ports: dict[str, int] = {}
    for mode in ("success", "nick_retry", "reject", "silent", "oversize", "tls_untrusted", "web_503"):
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
