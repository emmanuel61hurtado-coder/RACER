"""Comparison between analysis sessions."""
from __future__ import annotations

import numpy as np


def _harm_vector(sess: dict, n: int = 12) -> np.ndarray | None:
    hp = {h["h"]: h["rel_db"] for h in (sess["analysis"].get("harmonic_profile") or [])}
    if len(hp) < 3:
        return None
    return np.array([hp.get(h, -60.0) for h in range(1, n + 1)])


def compare(sessions: list[dict]) -> dict:
    rows = []
    for s in sessions:
        a = s["analysis"]
        v = s.get("vibration") or {}
        summ = a.get("summary") or {}
        row = {
            "id": s["id"], "label": s["label"] or f"Sesión {s['id']}", "created_at": s["created_at"],
            "bike": " ".join(x for x in (s.get("bike_brand"), s.get("bike_model")) if x) or None,
            "condition": s["condition"], "phone_model": s["phone_model"],
            "rpm": s["estimate_rpm"], "status": s["estimate_status"], "confidence": s["estimate_confidence"],
            "freq_hz": s["estimate_freq_hz"], "quality": s["quality_score"],
            "valid_rate": summ.get("valid_rate"), "rpm_iqr": summ.get("rpm_iqr"),
            "centroid_hz": a.get("centroid_hz"), "reference_rpm": s.get("reference_rpm"),
            "vibration_rms": None, "vibration_dominant_hz": None,
        }
        if v:
            row["vibration_rms"] = round(float(np.sqrt(sum(v["axes"][k]["rms"] ** 2 for k in ("ax", "ay", "az")))), 4)
            row["vibration_dominant_hz"] = v["dominant"][0]["freq_hz"] if v.get("dominant") else None
        rows.append(row)

    base = sessions[0]
    hb = _harm_vector(base)
    deltas = []
    for s, row in zip(sessions[1:], rows[1:]):
        d = {"id": s["id"], "vs": base["id"]}
        for k in ("rpm", "freq_hz", "quality", "centroid_hz", "vibration_rms", "vibration_dominant_hz"):
            a, b = rows[0][k], row[k]
            d[k] = None if a is None or b is None else round(b - a, 3)
            d[k + "_pct"] = None if a in (None, 0) or b is None else round((b - a) / a * 100, 2)
        hs = _harm_vector(s)
        if hb is not None and hs is not None:
            d["harmonic_shape_db_rms"] = round(float(np.sqrt(np.mean((hs - hb) ** 2))), 2)
            x, y = hb + 60, hs + 60
            d["harmonic_similarity"] = round(float(np.dot(x, y) / (np.linalg.norm(x) * np.linalg.norm(y) + 1e-9)), 3)
        else:
            d["harmonic_shape_db_rms"] = d["harmonic_similarity"] = None
        deltas.append(d)

    notes = []
    if any(r["status"] != "valid" for r in rows):
        notes.append("Alguna sesión no tiene una estimación de RPM válida: compara sus RPM con precaución")
    if len({r["phone_model"] for r in rows if r["phone_model"]}) > 1:
        notes.append("Grabadas con teléfonos distintos: el micrófono cambia el nivel y el timbre")
    if len({r["condition"] for r in rows if r["condition"]}) > 1:
        notes.append("Condiciones de grabación distintas")
    return {
        "sessions": rows,
        "deltas": deltas,
        "spectra": [{"id": s["id"], "points": s["analysis"].get("spectrum", [])} for s in sessions],
        "harmonics": [{"id": s["id"], "profile": s["analysis"].get("harmonic_profile", [])} for s in sessions],
        "rpm_series": [{"id": s["id"], "points": [[w["t_s"], w["rpm"]] for w in s.get("windows", []) if w["rpm"]]}
                       for s in sessions],
        "vibration_spectra": [{"id": s["id"], "points": (s.get("vibration") or {}).get("spectrum", [])}
                              for s in sessions],
        "notes": notes,
    }
