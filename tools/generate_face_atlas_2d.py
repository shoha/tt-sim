"""Generate Style B+ (Painted Tabletop Miniature) 2x-supersampled 2D gouache face atlas for tt-sim.

Art direction: Wildermyth / Firewatch / hand-painted matte resin miniature.
  - Proportioned matte almond eyes with muted warm parchment-cream sclera (never #FFFFFF)
  - Earthy matte tintable iris (R mask), deep walnut pupil, single tiny warm-parchment matte dab
    (zero twin glossy anime catchlight dots)
  - Enriched warm-sepia hand-brushed upper-lid framing (+14% crispness for Home Ortho 13.85 read,
    zero harsh black manga eyeliner or outer wing flicks)
  - Textured dry-brush gouache eyebrows (G mask) with clean spatial separation from iris (zero BC7 bleed)
  - Wider (+15%), warmer Neutral mouth aligned cleanly along BaseBody's 3D lip seam (V = 0.780) with
    softened under-lip shadow so it integrates smoothly over BaseBody's sculpted 3D lips

Run with:
  uv run --with pillow --with numpy python3 tools/generate_face_atlas_2d.py

Outputs:
  - assets/materials/face_atlas_2d.png       (2048x1024 RGBA, 4x2 grid of 512x512 tiles)
  - assets/materials/face_atlas_2d_mask.png  (2048x1024 RGBA opaque-alpha tint mask:
      R = iris tint weight, G = brow tint weight, B = subtle arcane glow on Cast tile (3,0) only)

Production tile layout (col, row) matching Mpfb2ExpressionController:
  (0,0) Idle / Neutral        (1,0) Combat / Determined
  (2,0) Attack / Battle Cry   (3,0) Cast / Mystic Focus
  (0,1) Hurt / Wince          (1,1) KO / Downed
  (2,1) Victory / Joy         (3,1) Blink / Friendly Wave
"""

import argparse
import math
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_OUT_ATLAS = os.path.join(REPO_ROOT, "assets/materials/face_atlas_2d.png")
DEFAULT_OUT_MASK = os.path.join(REPO_ROOT, "assets/materials/face_atlas_2d_mask.png")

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

# Calibrated directly against Wave 9.1 BaseBody UVMap_Face2D (UV2) 3D landmarks:
#   eyes at U = 0.294 / 0.706, V = 0.428 (below brow ridge, clear of nose bridge & fringes)
#   brows at V = 0.26..0.33 (clean separation from eyes for zero BC7 R/G mask bleed)
#   nose tip at U = 0.500, V = 0.571; under-nose shadow at V = 0.598
#   3D lip parting seam at U = 0.385..0.615, V = 0.780; mentolabial hollow at V = 0.818
EYE_L_X = TS * 0.294
EYE_R_X = TS * 0.706
EYE_Y = TS * 0.428
MOUTH_X = TS * 0.500
MOUTH_Y = TS * 0.780

# Warm roasted-sepia miniature ink & gouache palette (never harsh digital black or pure white).
INK_SEPIA = (56, 34, 26, 250)
INK_LASH = (50, 30, 23, 252)
INK_LIP = (76, 44, 36, 224)
SCLERA_PARCHMENT = np.array([222.0, 210.0, 192.0], dtype=np.float32)
SCLERA_SHADOW = np.array([150.0, 130.0, 114.0], dtype=np.float32)
SCLERA_CORNER = np.array([176.0, 142.0, 124.0], dtype=np.float32)
PUPIL_WALNUT = np.array([36.0, 24.0, 20.0], dtype=np.float32)
DAB_PARCHMENT = np.array([232.0, 222.0, 204.0], dtype=np.float32)


def parse_args():
    parser = argparse.ArgumentParser(
        description="Generate Style B+ Painted Tabletop Miniature 2D face atlas for tt-sim"
    )
    parser.add_argument("--atlas", default=DEFAULT_OUT_ATLAS, help="Output RGBA atlas PNG path")
    parser.add_argument("--mask", default=DEFAULT_OUT_MASK, help="Output RGBA mask PNG path")
    parser.add_argument("--preview", default="", help="Optional composited JPEG preview path")
    return parser.parse_args()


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


def gouache_grain(h: int, w: int, seed: int = 202) -> np.ndarray:
    """Multi-octave cold-press paper & dry-brush gouache texture centered around 0.5."""
    n1 = _noise_layer(h, w, 26, seed)
    n2 = _noise_layer(h, w, 68, seed + 17)
    n3 = _noise_layer(h, w, 175, seed + 43)
    return np.clip(0.45 * n1 + 0.35 * n2 + 0.20 * n3, 0.0, 1.0)


TILE_GRAIN = gouache_grain(TS, TS, 202)


def uv2_safe_vignette(ts: int = TS) -> np.ndarray:
    """Zero-seam alpha fade comfortably inside UV2 safe bounds [0.015..0.985]."""
    yy, xx = np.mgrid[0:ts, 0:ts].astype(np.float32) / float(ts)
    vx = smoothstep(0.035, 0.095, xx) * smoothstep(0.965, 0.905, xx)
    vy = smoothstep(0.045, 0.105, yy) * smoothstep(0.955, 0.895, yy)
    return vx * vy


