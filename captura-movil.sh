#!/usr/bin/env bash
# ============================================================================
#  captura-movil.sh — Orquestador de captura de dispositivos móviles
#  Android (scrcpy) + iPhone (AirPlay/UxPlay) -> OBS o ffmpeg
#
#  Licencia: MIT (ver LICENSE)
#  Autor   : Hermes para Héctor Vega
#  Version : 1.0.0
#
#  Modos:
#    captura-movil.sh                          menu interactivo
#    captura-movil.sh --check                  diagnostico
#    captura-movil.sh --stop                   detener todo
#    captura-movil.sh -d a55,tab,iphone -m obs -l auto -y
#
#  Codigos de salida: 0 ok · 1 error de uso · 2 faltan dependencias
#                     3 dispositivo no disponible · 4 fallo al arrancar
# ============================================================================
set -uo pipefail

VERSION="1.0.0"
SELF_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
CONF="${CAPTURA_CONF:-$SELF_DIR/captura-movil.conf}"
# shellcheck disable=SC1090
[ -r "$CONF" ] && . "$CONF"
# Overrides locales (TUS IPs/seriales). No se versiona.
# shellcheck disable=SC1090
[ -r "$SELF_DIR/captura-movil.local.conf" ] && . "$SELF_DIR/captura-movil.local.conf"

# --- Valores por defecto (sobrescribibles por captura-movil.conf o entorno) --
A55_WIFI="${A55_WIFI:-10.0.0.82:5555}"
A55_USB="${A55_USB:-RZCX91HXSKY}"
TAB_WIFI="${TAB_WIFI:-10.0.0.80:5555}"
TAB_USB="${TAB_USB:-R92X7083LDT}"
IPHONE_NAME="${IPHONE_NAME:-T430-Captura}"
IPHONE_PORT="${IPHONE_PORT:-7000}"
VIDEO_PORT="${VIDEO_PORT:-5000}"
AUDIO_PORT="${AUDIO_PORT:-5002}"
CAM_DEV="${CAM_DEV:-/dev/video11}"
TAB_DEV="${TAB_DEV:-/dev/video12}"
TAB_SINK="${TAB_SINK:-tabcap}"
IPHONE_SINK="${IPHONE_SINK:-iPhoneAirplay}"
OBS_COLL_ANDROID="${OBS_COLL_ANDROID:-GrabacionDoble}"
OBS_COLL_IPHONE="${OBS_COLL_IPHONE:-iPhone13mini}"
CAM_ID="${CAM_ID:-1}"
CAM_SIZE="${CAM_SIZE:-640x360}"
CAM_FPS="${CAM_FPS:-30}"
TAB_MAX="${TAB_MAX:-960}"
TAB_FPS="${TAB_FPS:-60}"
OUT_DIR="${OUT_DIR:-$HOME/Videos}"
LOG_DIR="${LOG_DIR:-${XDG_RUNTIME_DIR:-/tmp}/captura-movil}"

export PATH="$HOME/.local/bin:$PATH"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-wayland-1}"
export SDL_VIDEODRIVER="${SDL_VIDEODRIVER:-wayland}"
export SDL_AUDIODRIVER="${SDL_AUDIODRIVER:-pulse}"

# ---------------------------------------------------------------------------
# Utilidades
# ---------------------------------------------------------------------------
C_R="\033[31m"; C_G="\033[32m"; C_Y="\033[33m"; C_B="\033[36m"; C_0="\033[0m"
tty_out(){ if [ -t 1 ]; then printf '%b' "$*" >&2; else printf '%b' "$*" | sed 's/\x1b\[[0-9;]*m//g' >&2; fi; }
log(){   tty_out "${C_B}[..]${C_0} $*\n"; }
ok(){    tty_out "${C_G}[ok]${C_0} $*\n"; }
warn(){  tty_out "${C_Y}[!]${C_0} $*\n"; }
err(){   tty_out "${C_R}[x]${C_0} $*\n"; }
die(){   err "$*"; exit "${2:-1}"; }

