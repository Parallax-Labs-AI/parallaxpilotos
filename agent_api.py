import base64
import subprocess
from fastapi import FastAPI
from pydantic import BaseModel

app = FastAPI(title="AI Desktop Control API")


class ClickRequest(BaseModel):
    x: int
    y: int
    button: int = 1  # 1=left, 2=middle, 3=right
    double: bool = False


class TypeRequest(BaseModel):
    text: str


class KeyRequest(BaseModel):
    key: str  # e.g., "Return", "BackSpace", "ctrl+l", "Alt+Tab"


class ScrollRequest(BaseModel):
    x: int
    y: int
    direction: str = "down"  # "up" or "down"
    clicks: int = 3


@app.get("/health")
def health():
    return {"status": "ok"}


@app.get("/screenshot")
def screenshot():
    path = "/tmp/screen.png"
    subprocess.run(["scrot", "-o", path], check=True)
    with open(path, "rb") as f:
        encoded = base64.b64encode(f.read()).decode("utf-8")
    return {"image_base64": encoded, "width": 1280, "height": 720}


@app.post("/click")
def click(req: ClickRequest):
    subprocess.run(["xdotool", "mousemove", str(req.x), str(req.y)], check=True)
    if req.double:
        subprocess.run(["xdotool", "click", "--repeat", "2", str(req.button)], check=True)
    else:
        subprocess.run(["xdotool", "click", str(req.button)], check=True)
    return {"ok": True}


@app.post("/type")
def type_text(req: TypeRequest):
    subprocess.run(["xdotool", "type", "--delay", "20", req.text], check=True)
    return {"ok": True}


@app.post("/key")
def press_key(req: KeyRequest):
    subprocess.run(["xdotool", "key", req.key], check=True)
    return {"ok": True}


@app.post("/scroll")
def scroll(req: ScrollRequest):
    subprocess.run(["xdotool", "mousemove", str(req.x), str(req.y)], check=True)
    btn = "5" if req.direction == "down" else "4"
    subprocess.run(["xdotool", "click", "--repeat", str(req.clicks), btn], check=True)
    return {"ok": True}
