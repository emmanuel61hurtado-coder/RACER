"""Rebuilds app/catalog/bikes.json from open data.

  Specifications: motorcycle infoboxes of English Wikipedia (CC BY-SA 4.0), one link per model
  Extra models:   Wikidata (CC0), name and link only
Run from backend/:  python tools/build_bikes.py [cache.json]   (takes a few minutes; cache.json / cache.csv keep the raw answers)
"""
import csv
import io
import json
import re
import sys
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "app" / "catalog" / "bikes.json"
UA = {"User-Agent": "bike-catalog-builder/1.0"}

BRANDS = """AJS|AJP|Aermacchi|Alta|Aprilia|Ariel|Arctic Cat|Bajaj|Benelli|Beta|Bimota|BMW|Boss Hoss|Bridgestone|Brough Superior|BSA|
Buell|Bultaco|Cagiva|CCM|CFMoto|Confederate|CZ|Daelim|Derbi|DKW|Ducati|Energica|Erik Buell Racing|Excelsior|Excelsior-Henderson|
Francis-Barnett|Fantic|Garelli|Gas Gas|Gilera|Greeves|Haojue|Harley-Davidson|Harris|Henderson|Hero|Hero Honda|Hesketh|Hodaka|Honda|
Horex|Husaberg|Husqvarna|Hyosung|Ideal Jawa|Indian|Italjet|Jawa|Kawasaki|Keeway|Kove|KTM|Kymco|Lambretta|Laverda|Lifan|LML|Loncin|
Magni|Mahindra|Maico|Malaguti|Mash|Matchless|Megola|Minsk|Mondial|Montesa|Morini|Moto Guzzi|Moto Morini|Motus|Münch|MV Agusta|MZ|
Norton|NSU|Ossa|Panther|Peugeot|PGO|Piaggio|QJMotor|Rickman|Royal Enfield|Rudge|Scott|Sherco|Simson|Sunbeam|Suzuki|SYM|Triumph|
TVS|Ural|Velocette|Vespa|Victory|Vincent|Vyrus|Yamaha|Yezdi|Zero|Zontes|Zündapp""".replace("\n", "").split("|")
BRANDS.sort(key=len, reverse=True)

FIELDS = {
    "production": "Producción", "model_year": "Año de modelo", "class": "Tipo", "engine": "Motor", "bore_stroke": "Diámetro x carrera",
    "compression": "Compresión", "power": "Potencia", "torque": "Par motor", "top_speed": "Velocidad máxima",
    "ignition": "Encendido", "transmission": "Transmisión", "frame": "Chasis", "suspension": "Suspensión",
    "brakes": "Frenos", "tires": "Neumáticos", "rake_trail": "Lanzamiento / avance", "wheelbase": "Distancia entre ejes",
    "length": "Longitud", "width": "Anchura", "height": "Altura", "seat_height": "Altura del asiento",
    "dry_weight": "Peso en seco", "wet_weight": "Peso en orden de marcha", "fuel_capacity": "Depósito",
    "oil_capacity": "Aceite", "fuel_consumption": "Consumo",
}


def get(url, accept=None):
    for _ in range(8):
        try:
            req = urllib.request.Request(url, headers={**UA, **({"Accept": accept} if accept else {})})
            return urllib.request.urlopen(req, timeout=120).read().decode("utf-8")
        except urllib.error.HTTPError as e:
            if e.code != 429:
                raise
            time.sleep(int(e.headers.get("Retry-After") or 20) + 5)
    raise SystemExit("demasiadas peticiones (429)")


def api(**k):
    return json.loads(get("https://en.wikipedia.org/w/api.php?" + urllib.parse.urlencode({**k, "format": "json", "formatversion": 2})))


