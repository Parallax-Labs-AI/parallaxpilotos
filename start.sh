#!/bin/bash
set -e

trap 'echo "[PilotOS] Startup failed at line $LINENO" >&2' ERR

echo "[PilotOS] Starting Parallax Pilot OS..."

# 1. Start persistent D-Bus session
echo "[PilotOS] Starting D-Bus..."
eval "$(dbus-launch --sh-syntax)"
export DBUS_SESSION_BUS_ADDRESS

# 2. Configure TigerVNC authentication
echo "[PilotOS] Configuring VNC authentication..."

VNC_PASS="${VNC_PASSWORD:-$(python3 -c 'import secrets; print(secrets.token_hex(4))')}"
VNC_DIR="$HOME/.config/tigervnc"

mkdir -p "$VNC_DIR"
mkdir -p "$HOME/.local/state/tigervnc"

printf "%s\n" "$VNC_PASS" | vncpasswd -f > "$VNC_DIR/passwd"
chmod 600 "$VNC_DIR/passwd"

if [ -z "${VNC_PASSWORD:-}" ]; then
    echo "[PilotOS] Warning: Generated an ephemeral VNC password."
    echo "[PilotOS] Set VNC_PASSWORD to enable viewer access."
fi

# 3. Start virtual X11 and VNC server
echo "[PilotOS] Starting TigerVNC..."

vncserver :1 \
    -geometry 1280x720 \
    -depth 24 \
    -SecurityTypes VncAuth \
    -rfbauth "$VNC_DIR/passwd" \
    -localhost yes \
    -noxstartup

# Wait until the X11 display is ready
DISPLAY_READY=0

for i in $(seq 1 30); do
    if xdpyinfo -display "$DISPLAY" >/dev/null 2>&1; then
        DISPLAY_READY=1
        break
    fi
    sleep 1
done

if [ "$DISPLAY_READY" -ne 1 ]; then
    echo "[PilotOS] ERROR: X11 display failed to start."
    exit 1
fi

echo "[PilotOS] X11 display is ready."

# 4. Start AT-SPI2 accessibility services
echo "[PilotOS] Starting accessibility services..."

/usr/libexec/at-spi-bus-launcher --launch-immediately &

# 5. Start Openbox window manager
echo "[PilotOS] Starting Openbox..."
openbox-session &

sleep 1

# 6. Start Chromium with sandbox enabled
echo "[PilotOS] Starting Chromium..."

chromium \
    --disable-dev-shm-usage \
    --force-renderer-accessibility \
    --no-first-run \
    --no-default-browser-check \
    --start-maximized \
    "about:blank" &

# 7. Start noVNC web viewer
echo "[PilotOS] Starting noVNC on port 6080..."

websockify \
    --web=/usr/share/novnc/ \
    6080 \
    localhost:5901 &

# 8. Start FastAPI control server
echo "[PilotOS] Starting Control API on port 8000..."

exec python3 -m uvicorn agent_api:app \
    --host 0.0.0.0 \
    --port 8000 \
    --app-dir /home/agent