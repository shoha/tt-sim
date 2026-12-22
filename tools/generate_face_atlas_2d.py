"""Generate studio-craft 2x-supersampled hand-painted 2D gouache/ink face atlas for tt-sim.

Run with:
  uv run --with pillow --with numpy python3 tools/generate_face_atlas_2d.py

Outputs:
  - assets/materials/face_atlas_2d.png       (2048x1024 RGBA, 4x2 grid of 512x512 tiles)
  - assets/materials/face_atlas_2d_mask.png  (2048x1024 RGBA tint mask:
      R = iris tint mask, G = brow tint mask, B = arcane eye-glow mask on Cast frame)

Tile layout (col, row):
  (0,0) Idle / Neutral        (1,0) Combat / Determined
  (2,0) Attack / Battle Cry   (3,0) Cast / Mystic Focus
  (0,1) Hurt / Wince (> <)    (1,1) KO / Downed (X X)
  (2,1) Victory / Joy (^ ^)   (3,1) Blink / Friendly Wave
"""

import argparse
import math
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_OUT_ATLAS = os.path.join(REPO_ROOT, "assets/materials/face_atlas_2d.png")
DEFAULT_OUT_MASK = os.path.join(REPO_ROOT, "assets/materials/face_atlas_2d_mask.png")

# Supersampled tile resolution (1024x1024 -> Lanczos-downsampled 2x to 512x512 per tile).
TS = 1024
COLS = 4
ROWS = 2

# Calibrated to BaseBody's 1:1 physical aspect ratio cylindrical UVMap_Face2D (UV2):
#   eyes at U = 0.285 / 0.715, V = 0.415 (relaxed below brow/fringe, clear of nose bridge)
#   brows at V ~ 0.23..0.29 (cleanly below hair_short_crop fringe, circlet & hat_wizard brim)
#   cheeks at U = 0.195 / 0.805, V = 0.545
#   mouth at U = 0.500, V = 0.785 (cleanly above beard_full chin line)
EYE_L_X = int(TS * 0.285)  # viewer's left (character's right)
EYE_R_X = int(TS * 0.715)  # viewer's right (character's left)
EYE_Y = int(TS * 0.412)
MOUTH_X = int(TS * 0.500)
MOUTH_Y = int(TS * 0.784)

# Warm storybook gouache & plum-umber ink palette (never flat digital black).
INK_DARK = (38, 22, 30, 255)
INK_WARM = (68, 36, 40, 255)
INK_SHADOW = (96, 62, 74, 155)
SCLERA_LIGHT = (252, 246, 236, 255)
MOUTH_INTERIOR = (84, 28, 40, 255)
MOUTH_TONGUE = (188, 86, 86, 255)
TEETH_IVORY = (252, 246, 232, 255)
LIP_WARM = (196, 108, 96, 180)


def parse_args():
    parser = argparse.ArgumentParser(description="Generate 2D gouache/ink face atlas for tt-sim")
    parser.add_argument("--atlas", default=DEFAULT_OUT_ATLAS, help="Output RGBA atlas PNG path")
    parser.add_argument("--mask", default=DEFAULT_OUT_MASK, help="Output RGBA mask PNG path")
    parser.add_argument("--preview", default="", help="Optional composited JPEG preview path")
    return parser.parse_args()


def eval_cubic(p0, p1, p2, p3, t):
    u = 1.0 - t
    x = u * u * u * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t * t * t * p3[0]
    y = u * u * u * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t * t * t * p3[1]
    return (x, y)


def eval_quad(p0, p1, p2, t):
    u = 1.0 - t
    x = u * u * p0[0] + 2 * u * t * p1[0] + t * t * p2[0]
    y = u * u * p0[1] + 2 * u * t * p1[1] + t * t * p2[1]
    return (x, y)


def draw_tapered_stroke(draw, pts, widths, color, steps=140):
    """Paints a calligraphic brush stroke with tapered width along Bezier or polyline points."""
    if len(pts) == 3:
        sampled = [eval_quad(pts[0], pts[1], pts[2], i / float(steps)) for i in range(steps + 1)]
    elif len(pts) == 4:
        sampled = [
            eval_cubic(pts[0], pts[1], pts[2], pts[3], i / float(steps)) for i in range(steps + 1)
        ]
    else:
        sampled = []
        for idx_p in range(len(pts) - 1):
            a = pts[idx_p]
            b = pts[idx_p + 1]
            sub = max(int(math.hypot(b[0] - a[0], b[1] - a[1]) / 1.5), 2)
            for s in range(sub):
                f = s / float(sub)
                sampled.append((a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f))
        sampled.append(pts[-1])

    total = max(len(sampled) - 1, 1)
    for i, (x, y) in enumerate(sampled):
        t = i / float(total)
        pos = t * (len(widths) - 1)
        idx = min(int(pos), len(widths) - 2)
        frac = pos - idx
        w = widths[idx] * (1.0 - frac) + widths[idx + 1] * frac
        w *= 1.0 + 0.025 * math.sin(t * 15.0 + x * 0.018)
        r = max(w * 0.5, 0.9)
        draw.ellipse((x - r, y - r, x + r, y + r), fill=color)


