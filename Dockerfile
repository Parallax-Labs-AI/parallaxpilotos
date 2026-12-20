FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive \
    DISPLAY=:1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    NO_AT_BRIDGE=0 \
    GTK_MODULES=gail:atk-bridge

# Desktop and system dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    openbox \
    tigervnc-standalone-server \
    tigervnc-tools \
    novnc \
    websockify \
    chromium \
    chromium-sandbox \
    pcmanfm \
    xdotool \
    scrot \
    xclip \
    xterm \
    x11-utils \
    xauth \
    dbus-x11 \
    at-spi2-core \
    python3-pyatspi \
    python3-xdg \
    gir1.2-atspi-2.0 \
    ca-certificates \
    fonts-liberation \
    python3 \
    python3-venv \
    && rm -rf /var/lib/apt/lists/*

# Dedicated Python environment with access to system AT-SPI bindings
RUN python3 -m venv --system-site-packages /opt/pilotos-venv

ENV PATH="/opt/pilotos-venv/bin:${PATH}"

# Install correct Python API dependencies
RUN python -m pip install --no-cache-dir \
    fastapi \
    uvicorn \
    pydantic \
    python-multipart

# Verify dependencies
RUN python -c "import uvicorn, fastapi, pyatspi, python_multipart"

# Create non-root desktop user
RUN useradd -m -s /bin/bash agent

USER agent
WORKDIR /home/agent

RUN mkdir -p \
    /home/agent/workspace \
    /home/agent/.config/tigervnc \
    /home/agent/.local/state/tigervnc \
    && touch /home/agent/.Xauthority

COPY --chown=agent:agent start.sh /home/agent/start.sh
COPY --chown=agent:agent agent_api.py /home/agent/agent_api.py

RUN chmod +x /home/agent/start.sh

# Verify the actual FastAPI application loads before publishing
RUN AGENT_API_TOKEN=build-test python -c "from agent_api import app; print('Pilot OS API validation passed')"

EXPOSE 6080 8000

CMD ["/home/agent/start.sh"]