notify(){ # notify <titulo> <cuerpo> [urgencia]
  command -v notify-send >/dev/null 2>&1 || return 0
  notify-send -a "Captura movil" -i "$(icon_for "$1")" \
     -u "${3:-normal}" "$1" "$2" 2>/dev/null || true
}
icon_for(){ case "$1" in *iPhone*|*AirPlay*) echo phone;; *grab*|*Grab*) echo media-record;;
            *OBS*) echo obs;; *) echo camera-video;; esac; }

need(){ command -v "$1" >/dev/null 2>&1; }

mkdir -p "$LOG_DIR" "$OUT_DIR" 2>/dev/null || true

# ---------------------------------------------------------------------------
# Dependencias / diagnostico
# ---------------------------------------------------------------------------
check_deps(){
  local falta=0
  local base=(bash awk sed grep adb scrcpy ffmpeg pactl)
  local obs=(obs gst-launch-1.0)
  local iph=(uxplay)
  log "Comprobando dependencias..."
  for c in "${base[@]}"; do
    if need "$c"; then ok "$c"; else err "$c  (falta)"; falta=1; fi
  done
  for c in "${iph[@]}"; do
    if need "$c"; then ok "$c"; else warn "$c  (falta: solo se necesita para iPhone)"; fi
  done
  for c in "${obs[@]}"; do
    if need "$c"; then ok "$c"; else warn "$c  (falta: solo se necesita para modo OBS)"; fi
  done
  need notify-send && ok "notify-send" || warn "notify-send (sin notificaciones)"
  return "$falta"
}

# ---------------------------------------------------------------------------
# Android: deteccion y conexion
# ---------------------------------------------------------------------------
adb_devices(){ adb devices 2>/dev/null | awk 'NR>1 && $2=="device"{print $1}'; }
adb_has(){ adb_devices | grep -qx "$1"; }

# resolve_android <etiqueta> <wifi_serial> <usb_serial> <preferencia>
# Devuelve por stdout el serial a usar; codigo 1 si no hay.
resolve_android(){
  local label="$1" wifi="$2" usb="$3" pref="${4:-auto}" serial=""

  case "$pref" in
    usb)  adb_has "$usb" && { echo "$usb"; return 0; } ;;
    wifi) adb connect "$wifi" >/dev/null 2>&1; sleep 1
          adb_has "$wifi" && { echo "$wifi"; return 0; } ;;
    *)    adb connect "$wifi" >/dev/null 2>&1; sleep 1
          adb_has "$wifi" && { echo "$wifi"; return 0; }
          adb_has "$usb"  && { echo "$usb";  return 0; } ;;
  esac
  return 1
}

avisa_conectar(){ # avisa_conectar <etiqueta> <wifi_serial>
  local label="$1" wifi="$2"
  warn "$label no responde por WiFi ($wifi)"
  err  "  -> Conectalo por USB, desbloquealo y acepta 'Depuracion USB'."
  err  "  -> Luego ejecuta:  captura-movil.sh --preparar"
  notify "Falta $label" "Conectalo por USB y acepta 'Depuracion USB'. Despues corre: captura-movil.sh --preparar" critical
}

# Pone en modo TCP/IP los equipos que esten por USB (paso unico)
preparar(){
  local cambio=0
  for par in "A55:$A55_WIFI:$A55_USB" "Tab:$TAB_WIFI:$TAB_USB"; do
    local lbl="${par%%:*}" rest="${par#*:}" wifi="${rest%%:*}" usb="${rest#*:}"
    if adb_has "$usb"; then
      log "$lbl: activando TCP/IP 5555..."
      adb -s "$usb" tcpip 5555 >/dev/null 2>&1 && ok "$lbl en modo red" || warn "$lbl fallo"
      cambio=1
    else
      warn "$lbl no esta en USB (serial $usb)"
    fi
  done
  sleep 2
  for w in "$A55_WIFI" "$TAB_WIFI"; do adb connect "$w" >/dev/null 2>&1; done
  sleep 1
  adb_devices | sed 's/^/   conectado: /' >&2
  [ "$cambio" = 1 ] && notify "Equipos en modo red" "Ya puedes desconectar el cable y usar WiFi." \
                    || notify "Nada que preparar" "Los equipos no estaban por USB."
}