UV2_VIGNETTE = uv2_safe_vignette(TS)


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
            sy0 = max(0, -dy)
            sy1 = rgb.shape[0] - max(0, dy)
            sx0 = max(0, -dx)
            sx1 = rgb.shape[1] - max(0, dx)
            ty0 = max(0, dy)
            ty1 = rgb.shape[0] - max(0, -dy)
            tx0 = max(0, dx)
            tx1 = rgb.shape[1] - max(0, -dx)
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
    """Premultiplied Lanczos downsample + 12-pass RGB border bleed for clean mipmaps."""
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
    """Downsamples mask cleanly with opaque alpha = 255 so fix_alpha_border cannot bleed R/G."""
    small = full_mask.resize((out_w, out_h), Image.Resampling.LANCZOS)
    arr = np.asarray(small, dtype=np.uint8).copy()
    # Keep R and G strictly mutually exclusive (zero cross-channel leakage on boundaries).
    both = (arr[..., 0] > 0) & (arr[..., 1] > 0)
    if np.any(both):
        r_dom = arr[..., 0] >= arr[..., 1]
        arr[..., 1] = np.where(both & r_dom, 0, arr[..., 1])
        arr[..., 0] = np.where(both & (~r_dom), 0, arr[..., 0])
    arr[..., 3] = 255
    return Image.fromarray(arr, "RGBA")


def draw_gouache_stroke(
    layer_rgba: Image.Image,
    pts,
    widths,
    color_rgba,
    grain: np.ndarray = TILE_GRAIN,
    steps=110,
    dry_brush=0.20,
    softness=1.5,
    wobble=0.042,
):
    """Paints an organic hand-brushed gouache stroke with zero stray background speckles."""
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
        w *= 1.0 + wobble * math.sin(t * 17.0 + x * 0.024) + (wobble * 0.55) * math.cos(t * 29.0)
        r = max(w * 0.5, 1.0)
        d.ellipse((x - r, y - r, x + r, y + r), fill=(255, 255, 255, 255))
    if softness > 0.2:
        tmp = tmp.filter(ImageFilter.GaussianBlur(radius=softness))
    mask = np.asarray(tmp, dtype=np.float32)[..., 3] / 255.0
    if dry_brush > 0.0:
        support = smoothstep(0.02, 0.18, mask)
        edge = smoothstep(0.12, 0.78, mask + (grain - 0.5) * dry_brush * 1.15)
        mask = np.clip(
            support * edge * (1.0 - dry_brush * 0.22 + dry_brush * 0.40 * grain), 0.0, 1.0
        )
    col = np.array(color_rgba[:3], dtype=np.float32)
    rgb = np.clip(col[None, None, :] * (0.93 + 0.14 * grain[..., None]), 0.0, 255.0)
    alpha = mask * (color_rgba[3] / 255.0)

    patch = np.zeros((TS, TS, 4), dtype=np.uint8)
    patch[..., :3] = rgb.astype(np.uint8)
    patch[..., 3] = np.clip(alpha * 255.0, 0, 255).astype(np.uint8)
    layer_rgba.alpha_composite(Image.fromarray(patch, "RGBA"))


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
        r = max(w * 0.5, 1.0)
        d.ellipse((x - r, y - r, x + r, y + r), fill=255)
    if softness > 0.2:
        tmp = tmp.filter(ImageFilter.GaussianBlur(radius=softness))
    m_arr = np.asarray(mask_rgba, dtype=np.uint8).copy()
    t_arr = np.asarray(tmp, dtype=np.uint8)
    m_arr[..., channel] = np.maximum(m_arr[..., channel], t_arr)
    m_arr[..., 3] = 255
    mask_rgba.paste(Image.fromarray(m_arr, "RGBA"))


def paint_soft_oval_wash(
    tile_rgba: Image.Image,
    cx: float,
    cy: float,
    rx: float,
    ry: float,
    rgb_u8,
    alpha_peak: float,
    grain: np.ndarray = TILE_GRAIN,
    angle_deg: float = 0.0,
    grain_amt: float = 0.26,
    falloff_pow: float = 1.65,
):
    pad = int(max(rx, ry) * 1.45) + 4
    x0, y0 = max(0, int(cx - pad)), max(0, int(cy - pad))
    x1, y1 = min(TS, int(cx + pad)), min(TS, int(cy + pad))
    if x1 <= x0 or y1 <= y0:
        return
    yy, xx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
    dx = xx - cx
    dy = yy - cy
    if abs(angle_deg) > 0.01:
        rad = math.radians(angle_deg)
        ca, sa = math.cos(rad), math.sin(rad)
        rx_p = dx * ca + dy * sa
        ry_p = -dx * sa + dy * ca
    else:
        rx_p, ry_p = dx, dy
    r = np.sqrt((rx_p / rx) ** 2 + (ry_p / ry) ** 2)
    w = np.clip(1.0 - r, 0.0, 1.0) ** falloff_pow
    g = grain[y0:y1, x0:x1]
    w *= np.clip(1.0 - grain_amt * 0.5 + grain_amt * g, 0.0, 1.25)
    a = np.clip(w * alpha_peak, 0.0, 1.0)
    patch = np.zeros((y1 - y0, x1 - x0, 4), dtype=np.uint8)
    col = np.array(rgb_u8, dtype=np.float32)
    patch[..., :3] = np.clip(col[None, None, :] * (0.94 + 0.12 * g[..., None]), 0, 255).astype(
        np.uint8
    )
    patch[..., 3] = np.clip(a * 255.0, 0, 255).astype(np.uint8)
    tile_rgba.alpha_composite(Image.fromarray(patch, "RGBA"), dest=(x0, y0))


