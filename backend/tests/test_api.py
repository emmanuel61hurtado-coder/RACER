import math
import os
import tempfile

_tmp = tempfile.mkdtemp()
os.environ["RACER_DB"] = os.path.join(_tmp, "test.db")
os.environ["RACER_DATA"] = _tmp

from fastapi.testclient import TestClient  # noqa: E402

from app.main import app  # noqa: E402


def lap_points(lat0, lon0, laps=3, t0=1_700_000_000_000):
    """Circular laps of ~600 m starting at the finish point, ~100 km/h."""
    r = 100.0
    pts, t = [], t0
    clat = lat0 + r / 111_320
    for i in range(laps * 60 + 1):
        a = -math.pi / 2 + 2 * math.pi * (i % 60) / 60
        lat = clat + r * math.sin(a) / 111_320
        lon = lon0 + r * math.cos(a) / (111_320 * math.cos(math.radians(lat0)))
        pts.append({"t": t, "lat": lat, "lon": lon, "alt": 100.0})
        t += 380
    return pts


def test_full_flow():
    with TestClient(app) as c:
        assert c.get("/api/bikes").status_code == 401
        tok = c.post("/api/auth/register", json={"email": "a@test.com", "password": "secreto123"}).json()["token"]
        c.headers["Authorization"] = f"Bearer {tok}"
        bike = c.post("/api/bikes", json={"brand": "Ducati", "model": "Panigale V4", "track_front_pressure": 2.1}).json()
        bike2 = c.post("/api/bikes", json={"brand": "Yamaha", "model": "MT-07"}).json()
        assert [b["id"] for b in c.post("/api/bikes/reorder", json={"ids": [bike2["id"], bike["id"]]}).json()] == [bike2["id"], bike["id"]]

        circ = c.get("/api/circuits").json()[0]
        ride = c.post("/api/rides", json={"mode": "track", "bike_id": bike["id"], "circuit_id": circ["id"]}).json()
        pts = lap_points(circ["finish_lat"], circ["finish_lon"])
        c.post(f"/api/rides/{ride['id']}/points", json={"points": pts[:90]})
        c.post(f"/api/rides/{ride['id']}/points", json={"points": pts[90:]})
        done = c.post(f"/api/rides/{ride['id']}/finish").json()
        assert done["status"] == "finished"
        assert len(done["laps"]) == 3, done["laps"]
        assert 1600 < done["distance_m"] < 2100
        assert 80 < done["max_speed"] < 130
        assert done["max_lean_left"] > 20  # counter-clockwise circle -> left lean
        assert done["best_lap_ms"] == 60 * 380

        for fmt in ("gpx", "kml", "csv"):
            r = c.get(f"/api/rides/{ride['id']}/export?format={fmt}")
            assert r.status_code == 200 and len(r.text) > 200

        s = c.get("/api/stats").json()
        assert s["rides"] == 1 and s["best_laps"][0]["best_lap_ms"] == 60 * 380
        assert c.get(f"/api/bikes/{bike['id']}").json()["rides_count"] == 1
        c.delete(f"/api/rides/{ride['id']}")
        assert c.get("/api/rides").json() == []

        # a second user sees none of the first user's data
        tok2 = c.post("/api/auth/register", json={"email": "b@test.com", "password": "secreto123"}).json()["token"]
        h2 = {"Authorization": f"Bearer {tok2}"}
        assert c.get("/api/bikes", headers=h2).json() == []
        assert c.get(f"/api/bikes/{bike['id']}", headers=h2).status_code == 404
        assert len(c.get("/api/circuits", headers=h2).json()) == 7  # own copy of the seed circuits
        assert c.post("/api/auth/login", json={"email": "a@test.com", "password": "malmal123"}).status_code == 401
