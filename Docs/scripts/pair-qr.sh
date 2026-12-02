#!/bin/sh
# Shows a QR code in the terminal to add this computer to the OpenCode iPhone
# app (Add server → Scan).
#
# Usage (on the computer running `opencode serve`):
#   sh Docs/scripts/pair-qr.sh [port] [ip]
#   sh Docs/scripts/pair-qr.sh "https://…/auth/connect/<code>"
#
# Optional variables:
#   OPENCODE_CONNECT_URL      an already generated connect link (takes priority)
#   OPENCODE_SERVER_USERNAME  server user (defaults to "opencode")
#   OPENCODE_SERVER_PASSWORD  server password; if set, the QR carries it
#
# With a connect link (`/auth/connect/<code>`) the QR is that whole link: it
# expires in five minutes and the app redeems it for the session cookie.
# Without one, the script prefers, in this order: the IP you pass, the HTTPS
# address from `tailscale serve`, the Tailscale IP and the local network IP.
#
# Drawing the QR needs qrencode (brew install qrencode). Without it, the script
# only prints the link. Encoding the values needs python3.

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

# An address in 100.64.0.0/10 is Tailscale's.
is_tailscale_ip() {
  case "$1" in
    100.*)
      second="$(printf '%s' "$1" | cut -d. -f2)"
      [ "$second" -ge 64 ] && [ "$second" -le 127 ]
      ;;
    *) return 1 ;;
  esac
}

# This computer's Tailscale address, if there is one.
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

# HTTPS URL `tailscale serve` publishes the local server on, if it is
# configured. It is the preferred way: HTTPS under the MagicDNS name, with no
# open ports and no dependency on the local network.
tailscale_serve_url() {
  command -v tailscale >/dev/null 2>&1 || return 1
  tailscale serve status 2>/dev/null |
    awk 'match($0, /https:\/\/[A-Za-z0-9._-]+/) { print substr($0, RSTART, RLENGTH); exit }'
}

BASE_URL=""
NETWORK="local network"

# With a connect link, the QR is that link as it is.
if [ -n "$CONNECT_URL" ]; then
  BASE_URL="$(printf '%s' "$CONNECT_URL" | awk 'match($0, /https?:\/\/[A-Za-z0-9._-]+/) { print substr($0, RSTART, RLENGTH); exit }')"
  NETWORK="connect link"
elif [ -n "$HOST" ]; then
  BASE_URL="http://$HOST:$PORT"
  NETWORK="given"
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
  echo "Cannot find this computer's IP. Pass it as the second argument." >&2
  exit 1
fi

# Encodes a value so it can be used inside a URL query.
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
  echo "Install qrencode to see the QR here: brew install qrencode"
fi

echo ""
echo "Network: $NETWORK ($BASE_URL)"
if [ -n "$CONNECT_URL" ]; then
  echo "Connect link: it expires in 5 minutes and the app redeems it for the session cookie."
  echo "If it expires, generate another one with: make v2-pair"
fi
case "$NETWORK" in
  Tailscale*)
    echo "With Tailscale on, the iPhone needs neither user nor password."
    echo "The password is only included if you set OPENCODE_SERVER_PASSWORD."
    ;;
esac
if [ -z "$CONNECT_URL" ]; then
  if [ -n "$PASSWORD" ]; then
    echo "The QR carries the password: the server requires it to answer."
  else
    echo "No password: the server must start without OPENCODE_SERVER_PASSWORD"
    echo "(otherwise the app gets 401 Authentication required)."
  fi
fi
if [ "$NETWORK" = "Tailscale" ]; then
  echo "To serve over HTTPS with Tailscale: tailscale serve --bg 4096"
fi
echo "Link: $LINK"