def mirror_pts(pts, cx=TS * 0.5):
    return [(2.0 * cx - x, y) for (x, y) in pts]


def top_curve_pt(u, upper_lid_drop, fierce_tilt):
    return -1.0 + upper_lid_drop + 0.24 * (u * u) + fierce_tilt * (-0.30 * u)


def paint_soft_blush_and_nose(tile_rgba, blush_strength=0.34, extra_sparkle=False):
    """Paints soft gouache cheek warmth and subtle sunlit nose-tip & under-nose glaze."""
    overlay = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)
    alpha_c = int(round(255 * blush_strength))
    for cx in (int(TS * 0.195), int(TS * 0.805)):
        cy = int(TS * 0.545)
        rx, ry = int(TS * 0.105), int(TS * 0.056)
        d.ellipse((cx - rx, cy - ry, cx + rx, cy + ry), fill=(226, 112, 92, alpha_c))
        d.ellipse(
            (cx - rx * 0.55, cy - ry * 0.5, cx + rx * 0.55, cy + ry * 0.5),
            fill=(236, 128, 106, int(alpha_c * 0.65)),
        )
    # Warm sunlit nose-tip glow + delicate under-nose gouache shadow accent.
    nx, ny = int(TS * 0.50), int(TS * 0.578)
    d.ellipse((nx - 40, ny - 24, nx + 40, ny + 20), fill=(222, 128, 104, int(alpha_c * 0.42)))
    d.ellipse((nx - 24, ny + 22, nx + 24, ny + 42), fill=(116, 62, 58, int(alpha_c * 0.52)))
    overlay = overlay.filter(ImageFilter.GaussianBlur(radius=30))
    tile_rgba.alpha_composite(overlay)

    if extra_sparkle:
        sp = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        sd = ImageDraw.Draw(sp)
        for sign in (-1, 1):
            bx = int(TS * (0.50 + sign * 0.34))
            by = int(TS * 0.50)
            for off in (-18, 0, 18):
                draw_tapered_stroke(
                    sd,
                    [(bx + off - 6, by + 12), (bx + off, by), (bx + off + 6, by - 12)],
                    [3, 7, 3],
                    (255, 240, 210, 190),
                    steps=20,
                )
        tile_rgba.alpha_composite(sp)


