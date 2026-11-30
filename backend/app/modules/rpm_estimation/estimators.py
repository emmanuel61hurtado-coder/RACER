"""RPM estimation methods and their fusion.

Each method works on one analysis window (≈1 s) and returns a candidate RPM with its
own salience.  The fusion step never averages disagreeing methods: if they do not agree
the window is reported as 'conflict' (no RPM), and a poor-quality window is reported as
'unavailable'.  Confidence is a heuristic score until a validation run with reference
RPM exists; then a calibrated value (empirical accuracy per confidence bin) is attached.
"""
from __future__ import annotations

import time
from dataclasses import asdict, dataclass, field

import numpy as np
from scipy import signal

from ..audio_analysis import dsp
from ..motorcycle_profiles.engine_model import EngineModel

ALGORITHM_VERSION = "esi-1.0"
AGREE_TOL = 0.03  # 3 % between methods counts as agreement
MAX_HARMONICS = 24


@dataclass
class MethodResult:
    method: str
    rpm: float | None
    freq_hz: float | None
    salience: float  # method-specific strength, normalized to ~0..1
    detail: dict = field(default_factory=dict)


@dataclass
class Estimate:
    rpm: float | None
    freq_hz: float | None  # identified acoustic base frequency
    firing_hz: float | None
    method: str
    confidence: float
    calibrated_confidence: float | None
    quality: float
    status: str  # valid | uncertain | conflict | unavailable
    reasons: list[str]
    methods: list[dict]
    timestamp: float
    processing_ms: float

    def as_dict(self) -> dict:
        d = asdict(self)
        for k in ("rpm", "freq_hz", "firing_hz"):
            if d[k] is not None:
                d[k] = round(d[k], 2 if k != "rpm" else 0)
        d["confidence"] = round(d["confidence"], 3)
        return d


# ------------------------------------------------------------------ methods
def harmonic_sum(freqs, white, model: EngineModel) -> MethodResult:
    """Order-based harmonic sum with a between-harmonics penalty (rejects octave errors)."""
    lo, hi = model.rpm_range()
    grid = np.exp(np.arange(np.log(lo), np.log(hi), 0.002))  # 0.2 % steps
    fmax = freqs[-1] * 0.95
    scores = np.zeros(len(grid))
    for k, rpm in enumerate(grid):
        f0 = model.base_hz(rpm)
        h = np.arange(1, MAX_HARMONICS + 1)
        on_f = f0 * h
        on_f = on_f[on_f < min(fmax, 4000)]
        if len(on_f) < 3:
            scores[k] = -np.inf
            continue
        off_f = on_f - f0 / 2
        on = np.interp(on_f, freqs, white)
        off = np.interp(off_f, freqs, white)
        scores[k] = np.mean(on) - np.mean(off)
    best = int(np.argmax(scores))
    s_best = float(scores[best])
    # runner-up outside ±5 %: measures how unambiguous the winner is
    mask = np.abs(np.log(grid / grid[best])) > 0.05
    s_second = float(np.max(scores[mask])) if mask.any() else 0.0
    # refine with parabolic interpolation on the score curve
    rpm = float(grid[best])
    if 0 < best < len(grid) - 1 and np.isfinite(scores[best - 1]) and np.isfinite(scores[best + 1]):
        a, b, c = scores[best - 1], scores[best], scores[best + 1]
        den = a - 2 * b + c
        if den != 0:
            rpm = float(np.exp(np.log(grid[best]) + 0.5 * (a - c) / den * 0.002))
    salience = float(np.clip(s_best / 12.0, 0, 1))  # 12 dB mean harmonic contrast -> 1
    ambiguity = float(np.clip(s_second / s_best, 0, 1)) if s_best > 0 else 1.0
    return MethodResult("harmonic_sum", rpm if s_best > 0 else None, model.base_hz(rpm), salience,
                        {"contrast_db": round(s_best, 2), "ambiguity": round(ambiguity, 3)})


def spectral_peak(freqs, white, model: EngineModel) -> MethodResult:
    """Most prominent peak inside the band where the base frequency can be."""
    lo, hi = model.rpm_range()
    band = (freqs >= model.base_hz(lo)) & (freqs <= model.base_hz(hi))
    if band.sum() < 3:
        return MethodResult("spectral_peak", None, None, 0.0)
    i = int(np.argmax(np.where(band, white, -1)))
    f = float(freqs[i])
    return MethodResult("spectral_peak", model.rpm_from_base_hz(f), f, float(np.clip(white[i] / 25.0, 0, 1)),
                        {"peak_db_above_floor": round(float(white[i]), 1)})


