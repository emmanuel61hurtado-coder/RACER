"""Adds official vehicle-registry references to app/catalog/bikes.json (run build_bikes.py first).

  EU: RDW, Netherlands vehicle register (public domain): commercial name, type code (e.g. RP05), first-registration years
  US: NHTSA vPIC (public): models by model year from 2010. It keeps discontinued models open up to 2027, so an
      open end is stored as null and never counts as a current model
  CO: Risaralda and Boyacá vehicle registers on datos.gov.co (CC BY-SA 4.0): line, model years, displacement
Only grouped counts are requested: no plates and no owners.
Run from backend/:  python tools/build_bikes_registry.py <cache dir>
"""
import datetime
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
RDW = "https://opendata.rdw.nl/resource/m9d7-ebf2.json"
CO = {"x9pp-pcn5": "Risaralda", "em3d-hmim": "Boyacá"}
US_YEARS = range(2010, 2028)
LINK = {"EU": "https://opendata.rdw.nl/resource/m9d7-ebf2", "US": "https://vpic.nhtsa.dot.gov/api/",
        "CO": "https://www.datos.gov.co/d/x9pp-pcn5"}

# brands offered in the app besides the ones already in bikes.json
BRANDS = """Adiva|Aeon|Agrale|AGM|Atala|ATK|Ayco|Baotian|Benda|Brixton|Bucci|Cannondale|Ceronte|CPI|Cyclone|CZ|Daelim|Derbi|Dnepr|
EBR|Endress|Energica|Fantic|Fosti|FYM|Garelli|Gas Gas|Generic|GTS|Heinkel|Hercules|HM|Horwin|Husaberg|IMR|Iva|Itteco|Jialing|Jincheng|
Kayak|Keeway|Kosmos|Kove|Kreidler|La Souris|Lambretta|Lifan|LML|Macbor|Maico|Malanca|Malcor|Mash|Maxxon|MBK|Moto Morini|Motobecane|Mutt|
Niu|Nitro|Peraves|PGO|Puch|QJMotor|Qingqi|Rieju|Sachs|Sasy|Scatto|Segway|Senzo|SFM|Sherco|Sigma|Silence|Skyteam|Solex|Sparta|Stark|
Super Soco|Surron|SWM|TGB|TM Racing|Tokaido|Tomos|Turbho|United Motors|Ural|Vectrix|Vento|Victory|Vmoto|Voge|Vor|Voxan|Winking|Yadea|Zero|
Znen|Zongshen|Zontes|Zündapp|AKT|Auteco|Hero|TVS|Bajaj|LiveWire|Can-Am|AJP|Beta|KSR|Combat""".replace("\n", "").split("|")

ALIAS = {
    "HARLEYDAVIDSON": "Harley-Davidson", "INDIANMOTORCYCLE": "Indian", "ZEROMOTORCYCLES": "Zero", "ZEROBIKES": "Zero",
    "FANTICMOTOR": "Fantic", "SURRON": "Surron", "ZUENDAPP": "Zündapp", "MVAGUSTA": "MV Agusta", "ENFIELD": "Royal Enfield",
    "MOTOGUZZIOFPIAGGIOC": "Moto Guzzi", "MOTOGUZZIDIPIAGGIOC": "Moto Guzzi", "VICTORYMOTORCYCLESDIVIS": "Victory",
    "VICTORYPOLARISINDINC": "Victory", "HYOSUNGMOTORSMACHINERY": "Hyosung", "HYOSUNGMOTORS": "Hyosung", "NORTONMOTORCYCLES": "Norton",
    "TMMOTO": "TM Racing", "TMRACING": "TM Racing", "SACHSFAHRZUMOTORTECH": "Sachs", "SACHSBIKE": "Sachs", "SFMGMBH": "SFM",
    "VINCENTHRD": "Vincent", "MOTOLAVERDA": "Laverda", "BISANLIFAN": "Lifan", "AUTECOBAJAJ": "Bajaj", "AUTECOKYMCO": "Kymco",
    "AKTSYM": "SYM", "AKTVOGE": "Voge", "VOGEPRO": "Voge", "UM": "United Motors", "LAMBRETA": "Lambretta", "APPIAGGIO": "Piaggio",
    "SACHSBIKES": "Sachs", "MONTESAHONDA": "Montesa", "AUTECOVICTORY": "Victory (Auteco)", "BUELLEBR": "Buell",
    "ERIKBUELLRACING": "EBR", "STARKFUTURE": "Stark", "AERMACCHIHDAVIDSON": "Aermacchi", "ENDRESSEMR": "Endress",
}
# in Colombia "Victory" is Auteco's brand, unrelated to the American one
CO_ALIAS = {"VICTORY": "Victory (Auteco)"}
US_MAKES = ["Aprilia", "Benelli", "Beta", "BMW", "Buell", "Can-Am", "CFMoto", "Ducati", "Energica", "Gas Gas", "Harley-Davidson",
            "Honda", "Husaberg", "Husqvarna", "Hyosung", "Indian", "Kawasaki", "KTM", "Kymco", "LiveWire", "Moto Guzzi", "MV Agusta",
            "Norton", "Piaggio", "Royal Enfield", "Sherco", "Suzuki", "SWM", "SYM", "Triumph", "Vespa", "Victory", "Yamaha", "Zero"]