def paint_almond_eye(
    tile_rgba: Image.Image,
    mask_rgba: Image.Image,
    cx: float,
    cy: float,
    side_sign: int,
    rx: float = 96.0,
    ry: float = 64.0,
    upper_lid_drop: float = 0.22,
    lower_lid_lift: float = 0.10,
    iris_scale: float = 0.68,
    pupil_scale: float = 0.31,
    fierce_tilt: float = 0.0,
    arcane_glow: bool = False,
):
    """Style B+ Painted Tabletop Miniature almond eye:
    muted warm parchment sclera, earthy matte tintable iris (R), single tiny warm matte dab,
    and +14% enriched warm-sepia upper-lid framing for crisp Home Ortho 13.85 read."""
    grain = TILE_GRAIN

    # Enriched warm-sepia orbital upper-lid shadow & gentle lower-lid warmth.
    paint_soft_oval_wash(
        tile_rgba,
        cx,
        cy - ry * 0.42,
        rx * 1.18,
        ry * 0.72,
        (108, 60, 46),
        0.29,
        grain,
        angle_deg=-side_sign * 4.0,
        grain_amt=0.26,
        falloff_pow=1.65,
    )
    paint_soft_oval_wash(
        tile_rgba,
        cx,
        cy + ry * 0.70,
        rx * 0.94,
        ry * 0.38,
        (116, 70, 56),
        0.16,
        grain,
        grain_amt=0.25,
        falloff_pow=1.70,
    )

    pad = int(max(rx, ry) * 1.65)
    x0, y0 = max(0, int(cx - pad)), max(0, int(cy - pad))
    x1, y1 = min(TS, int(cx + pad)), min(TS, int(cy + pad))
    yy, xx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
    dx = (xx - cx) / rx
    dy = (yy - cy) / ry
    u_out = dx * float(side_sign)
    g = grain[y0:y1, x0:x1]

    def top_y(u):
        return -1.0 + upper_lid_drop + 0.44 * (u * u) - 0.10 * u + fierce_tilt * (-0.34 * u)

    def bot_y(u):
        return 1.0 - lower_lid_lift - 0.40 * (u * u) - 0.06 * u

    tc = top_y(u_out)
    bc = bot_y(u_out)
    horiz = smoothstep(1.02, 0.87, np.abs(dx) + (g - 0.5) * 0.03)
    eye_open = horiz * smoothstep(tc - 0.10, tc + 0.08, dy) * smoothstep(bc + 0.10, bc - 0.08, dy)

    # Muted warm parchment-cream sclera (never pure #FFFFFF) with warm sepia upper-lid shadow.
    lid_dist = np.maximum(dy - tc, 0.0)
    lid_shd = np.clip(1.0 - lid_dist / 0.74, 0.0, 1.0) ** 1.25
    corner_shd = smoothstep(0.40, 0.98, np.abs(dx))

    rgb = (
        SCLERA_PARCHMENT * (1.0 - 0.72 * lid_shd[..., None])
        + SCLERA_SHADOW * (0.72 * lid_shd[..., None])
    )
    rgb = rgb * (1.0 - 0.46 * corner_shd[..., None]) + SCLERA_CORNER * (0.46 * corner_shd[..., None])

    # Earthy matte tintable iris tucked naturally beneath the upper lid.
    iris_r_px = ry * (1.06 * iris_scale)
    ix = (xx - cx) / iris_r_px
    iy = (yy - (cy - ry * 0.04)) / iris_r_px
    ir = np.sqrt(ix * ix + iy * iy) + (g - 0.5) * 0.04
    iris_mask = smoothstep(1.04, 0.87, ir) * eye_open

    soft_rim = smoothstep(0.68, 1.02, ir)
    lower_warm = smoothstep(-0.35, 0.78, iy)
    iris_lum = (0.43 + 0.22 * lower_warm) * (1.0 - 0.36 * lid_shd) * (1.0 - 0.42 * soft_rim)
    if arcane_glow:
        iris_lum = np.clip(iris_lum + 0.20 * np.exp(-(((ir - 0.56) / 0.24) ** 2)), 0.0, 0.84)
    iris_rgb = np.stack([iris_lum * 255.0, iris_lum * 246.0, iris_lum * 238.0], axis=-1)
    rgb = rgb * (1.0 - iris_mask[..., None]) + iris_rgb * iris_mask[..., None]

    # Deep warm-walnut pupil.
    pr = ir / max(pupil_scale / iris_scale, 0.12)
    pupil_mask = smoothstep(1.05, 0.82, pr) * iris_mask
    rgb = rgb * (1.0 - pupil_mask[..., None]) + PUPIL_WALNUT * pupil_mask[..., None]

    # Single tiny matte warm-parchment light dab (zero twin glossy anime sparkles).
    dab_r = np.sqrt(((ix + 0.28) / 0.16) ** 2 + ((iy + 0.24) / 0.15) ** 2)
    dab_mask = smoothstep(1.05, 0.42, dab_r) * 0.56 * eye_open
    rgb = rgb * (1.0 - dab_mask[..., None]) + DAB_PARCHMENT * dab_mask[..., None]

    rgb = np.clip(rgb * (0.94 + 0.12 * g[..., None]), 0.0, 255.0)
    patch = np.zeros((y1 - y0, x1 - x0, 4), dtype=np.uint8)
    patch[..., :3] = rgb.astype(np.uint8)
    patch[..., 3] = np.clip(eye_open * 255.0, 0, 255).astype(np.uint8)
    tile_rgba.alpha_composite(Image.fromarray(patch, "RGBA"), dest=(x0, y0))

    # Write R (iris tint) and B (Cast-only arcane glow) cleanly into opaque-alpha mask.
    iris_w = iris_mask * (1.0 - pupil_mask) * (1.0 - dab_mask * 0.88) * (1.0 - 0.30 * soft_rim) * 0.84
    glow_w = (iris_mask * (1.0 - pupil_mask) * 0.70) if arcane_glow else np.zeros_like(iris_mask)
    m_arr = np.asarray(mask_rgba, dtype=np.uint8).copy()
    m_arr[y0:y1, x0:x1, 0] = np.maximum(
        m_arr[y0:y1, x0:x1, 0], np.clip(iris_w * 255.0, 0, 255).astype(np.uint8)
    )
    m_arr[y0:y1, x0:x1, 2] = np.maximum(
        m_arr[y0:y1, x0:x1, 2], np.clip(glow_w * 255.0, 0, 255).astype(np.uint8)
    )
    m_arr[y0:y1, x0:x1, 3] = 255
    mask_rgba.paste(Image.fromarray(m_arr, "RGBA"))

    # Enriched warm-sepia upper-lid framing (+14% crispness for Home Ortho 13.85 read,
    # zero black manga eyeliner, zero outer wing flick).
    upper_pts = [
        (
            cx + (-0.96 + k / 32.0 * 1.94) * side_sign * rx,
            cy + top_y(-0.96 + k / 32.0 * 1.94) * ry + 1.5,
        )
        for k in range(33)
    ]
    draw_gouache_stroke(
        tile_rgba,
        upper_pts,
        [7.5, 17.5, 22.0, 18.5, 8.5],
        INK_LASH,
        grain,
        steps=80,
        dry_brush=0.19,
        softness=1.5,
    )

    # Warm sepia upper-lid crease shadow.
    crease_pts = [
        (cx - side_sign * rx * 0.70, cy + (top_y(-0.70) - 0.34) * ry),
        (cx + side_sign * rx * 0.02, cy + (top_y(0.02) - 0.40) * ry),
        (cx + side_sign * rx * 0.72, cy + (top_y(0.72) - 0.30) * ry),
    ]
    draw_gouache_stroke(
        tile_rgba,
        crease_pts,
        [3.5, 8.5, 3.5],
        (94, 52, 40, 168),
        grain,
        steps=48,
        dry_brush=0.22,
        softness=2.8,
    )

    # Delicate warm brown lower-lid rim.
    lower_pts = [
        (
            cx + (-0.62 + k / 20.0 * 1.40) * side_sign * rx,
            cy + bot_y(-0.62 + k / 20.0 * 1.40) * ry + 1.5,
        )
        for k in range(21)
    ]
    draw_gouache_stroke(
        tile_rgba,
        lower_pts,
        [3.0, 7.0, 7.5, 4.0],
        (92, 55, 44, 165),
        grain,
        steps=48,
        dry_brush=0.22,
        softness=2.0,
    )


