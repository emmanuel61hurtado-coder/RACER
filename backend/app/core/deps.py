"""FastAPI dependencies: the authenticated user."""
from typing import Optional

from fastapi import Header, HTTPException, Query, status

from ..db import get_conn
from .security import read_token


def _user_from_token(token: Optional[str]) -> dict:
    uid = read_token(token) if token else None
    if uid is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Sesión no válida o caducada",
                            headers={"WWW-Authenticate": "Bearer"})
    with get_conn() as c:
        row = c.execute("SELECT id, email, name FROM users WHERE id=?", (uid,)).fetchone()
    if row is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Usuario no encontrado")
    return dict(row)


def current_user(
    authorization: Optional[str] = Header(None),
    token: Optional[str] = Query(None, description="Solo para descargas abiertas en el navegador"),
) -> dict:
    """Bearer token from the Authorization header (or ?token= for file downloads)."""
    bearer = None
    if authorization and authorization.lower().startswith("bearer "):
        bearer = authorization[7:].strip()
    return _user_from_token(bearer or token)


def user_from_ws_token(token: Optional[str]) -> dict:
    return _user_from_token(token)
