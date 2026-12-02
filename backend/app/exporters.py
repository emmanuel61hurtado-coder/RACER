"""GPX / KML / CSV export of a ride."""
import csv
import io
from datetime import datetime, timezone
from xml.sax.saxutils import escape


def _iso(ms: int) -> str:
    return datetime.fromtimestamp(ms / 1000, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"


def to_gpx(ride: dict, points: list[dict]) -> str:
    out = io.StringIO()
    out.write('<?xml version="1.0" encoding="UTF-8"?>\n')
    out.write('<gpx version="1.1" creator="RACER" xmlns="http://www.topografix.com/GPX/1/1" '
              'xmlns:racer="https://racer.local/gpx/1">\n')
    out.write(f"  <metadata><name>{escape(ride['title'])}</name></metadata>\n")
    out.write(f"  <trk><name>{escape(ride['title'])}</name><type>{ride['mode']}</type><trkseg>\n")
    for p in points:
        out.write(f'    <trkpt lat="{p["lat"]:.7f}" lon="{p["lon"]:.7f}">')
        if p["alt"] is not None:
            out.write(f"<ele>{p['alt']:.1f}</ele>")
        out.write(f"<time>{_iso(p['t'])}</time>")
        out.write("<extensions>")
        if p["speed"] is not None:
            out.write(f"<racer:speed>{p['speed']:.1f}</racer:speed>")
        if p["lean"] is not None:
            out.write(f"<racer:lean>{p['lean']:.1f}</racer:lean>")
        out.write("</extensions></trkpt>\n")
    out.write("  </trkseg></trk>\n</gpx>\n")
    return out.getvalue()


def to_kml(ride: dict, points: list[dict]) -> str:
    coords = " ".join(f"{p['lon']:.7f},{p['lat']:.7f},{(p['alt'] or 0):.1f}" for p in points)
    name = escape(ride["title"])
    desc = escape(
        f"Distancia: {ride['distance_m'] / 1000:.2f} km | Vel. máx: {ride['max_speed']:.0f} km/h | "
        f"Inclinación máx: {ride['max_lean_left']:.0f}° izq / {ride['max_lean_right']:.0f}° der"
    )
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<kml xmlns="http://www.opengis.net/kml/2.2">
  <Document>
    <name>{name}</name>
    <Style id="track"><LineStyle><color>ff0006e1</color><width>4</width></LineStyle></Style>
    <Placemark>
      <name>{name}</name>
      <description>{desc}</description>
      <styleUrl>#track</styleUrl>
      <LineString><tessellate>1</tessellate><coordinates>{coords}</coordinates></LineString>
    </Placemark>
  </Document>
</kml>
"""


def to_csv(points: list[dict]) -> str:
    out = io.StringIO()
    w = csv.writer(out)
    w.writerow(["time_utc", "elapsed_s", "lat", "lon", "alt_m", "speed_kmh", "lean_deg",
                "acc_lon_g", "acc_lat_g", "acc_vert_g"])
    t0 = points[0]["t"] if points else 0
    for p in points:
        w.writerow([
            _iso(p["t"]), f"{(p['t'] - t0) / 1000:.1f}", f"{p['lat']:.7f}", f"{p['lon']:.7f}",
            "" if p["alt"] is None else f"{p['alt']:.1f}",
            "" if p["speed"] is None else f"{p['speed']:.1f}",
            "" if p["lean"] is None else f"{p['lean']:.1f}",
            *("" if p[k] is None else f"{p[k]:.2f}" for k in ("acc_lon", "acc_lat", "acc_vert")),
        ])
    return out.getvalue()
