"""FastAPI dependencies: the authenticated user."""
from typing import Optional

from fastapi import Header, HTTPException, Query, status

from ..db import get_conn
from .security import read_claims


def _user_from_token(token: Optional[str]) -> dict:
    claims = read_claims(token) if token else None
    if claims is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Sesión no válida o caducada",
                            headers={"WWW-Authenticate": "Bearer"})
    with get_conn() as c:
        row = c.execute("SELECT id, email, name, token_version FROM users WHERE id=?", (claims[0],)).fetchone()
    if row is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Usuario no encontrado")
    if row["token_version"] != claims[1]:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "La sesión se cerró porque cambió la contraseña")
    row = {k: row[k] for k in ("id", "email", "name")}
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
