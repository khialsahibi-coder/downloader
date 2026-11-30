"""
KHSDownloader resolver server (optional).

Runs on a machine you control (PC, Raspberry Pi, VPS) and does the heavy lifting
for the app:
  * yt-dlp + ffmpeg  -> Facebook, YouTube, Instagram, TikTok, X, Vimeo ... (1000+ sites)
  * Telethon         -> Telegram posts (needs YOUR Telegram login, see README)

    pip install -r requirements.txt
    KHS_TOKEN=choose-a-secret uvicorn server:app --host 0.0.0.0 --port 8000

Optional environment variables
    KHS_TOKEN     access token the app must send (REQUIRED if the server is reachable by others)
    KHS_COOKIES   path to a Netscape cookies.txt (default: cookies.txt next to this file)
    TG_API_ID, TG_API_HASH, TG_SESSION   enable Telegram (run tg_login.py once)

Only use it for content you own or have permission to download.
"""
import asyncio
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
from contextlib import asynccontextmanager
from typing import List, Optional
from urllib.parse import quote

import yt_dlp
from fastapi import FastAPI, Header, HTTPException, Request
from fastapi.responses import FileResponse, StreamingResponse
from pydantic import BaseModel
from starlette.background import BackgroundTask
from yt_dlp.version import __version__ as YTDLP_VERSION

TOKEN = os.environ.get("KHS_TOKEN", "")
COOKIES = os.environ.get(
    "KHS_COOKIES", os.path.join(os.path.dirname(os.path.abspath(__file__)), "cookies.txt")
)
TG_API_ID = os.environ.get("TG_API_ID", "")
TG_API_HASH = os.environ.get("TG_API_HASH", "")
TG_SESSION = os.environ.get("TG_SESSION", "")

tg = None  # Telethon client, set in lifespan when configured


# --------------------------------------------------------------- lifecycle
@asynccontextmanager
async def lifespan(_app):
    global tg
    if TG_API_ID and TG_API_HASH and TG_SESSION:
        try:
            from telethon import TelegramClient
            from telethon.sessions import StringSession

            client = TelegramClient(StringSession(TG_SESSION), int(TG_API_ID), TG_API_HASH)
            await client.connect()
            if await client.is_user_authorized():
                tg = client
                print("Telegram: connected")
            else:
                print("Telegram: session is not authorised - run tg_login.py again")
        except Exception as e:  # noqa: BLE001
            print("Telegram disabled:", e)
    yield
    if tg is not None:
        await tg.disconnect()


app = FastAPI(title="KHSDownloader resolver", lifespan=lifespan)


# ----------------------------------------------------------------- helpers
def check(token: str) -> None:
    if TOKEN and token != TOKEN:
        raise HTTPException(status_code=401, detail="Invalid access token")


def has_cookies() -> bool:
    return bool(COOKIES) and os.path.isfile(COOKIES)


def ydl_base() -> dict:
    o = {
        "quiet": True,
        "no_warnings": True,
        "noplaylist": True,
        "playlist_items": "1",
        "socket_timeout": 30,
        "retries": 3,
    }
    if has_cookies():
        o["cookiefile"] = COOKIES
    return o


def friendly(e: Exception, url: str) -> str:
    """Turn a yt-dlp error into something actionable."""
    raw = re.sub(r"\x1b\[[0-9;]*m", "", str(e)).strip()
    msg = raw.split("\n")[-1][:240]
    low = raw.lower()
    host = url.lower()
    if "t.me/" in host or "telegram.me/" in host:
        if tg is None:
            return (
                "Telegram posts need a Telegram login on the server "
                "(set TG_API_ID, TG_API_HASH and TG_SESSION - see README). " + msg
            )
    needs_login = any(
        k in low
        for k in (
            "login", "log in", "logged in", "sign in", "cookies", "private",
            "registered users", "confirm your age", "age-restricted",
            "members-only", "authentication", "not available",
        )
    )
    if needs_login:
        tip = (
            "your cookies.txt may have expired - export it again"
            if has_cookies()
            else "put a cookies.txt from a logged-in browser next to server.py"
        )
        return f"{msg} - this post needs a login: {tip}."
    if "cannot parse data" in low or "unable to extract" in low or (
        "unsupported url" in low and "facebook" in host
    ):
        return (
            msg + " - the site changed. Update yt-dlp on the server "
            "(pip install -U yt-dlp) and restart it."
        )
    return msg


