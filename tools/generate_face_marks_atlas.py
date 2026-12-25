"""Generate matte storybook-gouache 2D UV2 face marks decal atlas for tt-sim (H4 aligned).

Art direction: Wildermyth / Firewatch / hand-painted matte resin miniature decals.
  - Supersampled 2x (512x512 -> premultiplied Lanczos downsample to 256x256 per tile)
  - 1024x512 RGBA (4x2 grid of 256x256 tiles) calibrated 1:1 from
    tools/artist_guides/h4_face_uv2_landmarks.json:
      brow_v=0.2498, eye_v=0.3900, eye_u=0.2831/0.7169,
      nose_tip_v=0.5786, nose_base_v=0.6521, mouth_v=0.7970
  - Composited BEFORE face_atlas_2d and BEFORE ttsim_skin_gouache_ramp() in body_cutout.gdshader
    so scars, freckles, blush, warpaint, and nose bandages sit naturally UNDER eyes/brows
    and obey live Season/Mood shadows, PainterAir, and GM-hidden Bayer fade at 0 draw calls!
  - RGB encodes painterly shading value (neutral warm luminance ~0.55..1.00) multiplied by
    the recipe's `face_mark_color` instance uniform (slot 9/16); Alpha encodes coverage.

Production tile layout (col, row) matching `face_state.w % 16` (1..8):
  1 (0,0) scar_eye          2 (1,0) scar_cheek        3 (2,0) freckles          4 (3,0) blush_rosy
  5 (0,1) warpaint_stripes  6 (1,1) warpaint_arcane   7 (2,1) beauty_mark       8 (3,1) nose_bandage

Run with:
  uv run --with pillow --with numpy python3 tools/generate_face_marks_atlas.py
"""

from __future__ import annotations

import argparse
import json
import math
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_LANDMARKS = os.path.join(REPO_ROOT, "tools/artist_guides/h4_face_uv2_landmarks.json")
DEFAULT_OUT = os.path.join(REPO_ROOT, "assets/materials/face_marks_atlas.png")

TS = 512  # 2x supersampled tile -> downsamples cleanly to 256x256
OUT_TILE = 256
COLS = 4
ROWS = 2


def load_landmarks(path: str) -> dict:
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    return data["uv2_landmarks"] if "uv2_landmarks" in data else data


def _downsample_premultiplied(img: Image.Image, target: int) -> Image.Image:
    """Premultiplied Lanczos downsample to prevent dark/white halos around transparent edges."""
    arr = np.asarray(img, dtype=np.float32) / 255.0
    a = arr[:, :, 3:4]
    rgb_pre = arr[:, :, :3] * a
    pre = np.concatenate([rgb_pre, a], axis=2)
    pre_u8 = np.clip(np.round(pre * 255.0), 0, 255).astype(np.uint8)
    small = Image.fromarray(pre_u8, mode="RGBA").resize((target, target), Image.Resampling.LANCZOS)
    s_arr = np.asarray(small, dtype=np.float32) / 255.0
    sa = s_arr[:, :, 3:4]
    out_rgb = np.where(sa > 1e-4, np.clip(s_arr[:, :, :3] / np.maximum(sa, 1e-4), 0.0, 1.0), 1.0)
    out = np.concatenate([out_rgb, sa], axis=2)
    return Image.fromarray(np.clip(np.round(out * 255.0), 0, 255).astype(np.uint8), mode="RGBA")


def _brush_stroke(
    canvas: Image.Image,
    pts: list[tuple[float, float]],
    width_start: float,
    width_mid: float,
    width_end: float,
    rgb: tuple[int, int, int],
    alpha: int,
    blur: float = 1.6,
) -> None:
    """Paint a tapered hand-brushed gouache stroke along a polyline."""
    layer = Image.new("RGBA", canvas.size, (rgb[0], rgb[1], rgb[2], 0))
    draw = ImageDraw.Draw(layer)
    dense: list[tuple[float, float]] = []
    for i in range(len(pts) - 1):
        x0, y0 = pts[i]
        x1, y1 = pts[i + 1]
        steps = max(4, int(math.hypot(x1 - x0, y1 - y0) / 2.0))
        for s in range(steps):
            t = s / float(steps)
            dense.append((x0 + (x1 - x0) * t, y0 + (y1 - y0) * t))
    dense.append(pts[-1])

    n = max(1, len(dense) - 1)
    for i, (x, y) in enumerate(dense):
        u = i / float(n)
        if u < 0.5:
            t = u * 2.0
            r = width_start + (width_mid - width_start) * math.sin(t * math.pi * 0.5)
        else:
            t = (u - 0.5) * 2.0
            r = width_mid + (width_end - width_mid) * (1.0 - math.cos(t * math.pi * 0.5))
        r = max(1.0, r)
        draw.ellipse((x - r, y - r, x + r, y + r), fill=(rgb[0], rgb[1], rgb[2], alpha))

    if blur > 0.0:
        layer = layer.filter(ImageFilter.GaussianBlur(radius=blur))
    canvas.alpha_composite(layer)


