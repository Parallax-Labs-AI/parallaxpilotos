import base64
import os
import secrets
import subprocess
from pathlib import Path
from typing import Any

import pyatspi
from fastapi import Depends, FastAPI, File, HTTPException, Security, UploadFile
from fastapi.responses import FileResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel

WORKSPACE_DIR = Path("/home/agent/workspace").resolve()
WORKSPACE_DIR.mkdir(parents=True, exist_ok=True)

API_TOKEN = os.environ.get("AGENT_API_TOKEN")
if not API_TOKEN:
    API_TOKEN = secrets.token_urlsafe(24)
    print(f"[PilotOS] Generated AGENT_API_TOKEN: {API_TOKEN}", flush=True)

security = HTTPBearer()


def verify_token(credentials: HTTPAuthorizationCredentials = Security(security)):
    if not secrets.compare_digest(credentials.credentials, API_TOKEN):
        raise HTTPException(status_code=401, detail="Invalid or missing bearer token")
    return credentials.credentials


def safe_workspace_path(rel_path: str) -> Path:
    clean = rel_path.lstrip("/")
    target = (WORKSPACE_DIR / clean).resolve()
    if target != WORKSPACE_DIR and WORKSPACE_DIR not in target.parents:
        raise HTTPException(status_code=400, detail="Path escapes workspace sandbox")
    return target


app = FastAPI(title="ParallaxPilot-OS Control API")


class ClickRequest(BaseModel):
    x: int
    y: int
    button: int = 1
    double: bool = False


class TypeRequest(BaseModel):
    text: str


class KeyRequest(BaseModel):
    key: str


class ScrollRequest(BaseModel):
    x: int
    y: int
    direction: str = "down"
    clicks: int = 3


class FileWriteRequest(BaseModel):
    path: str
    content: str
    encoding: str = "utf-8"  # "utf-8" or "base64"


# --- Health (Unauthenticated for container healthchecks) ---


@app.get("/health")
def health():
    return {"status": "ok"}


# --- GUI Control Endpoints ---


@app.get("/screenshot", dependencies=[Depends(verify_token)])
def screenshot():
    path = "/tmp/screen.png"
    subprocess.run(["scrot", "-o", path], check=True)
    with open(path, "rb") as f:
        encoded = base64.b64encode(f.read()).decode("utf-8")
    return {"image_base64": encoded, "width": 1280, "height": 720}


@app.post("/click", dependencies=[Depends(verify_token)])
def click(req: ClickRequest):
    subprocess.run(["xdotool", "mousemove", str(req.x), str(req.y)], check=True)
    if req.double:
        subprocess.run(["xdotool", "click", "--repeat", "2", str(req.button)], check=True)
    else:
        subprocess.run(["xdotool", "click", str(req.button)], check=True)
    return {"ok": True}


@app.post("/type", dependencies=[Depends(verify_token)])
def type_text(req: TypeRequest):
    subprocess.run(["xdotool", "type", "--delay", "20", req.text], check=True)
    return {"ok": True}


@app.post("/key", dependencies=[Depends(verify_token)])
def press_key(req: KeyRequest):
    subprocess.run(["xdotool", "key", req.key], check=True)
    return {"ok": True}


@app.post("/scroll", dependencies=[Depends(verify_token)])
def scroll(req: ScrollRequest):
    subprocess.run(["xdotool", "mousemove", str(req.x), str(req.y)], check=True)
    btn = "5" if req.direction == "down" else "4"
    subprocess.run(["xdotool", "click", "--repeat", str(req.clicks), btn], check=True)
    return {"ok": True}


@app.post("/open-file-manager", dependencies=[Depends(verify_token)])
def open_file_manager():
    subprocess.Popen(["pcmanfm", str(WORKSPACE_DIR)])
    return {"ok": True}


# --- Workspace File Management API ---


@app.get("/files/list", dependencies=[Depends(verify_token)])
def list_files(path: str = ""):
    target = safe_workspace_path(path)
    if not target.exists() or not target.is_dir():
        raise HTTPException(status_code=404, detail="Directory not found")
    items = []
    for entry in sorted(target.iterdir(), key=lambda p: (not p.is_dir(), p.name.lower())):
        stat = entry.stat()
        items.append({
            "name": entry.name,
            "path": str(entry.relative_to(WORKSPACE_DIR)),
            "is_dir": entry.is_dir(),
            "size": stat.st_size,
            "modified": stat.st_mtime,
        })
    return {"path": str(target.relative_to(WORKSPACE_DIR)), "items": items}


