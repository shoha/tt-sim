"""Generate all 3 production 2x-supersampled H4 2D gouache face atlases + R/G/B masks for tt-sim.

Reads exact H4 Planar Tabletop UV2 landmarks from tools/artist_guides/h4_face_uv2_landmarks.json
and outputs 3 artist-editable 2048x1024 RGBA (4x2 grid of 512x512 tiles) atlas/mask pairs:

  Layer 0 — minimal_mini (DEFAULT — Minimalist Tabletop Mini, For The King / Tunic):
    - assets/materials/face_atlas_2d.png
    - assets/materials/face_atlas_2d_mask.png
    Hand-painted subtly tapered dark espresso/walnut ovals with soft upper-lash cap, warm subtle
    lower-rim eye_color sheen (zero white sclera), warm cream gouache catchlight dab, tapered
    gouache brush-stroke brows, warm softly upturned Neutral smile with delicate under-lip tint,
    subtle nose warmth, and lively personality across all 8 expressions.

  Layer 1 — graphic_cel (Graphic Painterly Cel, Hades / Fire Emblem / BotW):
    - assets/materials/face_atlas_2d_graphic_cel.png
    - assets/materials/face_atlas_2d_graphic_cel_mask.png
    Calligraphic thick-to-thin winged upper lash lines, warm parchment sclera with soft upper-lid
    cast shadow band, lush multi-layered painted irises (limbal ring, rich eye_color mid-iris,
    upper-lid shadow, luminous lower crescent, crisp pupil, warm gouache dab), delicate lower-lash
    suggestion, bold tapered illustrated brows, refined triangular painterly nose-base shadow
    aligned to H4's wedge nose, and charismatic hand-inked lips across all 8 expressions.

  Layer 2 — sculpted_iconic (Hand-Inked Carved Figurine / Storybook Woodblock Mini):
    - assets/materials/face_atlas_2d_sculpted_iconic.png
    - assets/materials/face_atlas_2d_sculpted_iconic_mask.png
    Crisp hand-inked dark expressive almond/crescent eye silhouettes with subtle warm matte iris
    tint & tiny warm upper-corner glint nestled inside a velvety sculpted warm-umber orbital
    socket shadow (rich & legible on Fair, #6b412a Deep Brown, & #9bb4a0 Cool Sage), confident
    calligraphic tapered brows, crisp carved nose-base ink accent, serene expressive mouth,
    unmistakable radiant glowing CAST eyes, and crystal-clear 8-expression storytelling.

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
        "Hand-Inked Carved Figurine (H4)",
        os.path.join(MATERIALS_DIR, "face_atlas_2d_sculpted_iconic.png"),
        os.path.join(MATERIALS_DIR, "face_atlas_2d_sculpted_iconic_mask.png"),
    ),
]

# Warm parchment cream glint & sclera (strictly below pure #FFFFFF so highlights read matte gouache).
WARM_GLINT_RGB = np.array([248.0, 237.0, 216.0], dtype=np.float32)
SCLERA_CEL_LIT = (242, 234, 220)
SCLERA_CEL_SHD = (158, 128, 122)
IVORY_TEETH = (238, 227, 206, 255)
MOUTH_INTERIOR = (68, 26, 28, 255)
MOUTH_TONGUE = (162, 72, 66, 255)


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
        sub = max(int(math.hypot(b[0] - a[0], b[1] - a[1]) / 1.4), 2)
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
    # Strictly enforce zero R/G cross-bleed after downsampling (keeps BC7 blocks 100% clean).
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
    softness=1.3,
    wobble=0.028,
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
        r = max(w * 0.5, 0.7)
        d.ellipse((x - r, y - r, x + r, y + r), fill=(255, 255, 255, 255))
    if softness > 0.2:
        tmp = tmp.filter(ImageFilter.GaussianBlur(radius=softness))
    mask = np.asarray(tmp, dtype=np.float32)[..., 3] / 255.0
    if dry_brush > 0.0:
        support = smoothstep(0.02, 0.16, mask)
        edge = smoothstep(0.10, 0.76, mask + (TILE_GRAIN - 0.5) * dry_brush)
        mask = np.clip(
            support * edge * (1.0 - dry_brush * 0.14 + dry_brush * 0.28 * TILE_GRAIN), 0.0, 1.0
        )
    col = np.array(color_rgba[:3], dtype=np.float32)
    rgb = np.clip(col[None, None, :] * (0.94 + 0.12 * TILE_GRAIN[..., None]), 0.0, 255.0)
    alpha = mask * (color_rgba[3] / 255.0)
    patch = np.zeros((TS, TS, 4), dtype=np.uint8)
    patch[..., :3] = rgb.astype(np.uint8)
    patch[..., 3] = np.clip(alpha * 255.0, 0, 255).astype(np.uint8)
    layer_rgba.alpha_composite(Image.fromarray(patch, "RGBA"))


def draw_polygon_filled(layer_rgba: Image.Image, poly_pts, color_rgba, softness=1.1, dry_brush=0.09):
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


def draw_mask_polygon(mask_rgba: Image.Image, poly_pts, channel: int, softness=1.6):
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


def draw_mask_stroke(mask_rgba: Image.Image, pts, widths, channel: int, steps=110, softness=1.6):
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
    tile: Image.Image,
    mask: Image.Image,
    left_pts_outer_to_inner,
    widths_outer_to_inner,
    shadow_alpha=0.10,
    dry_brush=0.11,
    softness=1.0,
    under_ink_alpha=0.0,
):
    """Paints symmetrical gouache tapered brows (left_pts run outer tail -> arch -> full inner head)."""
    right_pts = mirror_pts(left_pts_outer_to_inner)
    if shadow_alpha > 0.005:
        for pts in (left_pts_outer_to_inner, right_pts):
            draw_stroke(
                tile,
                [(x, y + 6.5) for (x, y) in pts],
                [w * 1.15 for w in widths_outer_to_inner],
                (64, 30, 24, int(255 * shadow_alpha)),
                steps=84,
                dry_brush=0.14,
                softness=6.0,
                wobble=0.02,
            )
    if under_ink_alpha > 0.005:
        for pts in (left_pts_outer_to_inner, right_pts):
            draw_stroke(
                tile,
                [(x, y + 3.8) for (x, y) in pts],
                [w * 0.92 for w in widths_outer_to_inner],
                (28, 14, 12, int(255 * under_ink_alpha)),
                steps=96,
                dry_brush=0.08,
                softness=0.9,
                wobble=0.02,
            )
    for pts in (left_pts_outer_to_inner, right_pts):
        # Main gouache brushstroke body (tinted via G mask by recipe hair/brow color)
        draw_stroke(
            tile,
            pts,
            widths_outer_to_inner,
            (226, 218, 208, 252),
            steps=104,
            dry_brush=dry_brush,
            softness=softness,
            wobble=0.026,
        )
        # Subtle sunlit upper-edge gouache bristle lift for organic painted sheen
        draw_stroke(
            tile,
            [(x, y - 2.4) for (x, y) in pts],
            [w * 0.44 for w in widths_outer_to_inner],
            (244, 236, 226, 165),
            steps=104,
            dry_brush=dry_brush,
            softness=softness,
            wobble=0.018,
        )
        draw_mask_stroke(
            mask, pts, [w * 1.22 for w in widths_outer_to_inner], 1, steps=104, softness=1.6
        )


def paint_curved_brow_polygon_pair(
    tile: Image.Image,
    mask: Image.Image,
    upper_pts_l,
    lower_pts_l,
    furrow: bool = False,
    shadow_alpha: float = 0.14,
):
    """Paints calligraphic curved-edge hero brows (smooth Bezier top/bottom -> sharp tapered outer tail)."""
    top_l = sample_curve(upper_pts_l, 40)
    bot_l = list(reversed(sample_curve(lower_pts_l, 40)))
    poly_l = top_l + bot_l
    poly_r = mirror_pts(poly_l)
    for bp in (poly_l, poly_r):
        if shadow_alpha > 0.005:
            draw_polygon_filled(
                tile,
                [(x, y + 6.5) for (x, y) in bp],
                (62, 28, 24, int(255 * shadow_alpha)),
                softness=5.0,
                dry_brush=0.10,
            )
        # Crisp dark ink underside grounding line (gives Hades / Fire Emblem graphic bite)
        draw_polygon_filled(
            tile,
            [(x, y + 3.4) for (x, y) in bp],
            (26, 13, 12, 210),
            softness=0.8,
            dry_brush=0.05,
        )
        draw_polygon_filled(tile, bp, (228, 221, 212, 253), softness=0.85, dry_brush=0.08)
        draw_mask_polygon(mask, bp, 1, softness=1.2)
    if furrow:
        for sx in (-16, 16):
            draw_stroke(
                tile,
                [(TS * 0.5 + sx, TS * 0.252), (TS * 0.5 + sx * 0.78, TS * 0.296)],
                [3.2, 8.2, 2.2],
                (38, 18, 15, 215),
                steps=28,
                dry_brush=0.07,
                softness=0.8,
            )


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
    rx: float = 64.0,
    ry: float = 78.0,
    top_trim: float = 0.0,
    fierce_slant: float = 0.0,
    arcane_glow: bool = False,
):
    """Hand-painted subtly tapered dark espresso/walnut oval with a snug velvety upper-lash cap,
    warm lower-rim eye_color sheen (zero white sclera), and juicy warm-cream gouache catchlight."""
    # Whisper-soft skin-integration shadow cradling the painted miniature eye.
    paint_soft_wash(
        tile, cx, ey + ry * 0.26, rx * 1.36, ry * 0.90, (66, 30, 24), 0.12, falloff_pow=2.0
    )

    pad = int(max(rx, ry) * 1.75)
    x0, y0 = max(0, int(cx - pad)), max(0, int(ey - pad))
    x1, y1 = min(TS, int(cx + pad)), min(TS, int(ey + pad))
    yy, xx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
    dx_raw = (xx - cx) / rx
    dy_raw = (yy - ey) / ry

    # Organic hand-painted taper: slightly fuller upper-outer crown, gently tapered lower cheek edge,
    # and subtle ~3.5 deg warm natural tilt so neutral eyes feel charming & alive, not rigid pills!
    tilt = 0.060 * float(side_sign)
    dx = dx_raw * math.cos(tilt) - dy_raw * math.sin(tilt)
    dy = dx_raw * math.sin(tilt) + dy_raw * math.cos(tilt)
    u_out = dx * float(side_sign)

    taper_x = 1.0 - 0.10 * np.clip(dy, -0.5, 1.0) + 0.04 * u_out * (1.0 - np.abs(dy))
    dx_t = dx / np.maximum(taper_x, 0.74)
    g = TILE_GRAIN[y0:y1, x0:x1]
    r = np.sqrt(dx_t * dx_t + dy * dy) + (g - 0.5) * 0.020

    eye_m = smoothstep(1.03, 0.85, r)
    if top_trim > 0.01 or abs(fierce_slant) > 0.01:
        lid_cut = -1.0 + top_trim - fierce_slant * u_out
        eye_m = eye_m * smoothstep(lid_cut - 0.10, lid_cut + 0.08, dy)

    # Rich hand-painted walnut-to-espresso depth (darker velvety upper cap -> warm walnut lower body)
    walnut_low = np.array([52.0, 30.0, 22.0], dtype=np.float32)
    espresso_mid = np.array([28.0, 16.0, 14.0], dtype=np.float32)
    cap_deep = np.array([15.0, 8.0, 8.0], dtype=np.float32)
    t_mid = smoothstep(0.58, -0.14, dy)
    t_cap = smoothstep(-0.06, -0.66, dy)
    rgb = walnut_low * (1.0 - t_mid[..., None]) + espresso_mid * t_mid[..., None]
    rgb = rgb * (1.0 - t_cap[..., None]) + cap_deep * t_cap[..., None]

    # Warm subtle lower-rim eye_color sheen nestled inside the dark oval (ZERO white sclera!).
    if arcane_glow:
        r_glow = np.sqrt((dx_t / 0.86) ** 2 + ((dy - 0.05) / 0.80) ** 2)
        iris_glaze = smoothstep(1.02, 0.48, r_glow) * eye_m
        glaze_lum = 204.0
        glaze_blend = 0.86
    else:
        r_inner = np.sqrt((dx_t / 0.86) ** 2 + ((dy - 0.28) / 0.62) ** 2)
        r_core = np.sqrt((dx_t / 0.48) ** 2 + ((dy + 0.12) / 0.50) ** 2)
        iris_glaze = (
            smoothstep(1.02, 0.58, r_inner)
            * smoothstep(0.66, 1.04, r_core)
            * smoothstep(0.06, 0.52, dy)
            * eye_m
        )
        glaze_lum = 166.0
        glaze_blend = 0.78

    rgb = (
        rgb * (1.0 - iris_glaze[..., None] * glaze_blend)
        + np.array([glaze_lum, glaze_lum * 0.97, glaze_lum * 0.94])
        * (iris_glaze[..., None] * glaze_blend)
    )

    # Juicy off-center warm-cream gouache catchlight dab (slightly angled hand-painted oval dab!)
    gx = (dx + 0.24) * 0.92 + (dy + 0.27 - top_trim * 0.30) * 0.38
    gy = -(dx + 0.24) * 0.38 + (dy + 0.27 - top_trim * 0.30) * 0.92
    g1 = np.sqrt((gx / 0.31) ** 2 + (gy / 0.24) ** 2)
    glint1 = smoothstep(1.0, 0.24, g1) * 0.96 * eye_m
    rgb = rgb * (1.0 - glint1[..., None]) + WARM_GLINT_RGB * glint1[..., None]

    # Tiny warm bounce micro-fleck opposite the main catchlight for glazed miniature luster
    g2 = np.sqrt(((dx - 0.26) / 0.14) ** 2 + ((dy - 0.36) / 0.12) ** 2)
    glint2 = smoothstep(1.0, 0.24, g2) * 0.42 * eye_m
    rgb = rgb * (1.0 - glint2[..., None]) + WARM_GLINT_RGB * glint2[..., None]

    patch = np.zeros((y1 - y0, x1 - x0, 4), dtype=np.uint8)
    patch[..., :3] = np.clip(rgb * (0.96 + 0.08 * g[..., None]), 0, 255).astype(np.uint8)
    patch[..., 3] = np.clip(eye_m * 255.0, 0, 255).astype(np.uint8)
    tile.alpha_composite(Image.fromarray(patch, "RGBA"), dest=(x0, y0))

    # Snug velvety upper-lash cap hugging the top dome of the oval cleanly (NO protruding wing,
    # preserving pure For The King / Tunic tabletop mini charm!).
    lid_y_base = ey - ry * (0.86 - top_trim * 0.72)
    cap_pts = [
        (cx - side_sign * rx * 0.84, lid_y_base + ry * (0.34 + fierce_slant * 0.36)),
        (cx - side_sign * rx * 0.10, lid_y_base - ry * 0.06),
        (cx + side_sign * rx * 0.86, lid_y_base + ry * (0.28 - fierce_slant * 0.30)),
    ]
    draw_stroke(
        tile,
        cap_pts,
        [5.0, 15.0, 18.0, 14.0, 4.5],
        (20, 11, 10, 244),
        steps=60,
        dry_brush=0.08,
        softness=0.95,
        wobble=0.018,
    )

    m_arr = np.asarray(mask, dtype=np.uint8).copy()
    iris_w = iris_glaze * (1.0 - glint1 * 0.96) * (0.92 if arcane_glow else 0.86)
    m_arr[y0:y1, x0:x1, 0] = np.maximum(
        m_arr[y0:y1, x0:x1, 0], np.clip(iris_w * 255.0, 0, 255).astype(np.uint8)
    )
    if arcane_glow:
        glow_core = smoothstep(0.96, 0.34, r) * eye_m * (1.0 - glint1 * 0.35) * 0.96
        glow_halo = smoothstep(1.42, 0.78, r) * 0.42
        glow_b = np.maximum(glow_core, glow_halo)
        m_arr[y0:y1, x0:x1, 2] = np.maximum(
            m_arr[y0:y1, x0:x1, 2], np.clip(glow_b * 255.0, 0, 255).astype(np.uint8)
        )
    m_arr[y0:y1, x0:x1, 3] = 255
    mask.paste(Image.fromarray(m_arr, "RGBA"))


def _paint_minimal_nose_accent(tile: Image.Image, ny_tip: float, ny_base: float):
    """Subtle painterly miniature nose warmth & delicate underside shadow (zero line clutter)."""
    mx = TS * 0.500
    # Whisper-soft warm umber underside shadow grounding H4's planar nose on all skin tones
    paint_soft_wash(tile, mx, ny_base - 6.0, 40.0, 14.0, (78, 36, 28), 0.16, falloff_pow=1.8)
    # Delicate warm cream-apricot gouache nose-tip catchlight (very subtle so deep skin stays rich)
    paint_soft_wash(tile, mx - 4.0, ny_tip - 8.0, 26.0, 14.0, (246, 224, 198), 0.11, falloff_pow=1.9)


def _paint_minimal_mouth(tile: Image.Image, expr_id: str, my: float):
    mx = TS * 0.500
    ink = (56, 27, 22, 246)
    if expr_id in ("idle", "blink_wave"):
        # Warm, softly upturned hand-inked miniature smile with delicate skin-harmonizing under-lip tint
        hw = 88.0
        paint_soft_wash(tile, mx, my + 12.0, 68.0, 16.0, (124, 58, 48), 0.16, falloff_pow=1.8)
        pts = [
            (mx - hw, my - 13.0),
            (mx - hw * 0.34, my + 16.0),
            (mx + hw * 0.34, my + 16.0),
            (mx + hw, my - 13.0),
        ]
        draw_stroke(
            tile, pts, [5.0, 12.5, 14.5, 12.5, 5.0], ink, steps=72, dry_brush=0.09, softness=1.0
        )
        # Soft under-lip miniature chin dimple warmth
        paint_soft_wash(tile, mx, my + 34.0, 44.0, 11.0, (72, 34, 28), 0.20, falloff_pow=1.7)
    elif expr_id == "combat":
        hw = 76.0
        paint_soft_wash(tile, mx, my + 10.0, 62.0, 14.0, (132, 60, 52), 0.18, falloff_pow=1.7)
        pts = [(mx - hw, my + 7.0), (mx, my - 6.0), (mx + hw, my + 7.0)]
        draw_stroke(
            tile, pts, [5.5, 13.5, 14.0, 13.5, 5.5], ink, steps=64, dry_brush=0.09, softness=0.95
        )
        paint_soft_wash(tile, mx, my + 30.0, 48.0, 12.0, (74, 34, 28), 0.22, falloff_pow=1.6)
    elif expr_id == "attack":
        hw, hh = 102.0, 66.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        top_pts = [
            eval_quad((mx - hw, my + 5), (mx, my - hh * 0.68), (mx + hw, my + 5), i / 28.0)
            for i in range(29)
        ]
        bot_pts = [
            eval_quad((mx + hw, my + 5), (mx, my + hh * 0.96), (mx - hw, my + 5), i / 28.0)
            for i in range(29)
        ]
        poly = top_pts + bot_pts
        d.polygon(poly, fill=MOUTH_INTERIOR)
        clip = Image.new("L", (TS, TS), 0)
        ImageDraw.Draw(clip).polygon(poly, fill=255)
        inner = Image.new("RGBA", (TS, TS), MOUTH_INTERIOR)
        idraw = ImageDraw.Draw(inner)
        idraw.rectangle((mx - hw, my - hh * 0.60, mx + hw, my - hh * 0.15), fill=IVORY_TEETH)
        idraw.ellipse(
            (mx - hw * 0.54, my + hh * 0.18, mx + hw * 0.54, my + hh * 0.98), fill=MOUTH_TONGUE
        )
        layer.paste(inner, (0, 0), clip)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.85))
        tile.alpha_composite(layer)
        draw_stroke(
            tile,
            [(mx - hw - 3, my + 5), (mx, my - hh * 0.68), (mx + hw + 3, my + 5)],
            [5.5, 13.5, 5.5],
            ink,
            steps=76,
            dry_brush=0.08,
            softness=0.95,
        )
        draw_stroke(
            tile,
            [(mx - hw, my + 5), (mx, my + hh * 0.96), (mx + hw, my + 5)],
            [4.8, 10.5, 4.8],
            ink,
            steps=76,
            dry_brush=0.08,
            softness=0.95,
        )
    elif expr_id == "cast":
        rx, ry = 42.0, 29.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        d.ellipse((mx - rx, my - ry, mx + rx, my + ry), fill=MOUTH_INTERIOR)
        d.ellipse(
            (mx - rx * 0.52, my + ry * 0.18, mx + rx * 0.52, my + ry * 0.90),
            fill=(154, 70, 66, 224),
        )
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.85))
        tile.alpha_composite(layer)
        oval = [
            (mx + rx * math.cos(a), my + ry * math.sin(a)) for a in np.linspace(0, 2 * math.pi, 37)
        ]
        draw_stroke(
            tile, oval, [6.0, 9.5, 6.0, 9.5, 6.0], ink, steps=56, dry_brush=0.08, softness=0.95
        )
    elif expr_id == "hurt":
        hw = 86.0
        pts = [
            (mx - hw, my + 14.0),
            (mx - hw * 0.36, my - 12.0),
            (mx, my + 6.0),
            (mx + hw * 0.36, my - 12.0),
            (mx + hw, my + 14.0),
        ]
        draw_stroke(
            tile, pts, [5.5, 13.5, 12.5, 13.5, 5.5], ink, steps=68, dry_brush=0.09, softness=0.95
        )
    elif expr_id == "ko":
        rx, ry = 44.0, 22.0
        mx_k, my_k = mx + 6.0, my + 6.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        d.ellipse((mx_k - rx, my_k - ry, mx_k + rx, my_k + ry), fill=MOUTH_INTERIOR)
        d.ellipse(
            (mx_k - rx * 0.45, my_k + ry * 0.20, mx_k + rx * 0.45, my_k + ry * 0.88),
            fill=(146, 68, 66, 210),
        )
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.85))
        tile.alpha_composite(layer)
        oval = [
            (mx_k + rx * math.cos(a), my_k + ry * math.sin(a))
            for a in np.linspace(0, 2 * math.pi, 33)
        ]
        draw_stroke(tile, oval, [5.5, 9.0, 5.5], ink, steps=48, dry_brush=0.09, softness=1.0)
    elif expr_id == "victory":
        hw, hh = 102.0, 58.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        top_pts = [
            eval_quad((mx - hw, my - 15), (mx, my + 4), (mx + hw, my - 15), i / 28.0)
            for i in range(29)
        ]
        bot_pts = [
            eval_quad((mx + hw, my - 15), (mx, my + hh * 1.18), (mx - hw, my - 15), i / 28.0)
            for i in range(29)
        ]
        poly = top_pts + bot_pts
        d.polygon(poly, fill=MOUTH_INTERIOR)
        clip = Image.new("L", (TS, TS), 0)
        ImageDraw.Draw(clip).polygon(poly, fill=255)
        inner = Image.new("RGBA", (TS, TS), MOUTH_INTERIOR)
        idraw = ImageDraw.Draw(inner)
        idraw.rectangle((mx - hw, my - 22, mx + hw, my + 12), fill=IVORY_TEETH)
        idraw.ellipse(
            (mx - hw * 0.56, my + hh * 0.34, mx + hw * 0.56, my + hh * 1.14), fill=MOUTH_TONGUE
        )
        layer.paste(inner, (0, 0), clip)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.85))
        tile.alpha_composite(layer)
        draw_stroke(
            tile,
            [(mx - hw - 4, my - 15), (mx, my + 4), (mx + hw + 4, my - 15)],
            [5.5, 12.5, 5.5],
            ink,
            steps=76,
            dry_brush=0.08,
            softness=0.95,
        )
        draw_stroke(
            tile,
            [(mx - hw, my - 13), (mx, my + hh * 1.18), (mx + hw, my - 13)],
            [4.8, 10.0, 4.8],
            ink,
            steps=76,
            dry_brush=0.08,
            softness=0.95,
        )


def build_minimal_mini_tile(lm: dict, expr_id: str):
    tile = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    mask = Image.new("RGBA", (TS, TS), (0, 0, 0, 255))
    elx = TS * lm["eye_u_left"]
    erx = TS * lm["eye_u_right"]
    ey = TS * (lm["eye_v"] + 0.008)
    by = TS * (lm["brow_v"] + 0.015)
    ny_tip = TS * lm["nose_tip_v"]
    ny_base = TS * lm["nose_base_v"]
    my = TS * (lm["mouth_v"] - 0.005)
    eye_ink = (30, 17, 14, 252)

    _paint_minimal_nose_accent(tile, ny_tip, ny_base)

    # Note: left_pts run OUTER temple (elx - dx) -> arch -> FULL inner head (elx + dx)
    # so widths run delicate outer tip (9..11) -> graceful mid (26..34) -> fuller inner head (34..36)!
    if expr_id == "idle":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_minimal_oval_eye(tile, mask, cx, ey, s)
        brow_l = [(elx - 100, by + 11), (elx - 12, by - 16), (elx + 88, by + 2)]
        paint_tapered_brow_pair(tile, mask, brow_l, (11.5, 26.0, 36.0, 35.0))

    elif expr_id == "combat":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_minimal_oval_eye(
                tile, mask, cx, ey + 4, s, rx=64.0, ry=72.0, top_trim=0.32, fierce_slant=0.26
            )
        brow_l = [(elx - 104, by - 12), (elx - 4, by - 6), (elx + 94, by + 24)]
        paint_tapered_brow_pair(tile, mask, brow_l, (12.0, 28.0, 38.0, 37.0), under_ink_alpha=0.28)

    elif expr_id == "attack":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_minimal_oval_eye(
                tile, mask, cx, ey + 6, s, rx=66.0, ry=69.0, top_trim=0.40, fierce_slant=0.35
            )
        brow_l = [(elx - 108, by - 22), (elx - 2, by - 2), (elx + 96, by + 34)]
        paint_tapered_brow_pair(tile, mask, brow_l, (12.5, 30.0, 40.0, 38.0), under_ink_alpha=0.36)

    elif expr_id == "cast":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_minimal_oval_eye(tile, mask, cx, ey - 3, s, rx=66.0, ry=82.0, arcane_glow=True)
        brow_l = [(elx - 100, by), (elx - 12, by - 32), (elx + 86, by - 6)]
        paint_tapered_brow_pair(tile, mask, brow_l, (11.0, 25.0, 34.0, 33.0))

    elif expr_id == "hurt":
        # Punchy hand-inked curved wince strokes with crisp inner corner pinch.
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx, ey + 4, 96, 44, (86, 40, 34), 0.16)
            draw_stroke(
                tile,
                [(cx + s * 62, ey - 36), (cx - s * 44, ey + 2), (cx + s * 62, ey + 34)],
                [7.0, 22.0, 26.0, 22.0, 7.0],
                eye_ink,
                steps=64,
                dry_brush=0.08,
                softness=0.95,
            )
        brow_l = [(elx - 100, by + 26), (elx - 6, by - 2), (elx + 88, by - 22)]
        paint_tapered_brow_pair(tile, mask, brow_l, (8.0, 24.0, 34.0, 32.0))

    elif expr_id == "ko":
        # Charming tabletop-miniature hand-inked brush 'X' eyes — unmistakable vs BLINK at any zoom!
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx, ey + 6, 102, 56, (68, 34, 38), 0.22)
            # Two organic slightly curved tapered brush strokes crossing cleanly at eye center
            draw_stroke(
                tile,
                [(cx - 50, ey - 36), (cx - 2, ey + 2), (cx + 50, ey + 36)],
                [7.0, 21.0, 24.0, 20.0, 7.0],
                eye_ink,
                steps=48,
                dry_brush=0.09,
                softness=0.95,
            )
            draw_stroke(
                tile,
                [(cx + 50, ey - 36), (cx + 2, ey + 2), (cx - 50, ey + 36)],
                [7.0, 20.0, 23.0, 20.0, 7.0],
                eye_ink,
                steps=48,
                dry_brush=0.09,
                softness=0.95,
            )
        brow_l = [(elx - 98, by + 28), (elx - 10, by + 8), (elx + 86, by - 4)]
        paint_tapered_brow_pair(tile, mask, brow_l, (7.5, 22.0, 31.0, 28.0))

    elif expr_id == "victory":
        # Joyful curved laughing eye arcs with tapered outer smile flicks & cozy rosy cheek lift.
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx + s * 10, ey + 56, 94, 42, (194, 82, 68), 0.24)
            draw_stroke(
                tile,
                [
                    (cx - s * 64, ey + 14),
                    (cx, ey - 42),
                    (cx + s * 62, ey + 12),
                    (cx + s * 78, ey + 2),
                ],
                [6.0, 21.0, 25.0, 19.0, 5.5],
                eye_ink,
                steps=64,
                dry_brush=0.08,
                softness=0.95,
            )
        brow_l = [(elx - 100, by + 2), (elx - 14, by - 32), (elx + 86, by - 8)]
        paint_tapered_brow_pair(tile, mask, brow_l, (8.0, 23.0, 33.0, 31.0))

    elif expr_id == "blink_wave":
        # Serene gently curved resting eyelashes matching Neutral brows & warm smile.
        for cx, s in ((elx, -1), (erx, 1)):
            draw_stroke(
                tile,
                [
                    (cx - s * 60, ey - 6),
                    (cx, ey + 26),
                    (cx + s * 60, ey - 8),
                    (cx + s * 74, ey - 16),
                ],
                [5.5, 18.0, 22.0, 16.0, 4.5],
                eye_ink,
                steps=64,
                dry_brush=0.08,
                softness=0.95,
            )
        brow_l = [(elx - 100, by + 11), (elx - 12, by - 16), (elx + 88, by + 2)]
        paint_tapered_brow_pair(tile, mask, brow_l, (11.5, 26.0, 36.0, 35.0))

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
    rx: float = 128.0,
    ry: float = 82.0,
    arch_height: float = 0.90,
    bot_depth: float = 0.64,
    outer_lift: float = 0.24,
    iris_r_ratio: float = 0.84,
    iris_y_off: float = -0.10,
    fierce_tilt: float = 0.0,
    arcane_glow: bool = False,
):
    """Studio-illustrated Hades / Fire Emblem / BotW eye:
    calligraphic thick-to-thin winged upper lash, warm parchment sclera with soft upper-lid
    cast shadow band, lush multi-layered painted iris, delicate lower-lash suggestion."""
    # Soft warm sculpted lid-socket wash above upper crease (instant depth on skin)
    paint_soft_wash(
        tile,
        cx - side_sign * 6.0,
        ey - ry * 0.56,
        rx * 1.16,
        ry * 0.58,
        (74, 34, 28),
        0.18,
        angle_deg=-side_sign * 6.0,
        falloff_pow=1.75,
    )

    pad = int(max(rx, ry) * 1.85)
    x0, y0 = max(0, int(cx - pad)), max(0, int(ey - pad))
    x1, y1 = min(TS, int(cx + pad)), min(TS, int(ey + pad))
    yy, xx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
    dx = (xx - cx) / rx
    dy = (yy - ey) / ry
    u_out = dx * float(side_sign)  # -1 = inner bridge, +1 = outer wing
    g = TILE_GRAIN[y0:y1, x0:x1]

    def corner_line(u):
        return -(outer_lift + fierce_tilt * 0.22) * u + 0.06 * (1.0 - u)

    def top_y(u):
        # Asymmetric calligraphic almond arch peaking subtly toward the outer third
        env = np.maximum(1.0 - u * u, 0.0) ** 0.64
        return (
            corner_line(u)
            - arch_height * env * (1.0 + 0.16 * u)
            + fierce_tilt * (0.30 * (1.0 - u))
        )

    def bot_y(u):
        env = np.maximum(1.0 - u * u, 0.0) ** 0.78
        return corner_line(u) + bot_depth * env * (1.0 - 0.10 * u)

    tc = top_y(u_out)
    bc = bot_y(u_out)
    inside_u = smoothstep(1.01, 0.94, np.abs(u_out))
    eye_open = (
        inside_u
        * smoothstep(tc - 0.06, tc + 0.04, dy)
        * smoothstep(bc + 0.06, bc - 0.04, dy)
    )

    # Warm parchment ivory sclera with rich soft upper-lid cast shadow band across top ~28%
    lid_dist = np.maximum(dy - tc, 0.0)
    lid_cast = smoothstep(0.54, 0.14, lid_dist)
    inner_tear = smoothstep(-0.34, -0.96, u_out)
    outer_shd = smoothstep(0.46, 0.98, u_out)

    s_lit = np.array(SCLERA_CEL_LIT, dtype=np.float32)
    s_shd = np.array(SCLERA_CEL_SHD, dtype=np.float32)
    s_tear = np.array([212.0, 152.0, 138.0], dtype=np.float32)

    rgb = s_lit * (1.0 - 0.66 * lid_cast[..., None]) + s_shd * (0.66 * lid_cast[..., None])
    rgb = rgb * (1.0 - 0.36 * inner_tear[..., None]) + s_tear * (0.36 * inner_tear[..., None])
    rgb = rgb * (1.0 - 0.22 * outer_shd[..., None]) + s_shd * (0.22 * outer_shd[..., None])

    # Lush multi-layered painted iris (slightly vertically elongated oval 0.92:1.0 for hero appeal):
    #   1) Crisp dark limbal outer ring -> 2) rich eye_color mid-iris ->
    #   3) soft upper-lid cast shadow gradient -> 4) warm luminous lower bounce crescent ->
    #   5) crisp deep pupil -> 6) warm cream gouache catchlight dab
    iris_cx = cx - side_sign * 4.0
    iris_cy = ey + ry * iris_y_off
    iris_rx = ry * iris_r_ratio * 0.93
    iris_ry = ry * iris_r_ratio * 1.02
    ix = (xx - iris_cx) / iris_rx
    iy = (yy - iris_cy) / iris_ry
    ang_i = np.arctan2(iy, ix)
    radial_tex = 0.03 * np.sin(ang_i * 14.0 + g * 4.0)
    ir = np.sqrt(ix * ix + iy * iy) + (g - 0.5) * 0.014
    iris_m = smoothstep(1.02, 0.88, ir) * eye_open

    limbal = smoothstep(0.68, 0.92, ir)
    upper_shd = smoothstep(0.14, -0.46, iy)
    # Warm luminous lower-crescent bounce light (signature Fire Emblem / Hades painted jewel glow!)
    cres_r = np.sqrt((ix / 0.78) ** 2 + ((iy - 0.32) / 0.54) ** 2)
    lower_crescent = smoothstep(1.0, 0.24, cres_r) * smoothstep(-0.02, 0.42, iy) * (1.0 - limbal)

    iris_lum = (
        (0.42 + 0.44 * lower_crescent + radial_tex)
        * (1.0 - 0.54 * upper_shd)
        * (1.0 - 0.76 * limbal)
    )
    if arcane_glow:
        iris_lum = np.clip(iris_lum + 0.34 * (1.0 - limbal * 0.7), 0.0, 0.94)
    # Warm lower bounce slightly lifts red/green warmth while upper lid cools subtly
    iris_r_c = np.clip(iris_lum * (1.04 + 0.08 * lower_crescent) * 255.0, 0, 248)
    iris_g_c = np.clip(iris_lum * (0.99 + 0.04 * lower_crescent) * 255.0, 0, 242)
    iris_b_c = np.clip(iris_lum * (0.95 - 0.03 * lower_crescent) * 255.0, 0, 236)
    iris_rgb = np.stack([iris_r_c, iris_g_c, iris_b_c], axis=-1)
    # Ground limbal outer ring in deep espresso-slate so iris reads razor-clean
    limbal_col = np.array([26.0, 16.0, 18.0], dtype=np.float32)
    iris_rgb = iris_rgb * (1.0 - 0.72 * limbal[..., None]) + limbal_col * (0.72 * limbal[..., None])
    rgb = rgb * (1.0 - iris_m[..., None]) + iris_rgb * iris_m[..., None]

    # Crisp deep-espresso pupil slightly nestled beneath the upper shadow
    pr = np.sqrt((ix / 0.43) ** 2 + ((iy + 0.04) / 0.45) ** 2)
    pupil_m = smoothstep(1.04, 0.78, pr) * iris_m
    rgb = rgb * (1.0 - pupil_m[..., None]) + np.array([20.0, 11.0, 12.0]) * pupil_m[..., None]

    # Clean off-center warm cream gouache catchlight dab + subtle lower micro-fleck
    gx = (ix + 0.34) * 0.90 + (iy + 0.28) * 0.42
    gy = -(ix + 0.34) * 0.42 + (iy + 0.28) * 0.90
    g1 = np.sqrt((gx / 0.24) ** 2 + (gy / 0.19) ** 2)
    glint1 = smoothstep(1.0, 0.22, g1) * 0.96 * eye_open
    rgb = rgb * (1.0 - glint1[..., None]) + WARM_GLINT_RGB * glint1[..., None]

    g2 = np.sqrt(((ix - 0.30) / 0.10) ** 2 + ((iy - 0.34) / 0.09) ** 2)
    glint2 = smoothstep(1.0, 0.25, g2) * 0.48 * iris_m
    rgb = rgb * (1.0 - glint2[..., None]) + WARM_GLINT_RGB * glint2[..., None]

    rgb = np.clip(rgb * (0.98 + 0.04 * g[..., None]), 0, 255)
    patch = np.zeros((y1 - y0, x1 - x0, 4), dtype=np.uint8)
    patch[..., :3] = rgb.astype(np.uint8)
    patch[..., 3] = np.clip(eye_open * 255.0, 0, 255).astype(np.uint8)
    tile.alpha_composite(Image.fromarray(patch, "RGBA"), dest=(x0, y0))

    # Write R iris tint mask + optional vivid B Cast arcane glow
    iris_w = (
        iris_m
        * (1.0 - pupil_m * 0.92)
        * (1.0 - glint1 * 0.96)
        * (1.0 - 0.65 * limbal)
        * 0.94
    )
    m_arr = np.asarray(mask, dtype=np.uint8).copy()
    m_arr[y0:y1, x0:x1, 0] = np.maximum(
        m_arr[y0:y1, x0:x1, 0], np.clip(iris_w * 255.0, 0, 255).astype(np.uint8)
    )
    if arcane_glow:
        glow_core = iris_m * (1.0 - pupil_m * 0.45) * 0.98
        glow_halo = smoothstep(1.45, 0.80, ir) * eye_open * 0.55
        glow_w = np.maximum(glow_core, glow_halo)
        m_arr[y0:y1, x0:x1, 2] = np.maximum(
            m_arr[y0:y1, x0:x1, 2], np.clip(glow_w * 255.0, 0, 255).astype(np.uint8)
        )
    m_arr[y0:y1, x0:x1, 3] = 255
    mask.paste(Image.fromarray(m_arr, "RGBA"))

    # True calligraphic thick-to-thin winged upper lash line (graceful swell -> sharp wing flick!)
    us = np.linspace(-0.98, 1.02, 41)
    upper_pts = [
        (cx + float(u) * side_sign * rx, ey + float(top_y(np.clip(u, -1.0, 1.0))) * ry + 1.0)
        for u in us
    ]
    last_x, last_y = upper_pts[-1]
    upper_pts.append((last_x + side_sign * 0.14 * rx, last_y - 0.14 * ry * 0.48))
    upper_pts.append((last_x + side_sign * 0.23 * rx, last_y - 0.24 * ry * 0.56))
    draw_stroke(
        tile,
        upper_pts,
        [6.5, 19.0, 34.0, 41.0, 36.0, 21.0, 9.0, 3.0],
        (22, 11, 11, 255),
        steps=108,
        dry_brush=0.05,
        softness=0.75,
        wobble=0.015,
    )
    # Refined subtle secondary upper-outer lash accent flick for Fire Emblem / Hades polish
    flick_x, flick_y = upper_pts[-4]
    draw_stroke(
        tile,
        [
            (flick_x, flick_y - 3.0),
            (flick_x + side_sign * 0.15 * rx, flick_y - 0.18 * ry),
            (flick_x + side_sign * 0.22 * rx, flick_y - 0.28 * ry),
        ],
        [10.0, 5.5, 2.0],
        (24, 12, 12, 232),
        steps=28,
        dry_brush=0.05,
        softness=0.7,
        wobble=0.01,
    )

    # Crisp calligraphic upper-lid double-fold crease arc
    cu = np.linspace(-0.72, 0.80, 25)
    crease_pts = [
        (cx + float(u) * side_sign * rx, ey + (float(top_y(u)) - 0.35) * ry) for u in cu
    ]
    draw_stroke(
        tile,
        crease_pts,
        [2.0, 6.2, 7.2, 4.5, 1.8],
        (64, 30, 24, 186),
        steps=56,
        dry_brush=0.07,
        softness=0.9,
    )

    # Delicate broken lower-lash suggestion hugging outer 62% of lower lid (never heavy harsh ring)
    lu = np.linspace(-0.18, 0.96, 23)
    lower_pts = [
        (cx + float(u) * side_sign * rx, ey + float(bot_y(u)) * ry + 1.8) for u in lu
    ]
    draw_stroke(
        tile,
        lower_pts,
        [1.8, 5.2, 6.8, 5.8, 2.2],
        (52, 24, 20, 178),
        steps=48,
        dry_brush=0.08,
        softness=0.9,
    )


def _paint_cel_nose_wedge(tile: Image.Image, ny_tip: float, ny_base: float):
    """Refined triangular painterly nose-base shadow aligned cleanly to H4's 3-plane wedge nose."""
    mx = TS * 0.500
    # Crisp directional warm-umber triangular underside shadow cast by H4's carved planar nose
    tri_shadow = [
        (mx - 42.0, ny_base - 9.0),
        (mx + 8.0, ny_tip - 2.0),
        (mx + 48.0, ny_base - 15.0),
        (mx + 16.0, ny_base + 14.0),
        (mx - 20.0, ny_base + 7.0),
    ]
    draw_polygon_filled(tile, tri_shadow, (68, 28, 22, 158), softness=3.2, dry_brush=0.08)
    # Subtle soft side-plane shade along right slope of wedge nose
    paint_soft_wash(
        tile, mx + 24.0, (ny_tip + ny_base) * 0.5 - 12.0, 18.0, 42.0, (74, 34, 26), 0.17, angle_deg=12.0
    )
    # Crisp calligraphic nose-base & nostril ink accent (tiny, refined, zero stick clutter)
    draw_stroke(
        tile,
        [(mx - 28.0, ny_base - 5.0), (mx + 2.0, ny_base + 5.0), (mx + 34.0, ny_base - 10.0)],
        [2.5, 8.2, 6.2, 2.2],
        (34, 15, 13, 224),
        steps=38,
        dry_brush=0.06,
        softness=0.75,
    )


