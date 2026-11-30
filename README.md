# KHSDownloader

Flutter app that saves video and audio from links, with a dashboard home screen.

## What it can download
| Source | How |
|---|---|
| Direct file links (`.mp4`, `.mp3`, `.m4a`, `.webm` …) | downloaded as-is |
| Web pages with a video/audio player | the app scans the page (`og:video`, `<video>`, `<audio>`, links, JSON configs) and lists what it finds |
| HLS streams (`.m3u8`, unencrypted) | segments are downloaded and joined into one `.ts` file |
| Sites that hide media behind scripts | optional **resolver server** (`server/`, yt-dlp + ffmpeg) that you run yourself |

Encrypted/DRM streams are not supported. Save only content you own or have permission to download.

## Build
```bash
flutter create --platforms=android --org com.khs --project-name khsdownloader .
flutter pub get
dart run flutter_launcher_icons
flutter run          # or: flutter build apk --release
```
For release builds add to `android/app/src/main/AndroidManifest.xml` (before `<application>`):
`<uses-permission android:name="android.permission.INTERNET"/>` and set `android:usesCleartextTraffic="true"` on `<application>` if your resolver server uses `http://`.
(The GitHub workflow in `.github/workflows/build-apk.yml` does all of this for you.)

## Built-in browser
The **Browser** tab is a full web view with a media sniffer:
- Log in to any site (Facebook, Instagram, …) and play a video. Video/audio files and HLS (`.m3u8`) streams the page loads are caught, and a **“N media found”** badge appears. Tap it to save.
- **⋮ → Find media with server** runs the current page through yt-dlp on your resolver server.
- **⋮ → Sync login to server** sends the browser's cookies for the current site to the server (`POST /cookies`), so yt-dlp can download private/login-only posts without a hand-made `cookies.txt`.
- **⋮ → Clear browsing data** logs you out of every site.
- If a link fails on Home, tap **Open in browser instead**.

Limits: Facebook/Instagram often serve video and audio as two separate files (the sniffer lists both; use *Find media with server* to get one merged MP4). Links caught by the sniffer can expire quickly, so save them right away. Sites using DRM can't be downloaded.

## Resolver server
```bash
cd server
pip install -r requirements.txt        # also install ffmpeg
KHS_TOKEN=my-secret uvicorn server:app --host 0.0.0.0 --port 8000
```
In the app: Settings → Resolver server → `http://<your-pc-ip>:8000` and the token → **Test connection**.
The test shows the yt-dlp version and whether ffmpeg, cookies and Telegram are ready.

### Facebook (and Instagram, private/age-restricted posts)
Many posts only load for a logged-in viewer.
1. In Chrome/Firefox, log in to the site, then export cookies with an extension such as *Get cookies.txt LOCALLY* (Netscape format).
2. Save the file as `server/cookies.txt` (or point `KHS_COOKIES` at it) and restart the server.
3. If you see "Cannot parse data" the site changed: `pip install -U yt-dlp` (or `POST /update` with your token) and restart.

### Telegram
yt-dlp can't open most Telegram posts, so the server uses your own Telegram account (Telethon):
1. Create an API ID/hash at https://my.telegram.org → *API development tools*.
2. `pip install telethon && python tg_login.py` → enter the codes → it prints `TG_API_ID`, `TG_API_HASH`, `TG_SESSION`.
3. Start the server with those three variables set:
   `TG_API_ID=… TG_API_HASH=… TG_SESSION=… KHS_TOKEN=my-secret uvicorn server:app --host 0.0.0.0 --port 8000`
4. Paste links like `https://t.me/c/123456789/55` or `https://t.me/channelname/42`. Your account must be able to open that chat. Chats that disable saving are refused.

`TG_SESSION` is full access to your Telegram account: keep it secret and always set `KHS_TOKEN`.

### Docker
```bash
docker build -t khs-resolver server
docker run -p 8000:8000 -e KHS_TOKEN=my-secret \
  -v $PWD/server/cookies.txt:/app/cookies.txt \
  -e TG_API_ID=… -e TG_API_HASH=… -e TG_SESSION=… khs-resolver
```

Files are saved in the app's folder (shown in Settings). Use ⋮ → *Share or save to…* on a download to copy it to Downloads, Drive, etc.