# ---------------------------------------------------------------------------
# Fuentes Android (scrcpy -> v4l2loopback)
# ---------------------------------------------------------------------------
feed_cam(){ # feed_cam <serial>
  local s="$1"
  pgrep -f "v4l2-sink=$CAM_DEV" >/dev/null 2>&1 && { ok "camara ya corre"; return 0; }
  setsid scrcpy -n -s "$s" --video-source=camera --camera-id="$CAM_ID" \
    --camera-size="$CAM_SIZE" --camera-fps="$CAM_FPS" \
    --v4l2-sink="$CAM_DEV" --no-playback --no-audio \
    </dev/null >"$LOG_DIR/feeds-cam.log" 2>&1 &
  ok "camara -> $CAM_DEV ($s)"
}

feed_tab(){ # feed_tab <serial>
  local s="$1"
  pactl list short sinks 2>/dev/null | grep -q "$TAB_SINK" || \
    pactl load-module module-null-sink sink_name="$TAB_SINK" \
      sink_properties=device.description=TabCapture >/dev/null 2>&1
  pgrep -f "v4l2-sink=$TAB_DEV" >/dev/null 2>&1 && { ok "pantalla ya corre"; return 0; }
  setsid env PULSE_SINK="$TAB_SINK" scrcpy -n -s "$s" --max-size="$TAB_MAX" \
    --max-fps="$TAB_FPS" --audio-buffer=300 --v4l2-sink="$TAB_DEV" \
    --no-video-playback </dev/null >"$LOG_DIR/feeds-tab.log" 2>&1 &
  ok "pantalla+audio -> $TAB_DEV ($s)"
  # mover el audio de scrcpy al sink aislado
  local i sid
  for i in $(seq 1 30); do
    sid=$(pactl list sink-inputs 2>/dev/null | awk '/Sink Input #/{id=$3}
          /application.name = "scrcpy"/{gsub("#","",id); print id; exit}')
    [ -n "${sid:-}" ] && { pactl move-sink-input "$sid" "$TAB_SINK" 2>/dev/null; break; }
    sleep 0.5
  done
}

espera_formato(){ # espera_formato <dev> <segundos>
  local dev="$1" n="${2:-30}" i
  for i in $(seq 1 "$n"); do
    v4l2-ctl -d "$dev" --get-fmt-video >/dev/null 2>&1 && return 0
    sleep 1
  done
  return 1
}

# ---------------------------------------------------------------------------
# iPhone (AirPlay -> RTP -> OBS gstreamer-source)
# ---------------------------------------------------------------------------
iphone_start(){
  local up=0
  pactl list short sinks 2>/dev/null | grep -q "$IPHONE_SINK" || \
    pactl load-module module-null-sink sink_name="$IPHONE_SINK" \
      sink_properties=device.description="iPhone Airplay" >/dev/null 2>&1
  if ! pgrep -x uxplay >/dev/null 2>&1; then
    : > "$LOG_DIR/uxplay.log"
    setsid uxplay -n "$IPHONE_NAME" -p "$IPHONE_PORT" \
      -vrtp "config-interval=1 ! udpsink host=127.0.0.1 port=$VIDEO_PORT" \
      -artp "pt=96 ! udpsink host=127.0.0.1 port=$AUDIO_PORT" \
      </dev/null >"$LOG_DIR/uxplay.log" 2>&1 &
    sleep 2; up=1
  fi
  pgrep -x uxplay >/dev/null 2>&1 || { err "UxPlay no arranco"; return 1; }
  ok "UxPlay anunciando como '$IPHONE_NAME'"
  setsid bash -c "exec gst-launch-1.0 -q udpsrc port=$AUDIO_PORT \
    ! application/x-rtp,media=audio,payload=96,clock-rate=44100,\
encoding-name=L16,format=S16BE,channels=2 ! rtpL16depay ! audioconvert \
    ! audioresample ! pulsesink device=$IPHONE_SINK" \
    </dev/null >"$LOG_DIR/audio.log" 2>&1 &
  ok "audio iPhone -> sink $IPHONE_SINK"
  [ "$up" = 1 ] && notify "iPhone listo" \
    "En el iPhone: Centro de control > Duplicar pantalla > $IPHONE_NAME"
  return 0
}

espera_iphone(){ # espera_iphone <segundos>
  local n="${1:-90}" i
  for i in $(seq 1 "$n"); do
    grep -qiE "Begin streaming|starting mirroring|Client identified" \
      "$LOG_DIR/uxplay.log" 2>/dev/null && return 0
    sleep 1
  done
  return 1
}

# ---------------------------------------------------------------------------
# Salidas: OBS / ffmpeg
# ---------------------------------------------------------------------------
obs_start(){ # obs_start <coleccion>
  local coll="$1" p
  if pgrep -x obs >/dev/null 2>&1; then
    warn "OBS ya corre; lo reinicio para que tome el formato actual de los loopbacks"
    p=$(pgrep -x obs); [ -n "$p" ] && kill $p 2>/dev/null; sleep 4
  fi
  # OBS debe abrir los loopbacks DESPUES de que scrcpy fije el formato
  case "$coll" in
    "$OBS_COLL_ANDROID")
      local devs=(); [ -n "${USAR_TAB:-}" ] && devs+=("$TAB_DEV")
      [ -n "${USAR_CAM:-}" ] && devs+=("$CAM_DEV")
      for d in "${devs[@]}"; do
        espera_formato "$d" 20 || warn "$d sin formato aun"
      done ;;
  esac
  setsid obs --collection "$coll" </dev/null >"$LOG_DIR/obs.log" 2>&1 &
  sleep 5
  pgrep -x obs >/dev/null 2>&1 && ok "OBS abierto con '$coll'" || { err "OBS no arranco"; return 1; }
}