def _paint_cel_mouth(tile: Image.Image, expr_id: str, my: float):
    mx = TS * 0.500
    ink = (28, 13, 12, 252)
    if expr_id in ("idle", "blink_wave"):
        # Charismatic hand-inked illustrated hero smile: subtle natural lip warmth + sculpted chin notch
        hw = 112.0
        ulip = [
            (mx - hw * 0.88, my - 9.0),
            (mx - hw * 0.28, my - 18.0),
            (mx, my - 11.0),
            (mx + hw * 0.28, my - 18.0),
            (mx + hw * 0.88, my - 9.0),
            (mx, my + 9.0),
        ]
        draw_polygon_filled(tile, ulip, (112, 48, 40, 108), softness=1.8, dry_brush=0.07)
        # Subtle warm lower-lip fullness tint + gentle sunlit center highlight
        paint_soft_wash(tile, mx, my + 18.0, 70.0, 17.0, (132, 62, 52), 0.18, falloff_pow=1.7)
        paint_soft_wash(tile, mx, my + 16.0, 32.0, 7.0, (242, 220, 202), 0.13, falloff_pow=1.8)
        mouth_pts = [
            (mx - hw, my - 12.0),
            (mx - hw * 0.36, my + 11.0),
            (mx, my + 6.0),
            (mx + hw * 0.36, my + 11.0),
            (mx + hw, my - 12.0),
        ]
        draw_stroke(
            tile, mouth_pts, [4.6, 11.5, 10.0, 11.5, 4.6], ink, steps=76, dry_brush=0.05, softness=0.75
        )
        # Crisp sculpted under-lip shadow notch
        draw_stroke(
            tile,
            [(mx - 36.0, my + 38.0), (mx, my + 43.0), (mx + 36.0, my + 38.0)],
            [2.6, 9.8, 2.6],
            (62, 28, 22, 184),
            steps=36,
            dry_brush=0.06,
            softness=1.1,
        )
    elif expr_id == "combat":
        hw = 108.0
        paint_soft_wash(tile, mx, my + 14.0, 70.0, 14.0, (132, 58, 50), 0.18, falloff_pow=1.7)
        mouth_pts = [
            (mx - hw, my + 8.0),
            (mx - hw * 0.28, my - 5.0),
            (mx + hw * 0.28, my - 5.0),
            (mx + hw, my + 8.0),
        ]
        draw_stroke(
            tile, mouth_pts, [5.0, 12.8, 12.0, 5.0], ink, steps=68, dry_brush=0.05, softness=0.75
        )
        draw_stroke(
            tile,
            [(mx - 42.0, my + 34.0), (mx, my + 39.0), (mx + 42.0, my + 34.0)],
            [3.0, 11.0, 3.0],
            (62, 28, 24, 196),
            steps=36,
            dry_brush=0.05,
            softness=1.0,
        )
    elif expr_id == "attack":
        hw, hh = 132.0, 90.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        top_pts = [
            eval_quad((mx - hw, my + 8), (mx, my - hh * 0.74), (mx + hw, my + 8), i / 28.0)
            for i in range(29)
        ]
        bot_pts = [
            eval_quad((mx + hw, my + 8), (mx, my + hh * 1.02), (mx - hw, my + 8), i / 28.0)
            for i in range(29)
        ]
        poly = top_pts + bot_pts
        d.polygon(poly, fill=MOUTH_INTERIOR)
        clip = Image.new("L", (TS, TS), 0)
        ImageDraw.Draw(clip).polygon(poly, fill=255)
        inner = Image.new("RGBA", (TS, TS), MOUTH_INTERIOR)
        idraw = ImageDraw.Draw(inner)
        idraw.rectangle((mx - hw, my - hh * 0.68, mx + hw, my - hh * 0.16), fill=IVORY_TEETH)
        idraw.ellipse(
            (mx - hw * 0.58, my + hh * 0.18, mx + hw * 0.58, my + hh * 1.02), fill=MOUTH_TONGUE
        )
        layer.paste(inner, (0, 0), clip)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.8))
        tile.alpha_composite(layer)
        draw_stroke(
            tile,
            [(mx - hw - 4, my + 8), (mx, my - hh * 0.74), (mx + hw + 4, my + 8)],
            [6.0, 14.5, 6.0],
            ink,
            steps=84,
            dry_brush=0.05,
            softness=0.75,
        )
        draw_stroke(
            tile,
            [(mx - hw, my + 8), (mx, my + hh * 1.02), (mx + hw, my + 8)],
            [5.0, 11.5, 5.0],
            ink,
            steps=84,
            dry_brush=0.05,
            softness=0.75,
        )
    elif expr_id == "cast":
        rx, ry = 56.0, 26.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        d.ellipse((mx - rx, my - ry, mx + rx, my + ry), fill=MOUTH_INTERIOR)
        d.ellipse(
            (mx - rx * 0.52, my + ry * 0.18, mx + rx * 0.52, my + ry * 0.90),
            fill=(152, 68, 66, 224),
        )
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.8))
        tile.alpha_composite(layer)
        oval = [
            (mx + rx * math.cos(a), my + ry * math.sin(a)) for a in np.linspace(0, 2 * math.pi, 41)
        ]
        draw_stroke(
            tile, oval, [5.0, 9.8, 5.0, 9.8, 5.0], ink, steps=56, dry_brush=0.05, softness=0.75
        )
    elif expr_id == "hurt":
        hw, hh = 108.0, 34.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        top_pts = [
            eval_cubic(
                (mx - hw, my + 6), (mx - 40, my - 24), (mx + 40, my - 24), (mx + hw, my + 6), i / 28.0
            )
            for i in range(29)
        ]
        bot_pts = [
            eval_cubic(
                (mx + hw, my + 6), (mx + 44, my + hh), (mx - 44, my + hh), (mx - hw, my + 6), i / 28.0
            )
            for i in range(29)
        ]
        d.polygon(top_pts + bot_pts, fill=IVORY_TEETH)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.8))
        tile.alpha_composite(layer)
        draw_stroke(
            tile,
            [(mx - hw * 0.80, my + 4), (mx, my - 2), (mx + hw * 0.80, my + 4)],
            [3.0, 5.5, 3.0],
            (84, 46, 42, 188),
            steps=40,
            dry_brush=0.06,
            softness=0.8,
        )
        draw_stroke(
            tile,
            [(mx - hw, my + 6), (mx - 40, my - 24), (mx + 40, my - 24), (mx + hw, my + 6)],
            [5.8, 12.5, 12.5, 5.8],
            ink,
            steps=64,
            dry_brush=0.05,
            softness=0.75,
        )
        draw_stroke(
            tile,
            [(mx - hw, my + 6), (mx - 44, my + hh), (mx + 44, my + hh), (mx + hw, my + 6)],
            [5.2, 10.5, 10.5, 5.2],
            ink,
            steps=64,
            dry_brush=0.05,
            softness=0.75,
        )
    elif expr_id == "ko":
        rx, ry = 58.0, 24.0
        mx_k, my_k = mx + 5.0, my + 7.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        d.ellipse((mx_k - rx, my_k - ry, mx_k + rx, my_k + ry), fill=MOUTH_INTERIOR)
        d.ellipse(
            (mx_k - rx * 0.45, my_k + ry * 0.24, mx_k + rx * 0.45, my_k + ry * 0.90),
            fill=(140, 66, 66, 200),
        )
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.85))
        tile.alpha_composite(layer)
        oval = [
            (mx_k + rx * math.cos(a), my_k + ry * math.sin(a))
            for a in np.linspace(0, 2 * math.pi, 37)
        ]
        draw_stroke(tile, oval, [5.0, 9.0, 5.0], ink, steps=48, dry_brush=0.06, softness=0.85)
    elif expr_id == "victory":
        hw, hh = 126.0, 72.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        top_lip = [
            eval_quad((mx - hw, my - 14), (mx, my + 4), (mx + hw, my - 14), i / 28.0)
            for i in range(29)
        ]
        bot_lip = [
            eval_quad((mx + hw, my - 14), (mx, my + hh * 1.28), (mx - hw, my - 14), i / 28.0)
            for i in range(29)
        ]
        poly = top_lip + bot_lip
        d.polygon(poly, fill=MOUTH_INTERIOR)
        clip = Image.new("L", (TS, TS), 0)
        ImageDraw.Draw(clip).polygon(poly, fill=255)
        inner = Image.new("RGBA", (TS, TS), MOUTH_INTERIOR)
        idraw = ImageDraw.Draw(inner)
        idraw.rectangle((mx - hw, my - 22, mx + hw, my + 14), fill=IVORY_TEETH)
        idraw.ellipse(
            (mx - hw * 0.58, my + hh * 0.34, mx + hw * 0.58, my + hh * 1.24), fill=MOUTH_TONGUE
        )
        layer.paste(inner, (0, 0), clip)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.8))
        tile.alpha_composite(layer)
        draw_stroke(
            tile,
            [(mx - hw - 4, my - 14), (mx, my + 4), (mx + hw + 4, my - 14)],
            [6.0, 13.5, 6.0],
            ink,
            steps=84,
            dry_brush=0.05,
            softness=0.75,
        )
        draw_stroke(
            tile,
            [(mx - hw, my - 12), (mx, my + hh * 1.28), (mx + hw, my - 12)],
            [5.0, 10.5, 5.0],
            (66, 30, 26, 238),
            steps=84,
            dry_brush=0.05,
            softness=0.75,
        )