def wiki_pages():
    pages, cont = [], {}
    while True:
        r = api(action="query", list="embeddedin", eititle="Template:Infobox motorcycle", einamespace=0, eilimit=500, **cont)
        pages += r["query"]["embeddedin"]
        if "continue" not in r:
            break
        cont = r["continue"]
    out = {}
    for i in range(0, len(pages), 50):
        ids = "|".join(str(p["pageid"]) for p in pages[i:i + 50])
        for p in api(action="query", pageids=ids, prop="revisions", rvprop="content", rvslots="main")["query"]["pages"]:
            out[p["title"]] = p["revisions"][0]["slots"]["main"]["content"]
        time.sleep(4)
    return out


def infobox(text):
    """Raw {field: wikitext} of the first motorcycle infobox."""
    m = re.search(r"\{\{\s*infobox[ _]motorcycle", text, re.I)
    if not m:
        return {}
    i, depth, start = m.start(), 0, m.end()
    while i < len(text):
        if text.startswith("{{", i):
            depth += 1
            i += 2
        elif text.startswith("}}", i):
            depth -= 1
            i += 2
            if depth == 0:
                break
        else:
            i += 1
    body = text[start:i - 2]
    parts, depth, last = [], 0, 0
    for j, ch in enumerate(body):
        if body.startswith(("{{", "[["), j):
            depth += 1
        elif body.startswith(("}}", "]]"), j):
            depth -= 1
        elif ch == "|" and depth <= 0:
            parts.append(body[last:j])
            last = j + 1
    parts.append(body[last:])
    out = {}
    for p in parts:
        k, eq, v = p.partition("=")
        if eq and v.strip():
            out[k.strip().lower().replace(" ", "_")] = v.strip()
    return out


SEPARATORS = {"-": "–", "–": "–", "to": "–", "x": "x", "×": "x", "by": "x", "/": "/", "and": " y ", "or": " / ", "+": "+"}


def template(m):
    args = [a.strip() for a in m.group(1).split("|")]
    name = args[0].lower()
    pos = [a for a in args[1:] if "=" not in a]
    if name in ("convert", "cvt"):
        out, i = "", 0
        while i < len(pos):
            out += pos[i]
            if i + 1 < len(pos) and pos[i + 1].lower() in SEPARATORS:
                out += SEPARATORS[pos[i + 1].lower()]
                i += 2
            else:
                unit = pos[i + 1] if i + 1 < len(pos) else ""
                return f"{out} {unit}"
        return out
    if name in ("ubl", "unbulleted list", "plainlist", "plain list", "flatlist", "bulleted list", "hlist"):
        return "; ".join(p for p in pos if p)
    if name in ("nowrap", "small", "nobr", "nbsp", "abbr", "lang"):
        return pos[-1] if name == "lang" and pos else pos[0] if pos else " "
    if name in ("frac", "fraction") and pos:
        return pos[0] if len(pos) == 1 else f"{pos[0]}/{pos[1]}"
    return ""


def clean(v):
    v = re.sub(r"<!--.*?-->", "", v, flags=re.S)
    v = re.sub(r"<ref[^>]*/>|<ref.*?</ref>", "", v, flags=re.S)
    v = re.sub(r"\[\[(?:File|Image):[^\]]*\]\]", "", v)
    v = re.sub(r"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]", r"\1", v)
    v = re.sub(r"\[https?://\S+\s*([^\]]*)\]", r"\1", v)
    for _ in range(6):
        n = re.sub(r"\{\{([^{}]*)\}\}", template, v)
        if n == v:
            break
        v = n
    v = re.sub(r"<br\s*/?>|</?li>|\n\s*\*", "; ", v, flags=re.I)
    v = re.sub(r"<[^>]+>|'{2,}|\{\||\|\}|\{\{|\}\}", "", v)
    v = v.replace("&nbsp;", " ").replace("&ndash;", "–").replace("&times;", "x").replace("&thinsp;", " ").replace("&amp;", "&")
    v = re.sub(r"\s+", " ", v)
    v = re.sub(r"(\s*;\s*)+", "; ", v).strip(" ;,*|")
    return v if len(v) <= 420 else v[:417].rsplit(" ", 1)[0] + "…"