ffmpeg_start(){ # ffmpeg_start <archivo> <segundos|0>
  local out="$1" secs="${2:-0}"
  [ -n "${USAR_TAB:-}" ] || { err "ffmpeg necesita la tablet como fondo"; return 1; }
  espera_formato "$TAB_DEV" 30 || { err "$TAB_DEV sin formato"; return 1; }
  local dur=(); [ "$secs" != "0" ] && dur=(-t "$secs")
  log "Grabando a $out ..."
  ffmpeg -nostdin -hide_banner -loglevel warning -y \
    -f v4l2 -input_format yuv420p -i "$TAB_DEV" \
    -f v4l2 -input_format yuv420p -i "$CAM_DEV" \
    -filter_complex "[1:v]crop=iw:ih*0.75:0:0,scale=200:200,format=rgba[c];\
[0:v][c]overlay=W-w-16:H-h-16" \
    -c:v libx264 -preset veryfast -crf 20 -r 30 "${dur[@]}" "$out"
  local rc=$?
  [ $rc -eq 0 ] && { ok "Guardado: $out"; notify "Grabacion lista" "$out"; } \
                || { err "ffmpeg fallo ($rc)"; }
  return $rc
}

# ---------------------------------------------------------------------------
# Parar todo
# ---------------------------------------------------------------------------
stop_all(){
  local p
  for pat in "v4l2-sink=$CAM_DEV" "v4l2-sink=$TAB_DEV"; do
    p=$(pgrep -f "$pat" 2>/dev/null); [ -n "$p" ] && kill $p 2>/dev/null
    sleep 0.5
    p=$(pgrep -f "$pat" 2>/dev/null); [ -n "$p" ] && kill -9 $p 2>/dev/null
  done
  p=$(pgrep -x uxplay 2>/dev/null);   [ -n "$p" ] && kill $p 2>/dev/null
  p=$(pgrep -f "udpsrc port=$AUDIO_PORT" 2>/dev/null); [ -n "$p" ] && kill $p 2>/dev/null
  sleep 1
  ok "fuentes detenidas (OBS se deja abierto a proposito)"
  notify "Captura detenida" "scrcpy y UxPlay cerrados"
}

