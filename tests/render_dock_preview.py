#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Render tests/harness/DockHarness.qml headless at several pointer positions.
   pip install pyside6-essentials pillow ; python3 tests/render_dock_preview.py docs/dock-magnification.png"""
import os, sys
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QUICK_BACKEND", "software")
from PySide6.QtCore import QUrl, QTimer, QEventLoop
from PySide6.QtGui import QGuiApplication, QPainter, QImage, QColor, QFont
from PySide6.QtQuick import QQuickView

HERE = os.path.dirname(os.path.abspath(__file__))

def wait(ms):
    loop = QEventLoop(); QTimer.singleShot(ms, loop.quit); loop.exec()

def main(out):
    app = QGuiApplication(sys.argv)
    view = QQuickView()
    view.setSource(QUrl.fromLocalFile(os.path.join(HERE, "harness", "DockHarness.qml")))
    if view.status() != QQuickView.Status.Ready:
        for e in view.errors(): print(e.toString())
        sys.exit(1)
    view.show(); wait(300)
    root = view.rootObject()
    plate_x = (root.width() - root.property("contentLength")) / 2
    shots = [("resting", -1, 900), ("hover icon 2 (settled)", None, 900), ("hover icon 2 (60 ms: spring moving)", None, 60),
             ("hover between 5 and 6", None, 900), ("left margin", None, 900)]
    reserve, step = root.property("reserveLen"), root.property("step")
    positions = [-1, reserve + step * 2.5, reserve + step * 2.5, reserve + step * 6.0, reserve * 0.4]
    frames = []
    for (label, _, ms), pos in zip(shots, positions):
        if "60 ms" in label:
            root.setProperty("pointer", -1); wait(900)
        root.setProperty("pointer", pos); wait(ms)
        img = view.grabWindow()
        if pos >= 0:   # draw the pointer
            p = QPainter(img); p.setPen(QColor("white")); p.setBrush(QColor("white"))
            x = int(plate_x + pos); p.drawEllipse(x - 4, 20, 8, 8); p.drawLine(x, 28, x, 40); p.end()
        frames.append((label, img))
    w, h = frames[0][1].width(), frames[0][1].height()
    sheet = QImage(w, (h + 26) * len(frames), QImage.Format.Format_RGB32); sheet.fill(QColor("#20242c"))
    p = QPainter(sheet); p.setPen(QColor("#e8eef7")); p.setFont(QFont("Sans", 11))
    for i, (label, img) in enumerate(frames):
        y = i * (h + 26); p.drawText(10, y + 18, label); p.drawImage(0, y + 26, img)
    p.end(); sheet.save(out); print("wrote", out)

if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "dock-magnification.png")
