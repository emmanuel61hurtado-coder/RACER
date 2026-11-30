"""RACER API: rides, garage, circuits, stats and exports."""
from __future__ import annotations

from contextlib import asynccontextmanager
from datetime import datetime
from typing import Literal, Optional

from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import Response
from pydantic import BaseModel, Field

from . import analysis, exporters
from .db import get_conn, init_db

@asynccontextmanager
async def lifespan(_: FastAPI):
    init_db()
    yield


app = FastAPI(title="RACER API", version="1.0.0", lifespan=lifespan)
app.add_middleware(
    CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"],
    expose_headers=["Content-Disposition"],
)

Mode = Literal["road", "circuit", "track"]


def rows(cur) -> list[dict]:
    return [dict(r) for r in cur.fetchall()]


def one(cur, what: str = "Recurso") -> dict:
    r = cur.fetchone()
    if r is None:
        raise HTTPException(404, f"{what} no encontrado")
    return dict(r)


# ---------------------------------------------------------------- profile
class Profile(BaseModel):
    name: str = "Rider"
    nickname: str = ""
    country: str = ""
    units: Literal["metric", "imperial"] = "metric"
    auto_pause: bool = True
    voice_feedback: bool = False


@app.get("/api/profile")
def get_profile():
    with get_conn() as c:
        p = one(c.execute("SELECT * FROM profile WHERE id=1"))
    p["auto_pause"] = bool(p["auto_pause"])
    p["voice_feedback"] = bool(p["voice_feedback"])
    return p


@app.put("/api/profile")
def put_profile(p: Profile):
    with get_conn() as c:
        c.execute(
            "UPDATE profile SET name=?, nickname=?, country=?, units=?, auto_pause=?, voice_feedback=? WHERE id=1",
            (p.name, p.nickname, p.country, p.units, int(p.auto_pause), int(p.voice_feedback)),
        )
    return get_profile()


# ---------------------------------------------------------------- bikes
class BikeIn(BaseModel):
    brand: str = Field(min_length=1)
    model: str = Field(min_length=1)
    year: Optional[int] = None
    nickname: str = ""
    displacement: Optional[int] = None
    front_tyre: str = ""
    rear_tyre: str = ""
    front_size: str = ""
    rear_size: str = ""
    road_front_pressure: Optional[float] = None
    road_rear_pressure: Optional[float] = None
    track_front_pressure: Optional[float] = None
    track_rear_pressure: Optional[float] = None
    color: str = "#E10600"


BIKE_FIELDS = list(BikeIn.model_fields)

BIKE_STATS_SQL = """
SELECT b.*,
  COUNT(r.id) AS rides_count,
  COALESCE(SUM(r.distance_m), 0) AS total_distance_m,
  COALESCE(SUM(r.moving_s), 0) AS total_moving_s,
  COALESCE(MAX(r.max_speed), 0) AS top_speed,
  COALESCE(MAX(MAX(r.max_lean_left, r.max_lean_right)), 0) AS top_lean
FROM bikes b LEFT JOIN rides r ON r.bike_id = b.id AND r.status = 'finished'
"""


@app.get("/api/bikes")
def list_bikes():
    with get_conn() as c:
        return rows(c.execute(BIKE_STATS_SQL + " GROUP BY b.id ORDER BY b.position, b.id"))


@app.get("/api/bikes/{bike_id}")
def get_bike(bike_id: int):
    with get_conn() as c:
        return one(c.execute(BIKE_STATS_SQL + " WHERE b.id=? GROUP BY b.id", (bike_id,)), "Moto")


@app.post("/api/bikes", status_code=201)
def create_bike(b: BikeIn):
    with get_conn() as c:
        pos = c.execute("SELECT COALESCE(MAX(position), -1) + 1 FROM bikes").fetchone()[0]
        cols = ", ".join(BIKE_FIELDS)
        qs = ", ".join("?" for _ in BIKE_FIELDS)
        cur = c.execute(
            f"INSERT INTO bikes ({cols}, position) VALUES ({qs}, ?)",
            [getattr(b, f) for f in BIKE_FIELDS] + [pos],
        )
        new_id = cur.lastrowid
    return get_bike(new_id)


