#!/usr/bin/env python3
"""Draws the Relay app icon and writes App/Support/AppIcon.png and AppIcon.icns.

Requires Pillow: pip3 install pillow. Run from anywhere: python3 scripts/make-icon.py
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "App" / "Support"

S = 2048  # draw at 2x and downsample for smooth edges
SIZE = 1024


def lerp(a, b, t):
    return tuple(round(x + (y - x) * t) for x, y in zip(a, b))


def main():
    canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))

    # macOS icon grid: 824/1024 body with ~185/1024 corner radius.
    inset = S * 100 // 1024
    radius = S * 185 // 1024
    box = (inset, inset, S - inset, S - inset)

    # Soft drop shadow.
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        (box[0], box[1] + S // 64, box[2], box[3] + S // 64), radius, fill=(0, 0, 0, 90)
    )
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(S // 80)))

    # Diagonal blue gradient body.
    top, bottom = (56, 189, 248), (37, 99, 235)
    grad = Image.new("RGBA", (S, S))
    gd = ImageDraw.Draw(grad)
    for y in range(S):
        gd.line([(0, y), (S, y)], fill=lerp(top, bottom, y / S) + (255,))
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius, fill=255)
    canvas.paste(grad, (0, 0), mask)

    # Two chevrons ">>": the back one translucent, the front one solid white.
    # Each is drawn into its own mask so the translucency blends with the body.
    width = S * 96 // 1024
    half_h = S * 210 // 1024
    depth = S * 190 // 1024
    cy = S // 2
    r = width // 2
    for x0, alpha in ((S * 300 // 1024, 140), (S * 535 // 1024, 255)):
        pts = [(x0, cy - half_h), (x0 + depth, cy), (x0, cy + half_h)]
        layer = Image.new("L", (S, S), 0)
        ld = ImageDraw.Draw(layer)
        ld.line(pts, fill=255, width=width)
        for px, py in pts:  # round caps and joint
            ld.ellipse((px - r, py - r, px + r, py + r), fill=255)
        white = Image.new("RGBA", (S, S), (255, 255, 255, 255))
        white.putalpha(layer.point(lambda v: v * alpha // 255))
        canvas.alpha_composite(white)

    icon = canvas.resize((SIZE, SIZE), Image.LANCZOS)
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    icon.save(OUT_DIR / "AppIcon.png")
    icon.save(OUT_DIR / "AppIcon.icns", sizes=[(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512), (1024, 1024)])
    print("Wrote", OUT_DIR / "AppIcon.png", "and", OUT_DIR / "AppIcon.icns")


if __name__ == "__main__":
    main()
