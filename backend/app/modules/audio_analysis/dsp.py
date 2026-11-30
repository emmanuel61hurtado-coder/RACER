"""Audio signal processing: decoding, filtering, FFT/STFT, quality and peaks."""
from __future__ import annotations

import io
from dataclasses import dataclass

import numpy as np
from scipy import signal
from scipy.io import wavfile

from ...core.config import MAX_AUDIO_SECONDS, MIN_AUDIO_SECONDS

ANALYSIS_SR = 16000  # engine sound is analyzed up to 8 kHz
HIGHPASS_HZ = 20.0


class AudioError(ValueError):
    pass


# ----------------------------------------------------------------- decoding
def decode_wav(data: bytes) -> tuple[np.ndarray, int]:
    """WAV bytes -> mono float32 in [-1, 1] and sample rate."""
    if len(data) < 44 or data[:4] != b"RIFF" or data[8:12] != b"WAVE":
        raise AudioError("El archivo no es un WAV válido")
    try:
        sr, x = wavfile.read(io.BytesIO(data))
    except Exception as e:  # scipy raises several types for corrupt files
        raise AudioError(f"No se pudo leer el WAV: {e}") from e
    return to_float_mono(x), int(sr)


def decode_pcm16(data: bytes) -> np.ndarray:
    n = len(data) // 2
    return np.frombuffer(data[: n * 2], dtype="<i2").astype(np.float32) / 32768.0


def to_float_mono(x: np.ndarray) -> np.ndarray:
    if x.dtype == np.int16:
        y = x.astype(np.float32) / 32768.0
    elif x.dtype == np.int32:
        y = x.astype(np.float32) / 2147483648.0
    elif x.dtype == np.uint8:
        y = (x.astype(np.float32) - 128.0) / 128.0
    else:
        y = x.astype(np.float32)
    if y.ndim == 2:
        y = y.mean(axis=1)
    return y


def validate_duration(x: np.ndarray, sr: int) -> None:
    if not 8000 <= sr <= 96000:
        raise AudioError(f"Frecuencia de muestreo no admitida: {sr} Hz (8–96 kHz)")
    dur = len(x) / sr
    if dur < MIN_AUDIO_SECONDS:
        raise AudioError(f"Grabación demasiado corta ({dur:.1f} s, mínimo {MIN_AUDIO_SECONDS:.0f} s)")
    if dur > MAX_AUDIO_SECONDS:
        raise AudioError(f"Grabación demasiado larga ({dur:.0f} s, máximo {MAX_AUDIO_SECONDS} s)")


