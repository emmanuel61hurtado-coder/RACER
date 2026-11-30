"""Analysis of a full recording: sliding-window RPM estimates plus session-level summaries."""
from __future__ import annotations

import threading
import time

import numpy as np
from scipy import signal

from ..audio_analysis import dsp
from ..motorcycle_profiles.engine_model import EngineModel
from ..rpm_estimation.estimators import ALGORITHM_VERSION, analyze_window
from ..vibration_analysis import service as vibration

WINDOW_S = 1.0
HOP_S = 0.5

# Heavy analysis runs in worker threads; at most this many at once so other requests stay responsive.
ANALYSIS_SLOTS = threading.BoundedSemaphore(2)


class Busy(RuntimeError):
    pass


def analyze_recording(raw: np.ndarray, sr_in: int, model: EngineModel | None, calibration: dict | None = None,
                      vibration_samples: list[dict] | None = None) -> dict:
    if not ANALYSIS_SLOTS.acquire(timeout=30):
        raise Busy("El servidor está procesando otros análisis; inténtalo de nuevo en unos segundos")
    try:
        return _analyze(raw, sr_in, model, calibration, vibration_samples)
    finally:
        ANALYSIS_SLOTS.release()


def _analyze(raw, sr_in, model, calibration, vibration_samples):
    t_start = time.perf_counter()
    dsp.validate_duration(raw, sr_in)
    sr = dsp.ANALYSIS_SR
    x = dsp.resample(raw, sr_in, sr)
    duration = len(x) / sr

    vib = None
    vib_peaks, vib_nyq = None, 0.0
    if vibration_samples:
        vib = vibration.analyze(vibration_samples)
        vib_peaks = [p["freq_hz"] for p in vib["dominant"]]
        vib_nyq = vib["nyquist_hz"]

    win, hop = int(WINDOW_S * sr), int(HOP_S * sr)
    windows, proc_ms = [], []
    spec_acc = None
    freqs = None
    for start in range(0, max(1, len(x) - win + 1), hop):
        seg = x[start:start + win]
        if len(seg) < win:
            break
        r = analyze_window(seg, sr, model, calibration, vib_peaks, vib_nyq)
        e = r["estimate"]
        proc_ms.append(e["processing_ms"])
        lin = 10 ** (r["_spec"] / 10)
        spec_acc = lin if spec_acc is None else spec_acc + lin
        freqs = r["_freqs"]
        windows.append({"t_s": round(start / sr, 2), "rpm": e["rpm"], "freq_hz": e["freq_hz"], "method": e["method"],
                        "confidence": e["confidence"], "quality": r["quality"]["score"], "status": e["status"],
                        "reasons": e["reasons"], "harmonics": r.get("harmonics", []), "issues": r["quality"]["issues"]})

    mean_db = 10 * np.log10(spec_acc / max(1, len(windows)) + 1e-20)
    white = dsp.whiten(mean_db, freqs)

    f_s, t_s, s_db = dsp.stft_db(dsp.highpass(x, sr), sr)
    s_clean, noise_floor = dsp.denoise_spectrogram(s_db)
    spectrogram = _compact_spectrogram(f_s, t_s, s_clean, fmax=2000, max_frames=160, max_bins=128)

    valid = [w for w in windows if w["status"] == "valid"]
    usable = [w for w in windows if w["status"] in ("valid", "uncertain")]
    summary = _summarize(windows, valid, usable)

    harmonic_ref = _median_harmonics(usable)
    anomalies = _anomalies(x, sr, windows, model)

    out = {
        "algorithm_version": ALGORITHM_VERSION,
        "duration_s": round(duration, 2),
        "sample_rate_in": sr_in,
        "analysis_sample_rate": sr,
        "model": model.describe() if model else None,
        "summary": summary,
        "quality": {
            "mean_score": round(float(np.mean([w["quality"] for w in windows])), 3) if windows else 0.0,
            "issues": sorted({i for w in windows for i in w["issues"]}),
        },
        "spectrum": dsp.downsample_curve(freqs, mean_db, 4000, 512),
        "peaks": dsp.find_peaks(freqs, mean_db, white, n=15),
        "centroid_hz": round(dsp.spectral_centroid(freqs, mean_db), 1),
        "harmonic_profile": harmonic_ref,
        "noise_floor": dsp.downsample_curve(f_s, noise_floor, 2000, 128),
        "spectrogram": spectrogram,
        "windows": windows,
        "anomalies": anomalies,
        "latency": {"window_ms_mean": round(float(np.mean(proc_ms)), 1) if proc_ms else None,
                    "window_ms_p95": round(float(np.percentile(proc_ms, 95)), 1) if proc_ms else None,
                    "total_ms": round((time.perf_counter() - t_start) * 1000, 1)},
    }
    if vib is not None:
        env_t = np.arange(len(x)) / sr
        env = np.abs(signal.hilbert(x))
        dec = max(1, sr // 200)
        vib_env = vib.pop("_envelope")
        vib["sync"] = vibration.sync_with_audio(vib_env, env_t[::dec], env[::dec])
        out["vibration"] = vib
    return out


def _summarize(windows, valid, usable) -> dict:
    n = len(windows)
    s = {
        "windows": n,
        "valid_windows": len(valid),
        "uncertain_windows": len([w for w in windows if w["status"] == "uncertain"]),
        "conflict_windows": len([w for w in windows if w["status"] == "conflict"]),
        "unavailable_windows": len([w for w in windows if w["status"] == "unavailable"]),
        "valid_rate": round(len(valid) / n, 3) if n else 0.0,
        "rpm": None, "rpm_iqr": None, "rpm_min": None, "rpm_max": None, "freq_hz": None,
        "status": "unavailable", "confidence": None, "method": None,
    }
    pool = valid if len(valid) >= 2 else usable
    if pool:
        r = np.array([w["rpm"] for w in pool])
        q1, med, q3 = np.percentile(r, [25, 50, 75])
        spread = (q3 - q1) / med if med else 1
        s.update(rpm=round(float(med)), rpm_iqr=[round(float(q1)), round(float(q3))],
                 rpm_min=round(float(r.min())), rpm_max=round(float(r.max())),
                 freq_hz=round(float(np.median([w["freq_hz"] for w in pool])), 2),
                 confidence=round(float(np.median([w["confidence"] for w in pool])), 3),
                 method=max({w["method"] for w in pool}, key=lambda m: sum(w["method"] == m for w in pool)))
        if len(valid) >= 2 and s["valid_rate"] >= 0.5 and spread < 0.05:
            s["status"] = "valid"
        else:
            s["status"] = "uncertain"
        s["stable"] = bool(spread < 0.05)
        s["note"] = ("RPM variable durante la grabación" if spread >= 0.05 else "RPM estables durante la grabación")
    return s


def _median_harmonics(usable) -> list[dict]:
    rows: dict[int, list[float]] = {}
    for w in usable:
        for h in w["harmonics"]:
            rows.setdefault(h["h"], []).append(h["rel_db"])
    return [{"h": h, "rel_db": round(float(np.median(v)), 1), "n": len(v)} for h, v in sorted(rows.items())]


def _anomalies(x, sr, windows, _model) -> list[dict]:
    out = []
    clip_ws = [w["t_s"] for w in windows if any("Saturación" in i for i in w["issues"])]
    if clip_ws:
        out.append({"type": "saturacion", "severity": "alta", "times_s": clip_ws[:20],
                    "detail": "El micrófono se saturó: esas ventanas no son fiables"})
    # dropouts: sudden level drop > 20 dB between consecutive 100 ms blocks
    blk = sr // 10
    lv = [20 * np.log10(np.sqrt(np.mean(x[i:i + blk] ** 2)) + 1e-9) for i in range(0, len(x) - blk, blk)]
    drops = [round(i * 0.1, 1) for i in range(1, len(lv)) if lv[i - 1] - lv[i] > 20]
    if drops:
        out.append({"type": "caida_de_nivel", "severity": "media", "times_s": drops[:20],
                    "detail": "Caídas bruscas del nivel (micrófono tapado, corte o apagado)"})
    # rpm jumps between consecutive usable windows
    seq = [w for w in windows if w["rpm"]]
    jumps = [seq[i]["t_s"] for i in range(1, len(seq))
             if abs(seq[i]["rpm"] - seq[i - 1]["rpm"]) / seq[i - 1]["rpm"] > 0.15 and seq[i]["t_s"] - seq[i - 1]["t_s"] <= 0.6]
    if jumps:
        out.append({"type": "saltos_de_estimacion", "severity": "media", "times_s": jumps[:20],
                    "detail": "Cambios bruscos de RPM entre ventanas: posible acelerón o error de interpretación"})
    conflicts = sum(1 for w in windows if w["status"] == "conflict")
    if windows and conflicts / len(windows) > 0.3:
        out.append({"type": "ambiguedad", "severity": "media",
                    "detail": f"{conflicts} de {len(windows)} ventanas con métodos en desacuerdo"})
    return out


def _compact_spectrogram(f, t, s, fmax, max_frames, max_bins) -> dict:
    band = f <= fmax
    f, s = f[band], s[band]
    # frequency pooling (max) and time pooling (mean)
    fb = np.linspace(0, len(f), min(max_bins, len(f)) + 1).astype(int)
    s = np.stack([s[a:b].max(axis=0) for a, b in zip(fb[:-1], fb[1:])])
    fc = np.array([f[a] for a in fb[:-1]])
    tb = np.linspace(0, s.shape[1], min(max_frames, s.shape[1]) + 1).astype(int)
    s = np.stack([s[:, a:b].mean(axis=1) for a, b in zip(tb[:-1], tb[1:])], axis=1)
    tc = np.array([t[a] for a in tb[:-1]])
    top = float(np.percentile(s, 99.5)) or 1.0
    q = np.clip(s / top * 255, 0, 255).astype(np.uint8)
    return {"freqs": [round(float(v), 1) for v in fc], "times": [round(float(v), 2) for v in tc],
            "db_max": round(top, 1), "values": q.T.tolist()}
