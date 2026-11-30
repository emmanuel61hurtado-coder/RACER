"""Physical model of the engine: which acoustic frequency to expect for a given RPM.

Definitions (crank frequency f_crank = rpm / 60):
  revs_per_cycle   = strokes / 2          (4-stroke: 2 revolutions, 2-stroke: 1)
  events_per_rev   = cylinders / revs_per_cycle
  f_cycle          = f_crank / revs_per_cycle      (one complete engine cycle)
  f_firing         = f_crank * events_per_rev      (average combustion rate)

With EVEN firing (equal crank angle between combustions: inline-4 flat-plane, triples,
singles, 360° twins...) the exhaust/intake pulses repeat every combustion, so the sound
is periodic at f_firing and its harmonics.  With UNEVEN firing (90° V-twins, 270° twins,
cross-plane fours...) the pattern only repeats once per cycle, so the true period is
f_cycle and energy appears at every multiple of f_cycle.

The estimator therefore searches over RPM using the *base order* (frequency of the
acoustic period divided by f_crank), never assuming that the loudest peak equals RPM.
"""
from __future__ import annotations

from dataclasses import dataclass, field

ARCHITECTURES = {
    "single": "Monocilíndrico",
    "parallel_twin": "Bicilíndrico en paralelo",
    "v_twin": "Bicilíndrico en V",
    "boxer_twin": "Bicilíndrico bóxer",
    "inline_triple": "Tricilíndrico en línea",
    "inline_four": "Tetracilíndrico en línea",
    "v_four": "V4",
    "inline_six": "Seis en línea",
    "other": "Otra",
}

# Documented firing intervals (crank degrees between combustions) for common layouts.
PRESETS = {
    "single_4t": {"cylinders": 1, "strokes": 4, "architecture": "single", "firing_intervals": "720"},
    "single_2t": {"cylinders": 1, "strokes": 2, "architecture": "single", "firing_intervals": "360"},
    "twin_180": {"cylinders": 2, "strokes": 4, "architecture": "parallel_twin", "firing_intervals": "180,540"},
    "twin_270": {"cylinders": 2, "strokes": 4, "architecture": "parallel_twin", "firing_intervals": "270,450"},
    "twin_360": {"cylinders": 2, "strokes": 4, "architecture": "parallel_twin", "firing_intervals": "360,360"},
    "v_twin_90": {"cylinders": 2, "strokes": 4, "architecture": "v_twin", "firing_intervals": "270,450"},
    "v_twin_45": {"cylinders": 2, "strokes": 4, "architecture": "v_twin", "firing_intervals": "315,405"},
    "boxer_twin": {"cylinders": 2, "strokes": 4, "architecture": "boxer_twin", "firing_intervals": "360,360"},
    "triple_240": {"cylinders": 3, "strokes": 4, "architecture": "inline_triple", "firing_intervals": "240,240,240"},
    "four_flatplane": {"cylinders": 4, "strokes": 4, "architecture": "inline_four",
                       "firing_order": "1-2-4-3", "firing_intervals": "180,180,180,180"},
    "four_crossplane": {"cylinders": 4, "strokes": 4, "architecture": "inline_four",
                        "firing_order": "1-3-2-4", "firing_intervals": "270,180,90,180"},
    "v4_90": {"cylinders": 4, "strokes": 4, "architecture": "v_four", "firing_intervals": "90,200,90,340"},
    "six_inline": {"cylinders": 6, "strokes": 4, "architecture": "inline_six",
                   "firing_order": "1-5-3-6-2-4", "firing_intervals": "120,120,120,120,120,120"},
}


@dataclass
class EngineModel:
    cylinders: int
    strokes: int
    firing_intervals: list[float] = field(default_factory=list)
    idle_rpm: float | None = None
    redline_rpm: float | None = None
    max_rpm: float | None = None

    @classmethod
    def from_profile(cls, p: dict) -> "EngineModel":
        intervals = []
        for x in str(p.get("firing_intervals") or "").replace(";", ",").split(","):
            x = x.strip()
            if x:
                intervals.append(float(x))
        return cls(
            cylinders=int(p.get("cylinders") or 1),
            strokes=int(p.get("strokes") or 4),
            firing_intervals=intervals,
            idle_rpm=p.get("idle_rpm"),
            redline_rpm=p.get("redline_rpm"),
            max_rpm=p.get("max_rpm"),
        )

    @property
    def revs_per_cycle(self) -> float:
        return self.strokes / 2

    @property
    def events_per_rev(self) -> float:
        return self.cylinders / self.revs_per_cycle

    @property
    def even_firing(self) -> bool:
        """Unknown intervals are treated as even only for singles; otherwise we keep the
        conservative cycle-based model, which also contains the firing harmonics."""
        if self.firing_intervals:
            return max(self.firing_intervals) - min(self.firing_intervals) < 1.0
        return self.cylinders == 1

    @property
    def base_order(self) -> float:
        """Acoustic period expressed in crank orders."""
        return self.events_per_rev if self.even_firing else 1 / self.revs_per_cycle

    @property
    def firing_order_hz_factor(self) -> float:
        return self.events_per_rev

    def rpm_range(self) -> tuple[float, float]:
        low = 0.6 * self.idle_rpm if self.idle_rpm else 600.0
        top = self.max_rpm or self.redline_rpm or 16000.0
        return max(300.0, low), top * 1.05

    def base_hz(self, rpm: float) -> float:
        return rpm / 60.0 * self.base_order

    def rpm_from_base_hz(self, hz: float) -> float:
        return hz * 60.0 / self.base_order

    def firing_hz(self, rpm: float) -> float:
        return rpm / 60.0 * self.events_per_rev

    def describe(self) -> dict:
        return {
            "cylinders": self.cylinders,
            "strokes": self.strokes,
            "even_firing": self.even_firing,
            "events_per_rev": self.events_per_rev,
            "base_order": self.base_order,
            "rpm_search_range": [round(v) for v in self.rpm_range()],
        }