def _draw_scar_eye(lm: dict) -> Image.Image:
    """(0,0) Iconic vertical-diagonal sword scar crossing H4 left brow & cheek under eye."""
    img = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    elx = TS * lm["eye_u_left"]
    brow_y = TS * lm["brow_v"]
    eye_y = TS * lm["eye_v"]
    nose_base_y = TS * lm["nose_base_v"]

    pts_main = [
        (elx - 16, brow_y - TS * 0.068),
        (elx - 7, brow_y + TS * 0.025),
        (elx + 1, eye_y),
        (elx + 10, eye_y + (nose_base_y - eye_y) * 0.44),
        (elx + 18, eye_y + (nose_base_y - eye_y) * 0.80),
    ]
    _brush_stroke(img, pts_main, 2.0, 9.5, 2.0, (242, 232, 224), 145, blur=3.2)
    _brush_stroke(img, pts_main, 1.2, 4.4, 1.2, (162, 138, 132), 235, blur=1.2)
    pts_hi = [(x + 4.5, y) for x, y in pts_main[1:-1]]
    _brush_stroke(img, pts_hi, 1.0, 2.6, 1.0, (252, 246, 238), 165, blur=1.4)
    for cx, cy, half in [
        (elx - 11, brow_y - TS * 0.024, 10.0),
        (elx + 9, eye_y + (nose_base_y - eye_y) * 0.40, 11.0),
        (elx + 14, eye_y + (nose_base_y - eye_y) * 0.62, 9.0),
    ]:
        _brush_stroke(
            img,
            [(cx - half, cy + 2.5), (cx + half, cy - 2.5)],
            1.0,
            2.4,
            1.0,
            (182, 158, 150),
            175,
            blur=1.0,
        )
    return img


def _draw_scar_cheek(lm: dict) -> Image.Image:
    """(1,0) Twin diagonal battle slash scars across H4 right cheekbone."""
    img = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    erx = TS * lm["eye_u_right"]
    cheek_y = TS * (lm["eye_v"] + (lm["nose_base_v"] - lm["eye_v"]) * 0.56)

    slash1 = [
        (erx - TS * 0.112, cheek_y - TS * 0.018),
        (erx - TS * 0.018, cheek_y + TS * 0.022),
        (erx + TS * 0.080, cheek_y + TS * 0.072),
    ]
    slash2 = [
        (erx - TS * 0.088, cheek_y + TS * 0.028),
        (erx - TS * 0.005, cheek_y + TS * 0.062),
        (erx + TS * 0.064, cheek_y + TS * 0.102),
    ]
    for pts, w_mid in [(slash1, 7.5), (slash2, 5.5)]:
        _brush_stroke(img, pts, 1.5, w_mid + 3.0, 1.5, (240, 230, 222), 140, blur=2.8)
        _brush_stroke(img, pts, 1.0, w_mid * 0.55, 1.0, (158, 134, 128), 230, blur=1.1)
        hi = [(x, y - 3.5) for x, y in pts]
        _brush_stroke(img, hi, 1.0, 2.0, 1.0, (252, 245, 236), 150, blur=1.3)
    return img


def _draw_freckles(lm: dict) -> Image.Image:
    """(2,0) Warm hand-dotted storybook freckles across H4 nose bridge & upper cheeks."""
    img = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    layer = Image.new("RGBA", (TS, TS), (225, 210, 198, 0))
    draw = ImageDraw.Draw(layer)
    rng = np.random.default_rng(1003)

    elx = TS * lm["eye_u_left"]
    erx = TS * lm["eye_u_right"]
    cheek_y = TS * (lm["eye_v"] + (lm["nose_base_v"] - lm["eye_v"]) * 0.56)
    bridge_y = TS * (lm["eye_v"] + (lm["nose_tip_v"] - lm["eye_v"]) * 0.68)

    clusters = [
        (elx + TS * 0.010, cheek_y, TS * 0.082, TS * 0.044, 24),
        (TS * 0.500, bridge_y, TS * 0.068, TS * 0.032, 16),
        (erx - TS * 0.010, cheek_y, TS * 0.082, TS * 0.044, 24),
    ]
    for cx, cy, rx, ry, count in clusters:
        for _ in range(count):
            ang = float(rng.uniform(0.0, math.tau))
            rad = math.sqrt(float(rng.uniform(0.05, 1.0)))
            x = cx + math.cos(ang) * rx * rad
            y = cy + math.sin(ang) * ry * rad
            r = float(rng.uniform(2.6, 5.4))
            val = int(rng.integers(190, 238))
            a = int(rng.integers(135, 225))
            draw.ellipse((x - r, y - r * 0.88, x + r, y + r * 0.88), fill=(val, val - 8, val - 14, a))

    layer = layer.filter(ImageFilter.GaussianBlur(radius=1.1))
    img.alpha_composite(layer)
    return img


