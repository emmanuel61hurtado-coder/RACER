"""Accounts: register with email verification, login, password recovery."""
from __future__ import annotations

import hashlib
import hmac
import secrets
import sqlite3
import time

from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException
from pydantic import BaseModel, Field, field_validator

from ...core import mailer
from ...core.config import (AUTH_CODE_MAX_ATTEMPTS, AUTH_CODE_TTL_MIN, AUTH_RESEND_COOLDOWN_S,
                            REQUIRE_EMAIL_VERIFICATION, Mail)
from ...core.deps import current_user
from ...core.security import _secret, create_token, hash_password, verify_password
from ...db import get_conn, setup_new_user

router = APIRouter(prefix="/api/auth", tags=["auth"])


def _clean_email(v: str) -> str:
    v = v.strip().lower()
    local, _, domain = v.partition("@")
    if not local or "." not in domain or domain.startswith(".") or domain.endswith(".") or " " in v:
        raise ValueError("Correo electrónico no válido")
    return v


class EmailIn(BaseModel):
    email: str = Field(min_length=3, max_length=200)

    @field_validator("email")
    @classmethod
    def _email(cls, v: str) -> str:
        return _clean_email(v)


class Credentials(EmailIn):
    password: str = Field(min_length=8, max_length=200)


class Register(Credentials):
    name: str = Field("Rider", min_length=1, max_length=80)


class CodeIn(EmailIn):
    code: str = Field(min_length=6, max_length=6, pattern=r"^\d{6}$")


class ResetIn(CodeIn):
    new_password: str = Field(min_length=8, max_length=200)


# ------------------------------------------------------------------ codes
def _hash_code(code: str) -> str:
    return hmac.new(_secret(), code.encode(), hashlib.sha256).hexdigest()


def _new_code(c, user_id: int, purpose: str) -> str:
    last = c.execute("SELECT created_at FROM auth_codes WHERE user_id=? AND purpose=? ORDER BY id DESC LIMIT 1",
                     (user_id, purpose)).fetchone()
    if last and time.time() - last["created_at"] < AUTH_RESEND_COOLDOWN_S:
        wait = int(AUTH_RESEND_COOLDOWN_S - (time.time() - last["created_at"])) + 1
        raise HTTPException(429, f"Espera {wait} s antes de pedir otro código")
    code = f"{secrets.randbelow(1_000_000):06d}"
    now = time.time()
    c.execute("UPDATE auth_codes SET used=1 WHERE user_id=? AND purpose=? AND used=0", (user_id, purpose))
    c.execute("INSERT INTO auth_codes (user_id, purpose, code_hash, created_at, expires_at) VALUES (?,?,?,?,?)",
              (user_id, purpose, _hash_code(code), now, now + AUTH_CODE_TTL_MIN * 60))
    return code


def _check_code(c, user_id: int, purpose: str, code: str) -> None:
    row = c.execute("SELECT * FROM auth_codes WHERE user_id=? AND purpose=? AND used=0 ORDER BY id DESC LIMIT 1",
                    (user_id, purpose)).fetchone()
    bad = HTTPException(400, "Código incorrecto o caducado")
    if row is None or row["expires_at"] < time.time() or row["attempts"] >= AUTH_CODE_MAX_ATTEMPTS:
        raise bad
    if not hmac.compare_digest(row["code_hash"], _hash_code(code)):
        c.execute("UPDATE auth_codes SET attempts=attempts+1 WHERE id=?", (row["id"],))
        c.commit()  # the HTTP error below rolls back the transaction; the failed attempt must persist
        left = AUTH_CODE_MAX_ATTEMPTS - row["attempts"] - 1
        raise HTTPException(400, "Código incorrecto" + (f" ({left} intentos restantes)" if left > 0 else "; pide uno nuevo"))
    c.execute("UPDATE auth_codes SET used=1 WHERE id=?", (row["id"],))


def _send(kind: str, to: str, name: str, code: str | None = None) -> str:
    if kind == "verify":
        subject, text, html = mailer.verification_email(name, code, AUTH_CODE_TTL_MIN)
    elif kind == "reset":
        subject, text, html = mailer.reset_email(name, code, AUTH_CODE_TTL_MIN)
    else:
        subject, text, html = mailer.password_changed_email(name)
    try:
        return mailer.send(to, subject, text, html)
    except mailer.MailError as e:
        raise HTTPException(502, str(e))


