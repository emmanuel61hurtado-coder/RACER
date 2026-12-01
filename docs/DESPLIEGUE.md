# Publicar RACER en Coolify

RACER se despliega con `docker-compose.yaml` (raíz del repositorio) con dos servicios:

- **web**: nginx con la app Flutter web. Es lo único que se publica: sirve la app y reenvía `/api` al backend (incluido el WebSocket del análisis en vivo).
- **backend**: FastAPI. No se publica; solo `web` puede llamarlo.

Los datos (base de datos, audios guardados y clave de firma de sesiones) viven en el volumen `racer-data`.

## Pasos en Coolify

Los nombres de los menús pueden variar un poco según la versión.

1. **Proyecto → New → Resource → Public Repository** y pega `https://github.com/emmanuel61hurtado-coder/RACER`, rama `main`.
2. **Build Pack: Docker Compose**, con *Base Directory* `/` y *Docker Compose Location* `/docker-compose.yaml`.
3. En el servicio **web**, en *Domains*, pon tu dirección con `https://`, por ejemplo `https://racer.midominio.com`. Si te pregunta el puerto, es el **80**. El DNS del dominio debe apuntar a tu servidor; Coolify pide el certificado HTTPS (Let's Encrypt) automáticamente.
4. En **Environment Variables** añade el correo. Con Gmail, igual que en local:

   | Variable | Valor |
   |---|---|
   | `SMTP_HOST` | `smtp.gmail.com` |
   | `SMTP_PORT` | `587` |
   | `SMTP_USER` | tu Gmail |
   | `SMTP_PASSWORD` | la contraseña de aplicación de 16 letras |
   | `MAIL_FROM` | tu Gmail |

   Las demás tienen valores por defecto válidos. `RACER_SECRET` es opcional (una cadena larga al azar); si no la pones, se genera una dentro del volumen. Deja `RACER_CORS_ORIGINS` vacía.
5. Pulsa **Deploy**. La primera compilación descarga Flutter y puede tardar varios minutos y necesitar unos 2–4 GB de memoria.
6. Abre tu dirección, **regístrate** y verifica el correo con el código que te llega.

Sin SMTP configurado, los códigos no llegan a ningún buzón y no podrás verificar la cuenta. Para pruebas puedes poner `REQUIRE_EMAIL_VERIFICATION=false`.

## Por qué hace falta HTTPS

Los navegadores del móvil solo permiten usar el micrófono en direcciones `https://`. Sin dominio con certificado, la captura de sonido de **Engine** no funcionará en la web del móvil.

## Actualizar

Sube cambios a `main` y pulsa **Redeploy** en Coolify (o activa el despliegue automático por webhook). Los datos no se tocan: el volumen se conserva.

## Copias de seguridad

Haz copia del volumen `racer-data`. Si se borra, se pierden las cuentas y la clave de firma, y todas las sesiones abiertas se cierran.

## App de móvil (Android / iOS)

La web usa la misma dirección en la que está alojada. Una app de móvil compilada necesita saber el servidor:

```powershell
flutter build apk --dart-define=RACER_API_URL=https://racer.midominio.com
```

## Seguridad incluida

- El backend no está expuesto: no publiques su puerto 8000 (en un servidor con Coolify ese puerto suele ser el del propio panel).
- Límite de 20 peticiones por minuto, con ráfaga de 10, en registro, login y códigos.
- La documentación interactiva de la API (`/docs`) no se publica.
- Los registros de nginx y del backend no guardan las direcciones completas, porque algunas descargas y el WebSocket llevan el token de sesión en la dirección.
- El backend no acepta peticiones desde otras webs (CORS vacío).

## Qué está comprobado y qué no

Comprobado: la web compila con la misma orden que el contenedor, el backend arranca con las mismas opciones, crea su base de datos en la carpeta de datos y no envía cabeceras CORS, y `docker-compose.yaml` es un YAML válido.

**Sin comprobar:** la construcción de las imágenes Docker y el funcionamiento de nginx, porque el equipo de desarrollo no tiene Docker. Si el primer despliegue falla, lo más probable es un error de esos dos archivos; revisa el log de compilación de Coolify.
