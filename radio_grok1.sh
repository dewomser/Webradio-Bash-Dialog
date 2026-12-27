#!/bin/bash

for cmd in mpv kdialog curl python3; do
  command -v "$cmd" >/dev/null 2>&1 || {
    echo "Fehler: '$cmd' fehlt. Bitte installieren." >&2
    exit 1
  }
done

IPC_SOCKET="/tmp/webradio_mpv_$$.sock"
PLAYER_PID=""

cleanup() {
  if [ -n "$PLAYER_PID" ]; then
    kill "$PLAYER_PID" 2>/dev/null || true
  fi
  rm -f "$IPC_SOCKET"
}
trap cleanup EXIT

get_stream_url() {
  local search_name="$1"
  local proto="https"
  local domain="all.api.radio-browser.info"
  local path="json/stations/byname"
  local api_url="${proto}://${domain}/${path}/${search_name}?limit=1&order=clickcount&reverse=true"

  curl -s -A "SmaRPt-Webradio/1.0" "$api_url" \
    | grep -o '"url_resolved":"[^"]*"' \
    | head -n 1 \
    | cut -d'"' -f4
}

# Fragt den aktuellen Titel live über den mpv-Socket ab
get_live_title() {
  python3 -c '
import socket, json, sys
try:
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(1.0)
    s.connect(sys.argv[1])
    s.sendall(b"{\"command\": [\"get_property\", \"media-title\"]}\n")
    data = json.loads(s.recv(4096).decode("utf-8", errors="ignore").splitlines()[0])
    print(data.get("data", ""))
except Exception:
    pass
' "$IPC_SOCKET"
}

STATIONS=(
  "SWR3|SWR3"
  "DASDING|DASDING"
  "Deutschlandfunk|Deutschlandfunk"
  "181.fm Classic Hits|181.FM%20-%20Classic%20Hits"
)

play_station() {
  local display_name="$1"
  local query="$2"
  local url
  local current_title
  local rc

  if [ -n "$PLAYER_PID" ]; then
    kill "$PLAYER_PID" 2>/dev/null || true
  fi
  rm -f "$IPC_SOCKET"

  url=$(get_stream_url "$query")

  if [ -z "$url" ]; then
    kdialog --error "Konnte keine Stream-URL für '$display_name' finden." 2>/dev/null
    return
  fi

  # mpv mit IPC-Socket starten
  mpv --no-video --ao=pulse,pipewire,alsa \
      --input-ipc-server="$IPC_SOCKET" \
      "$url" >/dev/null 2>&1 &
  PLAYER_PID=$!

  sleep 2

  while kill -0 "$PLAYER_PID" 2>/dev/null; do
    current_title=$(get_live_title)
    if [ -z "$current_title" ]; then
      current_title="Verbinde / Kein Titel vom Sender übermittelt..."
    fi

    kdialog --title "Webradio: $display_name" \
            --yes-label "Titel aktualisieren" \
            --no-label "Sender wechseln" \
            --cancel-label "Beenden" \
            --yesnocancel "Sender: $display_name\n\nAktueller Titel:\n$current_title" \
            2>/dev/null
    rc=$?
# shellcheck disable=SC2181
    case $rc in
      0) continue ;;                                   # Titel aktualisieren
      1)                                               # Sender wechseln
        kill "$PLAYER_PID" 2>/dev/null || true
        PLAYER_PID=""
        return
        ;;
      *) exit 0 ;;                                     # Beenden
    esac
  done

  kdialog --error "Der Stream '$display_name' konnte nicht abgespielt werden." 2>/dev/null
}

while true; do
  MENU_ITEMS=()
  for i in "${!STATIONS[@]}"; do
    MENU_ITEMS+=("$i" "${STATIONS[$i]%%|*}")
  done

  if ! choice=$(kdialog --title "SmaRPt Webradio" \
                        --cancel-label "Beenden" \
                        --menu "Wähle einen Radiosender:" \
                        "${MENU_ITEMS[@]}" 2>/dev/null); then
    exit 0
  fi

  selected="${STATIONS[$choice]}"
  play_station "${selected%%|*}" "${selected#*|}"
done


