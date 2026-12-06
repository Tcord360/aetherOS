#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""
Render docs/glass-reference.frag over a synthetic desktop backdrop, headless.

Dev tool (not part of the ISO): lets you tune the optics without rebuilding
KWin plugins. Needs an OpenGL 3.3 context; Mesa's llvmpipe via EGL is enough.
    pip install moderngl pillow numpy
    python3 tests/render_glass_preview.py docs/glass-reference-preview.png
"""
import math
import os
import sys

import moderngl
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
FRAG = open(os.path.join(HERE, "..", "docs", "glass-reference.frag")).read()
VERT = """#version 330 core
in vec2 aPos; out vec2 vUv;
void main() { vUv = aPos * 0.5 + 0.5; vUv.y = 1.0 - vUv.y; gl_Position = vec4(aPos, 0.0, 1.0); }
"""
W, H = 1200, 720


def backdrop() -> Image.Image:
    """Colourful wallpaper + a 'window' with text-like lines, so bending is visible."""
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    r = 0.55 + 0.45 * np.sin(x / 170.0 + 0.6)
    g = 0.45 + 0.40 * np.sin(y / 130.0 + x / 400.0)
    b = 0.70 + 0.30 * np.cos((x + y) / 210.0)
    img = Image.fromarray((np.dstack([r, g, b]).clip(0, 1) * 255).astype(np.uint8), "RGB")
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((140, 80, 760, 560), 18, fill=(248, 248, 250))
    d.rectangle((140, 80, 760, 120), fill=(230, 232, 238))
    for i in range(14):
        yy = 150 + i * 28
        d.rectangle((180, yy, 180 + 160 + (i * 97) % 380, yy + 10), fill=(40, 44, 60))
    for i in range(24):   # sharp vertical stripes under the dock's right half: shows the bending clearly
        x = 600 + i * 18
        d.rectangle((x, 430, x + 8, 640), fill=(20, 24, 40) if i % 2 else (255, 255, 255))
    for i in range(6):
        cx = 900 + (i % 2) * 140
        cy = 140 + (i // 2) * 150
        d.ellipse((cx - 50, cy - 50, cx + 50, cy + 50), fill=(255 - i * 30, 90 + i * 25, 60 + i * 30))
    return img


def render_glass(ctx, bg_blur: Image.Image, rect, radius, params) -> np.ndarray:
    x0, y0, x1, y1 = rect
    w, h = x1 - x0, y1 - y0
    m = 64   # KWin likewise copies a margin around the surface so refracted samples have data
    crop = bg_blur.crop((x0 - m, y0 - m, x1 + m, y1 + m)).convert("RGBA")
    cw, ch = crop.size
    tex = ctx.texture((cw, ch), 4, crop.tobytes())
    tex.filter = (moderngl.LINEAR, moderngl.LINEAR)
    tex.repeat_x = tex.repeat_y = False
    prog = ctx.program(vertex_shader=VERT, fragment_shader=FRAG)
    quad = ctx.buffer(np.array([-1, -1, 1, -1, -1, 1, 1, 1], dtype="f4").tobytes())
    vao = ctx.vertex_array(prog, [(quad, "2f", "aPos")])
    fbo = ctx.simple_framebuffer((w, h), components=4)
    fbo.use()
    fbo.clear(0, 0, 0, 0)
    tex.use(0)
    uniforms = {"uBackdrop": 0, "uSize": (float(w), float(h)), "uRadius": float(radius),
                "uBackdropRect": (m / cw, m / ch, w / cw, h / ch), **params}
    for k, v in uniforms.items():
        if k in prog:
            prog[k].value = v
    vao.render(moderngl.TRIANGLE_STRIP)
    out = np.frombuffer(fbo.read(components=4), dtype=np.uint8).reshape(h, w, 4)
    return out[::-1].astype(np.float32) / 255.0   # GL rows are bottom-up


def composite(base: np.ndarray, layer: np.ndarray, rect) -> None:
    x0, y0, x1, y1 = rect
    a = layer[..., 3:4]
    base[y0:y1, x0:x1] = layer[..., :3] + base[y0:y1, x0:x1] * (1.0 - a)   # premultiplied over


def main(out_path: str) -> None:
    ctx = moderngl.create_standalone_context(backend="egl")
    bg = backdrop()
    bg_blur = bg.filter(ImageFilter.GaussianBlur(2.5))     # stands in for the dual-Kawase passes (light, to show optics)
    base = np.asarray(bg, dtype=np.float32) / 255.0
    light = (-1 / math.sqrt(2), -1 / math.sqrt(2))          # from the top-left (y grows downwards)
    liquid = {"uBevel": 30.0, "uIor": 1.40, "uMagnitude": 8.0, "uDispersion": 0.15,
              "uLightDir": light, "uRimWidth": 16.0, "uSpecular": 0.8, "uSaturation": 1.25,
              "uTint": (1.0, 1.0, 1.0, 0.10), "uNoise": 1.0}
    surfaces = [
        ((380, 480, 980, 580), 34),     # dock: half over text, half over stripes
        ((0, 0, W, 34), 0),             # top bar (square corners, flush with the screen edge)
        ((820, 60, 1140, 330), 22),     # menu / popup
    ]
    flat = base.copy()
    for rect, radius in surfaces:
        composite(base, render_glass(ctx, bg_blur, rect, radius, liquid), rect)
        composite(flat, render_glass(ctx, bg_blur, rect, radius, {**liquid, "uIor": 1.0, "uDispersion": 0.0}), rect)
    Image.fromarray((base.clip(0, 1) * 255).astype(np.uint8)).save(out_path)
    # Side-by-side crop of the dock: refraction off (top) vs on (bottom).
    x0, y0, x1, y1 = surfaces[0][0]
    crop = lambda a: Image.fromarray((a[y0 - 30:y1 + 30, x0 - 30:x1 + 30].clip(0, 1) * 255).astype(np.uint8))
    top, bot = crop(flat), crop(base)
    cmp_img = Image.new("RGB", (top.width, top.height * 2 + 8), (30, 30, 30))
    cmp_img.paste(top, (0, 0))
    cmp_img.paste(bot, (0, top.height + 8))
    cmp_path = os.path.join(os.path.dirname(out_path) or ".", "glass-refraction-compare.png")
    cmp_img.save(cmp_path)
    print(f"wrote {out_path} and {cmp_path} ({ctx.info['GL_RENDERER']})")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "glass-preview.png")
