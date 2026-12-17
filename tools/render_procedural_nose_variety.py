#!/usr/bin/env python3
"""Variety sheet — warps traced crops 1–3 (same formula as procedural_nose.gd)."""

from __future__ import annotations

import json
import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

TEX = 64
ROOT = Path("/Users/macbook/Desktop/stoneageclans")
REF = ROOT / "scripts/characters/nose_ref_families.json"
OUT = ROOT / "Tests/logs/procedural_nose_variety.png"
DESKTOP = Path("/Users/macbook/Desktop/procedural_nose_variety.png")

WIDTH_MIN, WIDTH_MAX = 0.92, 1.12
LENGTH_MIN, LENGTH_MAX = 0.94, 1.10
HOOK_MIN, HOOK_MAX = -0.06, 0.18

FAMILIES = json.loads(REF.read_text())


def clamp(v, lo, hi):
    return max(lo, min(hi, v))


def warped_paths(family, width_mul, length_mul, hook, nostril_mul):
    fam = FAMILIES[str(family)]
    tip_index = int(fam["tip_index"])
    profile_src = fam["profile"]
    tip = profile_src[tip_index]

    warped = []
    n = len(profile_src)
    for i, p in enumerate(profile_src):
        hook_bend = 0.0
        if i <= tip_index:
            u = i / max(tip_index, 1)
            hook_bend = hook * 0.12 * math.sin(u * math.pi)
        left = tip[0] - p[0]
        x = tip[0] - left * width_mul if left > 0.001 else p[0]
        x += hook_bend
        y = p[1] * length_mul
        warped.append((x, y))

    lower_bottom_y = max(warped[i][1] for i in range(tip_index, len(warped)))
    under_x = min(warped[i][0] for i in range(tip_index, len(warped)))
    paths = [warped]

    # HARD ORDER left→right: crescent | gap | nostril | gap | tip
    # HARD VERTICAL: crescent above nostril; nostril above lower.
    nos_y = lower_bottom_y - 0.055
    cres_right = tip[0] - (0.26 + 0.06 * (width_mul - 1.0))
    cres_left = tip[0] - (0.38 + 0.10 * (width_mul - 1.0))
    nos_left = cres_right + 0.055
    nos_right = min(under_x - 0.025, tip[0] - 0.07)
    if nos_right < nos_left + 0.045:
        nos_right = tip[0] - 0.07
        nos_left = tip[0] - 0.18 * width_mul
        cres_right = nos_left - 0.055
        cres_left = cres_right - (0.12 + 0.04 * (width_mul - 1.0))
    cres_y0 = tip[1] - 0.12 * length_mul
    cres_y1 = min(tip[1] + 0.04 * length_mul, nos_y - 0.05)
    if cres_y1 <= cres_y0:
        cres_y1 = cres_y0 + 0.08

    def make_crescent(x_left, x_right, y0, y1):
        out = []
        for i in range(8):
            t = i / 7
            y = y0 + (y1 - y0) * t
            bulge = math.sin(t * math.pi)
            x = x_right - (x_right - x_left) * (0.3 + 0.7 * bulge)
            out.append((x, y))
        return out

    def make_nostril(mid_x, y, half):
        return [(mid_x - half, y - 0.006), (mid_x, y + 0.012), (mid_x + half, y - 0.005)]

    paths.append(make_crescent(cres_left, cres_right, cres_y0, cres_y1))
    if nostril_mul > 0.05:
        half = (0.028 + 0.01 * (width_mul - 1.0)) * nostril_mul
        nos_mid = max(nos_left + half, min(nos_right - half, (nos_left + nos_right) * 0.5))
        paths.append(make_nostril(nos_mid, nos_y, half))

    return fit_paths(paths)


def fit_paths(paths):
    xs = [p[0] for path in paths for p in path]
    ys = [p[1] for path in paths for p in path]
    minx, maxx, miny, maxy = min(xs), max(xs), min(ys), max(ys)
    size = (max(maxx - minx, 0.001), max(maxy - miny, 0.001))
    margin = 6.0
    usable = (TEX - margin * 2, TEX - margin * 2)
    s = min(usable[0] / size[0], usable[1] / size[1], 50.0)
    origin = (margin + 1.0, margin)

    def map_path(path):
        return [((p[0] - minx) * s + origin[0], (p[1] - miny) * s + origin[1]) for p in path]

    return [map_path(path) for path in paths]


