import re

from app.core import mailer


def last_code(to: str) -> str:
    msg = next(m for m in reversed(mailer.SENT) if m["To"] == to)
    return re.search(r"\b(\d{6})\b", msg["Subject"]).group(1)


def signup(c, email: str, password: str = "secreto123", name: str = "Rider") -> dict:
    """Registers, reads the verification code from the outbox and verifies. Returns auth headers."""
    r = c.post("/api/auth/register", json={"email": email, "password": password, "name": name})
    assert r.status_code == 201, r.text
    assert r.json()["verification_required"] is True
    tok = c.post("/api/auth/verify", json={"email": email, "code": last_code(email)}).json()["token"]
    return {"Authorization": f"Bearer {tok}"}
