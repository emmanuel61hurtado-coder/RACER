"""Paths and limits shared by the backend modules."""
import os
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parent.parent.parent
DATA_DIR = Path(os.environ.get("RACER_DATA", BACKEND_DIR / "data"))
AUDIO_DIR = DATA_DIR / "audio"

# Upload limits
MAX_AUDIO_BYTES = 25 * 1024 * 1024  # 25 MB (≈ 13 min of 16 kHz mono PCM16)
MAX_AUDIO_SECONDS = 600
MIN_AUDIO_SECONDS = 1.0
MAX_VIBRATION_SAMPLES = 200_000