def stamp(img, x, y, radius):
    r = max(radius, 0.55)
    px = img.load()
    w, h = img.size
    x0, y0 = max(int(x - r - 1), 0), max(int(y - r - 1), 0)
    x1, y1 = min(int(x + r + 1), w - 1), min(int(y + r + 1), h - 1)
    for yy in range(y0, y1 + 1):
        for xx in range(x0, x1 + 1):
            d = math.hypot(xx - x, yy - y)
            a = max(0.0, min(1.0, r + 0.65 - d))
            if a <= 0:
                continue
            pr, pg, pb, pa = px[xx, yy]
            na = max(pa / 255.0, a)
            px[xx, yy] = (20, 18, 16, int(na * 255))


def draw_nose(params):
    img = Image.new("RGBA", (TEX, TEX), (0, 0, 0, 0))
    width_mul = clamp(params["width_mul"], WIDTH_MIN, WIDTH_MAX)
    length_mul = clamp(params["length_mul"], LENGTH_MIN, LENGTH_MAX)
    hook = clamp(params["hook"], HOOK_MIN, HOOK_MAX)
    nostril_mul = clamp(params["nostril_mul"], 0.0, 1.15)
    paths = warped_paths(params["family"], width_mul, length_mul, hook, nostril_mul)
    thick = 2.0 if params["family"] == 3 else 2.1
    for path in paths:
        for i in range(len(path) - 1):
            a, b = path[i], path[i + 1]
            dist = math.hypot(b[0] - a[0], b[1] - a[1])
            steps = max(int(math.ceil(dist * 1.6)), 1)
            for s in range(steps + 1):
                t = s / steps
                stamp(img, a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, thick * 0.5)
        stamp(img, path[0][0], path[0][1], thick * 0.5)
        stamp(img, path[-1][0], path[-1][1], thick * 0.45)
    return img


def main():
    columns = [
        ("base", dict(width_mul=1.0, length_mul=1.0, hook=0.0, nostril_mul=1.0)),
        ("wide", dict(width_mul=1.1, length_mul=0.98, hook=0.0, nostril_mul=1.05)),
        ("longer", dict(width_mul=0.98, length_mul=1.08, hook=0.02, nostril_mul=0.95)),
        ("hook", dict(width_mul=1.0, length_mul=1.02, hook=0.14, nostril_mul=1.0)),
        ("narrow", dict(width_mul=0.94, length_mul=1.02, hook=0.04, nostril_mul=0.92)),
        ("soft", dict(width_mul=1.04, length_mul=0.97, hook=-0.03, nostril_mul=1.02)),
    ]
    families = [(1, "family 1"), (2, "family 2"), (3, "family 3")]

    cell, label_h, left, top = 96, 36, 110, 48
    sheet = Image.new("RGBA", (left + len(columns) * cell + 24, top + len(families) * (cell + label_h) + 40), (245, 240, 230, 255))
    draw = ImageDraw.Draw(sheet)
    try:
        font = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial.ttf", 14)
        font_b = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Bold.ttf", 16)
        font_t = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Bold.ttf", 18)
    except OSError:
        font = font_b = font_t = ImageFont.load_default()

    draw.text((16, 12), "Procedural noses — traced crops 1–3 + mild warp (no invented tip)", fill=(30, 30, 30), font=font_t)
    for ci, (cname, _) in enumerate(columns):
        draw.text((left + ci * cell + 8, top - 28), cname, fill=(50, 50, 50), font=font)

    for ri, (fam, flabel) in enumerate(families):
        y0 = top + ri * (cell + label_h)
        draw.text((12, y0 + cell // 2 - 8), flabel, fill=(40, 40, 40), font=font_b)
        for ci, (cname, base) in enumerate(columns):
            params = {"family": fam, **base}
            nose = draw_nose(params).resize((72, 72), Image.NEAREST)
            cell_img = Image.new("RGBA", (cell - 8, cell - 8), (210, 170, 140, 255))
            px = nose.load()
            for yy in range(72):
                for xx in range(72):
                    r, g, b, a = px[xx, yy]
                    if a > 0:
                        px[xx, yy] = (55, 42, 34, a)
            ox = oy = (cell - 8 - 72) // 2
            cell_img.alpha_composite(nose, (ox, oy))
            sheet.alpha_composite(cell_img, (left + ci * cell + 4, y0 + 4))
            draw.rectangle(
                [left + ci * cell + 4, y0 + 4, left + ci * cell + cell - 5, y0 + cell - 5],
                outline=(120, 100, 80),
                width=1,
            )

    OUT.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(OUT)
    sheet.save(DESKTOP)
    print(f"wrote {OUT}")
    print(f"wrote {DESKTOP}")


if __name__ == "__main__":
    main()
