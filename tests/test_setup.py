#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""
Drives the AetherOS Setup wizard headless in dry-run mode: loads the real QML,
walks every page, triggers each action, checks the exact commands that would
run, and (optionally) writes a contact sheet of screenshots.

    pip install pyside6-essentials
    python3 tests/test_setup.py [docs/setup-wizard.png]
"""
import os
import sys

os.environ["AETHER_SETUP_DRYRUN"] = "1"
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QUICK_CONTROLS_STYLE", "Fusion")
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "src", "setup"))

from PySide6.QtCore import QEventLoop, QTimer, QUrl          # noqa: E402
from PySide6.QtGui import QColor, QFont, QGuiApplication, QImage, QPainter  # noqa: E402
from PySide6.QtQml import QQmlApplicationEngine              # noqa: E402
from PySide6.QtQuick import QQuickWindow                     # noqa: E402
import shiboken6                                             # noqa: E402

import aether_setup                                          # noqa: E402


def wait(ms):
    loop = QEventLoop()
    QTimer.singleShot(ms, loop.quit)
    loop.exec()


KEEP = []   # engines/backends must outlive their QML objects


def steps_of(win):
    v = win.property("steps")
    return v.toVariant() if hasattr(v, "toVariant") else v


def load(app, live):
    os.environ["AETHER_SETUP_LIVE"] = "1" if live else "0"
    backend = aether_setup.Backend()
    engine = QQmlApplicationEngine()
    errors = []
    engine.warnings.connect(lambda ws: errors.extend(w.toString() for w in ws))
    engine.rootContext().setContextProperty("backend", backend)
    engine.load(QUrl.fromLocalFile(os.path.join(HERE, "..", "src", "setup", "qml", "Main.qml")))
    assert engine.rootObjects(), "Main.qml failed to load:\n" + "\n".join(errors)
    root = engine.rootObjects()[0]
    win = shiboken6.wrapInstance(shiboken6.getCppPointer(root)[0], QQuickWindow)
    KEEP.append((backend, engine))   # tuples release their last item first → engine before backend
    wait(300)
    return engine, backend, win, errors


def main(sheet_path=None):
    app = QGuiApplication(sys.argv)
    shots, failures = [], []

    def check(cond, msg):
        print(("ok    " if cond else "FAIL  ") + msg)
        if not cond:
            failures.append(msg)

    # ---- installed system: six pages ---------------------------------------
    engine, backend, win, errors = load(app, live=False)
    steps = steps_of(win)
    check(len(steps) == 6, f"six steps ({[s['key'] for s in steps]})")
    for i in range(len(steps)):
        win.setProperty("current", i)
        wait(450)
        shots.append((steps[i]["title"], win.grabWindow()))

    backend.setTheme("dark")
    backend.setAccent("#9b59b6")
    backend.setGlass("frost")
    backend.setGlass("bogus")                     # must be ignored
    win.setProperty("dockZoom", 1.9)
    win.setProperty("dockSize", "large")
    backend.prepareWindows()
    backend.prepareAndroid()
    backend.enableFlathub()
    wait(1200)                                    # dock debounce timer is 700 ms
    cmds = [" ".join(c[:3]) for c in backend.commands]
    check(["plasma-apply-colorscheme", "BreezeDark"] in backend.commands, "dark theme → plasma-apply-colorscheme BreezeDark")
    check(["plasma-apply-colorscheme", "--accent-color", "#9b59b6"] in backend.commands, "accent colour applied")
    check(["aether-glass-tuner", "--set", "frost"] in backend.commands, "glass tier → aether-glass-tuner --set frost")
    check(not any("bogus" in c for c in cmds), "invalid glass tier ignored")
    dock = [c for c in backend.commands if c[-1].startswith("panels()")]
    check(len(dock) == 1, f"dock changes debounced into one Plasma script call (got {len(dock)})")
    check(bool(dock) and "gridUnit * 5.4" in dock[0][-1] and "'zoom', 1.90" in dock[0][-1], "dock script carries size + zoom")
    check(["aether-open-exe", "--prepare"] in backend.commands, "Windows prep reuses aether-open-exe --prepare")
    check(["pkexec", "/usr/lib/aether/aether-waydroid-root", "init", "vanilla"] in backend.commands, "Android init via the polkit helper")
    check(any(c[:4] == ["flatpak", "remote-add", "--user", "--if-not-exists"] for c in backend.commands), "Flathub added as a user remote")
    win.setProperty("current", 4)
    wait(700)
    shots.append(("Apps (after running the tasks)", win.grabWindow()))
    check(not [e for e in errors if "Error" in e or "TypeError" in e], "no QML errors" + ("" if not errors else f": {errors[:3]}"))
    win.close()

    # ---- live ISO: Try or Install -------------------------------------------
    engine, backend, win, errors = load(app, live=True)
    steps = steps_of(win)
    check(len(steps) == 1 and steps[0]["key"] == "live", "live ISO shows only Try / Install")
    shots.append(("Live ISO", win.grabWindow()))
    check(not [e for e in errors if "Error" in e], "no QML errors in live mode")

    if sheet_path:
        w = shots[0][1].width()
        h = shots[0][1].height()
        cols = 2
        rows = (len(shots) + cols - 1) // cols
        scale = 0.5
        tw, th = int(w * scale), int(h * scale)
        sheet = QImage(cols * tw, rows * (th + 24), QImage.Format.Format_RGB32)
        sheet.fill(QColor("#1b1e22"))
        p = QPainter(sheet)
        p.setRenderHint(QPainter.RenderHint.SmoothPixmapTransform)
        p.setPen(QColor("#e8eef7"))
        p.setFont(QFont("Sans", 10))
        for n, (label, img) in enumerate(shots):
            x, y = (n % cols) * tw, (n // cols) * (th + 24)
            p.drawText(x + 8, y + 17, label)
            p.drawImage(x, y + 24, img.scaled(tw, th))
        p.end()
        sheet.save(sheet_path)
        print("wrote", sheet_path)

    for _backend, eng in KEEP:
        for o in eng.rootObjects():
            o.close()
    print(f"\n{'FAILED' if failures else 'all setup-wizard checks passed'}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else None))
