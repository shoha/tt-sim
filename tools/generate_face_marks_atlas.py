"""Generate matte storybook-gouache 2D UV2 face marks decal atlas for tt-sim (H4 aligned).

Art direction: Wildermyth / Firewatch / hand-painted matte resin miniature decals.
  - Supersampled 2x (512x512 -> premultiplied Lanczos downsample to 256x256 per tile)
  - 1024x1024 RGBA (4x4 grid of 256x256 tiles) calibrated 1:1 from
    tools/artist_guides/h4_face_uv2_landmarks.json:
      brow_v=0.2498, eye_v=0.3900, eye_u=0.2831/0.7169,
      nose_tip_v=0.5786, nose_base_v=0.6521, mouth_v=0.7970
  - Composited BEFORE face_atlas_2d and BEFORE ttsim_skin_gouache_ramp() in body_cutout.gdshader
    so scars, freckles, blush, warpaint, vitiligo, cultural marks, and laugh lines sit naturally
    UNDER eyes/brows and obey live Season/Mood shadows, PainterAir, and GM-hidden Bayer fade at
    0 draw calls!
  - RGB encodes painterly shading value (neutral warm luminance ~0.55..1.00) multiplied by
    the recipe's `face_mark_color` instance uniform (slot 9/16); Alpha encodes coverage.

Production tile layout (col, row) matching `mod(face_state.w, 32.0)` (1..16):
   1 (0,0) scar_eye            2 (1,0) scar_cheek          3 (2,0) freckles            4 (3,0) blush_rosy
   5 (0,1) warpaint_stripes    6 (1,1) warpaint_arcane     7 (2,1) beauty_mark         8 (3,1) nose_bandage
   9 (0,2) vitiligo_face      10 (1,2) birthmark_cheek    11 (2,2) scar_burn_temple   12 (3,2) cultural_bindi_tilak
  13 (0,3) cultural_kohl_dots 14 (1,3) cultural_henna_brows 15 (2,3) freckles_heavy   16 (3,3) laugh_lines_age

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
ROWS = 4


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


def _bezier_quad(
    p0: tuple[float, float], p1: tuple[float, float], p2: tuple[float, float], steps: int = 20
) -> list[tuple[float, float]]:
    """Sample a smooth quadratic Bezier curve so henna & laugh lines never show polyline kinks."""
    out: list[tuple[float, float]] = []
    for i in range(steps + 1):
        t = i / float(steps)
        mt = 1.0 - t
        x = mt * mt * p0[0] + 2.0 * mt * t * p1[0] + t * t * p2[0]
        y = mt * mt * p0[1] + 2.0 * mt * t * p1[1] + t * t * p2[1]
        out.append((x, y))
    return out


def _soft_fbm(u: np.ndarray, v: np.ndarray, seed: int = 1) -> np.ndarray:
    """Isotropic low-frequency organic wash variation (zero regular grid/stripe artifacts)."""
    rng = np.random.default_rng(seed)
    acc = np.zeros_like(u, dtype=np.float32)
    amp = 0.5
    total = 0.0
    for freq in (7.0, 13.0, 23.0):
        for _ in range(3):
            ang = float(rng.uniform(0.0, math.tau))
            ph = float(rng.uniform(0.0, math.tau))
            proj = (u * math.cos(ang) + v * math.sin(ang)) * freq + ph
            acc += np.sin(proj) * amp
            total += amp
        amp *= 0.55
    return acc / max(total, 1e-4)


def _draw_vitiligo_face(lm: dict) -> Image.Image:
    """(0,2) Organic soft warm-cream facial depigmentation patches across cheek/brow/chin."""
    y_idx, x_idx = np.mgrid[0:TS, 0:TS].astype(np.float32)
    u = (x_idx + 0.5) / TS
    v = (y_idx + 0.5) / TS

    # Smooth isotropic gouache contour warp so patches curve naturally without stripes.
    wu = 0.022 * _soft_fbm(u, v, seed=901)
    wv = 0.022 * _soft_fbm(u, v, seed=902)
    uu = u + wu
    vv = v + wv

    def blob(u0: float, v0: float, su: float, sv: float, rot: float = 0.0) -> np.ndarray:
        du = uu - u0
        dv = vv - v0
        cr, sr = math.cos(rot), math.sin(rot)
        ru = (du * cr - dv * sr) / su
        rv = (du * sr + dv * cr) / sv
        return np.exp(-0.5 * (ru * ru + rv * rv))

    eye_l = lm["eye_u_left"]
    eye_v = lm["eye_v"]
    brow_v = lm["brow_v"]
    nose_b = lm["nose_base_v"]
    mouth_v = lm["mouth_v"]

    # Primary organic patch wrapping left orbital cheek, temple & outer brow arch.
    f_left = (
        blob(eye_l - 0.015, eye_v + 0.090, 0.112, 0.102, 0.35) * 1.15
        + blob(eye_l - 0.062, brow_v + 0.042, 0.084, 0.088, -0.25) * 0.96
        + blob(eye_l + 0.082, eye_v + 0.138, 0.068, 0.058, 0.15) * 0.84
    )
    # Secondary organic patch curving softly on right lower cheek / chin (clear of bottom UV edge).
    f_chin = (
        blob(0.665, mouth_v + 0.052, 0.096, 0.068, -0.26) * 1.08
        + blob(0.568, min(mouth_v + 0.092, 0.885), 0.072, 0.048, 0.18) * 0.92
    )
    f_bridge = blob(0.452, nose_b - 0.078, 0.044, 0.038, 0.10) * 0.78

    field = np.maximum(np.maximum(f_left, f_chin), f_bridge)
    t = np.clip((field - 0.43) / (0.69 - 0.43), 0.0, 1.0)
    alpha = t * t * (3.0 - 2.0 * t)
    edge = (
        np.clip((u - 0.04) / 0.07, 0.0, 1.0)
        * np.clip((0.96 - u) / 0.07, 0.0, 1.0)
        * np.clip((v - 0.06) / 0.07, 0.0, 1.0)
        * np.clip((0.94 - v) / 0.07, 0.0, 1.0)
    )
    wash = 0.96 + 0.04 * _soft_fbm(u * 1.8, v * 1.8, seed=903)
    alpha = np.clip(alpha * edge * 0.86 * wash, 0.0, 0.88)

    rgba = np.zeros((TS, TS, 4), dtype=np.uint8)
    shade = np.clip(248.0 + 7.0 * wash, 240.0, 255.0).astype(np.uint8)
    rgba[:, :, 0] = shade
    rgba[:, :, 1] = np.clip(shade.astype(np.int16) - 2, 0, 255).astype(np.uint8)
    rgba[:, :, 2] = np.clip(shade.astype(np.int16) - 5, 0, 255).astype(np.uint8)
    rgba[:, :, 3] = np.clip(np.round(alpha * 255.0), 0, 255).astype(np.uint8)
    return Image.fromarray(rgba, mode="RGBA")


def _draw_birthmark_cheek(lm: dict) -> Image.Image:
    """(1,2) Natural soft organic cheek/temple birthmark on H4 right upper cheekbone."""
    y_idx, x_idx = np.mgrid[0:TS, 0:TS].astype(np.float32)
    u = (x_idx + 0.5) / TS
    v = (y_idx + 0.5) / TS

    wu = 0.020 * _soft_fbm(u, v, seed=1001)
    wv = 0.020 * _soft_fbm(u, v, seed=1002)
    uu = u + wu
    vv = v + wv

    def blob(u0: float, v0: float, su: float, sv: float, rot: float = 0.0) -> np.ndarray:
        du = uu - u0
        dv = vv - v0
        cr, sr = math.cos(rot), math.sin(rot)
        ru = (du * cr - dv * sr) / su
        rv = (du * sr + dv * cr) / sv
        return np.exp(-0.5 * (ru * ru + rv * rv))

    erx = lm["eye_u_right"]
    cheek_v = lm["eye_v"] + (lm["nose_base_v"] - lm["eye_v"]) * 0.58
    field = (
        blob(erx + 0.048, cheek_v + 0.008, 0.084, 0.064, -0.30) * 1.15
        + blob(erx + 0.108, cheek_v - 0.040, 0.060, 0.054, 0.25) * 0.90
        + blob(erx + 0.008, cheek_v + 0.050, 0.052, 0.040, -0.15) * 0.78
    )
    t = np.clip((field - 0.36) / (0.76 - 0.36), 0.0, 1.0)
    soft = t * t * (3.0 - 2.0 * t)
    mottle = 0.92 + 0.08 * _soft_fbm(u * 2.0, v * 2.0, seed=1003)
    edge = np.clip((0.95 - u) / 0.07, 0.0, 1.0)
    alpha = np.clip(soft * edge * mottle * 0.66, 0.0, 0.70)

    rgba = np.zeros((TS, TS, 4), dtype=np.uint8)
    val = np.clip(226.0 + 16.0 * mottle, 205.0, 246.0).astype(np.uint8)
    rgba[:, :, 0] = val
    rgba[:, :, 1] = np.clip(val.astype(np.int16) - 10, 0, 255).astype(np.uint8)
    rgba[:, :, 2] = np.clip(val.astype(np.int16) - 15, 0, 255).astype(np.uint8)
    rgba[:, :, 3] = np.clip(np.round(alpha * 255.0), 0, 255).astype(np.uint8)
    return Image.fromarray(rgba, mode="RGBA")


def _draw_scar_burn_temple(lm: dict) -> Image.Image:
    """(2,2) Subtle sculpted painterly healed scar sweeping across H4 left temple & outer brow."""
    y_idx, x_idx = np.mgrid[0:TS, 0:TS].astype(np.float32)
    u = (x_idx + 0.5) / TS
    v = (y_idx + 0.5) / TS

    wu = 0.018 * _soft_fbm(u, v, seed=1101)
    wv = 0.018 * _soft_fbm(u, v, seed=1102)
    uu = u + wu
    vv = v + wv

    def blob(u0: float, v0: float, su: float, sv: float, rot: float = 0.0) -> np.ndarray:
        du = uu - u0
        dv = vv - v0
        cr, sr = math.cos(rot), math.sin(rot)
        ru = (du * cr - dv * sr) / su
        rv = (du * sr + dv * cr) / sv
        return np.exp(-0.5 * (ru * ru + rv * rv))

    brow_v = lm["brow_v"]
    eye_v = lm["eye_v"]
    # Keep strictly inside [0.16..0.56] vertically so the top edge tapers naturally on the forehead.
    field = (
        blob(0.162, brow_v + 0.010, 0.056, 0.054, -0.35) * 1.08
        + blob(0.128, eye_v + 0.005, 0.052, 0.072, 0.16) * 1.12
        + blob(0.168, eye_v + 0.095, 0.058, 0.056, 0.42) * 0.94
    )
    t = np.clip((field - 0.38) / (0.74 - 0.38), 0.0, 1.0)
    mask = t * t * (3.0 - 2.0 * t)
    rim = np.clip(4.0 * mask * (1.0 - mask), 0.0, 1.0)
    organic = 0.5 + 0.5 * _soft_fbm(u * 2.2, v * 2.2, seed=1103)
    edge = np.clip((u - 0.04) / 0.06, 0.0, 1.0) * np.clip((v - 0.12) / 0.07, 0.0, 1.0)
    alpha = np.clip(mask * edge * (0.58 + 0.20 * organic + 0.10 * rim), 0.0, 0.78)

    lum = np.clip(186.0 + 48.0 * organic - 30.0 * rim, 140.0, 246.0)
    rgba = np.zeros((TS, TS, 4), dtype=np.uint8)
    rgba[:, :, 0] = np.clip(np.round(lum), 0, 255).astype(np.uint8)
    rgba[:, :, 1] = np.clip(np.round(lum * 0.92), 0, 255).astype(np.uint8)
    rgba[:, :, 2] = np.clip(np.round(lum * 0.89), 0, 255).astype(np.uint8)
    rgba[:, :, 3] = np.clip(np.round(alpha * 255.0), 0, 255).astype(np.uint8)
    img = Image.fromarray(rgba, mode="RGBA")

    # Add smooth curved painterly healed ridge highlights along the temple contour.
    ridge_pts = _bezier_quad(
        (TS * 0.172, TS * (brow_v - 0.015)),
        (TS * 0.118, TS * (eye_v + 0.005)),
        (TS * 0.172, TS * (eye_v + 0.095)),
        steps=18,
    )
    _brush_stroke(img, ridge_pts, 1.5, 4.0, 1.4, (246, 234, 226), 130, blur=1.9)
    return img


def _draw_cultural_bindi_tilak(lm: dict) -> Image.Image:
    """(3,2) Crisp centered forehead bindi/tilak dot & slender vertical ceremonial mark."""
    img = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    cx = TS * 0.500
    brow_y = TS * lm["brow_v"]

    # Crisp centered lower glabella bindi (refined teardrop/almond dot right between brows).
    bindi_y = brow_y - TS * 0.004
    layer = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    draw = ImageDraw.Draw(layer)
    rx, ry = 10.5, 13.0
    draw.ellipse((cx - rx, bindi_y - ry, cx + rx, bindi_y + ry), fill=(238, 230, 224, 248))
    draw.ellipse(
        (cx - rx * 0.55, bindi_y - ry * 0.65, cx + rx * 0.45, bindi_y + ry * 0.35),
        fill=(255, 250, 244, 235),
    )
    layer = layer.filter(ImageFilter.GaussianBlur(radius=0.9))
    img.alpha_composite(layer)

    # Slender tapered vertical tilak mark rising gently above the bindi + tiny crown accent dot.
    tilak_pts = [
        (cx, bindi_y - 19.0),
        (cx, bindi_y - 34.0),
        (cx, max(TS * 0.148, bindi_y - 47.0)),
    ]
    _brush_stroke(img, tilak_pts, 4.6, 5.4, 2.0, (242, 236, 230), 244, blur=0.9)
    _brush_stroke(
        img,
        [(cx, tilak_pts[0][1] - 3.0), (cx, tilak_pts[2][1] + 5.0)],
        1.6,
        2.4,
        1.0,
        (255, 252, 246),
        180,
        blur=0.8,
    )
    dot_y = max(TS * 0.128, tilak_pts[2][1] - 10.0)
    dot_layer = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    ddraw = ImageDraw.Draw(dot_layer)
    ddraw.ellipse((cx - 4.0, dot_y - 4.0, cx + 4.0, dot_y + 4.0), fill=(246, 240, 234, 238))
    dot_layer = dot_layer.filter(ImageFilter.GaussianBlur(radius=0.7))
    img.alpha_composite(dot_layer)
    return img


def _draw_cultural_kohl_dots(lm: dict) -> Image.Image:
    """(0,3) Delicate traditional ornamental brow, cheek, and chin dotwork."""
    img = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    layer = Image.new("RGBA", (TS, TS), (240, 236, 232, 0))
    draw = ImageDraw.Draw(layer)

    brow_v = lm["brow_v"]
    eye_v = lm["eye_v"]
    eye_l = lm["eye_u_left"]
    eye_r = lm["eye_u_right"]
    mouth_v = lm["mouth_v"]

    dots: list[tuple[float, float, float, int]] = []
    for eu, sgn in ((eye_l, -1.0), (eye_r, 1.0)):
        dots.extend(
            [
                (TS * (eu - sgn * 0.055), TS * (brow_v - 0.046), 4.6, 235),
                (TS * eu, TS * (brow_v - 0.060), 6.0, 245),
                (TS * (eu + sgn * 0.055), TS * (brow_v - 0.046), 4.6, 235),
                (TS * (0.500 + sgn * 0.360), TS * (eye_v + 0.105), 5.6, 240),
                (TS * (0.500 + sgn * 0.320), TS * (eye_v + 0.132), 4.2, 224),
            ]
        )

    dots.extend(
        [
            (TS * 0.500, TS * (mouth_v + 0.076), 5.8, 244),
            (TS * 0.500, TS * (mouth_v + 0.104), 4.8, 232),
            (TS * 0.500, TS * (mouth_v + 0.128), 3.8, 215),
        ]
    )

    for x, y, r, a in dots:
        draw.ellipse((x - r, y - r, x + r, y + r), fill=(238, 234, 230, a))
        draw.ellipse(
            (x - r * 0.45, y - r * 0.45, x + r * 0.35, y + r * 0.35),
            fill=(255, 252, 248, int(a * 0.72)),
        )

    layer = layer.filter(ImageFilter.GaussianBlur(radius=0.85))
    img.alpha_composite(layer)
    return img


def _draw_cultural_henna_brows(lm: dict) -> Image.Image:
    """(1,3) Graceful ornamental temple & brow henna filigree accents (silky Bezier curves)."""
    img = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    brow_v = lm["brow_v"]
    eye_v = lm["eye_v"]

    for side in (-1.0, 1.0):
        # Smooth calligraphic Bezier arch above brow sweeping into graceful outer temple scroll.
        arch_top = _bezier_quad(
            (TS * (0.500 + side * 0.132), TS * (brow_v - 0.036)),
            (TS * (0.500 + side * 0.245), TS * (brow_v - 0.068)),
            (TS * (0.500 + side * 0.348), TS * (brow_v - 0.018)),
            steps=18,
        )
        arch_tail = _bezier_quad(
            (TS * (0.500 + side * 0.348), TS * (brow_v - 0.018)),
            (TS * (0.500 + side * 0.398), TS * (brow_v + 0.038)),
            (TS * (0.500 + side * 0.365), TS * (eye_v - 0.018)),
            steps=14,
        )
        _brush_stroke(
            img, arch_top + arch_tail[1:], 1.8, 4.2, 1.6, (238, 230, 222), 232, blur=0.95
        )

        # Secondary delicate temple filigree scroll curving cleanly beside outer brow.
        curl_pts = _bezier_quad(
            (TS * (0.500 + side * 0.352), TS * (brow_v + 0.012)),
            (TS * (0.500 + side * 0.415), TS * (brow_v + 0.072)),
            (TS * (0.500 + side * 0.378), TS * (eye_v + 0.036)),
            steps=14,
        )
        _brush_stroke(img, curl_pts, 1.4, 3.0, 1.2, (244, 236, 228), 214, blur=0.95)

        # Tiny teardrop dot accent above brow arch crest.
        dot_layer = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
        ddraw = ImageDraw.Draw(dot_layer)
        dx = TS * (0.500 + side * 0.240)
        dy = TS * (brow_v - 0.076)
        ddraw.ellipse((dx - 4.0, dy - 4.0, dx + 4.0, dy + 4.0), fill=(246, 238, 230, 228))
        dot_layer = dot_layer.filter(ImageFilter.GaussianBlur(radius=0.75))
        img.alpha_composite(dot_layer)

    # Central forehead delicate lotus-petal filigree above glabella.
    cx = TS * 0.500
    cy = TS * max(brow_v - 0.058, 0.175)
    for side in (-1.0, 1.0):
        wing = _bezier_quad(
            (cx, cy - 14.0),
            (cx + side * 12.0, cy - 4.0),
            (cx + side * 26.0, cy + 8.0),
            steps=14,
        )
        _brush_stroke(img, wing, 2.2, 3.6, 1.4, (242, 234, 226), 228, blur=0.9)
    _brush_stroke(
        img, [(cx, cy + 1.0), (cx, cy + 13.0)], 2.2, 3.6, 1.5, (248, 240, 232), 226, blur=0.85
    )
    return img


def _draw_freckles_heavy(lm: dict) -> Image.Image:
    """(2,3) Rich sun-kissed full nose-bridge, upper & mid-cheek freckles."""
    img = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    layer = Image.new("RGBA", (TS, TS), (225, 210, 198, 0))
    draw = ImageDraw.Draw(layer)
    rng = np.random.default_rng(1015)

    elx = TS * lm["eye_u_left"]
    erx = TS * lm["eye_u_right"]
    cheek_y = TS * (lm["eye_v"] + (lm["nose_base_v"] - lm["eye_v"]) * 0.56)
    bridge_y = TS * (lm["eye_v"] + (lm["nose_tip_v"] - lm["eye_v"]) * 0.64)

    clusters = [
        (elx - TS * 0.015, cheek_y, TS * 0.145, TS * 0.088, 60),
        (TS * 0.500, bridge_y, TS * 0.105, TS * 0.056, 38),
        (erx + TS * 0.015, cheek_y, TS * 0.145, TS * 0.088, 60),
    ]
    for cx, cy, rx, ry, count in clusters:
        for _ in range(count):
            ang = float(rng.uniform(0.0, math.tau))
            rad = math.sqrt(float(rng.uniform(0.03, 1.0)))
            x = cx + math.cos(ang) * rx * rad
            y = cy + math.sin(ang) * ry * rad
            if x < TS * 0.07 or x > TS * 0.93 or y < TS * 0.43 or y > TS * 0.74:
                continue
            r = float(rng.uniform(2.5, 5.8))
            val = int(rng.integers(184, 240))
            a = int(rng.integers(135, 228))
            draw.ellipse(
                (x - r, y - r * 0.88, x + r, y + r * 0.88), fill=(val, val - 8, val - 14, a)
            )

    layer = layer.filter(ImageFilter.GaussianBlur(radius=1.05))
    img.alpha_composite(layer)
    return img


def _draw_laugh_lines_age(lm: dict) -> Image.Image:
    """(3,3) Gentle warm-umber crow's feet, smooth curved smile laugh lines & forehead creases."""
    img = Image.new("RGBA", (TS, TS), (255, 255, 255, 0))
    brow_v = lm["brow_v"]
    eye_v = lm["eye_v"]
    nose_b = lm["nose_base_v"]
    mouth_v = lm["mouth_v"]

    for side in (-1.0, 1.0):
        # Soft 3-stroke crow's feet radiating smoothly from outer eye corners.
        for dy0, dym, dy1, w_mid, alpha in (
            (-0.010, -0.022, -0.028, 2.8, 145),
            (0.008, 0.010, 0.016, 3.4, 174),
            (0.026, 0.038, 0.056, 2.8, 150),
        ):
            pts = _bezier_quad(
                (TS * (0.500 + side * 0.342), TS * (eye_v + dy0)),
                (TS * (0.500 + side * 0.382), TS * (eye_v + dym)),
                (TS * (0.500 + side * 0.422), TS * (eye_v + dy1)),
                steps=12,
            )
            _brush_stroke(img, pts, 1.0, w_mid, 1.0, (192, 178, 170), alpha, blur=1.8)

        # Smooth quadratic Bezier nasolabial smile creases framing outer corners of mouth.
        smile_pts = _bezier_quad(
            (TS * (0.500 + side * 0.145), TS * (nose_b + 0.018)),
            (TS * (0.500 + side * 0.194), TS * (nose_b + (mouth_v - nose_b) * 0.56)),
            (TS * (0.500 + side * 0.168), TS * (mouth_v + 0.050)),
            steps=18,
        )
        _brush_stroke(img, smile_pts, 1.2, 4.6, 1.1, (188, 174, 166), 172, blur=2.4)
        hi_pts = [(x + side * 4.2, y) for x, y in smile_pts]
        _brush_stroke(img, hi_pts, 1.0, 2.6, 1.0, (248, 240, 234), 82, blur=2.2)

        # Soft under-eye warmth crease.
        under_pts = _bezier_quad(
            (TS * (0.500 + side * 0.158), TS * (eye_v + 0.088)),
            (TS * (0.500 + side * 0.222), TS * (eye_v + 0.104)),
            (TS * (0.500 + side * 0.286), TS * (eye_v + 0.086)),
            steps=14,
        )
        _brush_stroke(img, under_pts, 1.0, 2.8, 1.0, (198, 184, 176), 120, blur=2.2)

    # Gentle double warm forehead expression lines above brows.
    for dy, span, alpha in ((0.088, 0.150, 128), (0.058, 0.125, 108)):
        fy = TS * max(brow_v - dy, 0.142)
        f_pts = _bezier_quad(
            (TS * (0.500 - span), fy + 4.0),
            (TS * 0.500, fy - 3.0),
            (TS * (0.500 + span), fy + 4.0),
            steps=16,
        )
        _brush_stroke(img, f_pts, 1.0, 3.0, 1.0, (194, 180, 172), alpha, blur=2.3)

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
        (0, 2, _draw_vitiligo_face(lm)),
        (1, 2, _draw_birthmark_cheek(lm)),
        (2, 2, _draw_scar_burn_temple(lm)),
        (3, 2, _draw_cultural_bindi_tilak(lm)),
        (0, 3, _draw_cultural_kohl_dots(lm)),
        (1, 3, _draw_cultural_henna_brows(lm)),
        (2, 3, _draw_freckles_heavy(lm)),
        (3, 3, _draw_laugh_lines_age(lm)),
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
