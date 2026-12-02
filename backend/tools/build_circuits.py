"""Rebuilds app/catalog/circuits.json from public data.

  2026 calendar:      motogp.com event data (official name, length, corners of the motorcycle layout)
  MotoGP circuits:    English Wikipedia (list of Grand Prix circuits, page coordinates, infobox) - CC BY-SA 4.0
  Colombian circuits: OpenStreetMap contributors (ODbL), ways listed in COLOMBIA
Coordinates locate the venue; they are NOT the start/finish line, which the rider sets on the map.
Run from backend/:  python tools/build_circuits.py
"""
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "app" / "catalog" / "circuits.json"
UA = {"User-Agent": "circuit-catalog-builder/1.0"}

# venues mapped in OpenStreetMap that are paved and intended for motor racing: (way id, name, place, lat, lon, kind)
COLOMBIA = [
    (60009149, "Autódromo de Tocancipá", "Tocancipá, Cundinamarca", 4.9613651, -73.9450024, "Autódromo"),
    (907065556, "Autódromo Central Park", "Bello, Antioquia", 6.3306691, -75.5466437, "Autódromo"),
    (1533048333, "Autódromo XRP", "Cajicá, Cundinamarca", 4.9545078, -74.0201928, "Autódromo"),
    (314778659, "Pista de velocidad Felipe Rojas", "Manizales, Caldas", 5.0324484, -75.4788128, "Pista de velocidad"),
    (460190295, "Circuito Alto del Río", "Quindío", 4.5390663, -75.6477578, "Circuito"),
    (89181250, "Autódromo - Piques Cuarto de Milla", "Atlántico", 10.9138069, -75.022919, "Piques (recta)"),
]


def api(**k):
    k.update(format="json", formatversion=2)
    return get("https://en.wikipedia.org/w/api.php?" + urllib.parse.urlencode(k))


def get(url):
    for _ in range(8):
        try:
            return json.load(urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=90))
        except urllib.error.HTTPError as e:
            if e.code != 429:
                raise
            time.sleep(int(e.headers.get("Retry-After") or 20) + 5)
    raise SystemExit("demasiadas peticiones (429)")


def coord_in(text):
    """First {{coord}} of the page, used when the API has none."""
    m = re.search(r"\{\{[Cc]oord\|([^}]*)", text)
    if not m:
        return {}
    a = [x.strip() for x in m.group(1).split("|")]
    try:
        i = next(k for k, x in enumerate(a) if x in ("N", "S"))
        j = next(k for k, x in enumerate(a) if x in ("E", "W"))
        dec = lambda p: sum(float(x) / 60 ** n for n, x in enumerate(p))
        return dict(lat=round(dec(a[:i]) * (-1 if a[i] == "S" else 1), 6),
                    lon=round(dec(a[i + 1:j]) * (-1 if a[j] == "W" else 1), 6))
    except (StopIteration, ValueError, IndexError):
        try:
            return dict(lat=float(a[0]), lon=float(a[1]))
        except (ValueError, IndexError):
            return {}


def far(a, b, lat, lon):
    """Rough degrees distance, enough to match a venue."""
    return 9 if a is None or lat is None else abs(a - lat) + abs(b - lon)


def official():
    out = []
    for e in get("https://api.motogp.pulselive.com/motogp/v1/events?seasonYear=2026"):
        if e.get("kind") != "GP":
            continue
        c, t = e["circuit"], e["circuit"]["track"]
        out.append(dict(name=c["name"], country=c["country"], city=c.get("city") or "", lat=float(c["lat"]),
                        lon=float(c["lng"]), length_m=int(t["lenght"]), track=t))
    return out


# official venues whose published position is not at the track, or whose Wikipedia page has no coordinates
MATCH = {"Le Mans": "Bugatti Circuit", "Pertamina Mandalika International Circuit": "Mandalika International Street Circuit",
         "Phillip Island": "Phillip Island Grand Prix Circuit"}
# the first length in these infoboxes is the oval, not the motorcycle layout
OVALS = {"Indianapolis Motor Speedway", "Daytona International Speedway"}


def batches(titles, **k):
    """{requested title: page} following redirects."""
    out = {}
    for i in range(0, len(titles), 20):
        chunk = titles[i:i + 20]
        q = api(action="query", titles="|".join(chunk), redirects=1, **k)["query"]
        alias = {t: t for t in chunk}
        for m in q.get("normalized", []) + q.get("redirects", []):
            for t, v in alias.items():
                if v == m["from"]:
                    alias[t] = m["to"]
        pages = {p["title"]: p for p in q["pages"]}
        for t, v in alias.items():
            out[t] = pages.get(v, {})
    return out