@app.put("/api/bikes/{bike_id}")
def update_bike(bike_id: int, b: BikeIn):
    with get_conn() as c:
        sets = ", ".join(f"{f}=?" for f in BIKE_FIELDS)
        cur = c.execute(f"UPDATE bikes SET {sets} WHERE id=?", [getattr(b, f) for f in BIKE_FIELDS] + [bike_id])
        if cur.rowcount == 0:
            raise HTTPException(404, "Moto no encontrada")
    return get_bike(bike_id)


@app.delete("/api/bikes/{bike_id}", status_code=204)
def delete_bike(bike_id: int):
    with get_conn() as c:
        c.execute("DELETE FROM bikes WHERE id=?", (bike_id,))


class Reorder(BaseModel):
    ids: list[int]


@app.post("/api/bikes/reorder")
def reorder_bikes(body: Reorder):
    with get_conn() as c:
        for pos, bid in enumerate(body.ids):
            c.execute("UPDATE bikes SET position=? WHERE id=?", (pos, bid))
    return list_bikes()


# ---------------------------------------------------------------- circuits
class CircuitIn(BaseModel):
    name: str = Field(min_length=1)
    country: str = ""
    length_m: Optional[float] = None
    finish_lat: float
    finish_lon: float
    gate_radius_m: float = 30


@app.get("/api/circuits")
def list_circuits():
    with get_conn() as c:
        return rows(c.execute("""
            SELECT ci.*, COUNT(r.id) AS sessions, MIN(r.best_lap_ms) AS best_lap_ms
            FROM circuits ci LEFT JOIN rides r ON r.circuit_id = ci.id AND r.status='finished'
            GROUP BY ci.id ORDER BY ci.name"""))


@app.get("/api/circuits/{cid}")
def get_circuit(cid: int):
    with get_conn() as c:
        return one(c.execute("SELECT * FROM circuits WHERE id=?", (cid,)), "Circuito")


@app.post("/api/circuits", status_code=201)
def create_circuit(ci: CircuitIn):
    with get_conn() as c:
        cur = c.execute(
            "INSERT INTO circuits (name, country, length_m, finish_lat, finish_lon, gate_radius_m) VALUES (?,?,?,?,?,?)",
            (ci.name, ci.country, ci.length_m, ci.finish_lat, ci.finish_lon, ci.gate_radius_m),
        )
        new_id = cur.lastrowid
    return get_circuit(new_id)


@app.put("/api/circuits/{cid}")
def update_circuit(cid: int, ci: CircuitIn):
    with get_conn() as c:
        cur = c.execute(
            "UPDATE circuits SET name=?, country=?, length_m=?, finish_lat=?, finish_lon=?, gate_radius_m=? WHERE id=?",
            (ci.name, ci.country, ci.length_m, ci.finish_lat, ci.finish_lon, ci.gate_radius_m, cid),
        )
        if cur.rowcount == 0:
            raise HTTPException(404, "Circuito no encontrado")
    return get_circuit(cid)


@app.delete("/api/circuits/{cid}", status_code=204)
def delete_circuit(cid: int):
    with get_conn() as c:
        c.execute("DELETE FROM circuits WHERE id=?", (cid,))


# ---------------------------------------------------------------- rides
class PointIn(BaseModel):
    t: int
    lat: float
    lon: float
    alt: Optional[float] = None
    speed: Optional[float] = None
    lean: Optional[float] = None
    accuracy: Optional[float] = None


class RideStart(BaseModel):
    mode: Mode
    bike_id: Optional[int] = None
    circuit_id: Optional[int] = None
    title: str = ""


class RideUpdate(BaseModel):
    title: Optional[str] = None
    notes: Optional[str] = None
    bike_id: Optional[int] = None
    circuit_id: Optional[int] = None
    mode: Optional[Mode] = None


class PointsIn(BaseModel):
    points: list[PointIn]


MODE_LABEL = {"road": "Ruta", "circuit": "Circuito", "track": "Track day"}

RIDE_LIST_SQL = """
SELECT r.*, b.brand AS bike_brand, b.model AS bike_model, b.nickname AS bike_nickname,
       ci.name AS circuit_name, ci.finish_lat AS circuit_finish_lat, ci.finish_lon AS circuit_finish_lon,
       (SELECT COUNT(*) FROM laps l WHERE l.ride_id = r.id) AS laps_count
FROM rides r
LEFT JOIN bikes b ON b.id = r.bike_id
LEFT JOIN circuits ci ON ci.id = r.circuit_id
"""


