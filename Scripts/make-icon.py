#!/usr/bin/env python3
"""Generates AppIcon.png and AppIcon.icns for Sweep.

Requires Pillow and macOS iconutil. This is not part of `swift build`: the icon
is committed, and the script is only needed to redraw it.

Run: python3 Scripts/make-icon.py
"""
from __future__ import annotations

import math
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

S = 2048  # draw at 2x and downscale — edge antialiasing
U = S / 1024.0
ROOT = Path(__file__).resolve().parent


def sc(value: float) -> int:
    return int(round(value * U))


def diagonal_gradient(size: int, stops) -> Image.Image:
    y, x = np.mgrid[0:size, 0:size]
    t = (x + y) / (2 * (size - 1))
    arr = np.zeros((size, size, 3), dtype=np.float32)
    for i in range(len(stops) - 1):
        c0, p0 = stops[i]
        c1, p1 = stops[i + 1]
        mask = (t >= p0) & (t <= p1)
        local = (t[mask] - p0) / max(1e-6, p1 - p0)
        for ch in range(3):
            arr[..., ch][mask] = c0[ch] + (c1[ch] - c0[ch]) * local
    return Image.fromarray(arr.clip(0, 255).astype(np.uint8), "RGB").convert("RGBA")


def radial_glow(size: int, center, radius, color, alpha) -> Image.Image:
    y, x = np.mgrid[0:size, 0:size]
    d = np.sqrt((x - center[0]) ** 2 + (y - center[1]) ** 2) / radius
    a = np.clip(1 - d, 0, 1) ** 2 * alpha
    img = Image.new("RGBA", (size, size), color + (0,))
    img.putalpha(Image.fromarray((a * 255).astype(np.uint8), "L"))
    return img


def squircle_mask(size: int, box, radius: int) -> Image.Image:
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius=radius, fill=255)
    return mask


def sparkle_points(cx, cy, radius, inner=0.07, power=2.2, steps=180):
    pts = []
    for i in range(steps):
        th = 2 * math.pi * i / steps
        r = radius * (inner + (1 - inner) * abs(math.cos(2 * th)) ** power)
        pts.append((cx + r * math.cos(th), cy + r * math.sin(th)))
    return pts


def add_glow(layer, mask, color, blur, alpha):
    glow = Image.new("RGBA", layer.size, color + (0,))
    glow.putalpha(mask.filter(ImageFilter.GaussianBlur(blur)))
    glow.putalpha(glow.getchannel("A").point(lambda v: int(v * alpha)))
    layer.alpha_composite(glow)


def background():
    top, mid, bottom = (8, 48, 58), (7, 26, 40), (4, 10, 20)
    bg = diagonal_gradient(S, [(top, 0.0), (mid, 0.5), (bottom, 1.0)])
    bg.alpha_composite(radial_glow(S, (sc(430), sc(560)), sc(430), (60, 230, 220), 0.32))
    bg.alpha_composite(radial_glow(S, (sc(760), sc(760)), sc(360), (120, 90, 255), 0.18))
    mask = squircle_mask(S, [sc(100), sc(100), sc(924), sc(924)], sc(185))
    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out.paste(bg, (0, 0), mask)

    rim = Image.new("L", (S, S), 0)
    ImageDraw.Draw(rim).rounded_rectangle(
        [sc(104), sc(104), sc(920), sc(920)],
        radius=sc(181), outline=255, width=sc(3))
    rim = rim.filter(ImageFilter.GaussianBlur(sc(4)))
    highlight = Image.new("RGBA", (S, S), (255, 255, 255, 0))
    highlight.putalpha(rim.point(lambda v: int(v * 0.20)))
    out.alpha_composite(highlight)
    return out, mask


def drop_shadow(mask, offset=(0, sc(16)), blur=sc(24), alpha=0.40):
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    shadow.paste((0, 0, 0, 255), (0, 0), mask)
    shadow = shadow.filter(ImageFilter.GaussianBlur(blur))
    shadow.putalpha(shadow.getchannel("A").point(lambda v: int(v * alpha)))
    shifted = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    shifted.alpha_composite(shadow, dest=offset)
    return shifted


def tapered_arc_mask(center, radius, start, end, width_start, width_end, steps=600):
    mask = Image.new("L", (S, S), 0)
    draw = ImageDraw.Draw(mask)
    for i in range(steps):
        t = i / (steps - 1)
        angle = math.radians(start + (end - start) * t)
        x = center[0] + radius * math.cos(angle)
        y = center[1] + radius * math.sin(angle)
        width = width_start + (width_end - width_start) * t
        r = max(0.5, width / 2)
        draw.ellipse([x - r, y - r, x + r, y + r], fill=255)
    return mask


def tint_vertical(layer, mask, top_color, bottom_color):
    y = np.linspace(0, 1, S).reshape(-1, 1)
    arr = np.zeros((S, S, 4), dtype=np.uint8)
    for ch in range(3):
        arr[..., ch] = (top_color[ch] + (bottom_color[ch] - top_color[ch]) * y).astype(np.uint8)
    arr[..., 3] = 255
    image = Image.fromarray(arr, "RGBA")
    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out.paste(image, (0, 0), mask)
    layer.alpha_composite(out)