class ResolveBody(BaseModel):
    url: str


# ------------------------------------------------------------------ health
@app.get("/health")
def health(x_token: str = Header(default="")):
    check(x_token)
    return {
        "ok": True,
        "yt_dlp": YTDLP_VERSION,
        "ffmpeg": shutil.which("ffmpeg") is not None,
        "cookies": has_cookies(),
        "telegram": tg is not None,
    }


@app.post("/update")
def update(x_token: str = Header(default="")):
    """pip install -U yt-dlp (sites break often). Needs KHS_TOKEN to be set."""
    if not TOKEN:
        raise HTTPException(status_code=403, detail="Set KHS_TOKEN to enable remote updates")
    check(x_token)
    r = subprocess.run(
        [sys.executable, "-m", "pip", "install", "-U", "yt-dlp"],
        capture_output=True,
        text=True,
        timeout=300,
    )
    return {
        "ok": r.returncode == 0,
        "output": (r.stdout + r.stderr)[-600:],
        "note": "Restart the server to use the new version.",
    }


# ------------------------------------------------------- cookie sync (browser)
_cookie_lock = threading.Lock()
_DOMAIN_RE = re.compile(r"^\.?[A-Za-z0-9][A-Za-z0-9.-]*$")


class CookieItem(BaseModel):
    name: str
    value: str
    domain: str
    path: str = "/"
    secure: bool = True
    httpOnly: bool = False
    expires: int = 0


class CookieBody(BaseModel):
    cookies: List[CookieItem]


def _clean(v: str) -> str:
    return re.sub(r"[\t\r\n\x00]", "", v)


def merge_cookies(path: str, items) -> int:
    """Merge cookies into a Netscape cookies.txt (what yt-dlp reads). Returns count merged."""
    jar = {}
    if os.path.isfile(path):
        with open(path, encoding="utf-8", errors="ignore") as f:
            for line in f:
                line = line.rstrip("\n")
                if not line.strip():
                    continue
                http_only = line.startswith("#HttpOnly_")
                if http_only:
                    line = line[len("#HttpOnly_"):]
                elif line.startswith("#"):
                    continue
                p = line.split("\t")
                if len(p) != 7:
                    continue
                domain, _flag, cpath, secure, exp, name, value = p
                jar[(domain, cpath, name)] = (http_only, secure == "TRUE", exp, value)
    n = 0
    for c in items:
        domain = _clean(c["domain"])
        if not _DOMAIN_RE.match(domain):
            continue
        jar[(domain, _clean(c.get("path") or "/"), _clean(c["name"]))] = (
            bool(c.get("httpOnly")),
            bool(c.get("secure", True)),
            str(int(c.get("expires") or 0)),
            _clean(c["value"]),
        )
        n += 1
    with open(path, "w", encoding="utf-8") as f:
        f.write("# Netscape HTTP Cookie File\n")
        for (domain, cpath, name), (http_only, secure, exp, value) in jar.items():
            f.write(
                f"{'#HttpOnly_' if http_only else ''}{domain}\t"
                f"{'TRUE' if domain.startswith('.') else 'FALSE'}\t{cpath}\t"
                f"{'TRUE' if secure else 'FALSE'}\t{exp}\t{name}\t{value}\n"
            )
    try:
        os.chmod(path, 0o600)
    except OSError:
        pass
    return n