@app.get("/files/read", dependencies=[Depends(verify_token)])
def read_file(path: str, as_base64: bool = False):
    target = safe_workspace_path(path)
    if not target.is_file():
        raise HTTPException(status_code=404, detail="File not found")
    raw = target.read_bytes()
    if as_base64:
        return {"path": path, "encoding": "base64", "content": base64.b64encode(raw).decode("ascii")}
    return {"path": path, "encoding": "utf-8", "content": raw.decode("utf-8", errors="replace")}


@app.post("/files/write", dependencies=[Depends(verify_token)])
def write_file(req: FileWriteRequest):
    target = safe_workspace_path(req.path)
    target.parent.mkdir(parents=True, exist_ok=True)
    if req.encoding == "base64":
        target.write_bytes(base64.b64decode(req.content))
    else:
        target.write_text(req.content, encoding="utf-8")
    return {"ok": True, "path": req.path, "size": target.stat().st_size}


@app.post("/files/upload", dependencies=[Depends(verify_token)])
async def upload_file(file: UploadFile = File(...), subdir: str = ""):
    dest_dir = safe_workspace_path(subdir)
    dest_dir.mkdir(parents=True, exist_ok=True)
    filename = Path(file.filename or "upload.bin").name
    target = safe_workspace_path(str(Path(subdir) / filename))
    data = await file.read()
    target.write_bytes(data)
    return {"ok": True, "path": str(target.relative_to(WORKSPACE_DIR)), "size": len(data)}


@app.get("/files/download", dependencies=[Depends(verify_token)])
def download_file(path: str):
    target = safe_workspace_path(path)
    if not target.is_file():
        raise HTTPException(status_code=404, detail="File not found")
    return FileResponse(target, filename=target.name)


@app.delete("/files", dependencies=[Depends(verify_token)])
def delete_file(path: str):
    target = safe_workspace_path(path)
    if target == WORKSPACE_DIR or not target.exists():
        raise HTTPException(status_code=400, detail="Cannot delete target")
    if target.is_dir():
        import shutil
        shutil.rmtree(target)
    else:
        target.unlink()
    return {"ok": True}


# --- AT-SPI2 Accessibility Tree API ---


def serialize_node(node: Any, depth: int, max_depth: int) -> dict | None:
    if node is None or depth > max_depth:
        return None
    try:
        role = node.getRoleName()
        name = node.name or ""
        state_set = node.getState()
        states = [pyatspi.stateToString(s) for s in state_set.getStates()]

        # Skip invisible/offscreen noise unless it has children worth inspecting
        if "showing" not in states and depth > 1:
            return None

        bbox = None
        try:
            comp = node.queryComponent()
            ext = comp.getExtents(pyatspi.DESKTOP_COORDS)
            if ext.width > 0 and ext.height > 0:
                bbox = {
                    "x": ext.x,
                    "y": ext.y,
                    "width": ext.width,
                    "height": ext.height,
                    "center_x": ext.x + ext.width // 2,
                    "center_y": ext.y + ext.height // 2,
                }
        except Exception:
            pass

        children = []
        if depth < max_depth:
            for i in range(min(node.childCount, 60)):
                child_dict = serialize_node(node.getChildAtIndex(i), depth + 1, max_depth)
                if child_dict is not None:
                    children.append(child_dict)

        if not name and not children and role in ("panel", "filler", "section", "frame"):
            return None

        item: dict[str, Any] = {"role": role}
        if name:
            item["name"] = name
        if bbox:
            item["bbox"] = bbox
        if children:
            item["children"] = children
        return item
    except Exception:
        return None


@app.get("/accessibility/tree", dependencies=[Depends(verify_token)])
def accessibility_tree(max_depth: int = 6):
    desktop = pyatspi.Registry.getDesktop(0)
    apps = []
    for i in range(desktop.childCount):
        app_node = desktop.getChildAtIndex(i)
        serialized = serialize_node(app_node, depth=0, max_depth=min(max_depth, 10))
        if serialized:
            apps.append(serialized)
    return {"desktop": apps}