def autocorrelation(x, sr, model: EngineModel) -> MethodResult:
    """Period of the waveform from its normalized autocorrelation."""
    lo, hi = model.rpm_range()
    fmin, fmax = model.base_hz(lo), model.base_hz(hi)
    if fmax <= fmin:
        return MethodResult("autocorrelation", None, None, 0.0)
    sos = signal.butter(4, [max(15, fmin * 0.7), min(sr / 2 - 1, fmax * 6)], btype="band", fs=sr, output="sos")
    y = signal.sosfiltfilt(sos, x)
    n = len(y)
    spec = np.fft.rfft(y, 2 * n)
    ac = np.fft.irfft(np.abs(spec) ** 2)[:n]
    if ac[0] <= 0:
        return MethodResult("autocorrelation", None, None, 0.0)
    ac /= ac[0]
    lag_min, lag_max = int(sr / fmax), min(n - 2, int(sr / fmin))
    if lag_max <= lag_min + 2:
        return MethodResult("autocorrelation", None, None, 0.0)
    seg = ac[lag_min:lag_max]
    j = int(np.argmax(seg))
    # prefer the shortest lag with a comparable peak (avoids picking 2× the period)
    peaks, _ = signal.find_peaks(seg, height=0.85 * seg[j])
    if len(peaks):
        j = int(peaks[0])
    lag = lag_min + j
    if 0 < lag < n - 1:
        a, b, c = ac[lag - 1], ac[lag], ac[lag + 1]
        den = a - 2 * b + c
        lag_f = lag + (0.5 * (a - c) / den if den != 0 else 0)
    else:
        lag_f = float(lag)
    f = sr / lag_f
    return MethodResult("autocorrelation", model.rpm_from_base_hz(f), f, float(np.clip(ac[lag], 0, 1)),
                        {"acf_peak": round(float(ac[lag]), 3)})


def vibration_check(vib_peaks_hz: list[float], vib_nyquist: float, model: EngineModel, rpm_ref: float | None) -> MethodResult:
    """Vibration is NOT a direct RPM measurement: it can only support (or not) an audio estimate
    when one of its peaks matches the crank (1×) or firing order of that estimate."""
    if rpm_ref is None or not vib_peaks_hz:
        return MethodResult("vibration_support", None, None, 0.0, {"reason": "sin datos"})
    expected = {"crank_1x": rpm_ref / 60, "firing": model.firing_hz(rpm_ref), "base": model.base_hz(rpm_ref)}
    visible = {k: v for k, v in expected.items() if v < vib_nyquist * 0.9}
    if not visible:
        return MethodResult("vibration_support", None, None, 0.0,
                            {"reason": f"la frecuencia esperada supera el límite del sensor ({vib_nyquist:.0f} Hz)"})
    for name, f in visible.items():
        for p in vib_peaks_hz:
            if abs(p - f) / f < 0.04:
                order = {"crank_1x": 1.0, "firing": model.events_per_rev, "base": model.base_order}[name]
                return MethodResult("vibration_support", p * 60 / order, p, 0.6, {"matched_order": name})
    return MethodResult("vibration_support", None, None, 0.0, {"reason": "ningún pico coincide"})


# ------------------------------------------------------------------ fusion
def _agree(a: float | None, b: float | None, tol=AGREE_TOL) -> bool:
    return a is not None and b is not None and abs(a - b) / b <= tol


def _octave_related(a: float, b: float) -> bool:
    r = a / b
    return any(abs(r - k) / k < 0.04 for k in (0.5, 2.0, 1 / 3, 3.0, 0.25, 4.0))