@app.post("/cookies")
def sync_cookies(body: CookieBody, x_token: str = Header(default="")):
    """The app's built-in browser sends its login cookies here, so yt-dlp can use them."""
    check(x_token)
    if not body.cookies:
        raise HTTPException(status_code=400, detail="No cookies were sent.")
    if len(body.cookies) > 1000:
        raise HTTPException(status_code=400, detail="Too many cookies.")
    with _cookie_lock:
        try:
            n = merge_cookies(COOKIES, [c.model_dump() if hasattr(c, "model_dump") else c.dict() for c in body.cookies])
        except OSError as e:
            raise HTTPException(status_code=500, detail=f"Can't write {COOKIES}: {e}")
    return {"ok": True, "count": n, "domains": sorted({c.domain for c in body.cookies})}


# ----------------------------------------------------------------- Telegram
def tg_parse(url: str):
    """Return (chat, message_id) for a t.me post link, else None.
    chat is an int for private links (t.me/c/<id>/<msg>) or a username string."""
    m = re.match(r"^https?://(?:www\.)?(?:t|telegram)\.me/(.+)$", url.split("?")[0].rstrip("/"), re.I)
    if not m:
        return None
    parts = m.group(1).split("/")
    if parts and parts[0] == "s":
        parts = parts[1:]
    if len(parts) >= 3 and parts[0] == "c" and parts[1].isdigit() and parts[-1].isdigit():
        return int(parts[1]), int(parts[-1])
    if len(parts) >= 2 and parts[-1].isdigit() and parts[0] not in ("c", "joinchat", "addstickers", "share", "proxy"):
        return parts[0], int(parts[-1])
    return None


async def tg_message(url: str):
    from telethon.tl.types import PeerChannel

    parsed = tg_parse(url)
    if not parsed:
        raise HTTPException(status_code=400, detail="That is not a Telegram message link.")
    peer, mid = parsed
    entity = PeerChannel(peer) if isinstance(peer, int) else peer
    try:
        msg = await tg.get_messages(entity, ids=mid)
    except ValueError:
        await tg.get_dialogs()  # refresh the entity cache once, then retry
        try:
            msg = await tg.get_messages(entity, ids=mid)
        except Exception as e:  # noqa: BLE001
            raise HTTPException(
                status_code=400,
                detail=f"Your Telegram account can't open that chat ({type(e).__name__}). Join it first.",
            )
    except Exception as e:  # noqa: BLE001
        raise HTTPException(status_code=400, detail=f"Telegram error: {type(e).__name__}")
    if not msg or not msg.media:
        raise HTTPException(status_code=400, detail="That Telegram message has no media.")
    if getattr(msg, "noforwards", False):
        raise HTTPException(status_code=403, detail="This chat restricts saving content, so it can't be downloaded.")
    return msg


async def tg_resolve(url: str, base: str) -> dict:
    msg = await tg_message(url)
    f = msg.file
    if f is None:
        raise HTTPException(status_code=400, detail="That message has no downloadable file.")
    mime = (f.mime_type or "").lower()
    if msg.voice or msg.audio or mime.startswith("audio/"):
        kind = "audio"
    elif msg.video or msg.gif or msg.video_note or mime.startswith("video/"):
        kind = "video"
    else:
        raise HTTPException(status_code=400, detail="That message has a file, but it isn't video or audio.")
    ext = (f.ext or "").lstrip(".") or ("mp3" if kind == "audio" else "mp4")
    title = (os.path.splitext(f.name)[0] if f.name else "") or (msg.message or "").strip()[:80] or "Telegram media"

    def link(mode: str) -> str:
        q = f"{base}/tg/file?url={quote(url, safe='')}&mode={mode}"
        return q + (f"&token={quote(TOKEN)}" if TOKEN else "")

    options = [
        {"label": f"Original · {ext.upper()}", "kind": kind, "ext": ext, "url": link("original"), "size": f.size}
    ]
    if kind == "video":
        options.append({"label": "Audio only · MP3", "kind": "audio", "ext": "mp3", "url": link("mp3")})
    uploader = None
    try:
        chat = await msg.get_chat()
        uploader = getattr(chat, "title", None) or getattr(chat, "username", None)
    except Exception:  # noqa: BLE001
        pass
    return {"title": title, "thumbnail": None, "duration": f.duration, "uploader": uploader, "options": options}


