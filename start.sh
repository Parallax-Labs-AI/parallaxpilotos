#!/bin/bash
set -e

# 1. Start a persistent D-Bus session so AT-SPI2 accessibility works across processes
eval "$(dbus-launch --sh-syntax)"
export DBUS_SESSION_BUS_ADDRESS

# 2. Configure VNC authentication (TigerVNC truncates passwords to 8 chars)
VNC_PASS="${VNC_PASSWORD:-$(head -c 16 /dev/urandom | base64 | tr -dc 'a-zA-Z0-9' | head -c 8)}"
mkdir -p ~/.vnc
printf "%s\n" "$VNC_PASS" | vncpasswd -f > ~/.vnc/passwd
chmod 600 ~/.vnc/passwd

if [ -z "$VNC_PASSWORD" ]; then
    echo "[PilotOS] Generated VNC_PASSWORD: $VNC_PASS"
fi

# 3. Start virtual X11 + VNC server with VncAuth enabled
vncserver :1 -geometry 1280x720 -depth 24 -SecurityTypes VncAuth -rfbauth ~/.vnc/passwd &
sleep 1

# 4. Launch AT-SPI2 registry daemon for accessibility tree inspection
/usr/libexec/at-spi-bus-launcher --launch-immediately &

# 5. Start Openbox window manager
openbox-session &

# 6. Launch Chromium with sandbox intact and accessibility tree enabled
chromium \
    --disable-dev-shm-usage \
    --force-renderer-accessibility \
    --start-maximized \
    "about:blank" &

# 7. Start noVNC web viewer on port 6080
websockify --web=/usr/share/novnc/ 6080 localhost:5901 &

# 8. Start FastAPI control server in the foreground on port 8000
exec uvicorn agent_api:app --host 0.0.0.0 --port 8000 --app-dir /home/agent