def build_graphic_cel_tile(lm: dict, expr_id: str):
    tile = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    mask = Image.new("RGBA", (TS, TS), (0, 0, 0, 255))
    elx = TS * lm["eye_u_left"]
    erx = TS * lm["eye_u_right"]
    ey = TS * lm["eye_v"]
    by = TS * (lm["brow_v"] + 0.012)
    ny_tip = TS * lm["nose_tip_v"]
    ny_base = TS * lm["nose_base_v"]
    my = TS * lm["mouth_v"]
    lash_ink = (22, 11, 11, 255)

    _paint_cel_nose_wedge(tile, ny_tip, ny_base)

    if expr_id == "idle":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_cel_eye(tile, mask, cx, ey, s)
        # Bold tapered calligraphic Fire Emblem / BotW hero brows
        top_l = [(elx - 142, by + 16), (elx - 42, by - 32), (elx + 106, by - 10)]
        bot_l = [(elx - 142, by + 16), (elx - 32, by - 4), (elx + 110, by + 26)]
        paint_curved_brow_polygon_pair(tile, mask, top_l, bot_l)

    elif expr_id == "combat":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_cel_eye(
                tile, mask, cx, ey + 5, s, ry=70.0, arch_height=0.80, bot_depth=0.58, fierce_tilt=0.46
            )
        top_l = [(elx - 142, by - 14), (elx - 32, by - 26), (elx + 114, by + 8)]
        bot_l = [(elx - 142, by - 14), (elx - 24, by + 2), (elx + 108, by + 40)]
        paint_curved_brow_polygon_pair(tile, mask, top_l, bot_l, furrow=True)

    elif expr_id == "attack":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_cel_eye(
                tile, mask, cx, ey + 6, s, ry=68.0, arch_height=0.78, bot_depth=0.58, fierce_tilt=0.60
            )
        top_l = [(elx - 144, by - 26), (elx - 24, by - 28), (elx + 118, by + 22)]
        bot_l = [(elx - 144, by - 26), (elx - 16, by + 4), (elx + 112, by + 54)]
        paint_curved_brow_polygon_pair(tile, mask, top_l, bot_l, furrow=True)

    elif expr_id == "cast":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_cel_eye(
                tile, mask, cx, ey - 2, s, ry=86.0, arch_height=0.94, bot_depth=0.68, arcane_glow=True
            )
        top_l = [(elx - 140, by + 2), (elx - 34, by - 46), (elx + 106, by - 20)]
        bot_l = [(elx - 140, by + 2), (elx - 26, by - 18), (elx + 108, by + 12)]
        paint_curved_brow_polygon_pair(tile, mask, top_l, bot_l)

    elif expr_id == "hurt":
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx, ey + 2, 118, 48, (88, 42, 34), 0.22)
            draw_stroke(
                tile,
                [(cx - s * 92, ey + 12), (cx - s * 10, ey - 16), (cx + s * 102, ey + 6)],
                [8.0, 24.0, 28.0, 18.0, 6.5],
                lash_ink,
                steps=68,
                dry_brush=0.06,
                softness=0.75,
            )
            draw_stroke(
                tile,
                [(cx - s * 68, ey - 24), (cx, ey - 32), (cx + s * 78, ey - 16)],
                [2.5, 7.5, 2.5],
                (64, 30, 24, 178),
                steps=44,
                dry_brush=0.08,
                softness=1.1,
            )
            draw_stroke(
                tile,
                [(cx + s * 86, ey + 2), (cx + s * 124, ey - 14)],
                [3.5, 7.0, 2.0],
                (48, 22, 18, 210),
                steps=22,
                dry_brush=0.06,
                softness=0.75,
            )
            draw_stroke(
                tile,
                [(cx + s * 84, ey + 16), (cx + s * 122, ey + 28)],
                [3.0, 6.0, 2.0],
                (48, 22, 18, 195),
                steps=22,
                dry_brush=0.06,
                softness=0.75,
            )
        top_l = [(elx - 134, by + 30), (elx - 24, by - 12), (elx + 110, by - 32)]
        bot_l = [(elx - 134, by + 30), (elx - 16, by + 16), (elx + 112, by)]
        paint_curved_brow_polygon_pair(tile, mask, top_l, bot_l, furrow=True)

    elif expr_id == "ko":
        # Heavy weary shadowed closed lids + cool-plum under-eye exhaustion (clearly distinct from BLINK)
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx, ey + 14, 124, 62, (56, 28, 36), 0.44, falloff_pow=1.60)
            draw_stroke(
                tile,
                [
                    (cx - s * 102, ey + 10),
                    (cx - s * 10, ey + 38),
                    (cx + s * 36, ey + 36),
                    (cx + s * 112, ey + 14),
                ],
                [9.5, 26.0, 31.0, 23.0, 8.5],
                lash_ink,
                steps=68,
                dry_brush=0.07,
                softness=0.85,
            )
            # Exhausted heavy upper lid fold sagging down
            draw_stroke(
                tile,
                [(cx - s * 78, ey - 6), (cx, ey + 10), (cx + s * 82, ey - 4)],
                [2.5, 7.0, 2.5],
                (48, 22, 26, 185),
                steps=40,
                dry_brush=0.08,
                softness=1.1,
            )
        top_l = [(elx - 134, by + 44), (elx - 30, by + 4), (elx + 106, by - 16)]
        bot_l = [(elx - 134, by + 44), (elx - 22, by + 30), (elx + 108, by + 12)]
        paint_curved_brow_polygon_pair(tile, mask, top_l, bot_l)

    elif expr_id == "victory":
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_wash(tile, cx + s * 8, ey + 44, 108, 42, (192, 82, 68), 0.22)
            pts = [
                (cx - s * 104, ey + 14),
                (cx - s * 12, ey - 46),
                (cx + s * 36, ey - 44),
                (cx + s * 112, ey + 8),
                (cx + s * 134, ey - 8),
            ]
            draw_stroke(
                tile,
                pts,
                [8.0, 24.0, 34.0, 28.0, 12.0, 4.0],
                lash_ink,
                steps=72,
                dry_brush=0.05,
                softness=0.75,
            )
            draw_stroke(
                tile,
                [(cx - s * 68, ey + 28), (cx, ey + 16), (cx + s * 70, ey + 26)],
                [2.5, 6.5, 2.5],
                (78, 38, 30, 160),
                steps=36,
                dry_brush=0.08,
                softness=1.1,
            )
        top_l = [(elx - 140, by), (elx - 36, by - 46), (elx + 106, by - 18)]
        bot_l = [(elx - 140, by), (elx - 28, by - 16), (elx + 108, by + 14)]
        paint_curved_brow_polygon_pair(tile, mask, top_l, bot_l)

    elif expr_id == "blink_wave":
        for cx, s in ((elx, -1), (erx, 1)):
            pts = [
                (cx - s * 100, ey - 8),
                (cx - s * 10, ey + 26),
                (cx + s * 34, ey + 22),
                (cx + s * 112, ey - 14),
                (cx + s * 132, ey - 24),
            ]
            draw_stroke(
                tile,
                pts,
                [7.0, 22.0, 30.0, 22.0, 9.0, 3.5],
                lash_ink,
                steps=72,
                dry_brush=0.05,
                softness=0.75,
            )
        top_l = [(elx - 142, by + 16), (elx - 42, by - 32), (elx + 106, by - 10)]
        bot_l = [(elx - 142, by + 16), (elx - 32, by - 4), (elx + 110, by + 26)]
        paint_curved_brow_polygon_pair(tile, mask, top_l, bot_l)

    _paint_cel_mouth(tile, expr_id, my)
    return finalize_tile(tile), mask


