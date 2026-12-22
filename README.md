# captura-movil

Orquestador de captura para móviles: **Android (scrcpy)** e **iPhone (AirPlay/UxPlay)**
hacia **OBS Studio** o **ffmpeg**, con un solo comando y detección inteligente de
dispositivos.

- Licencia: **MIT** (ver `LICENSE`)
- Versión: **1.0.0**
- Plataforma probada: Arch/Omarchy (Hyprland + Wayland + PipeWire), ThinkPad T430

---

## 1. Qué resuelve

Antes había cuatro scripts sueltos y cada uno con su rollo: uno levantaba los feeds,
otro abría OBS, otro grababa con ffmpeg, otro el iPhone. Este proyecto los une:

| Antes | Ahora |
|---|---|
| `doble-feeds.sh` | `captura-movil.sh -d a55,tab -l wifi` |
| `obs-doble.sh` | `captura-movil.sh -d a55,tab -m obs` |
| `grabar-doble.sh` | `captura-movil.sh -d a55,tab -m ffmpeg -t 60` |
| `iphone13-captura.sh` | `captura-movil.sh -d iphone -m obs` |
| (menú) | `captura-movil.sh` sin argumentos |

Y si un equipo no aparece, te lo dice **con instrucciones concretas** y una
notificación, en vez de fallar en silencio.

---

## 2. Arquitectura

![Diagrama de arquitectura](docs/arquitectura.svg)

```
                    ┌──────────────────────────── WiFi / USB ───────────────────────────┐
                    │                                                                    │
  ┌──────────┐  adb │  ┌──────────────┐   scrcpy    ┌────────────────┐   v4l2    ┌─────────┐
  │ Galaxy   │──────┼─▶│  adb server  │────────────▶│ /dev/video11   │──────────▶│         │
  │ A55      │      │  └──────────────┘  (camara)   │ (YU12 640x360) │           │         │
  └──────────┘      │                              └────────────────┘           │   OBS   │
                    │                                                              │  o      │
  ┌──────────┐  adb │  ┌──────────────┐   scrcpy    ┌────────────────┐           │ ffmpeg  │
  │ Galaxy   │──────┼─▶│  adb server  │────────────▶│ /dev/video12   │──────────▶│         │
  │ Tab A9+  │      │  └──────────────┘ (pantalla)  │ (YU12 960x600) │           │         │
  └──────────┘      │        │ audio               └────────────────┘           │         │
                    │        ▼                                                    │         │
                    │   sink "tabcap" ──────────────────────────────────────────▶ │         │
                    │                                                              │         │
  ┌──────────┐      │  ┌──────────────┐   RTP       ┌──────────────────────────┐ │         │
  │ iPhone   │──────┼─▶│   UxPlay     │──video─────▶│ :5000 (gstreamer-source) │▶│         │
  │ 13 mini  │AirPlay│ │ (receptor)   │──audio─────▶│ :5002 → sink iPhoneAirplay│▶│        │
  └──────────┘      │  └──────────────┘             └──────────────────────────┘ │         │
                    └────────────────────────────────────────────────────────────┴─────────┘
```

**Puntos finos que el script ya maneja** (cada uno costó sangre):

1. **OBS debe abrir los `/dev/videoN` DESPUÉS de que scrcpy les fije el formato.**
   Al revés: `Device or resource busy` y el receptor muere.
2. **Un solo dueño por puerto RTP.** Si algo más escucha en `:5000` se reparten los
   paquetes y nadie decodifica.
3. **v4l2loopback no cambia de resolución en caliente**; para rotación se usa la
   fuente `gstreamer-source` de OBS (iPhone).
4. **AirPlay no manda keyframe con pantalla estática** → el video no arranca hasta
   que hay movimiento.

---

## 3. Dependencias

### Obligatorias
| Paquete | Para qué | Arch |
|---|---|---|
| `bash` >= 4 | shell | base |
| `android-tools` (`adb`) | hablar con los Android | `extra` |
| `scrcpy` | capturar pantalla/cámara Android | `extra` |
| `ffmpeg` | modo grabación directa | `extra` |
| `pipewire-pulse` (`pactl`) | sinks de audio | base |
| `v4l2loopback` (`v4l2loopback-dkms`) | cámaras virtuales | `extra`/AUR |

### Según el modo
| Paquete | Para qué | Cuándo |
|---|---|---|
| `obs-studio` | salida OBS | `-m obs` |
| `gstreamer` + `gst-plugins-{good,bad,libav}` | receptor RTP | `-m obs` con iPhone |
| `obs-gstreamer` (AUR) + `simde` | fuente GStreamer en OBS | iPhone en OBS |
| `uxplay` (AUR) | receptor AirPlay | iPhone |
| `libnotify` (`notify-send`) | notificaciones | recomendado |
| `v4l-utils` (`v4l2-ctl`) | diagnóstico de formatos | recomendado |