@app.post("/api/rides", status_code=201)
def start_ride(body: RideStart):
    title = body.title or f"{MODE_LABEL[body.mode]} {datetime.now():%d/%m/%Y %H:%M}"
    with get_conn() as c:
        cur = c.execute(
            "INSERT INTO rides (title, mode, bike_id, circuit_id) VALUES (?,?,?,?)",
            (title, body.mode, body.bike_id, body.circuit_id),
        )
        rid = cur.lastrowid
    return get_ride(rid, include_points=False)


@app.post("/api/rides/{rid}/points")
def add_points(rid: int, body: PointsIn):
    with get_conn() as c:
        one(c.execute("SELECT id FROM rides WHERE id=?", (rid,)), "Recorrido")
        c.executemany(
            "INSERT INTO points (ride_id, t, lat, lon, alt, speed, lean, accuracy) VALUES (?,?,?,?,?,?,?,?)",
            [(rid, p.t, p.lat, p.lon, p.alt, p.speed, p.lean, p.accuracy) for p in body.points],
        )
        n = c.execute("SELECT COUNT(*) FROM points WHERE ride_id=?", (rid,)).fetchone()[0]
    return {"ride_id": rid, "points": n}


def _analyze(c, rid: int) -> None:
    ride = one(c.execute("SELECT * FROM rides WHERE id=?", (rid,)), "Recorrido")
    raw = rows(c.execute("SELECT * FROM points WHERE ride_id=? ORDER BY t", (rid,)))
    pts = [analysis.Pt(p["t"], p["lat"], p["lon"], p["alt"], p["speed"], p["lean"]) for p in raw]
    analysis.fill_speeds(pts)
    analysis.estimate_lean(pts)
    c.executemany("UPDATE points SET speed=?, lean=? WHERE id=?",
                  [(round(p.speed, 2), round(p.lean, 2), r["id"]) for p, r in zip(pts, raw)])
    s = analysis.summarize(pts)
    c.execute("DELETE FROM laps WHERE ride_id=?", (rid,))
    best = None
    if ride["circuit_id"] and ride["mode"] in ("circuit", "track"):
        ci = c.execute("SELECT * FROM circuits WHERE id=?", (ride["circuit_id"],)).fetchone()
        if ci:
            laps = analysis.detect_laps(pts, ci["finish_lat"], ci["finish_lon"], ci["gate_radius_m"])
            c.executemany(
                "INSERT INTO laps (ride_id, number, start_t, end_t, duration_ms, distance_m, max_speed, "
                "max_lean_left, max_lean_right) VALUES (?,?,?,?,?,?,?,?,?)",
                [(rid, l["number"], l["start_t"], l["end_t"], l["duration_ms"], l["distance_m"],
                  l["max_speed"], l["max_lean_left"], l["max_lean_right"]) for l in laps],
            )
            best = min((l["duration_ms"] for l in laps), default=None)
    c.execute(
        """UPDATE rides SET distance_m=?, duration_s=?, moving_s=?, max_speed=?, avg_speed=?,
           max_lean_left=?, max_lean_right=?, max_alt=?, min_alt=?, best_lap_ms=? WHERE id=?""",
        (s["distance_m"], s["duration_s"], s["moving_s"], s["max_speed"], s["avg_speed"],
         s["max_lean_left"], s["max_lean_right"], s["max_alt"], s["min_alt"], best, rid),
    )


@app.post("/api/rides/{rid}/finish")
def finish_ride(rid: int):
    with get_conn() as c:
        _analyze(c, rid)
        c.execute("UPDATE rides SET status='finished', ended_at=datetime('now') WHERE id=?", (rid,))
    return get_ride(rid)


@app.post("/api/rides/{rid}/reanalyze")
def reanalyze_ride(rid: int):
    with get_conn() as c:
        _analyze(c, rid)
    return get_ride(rid)


@app.get("/api/rides")
def list_rides(
    mode: Optional[Mode] = None,
    bike_id: Optional[int] = None,
    circuit_id: Optional[int] = None,
    limit: int = Query(200, le=1000),
):
    where, args = ["r.status='finished'"], []
    if mode:
        where.append("r.mode=?"); args.append(mode)
    if bike_id:
        where.append("r.bike_id=?"); args.append(bike_id)
    if circuit_id:
        where.append("r.circuit_id=?"); args.append(circuit_id)
    sql = RIDE_LIST_SQL + " WHERE " + " AND ".join(where) + " ORDER BY r.started_at DESC, r.id DESC LIMIT ?"
    with get_conn() as c:
        return rows(c.execute(sql, args + [limit]))


