#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""
AetherOS Setup — the first-login welcome wizard (and the "Try or Install" screen
on the live ISO).

    aether-setup              open the wizard
    aether-setup --first-run  open only if it hasn't been completed for this user
                              (used by /etc/xdg/autostart/aether-setup.desktop)

UI is QML (qml/Main.qml); this module is the backend. Every system change goes
through Backend._run(), so AETHER_SETUP_DRYRUN=1 logs the commands instead of
running them (used by tests/test_setup.py and for screenshots).
"""
from __future__ import annotations

import json
import os
import shlex
import shutil
import subprocess
import sys
from pathlib import Path

from PySide6.QtCore import QObject, QProcess, QTimer, QUrl, Property, Signal, Slot
from PySide6.QtGui import QGuiApplication, QIcon
from PySide6.QtQml import QQmlApplicationEngine

HERE = Path(__file__).resolve().parent
DRYRUN = os.environ.get("AETHER_SETUP_DRYRUN") == "1"
CONFIG = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "aether"
STAMP = CONFIG / "setup-done"
FLATHUB = "https://dl.flathub.org/repo/flathub.flatpakrepo"

# Dock presets: panel thickness in grid units (≈18 px each) for Small/Medium/Large.
DOCK_SIZES = {"small": 3.8, "medium": 4.6, "large": 5.6}


def is_live() -> bool:
    return Path("/run/archiso").exists() or os.environ.get("AETHER_SETUP_LIVE") == "1"


def dock_script(magnify: bool, zoom: float, size: str, autohide: bool) -> str:
    """Plasma shell script that applies the dock settings live (no logout)."""
    height = DOCK_SIZES.get(size, DOCK_SIZES["medium"])
    return (
        "panels().forEach(function (p) {"
        " var ws = p.widgets('org.aetheros.dock'); if (!ws.length) return;"
        f" p.height = Math.round(gridUnit * {height});"
        f" p.hiding = '{'autohide' if autohide else 'dodgewindows'}';"
        " ws.forEach(function (w) { w.currentConfigGroup = ['General'];"
        f" w.writeConfig('magnification', {'true' if magnify else 'false'});"
        f" w.writeConfig('zoom', {zoom:.2f}); w.reloadConfig(); }});"
        "});"
    )


class Backend(QObject):
    taskChanged = Signal(str, str, str)      # task id, state (running|done|failed|info), message
    logLine = Signal(str)

    def __init__(self) -> None:
        super().__init__()
        self._procs: list[QProcess] = []
        self.commands: list[list[str]] = []   # every command issued (inspected by tests)

    # ------------------------------------------------------------ properties
    @Property(bool, constant=True)
    def live(self) -> bool:
        return is_live()

    @Property(bool, constant=True)
    def dryRun(self) -> bool:
        return DRYRUN

    @Property(str, constant=True)
    def logoUrl(self) -> str:
        for p in (Path("/usr/share/aether/logo.svg"), HERE.parent / "calamares/branding/aetheros/logo.svg"):
            if p.exists():
                return QUrl.fromLocalFile(str(p)).toString()
        return ""

    @Property(str, constant=True)
    def graphicsSummary(self) -> str:
        """One friendly line about the GPU, from KWin's own report."""
        if DRYRUN:
            return "AMD Radeon RX 7800 XT · on AC power"
        qdbus = shutil.which("qdbus6") or shutil.which("qdbus")
        renderer = driver = ""
        if qdbus:
            try:
                info = subprocess.run([qdbus, "org.kde.KWin", "/KWin", "org.kde.KWin.supportInformation"],
                                      capture_output=True, text=True, timeout=5).stdout
                for line in info.splitlines():
                    if line.startswith("OpenGL renderer string:"):
                        renderer = line.split(":", 1)[1].strip()
                    elif line.startswith("Driver:"):
                        driver = line.split(":", 1)[1].strip()
            except (OSError, subprocess.SubprocessError):
                pass
        if not renderer:
            return "Graphics: unknown"
        if "llvmpipe" in renderer.lower() or driver == "LLVMpipe":
            return "Software rendering (no 3D acceleration) — glass effects stay off"
        return renderer.split("(")[0].strip() or renderer

    @Property(str, constant=True)
    def glassTier(self) -> str:
        conf = CONFIG / "glass.conf"
        try:
            for line in conf.read_text().splitlines():
                if line.startswith("TIER="):
                    return line.split("=", 1)[1].strip() or "auto"
        except OSError:
            pass
        return "auto"

    # --------------------------------------------------------------- helpers
    def _run(self, task: str, argv: list[str], ok_msg: str, fail_msg: str,
             running_msg: str = "") -> None:
        """Start argv asynchronously and report progress for `task`."""
        self.commands.append(argv)
        self.logLine.emit("$ " + " ".join(shlex.quote(a) for a in argv))
        if running_msg:
            self.taskChanged.emit(task, "running", running_msg)
        if DRYRUN:
            QTimer.singleShot(400, lambda: self.taskChanged.emit(task, "done", ok_msg))
            return
        if not shutil.which(argv[0]):
            self.taskChanged.emit(task, "failed", f"{fail_msg} ({argv[0]} is not installed)")
            return
        proc = QProcess(self)
        proc.setProcessChannelMode(QProcess.ProcessChannelMode.MergedChannels)

        def finished(code: int, _status) -> None:
            out = bytes(proc.readAll()).decode(errors="replace").strip()
            if out:
                self.logLine.emit(out[-2000:])
            if code == 0:
                self.taskChanged.emit(task, "done", ok_msg)
            else:
                self.taskChanged.emit(task, "failed", fail_msg)
            self._procs.remove(proc)

        proc.finished.connect(finished)
        self._procs.append(proc)
        proc.start(argv[0], argv[1:])

    # ----------------------------------------------------------------- slots
    @Slot(str)
    def setTheme(self, mode: str) -> None:
        scheme = "BreezeDark" if mode == "dark" else "BreezeLight"
        self._run("theme", ["plasma-apply-colorscheme", scheme], f"{mode.title()} appearance applied",
                  "Could not change the colour scheme")

    @Slot(str)
    def setAccent(self, color: str) -> None:
        self._run("accent", ["plasma-apply-colorscheme", "--accent-color", color], "Accent colour applied",
                  "Could not change the accent colour")

    @Slot(str)
    def setGlass(self, tier: str) -> None:
        if tier not in ("auto", "liquid", "frost", "tint"):
            return
        self._run("glass", ["aether-glass-tuner", "--set", tier], "Glass setting applied",
                  "Could not change the glass setting")

    @Slot(bool, float, str, bool)
    def setDock(self, magnify: bool, zoom: float, size: str, autohide: bool) -> None:
        qdbus = shutil.which("qdbus6") or shutil.which("qdbus") or "qdbus6"
        self._run("dock", [qdbus, "org.kde.plasmashell", "/PlasmaShell", "org.kde.PlasmaShell.evaluateScript",
                           dock_script(magnify, zoom, size, autohide)],
                  "Dock updated", "Could not update the dock")

    @Slot()
    def prepareWindows(self) -> None:
        self._run("windows", ["aether-open-exe", "--prepare"], "Windows apps are ready to run",
                  "Setting up Wine failed — double-clicking an .exe will retry and show details",
                  running_msg="Downloading Wine (~350 MB) and creating the Windows environment…")

    @Slot()
    def prepareAndroid(self) -> None:
        self._run("android", ["pkexec", "/usr/lib/aether/aether-waydroid-root", "init", "vanilla"],
                  "Android is ready — double-click any .apk to install it",
                  "Android setup did not finish (cancelled, offline, or no binder in this kernel)",
                  running_msg="Downloading Android (about 1 GB). This can take a few minutes…")

    @Slot()
    def enableFlathub(self) -> None:
        self._run("flathub", ["flatpak", "remote-add", "--user", "--if-not-exists", "flathub", FLATHUB],
                  "Flathub is enabled — browse apps in Discover",
                  "Could not reach Flathub — check your internet connection",
                  running_msg="Adding Flathub…")

    @Slot(result=bool)
    def flathubEnabled(self) -> bool:
        if DRYRUN or not shutil.which("flatpak"):
            return False
        out = subprocess.run(["flatpak", "remotes", "--columns=name"], capture_output=True, text=True).stdout
        return "flathub" in out.split()

    @Slot()
    def openDiscover(self) -> None:
        self._run("discover", ["plasma-discover"], "", "")

    @Slot()
    def startInstaller(self) -> None:
        self._run("installer", ["sh", "-c", "sudo -E calamares -D 6 >/tmp/calamares-run.log 2>&1"],
                  "", "Could not start the installer")

    @Slot()
    def finish(self) -> None:
        if not DRYRUN:
            CONFIG.mkdir(parents=True, exist_ok=True)
            STAMP.write_text(json.dumps({"version": 1}) + "\n")
        QGuiApplication.quit()


def main(argv: list[str]) -> int:
    if "--first-run" in argv and STAMP.exists() and not is_live():
        return 0
    app = QGuiApplication(argv)
    app.setApplicationName("AetherOS Setup")
    app.setDesktopFileName("aether-setup")
    app.setWindowIcon(QIcon.fromTheme("preferences-system"))
    backend = Backend()
    engine = QQmlApplicationEngine()
    engine.rootContext().setContextProperty("backend", backend)
    engine.load(QUrl.fromLocalFile(str(HERE / "qml" / "Main.qml")))
    if not engine.rootObjects():
        return 1
    rc = app.exec()
    del engine          # tear down QML before the backend it binds to
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv))
