# Changelog

Formato basado en [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/)
y versionado [SemVer](https://semver.org/lang/es/).

## [1.0.0] — 2026-12-21

### Añadido
- Punto de entrada único `captura-movil.sh` con menú interactivo y modo CLI.
- Detección automática de dispositivos Android por WiFi y respaldo a USB.
- Orquestación del iPhone por AirPlay (UxPlay) con audio al sink `iPhoneAirplay`.
- Salidas: OBS Studio (colección Android o iPhone) y ffmpeg directo.
- Notificaciones con instrucciones cuando falta un dispositivo.
- Subcomandos `--check`, `--preparar`, `--stop`, `--version`.
- Configuración externa en `captura-movil.conf`.
- Documentación con diagrama de arquitectura y tabla de problemas conocidos.

### Corregido (respecto a los scripts sueltos)
- OBS se abre **después** de que scrcpy fije el formato del loopback.
- Se verifica que exista un único dueño de los puertos RTP.
- Uso de `pkill -x`/pidfiles en lugar de `pkill -f` (que mataba al propio script).

### Conocido
- `adb tcpip 5555` no persiste tras reiniciar el equipo Android.
- AirPlay no envía keyframe con pantalla estática.
- v4l2loopback no cambia resolución en caliente (afecta rotación con Android).
