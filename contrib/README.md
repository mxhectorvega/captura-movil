# contrib

Ejemplos de integracion con el escritorio. **Ajusta las rutas** (`/home/TU_USUARIO/...`)
antes de usarlos.

- `captura-movil.desktop` — abre el menu interactivo en una terminal (usa `foot`).
- `captura-movil-stop.desktop` — atajo para `captura-movil.sh --stop`.

Instalacion:

```bash
cp contrib/*.desktop ~/.local/share/applications/
sed -i "s#/home/vega#$HOME#g" ~/.local/share/applications/captura-movil*.desktop
update-desktop-database ~/.local/share/applications
```
