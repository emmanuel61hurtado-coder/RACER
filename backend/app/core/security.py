"""Password hashing and signed access tokens (stdlib only)."""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import secrets
import time
from pathlib import Path

from .config import DATA_DIR

PBKDF2_ITERATIONS = 240_000
TOKEN_TTL_S = 60 * 60 * 24 * 30  # 30 days


def _secret() -> bytes:
    env = os.environ.get("RACER_SECRET")
    if env:
        return env.encode()
    path = Path(DATA_DIR) / "secret.key"
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(secrets.token_bytes(48))
    return path.read_bytes()


def hash_password(password: str) -> str:
    salt = secrets.token_bytes(16)
    dk = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, PBKDF2_ITERATIONS)
    return f"pbkdf2_sha256${PBKDF2_ITERATIONS}${salt.hex()}${dk.hex()}"


def verify_password(password: str, stored: str) -> bool:
    try:
        algo, iters, salt, digest = stored.split("$")
        if algo != "pbkdf2_sha256":
            return False
        dk = hashlib.pbkdf2_hmac("sha256", password.encode(), bytes.fromhex(salt), int(iters))
        return hmac.compare_digest(dk.hex(), digest)
    except (ValueError, TypeError):
        return False


def _b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def _unb64(s: str) -> bytes:
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def create_token(user_id: int, version: int = 0, ttl_s: int = TOKEN_TTL_S) -> str:
    payload = _b64(json.dumps({"uid": user_id, "ver": version, "exp": int(time.time()) + ttl_s}).encode())
    sig = _b64(hmac.new(_secret(), payload.encode(), hashlib.sha256).digest())
    return f"{payload}.{sig}"


def read_token(token: str) -> int | None:
    """Returns the user id, or None if the token is invalid or expired."""
    claims = read_claims(token)
    return None if claims is None else claims[0]


def read_claims(token: str) -> tuple[int, int] | None:
    """Returns (user id, token version), or None if the token is invalid or expired."""
    try:
        payload, sig = token.split(".")
        good = _b64(hmac.new(_secret(), payload.encode(), hashlib.sha256).digest())
        if not hmac.compare_digest(sig, good):
            return None
        data = json.loads(_unb64(payload))
        if data["exp"] < time.time():
            return None
        return int(data["uid"]), int(data.get("ver", 0))
    except (ValueError, KeyError, json.JSONDecodeError):
        return None