# =============================================================================
# STYLE 2 — Hand-Inked Storybook Figurine / Carved Woodblock Mini (sculpted_iconic)
# =============================================================================
def _paint_iconic_orbital_socket(
    tile: Image.Image,
    cx: float,
    ey: float,
    side_sign: int,
    depth_scale: float = 1.0,
    tilt_deg: float = -7.0,
):
    """Sumptuous velvety deep warm-umber carved orbital wash that sculpts real figurine
    brow-ridge & nasal-bridge depth across Fair (#e0ae88), Deep Brown (#6b412a), & Cool Sage (#9bb4a0)."""
    # Broad velvety carved orbital concavity wrapping beneath brow ridge & inner nasal bridge
    paint_soft_wash(
        tile,
        cx - side_sign * 16.0,
        ey - 8.0,
        152.0,
        104.0,
        (46, 18, 14),
        min(0.56, 0.44 * depth_scale),
        angle_deg=side_sign * tilt_deg,
        falloff_pow=1.70,
    )
    # Deep upper-socket brow-overhang pocket directly beneath the sculpted brow ridge
    paint_soft_wash(
        tile,
        cx - side_sign * 20.0,
        ey - 44.0,
        118.0,
        52.0,
        (28, 11, 10),
        min(0.66, 0.50 * depth_scale),
        angle_deg=side_sign * (tilt_deg * 0.75),
        falloff_pow=1.55,
    )
    # Delicate inner-bridge carved nose-to-brow shadow linking socket into H4's carved nose plane
    paint_soft_wash(
        tile,
        cx - side_sign * 94.0,
        ey + 18.0,
        40.0,
        74.0,
        (48, 20, 16),
        min(0.34, 0.24 * depth_scale),
        angle_deg=side_sign * 14.0,
        falloff_pow=1.80,
    )


