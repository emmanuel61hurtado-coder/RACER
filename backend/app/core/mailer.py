"""Email delivery over SMTP (Gmail, Outlook, Brevo, SendGrid, your own domain…).

Without SMTP_HOST configured, messages are saved as .eml files in data/outbox so the
flows can be tested locally without sending anything.
"""
from __future__ import annotations

import logging
import smtplib
import ssl
import time
from email.message import EmailMessage
from email.utils import formataddr, make_msgid
from html import escape

from .config import OUTBOX_DIR, Mail

log = logging.getLogger("racer.mail")

# Kept in memory for automated tests (only in outbox mode).
SENT: list[EmailMessage] = []


class MailError(RuntimeError):
    pass


def _build(to: str, subject: str, text: str, html: str) -> EmailMessage:
    msg = EmailMessage()
    sender = Mail.sender or "no-reply@racer.local"
    msg["From"] = formataddr((Mail.sender_name, sender))
    msg["To"] = to
    msg["Subject"] = subject
    msg["Message-ID"] = make_msgid(domain=sender.split("@")[-1] if "@" in sender else "racer.local")
    msg.set_content(text)
    msg.add_alternative(html, subtype="html")
    return msg


def send(to: str, subject: str, text: str, html: str) -> str:
    """Sends the message. Returns 'smtp' or 'outbox'. Raises MailError on SMTP failure."""
    msg = _build(to, subject, text, html)
    if not Mail.enabled():
        OUTBOX_DIR.mkdir(parents=True, exist_ok=True)
        path = OUTBOX_DIR / f"{int(time.time() * 1000)}_{to.replace('@', '_at_')}.eml"
        path.write_bytes(bytes(msg))
        SENT.append(msg)
        log.warning("SMTP sin configurar: correo guardado en %s", path)
        return "outbox"
    try:
        ctx = ssl.create_default_context()
        if Mail.security == "ssl":
            server = smtplib.SMTP_SSL(Mail.host, Mail.port, timeout=Mail.timeout, context=ctx)
        else:
            server = smtplib.SMTP(Mail.host, Mail.port, timeout=Mail.timeout)
        with server:
            if Mail.security == "starttls":
                server.starttls(context=ctx)
            if Mail.user:
                server.login(Mail.user, Mail.password)
            server.send_message(msg)
        return "smtp"
    except (smtplib.SMTPException, OSError) as e:
        log.error("Error enviando correo a %s: %s", to, e)
        raise MailError("No se pudo enviar el correo. Revisa la configuración SMTP del servidor.") from e


def check_connection() -> dict:
    """Connects and authenticates without sending anything (for the admin check endpoint)."""
    if not Mail.host:
        return {"mode": "outbox", "ok": True, "detail": f"Sin SMTP: los correos se guardan en {OUTBOX_DIR}"}
    missing = [k for k, v in (("SMTP_USER", Mail.user), ("SMTP_PASSWORD", Mail.password), ("MAIL_FROM", Mail.sender)) if not v]
    if missing:
        return {"mode": "smtp", "ok": False, "detail": "Faltan en backend/.env: " + ", ".join(missing)}
    try:
        ctx = ssl.create_default_context()
        server = (smtplib.SMTP_SSL(Mail.host, Mail.port, timeout=Mail.timeout, context=ctx)
                  if Mail.security == "ssl" else smtplib.SMTP(Mail.host, Mail.port, timeout=Mail.timeout))
        with server:
            if Mail.security == "starttls":
                server.starttls(context=ctx)
            if Mail.user:
                server.login(Mail.user, Mail.password)
        return {"mode": "smtp", "ok": True, "detail": f"Conectado a {Mail.host}:{Mail.port} como {Mail.user or '(sin usuario)'}"}
    except (smtplib.SMTPException, OSError) as e:
        return {"mode": "smtp", "ok": False, "detail": f"{type(e).__name__}: {e}"}


# ------------------------------------------------------------------ templates
def _layout(title: str, body_html: str) -> str:
    return f"""<!doctype html><html lang="es"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"></head>
<body style="margin:0;background:#0A0A0B;font-family:Arial,Helvetica,sans-serif;color:#ffffff">
<table width="100%" cellpadding="0" cellspacing="0" style="background:#0A0A0B"><tr><td align="center" style="padding:24px 12px">
<table width="100%" cellpadding="0" cellspacing="0" style="width:100%;max-width:480px;text-align:left;background:#151517;border:1px solid #2C2C31;border-radius:14px">
<tr><td style="padding:24px 28px 8px">
<span style="background:#E10600;color:#fff;font-weight:900;font-style:italic;padding:2px 8px;border-radius:4px">R</span>
<span style="font-weight:900;font-style:italic;font-size:20px;letter-spacing:1px;margin-left:6px">RACER</span></td></tr>
<tr><td style="padding:8px 28px 0"><h1 style="font-size:20px;font-style:italic;text-transform:uppercase;margin:12px 0;border-left:4px solid #E10600;padding-left:10px">{escape(title)}</h1></td></tr>
<tr><td style="padding:0 28px 24px;font-size:14px;line-height:1.5;color:#dddddd">{body_html}</td></tr>
</table>
<p style="color:#9A9AA2;font-size:11px;margin-top:16px">Si no solicitaste este correo, puedes ignorarlo.</p>
</td></tr></table></body></html>"""


def _code_block(code: str) -> str:
    return (f'<div style="margin:18px 0;padding:16px;background:#0A0A0B;border:1px solid #E10600;border-radius:10px;'
            f'text-align:center;font-size:32px;font-weight:900;letter-spacing:10px;color:#ffffff">{code}</div>')


def verification_email(name: str, code: str, minutes: int) -> tuple[str, str, str]:
    subject = f"{code} es tu código de verificación de RACER"
    text = (f"Hola {name},\n\nTu código para verificar tu correo en RACER es: {code}\n"
            f"Caduca en {minutes} minutos.\n\nSi no creaste una cuenta, ignora este mensaje.")
    html = _layout("Verifica tu correo", f"<p>Hola {escape(name)},</p><p>Introduce este código en la app para activar tu cuenta:</p>"
                   f"{_code_block(code)}<p>Caduca en {minutes} minutos.</p>")
    return subject, text, html


def reset_email(name: str, code: str, minutes: int) -> tuple[str, str, str]:
    subject = f"{code} es tu código para cambiar la contraseña de RACER"
    text = (f"Hola {name},\n\nTu código para crear una contraseña nueva en RACER es: {code}\n"
            f"Caduca en {minutes} minutos.\n\nSi no lo pediste, ignora este mensaje: tu contraseña no cambia.")
    html = _layout("Cambiar contraseña", f"<p>Hola {escape(name)},</p><p>Usa este código en la app para elegir una contraseña nueva:</p>"
                   f"{_code_block(code)}<p>Caduca en {minutes} minutos. Si no lo pediste, ignora este mensaje: tu contraseña no cambia.</p>")
    return subject, text, html


def password_changed_email(name: str) -> tuple[str, str, str]:
    subject = "Tu contraseña de RACER ha cambiado"
    text = f"Hola {name},\n\nLa contraseña de tu cuenta RACER se acaba de cambiar. Si no fuiste tú, recupérala de inmediato."
    html = _layout("Contraseña cambiada", f"<p>Hola {escape(name)},</p><p>La contraseña de tu cuenta se acaba de cambiar.</p>"
                   "<p>Si no fuiste tú, usa <b>¿Olvidaste tu contraseña?</b> en la app de inmediato.</p>")
    return subject, text, html
