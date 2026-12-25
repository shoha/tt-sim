"""Generate all 3 production 2x-supersampled H4 2D gouache face atlases + R/G/B masks for tt-sim.

Reads exact H4 Planar Tabletop UV2 landmarks from tools/artist_guides/h4_face_uv2_landmarks.json
and outputs 3 artist-editable 2048x1024 RGBA (4x2 grid of 512x512 tiles) atlas/mask pairs:

  Layer 0 — minimal_mini (DEFAULT — Style 3: Minimalist Tabletop Mini, For The King / Tunic):
    - assets/materials/face_atlas_2d.png
    - assets/materials/face_atlas_2d_mask.png
    Crisp zero-sclera dark walnut-oval eyes with warm cream glint + subtle lower eye-color glaze,
    clean geometric board-game mini brows, charming minimal mouths, zero painted nose clutter.

  Layer 1 — graphic_cel (Style 6: Graphic Painterly Cel, Hades / Fire Emblem / BotW):
    - assets/materials/face_atlas_2d_graphic_cel.png
    - assets/materials/face_atlas_2d_graphic_cel_mask.png
    Bold ink-tapered winged lashes, angular graphic brows, sharp nose-shadow wedge & tick,
    faceted jewel cel irises with rich Eye Color tinting, crisp cel mouths.

  Layer 2 — sculpted_iconic (Style 8: Sculpted Iconic, Ashen / Monument Valley / DorfRomantik):
    - assets/materials/face_atlas_2d_sculpted_iconic.png
    - assets/materials/face_atlas_2d_sculpted_iconic_mask.png
    Serene velvety warm-umber orbital gouache washes beneath H4's carved brow ridge,
    expressive sculpted brows, nose shadow wedge, and minimal serene mouth planes.

Production tile layout (col, row) matching Mpfb2ExpressionController:
  (0,0) Idle / Neutral        (1,0) Combat / Determined
  (2,0) Attack / Battle Cry   (3,0) Cast / Mystic Focus (B-channel arcane glow ONLY here)
  (0,1) Hurt / Wince          (1,1) KO / Downed
  (2,1) Victory / Joy         (3,1) Blink / Friendly Wave

Run with:
  uv run --with pillow --with numpy python3 tools/generate_face_atlas_2d.py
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
MATERIALS_DIR = os.path.join(REPO_ROOT, "assets/materials")

# Supersampled tile resolution (1024x1024 -> premultiplied Lanczos downsample 2x to 512x512/tile).
TS = 1024
COLS = 4
ROWS = 2

LAYOUT = [
    ("idle", 0, 0),
    ("combat", 1, 0),
    ("attack", 2, 0),
    ("cast", 3, 0),
    ("hurt", 0, 1),
    ("ko", 1, 1),
    ("victory", 2, 1),
    ("blink_wave", 3, 1),
]

STYLE_OUTPUTS = [
    (
        "minimal_mini",
        "Minimalist Tabletop Mini (H4)",
        os.path.join(MATERIALS_DIR, "face_atlas_2d.png"),
        os.path.join(MATERIALS_DIR, "face_atlas_2d_mask.png"),
    ),
    (
        "graphic_cel",
        "Graphic Painterly Cel (H4)",
        os.path.join(MATERIALS_DIR, "face_atlas_2d_graphic_cel.png"),
        os.path.join(MATERIALS_DIR, "face_atlas_2d_graphic_cel_mask.png"),
    ),
    (
        "sculpted_iconic",
        "Sculpted Iconic (H4)",
        os.path.join(MATERIALS_DIR, "face_atlas_2d_sculpted_iconic.png"),
        os.path.join(MATERIALS_DIR, "face_atlas_2d_sculpted_iconic_mask.png"),
    ),
]

# Warm parchment glint & sclera (kept comfortably below pure #FFFFFF so eye highlights read matte).
WARM_GLINT_RGB = np.array([250.0, 240.0, 222.0], dtype=np.float32)
SCLERA_CEL_LIT = (242, 236, 224)
SCLERA_CEL_SHD = (164, 140, 134)
IVORY_TEETH = (238, 228, 208, 255)
MOUTH_INTERIOR = (74, 30, 32, 255)
MOUTH_TONGUE = (164, 76, 70, 255)


def parse_args():
    parser = argparse.ArgumentParser(
        description="Generate all 3 H4 8-expression 2D face atlases + masks for tt-sim"
    )
    parser.add_argument(
        "--landmarks",
        default=DEFAULT_LANDMARKS,
        help="Path to h4_face_uv2_landmarks.json",
    )
    parser.add_argument(
        "--style",
        choices=["all", "minimal_mini", "graphic_cel", "sculpted_iconic"],
        default="all",
        help="Which style(s) to generate (default: all)",
    )
    parser.add_argument(
        "--preview-dir",
        default="",
        help="Optional directory to save linear-composited JPEG previews for inspection",
    )
    return parser.parse_args()


def load_landmarks(path: str) -> dict:
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    return data["uv2_landmarks"] if "uv2_landmarks" in data else data


def smoothstep(edge0, edge1, x):
    t = np.clip((x - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def _noise_layer(h: int, w: int, grid: int, seed: int) -> np.ndarray:
    rng = np.random.default_rng(seed)
    gh = max(4, int(round(grid * h / float(max(h, w)))))
    gw = max(4, int(round(grid * w / float(max(h, w)))))
    arr = rng.random((gh, gw), dtype=np.float32)
    im = Image.fromarray((arr * 255.0).astype(np.uint8), "L").resize(
        (w, h), Image.Resampling.BICUBIC
    )
    return np.asarray(im, dtype=np.float32) / 255.0


def gouache_grain(h: int, w: int, seed: int = 311) -> np.ndarray:
    n1 = _noise_layer(h, w, 28, seed)
    n2 = _noise_layer(h, w, 74, seed + 17)
    n3 = _noise_layer(h, w, 180, seed + 43)
    return np.clip(0.45 * n1 + 0.35 * n2 + 0.20 * n3, 0.0, 1.0)


TILE_GRAIN = gouache_grain(TS, TS, 311)


def uv2_vignette(ts: int = TS) -> np.ndarray:
    yy, xx = np.mgrid[0:ts, 0:ts].astype(np.float32) / float(ts)
    vx = smoothstep(0.030, 0.090, xx) * smoothstep(0.970, 0.910, xx)
    vy = smoothstep(0.035, 0.095, yy) * smoothstep(0.965, 0.905, yy)
    return vx * vy


VIGNETTE = uv2_vignette(TS)


def eval_quad(p0, p1, p2, t):
    u = 1.0 - t
    return (
        u * u * p0[0] + 2.0 * u * t * p1[0] + t * t * p2[0],
        u * u * p0[1] + 2.0 * u * t * p1[1] + t * t * p2[1],
    )


def eval_cubic(p0, p1, p2, p3, t):
    u = 1.0 - t
    return (
        u**3 * p0[0] + 3 * u**2 * t * p1[0] + 3 * u * t**2 * p2[0] + t**3 * p3[0],
        u**3 * p0[1] + 3 * u**2 * t * p1[1] + 3 * u * t**2 * p2[1] + t**3 * p3[1],
    )


def mirror_pts(pts, cx=TS * 0.5):
    return [(2.0 * cx - x, y) for (x, y) in pts]


def sample_curve(pts, steps=110):
    if len(pts) == 3:
        return [eval_quad(pts[0], pts[1], pts[2], i / float(steps)) for i in range(steps + 1)]
    if len(pts) == 4:
        return [
            eval_cubic(pts[0], pts[1], pts[2], pts[3], i / float(steps)) for i in range(steps + 1)
        ]
    sampled = []
    for k in range(len(pts) - 1):
        a, b = pts[k], pts[k + 1]
        sub = max(int(math.hypot(b[0] - a[0], b[1] - a[1]) / 1.5), 2)
        for s in range(sub):
            f = s / float(sub)
            sampled.append((a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f))
    sampled.append(pts[-1])
    return sampled


def bleed_alpha_border(rgba_u8: np.ndarray, iterations: int = 12) -> np.ndarray:
    """Dilates opaque RGB outward into transparent pixels to eliminate dark mipmap fringes."""
    out = rgba_u8.copy()
    rgb = out[..., :3].astype(np.float32)
    alpha = out[..., 3]
    valid = alpha > 2
    for _ in range(iterations):
        if np.all(valid):
            break
        acc = np.zeros_like(rgb)
        cnt = np.zeros(alpha.shape, dtype=np.float32)
        for dy, dx in ((-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (-1, 1), (1, -1), (1, 1)):
            sy0, sy1 = max(0, -dy), rgb.shape[0] - max(0, dy)
            sx0, sx1 = max(0, -dx), rgb.shape[1] - max(0, dx)
            ty0, ty1 = max(0, dy), rgb.shape[0] - max(0, -dy)
            tx0, tx1 = max(0, dx), rgb.shape[1] - max(0, -dx)
            m = valid[sy0:sy1, sx0:sx1].astype(np.float32)
            w = 1.0 if (dy == 0 or dx == 0) else 0.7
            acc[ty0:ty1, tx0:tx1] += rgb[sy0:sy1, sx0:sx1] * (m[..., None] * w)
            cnt[ty0:ty1, tx0:tx1] += m * w
        fill = (~valid) & (cnt > 0.0)
        if not np.any(fill):
            break
        rgb[fill] = acc[fill] / cnt[fill, None]
        valid = valid | fill
    out[..., :3] = np.clip(np.round(rgb), 0, 255).astype(np.uint8)
    return out


def downsample_atlas_clean(full_rgba: Image.Image, out_w: int, out_h: int) -> Image.Image:
    arr = np.asarray(full_rgba, dtype=np.float32) / 255.0
    a = arr[..., 3:4]
    premult = np.concatenate([arr[..., :3] * a, a], axis=-1)
    chans = []
    for c in range(4):
        im_c = Image.fromarray(np.clip(premult[..., c] * 255.0, 0, 255).astype(np.uint8), "L")
        im_c = im_c.resize((out_w, out_h), Image.Resampling.LANCZOS)
        chans.append(np.asarray(im_c, dtype=np.float32) / 255.0)
    pm_s = np.stack(chans, axis=-1)
    a_s = pm_s[..., 3:4]
    rgb_s = np.where(a_s > 1e-4, pm_s[..., :3] / np.maximum(a_s, 1e-4), 0.0)
    out = np.zeros((out_h, out_w, 4), dtype=np.uint8)
    out[..., :3] = np.clip(np.round(rgb_s * 255.0), 0, 255).astype(np.uint8)
    out[..., 3] = np.clip(np.round(a_s[..., 0] * 255.0), 0, 255).astype(np.uint8)
    out = bleed_alpha_border(out, iterations=12)
    return Image.fromarray(out, "RGBA")


def downsample_mask_clean(full_mask: Image.Image, out_w: int, out_h: int) -> Image.Image:
    small = full_mask.resize((out_w, out_h), Image.Resampling.LANCZOS)
    arr = np.asarray(small, dtype=np.uint8).copy()
    both = (arr[..., 0] > 0) & (arr[..., 1] > 0)
    if np.any(both):
        r_dom = arr[..., 0] >= arr[..., 1]
        arr[..., 1] = np.where(both & r_dom, 0, arr[..., 1])
        arr[..., 0] = np.where(both & (~r_dom), 0, arr[..., 0])
    arr[..., 3] = 255
    return Image.fromarray(arr, "RGBA")


def draw_stroke(
    layer_rgba: Image.Image,
    pts,
    widths,
    color_rgba,
    steps=110,
    dry_brush=0.14,
    softness=1.4,
    wobble=0.03,
):
    tmp = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    d = ImageDraw.Draw(tmp)
    sampled = sample_curve(pts, steps)
    total = max(len(sampled) - 1, 1)
    for i, (x, y) in enumerate(sampled):
        t = i / float(total)
        pos = t * (len(widths) - 1)
        idx = min(int(pos), len(widths) - 2)
        frac = pos - idx
        w = widths[idx] * (1.0 - frac) + widths[idx + 1] * frac
        w *= 1.0 + wobble * math.sin(t * 15.0 + x * 0.02)
        r = max(w * 0.5, 0.8)
        d.ellipse((x - r, y - r, x + r, y + r), fill=(255, 255, 255, 255))
    if softness > 0.2:
        tmp = tmp.filter(ImageFilter.GaussianBlur(radius=softness))
    mask = np.asarray(tmp, dtype=np.float32)[..., 3] / 255.0
    if dry_brush > 0.0:
        support = smoothstep(0.02, 0.16, mask)
        edge = smoothstep(0.10, 0.76, mask + (TILE_GRAIN - 0.5) * dry_brush)
        mask = np.clip(
            support * edge * (1.0 - dry_brush * 0.16 + dry_brush * 0.30 * TILE_GRAIN), 0.0, 1.0
        )
    col = np.array(color_rgba[:3], dtype=np.float32)
    rgb = np.clip(col[None, None, :] * (0.94 + 0.12 * TILE_GRAIN[..., None]), 0.0, 255.0)
    alpha = mask * (color_rgba[3] / 255.0)
    patch = np.zeros((TS, TS, 4), dtype=np.uint8)
    patch[..., :3] = rgb.astype(np.uint8)
    patch[..., 3] = np.clip(alpha * 255.0, 0, 255).astype(np.uint8)
    layer_rgba.alpha_composite(Image.fromarray(patch, "RGBA"))


def draw_polygon_filled(layer_rgba: Image.Image, poly_pts, color_rgba, softness=1.2, dry_brush=0.10):
    tmp = Image.new("L", (TS, TS), 0)
    d = ImageDraw.Draw(tmp)
    d.polygon(poly_pts, fill=255)
    if softness > 0.2:
        tmp = tmp.filter(ImageFilter.GaussianBlur(radius=softness))
    mask = np.asarray(tmp, dtype=np.float32) / 255.0
    if dry_brush > 0.0:
        support = smoothstep(0.02, 0.18, mask)
        edge = smoothstep(0.12, 0.75, mask + (TILE_GRAIN - 0.5) * dry_brush)
        mask = np.clip(support * edge, 0.0, 1.0)
    col = np.array(color_rgba[:3], dtype=np.float32)
    rgb = np.clip(col[None, None, :] * (0.95 + 0.10 * TILE_GRAIN[..., None]), 0.0, 255.0)
    patch = np.zeros((TS, TS, 4), dtype=np.uint8)
    patch[..., :3] = rgb.astype(np.uint8)
    patch[..., 3] = np.clip(mask * (color_rgba[3] / 255.0) * 255.0, 0, 255).astype(np.uint8)
    layer_rgba.alpha_composite(Image.fromarray(patch, "RGBA"))


def draw_mask_polygon(mask_rgba: Image.Image, poly_pts, channel: int, softness=1.8):
    tmp = Image.new("L", (TS, TS), 0)
    d = ImageDraw.Draw(tmp)
    d.polygon(poly_pts, fill=255)
    if softness > 0.2:
        tmp = tmp.filter(ImageFilter.GaussianBlur(radius=softness))
    m_arr = np.asarray(mask_rgba, dtype=np.uint8).copy()
    t_arr = np.asarray(tmp, dtype=np.uint8)
    m_arr[..., channel] = np.maximum(m_arr[..., channel], t_arr)
    m_arr[..., 3] = 255
    mask_rgba.paste(Image.fromarray(m_arr, "RGBA"))


def draw_mask_stroke(mask_rgba: Image.Image, pts, widths, channel: int, steps=110, softness=1.8):
    tmp = Image.new("L", (TS, TS), 0)
    d = ImageDraw.Draw(tmp)
    sampled = sample_curve(pts, steps)
    total = max(len(sampled) - 1, 1)
    for i, (x, y) in enumerate(sampled):
        t = i / float(total)
        pos = t * (len(widths) - 1)
        idx = min(int(pos), len(widths) - 2)
        frac = pos - idx
        w = widths[idx] * (1.0 - frac) + widths[idx + 1] * frac
        r = max(w * 0.5, 0.8)
        d.ellipse((x - r, y - r, x + r, y + r), fill=255)
    if softness > 0.2:
        tmp = tmp.filter(ImageFilter.GaussianBlur(radius=softness))
    m_arr = np.asarray(mask_rgba, dtype=np.uint8).copy()
    t_arr = np.asarray(tmp, dtype=np.uint8)
    m_arr[..., channel] = np.maximum(m_arr[..., channel], t_arr)
    m_arr[..., 3] = 255
    mask_rgba.paste(Image.fromarray(m_arr, "RGBA"))


def paint_soft_wash(
    tile_rgba: Image.Image,
    cx: float,
    cy: float,
    rx: float,
    ry: float,
    rgb_u8,
    alpha_peak: float,
    angle_deg: float = 0.0,
    falloff_pow: float = 1.8,
):
    pad = int(max(rx, ry) * 1.45) + 4
    x0, y0 = max(0, int(cx - pad)), max(0, int(cy - pad))
    x1, y1 = min(TS, int(cx + pad)), min(TS, int(cy + pad))
    if x1 <= x0 or y1 <= y0:
        return
    yy, xx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
    dx, dy = xx - cx, yy - cy
    if abs(angle_deg) > 0.01:
        rad = math.radians(angle_deg)
        ca, sa = math.cos(rad), math.sin(rad)
        rx_p, ry_p = dx * ca + dy * sa, -dx * sa + dy * ca
    else:
        rx_p, ry_p = dx, dy
    r = np.sqrt((rx_p / rx) ** 2 + (ry_p / ry) ** 2)
    w = np.clip(1.0 - r, 0.0, 1.0) ** falloff_pow
    g = TILE_GRAIN[y0:y1, x0:x1]
    w *= np.clip(0.92 + 0.16 * g, 0.0, 1.15)
    a = np.clip(w * alpha_peak, 0.0, 1.0)
    patch = np.zeros((y1 - y0, x1 - x0, 4), dtype=np.uint8)
    col = np.array(rgb_u8, dtype=np.float32)
    patch[..., :3] = np.clip(col[None, None, :] * (0.96 + 0.08 * g[..., None]), 0, 255).astype(
        np.uint8
    )
    patch[..., 3] = np.clip(a * 255.0, 0, 255).astype(np.uint8)
    tile_rgba.alpha_composite(Image.fromarray(patch, "RGBA"), dest=(x0, y0))


def paint_mask_wash(
    mask_rgba: Image.Image,
    cx: float,
    cy: float,
    rx: float,
    ry: float,
    channel: int,
    peak: float = 0.85,
    falloff_pow: float = 1.6,
):
    pad = int(max(rx, ry) * 1.45) + 4
    x0, y0 = max(0, int(cx - pad)), max(0, int(cy - pad))
    x1, y1 = min(TS, int(cx + pad)), min(TS, int(cy + pad))
    if x1 <= x0 or y1 <= y0:
        return
    yy, xx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
    r = np.sqrt(((xx - cx) / rx) ** 2 + ((yy - cy) / ry) ** 2)
    w = (np.clip(1.0 - r, 0.0, 1.0) ** falloff_pow) * peak
    m_arr = np.asarray(mask_rgba, dtype=np.uint8).copy()
    m_arr[y0:y1, x0:x1, channel] = np.maximum(
        m_arr[y0:y1, x0:x1, channel], np.clip(w * 255.0, 0, 255).astype(np.uint8)
    )
    m_arr[y0:y1, x0:x1, 3] = 255
    mask_rgba.paste(Image.fromarray(m_arr, "RGBA"))


def paint_tapered_brow_pair(
    tile, mask, left_pts, widths, shadow_alpha=0.06, dry_brush=0.10, softness=1.0
):
    right_pts = mirror_pts(left_pts)
    if shadow_alpha > 0.005:
        for pts in (left_pts, right_pts):
            draw_stroke(
                tile,
                [(x, y + 7.5) for (x, y) in pts],
                [w * 1.18 for w in widths],
                (112, 60, 48, int(255 * shadow_alpha)),
                steps=80,
                dry_brush=0.14,
                softness=7.5,
                wobble=0.02,
            )
    for pts in (left_pts, right_pts):
        draw_stroke(
            tile,
            pts,
            widths,
            (226, 220, 212, 250),
            steps=100,
            dry_brush=dry_brush,
            softness=softness,
            wobble=0.024,
        )
        draw_stroke(
            tile,
            [(x, y - 2.0) for (x, y) in pts],
            [w * 0.48 for w in widths],
            (244, 238, 230, 175),
            steps=100,
            dry_brush=dry_brush,
            softness=softness,
            wobble=0.018,
        )
        draw_mask_stroke(mask, pts, [w * 1.24 for w in widths], 1, steps=100, softness=1.8)


def finalize_tile(tile: Image.Image) -> Image.Image:
    arr = np.asarray(tile, dtype=np.float32)
    arr[..., 3] *= VIGNETTE
    return Image.fromarray(np.clip(np.round(arr), 0, 255).astype(np.uint8), "RGBA")


# =============================================================================
# STYLE 0 — Minimalist Tabletop Mini (For The King / Tunic) on H4 (DEFAULT)
# =============================================================================
def _paint_minimal_oval_eye(
    tile: Image.Image,
    mask: Image.Image,
    cx: float,
    ey: float,
    side_sign: int,
    rx: float = 58.0,
    ry: float = 72.0,
    top_trim: float = 0.0,
    fierce_slant: float = 0.0,
    arcane_glow: bool = False,
):
    """Crisp zero-sclera dark walnut-oval eye with warm glint & subtle lower eye-color glaze."""
    pad = int(max(rx, ry) * 1.60)
    x0, y0 = max(0, int(cx - pad)), max(0, int(ey - pad))
    x1, y1 = min(TS, int(cx + pad)), min(TS, int(ey + pad))
    yy, xx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
    dx = (xx - cx) / rx
    dy = (yy - ey) / ry
    u_out = dx * float(side_sign)  # -1 = inner bridge, +1 = outer temple
    r = np.sqrt(dx * dx + dy * dy)
    g = TILE_GRAIN[y0:y1, x0:x1]

    eye_m = smoothstep(1.03, 0.87, r)
    if top_trim > 0.01 or abs(fierce_slant) > 0.01:
        lid_cut = -1.0 + top_trim - fierce_slant * u_out
        eye_m = eye_m * smoothstep(lid_cut - 0.10, lid_cut + 0.08, dy)

    base_col = np.array([38.0, 24.0, 20.0], dtype=np.float32)
    top_dark = np.array([22.0, 14.0, 12.0], dtype=np.float32)
    t_top = smoothstep(0.35, -0.60, dy)
    rgb = base_col * (1.0 - t_top[..., None]) + top_dark * t_top[..., None]

    # Subtle lower deep-walnut eye-color glaze (Eye Color swatches add warm dark character
    # without ever breaking the zero-sclera For The King / Tunic tabletop charm).
    r_inner = np.sqrt((dx / 0.80) ** 2 + ((dy - 0.24) / 0.62) ** 2)
    r_pup = np.sqrt((dx / 0.50) ** 2 + ((dy + 0.08) / 0.50) ** 2)
    iris_glaze = (
        smoothstep(1.02, 0.68, r_inner)
        * smoothstep(0.72, 1.05, r_pup)
        * smoothstep(0.06, 0.46, dy)
        * eye_m
    )
    glaze_lum = 136.0 if arcane_glow else 124.0
    rgb = (
        rgb * (1.0 - iris_glaze[..., None] * (0.70 if arcane_glow else 0.64))
        + np.array([glaze_lum, glaze_lum * 0.97, glaze_lum * 0.94])
        * (iris_glaze[..., None] * (0.70 if arcane_glow else 0.64))
    )

    # Crisp warm-cream pinprick glint (kept below pure #FFFFFF).
    g1 = np.sqrt(((dx + 0.26) / 0.24) ** 2 + ((dy + 0.28 - top_trim * 0.30) / 0.22) ** 2)
    glint1 = smoothstep(1.0, 0.30, g1) * 0.94 * eye_m
    rgb = rgb * (1.0 - glint1[..., None]) + WARM_GLINT_RGB * glint1[..., None]

    patch = np.zeros((y1 - y0, x1 - x0, 4), dtype=np.uint8)
    patch[..., :3] = np.clip(rgb * (0.97 + 0.06 * g[..., None]), 0, 255).astype(np.uint8)
    patch[..., 3] = np.clip(eye_m * 255.0, 0, 255).astype(np.uint8)
    tile.alpha_composite(Image.fromarray(patch, "RGBA"), dest=(x0, y0))

    m_arr = np.asarray(mask, dtype=np.uint8).copy()
    iris_w = iris_glaze * (1.0 - glint1 * 0.94) * 0.88
    m_arr[y0:y1, x0:x1, 0] = np.maximum(
        m_arr[y0:y1, x0:x1, 0], np.clip(iris_w * 255.0, 0, 255).astype(np.uint8)
    )
    if arcane_glow:
        glow_ring = smoothstep(0.95, 0.45, r) * eye_m * (1.0 - glint1 * 0.5) * 0.78
        m_arr[y0:y1, x0:x1, 2] = np.maximum(
            m_arr[y0:y1, x0:x1, 2], np.clip(glow_ring * 255.0, 0, 255).astype(np.uint8)
        )
    m_arr[y0:y1, x0:x1, 3] = 255
    mask.paste(Image.fromarray(m_arr, "RGBA"))


def _paint_minimal_mouth(tile: Image.Image, expr_id: str, my: float):
    mx = TS * 0.500
    ink = (66, 34, 28, 242)
    if expr_id in ("idle", "blink_wave"):
        hw = 78.0
        pts = [(mx - hw, my - 7.0), (mx, my + 18.0), (mx + hw, my - 7.0)]
        draw_stroke(tile, pts, [7.5, 13.0, 13.5, 13.0, 7.5], ink, steps=64, dry_brush=0.10, softness=1.1)
    elif expr_id == "combat":
        hw = 72.0
        pts = [(mx - hw, my + 4.0), (mx, my - 4.0), (mx + hw, my + 4.0)]
        draw_stroke(tile, pts, [7.0, 13.0, 13.0, 13.0, 7.0], ink, steps=60, dry_brush=0.10, softness=1.0)
    elif expr_id == "attack":
        hw, hh = 96.0, 62.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        top_pts = [eval_quad((mx - hw, my + 4), (mx, my - hh * 0.65), (mx + hw, my + 4), i / 24.0) for i in range(25)]
        bot_pts = [eval_quad((mx + hw, my + 4), (mx, my + hh * 0.92), (mx - hw, my + 4), i / 24.0) for i in range(25)]
        poly = top_pts + bot_pts
        d.polygon(poly, fill=MOUTH_INTERIOR)
        clip = Image.new("L", (TS, TS), 0)
        ImageDraw.Draw(clip).polygon(poly, fill=255)
        inner = Image.new("RGBA", (TS, TS), MOUTH_INTERIOR)
        idraw = ImageDraw.Draw(inner)
        idraw.rectangle((mx - hw, my - hh * 0.56, mx + hw, my - hh * 0.16), fill=IVORY_TEETH)
        idraw.ellipse((mx - hw * 0.52, my + hh * 0.18, mx + hw * 0.52, my + hh * 0.95), fill=MOUTH_TONGUE)
        layer.paste(inner, (0, 0), clip)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.9))
        tile.alpha_composite(layer)
        draw_stroke(tile, [(mx - hw, my + 4), (mx, my - hh * 0.65), (mx + hw, my + 4)], [6.5, 12.0, 6.5], ink, steps=72, dry_brush=0.09, softness=1.0)
        draw_stroke(tile, [(mx - hw, my + 4), (mx, my + hh * 0.92), (mx + hw, my + 4)], [5.5, 10.0, 5.5], ink, steps=72, dry_brush=0.09, softness=1.0)
    elif expr_id == "cast":
        rx, ry = 40.0, 26.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        d.ellipse((mx - rx, my - ry, mx + rx, my + ry), fill=MOUTH_INTERIOR)
        d.ellipse((mx - rx * 0.50, my + ry * 0.18, mx + rx * 0.50, my + ry * 0.88), fill=(150, 72, 68, 220))
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.9))
        tile.alpha_composite(layer)
        oval = [(mx + rx * math.cos(a), my + ry * math.sin(a)) for a in np.linspace(0, 2 * math.pi, 37)]
        draw_stroke(tile, oval, [6.5, 9.0, 6.5, 9.0, 6.5], ink, steps=52, dry_brush=0.09, softness=1.0)
    elif expr_id == "hurt":
        hw = 78.0
        pts = [
            (mx - hw, my + 12.0),
            (mx - hw * 0.35, my - 10.0),
            (mx, my + 4.0),
            (mx + hw * 0.35, my - 10.0),
            (mx + hw, my + 12.0),
        ]
        draw_stroke(tile, pts, [7.0, 12.5, 12.0, 12.5, 7.0], ink, steps=64, dry_brush=0.10, softness=1.0)
    elif expr_id == "ko":
        rx, ry = 36.0, 16.0
        mx_k, my_k = mx + 2.0, my + 4.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        ImageDraw.Draw(layer).ellipse((mx_k - rx, my_k - ry, mx_k + rx, my_k + ry), fill=MOUTH_INTERIOR)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.9))
        tile.alpha_composite(layer)
        oval = [(mx_k + rx * math.cos(a), my_k + ry * math.sin(a)) for a in np.linspace(0, 2 * math.pi, 33)]
        draw_stroke(tile, oval, [5.5, 8.0, 5.5], ink, steps=48, dry_brush=0.10, softness=1.1)
    elif expr_id == "victory":
        hw, hh = 92.0, 50.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        top_pts = [eval_quad((mx - hw, my - 12), (mx, my + 2), (mx + hw, my - 12), i / 24.0) for i in range(25)]
        bot_pts = [eval_quad((mx + hw, my - 12), (mx, my + hh * 1.15), (mx - hw, my - 12), i / 24.0) for i in range(25)]
        poly = top_pts + bot_pts
        d.polygon(poly, fill=MOUTH_INTERIOR)
        clip = Image.new("L", (TS, TS), 0)
        ImageDraw.Draw(clip).polygon(poly, fill=255)
        inner = Image.new("RGBA", (TS, TS), MOUTH_INTERIOR)
        idraw = ImageDraw.Draw(inner)
        idraw.rectangle((mx - hw, my - 18, mx + hw, my + 10), fill=IVORY_TEETH)
        idraw.ellipse((mx - hw * 0.54, my + hh * 0.34, mx + hw * 0.54, my + hh * 1.10), fill=MOUTH_TONGUE)
        layer.paste(inner, (0, 0), clip)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.9))
        tile.alpha_composite(layer)
        draw_stroke(tile, [(mx - hw - 3, my - 12), (mx, my + 2), (mx + hw + 3, my - 12)], [6.5, 11.5, 6.5], ink, steps=72, dry_brush=0.09, softness=1.0)
        draw_stroke(tile, [(mx - hw, my - 10), (mx, my + hh * 1.15), (mx + hw, my - 10)], [5.5, 9.5, 5.5], ink, steps=72, dry_brush=0.09, softness=1.0)


def build_minimal_mini_tile(lm: dict, expr_id: str):
    tile = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    mask = Image.new("RGBA", (TS, TS), (0, 0, 0, 255))
    elx = TS * lm["eye_u_left"]
    erx = TS * lm["eye_u_right"]
    ey = TS * (lm["eye_v"] + 0.008)
    by = TS * (lm["brow_v"] + 0.018)
    my = TS * (lm["mouth_v"] - 0.006)
    eye_ink = (36, 22, 18, 250)

    if expr_id == "idle":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_minimal_oval_eye(tile, mask, cx, ey, s)
        brow_l = [(elx - 90, by + 6), (elx + 2, by - 13), (elx + 92, by + 4)]
        paint_tapered_brow_pair(tile, mask, brow_l, (22.0, 34.0, 32.0, 22.0))

    elif expr_id == "combat":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_minimal_oval_eye(tile, mask, cx, ey + 4, s, rx=58.0, ry=68.0, top_trim=0.30, fierce_slant=0.22)
        brow_l = [(elx - 94, by - 10), (elx + 4, by - 2), (elx + 96, by + 24)]
        paint_tapered_brow_pair(tile, mask, brow_l, (22.0, 35.0, 34.0, 24.0))

    elif expr_id == "attack":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_minimal_oval_eye(tile, mask, cx, ey + 6, s, rx=60.0, ry=64.0, top_trim=0.40, fierce_slant=0.32)
        brow_l = [(elx - 96, by - 18), (elx + 6, by + 2), (elx + 98, by + 32)]
        paint_tapered_brow_pair(tile, mask, brow_l, (24.0, 36.0, 36.0, 26.0))

    elif expr_id == "cast":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_minimal_oval_eye(tile, mask, cx, ey - 3, s, rx=60.0, ry=76.0, arcane_glow=True)
        brow_l = [(elx - 90, by - 4), (elx, by - 28), (elx + 90, by - 6)]
        paint_tapered_brow_pair(tile, mask, brow_l, (20.0, 32.0, 30.0, 20.0))

    elif expr_id == "hurt":
        # Clean geometric squeezed wince arcs (crisp tabletop mini language).
        for cx, s in ((elx, -1), (erx, 1)):
            draw_stroke(
                tile,
                [(cx + s * 54, ey - 34), (cx - s * 46, ey + 2), (cx + s * 54, ey + 34)],
                [12.0, 22.0, 24.0, 22.0, 12.0],
                eye_ink,
                steps=56,
                dry_brush=0.08,
                softness=1.0,
            )
        brow_l = [(elx - 90, by + 20), (elx, by - 4), (elx + 92, by - 18)]
        paint_tapered_brow_pair(tile, mask, brow_l, (20.0, 32.0, 30.0, 20.0))

    elif expr_id == "ko":
        # Serene drowsy downward closed arcs (matches charming board-game pawn aesthetic).
        for cx, s in ((elx, -1), (erx, 1)):
            draw_stroke(
                tile,
                [(cx - s * 56, ey - 10), (cx, ey + 28), (cx + s * 56, ey - 8)],
                [12.0, 22.0, 24.0, 22.0, 12.0],
                eye_ink,
                steps=56,
                dry_brush=0.10,
                softness=1.1,
            )
        brow_l = [(elx - 88, by + 22), (elx, by + 6), (elx + 88, by - 2)]
        paint_tapered_brow_pair(tile, mask, brow_l, (18.0, 28.0, 26.0, 18.0))

    elif expr_id == "victory":
        # Joyful clean upward happy eye arcs.
        for cx, s in ((elx, -1), (erx, 1)):
            draw_stroke(
                tile,
                [(cx - s * 58, ey + 14), (cx, ey - 38), (cx + s * 58, ey + 14)],
                [12.0, 22.0, 24.0, 22.0, 12.0],
                eye_ink,
                steps=56,
                dry_brush=0.08,
                softness=1.0,
            )
        brow_l = [(elx - 90, by - 4), (elx, by - 26), (elx + 90, by - 6)]
        paint_tapered_brow_pair(tile, mask, brow_l, (20.0, 32.0, 30.0, 20.0))

    elif expr_id == "blink_wave":
        # Smooth relaxed closed blink arcs matching Neutral brows & mouth.
        for cx, s in ((elx, -1), (erx, 1)):
            draw_stroke(
                tile,
                [(cx - s * 56, ey - 4), (cx, ey + 26), (cx + s * 56, ey - 4)],
                [11.0, 20.0, 22.0, 20.0, 11.0],
                eye_ink,
                steps=56,
                dry_brush=0.09,
                softness=1.0,
            )
        brow_l = [(elx - 90, by + 6), (elx + 2, by - 13), (elx + 92, by + 4)]
        paint_tapered_brow_pair(tile, mask, brow_l, (22.0, 34.0, 32.0, 22.0))

    _paint_minimal_mouth(tile, expr_id, my)
    return finalize_tile(tile), mask


# =============================================================================
# STYLE 1 — Graphic Painterly Cel (Hades / Fire Emblem / BotW) on H4
# =============================================================================
def _paint_cel_eye(
    tile: Image.Image,
    mask: Image.Image,
    cx: float,
    ey: float,
    side_sign: int,
    rx: float = 122.0,
    ry: float = 74.0,
    arch_height: float = 0.88,
    bot_depth: float = 0.62,
    outer_lift: float = 0.22,
    iris_r_ratio: float = 0.82,
    iris_y_off: float = -0.12,
    fierce_tilt: float = 0.0,
    arcane_glow: bool = False,
):
    paint_soft_wash(
        tile, cx - side_sign * 4.0, ey - ry * 0.44, rx * 1.10, ry * 0.56, (124, 66, 52), 0.12, angle_deg=-side_sign * 5.0
    )

    pad = int(max(rx, ry) * 1.75)
    x0, y0 = max(0, int(cx - pad)), max(0, int(ey - pad))
    x1, y1 = min(TS, int(cx + pad)), min(TS, int(ey + pad))
    yy, xx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
    dx = (xx - cx) / rx
    dy = (yy - ey) / ry
    u_out = dx * float(side_sign)
    g = TILE_GRAIN[y0:y1, x0:x1]

    def corner_line(u):
        return -(outer_lift + fierce_tilt * 0.22) * u + 0.07 * (1.0 - u)

    def top_y(u):
        env = np.maximum(1.0 - u * u, 0.0) ** 0.68
        return corner_line(u) - arch_height * env * (1.0 + 0.12 * u) + fierce_tilt * (0.28 * (1.0 - u))

    def bot_y(u):
        env = np.maximum(1.0 - u * u, 0.0) ** 0.76
        return corner_line(u) + bot_depth * env * (1.0 - 0.08 * u)

    tc = top_y(u_out)
    bc = bot_y(u_out)
    inside_u = smoothstep(1.01, 0.94, np.abs(u_out))
    eye_open = inside_u * smoothstep(tc - 0.07, tc + 0.05, dy) * smoothstep(bc + 0.07, bc - 0.05, dy)

    lid_dist = np.maximum(dy - tc, 0.0)
    lid_shd = smoothstep(0.46, 0.24, lid_dist)
    inner_pink = smoothstep(-0.32, -0.95, u_out)
    outer_warm = smoothstep(0.48, 0.98, u_out)

    s_lit = np.array(SCLERA_CEL_LIT, dtype=np.float32)
    s_shd = np.array(SCLERA_CEL_SHD, dtype=np.float32)
    s_tear = np.array([214.0, 160.0, 146.0], dtype=np.float32)

    rgb = s_lit * (1.0 - 0.58 * lid_shd[..., None]) + s_shd * (0.58 * lid_shd[..., None])
    rgb = rgb * (1.0 - 0.38 * inner_pink[..., None]) + s_tear * (0.38 * inner_pink[..., None])
    rgb = rgb * (1.0 - 0.20 * outer_warm[..., None]) + s_shd * (0.20 * outer_warm[..., None])

    # Faceted jewel cel iris
    iris_cx = cx - side_sign * 4.0
    iris_cy = ey + ry * iris_y_off
    iris_r = ry * iris_r_ratio
    ix = (xx - iris_cx) / iris_r
    iy = (yy - iris_cy) / iris_r
    ir = np.sqrt(ix * ix + iy * iy) + (g - 0.5) * 0.012
    iris_m = smoothstep(1.02, 0.89, ir) * eye_open

    limbal = smoothstep(0.66, 0.88, ir)
    lower_jewel = smoothstep(0.02, 0.24, iy) * (1.0 - limbal)
    top_cut = smoothstep(0.08, -0.18, iy)
    iris_lum = (0.34 + 0.44 * lower_jewel) * (1.0 - 0.50 * top_cut) * (1.0 - 0.72 * limbal)
    if arcane_glow:
        iris_lum = np.clip(iris_lum + 0.22 * (1.0 - limbal), 0.0, 0.88)
    iris_rgb = np.stack([iris_lum * 255.0, iris_lum * 246.0, iris_lum * 238.0], axis=-1)
    rgb = rgb * (1.0 - iris_m[..., None]) + iris_rgb * iris_m[..., None]

    # Pupil
    pr = ir / 0.44
    pupil_m = smoothstep(1.03, 0.82, pr) * iris_m
    rgb = rgb * (1.0 - pupil_m[..., None]) + np.array([24.0, 14.0, 14.0]) * pupil_m[..., None]

    # Crisp single cel catchlight (warm cream, never #FFFFFF)
    g1 = np.sqrt(((ix + 0.34) / 0.21) ** 2 + ((iy + 0.28) / (0.21 * 0.85)) ** 2)
    glint1 = smoothstep(1.0, 0.25, g1) * 0.96 * eye_open
    rgb = rgb * (1.0 - glint1[..., None]) + WARM_GLINT_RGB * glint1[..., None]

    rgb = np.clip(rgb * (0.98 + 0.04 * g[..., None]), 0, 255)
    patch = np.zeros((y1 - y0, x1 - x0, 4), dtype=np.uint8)
    patch[..., :3] = rgb.astype(np.uint8)
    patch[..., 3] = np.clip(eye_open * 255.0, 0, 255).astype(np.uint8)
    tile.alpha_composite(Image.fromarray(patch, "RGBA"), dest=(x0, y0))

    # Write R iris tint mask + optional B Cast glow
    iris_w = iris_m * (1.0 - pupil_m) * (1.0 - glint1 * 0.96) * (1.0 - 0.55 * limbal) * 0.90
    m_arr = np.asarray(mask, dtype=np.uint8).copy()
    m_arr[y0:y1, x0:x1, 0] = np.maximum(
        m_arr[y0:y1, x0:x1, 0], np.clip(iris_w * 255.0, 0, 255).astype(np.uint8)
    )
    if arcane_glow:
        glow_w = iris_m * (1.0 - pupil_m) * 0.80
        m_arr[y0:y1, x0:x1, 2] = np.maximum(
            m_arr[y0:y1, x0:x1, 2], np.clip(glow_w * 255.0, 0, 255).astype(np.uint8)
        )
    m_arr[y0:y1, x0:x1, 3] = 255
    mask.paste(Image.fromarray(m_arr, "RGBA"))

    # Bold ink-tapered winged upper lash
    us = np.linspace(-0.98, 1.02, 37)
    upper_pts = [
        (cx + float(u) * side_sign * rx, ey + float(top_y(np.clip(u, -1.0, 1.0))) * ry + 1.0)
        for u in us
    ]
    last_x, last_y = upper_pts[-1]
    upper_pts.append((last_x + side_sign * 0.14 * rx, last_y - 0.14 * ry * 0.55))
    draw_stroke(
        tile,
        upper_pts,
        [8.0, 26.0, 36.0, 32.0, 18.0, 5.0],
        (24, 13, 12, 255),
        steps=96,
        dry_brush=0.06,
        softness=0.8,
    )

    # Sharp cel upper-lid crease
    cu = np.linspace(-0.68, 0.78, 23)
    crease_pts = [
        (cx + float(u) * side_sign * rx, ey + (float(top_y(u)) - 0.34) * ry) for u in cu
    ]
    draw_stroke(tile, crease_pts, [2.0, 5.5, 6.5, 2.0], (72, 36, 28, 178), steps=52, dry_brush=0.08, softness=1.0)

    # Crisp lower-lid rim
    lu = np.linspace(-0.24, 0.96, 21)
    lower_pts = [(cx + float(u) * side_sign * rx, ey + float(bot_y(u)) * ry + 1.5) for u in lu]
    draw_stroke(tile, lower_pts, [2.0, 5.5, 6.0, 2.5], (58, 30, 24, 185), steps=42, dry_brush=0.08, softness=1.0)


def _paint_cel_brow_pair(tile: Image.Image, mask: Image.Image, brow_poly_l, furrow: bool = False):
    brow_poly_r = mirror_pts(brow_poly_l)
    for bp in (brow_poly_l, brow_poly_r):
        draw_polygon_filled(tile, [(x, y + 4.0) for (x, y) in bp], (30, 16, 14, 185), softness=0.8, dry_brush=0.04)
        draw_polygon_filled(tile, bp, (226, 220, 212, 252), softness=0.9, dry_brush=0.08)
        draw_mask_polygon(mask, bp, 1, softness=1.2)
    if furrow:
        for sx in (-16, 16):
            draw_stroke(
                tile,
                [(TS * 0.5 + sx, TS * 0.258), (TS * 0.5 + sx * 0.85, TS * 0.295)],
                [3.0, 7.5, 2.5],
                (44, 20, 18, 205),
                steps=24,
                dry_brush=0.06,
                softness=0.8,
            )


def _paint_cel_nose_tick(tile: Image.Image, ny_tip: float, ny_base: float):
    nose_poly = [
        (TS * 0.514, ny_tip - 46.0),
        (TS * 0.538, ny_tip + 10.0),
        (TS * 0.528, ny_base - 4.0),
        (TS * 0.486, ny_base + 2.0),
        (TS * 0.480, ny_base - 10.0),
        (TS * 0.510, ny_tip + 12.0),
    ]
    draw_polygon_filled(tile, nose_poly, (98, 46, 36, 132), softness=2.0, dry_brush=0.06)
    draw_stroke(
        tile,
        [(TS * 0.486, ny_base - 6.0), (TS * 0.508, ny_base + 1.0), (TS * 0.528, ny_base - 10.0)],
        [2.5, 6.8, 2.5],
        (46, 22, 18, 210),
        steps=36,
        dry_brush=0.05,
        softness=0.8,
    )


def _paint_cel_mouth(tile: Image.Image, expr_id: str, my: float):
    mx = TS * 0.500
    ink = (32, 16, 15, 250)
    if expr_id in ("idle", "blink_wave"):
        hw = 118.0
        ulip = [
            (mx - hw * 0.88, my - 5.0),
            (mx - hw * 0.25, my - 16.0),
            (mx, my - 10.0),
            (mx + hw * 0.25, my - 16.0),
            (mx + hw * 0.88, my - 5.0),
            (mx, my + 8.0),
        ]
        draw_polygon_filled(tile, ulip, (124, 52, 46, 138), softness=1.2, dry_brush=0.06)
        mouth_pts = [
            (mx - hw, my - 7.0),
            (mx - hw * 0.35, my + 9.0),
            (mx, my + 5.0),
            (mx + hw * 0.35, my + 9.0),
            (mx + hw, my - 7.0),
        ]
        draw_stroke(tile, mouth_pts, [5.5, 11.5, 10.0, 11.5, 5.5], ink, steps=72, dry_brush=0.06, softness=0.8)
        draw_stroke(tile, [(mx - 38.0, my + 34.0), (mx, my + 40.0), (mx + 38.0, my + 34.0)], [3.0, 10.0, 3.0], (78, 36, 30, 175), steps=36, dry_brush=0.06, softness=1.2)
    elif expr_id == "combat":
        hw = 108.0
        mouth_pts = [(mx - hw, my + 6.0), (mx - hw * 0.28, my - 4.0), (mx + hw * 0.28, my - 4.0), (mx + hw, my + 6.0)]
        draw_stroke(tile, mouth_pts, [5.5, 12.0, 11.5, 5.5], ink, steps=64, dry_brush=0.06, softness=0.8)
        draw_stroke(tile, [(mx - 40.0, my + 32.0), (mx, my + 36.0), (mx + 40.0, my + 32.0)], [3.5, 11.0, 3.5], (72, 32, 28, 190), steps=36, dry_brush=0.05, softness=1.0)
    elif expr_id == "attack":
        hw, hh = 128.0, 86.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        top_pts = [eval_quad((mx - hw, my + 8), (mx, my - hh * 0.72), (mx + hw, my + 8), i / 28.0) for i in range(29)]
        bot_pts = [eval_quad((mx + hw, my + 8), (mx, my + hh * 1.00), (mx - hw, my + 8), i / 28.0) for i in range(29)]
        poly = top_pts + bot_pts
        d.polygon(poly, fill=MOUTH_INTERIOR)
        clip = Image.new("L", (TS, TS), 0)
        ImageDraw.Draw(clip).polygon(poly, fill=255)
        inner = Image.new("RGBA", (TS, TS), MOUTH_INTERIOR)
        idraw = ImageDraw.Draw(inner)
        idraw.rectangle((mx - hw, my - hh * 0.65, mx + hw, my - hh * 0.18), fill=IVORY_TEETH)
        idraw.ellipse((mx - hw * 0.56, my + hh * 0.18, mx + hw * 0.56, my + hh * 1.00), fill=MOUTH_TONGUE)
        layer.paste(inner, (0, 0), clip)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.8))
        tile.alpha_composite(layer)
        draw_stroke(tile, [(mx - hw - 4, my + 8), (mx, my - hh * 0.72), (mx + hw + 4, my + 8)], [6.5, 14.0, 6.5], ink, steps=80, dry_brush=0.05, softness=0.8)
        draw_stroke(tile, [(mx - hw, my + 8), (mx, my + hh * 1.00), (mx + hw, my + 8)], [5.5, 11.5, 5.5], ink, steps=80, dry_brush=0.05, softness=0.8)
    elif expr_id == "cast":
        rx, ry = 54.0, 22.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        d.ellipse((mx - rx, my - ry, mx + rx, my + ry), fill=MOUTH_INTERIOR)
        d.ellipse((mx - rx * 0.50, my + ry * 0.16, mx + rx * 0.50, my + ry * 0.88), fill=(148, 66, 66, 220))
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.8))
        tile.alpha_composite(layer)
        oval = [(mx + rx * math.cos(a), my + ry * math.sin(a)) for a in np.linspace(0, 2 * math.pi, 41)]
        draw_stroke(tile, oval, [5.5, 9.5, 5.5, 9.5, 5.5], ink, steps=56, dry_brush=0.05, softness=0.8)
    elif expr_id == "hurt":
        hw, hh = 104.0, 32.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        top_pts = [eval_cubic((mx - hw, my + 6), (mx - 38, my - 22), (mx + 38, my - 22), (mx + hw, my + 6), i / 28.0) for i in range(29)]
        bot_pts = [eval_cubic((mx + hw, my + 6), (mx + 42, my + hh), (mx - 42, my + hh), (mx - hw, my + 6), i / 28.0) for i in range(29)]
        d.polygon(top_pts + bot_pts, fill=IVORY_TEETH)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.8))
        tile.alpha_composite(layer)
        draw_stroke(tile, [(mx - hw * 0.80, my + 4), (mx, my - 2), (mx + hw * 0.80, my + 4)], [3.0, 5.5, 3.0], (86, 48, 44, 185), steps=40, dry_brush=0.06, softness=0.8)
        draw_stroke(tile, [(mx - hw, my + 6), (mx - 38, my - 22), (mx + 38, my - 22), (mx + hw, my + 6)], [6.0, 12.0, 12.0, 6.0], ink, steps=60, dry_brush=0.05, softness=0.8)
        draw_stroke(tile, [(mx - hw, my + 6), (mx - 42, my + hh), (mx + 42, my + hh), (mx + hw, my + 6)], [5.5, 10.5, 10.5, 5.5], ink, steps=60, dry_brush=0.05, softness=0.8)
    elif expr_id == "ko":
        rx, ry = 54.0, 18.0
        mx_k, my_k = mx + 2.0, my + 5.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        ImageDraw.Draw(layer).ellipse((mx_k - rx, my_k - ry, mx_k + rx, my_k + ry), fill=MOUTH_INTERIOR)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.9))
        tile.alpha_composite(layer)
        oval = [(mx_k + rx * math.cos(a), my_k + ry * math.sin(a)) for a in np.linspace(0, 2 * math.pi, 37)]
        draw_stroke(tile, oval, [5.0, 8.5, 5.0], ink, steps=48, dry_brush=0.06, softness=0.9)
    elif expr_id == "victory":
        hw, hh = 122.0, 68.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        top_lip = [eval_quad((mx - hw, my - 12), (mx, my + 4), (mx + hw, my - 12), i / 28.0) for i in range(29)]
        bot_lip = [eval_quad((mx + hw, my - 12), (mx, my + hh * 1.28), (mx - hw, my - 12), i / 28.0) for i in range(29)]
        poly = top_lip + bot_lip
        d.polygon(poly, fill=MOUTH_INTERIOR)
        clip = Image.new("L", (TS, TS), 0)
        ImageDraw.Draw(clip).polygon(poly, fill=255)
        inner = Image.new("RGBA", (TS, TS), MOUTH_INTERIOR)
        idraw = ImageDraw.Draw(inner)
        idraw.rectangle((mx - hw, my - 20, mx + hw, my + 14), fill=IVORY_TEETH)
        idraw.ellipse((mx - hw * 0.58, my + hh * 0.34, mx + hw * 0.58, my + hh * 1.24), fill=MOUTH_TONGUE)
        layer.paste(inner, (0, 0), clip)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.8))
        tile.alpha_composite(layer)
        draw_stroke(tile, [(mx - hw - 4, my - 12), (mx, my + 4), (mx + hw + 4, my - 12)], [6.5, 13.0, 6.5], ink, steps=80, dry_brush=0.05, softness=0.8)
        draw_stroke(tile, [(mx - hw, my - 10), (mx, my + hh * 1.28), (mx + hw, my - 10)], [5.5, 10.0, 5.5], (72, 34, 30, 235), steps=80, dry_brush=0.05, softness=0.8)


def build_graphic_cel_tile(lm: dict, expr_id: str):
    tile = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    mask = Image.new("RGBA", (TS, TS), (0, 0, 0, 255))
    elx = TS * lm["eye_u_left"]
    erx = TS * lm["eye_u_right"]
    ey = TS * lm["eye_v"]
    by = TS * (lm["brow_v"] + 0.015)
    ny_tip = TS * lm["nose_tip_v"]
    ny_base = TS * lm["nose_base_v"]
    my = TS * lm["mouth_v"]
    lash_ink = (24, 13, 12, 255)

    _paint_cel_nose_tick(tile, ny_tip, ny_base)

    if expr_id == "idle":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_cel_eye(tile, mask, cx, ey, s)
        brow_l = [
            (elx - 130, by + 20),
            (elx - 42, by - 26),
            (elx + 108, by - 2),
            (elx + 116, by + 32),
            (elx - 36, by + 4),
        ]
        _paint_cel_brow_pair(tile, mask, brow_l)

    elif expr_id == "combat":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_cel_eye(tile, mask, cx, ey + 6, s, ry=64.0, arch_height=0.78, bot_depth=0.58, fierce_tilt=0.45)
        brow_l = [
            (elx - 130, by - 6),
            (elx - 32, by - 24),
            (elx + 114, by + 10),
            (elx + 110, by + 38),
            (elx - 30, by + 4),
        ]
        _paint_cel_brow_pair(tile, mask, brow_l, furrow=True)

    elif expr_id == "attack":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_cel_eye(tile, mask, cx, ey + 6, s, ry=65.0, arch_height=0.78, bot_depth=0.60, fierce_tilt=0.52)
        brow_l = [
            (elx - 132, by - 16),
            (elx - 28, by - 28),
            (elx + 116, by + 18),
            (elx + 112, by + 44),
            (elx - 26, by + 2),
        ]
        _paint_cel_brow_pair(tile, mask, brow_l, furrow=True)

    elif expr_id == "cast":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_cel_eye(tile, mask, cx, ey - 2, s, ry=78.0, arch_height=0.92, bot_depth=0.66, arcane_glow=True)
        brow_l = [
            (elx - 128, by + 6),
            (elx - 34, by - 42),
            (elx + 106, by - 14),
            (elx + 112, by + 16),
            (elx - 30, by - 12),
        ]
        _paint_cel_brow_pair(tile, mask, brow_l)

    elif expr_id == "hurt":
        # Taut squeezed graphic cel eyelids with crisp outer crow's-feet ticks (Hades / Fire Emblem).
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx, ey + 2, 110, 44, (112, 60, 48), 0.18)
            draw_stroke(
                tile,
                [(cx - s * 86, ey + 10), (cx - s * 10, ey - 14), (cx + s * 96, ey + 6)],
                [9.0, 22.0, 26.0, 18.0, 8.0],
                lash_ink,
                steps=64,
                dry_brush=0.06,
                softness=0.8,
            )
            draw_stroke(
                tile,
                [(cx - s * 64, ey - 20), (cx, ey - 28), (cx + s * 74, ey - 14)],
                [3.0, 7.5, 3.0],
                (72, 36, 28, 170),
                steps=44,
                dry_brush=0.08,
                softness=1.2,
            )
            draw_stroke(tile, [(cx + s * 80, ey + 2), (cx + s * 116, ey - 12)], [3.5, 6.5, 2.0], (56, 26, 22, 200), steps=20, dry_brush=0.06, softness=0.8)
            draw_stroke(tile, [(cx + s * 78, ey + 14), (cx + s * 114, ey + 26)], [3.0, 5.5, 2.0], (56, 26, 22, 185), steps=20, dry_brush=0.06, softness=0.8)
        brow_l = [
            (elx - 124, by + 30),
            (elx - 24, by - 8),
            (elx + 110, by - 28),
            (elx + 114, by + 2),
            (elx - 20, by + 18),
        ]
        _paint_cel_brow_pair(tile, mask, brow_l, furrow=True)

    elif expr_id == "ko":
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx, ey + 8, 106, 44, (104, 58, 56), 0.24)
            draw_stroke(
                tile,
                [(cx - s * 96, ey - 8), (cx, ey + 26), (cx + s * 106, ey - 10)],
                [10.0, 24.0, 28.0, 22.0, 8.0],
                lash_ink,
                steps=64,
                dry_brush=0.07,
                softness=0.9,
            )
        brow_l = [
            (elx - 124, by + 34),
            (elx - 32, by + 4),
            (elx + 106, by - 8),
            (elx + 110, by + 18),
            (elx - 28, by + 26),
        ]
        _paint_cel_brow_pair(tile, mask, brow_l)

    elif expr_id == "victory":
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx, ey + 10, 100, 36, (132, 70, 56), 0.16)
            pts = [
                (cx - s * 98, ey + 14),
                (cx - s * 12, ey - 42),
                (cx + s * 32, ey - 40),
                (cx + s * 106, ey + 8),
                (cx + s * 124, ey - 6),
            ]
            draw_stroke(tile, pts, [9.0, 24.0, 30.0, 24.0, 10.0], lash_ink, steps=68, dry_brush=0.06, softness=0.8)
            draw_stroke(tile, [(cx - s * 62, ey + 26), (cx, ey + 16), (cx + s * 66, ey + 24)], [2.5, 6.0, 2.5], (88, 46, 36, 150), steps=36, dry_brush=0.08, softness=1.2)
        brow_l = [
            (elx - 128, by + 4),
            (elx - 36, by - 40),
            (elx + 106, by - 14),
            (elx + 112, by + 16),
            (elx - 32, by - 10),
        ]
        _paint_cel_brow_pair(tile, mask, brow_l)

    elif expr_id == "blink_wave":
        for cx, s in ((elx, -1), (erx, 1)):
            pts = [
                (cx - s * 96, ey - 6),
                (cx - s * 10, ey + 30),
                (cx + s * 30, ey + 26),
                (cx + s * 108, ey - 10),
                (cx + s * 124, ey - 18),
            ]
            draw_stroke(tile, pts, [8.0, 22.0, 28.0, 20.0, 7.0], lash_ink, steps=68, dry_brush=0.06, softness=0.8)
        brow_l = [
            (elx - 130, by + 20),
            (elx - 42, by - 26),
            (elx + 108, by - 2),
            (elx + 116, by + 32),
            (elx - 36, by + 4),
        ]
        _paint_cel_brow_pair(tile, mask, brow_l)

    _paint_cel_mouth(tile, expr_id, my)
    return finalize_tile(tile), mask


# =============================================================================
# STYLE 2 — Sculpted Iconic (Ashen / Monument Valley / DorfRomantik) on H4
# =============================================================================
def build_sculpted_iconic_tile(lm: dict, expr_id: str):
    tile = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    mask = Image.new("RGBA", (TS, TS), (0, 0, 0, 255))
    elx = TS * lm["eye_u_left"]
    erx = TS * lm["eye_u_right"]
    ey = TS * lm["eye_v"]
    by = TS * (lm["brow_v"] + 0.016)
    ny_tip = TS * lm["nose_tip_v"]
    ny_base = TS * lm["nose_base_v"]
    my = TS * lm["mouth_v"]
    mx = TS * 0.500

    # Sculpted nose shadow wedge reinforcing H4's carved planar nose across all 8 expressions
    paint_soft_wash(tile, mx, ny_base - 6.0, 46.0, 18.0, (96, 50, 40), 0.36, falloff_pow=1.5)
    paint_soft_wash(tile, TS * 0.526, (ey + ny_tip) * 0.5 + 20.0, 16.0, 56.0, (112, 62, 50), 0.14, angle_deg=7.0, falloff_pow=1.7)

    # Velvety orbital gouache washes + expressive serene brow posture & mouth planes
    if expr_id == "idle":
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx - s * 14.0, ey + 2.0, 152.0, 102.0, (98, 50, 42), 0.38, angle_deg=-s * 7.0, falloff_pow=1.85)
            paint_soft_wash(tile, cx - s * 20.0, ey - 38.0, 106.0, 50.0, (74, 36, 30), 0.32, angle_deg=-s * 5.0, falloff_pow=1.70)
        brow_l = [(elx - 104, by + 15), (elx - 12, by - 12), (elx + 98, by + 10)]
        paint_tapered_brow_pair(tile, mask, brow_l, (13.0, 28.0, 30.0, 20.0), shadow_alpha=0.12, dry_brush=0.16, softness=2.0)
        paint_soft_wash(tile, mx, my + 4.0, 94.0, 16.0, (158, 80, 68), 0.22, falloff_pow=1.7)
        draw_stroke(tile, [(mx - 68.0, my - 3.0), (mx, my + 10.0), (mx + 68.0, my - 3.0)], [2.5, 5.5, 6.0, 5.5, 2.5], (102, 52, 44, 130), steps=56, dry_brush=0.20, softness=2.8)
        paint_soft_wash(tile, mx, my + 36.0, 62.0, 15.0, (92, 48, 40), 0.26, falloff_pow=1.6)

    elif expr_id == "combat":
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx - s * 14.0, ey + 2.0, 154.0, 96.0, (86, 42, 36), 0.46, angle_deg=-s * 10.0, falloff_pow=1.75)
            paint_soft_wash(tile, cx - s * 18.0, ey - 32.0, 112.0, 48.0, (60, 28, 24), 0.44, angle_deg=-s * 12.0, falloff_pow=1.60)
        paint_soft_wash(tile, mx, by + 44.0, 38.0, 32.0, (86, 42, 34), 0.26, falloff_pow=1.6)
        brow_l = [(elx - 106, by - 4), (elx - 6, by - 4), (elx + 104, by + 26)]
        paint_tapered_brow_pair(tile, mask, brow_l, (15.0, 30.0, 32.0, 22.0), shadow_alpha=0.14, dry_brush=0.16, softness=1.9)
        paint_soft_wash(tile, mx, my + 4.0, 88.0, 14.0, (142, 70, 60), 0.24, falloff_pow=1.7)
        draw_stroke(tile, [(mx - 64.0, my + 4.0), (mx, my - 2.0), (mx + 64.0, my + 4.0)], [3.0, 6.5, 6.5, 6.5, 3.0], (90, 44, 38, 155), steps=56, dry_brush=0.18, softness=2.4)
        paint_soft_wash(tile, mx, my + 34.0, 64.0, 16.0, (86, 42, 36), 0.30, falloff_pow=1.55)

    elif expr_id == "attack":
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx - s * 14.0, ey + 2.0, 156.0, 94.0, (78, 36, 32), 0.50, angle_deg=-s * 12.0, falloff_pow=1.70)
            paint_soft_wash(tile, cx - s * 18.0, ey - 30.0, 114.0, 50.0, (54, 24, 22), 0.48, angle_deg=-s * 14.0, falloff_pow=1.55)
        paint_soft_wash(tile, mx, by + 48.0, 42.0, 34.0, (76, 36, 30), 0.32, falloff_pow=1.55)
        brow_l = [(elx - 108, by - 14), (elx - 4, by + 2), (elx + 106, by + 34)]
        paint_tapered_brow_pair(tile, mask, brow_l, (16.0, 32.0, 34.0, 24.0), shadow_alpha=0.16, dry_brush=0.16, softness=1.9)
        # Sculpted open war-cry shadow plane (feathered gouache arc, zero cartoon teeth)
        paint_soft_wash(tile, mx, my + 8.0, 88.0, 38.0, (66, 30, 28), 0.66, falloff_pow=1.55)
        draw_stroke(tile, [(mx - 74.0, my + 2.0), (mx, my - 18.0), (mx + 74.0, my + 2.0)], [3.0, 7.0, 3.0], (78, 36, 32, 165), steps=48, dry_brush=0.18, softness=2.6)
        paint_soft_wash(tile, mx, my + 46.0, 64.0, 15.0, (84, 42, 36), 0.28, falloff_pow=1.6)

    elif expr_id == "cast":
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx - s * 14.0, ey, 150.0, 104.0, (92, 48, 44), 0.36, angle_deg=-s * 6.0, falloff_pow=1.80)
            paint_soft_wash(tile, cx - s * 16.0, ey - 24.0, 92.0, 46.0, (196, 188, 180), 0.26, angle_deg=-s * 4.0, falloff_pow=1.70)
            # Subtle mystical orbital B-channel arcane glow ONLY on Cast tile (3,0)!
            paint_mask_wash(mask, cx - s * 12.0, ey - 10.0, 82.0, 46.0, 2, peak=0.72, falloff_pow=1.7)
        brow_l = [(elx - 104, by + 2), (elx - 10, by - 28), (elx + 98, by - 4)]
        paint_tapered_brow_pair(tile, mask, brow_l, (13.0, 27.0, 28.0, 19.0), shadow_alpha=0.10, dry_brush=0.16, softness=2.0)
        paint_soft_wash(tile, mx, my + 4.0, 52.0, 26.0, (76, 36, 34), 0.50, falloff_pow=1.55)
        paint_soft_wash(tile, mx, my + 38.0, 58.0, 14.0, (92, 48, 40), 0.22, falloff_pow=1.65)

    elif expr_id == "hurt":
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx - s * 10.0, ey + 4.0, 138.0, 74.0, (90, 44, 38), 0.48, angle_deg=s * 8.0, falloff_pow=1.65)
            draw_stroke(tile, [(cx - s * 62, ey + 8), (cx, ey - 8), (cx + s * 66, ey + 10)], [3.0, 8.0, 3.0], (86, 42, 36, 150), steps=44, dry_brush=0.22, softness=3.2)
        brow_l = [(elx - 102, by + 26), (elx - 6, by + 2), (elx + 100, by - 14)]
        paint_tapered_brow_pair(tile, mask, brow_l, (14.0, 28.0, 30.0, 20.0), shadow_alpha=0.12, dry_brush=0.18, softness=2.0)
        draw_stroke(tile, [(mx - 68.0, my + 10.0), (mx - 22.0, my - 6.0), (mx + 22.0, my - 6.0), (mx + 68.0, my + 10.0)], [3.0, 7.0, 7.0, 3.0], (94, 48, 42, 165), steps=56, dry_brush=0.20, softness=2.6)
        paint_soft_wash(tile, mx, my + 36.0, 62.0, 14.0, (90, 46, 38), 0.24, falloff_pow=1.65)

    elif expr_id == "ko":
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx - s * 12.0, ey + 10.0, 150.0, 96.0, (82, 44, 48), 0.48, angle_deg=s * 6.0, falloff_pow=1.75)
        brow_l = [(elx - 100, by + 26), (elx - 8, by + 8), (elx + 96, by)]
        paint_tapered_brow_pair(tile, mask, brow_l, (12.0, 25.0, 26.0, 18.0), shadow_alpha=0.10, dry_brush=0.18, softness=2.2)
        paint_soft_wash(tile, mx + 2.0, my + 6.0, 50.0, 22.0, (78, 40, 40), 0.46, falloff_pow=1.55)

    elif expr_id == "victory":
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx - s * 14.0, ey - 8.0, 146.0, 86.0, (104, 54, 44), 0.32, angle_deg=-s * 6.0, falloff_pow=1.85)
            paint_soft_wash(tile, cx - s * 8.0, ey + 64.0, 98.0, 44.0, (186, 88, 72), 0.22, falloff_pow=1.75)
        brow_l = [(elx - 104, by + 2), (elx - 12, by - 26), (elx + 98, by - 4)]
        paint_tapered_brow_pair(tile, mask, brow_l, (13.0, 27.0, 28.0, 19.0), shadow_alpha=0.10, dry_brush=0.16, softness=2.0)
        paint_soft_wash(tile, mx, my + 6.0, 102.0, 22.0, (168, 82, 70), 0.30, falloff_pow=1.60)
        draw_stroke(tile, [(mx - 84.0, my - 10.0), (mx, my + 24.0), (mx + 84.0, my - 10.0)], [3.0, 7.0, 7.5, 7.0, 3.0], (96, 48, 40, 155), steps=60, dry_brush=0.18, softness=2.5)
        paint_soft_wash(tile, mx, my + 42.0, 62.0, 14.0, (92, 48, 40), 0.22, falloff_pow=1.65)

    elif expr_id == "blink_wave":
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx - s * 14.0, ey + 6.0, 152.0, 102.0, (96, 48, 40), 0.42, angle_deg=-s * 7.0, falloff_pow=1.80)
            paint_soft_wash(tile, cx - s * 16.0, ey + 14.0, 96.0, 36.0, (78, 38, 32), 0.24, angle_deg=-s * 4.0, falloff_pow=1.70)
        brow_l = [(elx - 104, by + 15), (elx - 12, by - 12), (elx + 98, by + 10)]
        paint_tapered_brow_pair(tile, mask, brow_l, (13.0, 28.0, 30.0, 20.0), shadow_alpha=0.12, dry_brush=0.16, softness=2.0)
        paint_soft_wash(tile, mx, my + 4.0, 94.0, 16.0, (158, 80, 68), 0.22, falloff_pow=1.7)
        draw_stroke(tile, [(mx - 68.0, my - 3.0), (mx, my + 10.0), (mx + 68.0, my - 3.0)], [2.5, 5.5, 6.0, 5.5, 2.5], (102, 52, 44, 130), steps=56, dry_brush=0.20, softness=2.8)
        paint_soft_wash(tile, mx, my + 36.0, 62.0, 15.0, (92, 48, 40), 0.26, falloff_pow=1.6)

    return finalize_tile(tile), mask


BUILDERS = {
    "minimal_mini": build_minimal_mini_tile,
    "graphic_cel": build_graphic_cel_tile,
    "sculpted_iconic": build_sculpted_iconic_tile,
}


def _srgb_to_lin(c: np.ndarray) -> np.ndarray:
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def _lin_to_srgb(c: np.ndarray) -> np.ndarray:
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * (c ** (1.0 / 2.4)) - 0.055)


def save_preview(atlas_small: Image.Image, mask_small: Image.Image, preview_path: str, label: str):
    os.makedirs(os.path.dirname(os.path.abspath(preview_path)), exist_ok=True)
    out_w, out_h = atlas_small.size
    a_np = np.asarray(atlas_small, dtype=np.float32) / 255.0
    m_np = np.asarray(mask_small, dtype=np.float32) / 255.0
    skin_lin = _srgb_to_lin(np.array([0.878, 0.682, 0.533], dtype=np.float32))
    eye_lin = _srgb_to_lin(np.array([0.176, 0.482, 0.878], dtype=np.float32))
    brow_lin = _srgb_to_lin(np.array([0.36, 0.23, 0.13], dtype=np.float32))

    luma_w = np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    ilum = float(np.dot(eye_lin, luma_w))
    eye_sat = np.maximum(ilum + (eye_lin - ilum) * 1.24, 0.0)

    art = _srgb_to_lin(a_np[..., :3])
    rm, gm, bm = m_np[..., 0:1], m_np[..., 1:2], m_np[..., 2:3]
    art = art * (1.0 - rm) + (art * eye_sat * 1.68) * rm
    art = art * (1.0 - gm) + (art * brow_lin * 1.32) * gm
    alpha = a_np[..., 3:4]
    comp = skin_lin * (1.0 - alpha) + art * alpha
    comp = comp + eye_lin * bm * 0.85 * alpha * 0.52

    prev_img = Image.fromarray(
        np.clip(_lin_to_srgb(comp) * 255.0, 0, 255).astype(np.uint8), "RGB"
    ).resize((1536, 768), Image.Resampling.LANCZOS)
    pd = ImageDraw.Draw(prev_img)
    cw, ch = 384, 384
    for col in range(1, COLS):
        pd.line([(col * cw, 0), (col * cw, ch * 2)], fill=(90, 70, 60), width=2)
    pd.line([(0, ch), (cw * 4, ch)], fill=(90, 70, 60), width=2)
    for expr_id, col, row in LAYOUT:
        x0, y0 = col * cw + 10, row * ch + 8
        pd.rectangle((x0 - 4, y0 - 2, x0 + 240, y0 + 22), fill=(32, 24, 22))
        pd.text((x0, y0), f"({col},{row}) {expr_id.upper()} | {label}", fill=(246, 238, 224))
    prev_img.save(preview_path, "JPEG", quality=86)
    print(f"[atlas] Saved preview {preview_path} ({os.path.getsize(preview_path) // 1024} KB)")


def generate_style(style_id: str, label: str, atlas_path: str, mask_path: str, lm: dict, preview_dir: str):
    builder = BUILDERS[style_id]
    full_atlas = Image.new("RGBA", (TS * COLS, TS * ROWS), (0, 0, 0, 0))
    full_mask = Image.new("RGBA", (TS * COLS, TS * ROWS), (0, 0, 0, 255))

    for expr_id, col, row in LAYOUT:
        tile, mask = builder(lm, expr_id)
        full_atlas.paste(tile, (col * TS, row * TS))
        full_mask.paste(mask, (col * TS, row * TS))

    atlas_small = downsample_atlas_clean(full_atlas, 2048, 1024)
    mask_small = downsample_mask_clean(full_mask, 2048, 1024)

    os.makedirs(os.path.dirname(os.path.abspath(atlas_path)), exist_ok=True)
    os.makedirs(os.path.dirname(os.path.abspath(mask_path)), exist_ok=True)
    atlas_small.save(atlas_path, "PNG")
    mask_small.save(mask_path, "PNG")
    print(
        f"[atlas] {style_id}: atlas={os.path.basename(atlas_path)} ({os.path.getsize(atlas_path) // 1024} KB), "
        f"mask={os.path.basename(mask_path)} ({os.path.getsize(mask_path) // 1024} KB)"
    )

    if preview_dir:
        save_preview(
            atlas_small,
            mask_small,
            os.path.join(preview_dir, f"preview_{style_id}_8expr.jpg"),
            style_id,
        )


def main():
    args = parse_args()
    lm = load_landmarks(args.landmarks)
    for style_id, label, atlas_path, mask_path in STYLE_OUTPUTS:
        if args.style != "all" and args.style != style_id:
            continue
        generate_style(style_id, label, atlas_path, mask_path, lm, args.preview_dir)


if __name__ == "__main__":
    main()