def _paint_iconic_woodblock_eye(
    tile: Image.Image,
    mask: Image.Image,
    cx: float,
    ey: float,
    side_sign: int,
    rx: float = 96.0,
    ry: float = 64.0,
    arch_height: float = 0.88,
    outer_lift: float = 0.16,
    fierce_tilt: float = 0.0,
    arcane_glow: bool = False,
):
    """Hand-inked Storybook Figurine / Carved Woodblock Mini eye (Pentiment / hand-inked resin mini):
    bold calligraphic upper-lid ink arch framing a soulful dark-ink carved iris silhouette nestled
    inside a velvety warm-umber orbital socket (letting sculpted socket skin breathe at corners —
    ZERO spooky black sclera, ZERO missing-eyes smudge, 100% distinct from Minimalist & Graphic Cel!)."""
    pad = int(max(rx, ry) * 1.95)
    x0, y0 = max(0, int(cx - pad)), max(0, int(ey - pad))
    x1, y1 = min(TS, int(cx + pad)), min(TS, int(ey + pad))
    yy, xx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
    dx = (xx - cx) / rx
    dy = (yy - ey) / ry
    u_out = dx * float(side_sign)  # -1 = inner bridge, +1 = outer corner
    g = TILE_GRAIN[y0:y1, x0:x1]

    def corner_line(u):
        return -(outer_lift + fierce_tilt * 0.24) * u + 0.05 * (1.0 - u)

    def top_y(u):
        env = np.maximum(1.0 - u * u, 0.0) ** 0.62
        return (
            corner_line(u)
            - arch_height * env * (1.0 + 0.14 * u)
            + fierce_tilt * (0.44 * (1.0 - u))
        )

    def bot_y(u):
        env = np.maximum(1.0 - u * u, 0.0) ** 0.72
        return corner_line(u) + 0.68 * env * (1.0 - 0.06 * u)

    tc = top_y(u_out)
    bc = bot_y(u_out)

    # Subtle velvety inner-eye orbital shadow directly under the upper-lid arch (soft carved plane,
    # NOT solid black sclera — lets warm skin & socket tone breathe naturally at left/right corners!)
    inside_lid = (
        smoothstep(0.98, 0.72, np.abs(u_out))
        * smoothstep(tc - 0.04, tc + 0.10, dy)
        * smoothstep(bc + 0.14, bc - 0.12, dy)
    )
    under_lash_shd = smoothstep(0.75, 0.05, np.maximum(dy - tc, 0.0)) * inside_lid
    shd_patch = np.zeros((y1 - y0, x1 - x0, 4), dtype=np.uint8)
    shd_patch[..., :3] = np.array([34, 15, 13], dtype=np.uint8)
    shd_patch[..., 3] = np.clip(under_lash_shd * (0.34 if not arcane_glow else 0.26) * 255.0, 0, 255).astype(np.uint8)
    tile.alpha_composite(Image.fromarray(shd_patch, "RGBA"), dest=(x0, y0))

    # Soulful carved dark-ink iris silhouette nestled cleanly under the calligraphic upper lid arch!
    iris_cx = cx - side_sign * 4.0
    iris_cy = ey + ry * (0.04 if not arcane_glow else 0.0)
    iris_rx = 52.0 if not arcane_glow else 62.0
    iris_ry = 58.0 if not arcane_glow else 64.0
    ix = (xx - iris_cx) / iris_rx
    iy = (yy - iris_cy) / iris_ry
    ir = np.sqrt(ix * ix + iy * iy) + (g - 0.5) * 0.018

    # Clip iris cleanly beneath the calligraphic upper lid curve & gently at lower cheek contour
    lid_clip = smoothstep(tc - 0.05, tc + 0.07, dy) * smoothstep(bc + 0.14, bc - 0.04, dy)
    iris_sil = smoothstep(1.03, 0.84, ir) * lid_clip

    # Deep rich carved woodblock ink body (velvety charcoal-espresso top -> warm dark walnut lower rim)
    ink_top = np.array([16.0, 9.0, 9.0], dtype=np.float32)
    ink_bot = np.array([38.0, 21.0, 17.0], dtype=np.float32)
    t_bot = smoothstep(-0.30, 0.65, iy)
    rgb = ink_top * (1.0 - t_bot[..., None]) + ink_bot * t_bot[..., None]

    if arcane_glow:
        # Radiant glowing mystic woodblock iris on CAST (3,0)!
        iris_tint = smoothstep(1.05, 0.26, ir) * iris_sil
        core_l = 178.0 + 72.0 * smoothstep(0.75, 0.05, ir)
        iris_col = np.stack([core_l, core_l * 0.96, core_l * 0.92], axis=-1)
        rgb = rgb * (1.0 - iris_tint[..., None] * 0.94) + iris_col * (iris_tint[..., None] * 0.94)
    else:
        # Subtle warm matte tinted iris richness inside the lower half of the dark ink silhouette
        # (gives noble, subdued Eye Color depth without turning cartoonish or hollow-ringed!)
        outer_rim = smoothstep(0.72, 0.94, ir)
        center_pupil = smoothstep(0.46, 0.22, ir)
        lower_glaze = (
            smoothstep(0.94, 0.42, ir)
            * smoothstep(-0.08, 0.56, iy)
            * (1.0 - outer_rim * 0.70)
            * (1.0 - center_pupil * 0.72)
            * iris_sil
        )
        iris_tint = lower_glaze
        matte_l = 162.0
        iris_col = np.array([matte_l, matte_l * 0.96, matte_l * 0.92], dtype=np.float32)
        rgb = rgb * (1.0 - iris_tint[..., None] * 0.76) + iris_col * (iris_tint[..., None] * 0.76)

    # Crisp warm parchment upper-left gouache catchlight glint (keeps eyes alive & unmistakable on
    # Fair, #6b412a Deep Brown, AND #9bb4a0 Cool Sage at portrait AND Home Ortho 13.85!)
    gx = (ix + 0.30) * 0.90 + (iy + 0.28) * 0.42
    gy = -(ix + 0.30) * 0.42 + (iy + 0.28) * 0.90
    g1 = np.sqrt((gx / 0.30) ** 2 + (gy / 0.24) ** 2)
    glint1 = smoothstep(1.0, 0.20, g1) * (0.98 if arcane_glow else 0.95) * iris_sil
    rgb = rgb * (1.0 - glint1[..., None]) + WARM_GLINT_RGB * glint1[..., None]

    # Whisper-tiny warm opposite catchlight pip for sculpted glazed figurine charm
    g2 = np.sqrt(((ix - 0.28) / 0.13) ** 2 + ((iy - 0.34) / 0.11) ** 2)
    glint2 = smoothstep(1.0, 0.24, g2) * 0.36 * iris_sil
    rgb = rgb * (1.0 - glint2[..., None]) + WARM_GLINT_RGB * glint2[..., None]

    patch = np.zeros((y1 - y0, x1 - x0, 4), dtype=np.uint8)
    patch[..., :3] = np.clip(rgb * (0.96 + 0.08 * g[..., None]), 0, 255).astype(np.uint8)
    patch[..., 3] = np.clip(iris_sil * 255.0, 0, 255).astype(np.uint8)
    tile.alpha_composite(Image.fromarray(patch, "RGBA"), dest=(x0, y0))

    # Write R iris tint mask + unmistakable radiant B Cast glow!
    m_arr = np.asarray(mask, dtype=np.uint8).copy()
    iris_w = iris_tint * (1.0 - glint1 * 0.95) * (0.92 if arcane_glow else 0.84)
    m_arr[y0:y1, x0:x1, 0] = np.maximum(
        m_arr[y0:y1, x0:x1, 0], np.clip(iris_w * 255.0, 0, 255).astype(np.uint8)
    )
    if arcane_glow:
        glow_core = iris_sil * 1.0
        glow_halo = smoothstep(1.75, 0.45, ir) * 0.66
        glow_w = np.maximum(glow_core, glow_halo)
        m_arr[y0:y1, x0:x1, 2] = np.maximum(
            m_arr[y0:y1, x0:x1, 2], np.clip(glow_w * 255.0, 0, 255).astype(np.uint8)
        )
    m_arr[y0:y1, x0:x1, 3] = 255
    mask.paste(Image.fromarray(m_arr, "RGBA"))

    # Confident calligraphic woodblock upper eye-arch sweeping gracefully over the iris!
    us = np.linspace(-0.96, 1.00, 39)
    upper_pts = [
        (cx + float(u) * side_sign * rx, ey + float(top_y(np.clip(u, -1.0, 1.0))) * ry + 1.0)
        for u in us
    ]
    lx, ly = upper_pts[-1]
    upper_pts.append((lx + side_sign * 0.12 * rx, ly - 0.08 * ry))
    draw_stroke(
        tile,
        upper_pts,
        [5.0, 18.0, 28.0, 26.0, 15.0, 3.5],
        (18, 9, 9, 255),
        steps=92,
        dry_brush=0.08,
        softness=0.85,
        wobble=0.018,
    )
    # Subtle carved woodcut upper-lid fold echoing the brow-socket concavity
    cu = np.linspace(-0.74, 0.72, 23)
    crease_pts = [
        (cx + float(u) * side_sign * rx, ey + (float(top_y(u)) - 0.34) * ry) for u in cu
    ]
    draw_stroke(
        tile,
        crease_pts,
        [1.8, 5.8, 6.6, 4.0, 1.6],
        (46, 20, 16, 178),
        steps=52,
        dry_brush=0.10,
        softness=1.0,
    )
    # Delicate open outer-lower lid hint (gives carved definition without boxing the eye!)
    lu = np.linspace(-0.10, 0.78, 19)
    lower_pts = [
        (cx + float(u) * side_sign * rx, ey + float(bot_y(u)) * ry + 2.0) for u in lu
    ]
    draw_stroke(
        tile,
        lower_pts,
        [1.5, 4.8, 5.2, 3.5, 1.5],
        (44, 20, 16, 148),
        steps=40,
        dry_brush=0.10,
        softness=1.0,
    )