@app.get("/tg/file")
async def tg_file(url: str, mode: str = "original", token: str = "", x_token: str = Header(default="")):
    check(token or x_token)
    if tg is None:
        raise HTTPException(status_code=503, detail="Telegram is not set up on this server.")
    msg = await tg_message(url)
    f = msg.file
    name = f.name or f"telegram_{msg.id}{f.ext or '.mp4'}"

    if mode == "mp3":
        tmp = tempfile.mkdtemp(prefix="khs_")
        src = os.path.join(tmp, "src" + (f.ext or ".mp4"))
        await tg.download_media(msg, file=src)
        out = os.path.join(tmp, os.path.splitext(name)[0][:80] + ".mp3")
        proc = await asyncio.create_subprocess_exec(
            "ffmpeg", "-y", "-i", src, "-vn", "-b:a", "192k", out,
            stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL,
        )
        await proc.wait()
        if proc.returncode != 0 or not os.path.exists(out):
            shutil.rmtree(tmp, ignore_errors=True)
            raise HTTPException(status_code=400, detail="ffmpeg could not convert the file (is ffmpeg installed?).")
        return FileResponse(out, filename=os.path.basename(out), background=BackgroundTask(shutil.rmtree, tmp, True))

    async def body():
        async for chunk in tg.iter_download(msg.media, request_size=1024 * 1024):
            yield chunk

    headers = {"Content-Disposition": "attachment; filename*=UTF-8''" + quote(name)}
    if f.size:
        headers["Content-Length"] = str(f.size)
    return StreamingResponse(body(), media_type=f.mime_type or "application/octet-stream", headers=headers)


# ------------------------------------------------------------------ yt-dlp
def resolve_ytdlp(url: str, base: str) -> dict:
    try:
        with yt_dlp.YoutubeDL({**ydl_base(), "skip_download": True}) as ydl:
            info = ydl.extract_info(url, download=False)
        if info.get("entries"):  # multi-video posts: take the first
            first = next((e for e in info["entries"] if e), None)
            if first:
                info = first
    except Exception as e:  # noqa: BLE001
        raise HTTPException(status_code=400, detail=friendly(e, url))

    def link(mode: str, height: Optional[int] = None, fmt: Optional[str] = None) -> str:
        q = f"{base}/file?url={quote(url, safe='')}&mode={mode}"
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
        options.append({"label": "Best quality · MP4", "kind": "video", "ext": "mp4", "url": link("video")})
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


@app.post("/resolve")
async def resolve(body: ResolveBody, request: Request, x_token: str = Header(default="")):
    check(x_token)
    base = str(request.base_url).rstrip("/")
    if tg is not None and tg_parse(body.url) is not None:
        return await tg_resolve(body.url, base)
    return await asyncio.to_thread(resolve_ytdlp, body.url, base)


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
    opts = {**ydl_base(), "outtmpl": os.path.join(tmp, "%(title).80s.%(ext)s")}
    if mode == "audio":
        if fmt == "m4a":
            opts.update(
                format="ba[ext=m4a]/ba/b",
                postprocessors=[{"key": "FFmpegExtractAudio", "preferredcodec": "m4a"}],
            )
        else:
            opts.update(
                format="ba/b",
                postprocessors=[
                    {"key": "FFmpegExtractAudio", "preferredcodec": "mp3", "preferredquality": "192"}
                ],
            )
    else:
        # Always end with a plain "best" so single-file sites (Facebook, Telegram embeds...) still work.
        h = f"[height<=?{height}]" if height else ""
        opts.update(format=f"bv*{h}+ba/b{h}/bv*+ba/b", merge_output_format="mp4")
    try:
        with yt_dlp.YoutubeDL(opts) as ydl:
            ydl.download([url])
        names = os.listdir(tmp)
        if not names:
            raise RuntimeError("Nothing was downloaded")
    except Exception as e:  # noqa: BLE001
        shutil.rmtree(tmp, ignore_errors=True)
        raise HTTPException(status_code=400, detail=friendly(e, url))
    return FileResponse(
        os.path.join(tmp, names[0]),
        filename=names[0],
        background=BackgroundTask(shutil.rmtree, tmp, True),
    )
