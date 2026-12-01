"""Asistente para configurar el envío de correos con Gmail.

Uso (desde la carpeta backend):  .venv\\Scripts\\python configurar_correo.py

Pide tu dirección y la contraseña de aplicación (oculta mientras escribes), las guarda en
backend/.env (ignorado por git), prueba la conexión y, si quieres, envía un correo de prueba.
"""
from __future__ import annotations

import getpass
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent


def update_env(path: Path, values: dict[str, str]) -> None:
    """Replaces the given KEY=value lines (appending missing ones) and keeps everything else."""
    lines = path.read_text(encoding="utf-8").splitlines() if path.exists() else []
    pending = dict(values)
    out = []
    for line in lines:
        key = line.split("=", 1)[0].strip()
        if not line.lstrip().startswith("#") and "=" in line and key in values:
            if key in pending:
                out.append(f"{key}={pending.pop(key)}")
            continue  # drop duplicated keys
        out.append(line)
    out += [f"{k}={v}" for k, v in pending.items()]
    path.write_text("\n".join(out) + "\n", encoding="utf-8")


def read_env(path: Path, key: str) -> str:
    if path.exists():
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.startswith(f"{key}="):
                return line.split("=", 1)[1].strip()
    return ""


APP_PASSWORD_SHAPE = re.compile(r"^[a-z]{4}( ?[a-z]{4}){3}$")


def normalize_address(text: str, default: str = "") -> tuple[str | None, str]:
    """Returns (address, problem). A name without @ is completed with @gmail.com."""
    text = text.strip().lower() or default
    if not text:
        return None, "Escribe tu dirección de Gmail."
    if "@" not in text:
        if APP_PASSWORD_SHAPE.match(text):
            return None, ("Eso parece una contraseña de aplicación, no una dirección. "
                          "Escribe tu correo, por ejemplo nombre@gmail.com.")
        text += "@gmail.com"
    user, _, domain = text.partition("@")
    if not user or "." not in domain or " " in text:
        return None, "Esa dirección no es válida."
    return text, ""


def ask_address(current: str) -> str | None:
    prompt = f"Tu dirección de Gmail [Enter = {current}]: " if current else "Tu dirección de Gmail: "
    for _ in range(3):
        typed = input(prompt)
        address, problem = normalize_address(typed, current)
        if address:
            if "@" not in typed.strip() and typed.strip():
                print(f"Usaré {address}")
            return address
        print(problem)
    return None


def ask_password() -> str | None:
    for _ in range(3):
        password = getpass.getpass("Contraseña de aplicación (no se ve al escribir o pegar): ").replace(" ", "").strip()
        if not password:
            print("No se recibió nada. Pega la contraseña de 16 letras y pulsa Enter.")
            continue
        if len(password) != 16:
            print(f"Las contraseñas de aplicación de Google tienen 16 letras y esta tiene {len(password)}.")
            if input("¿Guardarla igualmente? (s/n): ").strip().lower() != "s":
                continue
        return password
    return None


def main() -> int:
    print("\n=== RACER · Configurar correo con Gmail ===\n")
    print("Necesitas una contraseña de aplicación: https://myaccount.google.com/apppasswords\n")
    env = HERE / ".env"
    email = ask_address(read_env(env, "SMTP_USER"))
    if not email:
        print("No se pudo leer una dirección válida. Vuelve a ejecutar el asistente.")
        return 1
    password = ask_password()
    if not password:
        print("No se guardó ninguna contraseña. Vuelve a ejecutar el asistente.")
        return 1

    if not env.exists() and (HERE / ".env.example").exists():
        env.write_text((HERE / ".env.example").read_text(encoding="utf-8"), encoding="utf-8")
    update_env(env, {
        "SMTP_HOST": "smtp.gmail.com", "SMTP_PORT": "587", "SMTP_SECURITY": "starttls",
        "SMTP_USER": email, "SMTP_PASSWORD": password, "MAIL_FROM": email,
    })
    print(f"\nGuardado en {env}")

    sys.path.insert(0, str(HERE))
    from app.core import mailer  # imported now so it reads the file just written

    print("Probando la conexión con Gmail…")
    status = mailer.check_connection()
    if not status["ok"]:
        print("\nNO se pudo conectar:", status["detail"])
        print("Revisa que la verificación en dos pasos esté activada y que la contraseña sea la de aplicación.")
        return 1
    print("Conexión correcta.")

    if input(f"\n¿Enviar un correo de prueba a {email}? (s/n): ").strip().lower() == "s":
        try:
            mailer.send(email, "Prueba de RACER", "El envío de correos de RACER funciona.",
                        "<p>El envío de correos de <b>RACER</b> funciona.</p>")
            print("Enviado. Revisa tu bandeja de entrada y la carpeta de spam.")
        except mailer.MailError as e:
            print(e)
            return 1

    print("\nÚltimo paso: reinicia el backend para que use la nueva configuración.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