def _paint_iconic_nose_accent(tile: Image.Image, ny_tip: float, ny_base: float):
    """Crisp carved woodblock nose-base shadow & calligraphic ink accent (legible on ALL skin tones)."""
    mx = TS * 0.500
    # Rich velvety warm-umber carved under-nose wedge
    paint_soft_wash(tile, mx, ny_base - 6.0, 48.0, 18.0, (48, 20, 16), 0.42, falloff_pow=1.55)
    paint_soft_wash(
        tile,
        TS * 0.524,
        (ny_tip + ny_base) * 0.5 - 24.0,
        15.0,
        52.0,
        (56, 25, 20),
        0.18,
        angle_deg=8.0,
        falloff_pow=1.7,
    )
    # Crisp carved woodcut nose-base ink stroke
    draw_stroke(
        tile,
        [(mx - 28.0, ny_base - 6.0), (mx, ny_base + 5.0), (mx + 28.0, ny_base - 8.0)],
        [3.0, 8.8, 7.2, 3.0],
        (30, 14, 12, 226),
        steps=40,
        dry_brush=0.08,
        softness=0.85,
    )


def _paint_iconic_mouth(tile: Image.Image, expr_id: str, my: float):
    mx = TS * 0.500
    ink = (30, 14, 12, 248)
    if expr_id in ("idle", "blink_wave"):
        # Serene expressive storybook hand-inked smile + carved under-lip shadow crescent
        hw = 92.0
        paint_soft_wash(tile, mx, my + 8.0, 84.0, 16.0, (148, 66, 54), 0.22, falloff_pow=1.7)
        draw_stroke(
            tile,
            [
                (mx - hw, my - 10.0),
                (mx - hw * 0.34, my + 12.0),
                (mx + hw * 0.34, my + 12.0),
                (mx + hw, my - 10.0),
            ],
            [4.5, 11.0, 12.5, 11.0, 4.5],
            ink,
            steps=72,
            dry_brush=0.10,
            softness=0.95,
        )
        paint_soft_wash(tile, mx, my + 36.0, 56.0, 13.0, (48, 22, 18), 0.32, falloff_pow=1.6)
    elif expr_id == "combat":
        hw = 82.0
        draw_stroke(
            tile,
            [(mx - hw, my + 6.0), (mx, my - 5.0), (mx + hw, my + 6.0)],
            [5.0, 12.5, 13.0, 12.5, 5.0],
            ink,
            steps=64,
            dry_brush=0.10,
            softness=0.95,
        )
        paint_soft_wash(tile, mx, my + 34.0, 58.0, 14.0, (46, 20, 16), 0.36, falloff_pow=1.55)
    elif expr_id == "attack":
        # Dramatic carved woodblock war-cry mouth (rich dark ink cavity + subtle upper lip line)
        hw, hh = 104.0, 62.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        top_pts = [
            eval_quad((mx - hw, my + 6), (mx, my - hh * 0.64), (mx + hw, my + 6), i / 28.0)
            for i in range(29)
        ]
        bot_pts = [
            eval_quad((mx + hw, my + 6), (mx, my + hh * 0.90), (mx - hw, my + 6), i / 28.0)
            for i in range(29)
        ]
        d.polygon(top_pts + bot_pts, fill=(44, 18, 18, 248))
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.9))
        tile.alpha_composite(layer)
        draw_stroke(
            tile,
            [(mx - hw - 4, my + 6), (mx, my - hh * 0.64), (mx + hw + 4, my + 6)],
            [5.5, 14.0, 5.5],
            ink,
            steps=76,
            dry_brush=0.09,
            softness=0.9,
        )
        draw_stroke(
            tile,
            [(mx - hw, my + 6), (mx, my + hh * 0.90), (mx + hw, my + 6)],
            [4.5, 10.5, 4.5],
            ink,
            steps=76,
            dry_brush=0.09,
            softness=0.9,
        )
        paint_soft_wash(tile, mx, my + 56.0, 62.0, 14.0, (46, 20, 16), 0.30, falloff_pow=1.6)
    elif expr_id == "cast":
        rx, ry = 48.0, 28.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        ImageDraw.Draw(layer).ellipse((mx - rx, my - ry, mx + rx, my + ry), fill=(48, 20, 22, 242))
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.9))
        tile.alpha_composite(layer)
        oval = [
            (mx + rx * math.cos(a), my + ry * math.sin(a)) for a in np.linspace(0, 2 * math.pi, 37)
        ]
        draw_stroke(
            tile, oval, [5.5, 10.0, 5.5, 10.0, 5.5], ink, steps=56, dry_brush=0.09, softness=0.95
        )
    elif expr_id == "hurt":
        hw = 88.0
        pts = [
            (mx - hw, my + 13.0),
            (mx - hw * 0.34, my - 11.0),
            (mx, my + 6.0),
            (mx + hw * 0.34, my - 11.0),
            (mx + hw, my + 13.0),
        ]
        draw_stroke(
            tile, pts, [5.0, 13.0, 12.0, 13.0, 5.0], ink, steps=64, dry_brush=0.10, softness=0.95
        )
        paint_soft_wash(tile, mx, my + 36.0, 56.0, 13.0, (48, 22, 18), 0.28, falloff_pow=1.65)
    elif expr_id == "ko":
        rx, ry = 48.0, 22.0
        mx_k, my_k = mx + 5.0, my + 6.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        ImageDraw.Draw(layer).ellipse(
            (mx_k - rx, my_k - ry, mx_k + rx, my_k + ry), fill=(46, 20, 22, 238)
        )
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.9))
        tile.alpha_composite(layer)
        oval = [
            (mx_k + rx * math.cos(a), my_k + ry * math.sin(a))
            for a in np.linspace(0, 2 * math.pi, 33)
        ]
        draw_stroke(tile, oval, [5.0, 9.0, 5.0], ink, steps=48, dry_brush=0.10, softness=1.0)
    elif expr_id == "victory":
        hw = 104.0
        paint_soft_wash(tile, mx, my + 10.0, 98.0, 22.0, (166, 74, 62), 0.28, falloff_pow=1.6)
        draw_stroke(
            tile,
            [(mx - hw, my - 16.0), (mx, my + 28.0), (mx + hw, my - 16.0)],
            [5.0, 13.0, 15.0, 13.0, 5.0],
            ink,
            steps=72,
            dry_brush=0.09,
            softness=0.9,
        )
        paint_soft_wash(tile, mx, my + 44.0, 58.0, 13.0, (48, 22, 18), 0.26, falloff_pow=1.65)


