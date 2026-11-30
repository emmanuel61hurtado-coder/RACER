"""Technical report for an analysis session (JSON and printable HTML)."""
from __future__ import annotations

from html import escape

STATUS_ES = {"valid": "Válida", "uncertain": "Incierta", "conflict": "Métodos en desacuerdo",
             "unavailable": "No disponible"}

LIMITATIONS = [
    "La estimación se basa en el sonido captado por el micrófono del teléfono, sin conexión a la ECU.",
    "La interpretación depende del perfil técnico configurado (cilindros, ciclo e intervalos de encendido); "
    "un perfil incorrecto produce RPM incorrectas.",
    "El viento, el tráfico, otras motos y la saturación del micrófono reducen la fiabilidad.",
    "El acelerómetro del teléfono muestrea a baja frecuencia: la vibración solo sirve como apoyo, no como medida de RPM.",
    "No es un diagnóstico mecánico. Las anomalías señaladas son observaciones de la señal.",
]


def build(session: dict, validation: dict | None) -> dict:
    a = session["analysis"]
    s = a.get("summary") or {}
    measurements = {
        "duracion_s": session["duration_s"],
        "frecuencia_muestreo_hz": session["sample_rate"],
        "calidad_media": session["quality_score"],
        "centroide_espectral_hz": a.get("centroid_hz"),
        "picos_principales": (a.get("peaks") or [])[:8],
        "ventanas": {k: s.get(k) for k in ("windows", "valid_windows", "uncertain_windows",
                                           "conflict_windows", "unavailable_windows", "valid_rate")},
    }
    rpm = None
    if s.get("status") in ("valid", "uncertain") and s.get("rpm"):
        rpm = {"rpm": s["rpm"], "rango_intercuartil": s.get("rpm_iqr"), "frecuencia_hz": s.get("freq_hz"),
               "metodo": s.get("method"), "confianza": s.get("confidence"), "estado": s["status"],
               "estable": s.get("stable")}
    acc = None
    if validation and validation["metrics"]["dataset"]["enough_data"]:
        o = validation["metrics"]["overall"]
        acc = {k: o.get(k) for k in ("n", "mae_rpm", "rmse_rpm", "mape_pct", "within_5pct", "mae_ci95_rpm")}
    vib = session.get("vibration")
    return {
        "session": {k: session.get(k) for k in ("id", "label", "created_at", "condition", "phone_model", "mic_position",
                                                "bike_brand", "bike_model", "reference_rpm", "algorithm_version")},
        "engine_profile": session.get("profile"),
        "summary": {
            "estado": STATUS_ES.get(s.get("status", "unavailable")),
            "texto": _summary_text(s, session),
        },
        "measurements": measurements,
        "rpm": rpm,
        "reference_comparison": (
            {"referencia": session["reference_rpm"], "estimado": s.get("rpm"),
             "error_rpm": None if not s.get("rpm") else round(s["rpm"] - session["reference_rpm"]),
             "error_pct": None if not s.get("rpm") else round((s["rpm"] - session["reference_rpm"]) / session["reference_rpm"] * 100, 2)}
            if session.get("reference_rpm") else None),
        "quality": {"media": session["quality_score"], "problemas": (a.get("quality") or {}).get("issues", [])},
        "vibration": None if not vib else {
            "frecuencia_muestreo_hz": vib["sample_rate_hz"], "dominantes": vib["dominant"][:5],
            "estabilidad": vib.get("stability"), "sincronizacion": vib.get("sync"), "anomalias": vib.get("anomalies")},
        "anomalies": a.get("anomalies", []),
        "charts": {"spectrum": a.get("spectrum", []), "rpm_series": [[w["t_s"], w["rpm"]] for w in session.get("windows", []) if w["rpm"]],
                   "harmonic_profile": a.get("harmonic_profile", [])},
        "validated_accuracy": acc,
        "limitations": LIMITATIONS + ([] if acc else ["La precisión de este sistema todavía no se ha validado con "
                                                      "suficientes grabaciones con RPM de referencia."]),
    }


def _summary_text(s: dict, session: dict) -> str:
    st = s.get("status")
    n, v = s.get("windows", 0), s.get("valid_windows", 0)
    if st == "valid":
        return (f"Se estimaron {s['rpm']} RPM (rango intercuartil {s['rpm_iqr'][0]}–{s['rpm_iqr'][1]}) "
                f"con {v} de {n} ventanas válidas.")
    if st == "uncertain":
        return (f"Valor orientativo de {s['rpm']} RPM, sin confianza suficiente para considerarlo fiable "
                f"({v} de {n} ventanas válidas).")
    return "No hay información suficiente para estimar las RPM con este audio."