def _draw_blush_rosy(lm: dict) -> Image.Image:
    """(3,0) Soft painterly gouache cheek blush + gentle nose bridge warmth aligned to H4."""
    y_idx, x_idx = np.mgrid[0:TS, 0:TS].astype(np.float32)
    u = (x_idx + 0.5) / TS
    v = (y_idx + 0.5) / TS

    def gauss2d(u0: float, v0: float, su: float, sv: float) -> np.ndarray:
        return np.exp(-0.5 * (((u - u0) / su) ** 2 + ((v - v0) / sv) ** 2))

    cheek_v = lm["eye_v"] + (lm["nose_base_v"] - lm["eye_v"]) * 0.58
    nose_v = lm["nose_tip_v"] - 0.032
    blush_l = gauss2d(lm["eye_u_left"] - 0.010, cheek_v, 0.074, 0.044)
    blush_r = gauss2d(lm["eye_u_right"] + 0.010, cheek_v, 0.074, 0.044)
    nose_dab = gauss2d(0.500, nose_v, 0.058, 0.025) * 0.48
    grain = np.sin(v * 85.0 + np.cos(u * 28.0) * 1.4) * 0.06 + 0.94
    alpha = np.clip((blush_l + blush_r + nose_dab) * 0.72 * grain, 0.0, 0.76)

    rgba = np.zeros((TS, TS, 4), dtype=np.uint8)
    rgba[:, :, 0] = 248
    rgba[:, :, 1] = 236
    rgba[:, :, 2] = 230
    rgba[:, :, 3] = np.clip(np.round(alpha * 255.0), 0, 255).astype(np.uint8)
    return Image.fromarray(rgba, mode="RGBA")


def _draw_warpaint_stripes(lm: dict) -> Image.Image:
    """(0,1) Bold heroic twin tribal warpaint strokes sweeping across both H4 cheekbones."""
    img = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    nose_x = TS * 0.500
    top_y = TS * (lm["eye_v"] + (lm["nose_base_v"] - lm["eye_v"]) * 0.48)
    bot_y = top_y + TS * 0.058

    for side in (-1.0, 1.0):
        pts_top = [
            (nose_x + side * TS * 0.135, top_y),
            (nose_x + side * TS * 0.222, top_y + TS * 0.018),
            (nose_x + side * TS * 0.320, top_y + TS * 0.046),
        ]
        pts_bot = [
            (nose_x + side * TS * 0.155, bot_y),
            (nose_x + side * TS * 0.234, bot_y + TS * 0.018),
            (nose_x + side * TS * 0.310, bot_y + TS * 0.040),
        ]
        _brush_stroke(img, pts_top, 3.0, 13.5, 2.5, (238, 232, 224), 240, blur=1.6)
        _brush_stroke(img, pts_bot, 2.5, 9.5, 2.0, (224, 218, 210), 228, blur=1.5)
        _brush_stroke(img, pts_top, 1.5, 5.0, 1.0, (254, 250, 244), 120, blur=1.8)
    return img


def _draw_warpaint_arcane(lm: dict) -> Image.Image:
    """(1,1) Symmetrical arcane forehead diamond rune above H4 brows + under-eye ticks."""
    img = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    cx = TS * 0.500
    cy = TS * max(lm["brow_v"] - 0.072, 0.155)
    diamond = [
        (cx, cy - 30),
        (cx + 20, cy),
        (cx, cy + 30),
        (cx - 20, cy),
        (cx, cy - 30),
    ]
    _brush_stroke(img, diamond, 2.5, 5.5, 2.5, (244, 240, 236), 242, blur=1.2)
    _brush_stroke(img, [(cx, cy - 4), (cx, cy + 4)], 4.8, 6.2, 4.8, (255, 252, 246), 245, blur=1.0)
    eye_span = 0.500 - lm["eye_u_left"]
    tick_y0 = TS * (lm["eye_v"] + 0.105)
    tick_y1 = tick_y0 + TS * 0.044
    for side in (-1.0, 1.0):
        arc = [
            (cx + side * 34, cy - 16),
            (cx + side * 44, cy),
            (cx + side * 34, cy + 16),
        ]
        _brush_stroke(img, arc, 1.8, 4.2, 1.8, (236, 232, 226), 225, blur=1.2)
        tick = [
            (cx + side * TS * eye_span, tick_y0),
            (cx + side * TS * eye_span, tick_y1),
        ]
        _brush_stroke(img, tick, 2.2, 4.4, 1.5, (240, 236, 230), 220, blur=1.1)
    return img


