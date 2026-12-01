# Engine Intelligence — documentación técnica

Estimación de las RPM del motor y análisis de sonido y vibración usando solo los sensores del teléfono (micrófono, acelerómetro y giroscopio), sin conexión a la ECU.

> **Estado de validación:** el algoritmo `esi-1.0` está verificado matemáticamente con señales sintéticas. **Su precisión con motores reales todavía no está medida.** La app no declara ninguna cifra de precisión hasta tener al menos 3 sesiones reales con RPM de referencia (sección *Validación*).

## Arquitectura

```
backend/app/
  core/            config, seguridad (PBKDF2 + tokens HMAC), dependencias (usuario actual)
  modules/
    authentication/      /api/auth/register · login · me
    motorcycle_profiles/ modelo físico del motor (engine_model.py)
    audio_analysis/      decodificación WAV/PCM, filtrado, FFT, STFT, calidad, picos (dsp.py)
    rpm_estimation/      métodos de estimación y fusión (estimators.py)
    vibration_analysis/  acelerómetro/giroscopio: espectro, estabilidad, anomalías, sincronización
    sessions/            análisis de grabaciones completas, comparación, persistencia
    reports/             informe técnico (JSON/HTML) y validación de precisión
    engine/routes.py     API REST + WebSocket
app/lib/screens/engine/
  live_engine.dart       captura (micrófono, WebSocket, sensores), sin interfaz
  engine_widgets.dart    RPMGauge, SpectrumChart, SpectrogramViewer, VibrationChart, indicadores
  engine_screen.dart     contenedor + En vivo + Espectro
  vibration_tab.dart     Vibración
  engine_profile_tab.dart Perfil del motor
  engine_sessions.dart   Comparar, Informes, Validación
```

Equivalencia con los componentes pedidos: `RPMGauge`, `LiveAudioCapture` → `LiveEngine`, `AudioSpectrumChart`/`FFTVisualizer` → `SpectrumChart`, `SpectrogramViewer`, `VibrationChart`, `SignalQualityIndicator`, `ConfidenceIndicator`, `EngineConfigurationForm` → `EngineProfileTab`, `SessionComparison` → `EngineCompareScreen`, `EngineAnalysisReport` → `EngineReportScreen`.

## Modelo del motor

Con `f_cigüeñal = rpm / 60`:

| Magnitud | Fórmula |
|---|---|
| vueltas por ciclo | tiempos / 2 (4T = 2, 2T = 1) |
| combustiones por vuelta | cilindros / vueltas por ciclo |
| frecuencia de combustión | f_cigüeñal × combustiones por vuelta |
| frecuencia de ciclo | f_cigüeñal / vueltas por ciclo |

- **Encendido regular** (todos los intervalos iguales: 4 en línea plano, tricilíndrico 240°, monocilíndrico…): el sonido se repite en cada combustión, así que la frecuencia base es la de combustión.
- **Encendido irregular** (V2 a 90°, paralelo 270°, crossplane…): el patrón solo se repite una vez por ciclo. Se busca la frecuencia de ciclo con todos sus armónicos.

Por eso **nunca** se toma el pico más fuerte como RPM. Ejemplo: un 4 en línea a 6000 rpm suena a 200 Hz, y una lectura ingenua diría 12 000 rpm.

## Procesamiento de audio

1. PCM16 mono, re-muestreado a 16 kHz. En la captura se desactivan la cancelación de eco, la supresión de ruido y la ganancia automática del sistema, porque deforman los armónicos.
2. Filtro paso alto Butterworth de 20 Hz (elimina continua, manipulación y viento grave).
3. Ventanas de 1 s (salto de 0,5 s en sesiones y 0,25 s en vivo), ventana Hann, zero-padding ×4 para obtener resolución de bin de 0,25 Hz.
4. Blanqueado espectral: el espectro relativo a su suelo de ruido local (mediana móvil). Así los armónicos altos pesan igual que los bajos.
5. STFT de 250 ms para el espectrograma, con sustracción espectral (estimación de ruido por percentil 15 por frecuencia).
6. **Calidad (0–1)** = nivel × ausencia de saturación × (contraste armónico + tonalidad). También informa nivel RMS en dBFS, proporción de recorte, SNR y planitud espectral, con avisos legibles.

## Estimación de RPM

Tres métodos independientes sobre cada ventana:

| Método | Idea |
|---|---|
| `harmonic_sum` (principal) | Recorre las RPM dentro del rango del motor (pasos del 0,2 %). Puntúa la energía en los armónicos de la frecuencia base y le resta la energía entre armónicos. Así penaliza los errores de octava (½× y 2×). |
| `spectral_peak` | Pico más prominente dentro de la banda donde puede estar la frecuencia base. |
| `autocorrelation` | Periodo de la forma de onda filtrada; se prefiere el retardo más corto con un pico comparable. |
| `vibration_support` | Solo de apoyo: comprueba si un pico de vibración coincide con el orden 1×, el de combustión o el base de la estimación de audio, si el sensor puede verlo (límite de Nyquist). |

**Fusión:**
- Los métodos coinciden si difieren ≤ 3 %.
- Confianza = calidad × saliencia × (1 − ambigüedad) × acuerdo.
- Estados posibles:
  - `valid`: confianza ≥ 0,6 y al menos dos métodos coinciden.
  - `uncertain`: hay un valor, pero no es fiable.
  - `conflict`: los métodos no coinciden o hay otra interpretación casi igual de probable. **Sin RPM.**
  - `unavailable`: mala calidad, sin estructura armónica o fuera de rango. **Sin RPM.**
