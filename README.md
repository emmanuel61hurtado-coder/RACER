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

### Correos (verificación de cuenta y recuperación de contraseña)

**Con Gmail, lo más fácil** es el asistente, que pide los datos, los guarda en `backend/.env` y prueba la conexión: `cd backend` y `.venv\Scripts\python configurar_correo.py`. Para hacerlo a mano:

1. Copia `backend/.env.example` como `backend/.env`. Este archivo no se sube a GitHub.
2. Rellena los datos SMTP de tu proveedor. Con **Gmail**:
   - `SMTP_HOST=smtp.gmail.com`, `SMTP_PORT=587`.
   - `SMTP_USER` y `MAIL_FROM`: tu dirección de Gmail.
   - `SMTP_PASSWORD`: una **contraseña de aplicación**. Se crea en *Cuenta de Google → Seguridad → Verificación en dos pasos → Contraseñas de aplicaciones*.
3. Reinicia el backend. Para comprobar la conexión sin enviar nada, inicia sesión y abre `GET /api/auth/mail-status` desde http://localhost:8000/docs.

`tests/test_smtp.py` prueba el envío completo (cifrado y usuario) contra un servidor de correo local, sin salir a internet.

Sin `SMTP_HOST` no se envía nada: los correos se guardan como `.eml` en `backend/data/outbox`, para hacer pruebas.

## Publicar en un servidor

RACER se despliega con Docker (`docker-compose.yaml`), por ejemplo en Coolify. Guía paso a paso: [docs/DESPLIEGUE.md](docs/DESPLIEGUE.md).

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
- Ángulo de inclinación en vivo (giroscopio y velocidad) o estimado desde el GPS
- Aceleración máxima en los tres ejes: longitudinal, lateral y vertical (acelerómetro, o GPS sin eje vertical)
- Auto-pausa al detenerte
- Cronometraje de vueltas con línea de meta configurable (última, mejor, delta)
- Detalle de cada sesión: mapa de velocidad y mapa de inclinación con los máximos marcados, gráficas de velocidad, inclinación, altitud y aceleración, distribución de inclinación, tabla de vueltas
- Catálogo de pistas: las 22 del calendario MotoGP 2026, las históricas del mundial y pistas de Colombia; cada piloto coloca su línea de meta. Cualquier recorrido se puede guardar como pista nueva
- Catálogo de motos: 15.497 referencias de 161 marcas, 5.034 con código de fábrica y 1.200 con ficha técnica; se filtra por Colombia y por recientes (2026–27). No es completo: depende de lo que registra cada fuente. Se regenera con `backend/tools/build_bikes.py` y después `backend/tools/build_bikes_registry.py` (fuentes: Wikipedia CC BY-SA, Wikidata CC0, RDW dominio público, NHTSA y datos.gov.co CC BY-SA 4.0). Los de pistas, con `backend/tools/build_circuits.py` (MotoGP.com, Wikipedia y OpenStreetMap ODbL)
- Comparación de dos o más recorridos
- Garaje con varias motos (reordenables), neumáticos y presiones de carretera/pista
- Estadísticas totales, por modo, por mes, por moto y récords por circuito
- Exportación GPX, KML y CSV
- Cuentas de usuario: registro, inicio de sesión y datos separados por usuario. Verificación del correo y recuperación de contraseña con un código de 6 dígitos enviado por correo (caduca a los 15 minutos, 5 intentos, y al cambiar la contraseña se cierran todas las sesiones abiertas). La primera cuenta que se registra hereda las motos y recorridos creados antes de existir el login.

## Engine Intelligence

Estimación de RPM a partir del sonido del motor, con la vibración como apoyo. Pestaña **Engine**:

- **En vivo:** tacómetro, confianza, calidad de señal, estabilidad, frecuencia identificada y estado de la estimación.
- **Espectro:** FFT, espectrograma dinámico, picos y armónicos.
- **Vibración:** aceleración en 3 ejes, frecuencias, patrones, anomalías e historial.
- **Perfil motor:** cilindros, arquitectura, ciclo, orden e intervalos de encendido, rango de RPM, escape y referencia acústica.
- **Comparar:** sesiones de análisis.
- **Informes:** informe técnico imprimible.
- **Validación:** precisión medida con RPM de referencia.

Úsalo con la moto detenida. Si la señal no permite una estimación fiable, muestra "No disponible" en vez de un número. **La precisión con motores reales todavía no está validada.** Detalles técnicos, API y cómo validar: [docs/ENGINE.md](docs/ENGINE.md). Variables de entorno: [backend/.env.example](backend/.env.example).