NOT_BIKES = re.compile(r"TRX|FourTrax|Rancher|Foreman|Rubicon|Recon\b|Rincon|SXS|Pioneer|Talon|Grizzly|Kodiak|Wolverine|Viking|YXZ|RMAX|"
                       r"Raptor|YFZ|YFM|Rhino|Brute|KFX|Mule|Teryx|KRX|Ridge|KingQuad|King Quad|QuadSport|QuadMaster|Ozark|Ryker|Spyder|"
                       r"Banshee|Big Bear|Bruin|Prairie|Bayou|LT-?[AFZR]|UForce|ZForce|CForce|Slingshot|Outlander|Renegade|DS ?\d", re.I)
JUNK = re.compile(r"MOTOCICLETA|^0+$|N\.?V\.?T|ONBEKEND|GEREGISTREERD|^NB$|EIGENBOUW|ZELFBOUW|SIN LINEA|SIN L[IÍ]NEA|NO REGISTRA|SIN INFORM|^MOTOR(FIETS)?$|"
                  r"^BROMFIETS$|^SCOOTER$|ANDERE|^OTR[AO]S?$|^NA$", re.I)


def norm(s):
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode().upper()
    return re.sub(r"[^A-Z0-9]", "", s)


def slug(s):
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+", "-", s).strip("-")


def get(url, params=None):
    if params:
        url += "?" + urllib.parse.urlencode(params)
    for k in range(6):
        try:
            return json.loads(urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=180).read().decode("utf-8", "replace"))
        except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as e:
            if isinstance(e, urllib.error.HTTPError) and e.code not in (403, 429, 500, 502, 503, 504):
                raise
            time.sleep(10 * (k + 1))
    raise SystemExit(f"sin respuesta: {url}")


def cached(path, fn):
    if path.exists():
        return json.loads(path.read_text(encoding="utf-8"))
    data = fn()
    path.write_text(json.dumps(data), encoding="utf-8")
    return data


def fetch_rdw(kind):
    out, size = [], 50000
    while True:
        page = get(RDW, {"$select": "merk,handelsbenaming,type,count(*) as n,min(datum_eerste_toelating) as a,"
                                    "max(datum_eerste_toelating) as b,min(cilinderinhoud) as c1,max(cilinderinhoud) as c2",
                         "$where": f"voertuigsoort='{kind}'", "$group": "merk,handelsbenaming,type", "$having": "count(*) > 1",
                         "$order": "merk,handelsbenaming,type", "$limit": size, "$offset": len(out)})
        out += page
        if len(page) < size:
            return out