def paint_open_eye(
    tile_rgba,
    mask_rgba,
    cx,
    cy,
    side_sign,
    rx=122,
    ry=106,
    upper_lid_drop=0.16,
    lower_lid_lift=0.05,
    iris_scale=0.76,
    pupil_scale=0.34,
    gaze=(0.0, -0.02),
    arcane_glow=False,
    fierce_tilt=0.0,
    catchlight_boost=1.0,
):
    """Paints a single high-craft storybook gouache/ink open eye into tile & tint mask."""
    pad = int(max(rx, ry) * 1.65)
    x0 = max(0, cx - pad)
    y0 = max(0, cy - pad)
    x1 = min(TS, cx + pad)
    y1 = min(TS, cy + pad)
    w = x1 - x0
    h = y1 - y0

    yy, xx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
    dx = (xx - cx) / float(rx)
    dy = (yy - cy) / float(ry)
    u_out = dx * float(side_sign)

    # Charming slightly almond storybook contour with gently lifted outer corner.
    arch_shift = -0.10 * u_out + fierce_tilt * (u_out * 0.28)
    dy_s = dy - arch_shift

    top_curve = -1.0 + upper_lid_drop + 0.24 * (u_out * u_out) + fierce_tilt * (-0.30 * u_out)
    bot_curve = 1.0 - lower_lid_lift - 0.16 * (u_out * u_out)

    ell_r = np.sqrt((dx * 0.96) ** 2 + (dy_s * 1.02) ** 2)
    ell_mask = np.clip((1.0 - ell_r) * 18.0 + 0.5, 0.0, 1.0)
    top_mask = np.clip((dy - top_curve) * 20.0 + 0.5, 0.0, 1.0)
    bot_mask = np.clip((bot_curve - dy) * 20.0 + 0.5, 0.0, 1.0)
    eye_open = ell_mask * top_mask * bot_mask

    # Warm ivory sclera with cool-lavender upper-lid cast shadow crescent.
    lid_dist = dy - top_curve
    lid_shd = np.clip(1.0 - lid_dist / 0.62, 0.0, 1.0) ** 1.35
    edge_warm = np.clip((ell_r - 0.52) / 0.48, 0.0, 1.0)

    rgb = np.zeros((h, w, 3), dtype=np.float32)
    rgb[..., 0] = SCLERA_LIGHT[0] * (1.0 - 0.24 * lid_shd) - 8.0 * edge_warm
    rgb[..., 1] = SCLERA_LIGHT[1] * (1.0 - 0.26 * lid_shd) - 18.0 * edge_warm
    rgb[..., 2] = SCLERA_LIGHT[2] * (1.0 - 0.13 * lid_shd) - 14.0 * edge_warm

    # Vertically rich storybook iris positioned naturally beneath the relaxed upper lid.
    ix = (dx - gaze[0]) / (iris_scale * 0.94)
    iy = (dy - gaze[1] - 0.02) / (iris_scale * 1.10)
    ir = np.sqrt(ix * ix + iy * iy)
    iris_mask = np.clip((1.0 - ir) * 16.0 + 0.5, 0.0, 1.0) * eye_open

    # Grayscale painterly iris luminance so shader tints cleanly from any Eye Color swatch.
    limbal = np.clip((ir - 0.72) / 0.28, 0.0, 1.0)
    lower_glow = np.clip((iy + 0.35) / 1.15, 0.0, 1.0)
    ang = np.arctan2(iy, ix)
    brush_fibers = 0.94 + 0.06 * np.sin(ang * 14.0 + ir * 4.0) + 0.04 * np.cos(ang * 23.0)
    iris_lum = (0.58 + 0.58 * (lower_glow**1.22)) * brush_fibers * (1.0 - 0.40 * lid_shd)
    if arcane_glow:
        ring_glow = np.exp(-(((ir - 0.60) / 0.16) ** 2)) * 0.54
        iris_lum = np.clip(iris_lum + ring_glow, 0.0, 1.38)
    iris_lum_val = np.clip(iris_lum * (1.0 - 0.68 * limbal), 0.12, 1.0) * 255.0

    # Deep velvety plum-black pupil.
    pr = ir / max(pupil_scale / iris_scale, 0.1)
    pupil_mask = np.clip((1.0 - pr) * 14.0 + 0.5, 0.0, 1.0) * iris_mask

    for c in range(3):
        rgb[..., c] = rgb[..., c] * (1.0 - iris_mask) + iris_lum_val * iris_mask
    pupil_col = (26.0, 16.0, 28.0)
    for c in range(3):
        rgb[..., c] = rgb[..., c] * (1.0 - pupil_mask) + pupil_col[c] * pupil_mask

    # Crisp un-tinted gouache catchlights (upper-left primary + lower-right jewel spark).
    cl1 = np.sqrt(((ix + 0.32) / 0.26) ** 2 + ((iy + 0.28) / 0.23) ** 2)
    cl2 = np.sqrt(((ix - 0.34) / 0.13) ** 2 + ((iy - 0.34) / 0.12) ** 2)
    cl_mask = (
        np.clip(
            (
                np.clip((1.0 - cl1) * 10.0, 0.0, 1.0) * 0.96
                + np.clip((1.0 - cl2) * 9.0, 0.0, 1.0) * 0.72
            )
            * catchlight_boost,
            0.0,
            1.0,
        )
        * eye_open
    )
    for c, val in enumerate((255.0, 253.0, 246.0)):
        rgb[..., c] = rgb[..., c] * (1.0 - cl_mask) + val * cl_mask

    patch = np.zeros((h, w, 4), dtype=np.uint8)
    patch[..., :3] = np.clip(rgb, 0, 255).astype(np.uint8)
    patch[..., 3] = np.clip(eye_open * 255.0, 0, 255).astype(np.uint8)
    tile_rgba.alpha_composite(Image.fromarray(patch, "RGBA"), dest=(x0, y0))

    # Tint mask: R = iris tint weight (sparing pupil, limbal edge, and white catchlights);
    # B = arcane eye luminescence weight (non-zero ONLY on the Cast frame).
    iris_tint_w = iris_mask * (1.0 - pupil_mask) * (1.0 - cl_mask) * (1.0 - 0.52 * limbal)
    if arcane_glow:
        glow_w = (
            iris_mask
            * (1.0 - pupil_mask)
            * (0.50 + 0.50 * np.exp(-(((ir - 0.58) / 0.22) ** 2)))
        )
    else:
        glow_w = np.zeros_like(iris_mask)

    mpatch = np.zeros((h, w, 4), dtype=np.uint8)
    mpatch[..., 0] = np.clip(iris_tint_w * 255.0, 0, 255).astype(np.uint8)
    mpatch[..., 2] = np.clip(glow_w * 255.0, 0, 255).astype(np.uint8)
    mpatch[..., 3] = np.clip(np.maximum(iris_tint_w, glow_w) * 255.0, 0, 255).astype(np.uint8)
    mask_rgba.alpha_composite(Image.fromarray(mpatch, "RGBA"), dest=(x0, y0))

    # Bold calligraphic tapered upper lash arc, gentle outer flick, lid crease, & soft lower rim.
    lash_layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    ld = ImageDraw.Draw(lash_layer)

    upper_pts = []
    for k in range(41):
        t = k / 40.0
        u = -0.98 + t * 2.10
        y_norm = top_curve_pt(u, upper_lid_drop, fierce_tilt)
        if u > 0.85:
            y_norm -= (u - 0.85) * 0.28
        px = cx + u * side_sign * rx
        py = cy + y_norm * ry + 2.0
        upper_pts.append((px, py))

    draw_tapered_stroke(ld, upper_pts, [12, 28, 34, 32, 20, 8], INK_DARK)

    tip = upper_pts[-4]
    wing = [
        (tip[0] - side_sign * 8, tip[1] + 6),
        (tip[0] + side_sign * 14, tip[1] - 2),
        (tip[0] + side_sign * 28, tip[1] - 12),
    ]
    draw_tapered_stroke(ld, wing, [12, 8, 2], INK_DARK, steps=24)

    crease_pts = [
        (
            cx - side_sign * rx * 0.65,
            cy + (top_curve_pt(-0.65, upper_lid_drop, fierce_tilt) - 0.26) * ry,
        ),
        (
            cx + side_sign * rx * 0.05,
            cy + (top_curve_pt(0.05, upper_lid_drop, fierce_tilt) - 0.30) * ry,
        ),
        (
            cx + side_sign * rx * 0.72,
            cy + (top_curve_pt(0.72, upper_lid_drop, fierce_tilt) - 0.22) * ry,
        ),
    ]
    draw_tapered_stroke(ld, crease_pts, [2, 6, 2], (88, 52, 58, 130), steps=36)

    lower_pts = []
    for k in range(25):
        t = k / 24.0
        u = -0.35 + t * 1.30
        y_norm = 1.0 - lower_lid_lift - 0.16 * (u * u)
        px = cx + u * side_sign * rx
        py = cy + y_norm * ry + 2.0
        lower_pts.append((px, py))
    draw_tapered_stroke(ld, lower_pts, [3, 8, 9, 4], (64, 36, 44, 195), steps=36)

    tile_rgba.alpha_composite(lash_layer)


