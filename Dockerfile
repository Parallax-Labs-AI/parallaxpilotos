FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive \
    DISPLAY=:1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    NO_AT_BRIDGE=0 \
    GTK_MODULES=gail:atk-bridge

RUN apt-get update && apt-get install -y --no-install-recommends \
    openbox \
    tigervnc-standalone-server \
    tigervnc-tools \
    novnc \
    websockify \
    chromium \
    pcmanfm \
    xdotool \
    scrot \
    xclip \
    xterm \
    dbus-x11 \
    at-spi2-core \
    python3-pyatspi \
    gir1.2-atspi-2.0 \
    ca-certificates \
    fonts-liberation \
    python3 \
    python3-fastapi \
    python3-uvicorn \
    python3-pydantic \
    python3-multipart \
    && rm -rf /var/lib/apt/lists/*

RUN useradd -m -s /bin/bash agent
USER agent
WORKDIR /home/agent

RUN mkdir -p /home/agent/workspace /home/agent/.vnc

COPY --chown=agent:agent start.sh /home/agent/start.sh
COPY --chown=agent:agent agent_api.py /home/agent/agent_api.py
RUN chmod +x /home/agent/start.sh

EXPOSE 6080 8000

CMD ["/home/agent/start.sh"]
