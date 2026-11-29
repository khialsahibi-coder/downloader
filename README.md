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

## Resolver server
```bash
cd server
pip install -r requirements.txt        # also install ffmpeg
KHS_TOKEN=my-secret uvicorn server:app --host 0.0.0.0 --port 8000
```
In the app: Settings → Resolver server → `http://<your-pc-ip>:8000` and the token → Test connection.
Or use Docker: `docker build -t khs-resolver server && docker run -p 8000:8000 -e KHS_TOKEN=my-secret khs-resolver`.

Files are saved in the app's folder (shown in Settings). Use ⋮ → *Share or save to…* on a download to copy it to Downloads, Drive, etc.