def paint_eyebrows(tile_rgba, mask_rgba, left_pts, widths=(24, 30, 22, 10), furrow_lines=False):
    """Paints symmetric tapered gouache eyebrows into tile (neutral base) & mask.g."""
    brow_img = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    brow_mask = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    bd = ImageDraw.Draw(brow_img)
    md = ImageDraw.Draw(brow_mask)

    right_pts = mirror_pts(left_pts)
    for pts in (left_pts, right_pts):
        draw_tapered_stroke(bd, pts, [w * 1.05 for w in widths], (236, 232, 228, 255), steps=120)
        hi_pts = [(x, y - 2) for (x, y) in pts]
        draw_tapered_stroke(bd, hi_pts, [w * 0.56 for w in widths], (250, 246, 242, 165), steps=120)
        draw_tapered_stroke(md, pts, [w * 1.42 for w in widths], (0, 255, 0, 255), steps=120)

    tile_rgba.alpha_composite(brow_img)
    mask_rgba.alpha_composite(brow_mask)

    if furrow_lines:
        fl = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        fd = ImageDraw.Draw(fl)
        for sx in (-20, 20):
            draw_tapered_stroke(
                fd,
                [
                    (TS * 0.5 + sx, TS * 0.256),
                    (TS * 0.5 + sx * 0.8, TS * 0.286),
                    (TS * 0.5 + sx * 0.9, TS * 0.318),
                ],
                [4, 9, 3],
                (76, 40, 46, 210),
                steps=48,
            )
        tile_rgba.alpha_composite(fl)


def paint_mouth_smile(tile_rgba, width=136, curve=26, open_grin=False, wide_joy=False):
    layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    mx, my = MOUTH_X, MOUTH_Y

    if open_grin:
        hw = width * (1.20 if wide_joy else 0.94)
        hh = 104 if wide_joy else 62
        top_lip = [
            eval_quad((mx - hw, my - 18), (mx, my + 2), (mx + hw, my - 18), i / 28.0)
            for i in range(29)
        ]
        bot_lip = [
            eval_quad((mx + hw, my - 18), (mx, my + hh * 1.48), (mx - hw, my - 18), i / 28.0)
            for i in range(29)
        ]
        poly = top_lip + bot_lip
        d.polygon(poly, fill=MOUTH_INTERIOR)

        clip = Image.new("L", (TS, TS), 0)
        ImageDraw.Draw(clip).polygon(poly, fill=255)
        inner = Image.new("RGBA", (TS, TS), MOUTH_INTERIOR)
        idraw = ImageDraw.Draw(inner)
        teeth_h = 24 if wide_joy else 16
        idraw.rectangle((mx - hw, my - 28, mx + hw, my + teeth_h), fill=TEETH_IVORY)
        idraw.ellipse(
            (mx - hw * 0.62, my + hh * 0.44, mx + hw * 0.62, my + hh * 1.40), fill=MOUTH_TONGUE
        )
        layer.paste(inner, (0, 0), clip)

        draw_tapered_stroke(
            d,
            [(mx - hw - 6, my - 18), (mx, my + 2), (mx + hw + 6, my - 18)],
            [9, 16, 9],
            INK_DARK,
            steps=120,
        )
        draw_tapered_stroke(
            d,
            [(mx - hw, my - 16), (mx, my + hh * 1.46), (mx + hw, my - 16)],
            [7, 13, 7],
            INK_WARM,
            steps=120,
        )
        draw_tapered_stroke(
            d,
            [(mx - 46, my + hh * 0.94), (mx, my + hh * 1.04), (mx + 46, my + hh * 0.94)],
            [4, 10, 4],
            INK_SHADOW,
            steps=80,
        )
    else:
        lip_bg = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        ld = ImageDraw.Draw(lip_bg)
        ld.ellipse(
            (mx - width * 0.72, my - 14, mx + width * 0.72, my + curve + 26), fill=LIP_WARM
        )
        lip_bg = lip_bg.filter(ImageFilter.GaussianBlur(radius=14))
        layer.alpha_composite(lip_bg)

        pts = [(mx - width, my - 4), (mx, my + curve * 1.55), (mx + width, my - 4)]
        draw_tapered_stroke(d, pts, [7, 15, 16, 15, 7], INK_DARK, steps=56)
        draw_tapered_stroke(
            d,
            [(mx - 44, my + curve + 26), (mx, my + curve + 34), (mx + 44, my + curve + 26)],
            [4, 10, 4],
            INK_SHADOW,
            steps=28,
        )

    tile_rgba.alpha_composite(layer)


