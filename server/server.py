"""
KHSDownloader resolver server (optional).

Lets the app save from sites whose media is hidden behind scripts, by using
yt-dlp + ffmpeg on a machine you control (PC, Raspberry Pi, VPS).

    pip install -r requirements.txt
    KHS_TOKEN=choose-a-secret uvicorn server:app --host 0.0.0.0 --port 8000

Then in the app: Settings -> Resolver server -> http://<server-ip>:8000
Needs ffmpeg installed (for merging video+audio and for MP3).
Only use it for content you own or have permission to download.
"""
import os
import shutil
import tempfile
from typing import Optional
from urllib.parse import quote

import yt_dlp
from fastapi import FastAPI, Header, HTTPException, Request
from fastapi.responses import FileResponse
from pydantic import BaseModel
from starlette.background import BackgroundTask

TOKEN = os.environ.get("KHS_TOKEN", "")
app = FastAPI(title="KHSDownloader resolver")


def check(token: str) -> None:
    if TOKEN and token != TOKEN:
        raise HTTPException(status_code=401, detail="Invalid access token")


def short_error(e: Exception) -> str:
    return str(e).strip().split("\n")[-1][:300]


class ResolveBody(BaseModel):
    url: str


@app.get("/health")
def health(x_token: str = Header(default="")):
    check(x_token)
    return {"ok": True}


@app.post("/resolve")
def resolve(body: ResolveBody, request: Request, x_token: str = Header(default="")):
    check(x_token)
    try:
        with yt_dlp.YoutubeDL(
            {"quiet": True, "skip_download": True, "noplaylist": True}
        ) as ydl:
            info = ydl.extract_info(body.url, download=False)
    except Exception as e:  # noqa: BLE001
        raise HTTPException(status_code=400, detail=short_error(e))

    base = str(request.base_url).rstrip("/")

    def link(mode: str, height: Optional[int] = None, fmt: Optional[str] = None) -> str:
        q = f"{base}/file?url={quote(body.url, safe='')}&mode={mode}"
        if height:
            q += f"&height={height}"
        if fmt:
            q += f"&fmt={fmt}"
        if TOKEN:
            q += f"&token={quote(TOKEN)}"
        return q

    heights = sorted(
        {
            f["height"]
            for f in info.get("formats", [])
            if f.get("height") and f.get("vcodec") not in (None, "none")
        },
        reverse=True,
    )
    options = [
        {"label": f"{h}p · MP4", "kind": "video", "ext": "mp4", "url": link("video", h)}
        for h in heights
        if h >= 144
    ][:6]
    if not options:
        options.append(
            {"label": "Best quality · MP4", "kind": "video", "ext": "mp4", "url": link("video")}
        )
    options += [
        {"label": "MP3 · 192 kbps", "kind": "audio", "ext": "mp3", "url": link("audio", fmt="mp3")},
        {"label": "M4A · best", "kind": "audio", "ext": "m4a", "url": link("audio", fmt="m4a")},
    ]
    return {
        "title": info.get("title"),
        "thumbnail": info.get("thumbnail"),
        "duration": info.get("duration"),
        "uploader": info.get("uploader"),
        "options": options,
    }


@app.get("/file")
def file(
    url: str,
    mode: str = "video",
    height: Optional[int] = None,
    fmt: str = "mp3",
    token: str = "",
    x_token: str = Header(default=""),
):
    check(token or x_token)
    tmp = tempfile.mkdtemp(prefix="khs_")
    opts = {
        "quiet": True,
        "noplaylist": True,
        "outtmpl": os.path.join(tmp, "%(title).80s.%(ext)s"),
    }
    if mode == "audio":
        if fmt == "m4a":
            opts.update(
                format="bestaudio[ext=m4a]/bestaudio",
                postprocessors=[{"key": "FFmpegExtractAudio", "preferredcodec": "m4a"}],
            )
        else:
            opts.update(
                format="bestaudio/best",
                postprocessors=[
                    {"key": "FFmpegExtractAudio", "preferredcodec": "mp3", "preferredquality": "192"}
                ],
            )
    else:
        h = f"[height<={height}]" if height else ""
        opts.update(format=f"bestvideo{h}+bestaudio/best{h}", merge_output_format="mp4")
    try:
        with yt_dlp.YoutubeDL(opts) as ydl:
            ydl.download([url])
        names = os.listdir(tmp)
        if not names:
            raise RuntimeError("Nothing was downloaded")
    except Exception as e:  # noqa: BLE001
        shutil.rmtree(tmp, ignore_errors=True)
        raise HTTPException(status_code=400, detail=short_error(e))
    return FileResponse(
        os.path.join(tmp, names[0]),
        filename=names[0],
        background=BackgroundTask(shutil.rmtree, tmp, True),
    )