def displacement(engine):
    # only an unambiguous number followed by cc; ranges and litres are left to the rider
    if len(re.findall(r"\d ?(?:cc|cm3|cm³)\b", engine, re.I)) > 1:
        return None
    m = re.search(r"(?<![\d–x/.,])(\d{2,4}(?:[.,]\d{3})?(?:\.\d+)?) ?(?:cc|cm3|cm³)\b", engine, re.I)
    if not m or re.search(r"\d\s*[–/]\s*" + re.escape(m.group(1)), engine):
        return None
    n = round(float(re.sub(r"[.,](?=\d{3}(?:\D|$))", "", m.group(1))))
    return n if 20 <= n <= 8300 else None


def split_brand(title, maker=""):
    for b in BRANDS:
        if title.lower().startswith(b.lower() + " ") and len(title) > len(b) + 1:
            return b, title[len(b) + 1:].strip()
    for b in BRANDS:
        if maker.lower().startswith(b.lower()):
            return b, title
    return None


def slug(s):
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+", "-", s).strip("-")


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    cache = Path(sys.argv[1]) if len(sys.argv) > 1 else None
    if cache and cache.exists():
        pages = json.loads(cache.read_text(encoding="utf-8"))
    else:
        pages = wiki_pages()
        if cache:
            cache.write_text(json.dumps(pages), encoding="utf-8")
    out, seen = [], set()

    def add(title, maker, specs, source, url):
        if re.search(r"list of|three-wheeler|three-wheeled|\bATC", title, re.I):
            return
        sb = split_brand(re.sub(r"\s*\((?:motorcycle|scooter)\)$", "", title), maker)
        if not sb:
            return
        key = slug(" ".join(sb))
        if not key or key in seen:
            return
        seen.add(key)
        item = dict(id=key, brand=sb[0], model=sb[1], specs=specs, source=source, url=url)
        cc = displacement(specs.get("Motor", ""))
        if cc:
            item["displacement"] = cc
        out.append(item)

    for title, text in pages.items():
        raw = infobox(text)
        specs = {}
        for k, label in FIELDS.items():
            v = clean(raw.get(k, ""))
            if v:
                specs[label] = v
        add(title, clean(raw.get("manufacturer", "")), specs, "Wikipedia",
            "https://en.wikipedia.org/wiki/" + urllib.parse.quote(title.replace(" ", "_"), safe="/()_,-"))
    wd = cache.with_suffix(".csv") if cache else None
    text = wd.read_text(encoding="utf-8") if wd and wd.exists() else get("https://query.wikidata.org/sparql?" + urllib.parse.urlencode({"query": """
        SELECT DISTINCT ?m ?l WHERE { {?m wdt:P31 wd:Q23866334} UNION {?m wdt:P279 wd:Q34493} UNION {?m wdt:P31 wd:Q34493} .
        ?m wdt:P176 ?b ; rdfs:label ?l FILTER(LANG(?l)="en") }"""}), "text/csv")
    if wd:
        wd.write_text(text, encoding="utf-8")
    rows = csv.DictReader(io.StringIO(text))
    for r in rows:
        add(r["l"], "", {}, "Wikidata", r["m"].replace("http://", "https://"))
    out.sort(key=lambda b: (b["brand"].lower(), b["model"].lower()))
    OUT.write_text(json.dumps(out, ensure_ascii=False, separators=(",", ":")).replace('},{"id"', '},\n{"id"'), encoding="utf-8")
    full = [b for b in out if len(b["specs"]) >= 5]
    print(len(out), "modelos,", len({b["brand"] for b in out}), "marcas,", len(full), "con ficha,",
          sum("displacement" in b for b in out), "con cilindrada")


if __name__ == "__main__":
    main()
