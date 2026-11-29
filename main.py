#!/usr/bin/env python
"""
KHSahibi VDownloader
Android-friendly video / audio / image downloader.
Built with KivyMD 2.x (Material 3) and yt-dlp.
"""

import os
import sys

# Windows only: use the ANGLE OpenGL backend (avoids "FBO Initialization failed"
# on some Intel/AMD drivers). Must run before anything from kivy is imported.
if sys.platform == "win32":
    os.environ.setdefault("KIVY_GL_BACKEND", "angle_sdl2")

import json
import mimetypes
import os
import re
import subprocess
import sys
import threading
import time
from datetime import datetime
from typing import Dict, List, Optional
from urllib.parse import unquote, urlparse
from android.permissions import request_permissions
from kivy.clock import Clock
from kivy.core.clipboard import Clipboard
from kivy.core.window import Window
from kivy.lang import Builder
from kivy.logger import Logger
from kivy.metrics import dp
from kivy.properties import BooleanProperty, NumericProperty, StringProperty
from kivy.uix.widget import Widget
from kivy.utils import platform

from kivymd.app import MDApp
from kivymd.uix.boxlayout import MDBoxLayout
from kivymd.uix.button import MDButton, MDButtonText
from kivymd.uix.card import MDCard
from kivymd.uix.dialog import (
    MDDialog,
    MDDialogButtonContainer,
    MDDialogContentContainer,
    MDDialogHeadlineText,
    MDDialogSupportingText,
)
from kivymd.uix.list import (
    MDListItem,
    MDListItemHeadlineText,
    MDListItemSupportingText,
)
from kivymd.uix.screen import MDScreen
from kivymd.uix.scrollview import MDScrollView
from kivymd.uix.snackbar import MDSnackbar, MDSnackbarText

Window.softinput_mode = "below_target"


def _patch_ripple_fbo():
    """KivyMD's press ripple creates an Fbo; a zero/float size makes it crash with
    'FBO Initialization failed: Incomplete attachment'. Force a valid integer size."""
    try:
        import kivy.graphics as kgraphics

        def wrap(real_fbo):
            if getattr(real_fbo, "_safe_fbo", False):
                return real_fbo

            def safe_fbo(*args, **kwargs):
                size = kwargs.get("size")
                if size is not None:
                    kwargs["size"] = (max(1, int(size[0])), max(1, int(size[1])))
                return real_fbo(*args, **kwargs)

            safe_fbo._safe_fbo = True
            return safe_fbo

        kgraphics.Fbo = wrap(kgraphics.Fbo)
        for name, module in list(sys.modules.items()):
            if name.startswith("kivymd") and module is not None:
                real = getattr(module, "Fbo", None)
                if real is not None:
                    setattr(module, "Fbo", wrap(real))
    except Exception as exc:
        Logger.warning(f"Fbo patch skipped: {exc}")


_patch_ripple_fbo()

USER_AGENT = (
    "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36"
)
RUNNING_STATES = ("analyzing", "waiting", "downloading")

# ============================================================================
# KV (UI)
# ============================================================================