def paint_mouth_determined(tile_rgba):
    layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    mx, my = MOUTH_X, MOUTH_Y + 4
    lip_bg = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    ImageDraw.Draw(lip_bg).ellipse((mx - 88, my - 16, mx + 88, my + 24), fill=(182, 102, 92, 135))
    lip_bg = lip_bg.filter(ImageFilter.GaussianBlur(radius=12))
    layer.alpha_composite(lip_bg)
    pts = [(mx - 108, my + 8), (mx - 18, my - 8), (mx + 35, my - 4), (mx + 106, my + 4)]
    draw_tapered_stroke(d, pts, [9, 16, 14, 8], INK_DARK, steps=52)
    draw_tapered_stroke(
        d, [(mx - 44, my + 28), (mx, my + 34), (mx + 44, my + 28)], [4, 11, 4], INK_SHADOW, steps=24
    )
    tile_rgba.alpha_composite(layer)


def paint_mouth_battlecry(tile_rgba):
    """Fierce wide open painterly battle-cry shout with ivory upper tooth flash & tongue."""
    layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    mx, my = MOUTH_X, MOUTH_Y + 4
    hw, hh = 158, 126
    top_pts = [
        eval_quad((mx - hw, my + 10), (mx, my - 98), (mx + hw, my + 10), i / 28.0)
        for i in range(29)
    ]
    bot_pts = [
        eval_quad((mx + hw, my + 10), (mx, my + hh * 1.25), (mx - hw, my + 10), i / 28.0)
        for i in range(29)
    ]
    poly = top_pts + bot_pts
    d.polygon(poly, fill=MOUTH_INTERIOR)

    clip = Image.new("L", (TS, TS), 0)
    ImageDraw.Draw(clip).polygon(poly, fill=255)
    inner = Image.new("RGBA", (TS, TS), MOUTH_INTERIOR)
    idraw = ImageDraw.Draw(inner)
    idraw.polygon(
        [
            (mx - hw, my - 84),
            (mx + hw, my - 84),
            (mx + hw * 0.88, my - 24),
            (mx - hw * 0.88, my - 24),
        ],
        fill=TEETH_IVORY,
    )
    idraw.ellipse(
        (mx - hw * 0.62, my + 26, mx + hw * 0.62, my + hh * 1.24), fill=MOUTH_TONGUE
    )
    layer.paste(inner, (0, 0), clip)

    draw_tapered_stroke(
        d,
        [(mx - hw - 4, my + 10), (mx, my - 98), (mx + hw + 4, my + 10)],
        [11, 20, 11],
        INK_DARK,
        steps=120,
    )
    draw_tapered_stroke(
        d,
        [(mx - hw, my + 10), (mx, my + hh * 1.25), (mx + hw, my + 10)],
        [9, 15, 9],
        INK_DARK,
        steps=120,
    )
    tile_rgba.alpha_composite(layer)


def paint_mouth_chant(tile_rgba):
    """Focused mystic chanting O-mouth."""
    layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    mx, my = MOUTH_X, MOUTH_Y + 2
    rx, ry = 56, 48
    halo = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    ImageDraw.Draw(halo).ellipse(
        (mx - rx - 18, my - ry - 14, mx + rx + 18, my + ry + 18), fill=(196, 108, 98, 145)
    )
    halo = halo.filter(ImageFilter.GaussianBlur(radius=10))
    layer.alpha_composite(halo)

    d.ellipse((mx - rx, my - ry, mx + rx, my + ry), fill=MOUTH_INTERIOR)
    d.ellipse(
        (mx - rx * 0.55, my + ry * 0.15, mx + rx * 0.55, my + ry * 0.92), fill=(156, 68, 72, 220)
    )
    oval_pts = [
        (mx + rx * math.cos(a), my + ry * math.sin(a)) for a in np.linspace(0, 2 * math.pi, 49)
    ]
    draw_tapered_stroke(d, oval_pts, [12, 16, 12, 16, 12], INK_DARK, steps=48)
    tile_rgba.alpha_composite(layer)


def paint_mouth_wince(tile_rgba):
    """Grimacing clenched-teeth wince mouth for Hurt."""
    layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    mx, my = MOUTH_X, MOUTH_Y + 8
    hw, hh = 132, 42
    top_pts = [
        eval_cubic(
            (mx - hw, my + 8), (mx - 50, my - 34), (mx + 50, my - 34), (mx + hw, my + 8), i / 28.0
        )
        for i in range(29)
    ]
    bot_pts = [
        eval_cubic(
            (mx + hw, my + 8), (mx + 55, my + hh), (mx - 55, my + hh), (mx - hw, my + 8), i / 28.0
        )
        for i in range(29)
    ]
    poly = top_pts + bot_pts
    d.polygon(poly, fill=TEETH_IVORY)
    draw_tapered_stroke(
        d,
        [(mx - hw * 0.85, my + 4), (mx, my - 4), (mx + hw * 0.85, my + 4)],
        [4, 7, 4],
        (108, 68, 72, 180),
        steps=36,
    )
    draw_tapered_stroke(
        d,
        [(mx - hw, my + 8), (mx - 50, my - 34), (mx + 50, my - 34), (mx + hw, my + 8)],
        [9, 16, 16, 9],
        INK_DARK,
        steps=48,
    )
    draw_tapered_stroke(
        d,
        [(mx - hw, my + 8), (mx - 55, my + hh), (mx + 55, my + hh), (mx + hw, my + 8)],
        [8, 13, 13, 8],
        INK_DARK,
        steps=48,
    )
    tile_rgba.alpha_composite(layer)