Instalación en Arch/Omarchy:

```bash
sudo pacman -S --needed android-tools scrcpy ffmpeg v4l-utils libnotify \
     gst-plugins-good gst-plugins-bad gst-libav simde
yay -S --needed uxplay obs-gstreamer
```

---

## 4. Preparación del sistema (una sola vez)

### 4.1 v4l2loopback
`/etc/modprobe.d/v4l2loopback.conf`:
```
options v4l2loopback video_nr=10,11,12 card_label="PhoneCam,Facecam,Consola" exclusive_caps=1,1,1 max_buffers=2
```
`/etc/modules-load.d/v4l2loopback.conf`:
```
v4l2loopback
```

### 4.2 Android en modo red
Con cada equipo **por USB** una sola vez:
```bash
captura-movil.sh --preparar
```
De ahí en adelante funciona por WiFi. Al reiniciar el equipo se pierde: repite el paso.

### 4.3 Sink de audio del iPhone (persistente)
`~/.config/pipewire/pipewire.conf.d/50-iphoneairplay.conf`:
```
context.objects = [
    {   factory = adapter
        args = {
            factory.name            = support.null-audio-sink
            node.name               = "iPhoneAirplay"
            node.description        = "iPhone Airplay"
            media.class             = "Audio/Sink"
            object.linger           = true
            audio.position          = [ FL FR ]
            monitor.channel-volumes = true
        }
    }
]
```

### 4.4 Colecciones de OBS
- `GrabacionDoble`: fuentes `Consola` (`/dev/video12`), `Facecam` (`/dev/video11`), `Anillo`.
- `iPhone13mini`: fuente `gstreamer-source` con
  `udpsrc port=5000 caps="application/x-rtp,media=video,clock-rate=90000,encoding-name=H264,payload=96" ! rtph264depay ! decodebin ! videoconvert ! queue max-size-buffers=2 max-size-bytes=0 max-size-time=0 leaky=downstream ! video.`

---

## 5. Uso

### Interactivo
```bash
./captura-movil.sh
```
Pregunta: dispositivos → enlace → salida → confirma.

### No interactivo
```bash
# los tres por WiFi a OBS
./captura-movil.sh -d a55,tab,iphone -l wifi -m obs -y

# solo la tablet, grabando 60 s con ffmpeg
./captura-movil.sh -d tab -l auto -m ffmpeg -t 60

# la cámara por USB (más estable) a un archivo concreto
./captura-movil.sh -d a55,tab -l usb -m ffmpeg -o ~/Videos/clase.mp4
```

### Diagnóstico y control
```bash
./captura-movil.sh --check      # dependencias y versiones
./captura-movil.sh --preparar   # pone los Android en modo red
./captura-movil.sh --stop       # detiene scrcpy/UxPlay (OBS se deja abierto)
```

### Códigos de salida
```
0  ok
1  error de uso
2  faltan dependencias
3  dispositivo no disponible
4  fallo al arrancar
```

---

## 6. Problemas conocidos y solución

| Síntoma | Causa | Solución |
|---|---|---|
| Fuente negra en OBS al arrancar | OBS abrió el loopback antes que scrcpy | reinicia OBS; el script ya espera el formato |
| `Device or resource busy` | OBS tiene el `/dev/videoN` | cierra OBS y vuelve a lanzar |
| iPhone sin imagen, con audio | pantalla estática (sin keyframe) | mueve la pantalla / entra al juego |
| `Selected video format not supported` | loopback en NV12 | forzar YUY2 o usar `gstreamer-source` |
| `adb devices` vacío | equipo sin depuración USB o en otra red | `--preparar` con el equipo en USB |
| Se pierde el WiFi tras reiniciar el equipo | `adb tcpip` no persiste | `--preparar` otra vez |

---

## 7. Estructura del proyecto

```
captura-movil/
├── captura-movil.sh      # entry point (menú + CLI)
├── captura-movil.conf    # configuración (IPs, seriales, puertos, devices)
├── LICENSE               # MIT
├── README.md             # este archivo
├── CHANGELOG.md          # historial
├── docs/
│   ├── arquitectura.svg  # diagrama vectorial
│   └── diagrama.md       # flujo y decisiones de diseño
├── contrib/              # ejemplos de .desktop (ajusta rutas)
└── legacy/               # scripts anteriores (referencia, NO se usan)
    ├── doble-feeds.sh
    ├── obs-doble.sh
    ├── grabar-doble.sh
    └── iphone13-captura.sh
```

Los de `legacy/` quedan solo como respaldo histórico; no tienen lanzador y no
se mantienen. Todo su comportamiento está cubierto por `captura-movil.sh`.

---

## 8. Licencia

MIT. Ver `LICENSE`.
