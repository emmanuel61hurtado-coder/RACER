"""Engine Intelligence tests.

Synthetic signals here only check that the code and the math are correct (known input ->
known output).  They are NOT evidence of real-world accuracy, which can only come from
real recordings with reference RPM (see /api/engine/validation).
"""
import io
import json
import os
import tempfile

import numpy as np
from scipy import signal
from scipy.io import wavfile

_tmp = tempfile.mkdtemp()
os.environ["RACER_DB"] = os.path.join(_tmp, "engine.db")
os.environ["RACER_DATA"] = _tmp

from fastapi.testclient import TestClient  # noqa: E402

from app.main import app  # noqa: E402
from app.modules.motorcycle_profiles.engine_model import PRESETS, EngineModel  # noqa: E402
from app.modules.rpm_estimation.estimators import analyze_window  # noqa: E402

SR = 16000


def engine_sound(rpm, intervals, dur=4.0, noise=0.02, seed=0):
    rng = np.random.default_rng(seed)
    deg_per_s = rpm / 60 * 360
    x = np.zeros(int(SR * dur))
    ang, k = 0.0, 0
    while ang / deg_per_s < dur:
        i = int(ang / deg_per_s * SR)
        if i < len(x):
            x[i] += 1
        ang += intervals[k % len(intervals)]
        k += 1
    b, a = signal.iirpeak(380, 3, fs=SR)
    x = signal.lfilter(b, a, signal.lfilter([1], [1, -0.97], x))
    x = x / np.max(np.abs(x)) * 0.3 + noise * rng.standard_normal(len(x))
    return x.astype(np.float32)


def wav(x):
    buf = io.BytesIO()
    wavfile.write(buf, SR, (x * 32767).astype(np.int16))
    return buf.getvalue()


def model(preset, **kw):
    return EngineModel.from_profile({**PRESETS[preset], "idle_rpm": 1200, "max_rpm": 15000, **kw})


# ------------------------------------------------------------------ math
def test_engine_model_orders():
    m = model("four_flatplane")
    assert m.even_firing and m.events_per_rev == 2 and abs(m.firing_hz(6000) - 200) < 1e-9
    v = model("v_twin_90")
    assert not v.even_firing and v.base_order == 0.5  # cycle frequency for an uneven 4-stroke twin


def test_estimator_recovers_known_rpm_on_synthetic_engines():
    for preset, rpm in [("four_flatplane", 6000), ("v_twin_90", 3200), ("single_4t", 4500),
                        ("four_crossplane", 9000), ("triple_240", 7000)]:
        iv = [float(v) for v in PRESETS[preset]["firing_intervals"].split(",")]
        r = analyze_window(engine_sound(rpm, iv, dur=1.0), SR, model(preset))
        e = r["estimate"]
        assert e["rpm"] is not None, (preset, e)
        assert abs(e["rpm"] - rpm) / rpm < 0.01, (preset, e["rpm"])


def test_dominant_frequency_is_not_taken_as_rpm():
    # 6000 rpm inline four fires at 200 Hz; a naive reading would say 12000 rpm
    r = analyze_window(engine_sound(6000, [180] * 4, dur=1.0), SR, model("four_flatplane"))
    assert abs(r["estimate"]["rpm"] - 6000) < 60


def test_noise_and_silence_are_never_reported_as_rpm():
    m = model("four_flatplane")
    for x in (0.05 * np.random.default_rng(3).standard_normal(SR), np.zeros(SR)):
        e = analyze_window(x.astype(np.float32), SR, m)["estimate"]
        assert e["rpm"] is None and e["status"] == "unavailable"


def test_clipping_is_detected():
    x = np.clip(engine_sound(5000, [180] * 4, dur=1.0) * 10, -1, 1)
    q = analyze_window(x, SR, model("four_flatplane"))["quality"]
    assert q["clipping_ratio"] > 0.001 and any("Saturación" in i for i in q["issues"])


def test_without_profile_no_rpm_is_given():
    e = analyze_window(engine_sound(5000, [180] * 4, dur=1.0), SR, None)["estimate"]
    assert e["rpm"] is None and "perfil" in e["reasons"][0]


# ------------------------------------------------------------------ API
def _login(c, email):
    tok = c.post("/api/auth/register", json={"email": email, "password": "secreto123"}).json()["token"]
    return {"Authorization": f"Bearer {tok}"}


