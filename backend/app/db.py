"""SQLite storage for RACER."""
import os
import sqlite3
from contextlib import contextmanager
from pathlib import Path

DB_PATH = Path(os.environ.get("RACER_DB", Path(__file__).resolve().parent.parent / "racer.db"))

SCHEMA = """
PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS profile (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    name TEXT NOT NULL DEFAULT 'Rider',
    nickname TEXT NOT NULL DEFAULT '',
    country TEXT NOT NULL DEFAULT '',
    units TEXT NOT NULL DEFAULT 'metric',
    auto_pause INTEGER NOT NULL DEFAULT 1,
    voice_feedback INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS bikes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    brand TEXT NOT NULL,
    model TEXT NOT NULL,
    year INTEGER,
    nickname TEXT NOT NULL DEFAULT '',
    displacement INTEGER,
    front_tyre TEXT NOT NULL DEFAULT '',
    rear_tyre TEXT NOT NULL DEFAULT '',
    front_size TEXT NOT NULL DEFAULT '',
    rear_size TEXT NOT NULL DEFAULT '',
    road_front_pressure REAL,
    road_rear_pressure REAL,
    track_front_pressure REAL,
    track_rear_pressure REAL,
    color TEXT NOT NULL DEFAULT '#E10600',
    position INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS circuits (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    country TEXT NOT NULL DEFAULT '',
    length_m REAL,
    finish_lat REAL NOT NULL,
    finish_lon REAL NOT NULL,
    gate_radius_m REAL NOT NULL DEFAULT 30
);

CREATE TABLE IF NOT EXISTS rides (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    title TEXT NOT NULL DEFAULT '',
    mode TEXT NOT NULL CHECK (mode IN ('road', 'circuit', 'track')),
    bike_id INTEGER REFERENCES bikes(id) ON DELETE SET NULL,
    circuit_id INTEGER REFERENCES circuits(id) ON DELETE SET NULL,
    notes TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'recording',
    started_at TEXT NOT NULL DEFAULT (datetime('now')),
    ended_at TEXT,
    distance_m REAL NOT NULL DEFAULT 0,
    duration_s REAL NOT NULL DEFAULT 0,
    moving_s REAL NOT NULL DEFAULT 0,
    max_speed REAL NOT NULL DEFAULT 0,
    avg_speed REAL NOT NULL DEFAULT 0,
    max_lean_left REAL NOT NULL DEFAULT 0,
    max_lean_right REAL NOT NULL DEFAULT 0,
    max_alt REAL,
    min_alt REAL,
    best_lap_ms INTEGER
);

CREATE TABLE IF NOT EXISTS points (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ride_id INTEGER NOT NULL REFERENCES rides(id) ON DELETE CASCADE,
    t INTEGER NOT NULL,
    lat REAL NOT NULL,
    lon REAL NOT NULL,
    alt REAL,
    speed REAL,
    lean REAL,
    accuracy REAL
);
CREATE INDEX IF NOT EXISTS idx_points_ride ON points(ride_id, t);

CREATE TABLE IF NOT EXISTS laps (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ride_id INTEGER NOT NULL REFERENCES rides(id) ON DELETE CASCADE,
    number INTEGER NOT NULL,
    start_t INTEGER NOT NULL,
    end_t INTEGER NOT NULL,
    duration_ms INTEGER NOT NULL,
    distance_m REAL NOT NULL,
    max_speed REAL NOT NULL,
    max_lean_left REAL NOT NULL,
    max_lean_right REAL NOT NULL
);
"""

# Approximate start/finish coordinates; editable from the app.
SEED_CIRCUITS = [
    ("Mugello", "Italia", 5245, 43.99755, 11.37195),
    ("Misano", "Italia", 4226, 43.96175, 12.68380),
    ("Jerez - Ángel Nieto", "España", 4423, 36.70850, -6.03380),
    ("Ricardo Tormo (Valencia)", "España", 4005, 39.48770, -0.63080),
    ("Barcelona-Catalunya", "España", 4657, 41.57010, 2.26110),
    ("TT Circuit Assen", "Países Bajos", 4542, 52.96200, 6.52350),
    ("Autódromo de Tocancipá", "Colombia", 2725, 4.95870, -73.95200),
]


def connect() -> sqlite3.Connection:
    conn = sqlite3.connect(DB_PATH, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    return conn


@contextmanager
def get_conn():
    conn = connect()
    try:
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def init_db() -> None:
    with get_conn() as conn:
        conn.executescript(SCHEMA)
        conn.execute("INSERT OR IGNORE INTO profile (id) VALUES (1)")
        if conn.execute("SELECT COUNT(*) FROM circuits").fetchone()[0] == 0:
            conn.executemany(
                "INSERT INTO circuits (name, country, length_m, finish_lat, finish_lon) VALUES (?,?,?,?,?)",
                SEED_CIRCUITS,
            )
