"""Accelerometer / gyroscope analysis.

Phone IMUs are typically sampled at 50–500 Hz, so only frequencies below half that rate
(Nyquist) can be observed; above it engine vibration aliases.  Vibration is therefore a
complementary source: patterns, stability, anomalies and support for audio estimates.
"""
from __future__ import annotations

import numpy as np
from scipy import signal, stats

from ...core.config import MAX_VIBRATION_SAMPLES


class VibrationError(ValueError):
    pass


AXES = ("ax", "ay", "az", "gx", "gy", "gz")


def to_uniform(samples: list[dict]) -> tuple[np.ndarray, dict[str, np.ndarray], float]:
    """Irregular sensor timestamps (ms) -> uniformly resampled arrays."""
    if len(samples) < 32:
        raise VibrationError("Se necesitan al menos 32 muestras de vibración")
    if len(samples) > MAX_VIBRATION_SAMPLES:
        raise VibrationError(f"Demasiadas muestras (máx. {MAX_VIBRATION_SAMPLES})")
    t = np.array([float(s["t"]) for s in samples]) / 1000.0
    order = np.argsort(t)
    t = t[order]
    t, uniq = np.unique(t, return_index=True)
    dt = np.diff(t)
    if len(dt) == 0 or np.median(dt) <= 0:
        raise VibrationError("Marcas de tiempo no válidas")
    fs = float(1.0 / np.median(dt))
    grid = np.arange(t[0], t[-1], 1 / fs)
    out = {}
    for a in AXES:
        if all(a in s and s[a] is not None for s in samples):
            v = np.array([float(samples[i][a]) for i in order])[uniq]
            out[a] = np.interp(grid, t, v)
    if not {"ax", "ay", "az"} <= out.keys():
        raise VibrationError("Faltan los ejes del acelerómetro (ax, ay, az)")
    return grid - grid[0], out, fs


def _psd(x: np.ndarray, fs: float):
    nper = int(min(len(x), max(64, 2 ** int(np.log2(fs * 2)))))
    f, p = signal.welch(signal.detrend(x), fs=fs, nperseg=nper)
    return f, 10 * np.log10(p + 1e-15)


def _dominant(f, p_db, n=5, fmin=1.0):
    band = f >= fmin
    idx, props = signal.find_peaks(p_db[band], prominence=3)
    order = np.argsort(props["prominences"])[::-1][:n]
    fb = f[band]
    return [{"freq_hz": round(float(fb[idx[j]]), 2), "db": round(float(p_db[band][idx[j]]), 1),
             "prominence_db": round(float(props["prominences"][j]), 1)} for j in order]


def analyze(samples: list[dict], chart_points: int = 600) -> dict:
    t, ch, fs = to_uniform(samples)
    acc = np.sqrt(ch["ax"] ** 2 + ch["ay"] ** 2 + ch["az"] ** 2)
    acc_dyn = acc - np.mean(acc)  # remove gravity
    res: dict = {"sample_rate_hz": round(fs, 1), "nyquist_hz": round(fs / 2, 1),
                 "duration_s": round(float(t[-1]), 2), "samples": len(t), "axes": {}}

    for name, x in ch.items():
        f, p = _psd(x, fs)
        res["axes"][name] = {
            "rms": round(float(np.std(x)), 4),
            "peak": round(float(np.max(np.abs(x - np.mean(x)))), 4),
            "dominant": _dominant(f, p),
        }
    f, p = _psd(acc_dyn, fs)
    res["spectrum"] = [[round(float(a), 2), round(float(b), 1)] for a, b in zip(f, p)]
    res["dominant"] = _dominant(f, p)

    # stability: does the dominant frequency hold across 1 s segments?
    seg = int(fs)
    doms = []
    for i in range(0, len(acc_dyn) - seg + 1, seg // 2):
        fs_, ps_ = _psd(acc_dyn[i:i + seg], fs)
        band = fs_ >= 1
        doms.append(float(fs_[band][np.argmax(ps_[band])]))
    if len(doms) >= 2:
        cv = float(np.std(doms) / (np.mean(doms) + 1e-9))
        res["stability"] = {"segments": len(doms), "dominant_hz_mean": round(float(np.mean(doms)), 2),
                            "dominant_hz_cv": round(cv, 3), "stable": cv < 0.1}
    else:
        res["stability"] = {"segments": len(doms), "stable": None}

    # repetitive pattern: autocorrelation of the dynamic magnitude
    ac = np.correlate(acc_dyn, acc_dyn, "full")[len(acc_dyn) - 1:]
    if ac[0] > 0:
        ac /= ac[0]
        pk, _ = signal.find_peaks(ac[1:int(fs * 2)], height=0.3)
        res["periodicity"] = ({"period_s": round(float((pk[0] + 1) / fs), 4), "strength": round(float(ac[pk[0] + 1]), 3)}
                              if len(pk) else {"period_s": None, "strength": 0.0})

    # anomalies: impulsive spikes (> 6 robust sigmas) and heavy-tailed distribution
    med = np.median(acc_dyn)
    mad = np.median(np.abs(acc_dyn - med)) * 1.4826 + 1e-9
    spikes = np.where(np.abs(acc_dyn - med) > 6 * mad)[0]
    kurt = float(stats.kurtosis(acc_dyn))
    anomalies = []
    if len(spikes):
        anomalies.append({"type": "impulsos", "count": int(len(spikes)),
                          "first_t_s": round(float(t[spikes[0]]), 3),
                          "detail": "Golpes o picos aislados (baches, contacto del soporte o impactos)"})
    if kurt > 6:
        anomalies.append({"type": "distribucion_impulsiva", "kurtosis": round(kurt, 1),
                          "detail": "Vibración dominada por impactos en lugar de oscilación regular"})
    if fs < 100:
        anomalies.append({"type": "frecuencia_de_muestreo_baja", "detail":
                          f"El sensor muestrea a {fs:.0f} Hz: solo se observan vibraciones por debajo de {fs/2:.0f} Hz"})
    res["anomalies"] = anomalies
    res["kurtosis"] = round(kurt, 2)

    step = max(1, len(t) // chart_points)
    res["series"] = {"t": [round(float(v), 3) for v in t[::step]],
                     **{a: [round(float(v), 4) for v in ch[a][::step]] for a in ("ax", "ay", "az")}}
    res["_envelope"] = (t, np.abs(signal.hilbert(acc_dyn)))
    return res


def sync_with_audio(vib_env: tuple[np.ndarray, np.ndarray], audio_env_t: np.ndarray, audio_env: np.ndarray) -> dict:
    """Time offset between audio and vibration from the cross-correlation of their envelopes."""
    tv, ev = vib_env
    if len(tv) < 16 or len(audio_env_t) < 16:
        return {"lag_s": None, "correlation": None}
    fs = 50.0
    grid = np.arange(0, min(tv[-1], audio_env_t[-1]), 1 / fs)
    if len(grid) < 16:
        return {"lag_s": None, "correlation": None}
    a = np.interp(grid, audio_env_t, audio_env)
    v = np.interp(grid, tv, ev)
    a = (a - a.mean()) / (a.std() + 1e-9)
    v = (v - v.mean()) / (v.std() + 1e-9)
    xc = signal.correlate(a, v, "full") / len(grid)
    lags = signal.correlation_lags(len(a), len(v), "full") / fs
    lim = np.abs(lags) <= 2.0
    i = int(np.argmax(xc[lim]))
    return {"lag_s": round(float(lags[lim][i]), 3), "correlation": round(float(xc[lim][i]), 3)}
