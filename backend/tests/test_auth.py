from fastapi.testclient import TestClient

from app.core import mailer
from app.main import app
from helpers import last_code, signup


def test_register_requires_email_verification():
    with TestClient(app) as c:
        r = c.post("/api/auth/register", json={"email": "Nuevo@Test.com", "password": "secreto123", "name": "Ana"})
        assert r.status_code == 201 and "token" not in r.json()
        assert r.json()["delivery"] == "outbox"
        msg = mailer.SENT[-1]
        assert msg["To"] == "nuevo@test.com" and "verificación" in msg["Subject"]
        assert msg.get_body(("html",)) is not None

        # cannot log in before verifying
        login = c.post("/api/auth/login", json={"email": "nuevo@test.com", "password": "secreto123"})
        assert login.status_code == 403 and login.json()["detail"] == "email_not_verified"

        # wrong code counts attempts, right code returns a session
        bad = c.post("/api/auth/verify", json={"email": "nuevo@test.com", "code": "000000" if last_code("nuevo@test.com") != "000000" else "111111"})
        assert bad.status_code == 400
        ok = c.post("/api/auth/verify", json={"email": "nuevo@test.com", "code": last_code("nuevo@test.com")})
        assert ok.status_code == 200 and ok.json()["token"]
        assert c.post("/api/auth/login", json={"email": "nuevo@test.com", "password": "secreto123"}).status_code == 200


def test_code_attempts_are_limited_and_resend_has_cooldown():
    with TestClient(app) as c:
        c.post("/api/auth/register", json={"email": "lim@test.com", "password": "secreto123"})
        good = last_code("lim@test.com")
        wrong = "123456" if good != "123456" else "654321"
        for _ in range(5):
            assert c.post("/api/auth/verify", json={"email": "lim@test.com", "code": wrong}).status_code == 400
        # after 5 failures even the right code is rejected
        assert c.post("/api/auth/verify", json={"email": "lim@test.com", "code": good}).status_code == 400
        assert c.post("/api/auth/resend", json={"email": "lim@test.com"}).status_code == 429


def test_password_reset_flow_does_not_reveal_accounts():
    with TestClient(app) as c:
        signup(c, "olvido@test.com", "viejaclave1")
        n = len(mailer.SENT)
        unknown = c.post("/api/auth/forgot", json={"email": "nadie@test.com"})
        assert unknown.status_code == 200 and len(mailer.SENT) == n  # same answer, nothing sent
        known = c.post("/api/auth/forgot", json={"email": "olvido@test.com"})
        assert known.json() == unknown.json()
        assert known.json()["delivery"] == "outbox"  # the app must not claim an email was sent
        old_session = {"Authorization": "Bearer " + c.post(
            "/api/auth/login", json={"email": "olvido@test.com", "password": "viejaclave1"}).json()["token"]}
        assert c.get("/api/profile", headers=old_session).status_code == 200
        code = last_code("olvido@test.com")
        r = c.post("/api/auth/reset", json={"email": "olvido@test.com", "code": code, "new_password": "nuevaclave2"})
        assert r.status_code == 200 and r.json()["token"]
        # recovery signs out every session opened with the old password; the new one works
        assert c.get("/api/profile", headers=old_session).status_code == 401
        assert c.get("/api/profile", headers={"Authorization": "Bearer " + r.json()["token"]}).status_code == 200
        assert "cambiado" in mailer.SENT[-1]["Subject"]
        assert c.post("/api/auth/login", json={"email": "olvido@test.com", "password": "viejaclave1"}).status_code == 401
        assert c.post("/api/auth/login", json={"email": "olvido@test.com", "password": "nuevaclave2"}).status_code == 200
        # a code cannot be reused
        again = c.post("/api/auth/reset", json={"email": "olvido@test.com", "code": code, "new_password": "otraclave33"})
        assert again.status_code == 400


def test_unfinished_smtp_setup_keeps_outbox(monkeypatch):
    from app.core.config import Mail
    monkeypatch.setattr(Mail, "host", "smtp.gmail.com")
    monkeypatch.setattr(Mail, "user", "yo@gmail.com")
    monkeypatch.setattr(Mail, "password", "")
    monkeypatch.setattr(Mail, "sender", "yo@gmail.com")
    assert Mail.mode() == "outbox"
    status = mailer.check_connection()
    assert status["ok"] is False and "SMTP_PASSWORD" in status["detail"]


def test_mail_status_reports_outbox_mode():
    with TestClient(app) as c:
        h = signup(c, "estado@test.com")
        s = c.get("/api/auth/mail-status", headers=h).json()
        assert s["mode"] == "outbox" and s["ok"] is True