def _session(user: dict) -> dict:
    return {"token": create_token(user["id"], user.get("token_version", 0)), "token_type": "bearer",
            "user": {"id": user["id"], "email": user["email"], "name": user["name"]}}


# ------------------------------------------------------------------ endpoints
@router.post("/register", status_code=201)
def register(body: Register):
    with get_conn() as c:
        try:
            cur = c.execute("INSERT INTO users (email, password_hash, name, email_verified) VALUES (?,?,?,?)",
                            (body.email, hash_password(body.password), body.name.strip(),
                             0 if REQUIRE_EMAIL_VERIFICATION else 1))
        except sqlite3.IntegrityError:
            raise HTTPException(409, "Ya existe una cuenta con ese correo")
        uid = cur.lastrowid
        setup_new_user(c, uid)
        if not REQUIRE_EMAIL_VERIFICATION:
            return _session({"id": uid, "email": body.email, "name": body.name.strip()})
        code = _new_code(c, uid, "verify")
    # sent after the commit; if delivery fails the account exists and the user can ask for a new code
    try:
        mode = _send("verify", body.email, body.name.strip(), code)
    except HTTPException as e:
        return {"verification_required": True, "email": body.email, "delivery": "failed", "detail": e.detail}
    return {"verification_required": True, "email": body.email, "delivery": mode}


@router.post("/verify")
def verify(body: CodeIn):
    with get_conn() as c:
        row = c.execute("SELECT * FROM users WHERE email=?", (body.email,)).fetchone()
        if row is None:
            raise HTTPException(400, "Código incorrecto o caducado")
        if not row["email_verified"]:
            _check_code(c, row["id"], "verify", body.code)
            c.execute("UPDATE users SET email_verified=1 WHERE id=?", (row["id"],))
    return _session(dict(row))


@router.post("/resend")
def resend(body: EmailIn):
    with get_conn() as c:
        row = c.execute("SELECT * FROM users WHERE email=?", (body.email,)).fetchone()
        if row is None or row["email_verified"]:
            return {"ok": True, "delivery": Mail.mode()}  # do not reveal whether the account exists
        code = _new_code(c, row["id"], "verify")
    _send("verify", row["email"], row["name"], code)
    return {"ok": True, "delivery": Mail.mode()}


@router.post("/login")
def login(body: Credentials):
    with get_conn() as c:
        row = c.execute("SELECT * FROM users WHERE email=?", (body.email,)).fetchone()
    if row is None or not verify_password(body.password, row["password_hash"]):
        raise HTTPException(401, "Correo o contraseña incorrectos")
    if not row["email_verified"]:
        raise HTTPException(403, "email_not_verified")
    return _session(dict(row))


@router.post("/forgot")
def forgot(body: EmailIn):
    """Always answers the same way so it cannot be used to discover registered emails."""
    with get_conn() as c:
        row = c.execute("SELECT * FROM users WHERE email=?", (body.email,)).fetchone()
        code = None
        if row is not None:
            try:
                code = _new_code(c, row["id"], "reset")
            except HTTPException:
                code = None  # cooldown: silently skip
    if row is not None and code:
        _send("reset", row["email"], row["name"], code)
    return {"ok": True, "detail": "Si existe una cuenta con ese correo, recibirás un código", "delivery": Mail.mode()}


@router.post("/reset")
def reset(body: ResetIn, background: BackgroundTasks):
    with get_conn() as c:
        row = c.execute("SELECT * FROM users WHERE email=?", (body.email,)).fetchone()
        if row is None:
            raise HTTPException(400, "Código incorrecto o caducado")
        _check_code(c, row["id"], "reset", body.code)
        # proving access to the mailbox also verifies it
        # a new token version signs out every session opened with the old password
        c.execute("UPDATE users SET password_hash=?, email_verified=1, token_version=token_version+1 WHERE id=?",
                  (hash_password(body.new_password), row["id"]))
        row = c.execute("SELECT * FROM users WHERE id=?", (row["id"],)).fetchone()
    background.add_task(_notify_changed, row["email"], row["name"])
    return _session(dict(row))


def _notify_changed(email: str, name: str) -> None:
    try:
        _send("changed", email, name)
    except HTTPException:
        pass


@router.get("/me")
def me(user: dict = Depends(current_user)):
    return user


@router.get("/mail-status")
def mail_status(user: dict = Depends(current_user)):
    """Checks the SMTP configuration (connects and logs in without sending anything)."""
    return mailer.check_connection()