KV = '''
<TaskCard>:
    orientation: "vertical"
    style: "filled"
    padding: dp(14), dp(12), dp(8), dp(4)
    spacing: dp(6)
    radius: [dp(16), dp(16), dp(16), dp(16)]
    size_hint_y: None
    height: self.minimum_height
    theme_bg_color: "Custom"
    md_bg_color: app.theme_cls.surfaceContainerHighColor

    MDLabel:
        text: root.title
        font_style: "Title"
        role: "small"
        adaptive_height: True

    MDLabel:
        text: root.meta
        font_style: "Body"
        role: "small"
        theme_text_color: "Custom"
        text_color: app.theme_cls.onSurfaceVariantColor
        adaptive_height: True

    MDLinearProgressIndicator:
        value: root.progress
        size_hint_y: None
        height: dp(4)

    MDLabel:
        text: root.status_text
        font_style: "Body"
        role: "small"
        theme_text_color: "Custom"
        text_color: app.theme_cls.onSurfaceVariantColor
        adaptive_height: True

    MDBoxLayout:
        size_hint_y: None
        height: dp(48)
        spacing: dp(4)

        Widget:

        MDIconButton:
            icon: "close-circle-outline"
            disabled: not root.can_cancel
            on_release: app.cancel_download(root.task_id)

        MDIconButton:
            icon: "open-in-new"
            disabled: not root.can_open
            on_release: app.open_file(root.task_id)

        MDIconButton:
            icon: "delete-outline"
            on_release: app.remove_task(root.task_id)


<MainScreen>:
    md_bg_color: self.theme_cls.backgroundColor

    MDBoxLayout:
        orientation: "vertical"

        MDTopAppBar:
            type: "small"

            MDTopAppBarTitle:
                text: "KHSahibi VDownloader"

            MDTopAppBarTrailingButtonContainer:

                MDActionTopAppBarButton:
                    icon: "theme-light-dark"
                    on_release: app.toggle_theme()

                MDActionTopAppBarButton:
                    icon: "cog"
                    on_release: app.switch_screen("settings")

        MDScrollView:
            do_scroll_x: False

            MDBoxLayout:
                orientation: "vertical"
                padding: dp(16)
                spacing: dp(16)
                size_hint_y: None
                height: self.minimum_height

                MDBoxLayout:
                    size_hint_y: None
                    height: dp(76)
                    spacing: dp(8)

                    MDTextField:
                        id: url_field
                        mode: "outlined"
                        pos_hint: {"center_y": .5}
                        on_text: app.on_url_change(self.text)

                        MDTextFieldHintText:
                            text: "Paste video, audio or image URL"

                    MDIconButton:
                        icon: "content-paste"
                        style: "tonal"
                        pos_hint: {"center_y": .5}
                        on_release: app.paste_from_clipboard()

                MDBoxLayout:
                    size_hint_y: None
                    height: dp(48)
                    spacing: dp(8)

                    MDButton:
                        style: "tonal"
                        disabled: not app.url_valid
                        on_release: app.quick_download("video")

                        MDButtonText:
                            text: "Video"

                    MDButton:
                        style: "tonal"
                        disabled: not app.url_valid
                        on_release: app.quick_download("audio")

                        MDButtonText:
                            text: "Audio"

                    MDButton:
                        style: "tonal"
                        disabled: not app.url_valid
                        on_release: app.quick_download("image")

                        MDButtonText:
                            text: "Image"

                MDButton:
                    style: "filled"
                    theme_width: "Custom"
                    size_hint_x: 1
                    disabled: not app.url_valid
                    on_release: app.start_download()

                    MDButtonText:
                        text: "Analyze & Download"
                        pos_hint: {"center_x": .5, "center_y": .5}

                MDDivider:

                MDBoxLayout:
                    size_hint_y: None
                    height: dp(32)
                    spacing: dp(8)

                    MDLabel:
                        text: "Downloads"
                        font_style: "Title"
                        role: "medium"
                        size_hint_x: None
                        width: dp(110)

                    MDLabel:
                        id: download_count
                        text: "(0)"
                        font_style: "Title"
                        role: "medium"
                        theme_text_color: "Custom"
                        text_color: app.theme_cls.onSurfaceVariantColor

                MDBoxLayout:
                    id: downloads_list
                    orientation: "vertical"
                    spacing: dp(12)
                    size_hint_y: None
                    height: self.minimum_height

                MDBoxLayout:
                    orientation: "vertical"
                    padding: dp(24)
                    spacing: dp(8)
                    size_hint_y: None
                    height: 0 if app.has_tasks else dp(150)
                    opacity: 0 if app.has_tasks else 1

                    MDLabel:
                        text: "No downloads yet"
                        font_style: "Title"
                        role: "large"
                        halign: "center"

                    MDLabel:
                        text: "Paste a link above to download videos, audio or images."
                        font_style: "Body"
                        role: "medium"
                        halign: "center"
                        theme_text_color: "Custom"
                        text_color: app.theme_cls.onSurfaceVariantColor


<SettingsScreen>:
    md_bg_color: self.theme_cls.backgroundColor

    MDBoxLayout:
        orientation: "vertical"

        MDTopAppBar:
            type: "small"

            MDTopAppBarLeadingButtonContainer:

                MDActionTopAppBarButton:
                    icon: "arrow-left"
                    on_release: app.switch_screen("main")

            MDTopAppBarTitle:
                text: "Settings"

        MDScrollView:
            do_scroll_x: False

            MDBoxLayout:
                orientation: "vertical"
                padding: dp(16)
                spacing: dp(16)
                size_hint_y: None
                height: self.minimum_height

                MDBoxLayout:
                    size_hint_y: None
                    height: dp(56)

                    MDLabel:
                        text: "Dark mode"
                        font_style: "Body"
                        role: "large"
                        pos_hint: {"center_y": .5}

                    MDSwitch:
                        active: app.is_dark_theme
                        pos_hint: {"center_y": .5}
                        on_active: app.set_dark_theme(self.active)

                MDDivider:

                MDLabel:
                    text: "Download folder"
                    font_style: "Title"
                    role: "small"
                    adaptive_height: True

                MDLabel:
                    id: download_path_label
                    text: ""
                    font_style: "Body"
                    role: "small"
                    theme_text_color: "Custom"
                    text_color: app.theme_cls.onSurfaceVariantColor
                    adaptive_height: True

                MDDivider:

                MDBoxLayout:
                    size_hint_y: None
                    height: dp(56)
                    spacing: dp(4)

                    MDLabel:
                        text: "Max concurrent downloads"
                        font_style: "Body"
                        role: "large"
                        pos_hint: {"center_y": .5}

                    MDIconButton:
                        icon: "minus"
                        style: "tonal"
                        pos_hint: {"center_y": .5}
                        on_release: app.change_concurrent(-1)

                    MDLabel:
                        id: concurrent_label
                        text: "3"
                        halign: "center"
                        size_hint_x: None
                        width: dp(36)
                        pos_hint: {"center_y": .5}

                    MDIconButton:
                        icon: "plus"
                        style: "tonal"
                        pos_hint: {"center_y": .5}
                        on_release: app.change_concurrent(1)

                MDDivider:

                MDButton:
                    style: "tonal"
                    on_release: app.clear_history()

                    MDButtonText:
                        text: "Clear all downloads"

                MDDivider:

                MDLabel:
                    text: "KHSahibi VDownloader v1.0.0"
                    halign: "center"
                    font_style: "Body"
                    role: "large"
                    adaptive_height: True

                MDLabel:
                    text: "Built with KivyMD and yt-dlp"
                    halign: "center"
                    font_style: "Body"
                    role: "small"
                    theme_text_color: "Custom"
                    text_color: app.theme_cls.onSurfaceVariantColor
                    adaptive_height: True


MDScreenManager:

    MainScreen:
        name: "main"
        id: main_screen

    SettingsScreen:
        name: "settings"
        id: settings_screen
'''

