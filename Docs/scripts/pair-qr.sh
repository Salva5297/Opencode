#!/bin/sh
# Muestra en la terminal un código QR para añadir este ordenador a la app
# OpenCode del iPhone (Añadir servidor → Escanear).
#
# Uso (en el ordenador donde corre `opencode serve`):
#   sh Docs/scripts/pair-qr.sh [puerto] [ip]
#   sh Docs/scripts/pair-qr.sh "https://…/auth/connect/<código>"
#
# Variables opcionales:
#   OPENCODE_CONNECT_URL      enlace de conexión ya generado (tiene prioridad)
#   OPENCODE_SERVER_USERNAME  usuario del servidor (por defecto "opencode")
#   OPENCODE_SERVER_PASSWORD  contraseña del servidor; si se define, el QR la contiene
#
# Con un enlace de conexión (`/auth/connect/<código>`) el QR es ese enlace
# completo: caduca en cinco minutos y la app lo canjea por la cookie de sesión.
# Sin él, el script prefiere, por este orden: la IP que pases, la dirección
# HTTPS de `tailscale serve`, la IP de Tailscale y la IP de la red local.
#
# Dibujar el QR necesita qrencode (brew install qrencode). Sin él, el script
# imprime solo el enlace. Necesita python3 para codificar los valores.

set -eu

FIRST="${1:-}"
CONNECT_URL="${OPENCODE_CONNECT_URL:-}"

if [ -n "$FIRST" ]; then
  case "$FIRST" in
    http://*|https://*)
      if [ -z "$CONNECT_URL" ]; then
        CONNECT_URL="$FIRST"
      fi
      PORT="${2:-4096}"
      HOST=""
      ;;
    *)
      PORT="$FIRST"
      HOST="${2:-}"
      ;;
  esac
else
  PORT="${1:-4096}"
  HOST="${2:-}"
fi

USER_NAME="${OPENCODE_SERVER_USERNAME:-opencode}"
PASSWORD="${OPENCODE_SERVER_PASSWORD:-}"

# Una dirección 100.64.0.0/10 es de Tailscale.
is_tailscale_ip() {
  case "$1" in
    100.*)
      second="$(printf '%s' "$1" | cut -d. -f2)"
      [ "$second" -ge 64 ] && [ "$second" -le 127 ]
      ;;
    *) return 1 ;;
  esac
}

# Dirección de Tailscale de este ordenador, si la hay.
tailscale_ip() {
  if command -v tailscale >/dev/null 2>&1; then
    for candidate in $(tailscale ip -4 2>/dev/null || true); do
      if is_tailscale_ip "$candidate"; then
        echo "$candidate"
        return 0
      fi
    done
  fi

  for candidate in $(ifconfig 2>/dev/null | awk '/^utun/ {t = 1; next} /^[^ \t]/ {t = 0} t && $1 == "inet" {print $2}'); do
    if is_tailscale_ip "$candidate"; then
      echo "$candidate"
      return 0
    fi
  done

  return 1
}

# URL HTTPS con la que `tailscale serve` publica el servidor local, si está
# configurado. Es la vía preferida: HTTPS con el nombre MagicDNS, sin abrir
# puertos ni depender de la red local.
tailscale_serve_url() {
  command -v tailscale >/dev/null 2>&1 || return 1
  tailscale serve status 2>/dev/null |
    awk 'match($0, /https:\/\/[A-Za-z0-9._-]+/) { print substr($0, RSTART, RLENGTH); exit }'
}

BASE_URL=""
NETWORK="red local"

# Con un enlace de conexión, el QR es ese enlace tal cual.
if [ -n "$CONNECT_URL" ]; then
  BASE_URL="$(printf '%s' "$CONNECT_URL" | awk 'match($0, /https?:\/\/[A-Za-z0-9._-]+/) { print substr($0, RSTART, RLENGTH); exit }')"
  NETWORK="enlace de conexión"
elif [ -n "$HOST" ]; then
  BASE_URL="http://$HOST:$PORT"
  NETWORK="indicada"
else
  SERVE_URL="$(tailscale_serve_url || true)"
  if [ -n "$SERVE_URL" ]; then
    BASE_URL="$SERVE_URL"
    NETWORK="Tailscale serve (HTTPS)"
  else
    HOST="$(tailscale_ip || true)"
    if [ -n "$HOST" ]; then
      BASE_URL="http://$HOST:$PORT"
      NETWORK="Tailscale"
    fi
  fi
fi

if [ -z "$CONNECT_URL" ] && [ -z "$BASE_URL" ]; then
  if [ "$(uname -s)" = "Darwin" ]; then
    HOST="$(ipconfig getifaddr en0 2>/dev/null || true)"
  else
    HOST="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
  fi
  if [ -n "$HOST" ]; then
    BASE_URL="http://$HOST:$PORT"
  fi
fi

if [ -z "$CONNECT_URL" ] && [ -z "$BASE_URL" ]; then
  echo "No encuentro la IP de este ordenador. Pásala como segundo argumento." >&2
  exit 1
fi

# Codifica un valor para usarlo dentro de una consulta de URL.
urlencode() {
  python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"
}

if [ -n "$CONNECT_URL" ]; then
  LINK="$CONNECT_URL"
else
  LINK="opencode://pair?url=$(urlencode "$BASE_URL")&user=$(urlencode "$USER_NAME")&name=$(urlencode "$(hostname -s)")"

  if [ -n "$PASSWORD" ]; then
    LINK="$LINK&password=$(urlencode "$PASSWORD")"
  fi
fi

if command -v qrencode >/dev/null 2>&1; then
  qrencode -t ANSIUTF8 "$LINK"
else
  echo "Instala qrencode para ver el QR aquí: brew install qrencode"
fi

echo ""
echo "Red: $NETWORK ($BASE_URL)"
if [ -n "$CONNECT_URL" ]; then
  echo "Enlace de conexión: caduca en 5 minutos y la app lo canjea por la cookie de sesión."
  echo "Si caduca, genera otro con: make v2-pair"
fi
case "$NETWORK" in
  Tailscale*)
    echo "Con Tailscale activo en el iPhone no hace falta usuario ni contraseña."
    echo "Solo se incluye la contraseña si defines OPENCODE_SERVER_PASSWORD."
    ;;
esac
if [ -z "$CONNECT_URL" ]; then
  if [ -n "$PASSWORD" ]; then
    echo "El QR lleva la contraseña: el servidor la exige para responder."
  else
    echo "Sin contraseña: el servidor debe arrancar sin OPENCODE_SERVER_PASSWORD"
    echo "(si no, la app recibe 401 Authentication required)."
  fi
fi
if [ "$NETWORK" = "Tailscale" ]; then
  echo "Para servir por HTTPS con Tailscale: tailscale serve --bg 4096"
fi
echo "Enlace: $LINK"