def paint_mouth_ko(tile_rgba):
    """Slack, slightly tilted open KO mouth."""
    layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    mx, my = MOUTH_X + 8, MOUTH_Y + 12
    rx, ry = 70, 38
    d.ellipse((mx - rx, my - ry, mx + rx, my + ry), fill=MOUTH_INTERIOR)
    d.ellipse(
        (mx - rx * 0.55, my + ry * 0.10, mx + rx * 0.55, my + ry * 0.88), fill=(154, 68, 76, 200)
    )
    oval_pts = [
        (mx + rx * math.cos(a), my + ry * math.sin(a)) for a in np.linspace(0, 2 * math.pi, 49)
    ]
    draw_tapered_stroke(d, oval_pts, [10, 14, 10, 14, 10], INK_DARK, steps=48)
    tile_rgba.alpha_composite(layer)


def paint_wince_eyes(tile_rgba):
    """Bold iconic hand-inked '> <' squeezed shut wince eyes."""
    layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for cx, sign in ((EYE_L_X, -1), (EYE_R_X, 1)):
        tip_x = cx - sign * 58
        out_x = cx + sign * 88
        cy = EYE_Y + 6
        draw_tapered_stroke(
            d,
            [(out_x, cy - 66), (cx + sign * 18, cy - 30), (tip_x, cy)],
            [12, 26, 28, 16],
            INK_DARK,
            steps=42,
        )
        draw_tapered_stroke(
            d,
            [(tip_x, cy), (cx + sign * 18, cy + 32), (out_x - sign * 6, cy + 62)],
            [16, 24, 20, 10],
            INK_DARK,
            steps=42,
        )
        draw_tapered_stroke(
            d,
            [(tip_x + sign * 24, cy + 48), (cx + sign * 40, cy + 64), (out_x - sign * 4, cy + 78)],
            [3, 8, 3],
            INK_SHADOW,
            steps=24,
        )
    tile_rgba.alpha_composite(layer)


def paint_ko_eyes(tile_rgba):
    """Storybook calligraphic 'X X' KO eyes with tapered brush strokes & drowsy wash."""
    layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for cx, _sign in ((EYE_L_X, -1), (EYE_R_X, 1)):
        cy = EYE_Y + 10
        r = 68
        sh = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
        ImageDraw.Draw(sh).ellipse(
            (cx - r * 1.15, cy - r * 0.6, cx + r * 1.15, cy + r * 1.0), fill=(110, 74, 96, 75)
        )
        sh = sh.filter(ImageFilter.GaussianBlur(radius=18))
        layer.alpha_composite(sh)

        draw_tapered_stroke(
            d,
            [(cx - r, cy - r * 0.85), (cx - 4, cy - 4), (cx + r, cy + r * 0.85)],
            [12, 26, 22, 10],
            INK_DARK,
            steps=44,
        )
        draw_tapered_stroke(
            d,
            [(cx + r, cy - r * 0.85), (cx + 4, cy + 4), (cx - r, cy + r * 0.85)],
            [12, 26, 22, 10],
            INK_DARK,
            steps=44,
        )
    tile_rgba.alpha_composite(layer)


def paint_happy_eyes(tile_rgba):
    """Joyful thick curved '^ ^' happy crescent eyes with expressive outer lash flicks."""
    layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for cx, sign in ((EYE_L_X, -1), (EYE_R_X, 1)):
        cy = EYE_Y + 16
        in_x = cx - sign * 88
        out_x = cx + sign * 96
        pts = [
            (in_x, cy + 16),
            (cx - sign * 18, cy - 96),
            (cx + sign * 32, cy - 92),
            (out_x, cy + 12),
        ]
        draw_tapered_stroke(d, pts, [12, 30, 34, 24, 10], INK_DARK, steps=56)
        draw_tapered_stroke(
            d,
            [(out_x - sign * 16, cy - 10), (out_x + sign * 12, cy - 18), (out_x + sign * 28, cy - 30)],
            [12, 8, 3],
            INK_DARK,
            steps=20,
        )
        draw_tapered_stroke(
            d,
            [(in_x + sign * 22, cy + 44), (cx, cy + 28), (out_x - sign * 20, cy + 44)],
            [3, 8, 3],
            INK_SHADOW,
            steps=24,
        )
    tile_rgba.alpha_composite(layer)


