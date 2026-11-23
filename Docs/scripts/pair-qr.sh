#!/bin/sh
# Muestra en la terminal un código QR para añadir este ordenador a la app
# OpenCode del iPhone (Añadir servidor → Escanear).
#
# Uso (en el ordenador donde corre `opencode serve`):
#   sh Docs/scripts/pair-qr.sh [puerto] [ip]
#
# Variables opcionales:
#   OPENCODE_SERVER_USERNAME  usuario del servidor (por defecto "opencode")
#   OPENCODE_SERVER_PASSWORD  contraseña del servidor; si se define, el QR la contiene
#
# Dibujar el QR necesita qrencode (brew install qrencode). Sin él, el script
# imprime solo el enlace. Necesita python3 para codificar los valores.

set -eu

PORT="${1:-4096}"
HOST="${2:-}"
USER_NAME="${OPENCODE_SERVER_USERNAME:-opencode}"
PASSWORD="${OPENCODE_SERVER_PASSWORD:-}"

if [ -z "$HOST" ]; then
  if [ "$(uname -s)" = "Darwin" ]; then
    HOST="$(ipconfig getifaddr en0 2>/dev/null || true)"
  else
    HOST="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
  fi
fi

if [ -z "$HOST" ]; then
  echo "No encuentro la IP de este ordenador. Pásala como segundo argumento." >&2
  exit 1
fi

# Codifica un valor para usarlo dentro de una consulta de URL.
urlencode() {
  python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"
}

LINK="opencode://pair?url=$(urlencode "http://$HOST:$PORT")&user=$(urlencode "$USER_NAME")&name=$(urlencode "$(hostname -s)")"

if [ -n "$PASSWORD" ]; then
  LINK="$LINK&password=$(urlencode "$PASSWORD")"
fi

if command -v qrencode >/dev/null 2>&1; then
  qrencode -t ANSIUTF8 "$LINK"
else
  echo "Instala qrencode para ver el QR aquí: brew install qrencode"
fi

echo ""
echo "Enlace: $LINK"
