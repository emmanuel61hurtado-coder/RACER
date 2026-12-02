"""Ride analysis: distance, speed, lean angle and lap detection."""
from __future__ import annotations

import math
from dataclasses import dataclass

EARTH_R = 6371000.0
G = 9.81
MOVING_KMH = 3.0  # below this speed the rider counts as stopped
MAX_LEAN = 65.0
MAX_G = 2.5  # larger GPS-derived accelerations are position noise


def haversine(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = p2 - p1
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * EARTH_R * math.asin(math.sqrt(a))


def bearing(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dl = math.radians(lon2 - lon1)
    x = math.sin(dl) * math.cos(p2)
    y = math.cos(p1) * math.sin(p2) - math.sin(p1) * math.cos(p2) * math.cos(dl)
    return math.degrees(math.atan2(x, y)) % 360


@dataclass
class Pt:
    t: int  # epoch ms
    lat: float
    lon: float
    alt: float | None
    speed: float | None  # km/h
    lean: float | None  # degrees, negative = left, positive = right
    acc_lon: float | None = None  # g, + accelerating / - braking
    acc_lat: float | None = None  # g, + right / - left
    acc_vert: float | None = None  # g without gravity, + up; only the phone sensor can measure it


def fill_speeds(pts: list[Pt]) -> None:
    """Derive speed from positions where the device did not report it."""
    for i in range(1, len(pts)):
        if pts[i].speed is None:
            dt = (pts[i].t - pts[i - 1].t) / 1000
            d = haversine(pts[i - 1].lat, pts[i - 1].lon, pts[i].lat, pts[i].lon)
            pts[i].speed = (d / dt) * 3.6 if dt > 0 else 0.0
    if pts and pts[0].speed is None:
        pts[0].speed = pts[1].speed if len(pts) > 1 else 0.0


def estimate_lean(pts: list[Pt]) -> None:
    """Estimate lean from GPS where the sensor gave none: lean = atan(v * yaw_rate / g)."""
    n = len(pts)
    for i in range(n):
        if pts[i].lean is not None:
            continue
        if i == 0 or i >= n - 1:
            pts[i].lean = 0.0
            continue
        a, b, c = pts[i - 1], pts[i], pts[i + 1]
        if haversine(a.lat, a.lon, b.lat, b.lon) < 0.5 or haversine(b.lat, b.lon, c.lat, c.lon) < 0.5:
            pts[i].lean = 0.0
            continue
        h1 = bearing(a.lat, a.lon, b.lat, b.lon)
        h2 = bearing(b.lat, b.lon, c.lat, c.lon)
        dh = (h2 - h1 + 540) % 360 - 180  # signed turn, + = right
        dt = (c.t - a.t) / 2000
        if dt <= 0:
            pts[i].lean = 0.0
            continue
        v = (b.speed or 0) / 3.6
        yaw = math.radians(dh) / dt
        lean = math.degrees(math.atan(v * yaw / G))
        pts[i].lean = max(-MAX_LEAN, min(MAX_LEAN, lean))


def estimate_accel(pts: list[Pt]) -> str:
    """Fill longitudinal / lateral acceleration from GPS where the sensor gave none.

    Returns the source: "sensor", "gps" or "mixed". A vertical value marks sensor data.
    """
    sensor = 0
    for i, p in enumerate(pts):
        if p.acc_vert is not None:
            sensor += 1
            continue
        p.acc_lon = 0.0
        a, b = pts[max(0, i - 1)], pts[min(len(pts) - 1, i + 1)]
        dt = (b.t - a.t) / 1000
        if 0 < dt <= 6:
            g = ((b.speed or 0) - (a.speed or 0)) / 3.6 / dt / G
            p.acc_lon = max(-MAX_G, min(MAX_G, g))
        p.acc_lat = max(-MAX_G, min(MAX_G, math.tan(math.radians(p.lean or 0))))
    return "gps" if sensor == 0 else "sensor" if sensor == len(pts) else "mixed"


def summarize(pts: list[Pt]) -> dict:
    if not pts:
        return dict(distance_m=0, duration_s=0, moving_s=0, max_speed=0, avg_speed=0,
                    max_lean_left=0, max_lean_right=0, max_alt=None, min_alt=None,
                    max_accel=0, max_brake=0, max_lat_left=0, max_lat_right=0, max_vert=None)
    dist = 0.0
    moving = 0.0
    for i in range(1, len(pts)):
        d = haversine(pts[i - 1].lat, pts[i - 1].lon, pts[i].lat, pts[i].lon)
        dt = (pts[i].t - pts[i - 1].t) / 1000
        if (pts[i].speed or 0) >= MOVING_KMH and dt < 30:
            dist += d
            moving += dt
    duration = (pts[-1].t - pts[0].t) / 1000
    leans = [p.lean or 0 for p in pts]
    lon = [p.acc_lon or 0 for p in pts]
    lat = [p.acc_lat or 0 for p in pts]
    vert = [abs(p.acc_vert) for p in pts if p.acc_vert is not None]
    alts = [p.alt for p in pts if p.alt is not None]
    return dict(
        distance_m=round(dist, 1),
        duration_s=round(duration, 1),
        moving_s=round(moving, 1),
        max_speed=round(max(p.speed or 0 for p in pts), 1),
        avg_speed=round((dist / moving) * 3.6, 1) if moving > 0 else 0.0,
        max_lean_left=round(abs(min(0, min(leans))), 1),
        max_lean_right=round(max(0, max(leans)), 1),
        max_alt=max(alts) if alts else None,
        min_alt=min(alts) if alts else None,
        max_accel=round(max(0, max(lon)), 2),
        max_brake=round(abs(min(0, min(lon))), 2),
        max_lat_left=round(abs(min(0, min(lat))), 2),
        max_lat_right=round(max(0, max(lat)), 2),
        max_vert=round(max(vert), 2) if vert else None,
    )


def detect_laps(pts: list[Pt], finish_lat: float, finish_lon: float, radius: float,
                min_lap_s: float = 20.0) -> list[dict]:
    """A crossing is the closest point to the finish line in each pass through the gate."""
    crossings: list[int] = []
    inside = False
    best_i, best_d = -1, float("inf")
    for i, p in enumerate(pts):
        d = haversine(p.lat, p.lon, finish_lat, finish_lon)
        if d <= radius:
            inside = True
            if d < best_d:
                best_i, best_d = i, d
        elif inside:
            inside = False
            if not crossings or (pts[best_i].t - pts[crossings[-1]].t) / 1000 >= min_lap_s:
                crossings.append(best_i)
            best_i, best_d = -1, float("inf")
    if inside and best_i >= 0 and (not crossings or (pts[best_i].t - pts[crossings[-1]].t) / 1000 >= min_lap_s):
        crossings.append(best_i)

    laps = []
    for n in range(1, len(crossings)):
        seg = pts[crossings[n - 1]: crossings[n] + 1]
        s = summarize(seg)
        laps.append(dict(
            number=n,
            start_t=seg[0].t,
            end_t=seg[-1].t,
            duration_ms=seg[-1].t - seg[0].t,
            distance_m=s["distance_m"],
            max_speed=s["max_speed"],
            max_lean_left=s["max_lean_left"],
            max_lean_right=s["max_lean_right"],
        ))
    return laps