def fetch_co(ds):
    return get(f"https://www.datos.gov.co/resource/{ds}.json", {
        "$select": "marca,linea,cilindraje,min(modelo) as a,max(modelo) as b,count(*) as n", "$where": "clase='MOTOCICLETA'",
        "$group": "marca,linea,cilindraje", "$limit": 50000})


def fetch_us():
    out = []
    for m in US_MAKES:
        for y in US_YEARS:
            r = get(f"https://vpic.nhtsa.dot.gov/api/vehicles/GetModelsForMakeYear/make/{urllib.parse.quote(m)}/modelyear/{y}"
                    "/vehicletype/motorcycle?format=json")
            # the make is matched as a substring by the API: keep exact makes only
            out += [[m, x["Model_Name"], y] for x in r["Results"] if norm(x["Make_Name"]) == norm(m)]
            time.sleep(.15)
    return out


def year(v):
    try:
        y = int(str(v).replace(".", "")[:4])
    except ValueError:
        return None
    return y if 1900 <= y <= 2027 else None


def cc(*v):
    try:
        v = [float(str(x).replace(",", ".")) for x in v if x not in (None, "")]
    except ValueError:
        return None
    if not v or min(v) < 20 or max(v) > 8300 or max(v) > min(v) * 1.03:
        return None
    return round(max(v))


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    cache = Path(sys.argv[1])
    cache.mkdir(parents=True, exist_ok=True)
    base = [b for b in json.loads(OUT.read_text(encoding="utf-8")) if b["source"] in ("Wikipedia", "Wikidata")]
    for b in base:
        for k in ("years", "regions", "my2027", "recent"):
            b.pop(k, None)
    brands = {norm(b): b for b in BRANDS}
    brands.update({norm(b["brand"]): b["brand"] for b in base})
    brands.update(ALIAS)

    def brand_of(raw, extra=None):
        k = norm(raw or "")
        return (extra or {}).get(k) or brands.get(k)

    recs = {}  # (brand, normalized name, code) -> record

    def put(brand, name, code, region, a, b, disp, n):
        name = re.sub(r"\s+", " ", (name or "").strip(" .,-'\"`"))
        if name.upper().startswith(brand.upper() + " "):
            name = name[len(brand) + 1:].strip()
        key = norm(name)
        if not key or len(name) > 45 or JUNK.search(name) or key == norm(brand) or (key.isdigit() and len(key) < 3):
            return
        code = re.sub(r"\s+", "", (code or "").upper())
        if not re.fullmatch(r"[A-Z0-9/_.-]{2,12}", code) or JUNK.search(code) or norm(code) == norm(brand):
            code = ""
        if norm(code) == key:
            return  # registered only by its code, without commercial name
        r = recs.setdefault((brand, key, norm(code)), dict(brand=brand, names={}, code=code, years={}, cc={}))
        r["names"][name] = r["names"].get(name, 0) + n
        if a and b:
            o = r["years"].get(region) or [a, b]
            r["years"][region] = [min(o[0], a), max(o[1], b)]
        else:
            r["years"].setdefault(region, None)
        if disp:
            r["cc"][disp] = r["cc"].get(disp, 0) + n

    for kind in ("Motorfiets", "Bromfiets"):
        for x in cached(cache / f"rdw_{kind}.json", lambda: fetch_rdw(kind)):
            b = brand_of(x.get("merk"))
            n, y = int(x["n"]), year(x.get("b"))
            if b and n >= (2 if (y or 0) >= 2024 else 3):
                put(b, x.get("handelsbenaming"), x.get("type"), "EU", year(x.get("a")), y, cc(x.get("c1"), x.get("c2")), n)
    for ds in CO:
        for x in cached(cache / f"co_{ds}.json", lambda: fetch_co(ds)):
            b, n = brand_of(x.get("marca"), CO_ALIAS), int(x["n"])
            line = x.get("linea") or ""
            # Auteco assembles other brands and registers them under its own name
            m = re.match(r"(BAJAJ|KYMCO|VICTORY|KAWASAKI|KTM|TVS|BENELLI)\b\s*", line, re.I) if b == "Auteco" else None
            if m:
                b, line = brand_of(m.group(1), CO_ALIAS), line[m.end():]
            if b and n >= 2:
                put(b, line, "", "CO", year(x.get("a")), year(x.get("b")), cc(x.get("cilindraje")), n)
    for m, name, y in cached(cache / "us.json", fetch_us):
        if not NOT_BIKES.search(name):
            put(brand_of(m) or m, name, "", "US", y, y, None, 1)

    by_name = {}
    for b in base:
        by_name.setdefault((b["brand"], norm(b["model"])), b)
    coded = {(k[0], k[1]): [] for k in recs}
    for k, r in recs.items():
        if r["code"]:
            coded[k[:2]].append(r)
    codes = {(k[0], k[2]) for k in recs if k[2] and len(k[2]) >= 4 and re.search(r"\d", k[2])}
    out, ids = list(base), {b["id"] for b in base}
    today = datetime.date.today().isoformat()
    for k, r in sorted(recs.items()):
        years = {g: v for g, v in r["years"].items()}
        disp = max(r["cc"], key=r["cc"].get) if r["cc"] and len(r["cc"]) <= 8 else None
        wiki = by_name.get(k[:2])
        if not r["code"] and not wiki and list(years) == ["EU"] and (k[0], k[1]) in codes:
            continue  # registered by its bare code; the named entry is listed
        us = years.get("US")
        if us and us[1] == 2027:
            years["US"] = [us[0], None]
        extra = dict(regions=sorted(years), years=years)
        # seen on the road recently: registered in the EU in 2026 or a 2026/2027 model in Colombia
        if any((years.get(g) or [0, 0])[1] >= 2026 for g in ("EU", "CO")):
            extra["recent"] = True
        if wiki and not r["code"]:
            wiki.update(extra)
            if disp and "displacement" not in wiki:
                wiki["displacement"] = disp
            continue
        span = years.get("EU")
        if not r["code"] and list(years) == ["EU"] and span and any(
                c["years"].get("EU") and c["years"]["EU"][0] <= span[0] and c["years"]["EU"][1] >= span[1] for c in coded[k[:2]]):
            continue  # same model already listed with its code
        name = max(r["names"], key=lambda s: (r["names"][s], s))
        i = slug(f"{r['brand']} {name} {r['code']}")
        if not i or i in ids:
            i = slug(f"{r['brand']} {name} {r['code']} {'-'.join(sorted(years))}")
            if i in ids:
                continue
        ids.add(i)
        g = next(x for x in ("EU", "CO", "US") if x in years)
        item = dict(id=i, brand=r["brand"], model=name, specs={}, source={"EU": "RDW", "US": "NHTSA", "CO": "datos.gov.co"}[g],
                    url=LINK[g], date=today, **extra)
        if r["code"]:
            item["code"] = r["code"]
        if disp:
            item["displacement"] = disp
        if wiki and (not disp or "displacement" not in wiki or abs(wiki["displacement"] - disp) <= .05 * disp):
            item["specs_id"] = wiki["id"]
        out.append(item)
    out.sort(key=lambda b: (b["brand"].lower(), b["model"].lower(), b.get("code", "")))
    OUT.write_text(json.dumps(out, ensure_ascii=False, separators=(",", ":")).replace('},{"id"', '},\n{"id"'), encoding="utf-8")
    count = {}
    for b in out:
        count[b["brand"]] = count.get(b["brand"], 0) + 1
    print(len(out), "referencias,", len(count), "marcas,", sum("code" in b for b in out), "con código,",
          sum(b.get("recent", False) for b in out), "recientes (2026-2027),",
          sum((b.get("years", {}).get("CO") or [0, 0])[1] == 2027 for b in out), "modelo 2027 en Colombia,", sum("CO" in b.get("regions", []) for b in out), "registradas en Colombia")
    print(sorted(count.items(), key=lambda x: -x[1])[:40])
    print("sin modelos:", sorted(b for b in set(BRANDS) if b not in count))


if __name__ == "__main__":
    main()