def _svg_line(points: list, w=640, h=180, color="#E10600", ylabel="") -> str:
    pts = [p for p in points if p[1] is not None]
    if len(pts) < 2:
        return "<p class='muted'>Sin datos</p>"
    xs = [p[0] for p in pts]
    ys = [p[1] for p in pts]
    x0, x1, y0, y1 = min(xs), max(xs), min(ys), max(ys)
    if x1 == x0:
        x1 += 1
    if y1 == y0:
        y1 += 1
    path = " ".join(f"{(x - x0) / (x1 - x0) * (w - 40) + 36:.1f},{h - 20 - (y - y0) / (y1 - y0) * (h - 30):.1f}" for x, y in pts)
    return (f"<svg viewBox='0 0 {w} {h}' width='100%'><polyline fill='none' stroke='{color}' stroke-width='1.5' points='{path}'/>"
            f"<text x='2' y='12' font-size='10' fill='#888'>{y1:.0f}{ylabel}</text>"
            f"<text x='2' y='{h - 20}' font-size='10' fill='#888'>{y0:.0f}</text>"
            f"<text x='36' y='{h - 4}' font-size='10' fill='#888'>{x0:.0f}</text>"
            f"<text x='{w - 30}' y='{h - 4}' font-size='10' fill='#888'>{x1:.0f}</text></svg>")


def to_html(r: dict) -> str:
    s = r["session"]
    def row(k, v):
        return f"<tr><th>{escape(str(k))}</th><td>{escape(str(v if v is not None else '—'))}</td></tr>"
    rpm = r["rpm"]
    parts = [
        "<!doctype html><html lang='es'><head><meta charset='utf-8'><title>Informe RACER</title><style>",
        "body{font-family:system-ui,sans-serif;background:#0A0A0B;color:#eee;max-width:820px;margin:auto;padding:24px}",
        "h1{font-style:italic;text-transform:uppercase;border-left:5px solid #E10600;padding-left:10px}",
        "h2{font-style:italic;text-transform:uppercase;font-size:15px;color:#E10600;margin-top:28px}",
        "table{border-collapse:collapse;width:100%}th,td{text-align:left;padding:6px;border-bottom:1px solid #2C2C31;font-size:13px}",
        "th{color:#9A9AA2;width:40%}.big{font-size:48px;font-weight:900;font-style:italic}.muted{color:#9A9AA2}",
        "li{margin:4px 0;font-size:13px}@media print{body{background:#fff;color:#000}}</style></head><body>",
        f"<h1>Informe de análisis · {escape(s['label'] or 'Sesión ' + str(s['id']))}</h1>",
        f"<p class='muted'>{escape(str(s['created_at']))} UTC · {escape(' '.join(x for x in (s['bike_brand'], s['bike_model']) if x))}"
        f" · algoritmo {escape(str(s['algorithm_version']))}</p>",
        "<h2>Resumen</h2>",
        f"<p class='big'>{rpm['rpm'] if rpm else '—'} <span style='font-size:18px'>RPM</span></p>",
        f"<p><b>{escape(r['summary']['estado'])}.</b> {escape(r['summary']['texto'])}</p>",
        "<h2>Mediciones</h2><table>",
        row("Duración (s)", r["measurements"]["duracion_s"]),
        row("Calidad media (0–1)", r["measurements"]["calidad_media"]),
        row("Centroide espectral (Hz)", r["measurements"]["centroide_espectral_hz"]),
        row("Ventanas válidas", f"{r['measurements']['ventanas']['valid_windows']} de {r['measurements']['ventanas']['windows']}"),
    ]
    if rpm:
        parts += [row("Frecuencia identificada (Hz)", rpm["frecuencia_hz"]), row("Método", rpm["metodo"]),
                  row("Confianza", rpm["confianza"]), row("Rango intercuartil", rpm["rango_intercuartil"])]
    if r["reference_comparison"]:
        rc = r["reference_comparison"]
        parts += [row("RPM de referencia", rc["referencia"]), row("Error (RPM)", rc["error_rpm"]), row("Error (%)", rc["error_pct"])]
    parts.append("</table>")
    parts += ["<h2>Espectro medio</h2>", _svg_line(r["charts"]["spectrum"], ylabel=" dB"),
              "<h2>RPM estimadas en el tiempo</h2>", _svg_line(r["charts"]["rpm_series"], ylabel=" rpm")]
    parts.append("<h2>Calidad de señal</h2><ul>" + "".join(f"<li>{escape(i)}</li>" for i in r["quality"]["problemas"])
                 + ("" if r["quality"]["problemas"] else "<li>Sin problemas detectados</li>") + "</ul>")
    parts.append("<h2>Anomalías</h2><ul>" + "".join(f"<li>{escape(a['detail'])}</li>" for a in r["anomalies"])
                 + ("" if r["anomalies"] else "<li>Ninguna</li>") + "</ul>")
    if r["vibration"]:
        v = r["vibration"]
        parts.append("<h2>Vibración</h2><table>" + row("Frecuencia de muestreo (Hz)", v["frecuencia_muestreo_hz"])
                     + row("Frecuencias dominantes (Hz)", ", ".join(str(d["freq_hz"]) for d in v["dominantes"]))
                     + row("Desfase audio/vibración (s)", (v["sincronizacion"] or {}).get("lag_s")) + "</table>")
    acc = r["validated_accuracy"]
    parts.append("<h2>Precisión validada</h2>" + (
        "<table>" + "".join(row(k, v) for k, v in acc.items()) + "</table>" if acc else
        "<p class='muted'>Sin validar: no hay suficientes grabaciones con RPM de referencia.</p>"))
    parts.append("<h2>Limitaciones</h2><ul>" + "".join(f"<li>{escape(l)}</li>" for l in r["limitations"]) + "</ul>")
    parts.append("</body></html>")
    return "".join(parts)
