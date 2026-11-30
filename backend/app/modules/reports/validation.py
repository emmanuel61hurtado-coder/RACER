"""Accuracy validation against independent reference RPM (e.g. an optical/inductive tachometer).

Only real recordings with a reference value count.  No accuracy figure is produced until
there is data, and every metric reports its sample size.
"""
from __future__ import annotations

from collections import defaultdict

import numpy as np

MIN_SESSIONS = 3
BINS = [(0.0, 0.2), (0.2, 0.35), (0.35, 0.5), (0.5, 0.6), (0.6, 0.75), (0.75, 0.9), (0.9, 1.0)]


def _metrics(pairs: list[tuple[float, float]], windows_total: int, windows_valid: int, lat: list[float]) -> dict:
    if not pairs:
        return {"n": 0, "valid_rate": round(windows_valid / windows_total, 3) if windows_total else None}
    est = np.array([p[0] for p in pairs])
    ref = np.array([p[1] for p in pairs])
    err = est - ref
    pct = np.abs(err) / ref * 100
    out = {
        "n": len(pairs),
        "mae_rpm": round(float(np.mean(np.abs(err))), 1),
        "rmse_rpm": round(float(np.sqrt(np.mean(err ** 2))), 1),
        "mape_pct": round(float(np.mean(pct)), 2),
        "median_pct": round(float(np.median(pct)), 2),
        "p90_pct": round(float(np.percentile(pct, 90)), 2),
        "within_2pct": round(float(np.mean(pct <= 2)), 3),
        "within_5pct": round(float(np.mean(pct <= 5)), 3),
        "bias_rpm": round(float(np.mean(err)), 1),
        "valid_rate": round(windows_valid / windows_total, 3) if windows_total else None,
        "latency_ms_mean": round(float(np.mean(lat)), 1) if lat else None,
    }
    if len(err) >= 5:
        # bootstrap 95 % interval of the MAE: honest uncertainty with small datasets
        rng = np.random.default_rng(0)
        boots = [np.mean(np.abs(rng.choice(err, len(err)))) for _ in range(1000)]
        out["mae_ci95_rpm"] = [round(float(np.percentile(boots, 2.5)), 1), round(float(np.percentile(boots, 97.5)), 1)]
        out["error_interval95_rpm"] = [round(float(np.percentile(err, 2.5)), 1), round(float(np.percentile(err, 97.5)), 1)]
    return out


def _group_key(s: dict, by: str) -> str:
    p = s["profile"] or {}
    if by == "architecture":
        return f"{p.get('cylinders', '?')} cil. · {p.get('architecture', '?')} · {p.get('strokes', '?')}T"
    if by == "exhaust":
        return p.get("exhaust") or "sin especificar"
    if by == "condition":
        return s.get("condition") or "sin especificar"
    if by == "phone":
        return s.get("phone_model") or "sin especificar"
    if by == "displacement":
        d = s.get("displacement")
        if not d:
            return "sin especificar"
        return "<300 cc" if d < 300 else "300–700 cc" if d < 700 else "700–1000 cc" if d < 1000 else ">1000 cc"
    return "todo"


def run(sessions: list[dict]) -> tuple[dict, dict]:
    def collect(group: list[dict]):
        pairs, wt, wv, lat, stab = [], 0, 0, [], []
        for s in group:
            ref = s["reference_rpm"]
            vals = [w["rpm"] for w in s["windows"] if w["status"] == "valid" and w["rpm"]]
            wt += len(s["windows"])
            wv += len(vals)
            if s["estimate_rpm"] is not None:
                pairs.append((s["estimate_rpm"], ref))
            if len(vals) >= 2:
                stab.append(float(np.std(vals) / np.mean(vals) * 100))
            if s["latency_ms"]:
                lat.append(s["latency_ms"])
        m = _metrics(pairs, wt, wv, lat)
        m["sessions"] = len(group)
        m["stability_cv_pct"] = round(float(np.median(stab)), 2) if stab else None
        return m

    overall = collect(sessions)
    groups = {}
    for by in ("architecture", "displacement", "exhaust", "condition", "phone"):
        g = defaultdict(list)
        for s in sessions:
            g[_group_key(s, by)].append(s)
        groups[by] = {k: collect(v) for k, v in sorted(g.items())}

    # window-level calibration: share of estimates within 5 % per confidence bin
    bins = []
    for lo, hi in BINS:
        hits = n = 0
        for s in sessions:
            for w in s["windows"]:
                c = w["confidence"]
                if w["rpm"] and (lo <= c < hi or (hi == 1.0 and c == 1.0)):
                    n += 1
                    hits += abs(w["rpm"] - s["reference_rpm"]) / s["reference_rpm"] <= 0.05
        bins.append({"lo": lo, "hi": hi, "n": n, "accuracy": round(hits / n, 3) if n else None})

    enough = len(sessions) >= MIN_SESSIONS
    metrics = {
        "dataset": {"sessions": len(sessions), "enough_data": enough, "min_sessions": MIN_SESSIONS},
        "overall": overall,
        "groups": groups,
        "statement": (
            "Métricas obtenidas con grabaciones reales y RPM de referencia independientes."
            if enough else
            f"Datos insuficientes: se necesitan al menos {MIN_SESSIONS} sesiones con RPM de referencia "
            "para dar una cifra de precisión. No se declara ninguna precisión."
        ),
    }
    return metrics, {"bins": bins, "criterion": "|error| <= 5 %"}
