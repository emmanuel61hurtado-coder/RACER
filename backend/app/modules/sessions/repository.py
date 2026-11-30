"""Persistence for engine profiles, analysis sessions and validation runs."""
from __future__ import annotations

import json
import uuid
from pathlib import Path

from fastapi import HTTPException

from ...core.config import AUDIO_DIR
from ...db import get_conn

PROFILE_FIELDS = ["cylinders", "architecture", "strokes", "firing_order", "firing_intervals", "idle_rpm",
                  "redline_rpm", "max_rpm", "exhaust", "exhaust_notes", "reference_notes"]


# ------------------------------------------------------------------ profiles
def bike_owned(c, bike_id: int, uid: int) -> dict:
    row = c.execute("SELECT * FROM bikes WHERE id=? AND user_id=?", (bike_id, uid)).fetchone()
    if row is None:
        raise HTTPException(404, "Moto no encontrada")
    return dict(row)


def get_profile(bike_id: int, uid: int) -> dict | None:
    with get_conn() as c:
        bike_owned(c, bike_id, uid)
        row = c.execute("SELECT * FROM engine_profiles WHERE bike_id=? AND user_id=?", (bike_id, uid)).fetchone()
    return dict(row) if row else None


def list_profiles(uid: int) -> list[dict]:
    with get_conn() as c:
        bikes = [dict(r) for r in c.execute(
            "SELECT id, brand, model, year, nickname, displacement, color FROM bikes WHERE user_id=? ORDER BY position, id",
            (uid,))]
        profs = {r["bike_id"]: dict(r) for r in c.execute("SELECT * FROM engine_profiles WHERE user_id=?", (uid,))}
        counts = {r[0]: r[1] for r in c.execute(
            "SELECT bike_id, COUNT(*) FROM engine_sessions WHERE user_id=? GROUP BY bike_id", (uid,))}
    return [{"bike": b, "profile": profs.get(b["id"]), "sessions": counts.get(b["id"], 0)} for b in bikes]


def upsert_profile(bike_id: int, uid: int, data: dict) -> dict:
    with get_conn() as c:
        bike_owned(c, bike_id, uid)
        cols = ", ".join(PROFILE_FIELDS)
        qs = ", ".join("?" for _ in PROFILE_FIELDS)
        upd = ", ".join(f"{f}=excluded.{f}" for f in PROFILE_FIELDS)
        c.execute(
            f"INSERT INTO engine_profiles (bike_id, user_id, {cols}, updated_at) VALUES (?, ?, {qs}, datetime('now')) "
            f"ON CONFLICT(bike_id) DO UPDATE SET {upd}, updated_at=datetime('now')",
            [bike_id, uid] + [data.get(f) for f in PROFILE_FIELDS],
        )
    return get_profile(bike_id, uid)


# ------------------------------------------------------------------ sessions
def _audio_path(uid: int) -> Path:
    d = AUDIO_DIR / str(uid)
    d.mkdir(parents=True, exist_ok=True)
    return d / f"{uuid.uuid4().hex}.wav"


def save_session(uid: int, meta: dict, profile: dict | None, result: dict, wav_bytes: bytes | None) -> int:
    path = None
    if wav_bytes is not None:
        p = _audio_path(uid)
        p.write_bytes(wav_bytes)
        path = str(p)
    s = result["summary"]
    windows = result.get("windows", [])
    stored = {k: v for k, v in result.items() if k not in ("windows", "vibration")}
    with get_conn() as c:
        cur = c.execute(
            """INSERT INTO engine_sessions (user_id, bike_id, label, condition, phone_model, mic_position, duration_s,
               sample_rate, audio_path, reference_rpm, reference_source, profile_snapshot, audio_json, vibration_json,
               estimate_rpm, estimate_freq_hz, estimate_method, estimate_status, estimate_confidence, quality_score,
               algorithm_version) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)""",
            (uid, meta.get("bike_id"), meta.get("label", ""), meta.get("condition", ""), meta.get("phone_model", ""),
             meta.get("mic_position", ""), result["duration_s"], result["sample_rate_in"], path,
             meta.get("reference_rpm"), meta.get("reference_source", ""), json.dumps(profile or {}),
             json.dumps(stored), json.dumps(result["vibration"]) if result.get("vibration") else None,
             s["rpm"], s["freq_hz"], s["method"], s["status"], s["confidence"], result["quality"]["mean_score"],
             result["algorithm_version"]),
        )
        sid = cur.lastrowid
        c.executemany(
            "INSERT INTO engine_estimates (session_id, t_s, rpm, freq_hz, method, confidence, quality, status) "
            "VALUES (?,?,?,?,?,?,?,?)",
            [(sid, w["t_s"], w["rpm"], w["freq_hz"], w["method"], w["confidence"], w["quality"], w["status"])
             for w in windows],
        )
    return sid


SESSION_COLS = """s.id, s.bike_id, s.label, s.condition, s.phone_model, s.mic_position, s.created_at, s.duration_s,
       s.sample_rate, s.audio_path IS NOT NULL AS has_audio, s.reference_rpm, s.reference_source,
       s.estimate_rpm, s.estimate_freq_hz, s.estimate_method, s.estimate_status, s.estimate_confidence,
       s.quality_score, s.algorithm_version, s.vibration_json IS NOT NULL AS has_vibration,
       b.brand AS bike_brand, b.model AS bike_model, b.nickname AS bike_nickname"""
FROM_SQL = " FROM engine_sessions s LEFT JOIN bikes b ON b.id = s.bike_id"


