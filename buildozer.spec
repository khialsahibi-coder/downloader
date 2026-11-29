[app]
title = KHSahibi VDownloader
package.name = khsahibivdownloader
package.domain = org.khsahibi

source.dir = .
source.include_exts = py,kv,png,jpg,atlas,json,ttf
version = 1.0.0

requirements = python3,kivy==2.3.0,kivymd==2.0.0,materialyoucolor,materialshapes,asynckivy,asyncgui,pillow,yt-dlp,requests,certifi,urllib3,idna,charset-normalizer

orientation = portrait
fullscreen = 0

android.api = 34
android.minapi = 24
android.ndk = 25b
android.ndk_api = 24
android.archs = arm64-v8a
android.accept_sdk_license = True
android.permissions = INTERNET,ACCESS_NETWORK_STATE,WRITE_EXTERNAL_STORAGE,READ_EXTERNAL_STORAGE

p4a.branch = v2024.01.21
p4a.bootstrap = sdl2

[buildozer]
log_level = 2
warn_on_root = 0
