#!/bin/bash
set -Eeuo pipefail

export DISPLAY="${DISPLAY:-:1}"
export HOME="/home/agent"
export XAUTHORITY="$HOME/.Xauthority"
export XDG_RUNTIME_DIR="/tmp/pilotos-runtime-$(id -u)"

PYTHON="/opt/pilotos-venv/bin/python"
VNC_DIR="$HOME/.config/tigervnc"
WORKSPACE="$HOME/workspace"

PIDS=()

log() {
    echo "[PilotOS] $*"
}

cleanup() {
    log "Shutting down Parallax Pilot OS..."

    for pid in "${PIDS[@]}"; do
        kill "$pid" 2>/dev/null || true
    done

    vncserver -kill "$DISPLAY" >/dev/null 2>&1 || true

    if [ -n "${DBUS_SESSION_BUS_PID:-}" ]; then
        kill "$DBUS_SESSION_BUS_PID" 2>/dev/null || true
    fi

    wait 2>/dev/null || true
}

trap cleanup EXIT
trap 'exit 0' TERM INT
trap 'log "ERROR: Startup failed at line $LINENO"' ERR

log "========================================"
log "       Parallax Pilot OS"
log "========================================"
log "User: $(whoami)"
log "Architecture: $(uname -m)"
log "Display: $DISPLAY"

# 1. Prepare runtime directories

log "Preparing runtime directories..."

mkdir -p \
    "$WORKSPACE" \
    "$VNC_DIR" \
    "$HOME/.local/state/tigervnc" \
    "$XDG_RUNTIME_DIR"

chmod 700 "$XDG_RUNTIME_DIR"
touch "$XAUTHORITY"
chmod 600 "$XAUTHORITY"

# 2. Validate Python environment

log "Validating Python environment..."

if [ ! -x "$PYTHON" ]; then
    log "ERROR: Pilot OS Python environment is missing."
    exit 1
fi

"$PYTHON" -c "
import fastapi
import uvicorn
import pyatspi
import python_multipart
print('[PilotOS] Python dependencies validated.')
"

# 3. Start persistent D-Bus session

log "Starting D-Bus session..."

eval "$(dbus-launch --sh-syntax)"

export DBUS_SESSION_BUS_ADDRESS
export DBUS_SESSION_BUS_PID

log "D-Bus session initialized."

# 4. Configure VNC authentication

log "Configuring VNC authentication..."

if [ -z "${VNC_PASSWORD:-}" ]; then
    log "ERROR: VNC_PASSWORD must be provided."
    exit 1
fi

if [ "${#VNC_PASSWORD}" -lt 6 ]; then
    log "ERROR: VNC password must contain at least 6 characters."
    exit 1
fi

if [ "${#VNC_PASSWORD}" -gt 8 ]; then
    log "WARNING: TigerVNC uses only the first 8 password characters."
fi

printf '%s\n' "$VNC_PASSWORD" \
    | vncpasswd -f > "$VNC_DIR/passwd"

chmod 600 "$VNC_DIR/passwd"

# 5. Validate Control API authentication

if [ -z "${AGENT_API_TOKEN:-}" ]; then
    log "ERROR: AGENT_API_TOKEN must be provided."
    exit 1
fi

# 6. Start TigerVNC virtual display

log "Starting TigerVNC..."

vncserver "$DISPLAY" \
    -geometry 1280x720 \
    -depth 24 \
    -SecurityTypes VncAuth \
    -rfbauth "$VNC_DIR/passwd" \
    -localhost yes \
    -noxstartup

# Wait for X11 display readiness

DISPLAY_READY=0

for i in $(seq 1 30); do
    if xdpyinfo -display "$DISPLAY" >/dev/null 2>&1; then
        DISPLAY_READY=1
        break
    fi

    log "Waiting for X11 display ($i/30)..."
    sleep 1
done

if [ "$DISPLAY_READY" -ne 1 ]; then
    log "ERROR: X11 display failed to initialize."
    exit 1
fi

log "X11 display ready."

# 7. Start accessibility services

log "Starting AT-SPI2 accessibility services..."

if [ -x /usr/libexec/at-spi-bus-launcher ]; then
    /usr/libexec/at-spi-bus-launcher \
        --launch-immediately &

    PIDS+=("$!")
else
    log "WARNING: AT-SPI2 launcher not found."
fi

# 8. Start Openbox

log "Starting Openbox window manager..."

openbox-session &
OPENBOX_PID=$!
PIDS+=("$OPENBOX_PID")

sleep 1

if ! kill -0 "$OPENBOX_PID" 2>/dev/null; then
    log "ERROR: Openbox failed to start."
    exit 1
fi

# 9. Start Chromium

log "Starting Chromium..."

chromium \
    --disable-dev-shm-usage \
    --force-renderer-accessibility \
    --no-first-run \
    --no-default-browser-check \
    --start-maximized \
    "about:blank" &

CHROMIUM_PID=$!
PIDS+=("$CHROMIUM_PID")

# 10. Start noVNC

log "Starting noVNC on port 6080..."

websockify \
    --web=/usr/share/novnc/ \
    6080 \
    localhost:5901 &

NOVNC_PID=$!
PIDS+=("$NOVNC_PID")

# 11. Start FastAPI Control API

log "Starting Control API on port 8000..."

"$PYTHON" -m uvicorn agent_api:app \
    --host 0.0.0.0 \
    --port 8000 \
    --app-dir "$HOME" &

API_PID=$!
PIDS+=("$API_PID")

# 12. Wait for API readiness

API_READY=0

for i in $(seq 1 30); do
    if ! kill -0 "$API_PID" 2>/dev/null; then
        log "ERROR: Control API exited during startup."
        exit 1
    fi

    if "$PYTHON" -c "
import urllib.request
with urllib.request.urlopen(
    'http://127.0.0.1:8000/health',
    timeout=2
) as response:
    assert response.status == 200
" >/dev/null 2>&1; then
        API_READY=1
        break
    fi

    sleep 1
done

if [ "$API_READY" -ne 1 ]; then
    log "ERROR: Control API failed to become healthy."
    exit 1
fi

# 13. Report startup status

log "========================================"
log "       Parallax Pilot OS Ready"
log "========================================"
log "Desktop:      1280x720"
log "Control API:  Port 8000"
log "noVNC:        Port 6080"
log "Workspace:    $WORKSPACE"
log "API Auth:     Enabled"
log "VNC Auth:     Enabled"
log "========================================"

# 14. Monitor essential services

while true; do
    if ! kill -0 "$API_PID" 2>/dev/null; then
        log "ERROR: Control API stopped unexpectedly."
        exit 1
    fi

    if ! kill -0 "$NOVNC_PID" 2>/dev/null; then
        log "ERROR: noVNC stopped unexpectedly."
        exit 1
    fi

    if ! kill -0 "$OPENBOX_PID" 2>/dev/null; then
        log "ERROR: Openbox stopped unexpectedly."
        exit 1
    fi

    if ! xdpyinfo -display "$DISPLAY" >/dev/null 2>&1; then
        log "ERROR: Virtual display stopped responding."
        exit 1
    fi

    sleep 2
done