def fuse(results: list[MethodResult], quality: float, model: EngineModel, calibration: dict | None = None,
         t0: float | None = None) -> Estimate:
    reasons: list[str] = []
    primary = next(r for r in results if r.method == "harmonic_sum")
    others = [r for r in results if r.method != "harmonic_sum" and r.rpm is not None]
    audio_others = [r for r in others if r.method != "vibration_support"]
    agreeing = [r for r in others if _agree(r.rpm, primary.rpm)]
    disagreeing = [r for r in audio_others if not _agree(r.rpm, primary.rpm)]

    status = "valid"
    rpm = primary.rpm
    ambiguity = primary.detail.get("ambiguity", 1.0)
    agreement = len(agreeing) / max(1, len(audio_others) + (1 if any(r.method == "vibration_support" for r in others) else 0))

    conf = quality * (0.35 + 0.65 * primary.salience) * (1 - 0.6 * ambiguity) * (0.4 + 0.6 * agreement)
    conf = float(np.clip(conf, 0, 1))

    if quality < 0.25:
        status, rpm = "unavailable", None
        reasons.append("Calidad de audio insuficiente")
    elif primary.rpm is None or primary.salience < 0.12:
        status, rpm = "unavailable", None
        reasons.append("No se identifica una estructura armónica compatible con el motor configurado")
    elif disagreeing and not agreeing:
        status, rpm = "conflict", None
        octave = [r.method for r in disagreeing if _octave_related(r.rpm, primary.rpm)]
        reasons.append("Los métodos no coinciden" + (" (posible error de octava/orden: " + ", ".join(octave) + ")" if octave else ""))
    elif ambiguity > 0.85:
        status, rpm = "conflict", None
        reasons.append("Hay otra interpretación de RPM casi igual de probable")
    elif conf < 0.35:
        status = "uncertain"
        reasons.append("Confianza baja")
    elif conf < 0.6 or not agreeing:
        status = "uncertain"
        if not agreeing:
            reasons.append("Solo un método respalda el valor")

    if rpm is not None:
        lo, hi = model.rpm_range()
        if not lo <= rpm <= hi:
            status, rpm = "unavailable", None
            reasons.append("El valor queda fuera del rango del motor")

    cal = calibrated(conf, calibration)
    return Estimate(
        rpm=rpm,
        freq_hz=primary.freq_hz if rpm is not None else None,
        firing_hz=model.firing_hz(rpm) if rpm is not None else None,
        method="harmonic_sum+" + "+".join(r.method for r in agreeing) if agreeing else "harmonic_sum",
        confidence=conf if status in ("valid", "uncertain") else min(conf, 0.2),
        calibrated_confidence=cal,
        quality=quality,
        status=status,
        reasons=reasons,
        methods=[{"method": r.method, "rpm": None if r.rpm is None else round(r.rpm),
                  "freq_hz": None if r.freq_hz is None else round(r.freq_hz, 2),
                  "salience": round(r.salience, 3), **r.detail} for r in results],
        timestamp=time.time(),
        processing_ms=(time.perf_counter() - t0) * 1000 if t0 else 0.0,
    )


def calibrated(conf: float, calibration: dict | None) -> float | None:
    """Empirical accuracy (|error| ≤ 5 %) of past estimates with similar confidence."""
    if not calibration:
        return None
    for b in calibration.get("bins", []):
        if b["lo"] <= conf < b["hi"] or (conf == 1.0 and b["hi"] == 1.0):
            return b["accuracy"] if b["n"] >= 10 else None
    return None


# ------------------------------------------------------------------ window pipeline
def analyze_window(raw: np.ndarray, sr: int, model: EngineModel | None, calibration: dict | None = None,
                   vib_peaks_hz: list[float] | None = None, vib_nyquist: float = 0.0) -> dict:
    """Full analysis of one window: spectrum, quality, peaks and (if a profile exists) RPM."""
    t0 = time.perf_counter()
    x = dsp.highpass(raw, sr)
    freqs, spec_db = dsp.spectrum(x, sr)
    white = dsp.whiten(spec_db, freqs)
    q = dsp.assess_quality(raw, spec_db, freqs)
    out = {
        "quality": q.as_dict(),
        "peaks": dsp.find_peaks(freqs, spec_db, white),
        "centroid_hz": round(dsp.spectral_centroid(freqs, spec_db), 1),
    }
    if model is None:
        out["estimate"] = Estimate(None, None, None, "none", 0.0, None, q.score, "unavailable",
                                   ["Configura el perfil técnico del motor para interpretar la señal"], [],
                                   time.time(), (time.perf_counter() - t0) * 1000).as_dict()
        out["_freqs"], out["_spec"], out["_white"] = freqs, spec_db, white
        return out
    results = [harmonic_sum(freqs, white, model), spectral_peak(freqs, white, model), autocorrelation(x, sr, model)]
    if vib_peaks_hz is not None:
        results.append(vibration_check(vib_peaks_hz, vib_nyquist, model, results[0].rpm))
    est = fuse(results, q.score, model, calibration, t0)
    out["estimate"] = est.as_dict()
    out["harmonics"] = harmonic_profile(freqs, spec_db, est.freq_hz) if est.freq_hz else []
    out["_freqs"], out["_spec"], out["_white"] = freqs, spec_db, white
    return out


def harmonic_profile(freqs, spec_db, f0: float, n: int = 12) -> list[dict]:
    """Level of each harmonic of the identified base frequency, relative to the strongest."""
    hs = [h for h in range(1, n + 1) if f0 * h < min(freqs[-1], 4000)]
    if not hs:
        return []
    levels = [float(np.max(spec_db[(freqs > f0 * h * 0.98) & (freqs < f0 * h * 1.02)] if
                        ((freqs > f0 * h * 0.98) & (freqs < f0 * h * 1.02)).any() else [-120])) for h in hs]
    top = max(levels)
    return [{"h": h, "freq_hz": round(f0 * h, 2), "rel_db": round(l - top, 1)} for h, l in zip(hs, levels)]
