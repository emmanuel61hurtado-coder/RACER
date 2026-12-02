"""Read-only catalogs of race tracks and motorcycles (files built by backend/tools)."""
from __future__ import annotations

import json
from functools import lru_cache
from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException, Query

from ...core.deps import current_user

router = APIRouter(prefix="/api/catalog", tags=["catalog"], dependencies=[Depends(current_user)])
DIR = Path(__file__).resolve().parents[2] / "catalog"


@lru_cache
def _circuits() -> list[dict]:
    return json.loads((DIR / "circuits.json").read_text(encoding="utf-8"))


@lru_cache
def _bikes() -> dict[str, dict]:
    return {b["id"]: b for b in json.loads((DIR / "bikes.json").read_text(encoding="utf-8"))}


def _specs(b: dict) -> dict:
    """The entry holding the specifications: the model itself or the Wikipedia model it belongs to."""
    return _bikes().get(b.get("specs_id", ""), b)


def _span(b: dict) -> list | None:
    years = [v for v in b.get("years", {}).values() if v]
    if not years:
        return None
    ends = [v[1] for v in years if v[1]]
    return [min(v[0] for v in years), max(ends) if ends else None]


@router.get("/circuits")
def circuits():
    return _circuits()


@router.get("/brands")
def brands():
    count: dict[str, int] = {}
    for b in _bikes().values():
        count[b["brand"]] = count.get(b["brand"], 0) + 1
    return [{"brand": k, "models": n} for k, n in sorted(count.items(), key=lambda x: x[0].lower())]


@router.get("/bikes")
def bikes(brand: str = "", q: str = "", region: str = "", recent: bool = False, limit: int = Query(600, ge=1, le=6000)):
    """Models of a brand and/or matching every word of q; without the full specifications."""
    words = q.lower().split()
    out = []
    for b in _bikes().values():
        name = f"{b['brand']} {b['model']} {b.get('code', '')}".lower()
        if (region and region not in b.get("regions", [])) or (recent and not b.get("recent")):
            continue
        if (brand and b["brand"] != brand) or not all(w in name for w in words):
            continue
        out.append({"id": b["id"], "brand": b["brand"], "model": b["model"], "displacement": b.get("displacement"),
                    "production": b["specs"].get("Producción"), "specs_count": len(_specs(b)["specs"]),
                    "code": b.get("code"), "years": _span(b), "regions": b.get("regions", []),
                    "recent": b.get("recent", False)})
        if len(out) >= limit:
            break
    return out


@router.get("/bikes/{bike_id}")
def bike(bike_id: str):
    b = _bikes().get(bike_id)
    if b is None:
        raise HTTPException(404, "Modelo no encontrado en el catálogo")
    s = _specs(b)
    out = {**b, "specs": s["specs"]}
    if s is not b:
        out["specs_url"] = s["url"]
    return out
