"""Minimal local SMTP server with STARTTLS and AUTH PLAIN, to test real email delivery
without sending anything to the internet.

As a script (for manual testing):  python tests/fake_smtp.py <folder> [port]
It writes cert.pem to <folder> and every received message as .eml files there.
"""
from __future__ import annotations

import base64
import email
import email.policy
import shutil
import socket
import ssl
import subprocess
import sys
import threading
import time
from pathlib import Path

USER = "remitente@racer.test"
PASSWORD = "clave-de-aplicacion"


def make_cert(folder: Path) -> tuple[Path, Path]:
    """Self-signed certificate for 127.0.0.1, generated on the fly (never stored in the repo)."""
    openssl = shutil.which("openssl")
    if not openssl:
        raise FileNotFoundError("openssl no está disponible")
    cert, key = folder / "cert.pem", folder / "key.pem"
    subprocess.run(
        [openssl, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
         "-keyout", str(key), "-out", str(cert), "-subj", "/CN=localhost",
         "-addext", "subjectAltName=IP:127.0.0.1,DNS:localhost",
         "-addext", "basicConstraints=critical,CA:TRUE",
         "-addext", "keyUsage=critical,digitalSignature,keyEncipherment,keyCertSign"],
        check=True, capture_output=True,
    )
    return cert, key


class FakeSMTP:
    def __init__(self, folder: Path, port: int = 0, save: bool = False):
        self.cert, key = make_cert(folder)
        self.ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        self.ctx.load_cert_chain(self.cert, key)
        self.folder, self.save = folder, save
        self.messages: list[dict] = []
        self.sock = socket.socket()
        self.sock.bind(("127.0.0.1", port))
        self.sock.listen()
        self.port = self.sock.getsockname()[1]
        threading.Thread(target=self._accept, daemon=True).start()

    def close(self) -> None:
        self.sock.close()

    def _accept(self) -> None:
        while True:
            try:
                conn, _ = self.sock.accept()
            except OSError:
                return
            threading.Thread(target=self._serve, args=(conn,), daemon=True).start()

    def _serve(self, conn: socket.socket) -> None:
        try:
            self._dialog(conn)
        except (OSError, ssl.SSLError, ValueError):
            pass

    def _dialog(self, conn: socket.socket) -> None:
        reader = conn.makefile("rb")
        tls = authed = False
        rcpts: list[str] = []

        def say(*lines: str) -> None:
            conn.sendall("".join(f"{line}\r\n" for line in lines).encode())

        say("220 fake ESMTP")
        while line := reader.readline():
            cmd = line.decode(errors="replace").strip()
            verb = cmd.split(" ", 1)[0].upper()
            if verb == "EHLO":
                say("250-fake", "250 AUTH PLAIN" if tls else "250 STARTTLS")
            elif verb == "STARTTLS":
                say("220 ready")
                conn = self.ctx.wrap_socket(conn, server_side=True)
                reader = conn.makefile("rb")
                tls = True
            elif verb == "AUTH" and tls:
                _, user, password = base64.b64decode(cmd.split()[2]).decode().split("\0")
                authed = (user, password) == (USER, PASSWORD)
                say("235 ok" if authed else "535 5.7.8 Username and Password not accepted")
            elif verb == "MAIL":
                say("250 ok" if authed else "530 authentication required")
            elif verb == "RCPT":
                rcpts.append(cmd[cmd.index("<") + 1:cmd.index(">")])
                say("250 ok")
            elif verb == "DATA":
                say("354 go ahead")
                body = []
                while (part := reader.readline()) not in (b".\r\n", b""):
                    body.append(part[1:] if part.startswith(b"..") else part)
                raw = b"".join(body)
                msg = email.message_from_bytes(raw, policy=email.policy.default)
                self.messages.append({"to": rcpts[:], "msg": msg, "tls": tls, "authed": authed})
                if self.save:
                    (self.folder / f"{int(time.time() * 1000)}.eml").write_bytes(raw)
                rcpts = []
                say("250 queued")
            elif verb in ("RSET", "NOOP"):
                say("250 ok")
            elif verb == "QUIT":
                say("221 bye")
                return
            else:
                say("502 not implemented")


if __name__ == "__main__":
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    server = FakeSMTP(out, int(sys.argv[2]) if len(sys.argv) > 2 else 2525, save=True)
    print(f"SMTP de pruebas en 127.0.0.1:{server.port}", flush=True)
    while True:
        time.sleep(3600)
