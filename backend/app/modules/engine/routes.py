"""Engine Intelligence REST + WebSocket API."""
from __future__ import annotations

import asyncio
import json
import time
from typing import Literal, Optional

import numpy as np
from fastapi import (APIRouter, Depends, File, Form, HTTPException, Query, UploadFile, WebSocket,
                     WebSocketDisconnect)
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import FileResponse, HTMLResponse
from pydantic import BaseModel, Field

from ...core.config import MAX_AUDIO_BYTES
from ...core.deps import current_user, user_from_ws_token
from ..audio_analysis import dsp
from ..motorcycle_profiles.engine_model import ARCHITECTURES, PRESETS, EngineModel
from ..reports import report, validation
from ..rpm_estimation.estimators import ALGORITHM_VERSION, analyze_window
from ..sessions import comparison, repository as repo
from ..sessions.analysis import Busy, analyze_recording
from ..vibration_analysis import service as vibration

router = APIRouter(prefix="/api/engine", tags=["engine"])
User = dict


# ------------------------------------------------------------------ helpers
async def _read_audio(file: UploadFile) -> tuple[bytes, np.ndarray, int]:
    data = await file.read(MAX_AUDIO_BYTES + 1)
    if len(data) > MAX_AUDIO_BYTES:
        raise HTTPException(413, f"El audio supera el límite de {MAX_AUDIO_BYTES // (1024 * 1024)} MB")
    try:
        x, sr = dsp.decode_wav(data)
        dsp.validate_duration(x, sr)
    except dsp.AudioError as e:
        raise HTTPException(422, str(e))
    return data, x, sr


def _model_for(bike_id: Optional[int], uid: int) -> tuple[Optional[EngineModel], Optional[dict]]:
    if not bike_id:
        return None, None
    prof = repo.get_profile(bike_id, uid)
    return (EngineModel.from_profile(prof), prof) if prof else (None, None)


def _parse_json(raw: Optional[str], what: str):
    if not raw:
        return None
    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        raise HTTPException(422, f"{what}: JSON no válido")


async def _run(fn, *args):
    try:
        return await run_in_threadpool(fn, *args)
    except Busy as e:
        raise HTTPException(503, str(e))
    except (dsp.AudioError, vibration.VibrationError) as e:
        raise HTTPException(422, str(e))


def _public(result: dict) -> dict:
    return {k: v for k, v in result.items() if not k.startswith("_")}


# ------------------------------------------------------------------ profiles
class ProfileIn(BaseModel):
    bike_id: Optional[int] = None
    cylinders: int = Field(ge=1, le=12)
    architecture: str = "inline_four"
    strokes: Literal[2, 4] = 4
    firing_order: str = ""
    firing_intervals: str = ""
    idle_rpm: Optional[int] = Field(None, ge=300, le=5000)
    redline_rpm: Optional[int] = Field(None, ge=1000, le=25000)
    max_rpm: Optional[int] = Field(None, ge=1000, le=25000)
    exhaust: str = ""
    exhaust_notes: str = ""
    reference_notes: str = ""


def _check_profile(p: ProfileIn) -> dict:
    d = p.model_dump()
    if p.architecture not in ARCHITECTURES:
        raise HTTPException(422, "Arquitectura no reconocida")
    if p.firing_intervals:
        try:
            iv = [float(x) for x in p.firing_intervals.replace(";", ",").split(",") if x.strip()]
        except ValueError:
            raise HTTPException(422, "Intervalos de encendido: usa grados separados por comas, p. ej. 270,450")
        cycle = 360 * p.strokes / 2
        if len(iv) != p.cylinders or abs(sum(iv) - cycle) > 1:
            raise HTTPException(422, f"Los intervalos deben ser {p.cylinders} valores que sumen {cycle:.0f}°")
    if p.idle_rpm and p.redline_rpm and p.idle_rpm >= p.redline_rpm:
        raise HTTPException(422, "El ralentí debe ser menor que el corte")
    return d


@router.get("/presets")
def presets():
    return {"architectures": ARCHITECTURES, "presets": PRESETS}


@router.get("/profiles")
def list_profiles(user: User = Depends(current_user)):
    return repo.list_profiles(user["id"])


@router.post("/profiles")
def create_profile(body: ProfileIn, user: User = Depends(current_user)):
    if not body.bike_id:
        raise HTTPException(422, "Indica la moto (bike_id)")
    return repo.upsert_profile(body.bike_id, user["id"], _check_profile(body))