def paint_brow_pair(
    tile_rgba: Image.Image,
    mask_rgba: Image.Image,
    left_pts,
    widths,
    under_shadow_alpha: float = 0.14,
    furrow_lines: bool = False,
):
    """Paints textured dry-brush gouache eyebrows into tile (neutral base) & mask.g."""
    grain = TILE_GRAIN
    right_pts = mirror_pts(left_pts)
    if under_shadow_alpha > 0.005:
        for pts in (left_pts, right_pts):
            sh_pts = [(x, y + 11.0) for (x, y) in pts]
            draw_gouache_stroke(
                tile_rgba,
                sh_pts,
                [w * 1.22 for w in widths],
                (98, 54, 42, int(255 * under_shadow_alpha)),
                grain,
                steps=90,
                dry_brush=0.16,
                softness=9.0,
            )

    for pts in (left_pts, right_pts):
        draw_gouache_stroke(
            tile_rgba,
            [(x, y + 2.0) for (x, y) in pts],
            [w * 1.04 for w in widths],
            (204, 198, 190, 255),
            grain,
            steps=110,
            dry_brush=0.24,
            softness=1.6,
        )
        draw_gouache_stroke(
            tile_rgba,
            [(x, y - 2.5) for (x, y) in pts],
            [w * 0.64 for w in widths],
            (238, 232, 224, 215),
            grain,
            steps=110,
            dry_brush=0.26,
            softness=1.6,
        )
        draw_mask_stroke(mask_rgba, pts, [w * 1.32 for w in widths], 1, steps=110, softness=2.0)

    if furrow_lines:
        for sx in (-16, 16):
            draw_gouache_stroke(
                tile_rgba,
                [
                    (TS * 0.5 + sx, TS * 0.275),
                    (TS * 0.5 + sx * 0.82, TS * 0.305),
                    (TS * 0.5 + sx * 0.90, TS * 0.335),
                ],
                [3, 7, 2.5],
                (92, 52, 42, 168),
                grain,
                steps=40,
                dry_brush=0.22,
                softness=1.6,
            )


