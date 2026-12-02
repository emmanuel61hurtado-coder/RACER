import math

from fastapi.testclient import TestClient  # noqa: E402

from app.main import app  # noqa: E402
from helpers import signup  # noqa: E402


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
        c.headers.update(signup(c, "a@test.com"))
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
        h2 = signup(c, "b@test.com")
        assert c.get("/api/bikes", headers=h2).json() == []
        assert c.get(f"/api/bikes/{bike['id']}", headers=h2).status_code == 404
        assert len(c.get("/api/circuits", headers=h2).json()) == 7  # own copy of the seed circuits
        assert c.post("/api/auth/login", json={"email": "a@test.com", "password": "malmal123"}).status_code == 401


def test_acceleration_axes():
    with TestClient(app) as c:
        c.headers.update(signup(c, "acc@test.com"))

        def ride(points):
            rid = c.post("/api/rides", json={"mode": "road"}).json()["id"]
            c.post(f"/api/rides/{rid}/points", json={"points": points})
            return c.post(f"/api/rides/{rid}/finish").json()

        base = [{"t": 1_700_000_000_000 + i * 1000, "lat": 4.6 + i * 2e-4, "lon": -74.0, "speed": v, "lean": 0}
                for i, v in enumerate([0, 18, 36, 54, 54, 54, 18, 0])]
        gps = ride(base)  # 18 km/h per second = 0.51 g
        assert gps["acc_source"] == "gps" and gps["max_vert"] is None
        assert abs(gps["max_accel"] - 0.51) < 0.02 and gps["max_brake"] > 0.7
        assert c.post(f"/api/rides/{gps['id']}/reanalyze").json()["acc_source"] == "gps"

        sensor = ride([{**p, "acc_lon": -0.9 if i == 6 else 0.4, "acc_lat": -1.1 if i == 2 else 0.8,
                        "acc_vert": -0.6 if i == 3 else 0.1} for i, p in enumerate(base)])
        assert sensor["acc_source"] == "sensor"
        assert [sensor[k] for k in ("max_accel", "max_brake", "max_lat_left", "max_lat_right", "max_vert")] == [
            0.4, 0.9, 1.1, 0.8, 0.6]
        assert "acc_vert_g" in c.get(f"/api/rides/{sensor['id']}/export?format=csv").text
