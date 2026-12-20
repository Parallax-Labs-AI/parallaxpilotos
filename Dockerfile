FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive \
    DISPLAY=:1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

# Install desktop, VNC/noVNC, Chromium, GUI automation tools, and Python + FastAPI
RUN apt-get update && apt-get install -y --no-install-recommends \
    openbox \
    tigervnc-standalone-server \
    novnc \
    websockify \
    chromium \
    xdotool \
    scrot \
    xclip \
    xterm \
    dbus-x11 \
    ca-certificates \
    fonts-liberation \
    python3 \
    python3-fastapi \
    python3-uvicorn \
    python3-pydantic \
    && rm -rf /var/lib/apt/lists/*

# Create non-root user for the AI desktop
RUN useradd -m -s /bin/bash agent
USER agent
WORKDIR /home/agent

RUN mkdir -p /home/agent/workspace

COPY --chown=agent:agent start.sh /home/agent/start.sh
COPY --chown=agent:agent agent_api.py /home/agent/agent_api.py
RUN chmod +x /home/agent/start.sh

# 6080 = noVNC web display, 8000 = FastAPI AI control server
EXPOSE 6080 8000

CMD ["/home/agent/start.sh"]