@router.get("/profiles/{bike_id}")
def get_profile(bike_id: int, user: User = Depends(current_user)):
    prof = repo.get_profile(bike_id, user["id"])
    sessions = repo.list_sessions(user["id"], bike_id)
    ref = None
    usable = [s for s in sessions if s["estimate_status"] == "valid"]
    if usable:
        best = max(usable, key=lambda s: s["quality_score"] or 0)
        full = repo.get_session(best["id"], user["id"], full=False)
        ref = {"session_id": best["id"], "harmonic_profile": full["analysis"].get("harmonic_profile"),
               "centroid_hz": full["analysis"].get("centroid_hz"), "rpm": best["estimate_rpm"]}
    return {"bike_id": bike_id, "profile": prof,
            "model": EngineModel.from_profile(prof).describe() if prof else None,
            "acoustic_reference": ref, "history": sessions}


@router.put("/profiles/{bike_id}")
def put_profile(bike_id: int, body: ProfileIn, user: User = Depends(current_user)):
    return repo.upsert_profile(bike_id, user["id"], _check_profile(body))


# ------------------------------------------------------------------ one-off analysis
@router.post("/audio/analyze")
async def audio_analyze(file: UploadFile = File(...), bike_id: Optional[int] = Form(None),
                        user: User = Depends(current_user)):
    """Spectrum, spectrogram, quality and (with a profile) RPM of a WAV. Nothing is stored."""
    _, x, sr = await _read_audio(file)
    model, _ = _model_for(bike_id, user["id"])
    res = await _run(analyze_recording, x, sr, model, repo.latest_calibration(user["id"]))
    return _public(res)


class VibrationIn(BaseModel):
    samples: list[dict] = Field(..., description="[{t: ms, ax, ay, az, gx?, gy?, gz?}]")


@router.post("/vibration/analyze")
async def vibration_analyze(body: VibrationIn, user: User = Depends(current_user)):
    res = await _run(vibration.analyze, body.samples)
    return _public(res)


@router.post("/rpm/estimate")
async def rpm_estimate(file: UploadFile = File(...), bike_id: int = Form(...),
                       vibration_json: Optional[str] = Form(None), user: User = Depends(current_user)):
    """RPM estimate per 1 s window plus the session-level result. Requires an engine profile."""
    _, x, sr = await _read_audio(file)
    model, _ = _model_for(bike_id, user["id"])
    if model is None:
        raise HTTPException(409, "Esta moto no tiene perfil técnico del motor")
    vib = _parse_json(vibration_json, "Vibración")
    res = await _run(analyze_recording, x, sr, model, repo.latest_calibration(user["id"]), vib)
    return {"algorithm_version": res["algorithm_version"], "summary": res["summary"], "windows": res["windows"],
            "model": res["model"], "latency": res["latency"]}


# ------------------------------------------------------------------ sessions
@router.post("/sessions", status_code=201)
async def create_session(
    file: UploadFile = File(...),
    bike_id: Optional[int] = Form(None),
    label: str = Form(""),
    condition: str = Form(""),
    phone_model: str = Form(""),
    mic_position: str = Form(""),
    reference_rpm: Optional[float] = Form(None),
    reference_source: str = Form(""),
    store_audio: bool = Form(False),
    vibration_json: Optional[str] = Form(None),
    user: User = Depends(current_user),
):
    data, x, sr = await _read_audio(file)
    if reference_rpm is not None and not 300 <= reference_rpm <= 25000:
        raise HTTPException(422, "RPM de referencia fuera de rango")
    model, prof = _model_for(bike_id, user["id"])
    vib = _parse_json(vibration_json, "Vibración")
    res = await _run(analyze_recording, x, sr, model, repo.latest_calibration(user["id"]), vib)
    meta = dict(bike_id=bike_id, label=label[:120], condition=condition[:60], phone_model=phone_model[:80],
                mic_position=mic_position[:80], reference_rpm=reference_rpm, reference_source=reference_source[:80])
    sid = repo.save_session(user["id"], meta, prof, res, data if store_audio else None)
    return repo.get_session(sid, user["id"])


@router.get("/sessions")
def list_sessions(bike_id: Optional[int] = None, user: User = Depends(current_user)):
    return repo.list_sessions(user["id"], bike_id)


@router.get("/sessions/compare")
def compare_sessions(ids: str = Query(...), user: User = Depends(current_user)):
    id_list = [int(i) for i in ids.split(",") if i.strip()]
    if len(id_list) < 2:
        raise HTTPException(400, "Selecciona al menos dos sesiones")
    return comparison.compare([repo.get_session(i, user["id"]) for i in id_list])


@router.get("/sessions/{sid}")
def get_session(sid: int, user: User = Depends(current_user)):
    return repo.get_session(sid, user["id"])


class SessionPatch(BaseModel):
    label: Optional[str] = None
    condition: Optional[str] = None
    phone_model: Optional[str] = None
    mic_position: Optional[str] = None
    reference_rpm: Optional[float] = Field(None, ge=300, le=25000)
    reference_source: Optional[str] = None


