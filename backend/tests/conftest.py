import os
import tempfile

# Tests never read backend/.env and never talk to a real SMTP server: emails go to the outbox.
os.environ["RACER_SKIP_DOTENV"] = "1"
for k in ("SMTP_HOST", "SMTP_USER", "SMTP_PASSWORD", "REQUIRE_EMAIL_VERIFICATION"):
    os.environ.pop(k, None)
_tmp = tempfile.mkdtemp()
os.environ.setdefault("RACER_DB", os.path.join(_tmp, "test.db"))
os.environ.setdefault("RACER_DATA", _tmp)