def paint_mouth(tile_rgba: Image.Image, expr_id: str):
    """Paints cohesive Style B+ miniature mouths calibrated to BaseBody's 3D lip ridge."""
    grain = TILE_GRAIN
    mx, my = MOUTH_X, MOUTH_Y
    ivory_muted = (232, 220, 198, 255)
    interior = (88, 38, 42, 255)
    tongue = (166, 80, 74, 255)
    lip_wash_col = (178, 94, 82)

    if expr_id in ("idle", "blink_wave"):
        # Style B+ polish: widened +15% (hw = 118 px vs spike's 101.5 px) along 3D lip seam
        # V = 0.780, gentle warm approachable lip curve, and softened lower mentolabial shadow
        # so zero pinched/double-crease artifact appears across BaseBody's sculpted 3D lips.
        hw = 118.0
        curve = 17.0 if expr_id == "idle" else 20.5
        # Soft warm lip tint harmonizing with upper & lower 3D lip planes.
        paint_soft_oval_wash(
            tile_rgba,
            mx,
            my - 5.0,
            hw * 0.78,
            16.0,
            (166, 86, 76),
            0.18,
            grain,
            falloff_pow=1.55,
        )
        paint_soft_oval_wash(
            tile_rgba,
            mx,
            my + 11.0,
            hw * 0.80,
            21.0,
            lip_wash_col,
            0.22,
            grain,
            falloff_pow=1.60,
        )
        # Gentle warm approachable lip parting stroke riding directly inside the 3D lip groove.
        pts = [(mx - hw, my - 3.0), (mx, my + curve), (mx + hw, my - 3.0)]
        draw_gouache_stroke(
            tile_rgba,
            pts,
            [3.8, 8.8, 9.8, 8.8, 3.8],
            INK_LIP,
            grain,
            steps=76,
            dry_brush=0.20,
            softness=1.7,
        )
        # Subtle corner warmth so the wider mouth terminates softly without pinching.
        for s in (-1, 1):
            paint_soft_oval_wash(
                tile_rgba,
                mx + s * (hw - 4.0),
                my - 2.0,
                16.0,
                10.0,
                (118, 66, 56),
                0.10,
                grain,
                falloff_pow=1.6,
            )
        # Softened under-lip mentolabial shadow tucked gently at V = 0.818 below lower lip peak.
        paint_soft_oval_wash(
            tile_rgba,
            mx,
            my + 38.0,
            hw * 0.46,
            12.0,
            (104, 58, 48),
            0.11,
            grain,
            falloff_pow=1.75,
        )

    elif expr_id == "combat":
        hw = 104.0
        paint_soft_oval_wash(
            tile_rgba, mx, my + 4.0, hw * 0.74, 18.0, lip_wash_col, 0.22, grain, falloff_pow=1.6
        )
        pts = [
            (mx - hw, my + 5.0),
            (mx - hw * 0.22, my - 4.0),
            (mx + hw * 0.24, my - 3.0),
            (mx + hw, my + 4.0),
        ]
        draw_gouache_stroke(
            tile_rgba,
            pts,
            [5.5, 10.5, 9.8, 5.0],
            INK_SEPIA,
            grain,
            steps=64,
            dry_brush=0.20,
            softness=1.6,
        )
        paint_soft_oval_wash(
            tile_rgba, mx, my + 32.0, hw * 0.42, 11.0, (104, 58, 48), 0.14, grain, falloff_pow=1.65
        )

    elif expr_id == "attack":
        hw = 128.0
        hh = 90.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        top_pts = [
            eval_quad((mx - hw, my + 6), (mx, my - hh * 0.74), (mx + hw, my + 6), i / 28.0)
            for i in range(29)
        ]
        bot_pts = [
            eval_quad((mx + hw, my + 6), (mx, my + hh * 1.02), (mx - hw, my + 6), i / 28.0)
            for i in range(29)
        ]
        poly = top_pts + bot_pts
        d.polygon(poly, fill=interior)
        clip = Image.new("L", (TS, TS), 0)
        ImageDraw.Draw(clip).polygon(poly, fill=255)
        inner = Image.new("RGBA", (TS, TS), interior)
        idraw = ImageDraw.Draw(inner)
        idraw.rectangle((mx - hw, my - hh * 0.68, mx + hw, my - hh * 0.22), fill=ivory_muted)
        idraw.ellipse((mx - hw * 0.56, my + hh * 0.16, mx + hw * 0.56, my + hh * 1.02), fill=tongue)
        layer.paste(inner, (0, 0), clip)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=1.0))
        tile_rgba.alpha_composite(layer)
        draw_gouache_stroke(
            tile_rgba,
            [(mx - hw - 3, my + 6), (mx, my - hh * 0.74), (mx + hw + 3, my + 6)],
            [6.5, 13.0, 6.5],
            INK_SEPIA,
            grain,
            steps=90,
            dry_brush=0.18,
            softness=1.5,
        )
        draw_gouache_stroke(
            tile_rgba,
            [(mx - hw, my + 6), (mx, my + hh * 1.02), (mx + hw, my + 6)],
            [5.5, 10.5, 5.5],
            INK_SEPIA,
            grain,
            steps=90,
            dry_brush=0.18,
            softness=1.5,
        )

    elif expr_id == "cast":
        rx, ry = 58.0, 21.0
        paint_soft_oval_wash(
            tile_rgba, mx, my + 2.0, rx * 1.38, ry * 1.75, lip_wash_col, 0.24, grain
        )
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        d.ellipse((mx - rx, my - ry, mx + rx, my + ry), fill=interior)
        d.ellipse(
            (mx - rx * 0.54, my + ry * 0.14, mx + rx * 0.54, my + ry * 0.90),
            fill=(148, 70, 72, 215),
        )
        layer = layer.filter(ImageFilter.GaussianBlur(radius=1.0))
        tile_rgba.alpha_composite(layer)
        oval_pts = [
            (mx + rx * math.cos(a), my + ry * math.sin(a)) for a in np.linspace(0, 2 * math.pi, 41)
        ]
        draw_gouache_stroke(
            tile_rgba,
            oval_pts,
            [5.5, 8.2, 5.5, 8.2, 5.5],
            INK_LIP,
            grain,
            steps=60,
            dry_brush=0.18,
            softness=1.5,
        )

    elif expr_id == "hurt":
        hw = 104.0
        hh = 32.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        top_pts = [
            eval_cubic(
                (mx - hw, my + 6), (mx - 38, my - 22), (mx + 38, my - 22), (mx + hw, my + 6), i / 28.0
            )
            for i in range(29)
        ]
        bot_pts = [
            eval_cubic(
                (mx + hw, my + 6), (mx + 42, my + hh), (mx - 42, my + hh), (mx - hw, my + 6), i / 28.0
            )
            for i in range(29)
        ]
        d.polygon(top_pts + bot_pts, fill=ivory_muted)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=0.9))
        tile_rgba.alpha_composite(layer)
        draw_gouache_stroke(
            tile_rgba,
            [(mx - hw * 0.80, my + 4), (mx, my - 2), (mx + hw * 0.80, my + 4)],
            [3.0, 5.2, 3.0],
            (116, 76, 68, 175),
            grain,
            steps=40,
            softness=1.0,
        )
        draw_gouache_stroke(
            tile_rgba,
            [(mx - hw, my + 6), (mx - 38, my - 22), (mx + 38, my - 22), (mx + hw, my + 6)],
            [5.5, 10.5, 10.5, 5.5],
            INK_SEPIA,
            grain,
            steps=60,
            dry_brush=0.18,
            softness=1.4,
        )
        draw_gouache_stroke(
            tile_rgba,
            [(mx - hw, my + 6), (mx - 42, my + hh), (mx + 42, my + hh), (mx + hw, my + 6)],
            [5.0, 9.0, 9.0, 5.0],
            INK_SEPIA,
            grain,
            steps=60,
            dry_brush=0.18,
            softness=1.4,
        )

    elif expr_id == "ko":
        rx, ry = 60.0, 19.0
        mx_k, my_k = mx + 3.0, my + 5.0
        paint_soft_oval_wash(
            tile_rgba, mx_k, my_k, rx * 1.32, ry * 1.65, lip_wash_col, 0.18, grain
        )
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        d.ellipse((mx_k - rx, my_k - ry, mx_k + rx, my_k + ry), fill=interior)
        d.ellipse(
            (mx_k - rx * 0.5, my_k + ry * 0.1, mx_k + rx * 0.5, my_k + ry * 0.85),
            fill=(144, 68, 70, 195),
        )
        layer = layer.filter(ImageFilter.GaussianBlur(radius=1.0))
        tile_rgba.alpha_composite(layer)
        oval_pts = [
            (mx_k + rx * math.cos(a), my_k + ry * math.sin(a))
            for a in np.linspace(0, 2 * math.pi, 41)
        ]
        draw_gouache_stroke(
            tile_rgba, oval_pts, [5.0, 7.8, 5.0], INK_LIP, grain, steps=52, softness=1.5
        )

    elif expr_id == "victory":
        hw = 122.0
        hh = 72.0
        layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        top_lip = [
            eval_quad((mx - hw, my - 12), (mx, my + 4), (mx + hw, my - 12), i / 28.0)
            for i in range(29)
        ]
        bot_lip = [
            eval_quad((mx + hw, my - 12), (mx, my + hh * 1.32), (mx - hw, my - 12), i / 28.0)
            for i in range(29)
        ]
        poly = top_lip + bot_lip
        d.polygon(poly, fill=interior)
        clip = Image.new("L", (TS, TS), 0)
        ImageDraw.Draw(clip).polygon(poly, fill=255)
        inner = Image.new("RGBA", (TS, TS), interior)
        idraw = ImageDraw.Draw(inner)
        idraw.rectangle((mx - hw, my - 22, mx + hw, my + 16), fill=ivory_muted)
        idraw.ellipse(
            (mx - hw * 0.58, my + hh * 0.36, mx + hw * 0.58, my + hh * 1.28), fill=tongue
        )
        layer.paste(inner, (0, 0), clip)
        layer = layer.filter(ImageFilter.GaussianBlur(radius=1.0))
        tile_rgba.alpha_composite(layer)
        draw_gouache_stroke(
            tile_rgba,
            [(mx - hw - 4, my - 12), (mx, my + 4), (mx + hw + 4, my - 12)],
            [6.0, 11.8, 6.0],
            INK_SEPIA,
            grain,
            steps=90,
            dry_brush=0.18,
            softness=1.4,
        )
        draw_gouache_stroke(
            tile_rgba,
            [(mx - hw, my - 10), (mx, my + hh * 1.30), (mx + hw, my - 10)],
            [5.0, 9.0, 5.0],
            (92, 54, 46, 225),
            grain,
            steps=90,
            dry_brush=0.18,
            softness=1.4,
        )