@router.patch("/sessions/{sid}")
def patch_session(sid: int, body: SessionPatch, user: User = Depends(current_user)):
    return repo.update_session(sid, user["id"], body.model_dump(exclude_unset=True))


@router.delete("/sessions/{sid}", status_code=204)
def delete_session(sid: int, user: User = Depends(current_user)):
    repo.delete_session(sid, user["id"])


@router.get("/sessions/{sid}/audio")
def session_audio(sid: int, user: User = Depends(current_user)):
    return FileResponse(repo.audio_file(sid, user["id"]), media_type="audio/wav", filename=f"sesion_{sid}.wav")


@router.delete("/sessions/{sid}/audio", status_code=204)
def delete_session_audio(sid: int, user: User = Depends(current_user)):
    repo.delete_audio(sid, user["id"])


# ------------------------------------------------------------------ reports & validation
@router.get("/reports/{sid}")
def get_report(sid: int, format: Literal["json", "html"] = "json", user: User = Depends(current_user)):
    r = report.build(repo.get_session(sid, user["id"]), repo.latest_validation(user["id"]))
    if format == "html":
        return HTMLResponse(report.to_html(r))
    return r


@router.get("/validation")
def get_validation(user: User = Depends(current_user)):
    ds = repo.validation_dataset(user["id"])
    return {"dataset_sessions": len(ds), "algorithm_version": ALGORITHM_VERSION,
            "latest": repo.latest_validation(user["id"])}


@router.post("/validation/run")
async def run_validation(user: User = Depends(current_user)):
    ds = repo.validation_dataset(user["id"])
    metrics, cal = await run_in_threadpool(validation.run, ds)
    return repo.save_validation(user["id"], ALGORITHM_VERSION, metrics, cal)


# ------------------------------------------------------------------ live websocket
LIVE_WINDOW_S = 1.0
LIVE_HOP_S = 0.25
MAX_LIVE_BUFFER_S = 4.0


@router.websocket("/ws/live")
async def live(ws: WebSocket, token: str = Query(...), bike_id: Optional[int] = Query(None),
               sample_rate: int = Query(16000, ge=8000, le=48000)):
    """Client streams mono PCM16 little-endian chunks; server answers with one JSON analysis per hop.
    Old audio is dropped when analysis lags, so results always describe the latest second."""
    try:
        user = user_from_ws_token(token)
        model, _ = _model_for(bike_id, user["id"])
    except HTTPException as e:
        await ws.close(code=4401, reason=str(e.detail))
        return
    await ws.accept()
    cal = repo.latest_calibration(user["id"])
    buf = np.zeros(0, dtype=np.float32)
    win, hop = int(LIVE_WINDOW_S * sample_rate), int(LIVE_HOP_S * sample_rate)
    since = 0
    history: list[float] = []
    busy = False
    await ws.send_json({"type": "ready", "model": model.describe() if model else None,
                        "algorithm_version": ALGORITHM_VERSION})

    async def process(seg: np.ndarray):
        nonlocal busy
        busy = True
        try:
            x = dsp.resample(seg, sample_rate)
            r = await asyncio.to_thread(analyze_window, x, dsp.ANALYSIS_SR, model, cal)
            e = r["estimate"]
            if e["rpm"] and e["status"] in ("valid", "uncertain"):
                history.append(e["rpm"])
            del history[:-12]
            stab = None
            if len(history) >= 4:
                h = np.array(history[-8:])
                stab = round(float(np.clip(1 - np.std(h) / np.mean(h) / 0.05, 0, 1)), 3)
            await ws.send_json({
                "type": "analysis", "t": time.time(),
                "quality": r["quality"], "estimate": e, "stability": stab,
                "peaks": r["peaks"], "harmonics": r.get("harmonics", []),
                "spectrum": dsp.downsample_curve(r["_freqs"], r["_spec"], 2000, 256),
            })
        finally:
            busy = False

    try:
        while True:
            msg = await ws.receive()
            if msg.get("type") == "websocket.disconnect":
                break
            if msg.get("bytes"):
                chunk = dsp.decode_pcm16(msg["bytes"])
                buf = np.concatenate([buf, chunk])[-int(MAX_LIVE_BUFFER_S * sample_rate):]
                since += len(chunk)
                if len(buf) >= win and since >= hop and not busy:
                    since = 0
                    await process(buf[-win:].copy())
            elif msg.get("text"):
                if json.loads(msg["text"]).get("type") == "reset":
                    buf, history[:] = np.zeros(0, dtype=np.float32), []
    except WebSocketDisconnect:
        pass