def paint_blink_wave_eyes(tile_rgba):
    """Warm downward-curved closed-lid lash arcs for natural blinks & gentle friendly wave."""
    layer = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for cx, sign in ((EYE_L_X, -1), (EYE_R_X, 1)):
        cy = EYE_Y + 10
        in_x = cx - sign * 86
        out_x = cx + sign * 96
        pts = [
            (in_x, cy - 4),
            (cx - sign * 12, cy + 62),
            (cx + sign * 34, cy + 56),
            (out_x, cy - 10),
        ]
        draw_tapered_stroke(d, pts, [10, 26, 30, 22, 8], INK_DARK, steps=56)
        draw_tapered_stroke(
            d,
            [(out_x - sign * 14, cy + 6), (out_x + sign * 14, cy - 2), (out_x + sign * 28, cy - 14)],
            [10, 7, 2],
            INK_DARK,
            steps=20,
        )
    tile_rgba.alpha_composite(layer)


def build_tile(expr_id):
    tile = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))
    mask = Image.new("RGBA", (TS, TS), (0, 0, 0, 0))

    if expr_id == "idle":
        # Warm, attentive, confident storybook eyes (upper lid softly kissing top of iris).
        paint_soft_blush_and_nose(tile, blush_strength=0.34)
        paint_open_eye(
            tile,
            mask,
            EYE_L_X,
            EYE_Y,
            -1,
            rx=122,
            ry=104,
            upper_lid_drop=0.16,
            lower_lid_lift=0.05,
            iris_scale=0.77,
            pupil_scale=0.34,
            gaze=(0.0, -0.02),
        )
        paint_open_eye(
            tile,
            mask,
            EYE_R_X,
            EYE_Y,
            +1,
            rx=122,
            ry=104,
            upper_lid_drop=0.16,
            lower_lid_lift=0.05,
            iris_scale=0.77,
            pupil_scale=0.34,
            gaze=(0.0, -0.02),
        )
        paint_eyebrows(tile, mask, [(172, 274), (284, 240), (394, 260)], widths=(22, 30, 24, 12))
        paint_mouth_smile(tile, width=134, curve=25, open_grin=False)

    elif expr_id == "combat":
        paint_soft_blush_and_nose(tile, blush_strength=0.26)
        paint_open_eye(
            tile,
            mask,
            EYE_L_X,
            EYE_Y + 4,
            -1,
            rx=124,
            ry=100,
            upper_lid_drop=0.32,
            lower_lid_lift=0.08,
            iris_scale=0.71,
            pupil_scale=0.33,
            fierce_tilt=0.46,
        )
        paint_open_eye(
            tile,
            mask,
            EYE_R_X,
            EYE_Y + 4,
            +1,
            rx=124,
            ry=100,
            upper_lid_drop=0.32,
            lower_lid_lift=0.08,
            iris_scale=0.71,
            pupil_scale=0.33,
            fierce_tilt=0.46,
        )
        paint_eyebrows(
            tile, mask, [(164, 256), (290, 268), (408, 304)], widths=(24, 34, 30, 14), furrow_lines=True
        )
        paint_mouth_determined(tile)

    elif expr_id == "attack":
        paint_soft_blush_and_nose(tile, blush_strength=0.42)
        paint_open_eye(
            tile,
            mask,
            EYE_L_X,
            EYE_Y + 8,
            -1,
            rx=126,
            ry=96,
            upper_lid_drop=0.36,
            lower_lid_lift=0.14,
            iris_scale=0.66,
            pupil_scale=0.30,
            fierce_tilt=0.72,
        )
        paint_open_eye(
            tile,
            mask,
            EYE_R_X,
            EYE_Y + 8,
            +1,
            rx=126,
            ry=96,
            upper_lid_drop=0.36,
            lower_lid_lift=0.14,
            iris_scale=0.66,
            pupil_scale=0.30,
            fierce_tilt=0.72,
        )
        paint_eyebrows(
            tile, mask, [(158, 244), (290, 274), (416, 322)], widths=(28, 38, 34, 16), furrow_lines=True
        )
        paint_mouth_battlecry(tile)

    elif expr_id == "cast":
        paint_soft_blush_and_nose(tile, blush_strength=0.30)
        paint_open_eye(
            tile,
            mask,
            EYE_L_X,
            EYE_Y - 4,
            -1,
            rx=126,
            ry=112,
            upper_lid_drop=0.02,
            lower_lid_lift=0.02,
            iris_scale=0.79,
            pupil_scale=0.31,
            gaze=(0.0, -0.05),
            arcane_glow=True,
            catchlight_boost=1.25,
        )
        paint_open_eye(
            tile,
            mask,
            EYE_R_X,
            EYE_Y - 4,
            +1,
            rx=126,
            ry=112,
            upper_lid_drop=0.02,
            lower_lid_lift=0.02,
            iris_scale=0.79,
            pupil_scale=0.31,
            gaze=(0.0, -0.05),
            arcane_glow=True,
            catchlight_boost=1.25,
        )
        paint_eyebrows(tile, mask, [(168, 252), (282, 206), (398, 236)], widths=(20, 28, 22, 10))
        paint_mouth_chant(tile)

    elif expr_id == "hurt":
        paint_soft_blush_and_nose(tile, blush_strength=0.20)
        paint_wince_eyes(tile)
        paint_eyebrows(
            tile, mask, [(170, 294), (286, 258), (400, 228)], widths=(22, 30, 26, 12), furrow_lines=True
        )
        paint_mouth_wince(tile)

    elif expr_id == "ko":
        paint_soft_blush_and_nose(tile, blush_strength=0.10)
        paint_ko_eyes(tile)
        paint_eyebrows(tile, mask, [(170, 292), (288, 258), (398, 242)], widths=(18, 24, 20, 10))
        paint_mouth_ko(tile)

    elif expr_id == "victory":
        paint_soft_blush_and_nose(tile, blush_strength=0.46, extra_sparkle=True)
        paint_happy_eyes(tile)
        paint_eyebrows(tile, mask, [(168, 252), (282, 210), (396, 234)], widths=(22, 30, 24, 12))
        paint_mouth_smile(tile, width=148, curve=36, open_grin=True, wide_joy=True)

    elif expr_id == "blink_wave":
        # Warm closed-lid blink + friendly closed smile so 0.12 s organic blinks never flash teeth.
        paint_soft_blush_and_nose(tile, blush_strength=0.36)
        paint_blink_wave_eyes(tile)
        paint_eyebrows(tile, mask, [(172, 270), (282, 236), (394, 256)], widths=(22, 28, 24, 12))
        paint_mouth_smile(tile, width=140, curve=30, open_grin=False)

    return tile, mask