def build_tile(expr_id: str):
    """Builds one 1024x1024 supersampled Style B+ Painted Tabletop Miniature tile & tint mask."""
    tile = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    mask = Image.new("RGBA", (TS, TS), (0, 0, 0, 255))
    grain = TILE_GRAIN
    elx, erx, ey = EYE_L_X, EYE_R_X, EYE_Y

    # Warm painterly cheek blush & soft nose-bridge modeling (Wildermyth / hand-painted resin).
    blush_map = {
        "idle": 0.24,
        "combat": 0.16,
        "attack": 0.26,
        "cast": 0.19,
        "hurt": 0.16,
        "ko": 0.09,
        "victory": 0.31,
        "blink_wave": 0.25,
    }
    blush_a = blush_map[expr_id]
    for cx, s in ((TS * 0.214, -1), (TS * 0.786, 1)):
        paint_soft_oval_wash(
            tile,
            cx,
            TS * 0.560,
            96,
            50,
            (186, 86, 68),
            blush_a,
            grain,
            angle_deg=-s * 8.0,
            grain_amt=0.30,
            falloff_pow=1.65,
        )
    for s in (-1, 1):
        paint_soft_oval_wash(
            tile,
            TS * 0.500 + s * 25,
            TS * 0.508,
            17,
            68,
            (110, 64, 50),
            0.18,
            grain,
            angle_deg=s * 4.0,
            grain_amt=0.25,
            falloff_pow=1.65,
        )
    paint_soft_oval_wash(
        tile, TS * 0.500, TS * 0.596, 38, 16, (104, 58, 46), 0.28, grain, grain_amt=0.26, falloff_pow=1.55
    )

    if expr_id == "idle":
        paint_almond_eye(tile, mask, elx, ey, -1, rx=96, ry=64, upper_lid_drop=0.22, lower_lid_lift=0.10)
        paint_almond_eye(tile, mask, erx, ey, +1, rx=96, ry=64, upper_lid_drop=0.22, lower_lid_lift=0.10)
        paint_brow_pair(tile, mask, [(174, 304), (294, 278), (406, 296)], (18, 28, 23, 10), under_shadow_alpha=0.14)

    elif expr_id == "combat":
        paint_almond_eye(
            tile, mask, elx, ey + 4, -1, rx=98, ry=58, upper_lid_drop=0.36, lower_lid_lift=0.16, iris_scale=0.65, fierce_tilt=0.45
        )
        paint_almond_eye(
            tile, mask, erx, ey + 4, +1, rx=98, ry=58, upper_lid_drop=0.36, lower_lid_lift=0.16, iris_scale=0.65, fierce_tilt=0.45
        )
        paint_brow_pair(
            tile, mask, [(168, 290), (296, 300), (416, 334)], (20, 32, 27, 12), under_shadow_alpha=0.16, furrow_lines=True
        )

    elif expr_id == "attack":
        paint_almond_eye(
            tile, mask, elx, ey + 6, -1, rx=98, ry=54, upper_lid_drop=0.42, lower_lid_lift=0.22, iris_scale=0.62, fierce_tilt=0.68
        )
        paint_almond_eye(
            tile, mask, erx, ey + 6, +1, rx=98, ry=54, upper_lid_drop=0.42, lower_lid_lift=0.22, iris_scale=0.62, fierce_tilt=0.68
        )
        paint_brow_pair(
            tile, mask, [(164, 278), (298, 306), (422, 348)], (22, 34, 30, 14), under_shadow_alpha=0.18, furrow_lines=True
        )

    elif expr_id == "cast":
        paint_almond_eye(
            tile, mask, elx, ey - 2, -1, rx=96, ry=68, upper_lid_drop=0.14, lower_lid_lift=0.06, iris_scale=0.71, arcane_glow=True
        )
        paint_almond_eye(
            tile, mask, erx, ey - 2, +1, rx=96, ry=68, upper_lid_drop=0.14, lower_lid_lift=0.06, iris_scale=0.71, arcane_glow=True
        )
        paint_brow_pair(tile, mask, [(174, 288), (294, 252), (406, 278)], (16, 26, 21, 9), under_shadow_alpha=0.12)

    elif expr_id == "hurt":
        # Natural tightly squeezed painterly eyelids with crow's-feet creases (zero anime > < chevrons).
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_oval_wash(tile, cx, ey + 2, 92, 46, (112, 64, 52), 0.28, grain)
            draw_gouache_stroke(
                tile,
                [(cx - s * 70, ey + 10), (cx - s * 10, ey - 10), (cx + s * 74, ey + 8)],
                [8, 18, 19, 12],
                INK_LASH,
                grain,
                steps=60,
                dry_brush=0.21,
            )
            draw_gouache_stroke(
                tile,
                [(cx - s * 56, ey - 16), (cx, ey - 24), (cx + s * 62, ey - 12)],
                [3.5, 8.5, 4.5],
                (96, 54, 44, 170),
                grain,
                steps=44,
                dry_brush=0.24,
                softness=2.2,
            )
            draw_gouache_stroke(
                tile, [(cx + s * 62, ey + 6), (cx + s * 84, ey - 8)], [3, 6, 2], (96, 54, 44, 168), grain, steps=20
            )
            draw_gouache_stroke(
                tile, [(cx + s * 60, ey + 16), (cx + s * 82, ey + 28)], [3, 5, 2], (96, 54, 44, 158), grain, steps=20
            )
        paint_brow_pair(
            tile, mask, [(172, 320), (294, 290), (410, 268)], (18, 28, 24, 10), under_shadow_alpha=0.14, furrow_lines=True
        )

    elif expr_id == "ko":
        # Heavy drowsy closed miniature lids with tired sepia creases (zero cartoon anime X X).
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_oval_wash(tile, cx, ey + 6, 88, 44, (104, 64, 68), 0.34, grain)
            draw_gouache_stroke(
                tile,
                [(cx - s * 68, ey - 6), (cx, ey + 18), (cx + s * 72, ey - 4)],
                [8, 18, 16, 8],
                INK_LASH,
                grain,
                steps=54,
                dry_brush=0.23,
            )
            draw_gouache_stroke(
                tile,
                [(cx - s * 44, ey + 22), (cx, ey + 6), (cx + s * 44, ey + 20)],
                [3, 7.5, 3],
                (94, 54, 52, 170),
                grain,
                steps=36,
                dry_brush=0.24,
                softness=2.0,
            )
        paint_brow_pair(tile, mask, [(174, 318), (294, 294), (406, 284)], (16, 24, 20, 9), under_shadow_alpha=0.12)

    elif expr_id == "victory":
        # Joyful curved almond smiling lids with warm cheek lift.
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_oval_wash(tile, cx, ey + 8, 86, 38, (124, 72, 58), 0.22, grain)
            pts = [
                (cx - s * 76, ey + 14),
                (cx - s * 12, ey - 40),
                (cx + s * 26, ey - 38),
                (cx + s * 78, ey + 12),
            ]
            draw_gouache_stroke(tile, pts, [8, 19, 20, 14, 7], INK_LASH, grain, steps=64, dry_brush=0.21)
            draw_gouache_stroke(
                tile,
                [(cx - s * 54, ey + 26), (cx, ey + 14), (cx + s * 58, ey + 24)],
                [2.5, 6.5, 2.5],
                (108, 64, 52, 140),
                grain,
                steps=38,
                softness=2.2,
            )
        paint_brow_pair(tile, mask, [(174, 286), (294, 252), (404, 274)], (18, 27, 22, 10), under_shadow_alpha=0.12)

    elif expr_id == "blink_wave":
        # Warm downward-curved closed-lid blink matching Neutral mouth for seamless 0.12s blinks.
        for cx, s in ((elx, -1), (erx, 1)):
            paint_soft_oval_wash(tile, cx, ey - 6, 84, 38, (112, 66, 54), 0.20, grain)
            pts = [
                (cx - s * 74, ey - 2),
                (cx - s * 10, ey + 30),
                (cx + s * 24, ey + 28),
                (cx + s * 76, ey - 4),
            ]
            draw_gouache_stroke(tile, pts, [7, 17, 19, 13, 7], INK_LASH, grain, steps=64, dry_brush=0.21)
        paint_brow_pair(tile, mask, [(174, 302), (294, 276), (406, 294)], (18, 27, 22, 10), under_shadow_alpha=0.14)

    paint_mouth(tile, expr_id)

    # Apply UV2 safe vignette so painted washes fade smoothly before tile edges.
    arr = np.asarray(tile, dtype=np.float32)
    arr[..., 3] *= UV2_VIGNETTE
    tile = Image.fromarray(np.clip(np.round(arr), 0, 255).astype(np.uint8), "RGBA")
    return tile, mask