# ---------------------------------------------------------------------------
# Menu interactivo
# ---------------------------------------------------------------------------
sel_devices(){
  echo >&2
  tty_out "${C_B}Dispositivos a capturar${C_0}\n"
  echo "  1) Solo camara A55" >&2
  echo "  2) Solo pantalla Tab A9+" >&2
  echo "  3) Solo iPhone 13 mini" >&2
  echo "  4) A55 + Tab" >&2
  echo "  5) Los tres" >&2
  local o; read -r -p "Opcion [5]: " o </dev/tty
  case "${o:-5}" in
    1) DEVICES="a55";; 2) DEVICES="tab";; 3) DEVICES="iphone";;
    4) DEVICES="a55,tab";; *) DEVICES="a55,tab,iphone";;
  esac
}
sel_link(){
  echo >&2; tty_out "${C_B}Enlace${C_0} (solo Android)\n"
  echo "  1) WiFi (rapido, sin cable)" >&2
  echo "  2) USB (mas estable, mejor para camara)" >&2
  echo "  3) Auto (WiFi y si falla USB)" >&2
  local o; read -r -p "Opcion [3]: " o </dev/tty
  case "${o:-3}" in 1) LINK="wifi";; 2) LINK="usb";; *) LINK="auto";; esac
}
sel_mode(){
  echo >&2; tty_out "${C_B}Salida${C_0}\n"
  echo "  1) OBS (colecciones + grabacion manual)" >&2
  echo "  2) ffmpeg directo (graba ya)" >&2
  local o; read -r -p "Opcion [1]: " o </dev/tty
  case "${o:-1}" in 1) MODE="obs";; 2) MODE="ffmpeg";; *) MODE="obs";; esac
  if [ "$MODE" = ffmpeg ]; then
    read -r -p "Segundos a grabar (0 = hasta Ctrl+C) [0]: " OUT_SECS </dev/tty
    OUT_SECS="${OUT_SECS:-0}"
  fi
}

menu(){
  tty_out "\n${C_B}=== Captura movil v$VERSION ===${C_0}\n"
  sel_devices; sel_link; sel_mode
  echo >&2
  tty_out "Resumen: ${C_Y}$DEVICES${C_0} | enlace ${C_Y}$LINK${C_0} | salida ${C_Y}$MODE${C_0}\n"
  local c; read -r -p "Arrancar? [S/n]: " c </dev/tty
  case "${c:-s}" in n|N) echo "cancelado" >&2; exit 0;; esac
  run
}

# ---------------------------------------------------------------------------
# Ejecucion
# ---------------------------------------------------------------------------
run(){
  check_deps >/dev/null 2>&1 || { check_deps; die "faltan dependencias" 2; }

  USAR_CAM=""; USAR_TAB=""; USAR_IPH=""
  case ",$DEVICES," in *,a55,*) USAR_CAM=1;; esac
  case ",$DEVICES," in *,tab,*) USAR_TAB=1;; esac
  case ",$DEVICES," in *,iphone,*) USAR_IPH=1;; esac

  # --- Android ---
  if [ -n "$USAR_CAM" ] || [ -n "$USAR_TAB" ]; then
    if [ -n "$USAR_CAM" ]; then
      if s=$(resolve_android "Galeria A55" "$A55_WIFI" "$A55_USB" "$LINK"); then
        feed_cam "$s"
      else
        avisa_conectar "Galeria A55" "$A55_WIFI"; USAR_CAM=""
      fi
    fi
    if [ -n "$USAR_TAB" ]; then
      if s=$(resolve_android "Tab A9+" "$TAB_WIFI" "$TAB_USB" "$LINK"); then
        feed_tab "$s"
      else
        avisa_conectar "Tab A9+" "$TAB_WIFI"; USAR_TAB=""
      fi
    fi
  fi

  # --- iPhone ---
  [ -n "$USAR_IPH" ] && iphone_start

  # --- Salida ---
  case "$MODE" in
    obs)
      if [ -n "$USAR_IPH" ] && [ -z "$USAR_CAM$USAR_TAB" ]; then
        obs_start "$OBS_COLL_IPHONE"
        espera_iphone 90 && notify "iPhone 13 mini DETECTADO" "Video y audio en OBS" \
                         || warn "iPhone aun no entra (revisa Duplicar pantalla)"
      else
        obs_start "$OBS_COLL_ANDROID"
      fi ;;
    ffmpeg)
      local f="$OUT_DIR/captura-$(date +%Y%m%d-%H%M%S).mp4"
      ffmpeg_start "$f" "${OUT_SECS:-0}" ;;
  esac

  ok "listo"
  [ -n "$USAR_IPH" ] && [ "$MODE" = obs ] && grep -qiE "streaming|mirror" "$LOG_DIR/uxplay.log" 2>/dev/null \
    && notify "Todo en marcha" "Video + audio en OBS. Dale Iniciar grabacion."
  return 0
}

# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
usage(){
  sed -n '2,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  echo
  echo "Opciones:"
  echo "  -d, --devices  a55,tab,iphone   (coma separada)"
  echo "  -l, --link     wifi|usb|auto    (default auto)"
  echo "  -m, --mode     obs|ffmpeg       (default obs)"
  echo "  -t, --time     SEGUNDOS         (ffmpeg; 0 = Ctrl+C)"
  echo "  -o, --output   ARCHIVO.mp4      (ffmpeg)"
  echo "  -y, --yes                       no preguntar"
  echo "      --check                     diagnostico"
  echo "      --preparar                  pone equipos USB en modo red"
  echo "      --stop                      detiene fuentes"
  echo "  -h, --help                      esta ayuda"
  echo "  -V, --version                   version"
}

DEVICES=""; LINK="auto"; MODE="obs"; OUT_SECS="0"; OUT_FILE=""; YES=0
while [ $# -gt 0 ]; do
  case "$1" in
    -d|--devices) DEVICES="${2:-}"; shift 2;;
    -l|--link)    LINK="${2:-auto}"; shift 2;;
    -m|--mode)    MODE="${2:-obs}"; shift 2;;
    -t|--time)    OUT_SECS="${2:-0}"; shift 2;;
    -o|--output)  OUT_FILE="${2:-}"; shift 2;;
    -y|--yes)     YES=1; shift;;
    --check)      check_deps; exit $?;;
    --preparar)   preparar; exit 0;;
    --stop)       stop_all; exit 0;;
    -h|--help)    usage; exit 0;;
    -V|--version) echo "captura-movil $VERSION"; exit 0;;
    *) die "opcion desconocida: $1 (usa -h)" 1;;
  esac
done

# ffmpeg_start usa OUT_FILE si se dio
if [ -n "$OUT_FILE" ]; then OUT_DIR="$(dirname -- "$OUT_FILE")"; fi

if [ -z "$DEVICES" ]; then
  menu
else
  [ "$MODE" = ffmpeg ] || [ -n "$OUT_SECS" ] || true
  if [ "$MODE" = ffmpeg ] && [ -n "$OUT_FILE" ]; then
    USAR_IPH=""; run_ffmpeg_direct(){
      check_deps >/dev/null 2>&1 || { check_deps; die "faltan dependencias" 2; }
      USAR_CAM=""; USAR_TAB=""
      case ",$DEVICES," in *,a55,*) USAR_CAM=1;; esac
      case ",$DEVICES," in *,tab,*) USAR_TAB=1;; esac
      [ -n "$USAR_TAB" ] || die "ffmpeg necesita 'tab' como fondo" 3
      RUN_SERIAL=$(resolve_android "Tab A9+" "$TAB_WIFI" "$TAB_USB" "$LINK") || die "Tab no disponible" 3
      feed_tab "$RUN_SERIAL"
      [ -n "$USAR_CAM" ] && { C=$(resolve_android "Galeria A55" "$A55_WIFI" "$A55_USB" "$LINK") && feed_cam "$C"; }
      ffmpeg_start "$OUT_FILE" "$OUT_SECS"
    }
    run_ffmpeg_direct; exit $?
  fi
  [ "$YES" = 1 ] || true
  run; exit $?
fi
