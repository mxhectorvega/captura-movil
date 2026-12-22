# Diagrama y decisiones de diseño

## Flujo de decisión del lanzador

```
             ┌──────────────────────┐
             │  captura-movil.sh    │
             └──────────┬───────────┘
                        │
        ┌───────────────┼────────────────┐
        ▼               ▼                ▼
   --check        --preparar         (menú/CLI)
   dependencias   adb tcpip 5555         │
                                         ▼
                          ┌──────────────────────────────┐
                          │ ¿qué dispositivos?           │
                          │  a55 / tab / iphone / combos │
                          └──────────────┬───────────────┘
                                         ▼
                          ┌──────────────────────────────┐
                          │ resolver enlace              │
                          │  wifi → si falla → usb       │
                          └──────────────┬───────────────┘
                        encontrado       │        no encontrado
                   ┌─────────────────────┴──────────────────────┐
                   ▼                                            ▼
        ┌────────────────────┐                     ┌────────────────────────┐
        │ scrcpy → /dev/video│                     │ aviso + notificación   │
        │ (o UxPlay → RTP)   │                     │ "conéctalo por USB y   │
        └─────────┬──────────┘                     │  corre --preparar"     │
                  ▼                                └────────────────────────┘
        ┌────────────────────┐
        │ esperar formato    │  ◀── crítico antes de abrir OBS
        └─────────┬──────────┘
                  ▼
        ┌────────────────────┐
        │ OBS  ó  ffmpeg     │
        └────────────────────┘
```

## Por qué OBS se abre al final

`v4l2loopback` con `exclusive_caps=1` solo expone formato **después** de que el
productor (scrcpy) hace `S_FMT`. Si OBS abre antes:

```
OBS:  Initialization failed, errno: Inappropriate ioctl for device
scrcpy: S_FMT failed for YUYV @ 960x600: Device or resource busy
```

Y el feed muere. De ahí la función `espera_formato()` antes de `obs_start()`.

## Por qué el iPhone usa `gstreamer-source`

`v4l2loopback` fija **una** resolución por sesión. Cuando el iPhone rota (juego en
horizontal), el stream pasa de `500x1080` a `1920x888` y el loopback no puede
renegociar mientras OBS lo tiene abierto. La fuente `gstreamer-source` de OBS
decodifica el RTP internamente y sigue la rotación sin tocar el kernel.

Pitfall del plugin: exige un `queue` en el pipeline.
```
[obs-gstreamer] Pipeline construction is invalid, please add queues.
```

## Puertos y dueños

| Puerto | Protocolo | Dueño | Nota |
|---|---|---|---|
| `5555/tcp` | adb | Android | se activa con `adb tcpip` |
| `7000/tcp+udp` | AirPlay | UxPlay | control del receptor |
| `6000-6010/udp` | AirPlay | UxPlay | media del espejo |
| `5000/udp` | RTP video | **OBS** (`gstreamer-source`) | un solo dueño |
| `5002/udp` | RTP audio | receptor gst | `rtpL16depay` → sink |
| `/dev/video11` | v4l2 | scrcpy (A55) | YU12 640x360 |
| `/dev/video12` | v4l2 | scrcpy (Tab) | YU12 960x600 |

## Convenciones de código

- `set -uo pipefail` (sin `-e`: se manejan los errores explícitamente).
- Códigos de salida documentados (0,1,2,3,4).
- Toda la configuración externa en `captura-movil.conf`.
- Mensajes por `stderr`; datos por `stdout` (permite `$(...)`).
- Nunca `pkill -f` con patrones que aparezcan en la línea de comandos del propio script.
