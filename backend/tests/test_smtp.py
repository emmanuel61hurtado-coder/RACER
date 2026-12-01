"""Email delivery over a real SMTP conversation (STARTTLS + login) against a local server."""
import re
import ssl

import pytest
from fastapi.testclient import TestClient

from app.core import mailer
from app.core.config import Mail
from app.main import app
from app.modules.authentication import routes
from fake_smtp import PASSWORD, USER, FakeSMTP


@pytest.fixture
def smtp(tmp_path, monkeypatch):
    try:
        server = FakeSMTP(tmp_path)
    except FileNotFoundError as e:
        pytest.skip(str(e))
    real = ssl.create_default_context
    monkeypatch.setattr(ssl, "create_default_context", lambda *a, **k: real(cafile=str(server.cert)))
    for name, value in {"host": "127.0.0.1", "port": server.port, "security": "starttls",
                        "user": USER, "password": PASSWORD, "sender": USER}.items():
        monkeypatch.setattr(Mail, name, value)
    yield server
    server.close()


def code_in(message: dict) -> str:
    return re.search(r"\b(\d{6})\b", str(message["msg"]["Subject"])).group(1)


def test_whole_account_flow_delivers_by_smtp(smtp, monkeypatch):
    outbox_before = len(mailer.SENT)
    with TestClient(app) as c:
        addr = "smtp.flujo@racer.test"
        r = c.post("/api/auth/register", json={"email": addr, "password": "secreto123", "name": "Ñandú"})
        assert r.json() == {"verification_required": True, "email": addr, "delivery": "smtp"}
        first = smtp.messages[-1]
        assert first["to"] == [addr] and first["tls"] and first["authed"]
        assert first["msg"]["From"] == f"RACER <{USER}>"
        html = first["msg"].get_body(("html",)).get_content()
        assert code_in(first) in html and "Ñandú" in html
        assert code_in(first) in first["msg"].get_body(("plain",)).get_content()

        # resend: blocked during the cooldown, then a new code replaces the old one
        assert c.post("/api/auth/resend", json={"email": addr}).status_code == 429
        monkeypatch.setattr(routes, "AUTH_RESEND_COOLDOWN_S", 0)
        again = c.post("/api/auth/resend", json={"email": addr})
        assert again.json() == {"ok": True, "delivery": "smtp"} and len(smtp.messages) == 2
        new = code_in(smtp.messages[-1])
        if new != code_in(first):
            assert c.post("/api/auth/verify", json={"email": addr, "code": code_in(first)}).status_code == 400
        assert c.post("/api/auth/verify", json={"email": addr, "code": new}).json()["token"]

        assert c.post("/api/auth/forgot", json={"email": addr}).json()["delivery"] == "smtp"
        reset = c.post("/api/auth/reset",
                       json={"email": addr, "code": code_in(smtp.messages[-1]), "new_password": "otraclave456"})
        assert reset.status_code == 200
        assert "cambiado" in smtp.messages[-1]["msg"]["Subject"]
        assert c.post("/api/auth/login", json={"email": addr, "password": "otraclave456"}).status_code == 200
    assert len(mailer.SENT) == outbox_before  # nothing went to the local outbox


def test_rejected_smtp_password_is_reported(smtp, monkeypatch):
    monkeypatch.setattr(Mail, "password", "equivocada")
    monkeypatch.setattr(routes, "AUTH_RESEND_COOLDOWN_S", 0)
    status = mailer.check_connection()
    assert status["ok"] is False and "535" in status["detail"]
    with TestClient(app) as c:
        addr = "smtp.fallo@racer.test"
        r = c.post("/api/auth/register", json={"email": addr, "password": "secreto123"})
        assert r.status_code == 201 and r.json()["delivery"] == "failed"
        assert c.post("/api/auth/resend", json={"email": addr}).status_code == 502
    assert smtp.messages == []


def test_check_connection_logs_in_without_sending(smtp):
    status = mailer.check_connection()
    assert status["ok"] is True and status["mode"] == "smtp"
    assert smtp.messages == []