def _draw_beauty_mark(lm: dict) -> Image.Image:
    """(2,1) Classic crisp storybook beauty mark anchored cleanly to H4 cheek & mouth."""
    img = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    layer = Image.new("RGBA", (TS, TS), (120, 108, 104, 0))
    draw = ImageDraw.Draw(layer)
    mx = TS * 0.650
    my = TS * (lm["nose_base_v"] + (lm["mouth_v"] - lm["nose_base_v"]) * 0.30)
    r = 7.2
    draw.ellipse((mx - r, my - r * 0.92, mx + r, my + r * 0.92), fill=(110, 96, 90, 242))
    m2x = TS * (lm["eye_u_left"] - 0.015)
    m2y = TS * (lm["eye_v"] + 0.118)
    r2 = 4.2
    draw.ellipse((m2x - r2, m2y - r2, m2x + r2, m2y + r2), fill=(125, 110, 104, 195))
    layer = layer.filter(ImageFilter.GaussianBlur(radius=1.0))
    img.alpha_composite(layer)
    return img


def _draw_nose_bandage(lm: dict) -> Image.Image:
    """(3,1) Cozy storybook cloth adhesive bandage strip across H4's 3D planar nose bridge."""
    img = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    layer = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    draw = ImageDraw.Draw(layer)

    bridge_v = lm["eye_v"] + (lm["nose_tip_v"] - lm["eye_v"]) * 0.68
    half_h = 0.037
    x0, y0 = int(TS * 0.365), int(TS * (bridge_v - half_h))
    x1, y1 = int(TS * 0.635), int(TS * (bridge_v + half_h))
    rad = int((y1 - y0) * 0.45)

    draw.rounded_rectangle((x0 - 3, y0 - 3, x1 + 3, y1 + 3), radius=rad + 2, fill=(145, 128, 112, 210))
    draw.rounded_rectangle((x0, y0, x1, y1), radius=rad, fill=(246, 238, 224, 248))
    gx0, gy0 = int(TS * 0.445), y0 + 4
    gx1, gy1 = int(TS * 0.555), y1 - 4
    draw.rounded_rectangle(
        (gx0, gy0, gx1, gy1),
        radius=8,
        fill=(254, 250, 242, 252),
        outline=(196, 180, 162, 200),
        width=2,
    )
    wy0 = y0 + (y1 - y0) * 0.31
    wy1 = y0 + (y1 - y0) * 0.69
    for wx in (TS * 0.398, TS * 0.422, TS * 0.578, TS * 0.602):
        for wy in (wy0, wy1):
            draw.ellipse((wx - 2.6, wy - 2.6, wx + 2.6, wy + 2.6), fill=(182, 166, 148, 210))

    layer = layer.filter(ImageFilter.GaussianBlur(radius=0.8))
    img.alpha_composite(layer)
    return img


def generate_atlas(out_path: str = DEFAULT_OUT, landmarks_path: str = DEFAULT_LANDMARKS) -> None:
    lm = load_landmarks(landmarks_path)
    tiles = [
        (0, 0, _draw_scar_eye(lm)),
        (1, 0, _draw_scar_cheek(lm)),
        (2, 0, _draw_freckles(lm)),
        (3, 0, _draw_blush_rosy(lm)),
        (0, 1, _draw_warpaint_stripes(lm)),
        (1, 1, _draw_warpaint_arcane(lm)),
        (2, 1, _draw_beauty_mark(lm)),
        (3, 1, _draw_nose_bandage(lm)),
    ]
    atlas = Image.new("RGBA", (COLS * OUT_TILE, ROWS * OUT_TILE), (255, 255, 255, 0))
    for col, row, hi_tile in tiles:
        lo_tile = _downsample_premultiplied(hi_tile, OUT_TILE)
        atlas.paste(lo_tile, (col * OUT_TILE, row * OUT_TILE))

    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    atlas.save(out_path, format="PNG", optimize=True)
    size_kb = os.path.getsize(out_path) / 1024.0
    print(f"Generated {out_path} ({atlas.width}x{atlas.height} RGBA, {size_kb:.1f} KB)")


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate H4-aligned UV2 face marks atlas for tt-sim")
    parser.add_argument("--out", default=DEFAULT_OUT, help="Output PNG path")
    parser.add_argument("--landmarks", default=DEFAULT_LANDMARKS, help="H4 landmarks JSON path")
    args = parser.parse_args()
    generate_atlas(args.out, args.landmarks)


if __name__ == "__main__":
    main()