def tint_horizontal(layer, mask, left_color, right_color):
    x = np.linspace(0, 1, S).reshape(1, -1)
    arr = np.zeros((S, S, 4), dtype=np.uint8)
    for ch in range(3):
        arr[..., ch] = (left_color[ch] + (right_color[ch] - left_color[ch]) * x).astype(np.uint8)
    arr[..., 3] = 255
    image = Image.fromarray(arr, "RGBA")
    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out.paste(image, (0, 0), mask)
    layer.alpha_composite(out)


def render() -> Image.Image:
    bg, mask = background()
    content = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    content.alpha_composite(bg)

    neck = np.array([sc(430), sc(565)])
    tip = np.array([sc(300), sc(735)])
    axis = tip - neck
    axis = axis / np.linalg.norm(axis)
    perp = np.array([-axis[1], axis[0]])
    top = neck + axis * sc(8)
    bottom = tip

    # Two tapering trails behind the brush.
    for radius, a0, a1, w0, w1, alpha in [
        (sc(232), 116, 226, sc(18), sc(1.5), 0.95),
        (sc(278), 124, 214, sc(7), sc(0.8), 0.42),
    ]:
        mask_arc = tapered_arc_mask(
            (sc(430), sc(640)), radius, a0, a1, w0, w1)
        add_glow(content, mask_arc, (90, 235, 255), sc(14), 0.45 * alpha)
        tint_horizontal(content, mask_arc, (90, 245, 235), (135, 125, 255))

    # Brush.
    brush_poly = [
        top + perp * sc(52), top - perp * sc(52),
        bottom - perp * sc(138), bottom + perp * sc(138),
    ]
    brush_mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(brush_mask).polygon(
        [tuple(point) for point in brush_poly], fill=255)
    add_glow(content, brush_mask, (110, 245, 235), sc(30), 0.40)
    tint_vertical(content, brush_mask, (250, 254, 255), (176, 205, 235))

    brush_draw = ImageDraw.Draw(content)
    for i in range(1, 8):
        t = i / 8
        p0 = top + perp * (sc(52) - 2 * sc(52) * t)
        p1 = bottom + perp * (sc(138) - 2 * sc(138) * t)
        brush_draw.line([tuple(p0), tuple(p1)], fill=(20, 45, 75, 80), width=sc(3))

    # Blue ferrule.
    ferrule_top = top + axis * sc(6)
    ferrule_bottom = top + axis * sc(60)
    ferrule_poly = [
        ferrule_top + perp * sc(58), ferrule_top - perp * sc(58),
        ferrule_bottom - perp * sc(62), ferrule_bottom + perp * sc(62),
    ]
    ferrule_mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(ferrule_mask).polygon(
        [tuple(point) for point in ferrule_poly], fill=255)
    add_glow(content, ferrule_mask, (80, 240, 255), sc(18), 0.50)
    tint_vertical(content, ferrule_mask, (125, 248, 255), (82, 160, 255))

    # Handle.
    handle_top = np.array([sc(690), sc(245)])
    handle_bottom = neck + axis * sc(4)
    handle_draw = ImageDraw.Draw(content)
    handle_draw.line(
        [tuple(handle_top), tuple(handle_bottom)],
        fill=(7, 18, 35, 190), width=sc(60))
    handle_draw.line(
        [tuple(handle_top), tuple(handle_bottom)],
        fill=(238, 248, 255, 255), width=sc(48))
    handle_draw.line(
        [tuple(handle_top + perp * sc(9)), tuple(handle_bottom + perp * sc(9))],
        fill=(255, 255, 255, 220), width=sc(12))
    for cap, radius in [(handle_top, 30), (handle_bottom, 26)]:
        handle_draw.ellipse(
            [cap[0] - sc(radius), cap[1] - sc(radius),
             cap[0] + sc(radius), cap[1] + sc(radius)],
            fill=(245, 251, 255, 255))

    # Sparkles.
    for cx, cy, radius, power in [
        (700, 470, 56, 2.4), (275, 340, 30, 2.2), (760, 600, 24, 2.2),
    ]:
        sparkle_mask = Image.new("L", (S, S), 0)
        ImageDraw.Draw(sparkle_mask).polygon(
            [(sc(x), sc(y)) for x, y in sparkle_points(cx, cy, radius, 0.07, power)],
            fill=255)
        add_glow(content, sparkle_mask, (180, 245, 255), sc(12), 0.40)
        tint_vertical(content, sparkle_mask, (255, 255, 255), (205, 240, 255))

    content.putalpha(Image.composite(
        content.getchannel("A"), Image.new("L", (S, S), 0), mask))
    result = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    result.alpha_composite(drop_shadow(mask))
    result.alpha_composite(content)
    return result.resize((1024, 1024), Image.LANCZOS)


def main() -> int:
    image = render()
    png = ROOT / "AppIcon.png"
    image.save(png)

    with tempfile.TemporaryDirectory() as directory:
        iconset = Path(directory) / "AppIcon.iconset"
        iconset.mkdir()
        for size in (16, 32, 128, 256, 512):
            base = image.resize((size, size), Image.LANCZOS)
            base.save(iconset / f"icon_{size}x{size}.png")
            retina = image.resize((size * 2, size * 2), Image.LANCZOS)
            retina.save(iconset / f"icon_{size}x{size}@2x.png")
        subprocess.run(
            ["iconutil", "-c", "icns", str(iconset), "-o", str(ROOT / "AppIcon.icns")],
            check=True)
    print(f"wrote {png} and {ROOT / 'AppIcon.icns'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