def test_engine_api_flow():
    with TestClient(app) as c:
        h = _login(c, "rider@test.com")
        assert c.get("/api/engine/profiles").status_code == 401
        bike = c.post("/api/bikes", json={"brand": "Yamaha", "model": "R1", "displacement": 998}, headers=h).json()

        bad = c.put(f"/api/engine/profiles/{bike['id']}", headers=h,
                    json={"cylinders": 4, "strokes": 4, "firing_intervals": "100,100"})
        assert bad.status_code == 422
        prof = c.put(f"/api/engine/profiles/{bike['id']}", headers=h, json={
            "cylinders": 4, "architecture": "inline_four", "strokes": 4, "firing_order": "1-3-2-4",
            "firing_intervals": "270,180,90,180", "idle_rpm": 1300, "redline_rpm": 14000}).json()
        assert prof["cylinders"] == 4

        audio = engine_sound(8000, [270, 180, 90, 180])
        vib = [{"t": i * 5, "ax": 0.3 * np.sin(2 * np.pi * 66.7 * i * 0.005), "ay": 0.0, "az": 9.81} for i in range(800)]
        r = c.post("/api/engine/sessions", headers=h,
                   files={"file": ("a.wav", wav(audio), "audio/wav")},
                   data={"bike_id": bike["id"], "label": "Ralentí alto", "reference_rpm": 8000,
                         "phone_model": "TestPhone", "condition": "parado", "store_audio": "true",
                         "vibration_json": json.dumps(vib)})
        assert r.status_code == 201, r.text
        s = r.json()
        assert abs(s["estimate_rpm"] - 8000) < 80
        assert s["has_audio"] and s["vibration"]["sample_rate_hz"] == 200.0
        assert len(s["windows"]) >= 6 and s["analysis"]["spectrogram"]["values"]

        r2 = c.post("/api/engine/sessions", headers=h, files={"file": ("b.wav", wav(engine_sound(5000, [270, 180, 90, 180])), "audio/wav")},
                    data={"bike_id": bike["id"], "label": "5000"}).json()
        assert not r2["has_audio"]  # audio is not kept unless asked

        cmp_ = c.get(f"/api/engine/sessions/compare?ids={s['id']},{r2['id']}", headers=h).json()
        assert cmp_["deltas"][0]["rpm_pct"] < -30

        rep = c.get(f"/api/engine/reports/{s['id']}", headers=h).json()
        assert rep["rpm"]["rpm"] and rep["limitations"]
        assert "Informe" in c.get(f"/api/engine/reports/{s['id']}?format=html", headers=h).text

        val = c.post("/api/engine/validation/run", headers=h).json()
        assert val["metrics"]["dataset"]["enough_data"] is False  # one reference session is not enough
        assert "No se declara" in val["metrics"]["statement"]

        assert c.get(f"/api/engine/sessions/{s['id']}/audio", headers=h).status_code == 200
        assert c.delete(f"/api/engine/sessions/{s['id']}/audio", headers=h).status_code == 204
        assert c.get(f"/api/engine/sessions/{s['id']}/audio", headers=h).status_code == 404

        # other users cannot see or delete it
        h2 = _login(c, "other@test.com")
        assert c.get(f"/api/engine/sessions/{s['id']}", headers=h2).status_code == 404

        # invalid uploads
        assert c.post("/api/engine/audio/analyze", headers=h, files={"file": ("x.wav", b"hello", "audio/wav")}).status_code == 422
        short = wav(np.zeros(SR // 4, dtype=np.float32))
        assert c.post("/api/engine/audio/analyze", headers=h, files={"file": ("x.wav", short, "audio/wav")}).status_code == 422

        assert c.delete(f"/api/engine/sessions/{s['id']}", headers=h).status_code == 204


def test_live_websocket():
    with TestClient(app) as c:
        h = _login(c, "live@test.com")
        tok = h["Authorization"][7:]
        bike = c.post("/api/bikes", json={"brand": "KTM", "model": "Duke"}, headers=h).json()
        c.put(f"/api/engine/profiles/{bike['id']}", headers=h, json={
            "cylinders": 1, "architecture": "single", "strokes": 4, "firing_intervals": "720", "idle_rpm": 1500})
        x = engine_sound(5000, [720], dur=1.5)
        pcm = (x * 32767).astype("<i2").tobytes()
        with c.websocket_connect(f"/api/engine/ws/live?token={tok}&bike_id={bike['id']}&sample_rate=16000") as ws:
            assert ws.receive_json()["type"] == "ready"
            for i in range(0, len(pcm), 3200):
                ws.send_bytes(pcm[i:i + 3200])
            msg = ws.receive_json()
            assert msg["type"] == "analysis" and msg["spectrum"]
            assert abs(msg["estimate"]["rpm"] - 5000) < 60