def length_m(text):
    """Longest-standing convention: first non-empty length_km (or length_mi) in the infobox."""
    m = re.search(r"\|\s*length_km\d*\s*=\s*([\d.,]+)", text)
    if m:
        return round(float(m.group(1).replace(",", "")) * 1000)
    m = re.search(r"\|\s*length_mi\d*\s*=\s*([\d.,]+)", text)
    return round(float(m.group(1).replace(",", "")) * 1609.344) if m else None


def main():
    w = api(action="parse", page="List of Grand Prix motorcycle circuits", prop="wikitext")["parse"]["wikitext"]
    table = w[w.index("wikitable sortable"):]
    table = table[:table.index("\n|}")]
    found = []
    for row in re.split(r"\n\|-", table)[1:]:
        cells = [c for c in re.split(r"\n\|", row) if c.strip()]
        if not cells or "[[" not in cells[0] or re.search(r"flagicon|Grand Prix\|?\]\]|File:|border|[a-z] Grand Prix\]", cells[0]):
            continue
        m = re.search(r"\[\[([^\]|]+)(?:\|([^\]]+))?\]\]", cells[0])
        if not m:
            continue
        flag = re.search(r"\{\{[Ff]lag(?:icon|deco)?\|([^}|]+)", row)
        place = re.search(r"\[\[([^\]|]+)(?:\|([^\]]+))?\]\]", cells[3]) if len(cells) > 3 else None
        found.append(dict(page=m.group(1), name=m.group(2) or m.group(1), current="✔" in cells[0],
                          future=bool(re.search(r"'\s*\*", cells[0])) and "✔" not in cells[0],
                          flag=flag.group(1).strip() if flag else "",
                          place=(place.group(2) or place.group(1)) if place else ""))
    titles = [f["page"] for f in found]
    coord = batches(titles, prop="coordinates", colimit=50)
    text = batches(titles, prop="revisions", rvprop="content", rvslots="main")
    out = []
    gps = official()
    for f in found:
        c = (coord.get(f["page"], {}).get("coordinates") or [{}])[0]
        rev = text.get(f["page"], {}).get("revisions")
        body = rev[0]["slots"]["main"]["content"] if rev else ""
        c = c or coord_in(body)
        country = ""
        m = re.search(r"\|\s*(?:L|l)ocation\s*=\s*([^\n]+)", body)
        if m:
            loc = re.sub(r"<ref.*?(/>|</ref>)|\{\{[^}]*\}\}|<[^>]+>", " ", m.group(1))
            loc = re.sub(r"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]", r"\1", loc)
            country = re.sub(r"\s+", " ", loc).strip(" ,")
        gp = next((g for g in gps if MATCH.get(g["name"]) == f["page"]
                   or (g["name"] not in MATCH and far(g["lat"], g["lon"], c.get("lat"), c.get("lon")) < 0.06)), None)
        if gp:
            gps.remove(gp)
            t = gp["track"]
            lat, lon = (c["lat"], c["lon"]) if c else (gp["lat"], gp["lon"])
            out.append(dict(name=gp["name"], location=", ".join(x for x in (gp["city"], gp["country"]) if x),
                            flag=gp["country"], group="motogp", length_m=gp["length_m"], lat=lat, lon=lon,
                            corners_left=t.get("left_corners"), corners_right=t.get("right_corners"),
                            straight_m=t.get("longest_straight"), width_m=t.get("width"),
                            source="MotoGP.com", url="https://www.motogp.com/en/calendar"))
            continue
        out.append(dict(name=f["name"], location=country or f["place"], flag=f["flag"],
                        group="motogp_future" if f["future"] else "motogp_historic",
                        length_m=None if f["page"] in OVALS else length_m(body), lat=c.get("lat"), lon=c.get("lon"),
                        source="Wikipedia", url="https://en.wikipedia.org/wiki/" + f["page"].replace(" ", "_")))
    if gps:
        raise SystemExit(f"sin emparejar: {[g['name'] for g in gps]}")
    for way, name, place, lat, lon, kind in COLOMBIA:
        out.append(dict(name=name, location=f"{place}, Colombia", flag="Colombia", group="colombia", kind=kind,
                        length_m=None, lat=lat, lon=lon, source="OpenStreetMap",
                        url=f"https://www.openstreetmap.org/way/{way}"))
    OUT.write_text(json.dumps(out, ensure_ascii=False, indent=1), encoding="utf-8")
    sys.stdout.reconfigure(encoding="utf-8")
    for o in out:
        print(o["group"], "|", o["name"], "|", o["location"], "|", o["flag"], "|", o["length_m"], o["lat"], o["lon"])


if __name__ == "__main__":
    main()