# ============================================================================
# Helpers
# ============================================================================


def format_size(size) -> str:
    if not size:
        return "Unknown size"
    size = float(size)
    for unit in ("B", "KB", "MB", "GB"):
        if size < 1024:
            return f"{size:.1f} {unit}"
        size /= 1024
    return f"{size:.1f} TB"


def format_speed(speed) -> str:
    if not speed:
        return ""
    return f"{speed / 1024 / 1024:.1f} MB/s"


def format_eta(eta) -> str:
    if eta is None:
        return ""
    eta = int(eta)
    minutes, seconds = divmod(eta, 60)
    hours, minutes = divmod(minutes, 60)
    if hours:
        return f"{hours}:{minutes:02d}:{seconds:02d}"
    return f"{minutes}:{seconds:02d}"


def safe_name(name: str) -> str:
    name = re.sub(r'[\\/:*?"<>|\r\n\t]+', "_", name or "").strip(" .")
    return name[:80] or "file"


def unique_path(folder: str, name: str, ext: str) -> str:
    path = os.path.join(folder, f"{name}{ext}")
    counter = 1
    while os.path.exists(path):
        path = os.path.join(folder, f"{name} ({counter}){ext}")
        counter += 1
    return path


def short_error(exc: Exception) -> str:
    text = re.sub(r"\x1b\[[0-9;]*m", "", str(exc)).replace("ERROR: ", "").strip()
    return text[:160] or exc.__class__.__name__


def is_valid_url(text: str) -> bool:
    text = (text or "").strip()
    if not text or any(ch.isspace() for ch in text):
        return False
    parsed = urlparse(text)
    return parsed.scheme in ("http", "https") and bool(parsed.netloc)


# ============================================================================
# Data model
# ============================================================================


class DownloadTask:
    def __init__(self, url: str, task_id: Optional[str] = None):
        self.task_id = task_id or f"task_{int(time.time() * 1000)}"
        self.url = url
        self.title = urlparse(url).netloc or url
        self.status = "analyzing"  # analyzing, waiting, downloading, completed, failed, cancelled
        self.progress = 0
        self.format_id = None
        self.format_note = ""
        self.filesize = 0
        self.filepath = ""
        self.thumbnail = ""
        self.image_url = ""
        self.media_type = "video"
        self.error = ""
        self.speed = ""
        self.eta = ""
        self.start_time = datetime.now()
        self.end_time = None
        # runtime only (not saved)
        self.cancelled = False
        self.counted = False
        self.last_ui = 0.0

    def to_dict(self) -> Dict:
        return {
            "task_id": self.task_id,
            "url": self.url,
            "title": self.title,
            "status": self.status,
            "progress": self.progress,
            "format_note": self.format_note,
            "filesize": self.filesize,
            "filepath": self.filepath,
            "thumbnail": self.thumbnail,
            "media_type": self.media_type,
            "error": self.error,
            "start_time": self.start_time.isoformat(),
            "end_time": self.end_time.isoformat() if self.end_time else None,
        }

    @classmethod
    def from_dict(cls, data: Dict) -> "DownloadTask":
        task = cls(data["url"], data.get("task_id"))
        task.title = data.get("title", task.title)
        task.status = data.get("status", "failed")
        task.progress = data.get("progress", 0)
        task.format_note = data.get("format_note", "")
        task.filesize = data.get("filesize", 0)
        task.filepath = data.get("filepath", "")
        task.thumbnail = data.get("thumbnail", "")
        task.media_type = data.get("media_type", "video")
        task.error = data.get("error", "")
        if data.get("start_time"):
            task.start_time = datetime.fromisoformat(data["start_time"])
        if data.get("end_time"):
            task.end_time = datetime.fromisoformat(data["end_time"])
        return task

    @property
    def meta_text(self) -> str:
        parts = [self.media_type.capitalize()]
        if self.format_note:
            parts.append(self.format_note)
        if self.filesize:
            parts.append(format_size(self.filesize))
        return " \u2022 ".join(parts)

    @property
    def status_text(self) -> str:
        if self.status == "downloading":
            parts = [f"Downloading {self.progress}%"]
            if self.speed:
                parts.append(self.speed)
            if self.eta:
                parts.append(f"ETA {self.eta}")
            return " \u2022 ".join(parts)
        if self.status == "failed":
            return f"Failed: {self.error}"[:140]
        return {
            "analyzing": "Analyzing...",
            "waiting": "Choose a format",
            "completed": "Completed",
            "cancelled": "Cancelled",
        }.get(self.status, self.status.capitalize())


