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

CREATE TABLE IF NOT EXISTS users (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    email TEXT NOT NULL UNIQUE COLLATE NOCASE,
    password_hash TEXT NOT NULL,
    name TEXT NOT NULL DEFAULT 'Rider',
    nickname TEXT NOT NULL DEFAULT '',
    country TEXT NOT NULL DEFAULT '',
    units TEXT NOT NULL DEFAULT 'metric',
    auto_pause INTEGER NOT NULL DEFAULT 1,
    voice_feedback INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL DEFAULT (datetime('now')),
    token_version INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS auth_codes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    purpose TEXT NOT NULL CHECK (purpose IN ('verify', 'reset')),
    code_hash TEXT NOT NULL,
    created_at REAL NOT NULL,
    expires_at REAL NOT NULL,
    attempts INTEGER NOT NULL DEFAULT 0,
    used INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_auth_codes_user ON auth_codes(user_id, purpose);

-- Engine Intelligence ------------------------------------------------------
CREATE TABLE IF NOT EXISTS engine_profiles (
    bike_id INTEGER PRIMARY KEY REFERENCES bikes(id) ON DELETE CASCADE,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    cylinders INTEGER NOT NULL DEFAULT 4,
    architecture TEXT NOT NULL DEFAULT 'inline',
    strokes INTEGER NOT NULL DEFAULT 4 CHECK (strokes IN (2, 4)),
    firing_order TEXT NOT NULL DEFAULT '',
    firing_intervals TEXT NOT NULL DEFAULT '',
    idle_rpm INTEGER,
    redline_rpm INTEGER,
    max_rpm INTEGER,
    exhaust TEXT NOT NULL DEFAULT '',
    exhaust_notes TEXT NOT NULL DEFAULT '',
    reference_notes TEXT NOT NULL DEFAULT '',
    updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS engine_sessions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    bike_id INTEGER REFERENCES bikes(id) ON DELETE SET NULL,
    label TEXT NOT NULL DEFAULT '',
    condition TEXT NOT NULL DEFAULT '',
    phone_model TEXT NOT NULL DEFAULT '',
    mic_position TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (datetime('now')),
    duration_s REAL NOT NULL DEFAULT 0,
    sample_rate INTEGER NOT NULL DEFAULT 0,
    audio_path TEXT,
    reference_rpm REAL,
    reference_source TEXT NOT NULL DEFAULT '',
    profile_snapshot TEXT NOT NULL DEFAULT '{}',
    audio_json TEXT NOT NULL DEFAULT '{}',
    vibration_json TEXT,
    estimate_rpm REAL,
    estimate_freq_hz REAL,
    estimate_method TEXT,
    estimate_status TEXT NOT NULL DEFAULT 'unavailable',
    estimate_confidence REAL,
    quality_score REAL,
    algorithm_version TEXT NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS engine_estimates (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    session_id INTEGER NOT NULL REFERENCES engine_sessions(id) ON DELETE CASCADE,
    t_s REAL NOT NULL,
    rpm REAL,
    freq_hz REAL,
    method TEXT NOT NULL,
    confidence REAL NOT NULL,
    quality REAL NOT NULL,
    status TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_estimates_session ON engine_estimates(session_id, t_s);

CREATE TABLE IF NOT EXISTS validation_runs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    created_at TEXT NOT NULL DEFAULT (datetime('now')),
    algorithm_version TEXT NOT NULL,
    metrics_json TEXT NOT NULL,
    calibration_json TEXT NOT NULL
);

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


def _add_column(conn, table: str, column: str, decl: str) -> None:
    cols = {r["name"] for r in conn.execute(f"PRAGMA table_info({table})")}
    if column not in cols:
        conn.execute(f"ALTER TABLE {table} ADD COLUMN {column} {decl}")


def init_db() -> None:
    DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    with get_conn() as conn:
        conn.executescript(SCHEMA)
        conn.execute("INSERT OR IGNORE INTO profile (id) VALUES (1)")
        # multi-user migration: rows created before login existed have user_id NULL
        for table in ("bikes", "circuits", "rides"):
            _add_column(conn, table, "user_id", "INTEGER REFERENCES users(id) ON DELETE CASCADE")
        _add_column(conn, "bikes", "catalog_id", "TEXT NOT NULL DEFAULT ''")
        for col in ("acc_lon", "acc_lat", "acc_vert"):
            _add_column(conn, "points", col, "REAL")
        for col in ("max_accel", "max_brake", "max_lat_left", "max_lat_right", "max_vert"):
            _add_column(conn, "rides", col, "REAL")
        _add_column(conn, "rides", "acc_source", "TEXT")  # NULL = recorded before acceleration existed
        # accounts created before email verification existed stay usable
        cols = {r["name"] for r in conn.execute("PRAGMA table_info(users)")}
        if "token_version" not in cols:
            conn.execute("ALTER TABLE users ADD COLUMN token_version INTEGER NOT NULL DEFAULT 0")
        if "email_verified" not in cols:
            conn.execute("ALTER TABLE users ADD COLUMN email_verified INTEGER NOT NULL DEFAULT 0")
            conn.execute("UPDATE users SET email_verified=1")
        if conn.execute("SELECT COUNT(*) FROM circuits").fetchone()[0] == 0:
            conn.executemany(
                "INSERT INTO circuits (name, country, length_m, finish_lat, finish_lon) VALUES (?,?,?,?,?)",
                SEED_CIRCUITS,
            )


def setup_new_user(conn, user_id: int) -> None:
    """First user inherits the data recorded before accounts existed; everyone else gets the seed circuits."""
    first = conn.execute("SELECT COUNT(*) FROM users").fetchone()[0] == 1
    if first:
        for table in ("bikes", "circuits", "rides"):
            conn.execute(f"UPDATE {table} SET user_id=? WHERE user_id IS NULL", (user_id,))
        old = conn.execute("SELECT * FROM profile WHERE id=1").fetchone()
        if old:
            conn.execute(
                "UPDATE users SET nickname=?, country=?, units=?, auto_pause=?, voice_feedback=? WHERE id=?",
                (old["nickname"], old["country"], old["units"], old["auto_pause"], old["voice_feedback"], user_id),
            )
    if conn.execute("SELECT COUNT(*) FROM circuits WHERE user_id=?", (user_id,)).fetchone()[0] == 0:
        conn.executemany(
            "INSERT INTO circuits (name, country, length_m, finish_lat, finish_lon, user_id) VALUES (?,?,?,?,?,?)",
            [(*c, user_id) for c in SEED_CIRCUITS],
        )