def list_sessions(uid: int, bike_id: int | None = None) -> list[dict]:
    sql, args = "SELECT " + SESSION_COLS + FROM_SQL + " WHERE s.user_id=?", [uid]
    if bike_id:
        sql += " AND s.bike_id=?"
        args.append(bike_id)
    with get_conn() as c:
        rows = [dict(r) for r in c.execute(sql + " ORDER BY s.created_at DESC, s.id DESC", args)]
    for r in rows:
        r["has_audio"], r["has_vibration"] = bool(r["has_audio"]), bool(r["has_vibration"])
    return rows


def get_session(sid: int, uid: int, full: bool = True) -> dict:
    with get_conn() as c:
        row = c.execute("SELECT " + SESSION_COLS + ", s.audio_json, s.vibration_json, s.profile_snapshot" + FROM_SQL
                        + " WHERE s.id=? AND s.user_id=?", (sid, uid)).fetchone()
        if row is None:
            raise HTTPException(404, "Sesión de análisis no encontrada")
        d = dict(row)
        if full:
            d["windows"] = [dict(r) for r in c.execute(
                "SELECT t_s, rpm, freq_hz, method, confidence, quality, status FROM engine_estimates "
                "WHERE session_id=? ORDER BY t_s", (sid,))]
    d["analysis"] = json.loads(d.pop("audio_json") or "{}")
    vj = d.pop("vibration_json")
    d["vibration"] = json.loads(vj) if vj else None
    d["profile"] = json.loads(d.pop("profile_snapshot") or "{}")
    d["has_audio"], d["has_vibration"] = bool(d["has_audio"]), bool(d["has_vibration"])
    return d


def audio_file(sid: int, uid: int) -> Path:
    with get_conn() as c:
        row = c.execute("SELECT audio_path FROM engine_sessions WHERE id=? AND user_id=?", (sid, uid)).fetchone()
    if row is None:
        raise HTTPException(404, "Sesión de análisis no encontrada")
    if not row["audio_path"] or not Path(row["audio_path"]).exists():
        raise HTTPException(404, "Esta sesión no conserva el audio")
    return Path(row["audio_path"])


def delete_audio(sid: int, uid: int) -> None:
    with get_conn() as c:
        row = c.execute("SELECT audio_path FROM engine_sessions WHERE id=? AND user_id=?", (sid, uid)).fetchone()
        if row is None:
            raise HTTPException(404, "Sesión de análisis no encontrada")
        if row["audio_path"]:
            Path(row["audio_path"]).unlink(missing_ok=True)
        c.execute("UPDATE engine_sessions SET audio_path=NULL WHERE id=?", (sid,))


def delete_session(sid: int, uid: int) -> None:
    delete_audio(sid, uid)
    with get_conn() as c:
        c.execute("DELETE FROM engine_sessions WHERE id=? AND user_id=?", (sid, uid))


def update_session(sid: int, uid: int, data: dict) -> dict:
    allowed = {k: v for k, v in data.items() if k in ("label", "condition", "phone_model", "mic_position",
                                                      "reference_rpm", "reference_source")}
    if allowed:
        with get_conn() as c:
            sets = ", ".join(f"{k}=?" for k in allowed)
            cur = c.execute(f"UPDATE engine_sessions SET {sets} WHERE id=? AND user_id=?",
                            list(allowed.values()) + [sid, uid])
            if cur.rowcount == 0:
                raise HTTPException(404, "Sesión de análisis no encontrada")
    return get_session(sid, uid, full=False)


# ------------------------------------------------------------------ validation
def latest_calibration(uid: int) -> dict | None:
    v = latest_validation(uid)
    return v["calibration"] if v else None


def save_validation(uid: int, version: str, metrics: dict, calibration: dict) -> dict:
    with get_conn() as c:
        c.execute("INSERT INTO validation_runs (user_id, algorithm_version, metrics_json, calibration_json) "
                  "VALUES (?,?,?,?)", (uid, version, json.dumps(metrics), json.dumps(calibration)))
    return latest_validation(uid)


def latest_validation(uid: int) -> dict | None:
    with get_conn() as c:
        row = c.execute("SELECT * FROM validation_runs WHERE user_id=? ORDER BY id DESC LIMIT 1", (uid,)).fetchone()
    if not row:
        return None
    return {"id": row["id"], "created_at": row["created_at"], "algorithm_version": row["algorithm_version"],
            "metrics": json.loads(row["metrics_json"]), "calibration": json.loads(row["calibration_json"])}


def validation_dataset(uid: int) -> list[dict]:
    """Sessions with an independent reference RPM, with their per-window estimates."""
    with get_conn() as c:
        sessions = [dict(r) for r in c.execute(
            """SELECT s.id, s.reference_rpm, s.condition, s.phone_model, s.estimate_rpm, s.estimate_status,
                      s.audio_json, s.profile_snapshot, b.displacement
               FROM engine_sessions s LEFT JOIN bikes b ON b.id = s.bike_id
               WHERE s.user_id=? AND s.reference_rpm IS NOT NULL""", (uid,))]
        for s in sessions:
            s["windows"] = [dict(r) for r in c.execute(
                "SELECT rpm, confidence, status FROM engine_estimates WHERE session_id=?", (s["id"],))]
            a = json.loads(s.pop("audio_json") or "{}")
            s["latency_ms"] = (a.get("latency") or {}).get("window_ms_mean")
            s["profile"] = json.loads(s.pop("profile_snapshot") or "{}")
    return sessions