def _srgb_to_lin(c: np.ndarray) -> np.ndarray:
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def _lin_to_srgb(c: np.ndarray) -> np.ndarray:
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * (c ** (1.0 / 2.4)) - 0.055)


def save_preview(atlas_small: Image.Image, mask_small: Image.Image, preview_path: str):
    """Saves a linear-space composited JPEG matching body_cutout.gdshader's tint pipeline."""
    os.makedirs(os.path.dirname(os.path.abspath(preview_path)), exist_ok=True)
    out_w, out_h = atlas_small.size
    a_np = np.asarray(atlas_small, dtype=np.float32) / 255.0
    m_np = np.asarray(mask_small, dtype=np.float32) / 255.0
    skin_lin = _srgb_to_lin(np.array([0.878, 0.682, 0.533], dtype=np.float32))
    eye_lin = _srgb_to_lin(np.array([0.176, 0.482, 0.878], dtype=np.float32))
    brow_lin = _srgb_to_lin(np.array([0.275, 0.176, 0.102], dtype=np.float32))

    luma_w = np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    ilum = float(np.dot(eye_lin, luma_w))
    eye_sat = np.maximum(ilum + (eye_lin - ilum) * 1.24, 0.0)

    art = _srgb_to_lin(a_np[..., :3])
    rm = m_np[..., 0:1]
    gm = m_np[..., 1:2]
    bm = m_np[..., 2:3]
    art = art * (1.0 - rm) + (art * eye_sat * 1.65) * rm
    art = art * (1.0 - gm) + (art * brow_lin * 1.30) * gm
    alpha = a_np[..., 3:4]
    comp = skin_lin * (1.0 - alpha) + art * alpha
    comp = comp + eye_lin * bm * 0.85 * alpha * 0.52

    prev_img = Image.fromarray(
        np.clip(_lin_to_srgb(comp) * 255.0, 0, 255).astype(np.uint8), "RGB"
    )
    pd = ImageDraw.Draw(prev_img)
    for col in range(1, COLS):
        pd.line([(col * 512, 0), (col * 512, out_h)], fill=(90, 70, 60), width=2)
    pd.line([(0, 512), (out_w, 512)], fill=(90, 70, 60), width=2)
    for expr_id, col, row in LAYOUT:
        x0, y0 = col * 512 + 14, row * 512 + 12
        pd.rectangle((x0 - 6, y0 - 4, x0 + 230, y0 + 26), fill=(36, 26, 24))
        pd.text((x0, y0), f"({col},{row}) {expr_id.upper()}", fill=(246, 238, 224))
    prev_img.save(preview_path, "JPEG", quality=92)
    print(f"[atlas] Saved preview {preview_path}")