def resample(x: np.ndarray, sr: int, target: int = ANALYSIS_SR) -> np.ndarray:
    if sr == target:
        return x
    g = np.gcd(sr, target)
    return signal.resample_poly(x, target // g, sr // g).astype(np.float32)


def write_wav(x: np.ndarray, sr: int) -> bytes:
    buf = io.BytesIO()
    wavfile.write(buf, sr, (np.clip(x, -1, 1) * 32767).astype(np.int16))
    return buf.getvalue()


# ----------------------------------------------------------------- filtering
_HP_CACHE: dict[int, np.ndarray] = {}


def highpass(x: np.ndarray, sr: int, cutoff: float = HIGHPASS_HZ) -> np.ndarray:
    """Removes DC, handling noise and wind rumble below the lowest firing frequency."""
    sos = _HP_CACHE.get(sr)
    if sos is None:
        sos = signal.butter(4, cutoff, btype="highpass", fs=sr, output="sos")
        _HP_CACHE[sr] = sos
    return signal.sosfiltfilt(sos, x - np.mean(x)).astype(np.float32) if len(x) > 30 else x


# ----------------------------------------------------------------- quality
@dataclass
class Quality:
    score: float  # 0..1
    rms_dbfs: float
    peak_dbfs: float
    clipping_ratio: float
    snr_db: float
    flatness: float
    issues: list[str]

    def as_dict(self) -> dict:
        return {
            "score": round(self.score, 3),
            "rms_dbfs": round(self.rms_dbfs, 1),
            "peak_dbfs": round(self.peak_dbfs, 1),
            "clipping_ratio": round(self.clipping_ratio, 5),
            "snr_db": round(self.snr_db, 1),
            "flatness": round(self.flatness, 3),
            "issues": self.issues,
        }


def _db(v: float) -> float:
    return float(20 * np.log10(max(v, 1e-9)))


def assess_quality(raw: np.ndarray, spec_db: np.ndarray, freqs: np.ndarray) -> Quality:
    """raw: unfiltered window. spec_db: magnitude spectrum in dB of the filtered window."""
    issues: list[str] = []
    rms = float(np.sqrt(np.mean(raw ** 2))) if len(raw) else 0.0
    peak = float(np.max(np.abs(raw))) if len(raw) else 0.0
    clip = float(np.mean(np.abs(raw) >= 0.995)) if len(raw) else 0.0
    rms_db, peak_db = _db(rms), _db(peak)

    band = (freqs >= 20) & (freqs <= 4000)
    s = spec_db[band]
    floor = float(np.median(s)) if s.size else -120.0
    top = float(np.percentile(s, 99.5)) if s.size else floor
    snr = top - floor
    lin = 10 ** (s / 10) if s.size else np.ones(1)
    flatness = float(np.exp(np.mean(np.log(lin + 1e-20))) / (np.mean(lin) + 1e-20))

    level_f = float(np.clip((rms_db + 60) / 25, 0, 1))  # -60 dBFS -> 0, -35 dBFS -> 1
    if rms_db < -55:
        issues.append("Señal muy débil: acerca el teléfono al escape o al motor")
    clip_f = float(np.clip(1 - clip * 200, 0, 1))
    if clip > 0.001:
        issues.append("Saturación del micrófono: aleja el teléfono o reduce la exposición al viento")
    snr_f = float(np.clip((snr - 10) / 20, 0, 1))  # 10 dB -> 0, 30 dB -> 1
    if snr < 15:
        issues.append("Poca diferencia entre el sonido del motor y el ruido de fondo")
    tonal_f = float(np.clip((0.5 - flatness) / 0.4, 0, 1))
    if flatness > 0.4:
        issues.append("Espectro similar a ruido (viento, tráfico o micrófono tapado)")

    score = level_f * clip_f * (0.5 * snr_f + 0.5 * tonal_f)
    return Quality(score, rms_db, peak_db, clip, snr, flatness, issues)


# ----------------------------------------------------------------- spectra
def spectrum(x: np.ndarray, sr: int, zero_pad: int = 4) -> tuple[np.ndarray, np.ndarray]:
    """Hann-windowed magnitude spectrum in dBFS with zero padding (interpolated bins)."""
    n = len(x)
    w = signal.windows.hann(n, sym=False)
    nfft = int(2 ** np.ceil(np.log2(n * zero_pad)))
    mag = np.abs(np.fft.rfft(x * w, nfft)) / (np.sum(w) / 2)
    freqs = np.fft.rfftfreq(nfft, 1 / sr)
    return freqs, 20 * np.log10(mag + 1e-12)


def whiten(spec_db: np.ndarray, freqs: np.ndarray, width_hz: float = 60.0) -> np.ndarray:
    """Spectrum relative to its local noise floor (dB above a running median).
    Removes the overall tilt so high harmonics count as much as the low ones."""
    df = freqs[1] - freqs[0]
    k = max(3, int(width_hz / df) | 1)
    # running median on a decimated grid for speed, then interpolated back
    step = max(1, k // 15)
    dec = spec_db[::step]
    kd = max(3, (k // step) | 1)
    floor = signal.medfilt(dec, kd)
    floor = np.interp(np.arange(len(spec_db)), np.arange(0, len(spec_db), step)[: len(floor)], floor)
    return np.maximum(spec_db - floor, 0.0)


def stft_db(x: np.ndarray, sr: int, win_s: float = 0.25, hop_s: float = 0.125):
    nper = int(sr * win_s)
    nover = nper - int(sr * hop_s)
    f, t, z = signal.stft(x, fs=sr, window="hann", nperseg=nper, noverlap=nover, boundary=None, padded=False)
    return f, t, 20 * np.log10(np.abs(z) + 1e-9)


def denoise_spectrogram(s_db: np.ndarray, percentile: float = 15.0) -> tuple[np.ndarray, np.ndarray]:
    """Spectral subtraction with a minimum-statistics noise estimate per frequency."""
    noise = np.percentile(s_db, percentile, axis=1, keepdims=True)
    return np.maximum(s_db - noise, 0.0), noise[:, 0]


def find_peaks(freqs: np.ndarray, spec_db: np.ndarray, white_db: np.ndarray, fmin=20.0, fmax=4000.0, n=12):
    band = np.where((freqs >= fmin) & (freqs <= fmax))[0]
    if band.size < 3:
        return []
    df = freqs[1] - freqs[0]
    idx, props = signal.find_peaks(white_db[band], prominence=6, distance=max(1, int(4 / df)))
    order = np.argsort(props["prominences"])[::-1][:n]
    peaks = []
    for j in order:
        i = band[idx[j]]
        # parabolic interpolation for sub-bin frequency
        if 0 < i < len(spec_db) - 1:
            a, b, c = spec_db[i - 1], spec_db[i], spec_db[i + 1]
            den = a - 2 * b + c
            off = 0.5 * (a - c) / den if den != 0 else 0.0
        else:
            off = 0.0
        peaks.append({
            "freq_hz": round(float(freqs[i] + off * df), 2),
            "db": round(float(spec_db[i]), 1),
            "prominence_db": round(float(props["prominences"][j]), 1),
        })
    return sorted(peaks, key=lambda p: p["freq_hz"])


def spectral_centroid(freqs: np.ndarray, spec_db: np.ndarray, fmax=4000.0) -> float:
    band = (freqs > 20) & (freqs <= fmax)
    p = 10 ** (spec_db[band] / 10)
    return float(np.sum(freqs[band] * p) / (np.sum(p) + 1e-20))


def downsample_curve(freqs: np.ndarray, values: np.ndarray, fmax: float, points: int) -> list[list[float]]:
    """Max-pooled curve for charts (keeps peaks visible)."""
    band = freqs <= fmax
    f, v = freqs[band], values[band]
    if len(f) <= points:
        return [[round(float(a), 2), round(float(b), 1)] for a, b in zip(f, v)]
    edges = np.linspace(0, len(f), points + 1).astype(int)
    out = []
    for a, b in zip(edges[:-1], edges[1:]):
        j = a + int(np.argmax(v[a:b]))
        out.append([round(float(f[j]), 2), round(float(v[j]), 1)])
    return out
