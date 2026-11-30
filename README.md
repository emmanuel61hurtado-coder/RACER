# RACER

App para motociclistas: graba recorridos por GPS, mide velocidad y ángulo de inclinación, cronometra vueltas en circuito, gestiona tu garaje de motos y exporta a GPX/KML/CSV.

<p>
  <img src="docs/capturas/01-inicio.jpg" width="180">
  <img src="docs/capturas/02-grabacion-en-vivo.jpg" width="180">
  <img src="docs/capturas/03-detalle-sesion.jpg" width="180">
  <img src="docs/capturas/05-comparar.jpg" width="180">
</p>

- `backend/` — API en FastAPI + SQLite
- `app/` — app Flutter (Android, iOS, web, Windows)

## Backend

```powershell
cd backend
python -m venv .venv
.venv\Scripts\pip install -r requirements.txt
.venv\Scripts\python -m uvicorn app.main:app --host 0.0.0.0 --port 8000
```

Documentación interactiva: http://localhost:8000/docs · Tests: `.venv\Scripts\python -m pytest tests`

## App Flutter

```powershell
cd app
flutter pub get
flutter run -d chrome
```

En un teléfono real, pon la IP de tu PC en **Perfil → Servidor** (por ejemplo `http://192.168.1.10:8000`). El emulador de Android usa `http://10.0.2.2:8000` por defecto.

Sin GPS (escritorio/web) activa **Modo demo** en la pantalla principal para simular una sesión.

## Funciones

- Modos **Road / Circuit / Track** y botón GO! con cuenta atrás
- Velocidad actual y máxima, distancia, tiempo en marcha, velocidad media
- Ángulo de inclinación en vivo (acelerómetro) o estimado desde el GPS
- Auto-pausa al detenerte
- Cronometraje de vueltas con línea de meta configurable (última, mejor, delta)
- Detalle de cada sesión: mapa coloreado por velocidad, gráficas de velocidad e inclinación, distribución de inclinación, tabla de vueltas
- Comparación de dos o más recorridos
- Garaje con varias motos (reordenables), neumáticos y presiones de carretera/pista
- Estadísticas totales, por modo, por mes, por moto y récords por circuito
- Exportación GPX, KML y CSV