def save_preview(atlas_small: Image.Image, mask_small: Image.Image, layout, preview_path: str):
    os.makedirs(os.path.dirname(os.path.abspath(preview_path)), exist_ok=True)
    out_w, out_h = atlas_small.size
    a_np = np.array(atlas_small, dtype=np.float32) / 255.0
    m_np = np.array(mask_small, dtype=np.float32) / 255.0
    skin_bg = np.array([0.88, 0.68, 0.53], dtype=np.float32)
    eye_col = np.array([0.18, 0.48, 0.88], dtype=np.float32)
    brow_col = np.array([0.32, 0.20, 0.13], dtype=np.float32)

    fg = a_np[..., :3].copy()
    r_m = m_np[..., 0:1]
    g_m = m_np[..., 1:2]
    b_m = m_np[..., 2:3]
    fg = fg * (1.0 - r_m) + (fg * eye_col * 1.55) * r_m
    fg = fg * (1.0 - g_m) + (fg * brow_col * 1.28) * g_m
    fg = np.clip(fg + b_m * np.array([0.45, 0.22, 0.88]) * 0.48, 0.0, 1.0)
    alpha = a_np[..., 3:4]
    comp = skin_bg * (1.0 - alpha) + fg * alpha
    prev_img = Image.fromarray(np.clip(comp * 255.0, 0, 255).astype(np.uint8), "RGB")

    pd = ImageDraw.Draw(prev_img)
    for col in range(1, COLS):
        pd.line([(col * 512, 0), (col * 512, out_h)], fill=(90, 70, 60), width=2)
    pd.line([(0, 512), (out_w, 512)], fill=(90, 70, 60), width=2)
    for expr_id, col, row in layout:
        x0, y0 = col * 512 + 14, row * 512 + 12
        pd.rectangle((x0 - 6, y0 - 4, x0 + 210, y0 + 26), fill=(30, 22, 26))
        pd.text((x0, y0), f"({col},{row}) {expr_id.upper()}", fill=(252, 244, 230))
    prev_img.save(preview_path, "JPEG", quality=92)
    print(f"[atlas] Saved preview {preview_path}")


def main():
    args = parse_args()
    layout = [
        ("idle", 0, 0),
        ("combat", 1, 0),
        ("attack", 2, 0),
        ("cast", 3, 0),
        ("hurt", 0, 1),
        ("ko", 1, 1),
        ("victory", 2, 1),
        ("blink_wave", 3, 1),
    ]

    full_atlas = Image.new("RGBA", (TS * COLS, TS * ROWS), (0, 0, 0, 0))
    full_mask = Image.new("RGBA", (TS * COLS, TS * ROWS), (0, 0, 0, 0))

    for expr_id, col, row in layout:
        tile, mask = build_tile(expr_id)
        full_atlas.paste(tile, (col * TS, row * TS))
        full_mask.paste(mask, (col * TS, row * TS))
        print(f"[atlas] Painted tile ({col},{row}) {expr_id}")

    out_w, out_h = 2048, 1024
    atlas_small = full_atlas.resize((out_w, out_h), Image.Resampling.LANCZOS)
    mask_small = full_mask.resize((out_w, out_h), Image.Resampling.LANCZOS)

    os.makedirs(os.path.dirname(os.path.abspath(args.atlas)), exist_ok=True)
    os.makedirs(os.path.dirname(os.path.abspath(args.mask)), exist_ok=True)
    atlas_small.save(args.atlas, "PNG")
    mask_small.save(args.mask, "PNG")
    print(f"[atlas] Saved {args.atlas} ({os.path.getsize(args.atlas) // 1024} KB)")
    print(f"[atlas] Saved {args.mask} ({os.path.getsize(args.mask) // 1024} KB)")

    if args.preview:
        save_preview(atlas_small, mask_small, layout, args.preview)


if __name__ == "__main__":
    main()
