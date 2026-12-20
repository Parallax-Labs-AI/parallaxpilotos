#!/bin/bash
set -e

# 1. Start virtual X11 + VNC server
vncserver :1 -geometry 1280x720 -depth 24 -SecurityTypes None --I-KNOW-THIS-IS-INSECURE &
sleep 1

# 2. Start Openbox window manager
openbox-session &

# 3. Launch Chromium in the background (--no-sandbox & --disable-dev-shm-usage prevent container crashes)
chromium --no-sandbox --disable-dev-shm-usage --start-maximized "about:blank" &

# 4. Start noVNC web viewer on port 6080
websockify --web=/usr/share/novnc/ 6080 localhost:5901 &

# 5. Start FastAPI control server in the foreground on port 8000
exec uvicorn agent_api:app --host 0.0.0.0 --port 8000 --app-dir /home/agent