@app.get("/api/rides/compare")
def compare_rides(ids: str = Query(..., description="IDs separados por comas")):
    id_list = [int(x) for x in ids.split(",") if x.strip()]
    if len(id_list) < 2:
        raise HTTPException(400, "Selecciona al menos dos recorridos")
    return [get_ride(i) for i in id_list]


@app.get("/api/rides/{rid}")
def get_ride(rid: int, include_points: bool = True):
    with get_conn() as c:
        ride = one(c.execute(RIDE_LIST_SQL + " WHERE r.id=?", (rid,)), "Recorrido")
        ride["laps"] = rows(c.execute("SELECT * FROM laps WHERE ride_id=? ORDER BY number", (rid,)))
        if include_points:
            ride["points"] = rows(c.execute(
                "SELECT t, lat, lon, alt, speed, lean FROM points WHERE ride_id=? ORDER BY t", (rid,)))
    return ride


@app.patch("/api/rides/{rid}")
def update_ride(rid: int, body: RideUpdate):
    data = body.model_dump(exclude_unset=True)
    if data:
        with get_conn() as c:
            sets = ", ".join(f"{k}=?" for k in data)
            c.execute(f"UPDATE rides SET {sets} WHERE id=?", list(data.values()) + [rid])
            if "circuit_id" in data or "mode" in data:
                _analyze(c, rid)
    return get_ride(rid)


@app.delete("/api/rides/{rid}", status_code=204)
def delete_ride(rid: int):
    with get_conn() as c:
        c.execute("DELETE FROM rides WHERE id=?", (rid,))


@app.get("/api/rides/{rid}/export")
def export_ride(rid: int, format: Literal["gpx", "kml", "csv"] = "gpx"):
    ride = get_ride(rid)
    pts = ride["points"]
    safe = "".join(ch if ch.isalnum() or ch in "-_" else "_" for ch in ride["title"]) or f"ride_{rid}"
    if format == "gpx":
        body, mime = exporters.to_gpx(ride, pts), "application/gpx+xml"
    elif format == "kml":
        body, mime = exporters.to_kml(ride, pts), "application/vnd.google-earth.kml+xml"
    else:
        body, mime = exporters.to_csv(pts), "text/csv"
    return Response(body, media_type=mime,
                    headers={"Content-Disposition": f'attachment; filename="{safe}.{format}"'})


# ---------------------------------------------------------------- stats
@app.get("/api/stats")
def stats():
    with get_conn() as c:
        tot = dict(c.execute("""
            SELECT COUNT(*) AS rides, COALESCE(SUM(distance_m),0) AS distance_m,
                   COALESCE(SUM(moving_s),0) AS moving_s, COALESCE(MAX(max_speed),0) AS top_speed,
                   COALESCE(MAX(max_lean_left),0) AS top_lean_left,
                   COALESCE(MAX(max_lean_right),0) AS top_lean_right
            FROM rides WHERE status='finished'""").fetchone())
        tot["by_mode"] = rows(c.execute("""
            SELECT mode, COUNT(*) AS rides, COALESCE(SUM(distance_m),0) AS distance_m,
                   COALESCE(SUM(moving_s),0) AS moving_s, COALESCE(MAX(max_speed),0) AS top_speed
            FROM rides WHERE status='finished' GROUP BY mode"""))
        tot["monthly"] = rows(c.execute("""
            SELECT strftime('%Y-%m', started_at) AS month, COUNT(*) AS rides,
                   COALESCE(SUM(distance_m),0) AS distance_m
            FROM rides WHERE status='finished' GROUP BY month ORDER BY month DESC LIMIT 12"""))
        tot["best_laps"] = rows(c.execute("""
            SELECT ci.id AS circuit_id, ci.name AS circuit_name, MIN(r.best_lap_ms) AS best_lap_ms
            FROM rides r JOIN circuits ci ON ci.id = r.circuit_id
            WHERE r.status='finished' AND r.best_lap_ms IS NOT NULL GROUP BY ci.id ORDER BY ci.name"""))
        tot["last_ride"] = None
        last = c.execute(RIDE_LIST_SQL + " WHERE r.status='finished' ORDER BY r.started_at DESC, r.id DESC LIMIT 1").fetchone()
        if last:
            tot["last_ride"] = dict(last)
    return tot


@app.get("/api/health")
def health():
    return {"ok": True}
