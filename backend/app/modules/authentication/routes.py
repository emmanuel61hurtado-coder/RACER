"""Register / login / current user."""
import sqlite3

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field, field_validator

from ...core.deps import current_user
from ...core.security import create_token, hash_password, verify_password
from ...db import get_conn, setup_new_user

router = APIRouter(prefix="/api/auth", tags=["auth"])


class Credentials(BaseModel):
    email: str = Field(min_length=3, max_length=200)
    password: str = Field(min_length=8, max_length=200)

    @field_validator("email")
    @classmethod
    def _email(cls, v: str) -> str:
        v = v.strip().lower()
        if "@" not in v or "." not in v.split("@")[-1]:
            raise ValueError("Correo electrónico no válido")
        return v


class Register(Credentials):
    name: str = Field("Rider", min_length=1, max_length=80)


def _session(user: dict) -> dict:
    return {"token": create_token(user["id"]), "token_type": "bearer",
            "user": {"id": user["id"], "email": user["email"], "name": user["name"]}}


@router.post("/register", status_code=201)
def register(body: Register):
    with get_conn() as c:
        try:
            cur = c.execute("INSERT INTO users (email, password_hash, name) VALUES (?,?,?)",
                            (body.email, hash_password(body.password), body.name.strip()))
        except sqlite3.IntegrityError:
            raise HTTPException(409, "Ya existe una cuenta con ese correo")
        uid = cur.lastrowid
        setup_new_user(c, uid)
    return _session({"id": uid, "email": body.email, "name": body.name.strip()})


@router.post("/login")
def login(body: Credentials):
    with get_conn() as c:
        row = c.execute("SELECT * FROM users WHERE email=?", (body.email,)).fetchone()
    if row is None or not verify_password(body.password, row["password_hash"]):
        raise HTTPException(401, "Correo o contraseña incorrectos")
    return _session(dict(row))


@router.get("/me")
def me(user: dict = Depends(current_user)):
    return user