- Nunca se promedian métodos en desacuerdo.
- **Confianza calibrada:** tras una validación, cada nivel de confianza se asocia al porcentaje real de estimaciones con error ≤ 5 % en ese nivel. Solo se muestra si ese nivel tiene al menos 10 muestras; si no, la confianza aparece como "sin calibrar".

**Resumen de sesión:** mediana e intercuartil de las ventanas válidas. Se marca `valid` solo si hay ≥ 2 ventanas válidas, al menos el 50 % de las ventanas son válidas y la dispersión es menor del 5 %.

## Vibración

Re-muestreo uniforme de las marcas de tiempo del sensor y espectro de Welch por eje y del módulo. Calcula:
- frecuencias dominantes;
- estabilidad: coeficiente de variación de la frecuencia dominante por segmentos de 1 s;
- periodicidad (autocorrelación);
- anomalías: impulsos > 6 σ robustas, curtosis alta y frecuencia de muestreo baja;
- sincronización con el audio, por correlación cruzada de envolventes.

Los teléfonos muestrean a 50–500 Hz, así que la vibración del motor por encima de la mitad de esa frecuencia no se observa.

## API

Todas las rutas (salvo `/api/health` y `/api/auth/*`) requieren `Authorization: Bearer <token>`. Las descargas abiertas en el navegador aceptan `?token=`. Documentación interactiva en `/docs`.

| Método | Ruta | Descripción |
|---|---|---|
| POST | `/api/auth/register`, `/api/auth/login` | Cuenta y token |
| GET | `/api/engine/presets` | Arquitecturas e intervalos de encendido típicos |
| GET/POST | `/api/engine/profiles` | Perfiles técnicos por moto |
| GET/PUT | `/api/engine/profiles/{bike_id}` | Perfil, modelo derivado, referencia acústica e historial |
| POST | `/api/engine/audio/analyze` | WAV → espectro, espectrograma, calidad y RPM (no guarda nada) |
| POST | `/api/engine/vibration/analyze` | Muestras → análisis de vibración |
| POST | `/api/engine/rpm/estimate` | WAV (+ vibración) → RPM por ventana y resumen |
| POST | `/api/engine/sessions` | Analiza y guarda una sesión; el audio solo se conserva con `store_audio=true` |
| GET | `/api/engine/sessions[?bike_id]`, `/api/engine/sessions/{id}` | Listado y detalle |
| PATCH/DELETE | `/api/engine/sessions/{id}` | Editar (p. ej. RPM de referencia) o borrar |
| GET/DELETE | `/api/engine/sessions/{id}/audio` | Descargar o borrar solo el audio |
| GET | `/api/engine/sessions/compare?ids=1,2` | Comparación |
| GET | `/api/engine/reports/{id}[?format=html]` | Informe técnico |
| GET/POST | `/api/engine/validation`, `/api/engine/validation/run` | Métricas de precisión |
| WS | `/api/engine/ws/live?token&bike_id&sample_rate` | Envías PCM16; recibes un análisis cada 250 ms |

**Límites y seguridad:**
- WAV de 1 s a 10 min y máximo 25 MB; frecuencia de muestreo de 8 a 96 kHz.
- Como máximo 2 análisis pesados a la vez (hilos de trabajo); si hay más, responde 503.
- En vivo se descarta el audio antiguo si el análisis se retrasa.
- Los datos de cada usuario están aislados.

## Validación

1. Graba con la moto detenida, con un tacómetro independiente (óptico o inductivo) a la vista.
2. Mantén las RPM estables unos segundos y guarda la sesión anotando la RPM de referencia y el instrumento.
3. Repite con distintos motores, cilindradas, escapes, teléfonos, posiciones del teléfono y niveles de ruido.
4. En **Engine → Validación**, pulsa *Ejecutar validación*. Calcula MAE, RMSE, error porcentual medio y mediano, p90, % dentro de ±2 % y ±5 %, sesgo, tasa de ventanas válidas, latencia, estabilidad y un IC95 bootstrap del MAE (con n ≥ 5). Lo desglosa por arquitectura, cilindrada, escape, condición y teléfono.

Con menos de 3 sesiones el resultado indica "Datos insuficientes" y las cifras se muestran solo como provisionales.

## Pruebas

```powershell
cd backend; .venv\Scripts\python -m pytest tests
```

`tests/test_engine.py` comprueba con motores sintéticos que:
- la estimación recupera la RPM conocida (< 1 % de error);
- no se confunde la frecuencia de combustión con las RPM;
- el ruido y el silencio nunca producen RPM;
- se detecta la saturación;
- sin perfil del motor no se da RPM;
- la API, el aislamiento entre usuarios, el borrado de audio y el WebSocket funcionan.

**Estas pruebas verifican el código, no la precisión con motores reales.**

## Limitaciones conocidas

- Un perfil del motor incorrecto (sobre todo los intervalos de encendido) produce RPM incorrectas.
- Viento, tráfico, otras motos y el escape de otros vehículos degradan la señal.
- El navegador web no mantiene la captura en segundo plano; en el móvil, la captura se detiene si la app pasa a segundo plano.
- No es un diagnóstico mecánico.