# ============================================================================
# Widgets / screens
# ============================================================================


class TaskCard(MDCard):
    task_id = StringProperty("")
    title = StringProperty("")
    meta = StringProperty("")
    status_text = StringProperty("")
    progress = NumericProperty(0)
    can_cancel = BooleanProperty(False)
    can_open = BooleanProperty(False)


class MainScreen(MDScreen):
    pass


class SettingsScreen(MDScreen):
    pass


# ============================================================================
# App
# ============================================================================


class KHSahibiApp(MDApp):
    title = "KHSahibi VDownloader"

    is_dark_theme = BooleanProperty(False)
    url_valid = BooleanProperty(False)
    has_tasks = BooleanProperty(False)
    max_concurrent = NumericProperty(3)
    active_downloads = NumericProperty(0)

    def __init__(self, **kwargs):
        super().__init__(**kwargs)
        self.tasks: List[DownloadTask] = []
        self.cards: Dict[str, TaskCard] = {}
        self.current_url = ""
        self.dialog = None
        self._download_dir = None

    # ------------------------------------------------------------------ setup
    def build(self):
        self.load_state()
        try:
            import certifi

            os.environ.setdefault("SSL_CERT_FILE", certifi.where())
        except Exception:
            pass

        self.theme_cls.theme_style = "Dark" if self.is_dark_theme else "Light"
        self.theme_cls.primary_palette = "Blue"

        # KV ends with a real root widget (MDScreenManager), so this returns it.
        return Builder.load_string(KV)

    def on_start(self):
        if platform == "android":
            from android.permissions import Permission, request_permissions
        
            request_permissions([
                Permission.INTERNET,
                Permission.ACCESS_NETWORK_STATE,
                Permission.WRITE_EXTERNAL_STORAGE,
                Permission.READ_EXTERNAL_STORAGE,
                Permission.READ_MEDIA_VIDEO,
                Permission.READ_MEDIA_AUDIO,
                Permission.READ_MEDIA_IMAGES,
            ])

        # oldest first, each inserted on top -> newest ends up at the top
        for task in reversed(self.tasks):
            self.add_task_card(task)
        self.update_download_count()

        settings = self.root.ids.settings_screen
        settings.ids.download_path_label.text = self.get_download_dir()
        settings.ids.concurrent_label.text = str(int(self.max_concurrent))

        Window.bind(on_keyboard=self.on_back_key)
        self.check_clipboard_on_start()
        main.ids.url_field.focus = False

    def on_pause(self):
        self.save_state()
        return True

    def on_stop(self):
        self.save_state()

    def on_back_key(self, window, key, *args):
        if key == 27 and self.root.current != "main":
            self.switch_screen("main")
            return True
        return False

    def request_android_permissions(self):
        if platform != "android":
            return
        try:

            request_permissions([
                Permission.INTERNET,
                Permission.WRITE_EXTERNAL_STORAGE, 
                Permission.READ_EXTERNAL_STORAGE
                ])
            )
        except Exception as exc:
            Logger.warning(f"Permissions: {exc}")

    # ---------------------------------------------------------------- storage
    @property
    def state_file(self) -> str:
        return os.path.join(self.user_data_dir, "state.json")

    def load_state(self):
        try:
            with open(self.state_file, "r", encoding="utf-8") as f:
                data = json.load(f)
        except Exception:
            data = {}

        self.is_dark_theme = bool(data.get("dark", False))
        self.max_concurrent = max(1, min(5, int(data.get("max_concurrent", 3))))

        self.tasks = []
        for item in data.get("tasks", []):
            try:
                task = DownloadTask.from_dict(item)
            except Exception:
                continue
            if task.status in RUNNING_STATES:
                task.status = "failed"
                task.error = "Interrupted"
            self.tasks.append(task)

    def save_state(self):
        try:
            os.makedirs(self.user_data_dir, exist_ok=True)
            with open(self.state_file, "w", encoding="utf-8") as f:
                json.dump(
                    {
                        "dark": self.is_dark_theme,
                        "max_concurrent": int(self.max_concurrent),
                        "tasks": [t.to_dict() for t in self.tasks],
                    },
                    f,
                    ensure_ascii=False,
                    indent=2,
                )
        except Exception as exc:
            Logger.error(f"Save state failed: {exc}")

    def get_download_dir(self) -> str:
        if self._download_dir:
            return self._download_dir

        candidates = []
        if platform == "android":
            try:
                from android.storage import primary_external_storage_path

                candidates.append(
                    os.path.join(primary_external_storage_path(), "Download", "KHSahibi")
                )
            except Exception:
                pass
            try:
                from jnius import autoclass

                activity = autoclass("org.kivy.android.PythonActivity").mActivity
                ext = activity.getExternalFilesDir(None)
                if ext is not None:
                    candidates.append(os.path.join(ext.getAbsolutePath(), "downloads"))
            except Exception:
                pass
        else:
            candidates.append(os.path.join(os.path.expanduser("~"), "Downloads", "KHSahibi"))
        candidates.append(os.path.join(self.user_data_dir, "downloads"))

        for path in candidates:
            try:
                os.makedirs(path, exist_ok=True)
                probe = os.path.join(path, ".write_test")
                with open(probe, "w") as f:
                    f.write("ok")
                os.remove(probe)
                self._download_dir = path
                return path
            except Exception:
                continue

        self._download_dir = self.user_data_dir
        return self._download_dir

    # ------------------------------------------------------------------ theme
    def toggle_theme(self):
        self.set_dark_theme(not self.is_dark_theme)

    def set_dark_theme(self, value: bool):
        if bool(value) == self.is_dark_theme:
            return
        self.is_dark_theme = bool(value)
        self.theme_cls.theme_style = "Dark" if self.is_dark_theme else "Light"
        self.save_state()

    def change_concurrent(self, delta: int):
        self.max_concurrent = max(1, min(5, int(self.max_concurrent) + delta))
        self.root.ids.settings_screen.ids.concurrent_label.text = str(int(self.max_concurrent))
        self.save_state()

    def switch_screen(self, name: str):
        self.root.current = name

    # -------------------------------------------------------------- URL input
    def check_clipboard_on_start(self):
        try:
            text = (Clipboard.paste() or "").strip()
            if is_valid_url(text):
                self.root.ids.main_screen.ids.url_field.text = text
        except Exception:
            pass

    def on_url_change(self, text: str):
        self.current_url = (text or "").strip()
        self.url_valid = is_valid_url(self.current_url)

    def paste_from_clipboard(self):
        try:
            text = (Clipboard.paste() or "").strip()
        except Exception as exc:
            self.show_snackbar(f"Could not read clipboard: {exc}")
            return
        if is_valid_url(text):
            self.root.ids.main_screen.ids.url_field.text = text
            self.show_snackbar("URL pasted")
        else:
            self.show_snackbar("No valid URL in clipboard")

    # ---------------------------------------------------------- task UI sync
    def update_download_count(self):
        self.has_tasks = bool(self.tasks)
        self.root.ids.main_screen.ids.download_count.text = f"({len(self.tasks)})"

    def add_task_card(self, task: DownloadTask):
        box = self.root.ids.main_screen.ids.downloads_list
        card = TaskCard(task_id=task.task_id)
        self.cards[task.task_id] = card
        # index = len(children) puts the widget at the TOP of a vertical layout
        box.add_widget(card, index=len(box.children))
        self.update_task_ui(task)

    def update_task_ui(self, task: DownloadTask):
        card = self.cards.get(task.task_id)
        if card is None:
            return
        card.title = task.title
        card.meta = task.meta_text
        card.progress = task.progress
        card.status_text = task.status_text
        card.can_cancel = task.status in RUNNING_STATES
        card.can_open = task.status == "completed" and bool(task.filepath)

    def find_task(self, task_id: str) -> Optional[DownloadTask]:
        for task in self.tasks:
            if task.task_id == task_id:
                return task
        return None

    def show_snackbar(self, text: str):
        MDSnackbar(
            MDSnackbarText(text=text),
            y=dp(24),
            pos_hint={"center_x": 0.5},
            size_hint_x=0.9,
        ).open()

    # ----------------------------------------------------------- start flows
    def quick_download(self, media_type: str):
        self.start_download(media_type)

    def start_download(self, media_type: Optional[str] = None):
        if not self.url_valid:
            self.show_snackbar("Please enter a valid URL")
            return
        if self.active_downloads >= self.max_concurrent:
            self.show_snackbar(
                f"Max {int(self.max_concurrent)} concurrent downloads. Wait for one to finish."
            )
            return

        task = DownloadTask(self.current_url)
        if media_type:
            task.media_type = media_type
        self.tasks.insert(0, task)
        self.add_task_card(task)
        self.update_download_count()
        self.save_state()

        self.root.ids.main_screen.ids.url_field.text = ""

        if media_type == "image":
            self.run_image_download(task)
        else:
            self.analyze_url(task, media_type)

    # ---------------------------------------------------------------- analyze
    def analyze_url(self, task: DownloadTask, media_type: Optional[str]):
        task.status = "analyzing"
        self.update_task_ui(task)

        def work():
            try:
                import yt_dlp

                opts = {
                    "quiet": True,
                    "no_warnings": True,
                    "noplaylist": True,
                    "skip_download": True,
                }
                with yt_dlp.YoutubeDL(opts) as ydl:
                    info = ydl.extract_info(task.url, download=False)

                task.title = info.get("title") or task.title
                task.thumbnail = info.get("thumbnail") or ""
                options = self.build_options(info)
                Clock.schedule_once(lambda dt: self.on_analyzed(task, options, media_type))
            except Exception as exc:
                message = short_error(exc)
                Clock.schedule_once(lambda dt: self.on_failed(task, message))

        threading.Thread(target=work, daemon=True).start()

    def build_options(self, info: Dict) -> List[Dict]:
        """Only formats that need no ffmpeg: progressive video and audio-only."""
        video: Dict[int, Dict] = {}
        audio: Dict[int, Dict] = {}

        for fmt in info.get("formats") or []:
            vcodec = fmt.get("vcodec") or "none"
            acodec = fmt.get("acodec") or "none"
            ext = fmt.get("ext") or ""
            size = fmt.get("filesize") or fmt.get("filesize_approx") or 0
            score = (ext in ("mp4", "m4a"), fmt.get("tbr") or 0)

            if vcodec != "none" and acodec != "none":
                height = fmt.get("height") or 0
                note = f"{height}p" if height else (fmt.get("format_note") or fmt["format_id"])
                entry = {
                    "kind": "video", "format": fmt["format_id"], "note": note,
                    "ext": ext, "size": size, "score": score, "key": height,
                }
                if height not in video or score > video[height]["score"]:
                    video[height] = entry
            elif vcodec == "none" and acodec != "none":
                abr = int(fmt.get("abr") or fmt.get("tbr") or 0)
                entry = {
                    "kind": "audio", "format": fmt["format_id"],
                    "note": f"{abr}kbps" if abr else (fmt.get("format_note") or "audio"),
                    "ext": ext, "size": size, "score": score, "key": abr,
                }
                if abr not in audio or score > audio[abr]["score"]:
                    audio[abr] = entry

        options: List[Dict] = []

        video_list = sorted(video.values(), key=lambda e: e["key"], reverse=True)[:4]
        if not video_list:
            video_list = [{
                "kind": "video", "format": "best[ext=mp4]/best", "note": "Best available",
                "ext": "mp4", "size": 0, "score": (True, 0), "key": 0,
            }]
        options.extend(video_list)

        audio_list = sorted(audio.values(), key=lambda e: e["key"], reverse=True)[:2]
        if not audio_list:
            audio_list = [{
                "kind": "audio", "format": "bestaudio[ext=m4a]/bestaudio", "note": "Best audio",
                "ext": "m4a", "size": 0, "score": (True, 0), "key": 0,
            }]
        options.extend(audio_list)

        if info.get("thumbnail"):
            options.append({
                "kind": "image", "format": None, "note": "Thumbnail",
                "ext": "jpg", "size": 0, "score": (False, 0), "key": 0,
                "url": info["thumbnail"],
            })

        for opt in options:
            parts = [opt["note"], opt["ext"]]
            if opt["size"]:
                parts.append(format_size(opt["size"]))
            opt["label"] = f"{opt['kind'].capitalize()} \u2022 {opt['note']}"
            opt["detail"] = " \u2022 ".join(p for p in parts if p)
        return options

    def on_analyzed(self, task: DownloadTask, options: List[Dict], media_type: Optional[str]):
        if task.cancelled:
            return
        if media_type:
            chosen = next((o for o in options if o["kind"] == media_type), None)
            if chosen is None:
                self.on_failed(task, f"No {media_type} format found")
                return
            self.apply_option(task, chosen)
            return

        task.status = "waiting"
        self.update_task_ui(task)
        self.show_format_dialog(task, options)

    def on_failed(self, task: DownloadTask, message: str):
        if task.cancelled:
            return
        task.status = "failed"
        task.error = message
        task.end_time = datetime.now()
        self.update_task_ui(task)
        self.save_state()
        self.show_snackbar(f"Failed: {message}")

    # ---------------------------------------------------------- format dialog
    def show_format_dialog(self, task: DownloadTask, options: List[Dict]):
        content = MDBoxLayout(orientation="vertical", size_hint_y=None)
        content.bind(minimum_height=content.setter("height"))
        for opt in options:
            content.add_widget(
                MDListItem(
                    MDListItemHeadlineText(text=opt["label"]),
                    MDListItemSupportingText(text=opt["detail"]),
                    on_release=lambda *_, o=opt: self.choose_option(task, o),
                )
            )

        scroll = MDScrollView(size_hint_y=None, height=min(dp(320), Window.height * 0.45))
        scroll.add_widget(content)

        self.dialog = MDDialog(
            MDDialogHeadlineText(text="Choose format"),
            MDDialogSupportingText(text=task.title[:90]),
            MDDialogContentContainer(scroll, orientation="vertical"),
            MDDialogButtonContainer(
                Widget(),
                MDButton(
                    MDButtonText(text="Cancel"),
                    style="text",
                    on_release=lambda *_: self.cancel_download(task.task_id),
                ),
                spacing=dp(8),
            ),
        )
        self.dialog.open()

    def close_dialog(self):
        if self.dialog is not None:
            try:
                self.dialog.dismiss()
            except Exception:
                pass
            self.dialog = None

    def choose_option(self, task: DownloadTask, option: Dict):
        self.close_dialog()
        if task.cancelled:
            return
        if self.active_downloads >= self.max_concurrent:
            self.show_snackbar("Too many active downloads. Try again shortly.")
            task.status = "failed"
            task.error = "Too many active downloads"
            self.update_task_ui(task)
            return
        self.apply_option(task, option)

    def apply_option(self, task: DownloadTask, option: Dict):
        task.media_type = option["kind"]
        task.format_id = option["format"]
        task.format_note = option["note"]
        task.filesize = option["size"]
        if option["kind"] == "image":
            task.image_url = option.get("url", "")
            self.run_image_download(task)
        else:
            self.run_media_download(task)

    # --------------------------------------------------------- media download
    def begin_active(self, task: DownloadTask):
        task.status = "downloading"
        task.progress = 0
        task.counted = True
        self.active_downloads += 1
        self.update_task_ui(task)

    def finish_active(self, task: DownloadTask, error: Optional[str] = None):
        if task.counted:
            task.counted = False
            self.active_downloads = max(0, self.active_downloads - 1)

        task.end_time = datetime.now()
        if task.cancelled:
            task.status = "cancelled"
        elif error:
            task.status = "failed"
            task.error = error
        else:
            task.status = "completed"
            task.progress = 100

        self.update_task_ui(task)
        self.save_state()

        if task.status == "completed":
            self.show_snackbar(f"Downloaded: {task.title[:60]}")
        elif task.status == "failed":
            self.show_snackbar(f"Download failed: {error}")

    def run_media_download(self, task: DownloadTask):
        self.begin_active(task)

        def work():
            try:
                import yt_dlp

                out_dir = self.get_download_dir()
                opts = {
                    "format": task.format_id or "best[ext=mp4]/best",
                    "outtmpl": os.path.join(out_dir, "%(title).80s [%(id)s].%(ext)s"),
                    "noplaylist": True,
                    "quiet": True,
                    "no_warnings": True,
                    "retries": 3,
                    "socket_timeout": 30,
                    "progress_hooks": [lambda d: self.progress_hook(task, d)],
                }
                with yt_dlp.YoutubeDL(opts) as ydl:
                    info = ydl.extract_info(task.url, download=True)
                    downloads = info.get("requested_downloads") or []
                    if downloads and downloads[0].get("filepath"):
                        path = downloads[0]["filepath"]
                    else:
                        path = ydl.prepare_filename(info)

                task.filepath = path or ""
                Clock.schedule_once(lambda dt: self.finish_active(task))
            except Exception as exc:
                message = short_error(exc)
                Clock.schedule_once(lambda dt: self.finish_active(task, message))

        threading.Thread(target=work, daemon=True).start()

    def progress_hook(self, task: DownloadTask, data: Dict):
        if task.cancelled:
            import yt_dlp

            raise yt_dlp.utils.DownloadCancelled("Cancelled")

        status = data.get("status")
        if status == "downloading":
            total = data.get("total_bytes") or data.get("total_bytes_estimate") or 0
            done = data.get("downloaded_bytes") or 0
            if total:
                task.progress = min(99, int(done / total * 100))
            task.speed = format_speed(data.get("speed"))
            task.eta = format_eta(data.get("eta"))
        elif status == "finished":
            task.progress = 99
            task.speed = ""
            task.eta = ""
        else:
            return

        now = time.monotonic()
        if now - task.last_ui >= 0.25:
            task.last_ui = now
            Clock.schedule_once(lambda dt: self.update_task_ui(task))

    # --------------------------------------------------------- image download
    def run_image_download(self, task: DownloadTask):
        task.media_type = "image"
        task.format_note = task.format_note or "Image"
        self.begin_active(task)

        def work():
            try:
                import requests

                headers = {"User-Agent": USER_AGENT}
                url = task.image_url or task.url
                resp = requests.get(url, stream=True, timeout=30, headers=headers)
                ctype = resp.headers.get("Content-Type", "").split(";")[0].strip().lower()

                if not ctype.startswith("image/"):
                    # Not a direct image link: fall back to the page's thumbnail.
                    resp.close()
                    import yt_dlp

                    opts = {"quiet": True, "no_warnings": True, "noplaylist": True,
                            "skip_download": True}
                    with yt_dlp.YoutubeDL(opts) as ydl:
                        info = ydl.extract_info(task.url, download=False)
                    thumb = info.get("thumbnail")
                    if not thumb:
                        raise ValueError("No image found at this link")
                    task.title = info.get("title") or task.title
                    resp = requests.get(thumb, stream=True, timeout=30, headers=headers)
                    ctype = resp.headers.get("Content-Type", "").split(";")[0].strip().lower()
                    url = thumb
                else:
                    stem = os.path.splitext(os.path.basename(unquote(urlparse(url).path)))[0]
                    if stem:
                        task.title = stem

                resp.raise_for_status()
                ext = mimetypes.guess_extension(ctype) or ".jpg"
                if ext in (".jpe", ".jpeg"):
                    ext = ".jpg"

                path = unique_path(self.get_download_dir(), safe_name(task.title), ext)
                total = int(resp.headers.get("Content-Length") or 0)
                done = 0
                with open(path, "wb") as f:
                    for chunk in resp.iter_content(65536):
                        if task.cancelled:
                            raise RuntimeError("Cancelled")
                        if not chunk:
                            continue
                        f.write(chunk)
                        done += len(chunk)
                        if total:
                            task.progress = min(99, int(done / total * 100))
                            now = time.monotonic()
                            if now - task.last_ui >= 0.25:
                                task.last_ui = now
                                Clock.schedule_once(lambda dt: self.update_task_ui(task))

                task.filesize = done
                task.filepath = path
                Clock.schedule_once(lambda dt: self.finish_active(task))
            except Exception as exc:
                message = short_error(exc)
                Clock.schedule_once(lambda dt: self.finish_active(task, message))

        threading.Thread(target=work, daemon=True).start()

    # ---------------------------------------------------------- task actions
    def cancel_download(self, task_id: str):
        task = self.find_task(task_id)
        if task is None or task.status not in RUNNING_STATES:
            return
        task.cancelled = True
        if task.status in ("analyzing", "waiting"):
            self.close_dialog()
            task.status = "cancelled"
            self.update_task_ui(task)
            self.save_state()
        # a "downloading" task stops itself via the progress hook / chunk loop
        self.show_snackbar("Download cancelled")

    def remove_task(self, task_id: str):
        task = self.find_task(task_id)
        if task is None:
            return
        if task.status in RUNNING_STATES:
            task.cancelled = True
            self.close_dialog()
        card = self.cards.pop(task_id, None)
        if card is not None:
            self.root.ids.main_screen.ids.downloads_list.remove_widget(card)
        self.tasks.remove(task)
        self.update_download_count()
        self.save_state()

    def clear_history(self):
        for task in list(self.tasks):
            self.remove_task(task.task_id)
        self.show_snackbar("History cleared")

    def open_file(self, task_id: str):
        task = self.find_task(task_id)
        if task is None or not task.filepath or not os.path.exists(task.filepath):
            self.show_snackbar("File not found")
            return

        path = task.filepath
        try:
            if platform == "android":
                from jnius import autoclass

                PythonActivity = autoclass("org.kivy.android.PythonActivity")
                Intent = autoclass("android.content.Intent")
                Uri = autoclass("android.net.Uri")
                File = autoclass("java.io.File")
                StrictMode = autoclass("android.os.StrictMode")
                VmPolicyBuilder = autoclass("android.os.StrictMode$VmPolicy$Builder")

                # allow file:// URIs without a FileProvider
                StrictMode.setVmPolicy(VmPolicyBuilder().build())

                intent = Intent(Intent.ACTION_VIEW)
                intent.setDataAndType(
                    Uri.fromFile(File(path)), mimetypes.guess_type(path)[0] or "*/*"
                )
                intent.addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_GRANT_READ_URI_PERMISSION
                )
                PythonActivity.mActivity.startActivity(intent)
            elif sys.platform.startswith("win"):
                os.startfile(path)  # noqa
            elif sys.platform == "darwin":
                subprocess.run(["open", path], check=False)
            else:
                subprocess.run(["xdg-open", path], check=False)
        except Exception as exc:
            Logger.error(f"Open file failed: {exc}")
            self.show_snackbar(f"Could not open. Saved at: {path}")


if __name__ == "__main__":
    KHSahibiApp().run()
