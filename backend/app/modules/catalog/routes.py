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
def bikes(brand: str = "", q: str = "", limit: int = Query(600, ge=1, le=1000)):
    """Models of a brand and/or matching every word of q; without the full specifications."""
    words = q.lower().split()
    out = []
    for b in _bikes().values():
        name = f"{b['brand']} {b['model']}".lower()
        if (brand and b["brand"] != brand) or not all(w in name for w in words):
            continue
        out.append({"id": b["id"], "brand": b["brand"], "model": b["model"], "displacement": b.get("displacement"),
                    "production": b["specs"].get("Producción"), "specs_count": len(b["specs"])})
        if len(out) >= limit:
            break
    return out


@router.get("/bikes/{bike_id}")
def bike(bike_id: str):
    b = _bikes().get(bike_id)
    if b is None:
        raise HTTPException(404, "Modelo no encontrado en el catálogo")
    return b