def build_sculpted_iconic_tile(lm: dict, expr_id: str):
    tile = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    mask = Image.new("RGBA", (TS, TS), (0, 0, 0, 255))
    elx = TS * lm["eye_u_left"]
    erx = TS * lm["eye_u_right"]
    ey = TS * (lm["eye_v"] + 0.004)
    by = TS * (lm["brow_v"] + 0.014)
    ny_tip = TS * lm["nose_tip_v"]
    ny_base = TS * lm["nose_base_v"]
    my = TS * lm["mouth_v"]
    mx = TS * 0.500
    wood_ink = (20, 10, 9, 254)

    _paint_iconic_nose_accent(tile, ny_tip, ny_base)

    if expr_id == "idle":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_iconic_orbital_socket(tile, cx, ey, s, depth_scale=1.08, tilt_deg=-7.0)
            _paint_iconic_woodblock_eye(tile, mask, cx, ey, s)
        brow_l = [(elx - 122, by + 16), (elx - 18, by - 20), (elx + 98, by + 4)]
        paint_tapered_brow_pair(
            tile, mask, brow_l, (9.0, 27.0, 38.0, 36.0), shadow_alpha=0.18, under_ink_alpha=0.46
        )

    elif expr_id == "combat":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_iconic_orbital_socket(tile, cx, ey + 2, s, depth_scale=1.22, tilt_deg=-10.0)
            _paint_iconic_woodblock_eye(
                tile, mask, cx, ey + 4, s, rx=96.0, ry=56.0, arch_height=0.76, fierce_tilt=0.46
            )
        paint_soft_wash(tile, mx, by + 40.0, 36.0, 30.0, (40, 16, 14), 0.34, falloff_pow=1.6)
        brow_l = [(elx - 124, by - 12), (elx - 8, by - 10), (elx + 104, by + 26)]
        paint_tapered_brow_pair(
            tile, mask, brow_l, (10.0, 30.0, 41.0, 39.0), shadow_alpha=0.20, under_ink_alpha=0.56
        )

    elif expr_id == "attack":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_iconic_orbital_socket(tile, cx, ey + 2, s, depth_scale=1.32, tilt_deg=-12.0)
            _paint_iconic_woodblock_eye(
                tile, mask, cx, ey + 4, s, rx=98.0, ry=54.0, arch_height=0.74, fierce_tilt=0.58
            )
        for sx in (-16, 16):
            draw_stroke(
                tile,
                [(mx + sx, by + 10), (mx + sx * 0.78, by + 56)],
                [3.0, 8.5, 2.5],
                (34, 15, 13, 215),
                steps=24,
                dry_brush=0.08,
                softness=0.9,
            )
        brow_l = [(elx - 126, by - 22), (elx - 4, by - 4), (elx + 106, by + 36)]
        paint_tapered_brow_pair(
            tile, mask, brow_l, (10.5, 32.0, 43.0, 40.0), shadow_alpha=0.22, under_ink_alpha=0.60
        )

    elif expr_id == "cast":
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_iconic_orbital_socket(tile, cx, ey - 2, s, depth_scale=1.14, tilt_deg=-5.0)
            _paint_iconic_woodblock_eye(
                tile, mask, cx, ey - 2, s, rx=100.0, ry=72.0, arch_height=0.96, arcane_glow=True
            )
            # Soft outer mystical halo in B-channel ONLY on Cast tile (3,0)!
            paint_mask_wash(mask, cx, ey - 2.0, 128.0, 84.0, 2, peak=0.84, falloff_pow=1.7)
        brow_l = [(elx - 120, by), (elx - 16, by - 36), (elx + 98, by - 10)]
        paint_tapered_brow_pair(
            tile, mask, brow_l, (9.0, 26.0, 36.0, 34.0), shadow_alpha=0.16, under_ink_alpha=0.44
        )

    elif expr_id == "hurt":
        # Crisp hand-inked '> <' woodblock wince creases tucked in deep sculpted sockets
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_iconic_orbital_socket(tile, cx, ey + 4, s, depth_scale=1.22, tilt_deg=8.0)
            draw_stroke(
                tile,
                [(cx + s * 74, ey - 32), (cx - s * 48, ey + 4), (cx + s * 74, ey + 34)],
                [6.5, 22.0, 27.0, 21.0, 6.5],
                wood_ink,
                steps=64,
                dry_brush=0.09,
                softness=0.9,
            )
            # Crisp carved outer tension crease
            draw_stroke(
                tile,
                [(cx + s * 66, ey + 2), (cx + s * 102, ey - 10)],
                [3.0, 6.5, 2.0],
                (36, 16, 14, 195),
                steps=22,
                dry_brush=0.09,
                softness=0.85,
            )
        brow_l = [(elx - 114, by + 28), (elx - 8, by - 2), (elx + 100, by - 20)]
        paint_tapered_brow_pair(
            tile, mask, brow_l, (7.5, 26.0, 36.0, 34.0), shadow_alpha=0.14, under_ink_alpha=0.46
        )

    elif expr_id == "ko":
        # Unmistakable hand-inked carved 'X' woodblock eyes tucked in deepened tired sockets!
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_iconic_orbital_socket(tile, cx, ey + 8, s, depth_scale=1.28, tilt_deg=6.0)
            draw_stroke(
                tile,
                [(cx - 60, ey - 34), (cx - 2, ey + 2), (cx + 60, ey + 34)],
                [6.5, 21.0, 25.0, 21.0, 6.5],
                wood_ink,
                steps=52,
                dry_brush=0.09,
                softness=0.9,
            )
            draw_stroke(
                tile,
                [(cx + 60, ey - 34), (cx + 2, ey + 2), (cx - 60, ey + 34)],
                [6.5, 20.0, 24.0, 20.0, 6.5],
                wood_ink,
                steps=52,
                dry_brush=0.09,
                softness=0.9,
            )
        brow_l = [(elx - 112, by + 30), (elx - 10, by + 8), (elx + 96, by - 4)]
        paint_tapered_brow_pair(
            tile, mask, brow_l, (6.5, 23.0, 32.0, 30.0), shadow_alpha=0.12, under_ink_alpha=0.38
        )

    elif expr_id == "victory":
        # Joyful sweeping upturned calligraphic ink-arcs nestled in warm lifted sockets
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_iconic_orbital_socket(tile, cx, ey - 10, s, depth_scale=0.86, tilt_deg=-6.0)
            paint_soft_wash(tile, cx + s * 6.0, ey + 56.0, 96.0, 42.0, (186, 80, 66), 0.24, falloff_pow=1.7)
            draw_stroke(
                tile,
                [
                    (cx - s * 78, ey + 14),
                    (cx - s * 6, ey - 40),
                    (cx + s * 76, ey + 10),
                    (cx + s * 96, ey - 4),
                ],
                [6.5, 22.0, 28.0, 21.0, 6.0],
                wood_ink,
                steps=68,
                dry_brush=0.08,
                softness=0.85,
            )
        brow_l = [(elx - 116, by + 2), (elx - 16, by - 32), (elx + 98, by - 8)]
        paint_tapered_brow_pair(
            tile, mask, brow_l, (7.0, 24.0, 34.0, 32.0), shadow_alpha=0.12, under_ink_alpha=0.40
        )

    elif expr_id == "blink_wave":
        # Peaceful graceful downward carved ink-lash arcs with serene Neutral smile & brows
        for cx, s in ((elx, -1), (erx, 1)):
            _paint_iconic_orbital_socket(tile, cx, ey + 2, s, depth_scale=1.04, tilt_deg=-6.0)
            draw_stroke(
                tile,
                [
                    (cx - s * 78, ey - 8),
                    (cx, ey + 28),
                    (cx + s * 78, ey - 10),
                    (cx + s * 96, ey - 18),
                ],
                [5.5, 20.0, 26.0, 18.0, 5.0],
                wood_ink,
                steps=68,
                dry_brush=0.08,
                softness=0.85,
            )
        brow_l = [(elx - 122, by + 16), (elx - 18, by - 20), (elx + 98, by + 4)]
        paint_tapered_brow_pair(
            tile, mask, brow_l, (9.0, 27.0, 38.0, 36.0), shadow_alpha=0.18, under_ink_alpha=0.46
        )

    _paint_iconic_mouth(tile, expr_id, my)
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
    glow_hue = np.maximum(eye_lin, 0.08) + np.array([0.18, 0.22, 0.28], dtype=np.float32) * 0.35
    comp = comp + glow_hue * bm * 0.95 * np.maximum(alpha, 0.35) * 0.88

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
        pd.rectangle((x0 - 4, y0 - 2, x0 + 250, y0 + 22), fill=(32, 24, 22))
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