def main():
    args = parse_args()
    full_atlas = Image.new("RGBA", (TS * COLS, TS * ROWS), (0, 0, 0, 0))
    full_mask = Image.new("RGBA", (TS * COLS, TS * ROWS), (0, 0, 0, 255))

    for expr_id, col, row in LAYOUT:
        tile, mask = build_tile(expr_id)
        full_atlas.paste(tile, (col * TS, row * TS))
        full_mask.paste(mask, (col * TS, row * TS))
        print(f"[atlas] Painted Style B+ tile ({col},{row}) {expr_id}")

    out_w, out_h = 2048, 1024
    atlas_small = downsample_atlas_clean(full_atlas, out_w, out_h)
    mask_small = downsample_mask_clean(full_mask, out_w, out_h)

    os.makedirs(os.path.dirname(os.path.abspath(args.atlas)), exist_ok=True)
    os.makedirs(os.path.dirname(os.path.abspath(args.mask)), exist_ok=True)
    atlas_small.save(args.atlas, "PNG")
    mask_small.save(args.mask, "PNG")
    print(f"[atlas] Saved {args.atlas} ({os.path.getsize(args.atlas) // 1024} KB)")
    print(f"[atlas] Saved {args.mask} ({os.path.getsize(args.mask) // 1024} KB)")

    if args.preview:
        save_preview(atlas_small, mask_small, args.preview)


if __name__ == "__main__":
    main()
