"""Paths, limits and settings shared by the backend modules.

Settings come from environment variables; a `backend/.env` file (KEY=value per line) is
loaded first if it exists. Real environment variables take precedence over the file.
"""
import os
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parent.parent.parent


def _load_dotenv(path: Path) -> None:
    if not path.exists():
        return
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        value = value.strip().strip('"').strip("'")
        os.environ.setdefault(key.strip(), value)


if not os.environ.get("RACER_SKIP_DOTENV"):
    _load_dotenv(BACKEND_DIR / ".env")

DATA_DIR = Path(os.environ.get("RACER_DATA", BACKEND_DIR / "data"))
AUDIO_DIR = DATA_DIR / "audio"
OUTBOX_DIR = DATA_DIR / "outbox"

# Upload limits
MAX_AUDIO_BYTES = 25 * 1024 * 1024  # 25 MB (≈ 13 min of 16 kHz mono PCM16)
MAX_AUDIO_SECONDS = 600
MIN_AUDIO_SECONDS = 1.0
MAX_VIBRATION_SAMPLES = 200_000


# Email (SMTP). Without SMTP_HOST, emails are written to OUTBOX_DIR instead of being sent.
class Mail:
    host = os.environ.get("SMTP_HOST", "").strip()
    port = int(os.environ.get("SMTP_PORT", "587") or 587)
    user = os.environ.get("SMTP_USER", "").strip()
    password = os.environ.get("SMTP_PASSWORD", "")
    security = os.environ.get("SMTP_SECURITY", "starttls").strip().lower()  # starttls | ssl | none
    sender = os.environ.get("MAIL_FROM", "").strip() or os.environ.get("SMTP_USER", "").strip()
    sender_name = os.environ.get("MAIL_FROM_NAME", "RACER").strip()
    timeout = float(os.environ.get("SMTP_TIMEOUT", "20") or 20)

    @classmethod
    def enabled(cls) -> bool:
        # a user without password is an unfinished setup: keep using the outbox instead of failing
        return bool(cls.host) and not (cls.user and not cls.password)

    @classmethod
    def mode(cls) -> str:
        return "smtp" if cls.enabled() else "outbox"


AUTH_CODE_TTL_MIN = 15
AUTH_CODE_MAX_ATTEMPTS = 5
AUTH_RESEND_COOLDOWN_S = 60
REQUIRE_EMAIL_VERIFICATION = os.environ.get("REQUIRE_EMAIL_VERIFICATION", "true").lower() != "false"
