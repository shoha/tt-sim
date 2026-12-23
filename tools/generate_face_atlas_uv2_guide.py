"""Generate an artist-ready 2048x1024 transparent UV2 wireframe & landmark guide for hand-painting faces.

Reads `assets/base_mesh/base_body.glb` directly (pure Python + numpy + Pillow, zero Blender needed)
and projects BaseBody's exact `UV2` (glTF `TEXCOORD_1`) front-face mesh triangles and 3D anatomical
landmarks into every cell of the 4x2 face atlas grid.

Run with:
  uv run --with pillow --with numpy python3 tools/generate_face_atlas_uv2_guide.py

Output:
  - tools/artist_guides/face_atlas_uv2_guide.png (2048x1024 transparent RGBA overlay for Photoshop/Procreate/Krita)
"""

import argparse
import json
import os
import struct

import numpy as np
from PIL import Image, ImageDraw, ImageFont

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_GLB = os.path.join(REPO_ROOT, "assets/base_mesh/base_body.glb")
DEFAULT_OUT = os.path.join(REPO_ROOT, "tools/artist_guides/face_atlas_uv2_guide.png")
DEFAULT_ATLAS = os.path.join(REPO_ROOT, "assets/materials/face_atlas_2d.png")

OUT_W = 2048
OUT_H = 1024
COLS = 4
ROWS = 2
CELL_W = OUT_W // COLS  # 512
CELL_H = OUT_H // ROWS  # 512
SS = 2  # 2x supersampling for crisp anti-aliased thin lines

# Exact live 4x2 production cell order matching Mpfb2ExpressionController & body_cutout.gdshader.
CELL_META = [
    (0, 0, "(0,0) Idle / Neutral", "Open eye (R=Iris, G=Brow)"),
    (1, 0, "(1,0) Combat / Determined", "Open eye (R=Iris, G=Brow)"),
    (2, 0, "(2,0) Attack / Battle Cry", "Open eye (R=Iris, G=Brow)"),
    (3, 0, "(3,0) Cast / Mystic Focus", "Open eye (R=Iris, G=Brow, B=Glow)"),
    (0, 1, "(0,1) Hurt / Wince", "Closed lids (G=Brow)"),
    (1, 1, "(1,1) KO / Downed", "Closed lids (G=Brow)"),
    (2, 1, "(2,1) Victory / Joy", "Smiling lids (G=Brow)"),
    (3, 1, "(3,1) Blink / Friendly Wave", "Closed blink (G=Brow)"),
]

# Calibrated Style B+ / BaseBody UV2 landmark coordinates (normalized [0..1] per tile).
EYE_L_UV = (0.294, 0.428)
EYE_R_UV = (0.706, 0.428)
EYE_RX_UV = 96.0 / 1024.0
EYE_RY_UV = 64.0 / 1024.0
BROW_V_TOP = 0.252
BROW_V_BOT = 0.332
LIP_SEAM_V = 0.780
LIP_UPPER_V = 0.754
LIP_LOWER_V = 0.798
LIP_CORNER_L_U = 0.385
LIP_CORNER_R_U = 0.615
SAFE_PAD = 0.015  # body_cutout.gdshader clamps UV2 to [0.015, 0.985]


def parse_args():
    parser = argparse.ArgumentParser(
        description="Generate 2048x1024 transparent BaseBody UV2 artist guide overlay"
    )
    parser.add_argument("--glb", default=DEFAULT_GLB, help="Input base_body.glb path")
    parser.add_argument("--out", default=DEFAULT_OUT, help="Output transparent PNG path")
    parser.add_argument(
        "--overlay", default="", help="Optional path to save guide composited on face_atlas_2d.png"
    )
    return parser.parse_args()


def load_base_body_uv2(glb_path: str):
    """Extracts BaseBody neutral 3D positions, UV2 (TEXCOORD_1), and triangle indices from GLB."""
    with open(glb_path, "rb") as f:
        data = f.read()
    _magic, _ver, _length = struct.unpack_from("<III", data, 0)
    jlen, _jtype = struct.unpack_from("<II", data, 12)
    gltf = json.loads(data[20 : 20 + jlen].decode("utf-8"))
    blen, _btype = struct.unpack_from("<II", data, 20 + jlen)
    bin_blob = data[28 + jlen : 28 + jlen + blen]

    def read_acc(idx: int) -> np.ndarray:
        acc = gltf["accessors"][idx]
        bv = gltf["bufferViews"][acc["bufferView"]]
        off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
        count = acc["count"]
        ctype = acc["componentType"]
        dtype = {5126: np.float32, 5123: np.uint16, 5125: np.uint32, 5121: np.uint8}[ctype]
        ncomp = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[acc["type"]]
        stride = bv.get("byteStride", 0)
        item = np.dtype(dtype).itemsize * ncomp
        if stride and stride != item:
            raw = np.frombuffer(bin_blob, dtype=np.uint8, offset=off, count=count * stride).reshape(
                count, stride
            )
            arr = np.frombuffer(raw[:, :item].tobytes(), dtype=dtype)
        else:
            arr = np.frombuffer(bin_blob, dtype=dtype, offset=off, count=count * ncomp)
        if ncomp > 1:
            arr = arr.reshape(count, ncomp)
        return arr.copy()

    body_mesh = next((m for m in gltf["meshes"] if m.get("name") == "BaseBody"), gltf["meshes"][0])
    prim = body_mesh["primitives"][0]
    pos = read_acc(prim["attributes"]["POSITION"])
    uv2 = read_acc(prim["attributes"]["TEXCOORD_1"])
    indices = read_acc(prim["indices"]).reshape(-1, 3)

    in_face = (uv2[:, 0] > 0.01) & (uv2[:, 0] < 0.99) & (uv2[:, 1] > 0.01) & (uv2[:, 1] < 0.99)
    face_tris = indices[in_face[indices].all(axis=1)]
    return pos, uv2, face_tris, in_face


def collect_unique_edges(tris: np.ndarray):
    """Returns deduplicated undirected edge pairs (v0, v1) from triangle array."""
    e0 = np.stack([tris[:, 0], tris[:, 1]], axis=1)
    e1 = np.stack([tris[:, 1], tris[:, 2]], axis=1)
    e2 = np.stack([tris[:, 2], tris[:, 0]], axis=1)
    edges = np.concatenate([e0, e1, e2], axis=0)
    edges = np.sort(edges, axis=1)
    return np.unique(edges, axis=0)


def draw_dashed_rect(draw: ImageDraw.ImageDraw, rect, color, width=2, dash=14, gap=10):
    x0, y0, x1, y1 = rect
    for x in range(int(x0), int(x1), dash + gap):
        draw.line([(x, y0), (min(x + dash, x1), y0)], fill=color, width=width)
        draw.line([(x, y1), (min(x + dash, x1), y1)], fill=color, width=width)
    for y in range(int(y0), int(y1), dash + gap):
        draw.line([(x0, y), (x0, min(y + dash, y1))], fill=color, width=width)
        draw.line([(x1, y), (x1, min(y + dash, y1))], fill=color, width=width)


def draw_dashed_hline(draw: ImageDraw.ImageDraw, x0, x1, y, color, width=2, dash=12, gap=10):
    for x in range(int(x0), int(x1), dash + gap):
        draw.line([(x, y), (min(x + dash, x1), y)], fill=color, width=width)


def draw_label_pill(draw: ImageDraw.ImageDraw, x, y, text, color, font):
    bbox = draw.textbbox((x, y), text, font=font)
    pad_x, pad_y = 5, 2
    draw.rounded_rectangle(
        (bbox[0] - pad_x, bbox[1] - pad_y, bbox[2] + pad_x, bbox[3] + pad_y),
        radius=4,
        fill=(14, 18, 24, 165),
    )
    draw.text((x, y), text, fill=color, font=font)


def draw_crosshair(draw: ImageDraw.ImageDraw, cx, cy, arm, color, width=2, label="", font=None):
    draw.line([(cx - arm, cy), (cx + arm, cy)], fill=color, width=width)
    draw.line([(cx, cy - arm), (cx, cy + arm)], fill=color, width=width)
    r = max(arm // 3, 4)
    draw.ellipse((cx - r, cy - r, cx + r, cy + r), outline=color, width=width)
    if label and font is not None:
        draw_label_pill(draw, cx + arm + 8, cy - 11, label, color, font)


def load_font(size: int):
    for candidate in (
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    ):
        if os.path.exists(candidate):
            try:
                return ImageFont.truetype(candidate, size)
            except OSError:
                pass
    return ImageFont.load_default()


def build_single_cell_wireframe(pos, uv2, edges, in_face) -> Image.Image:
    """Renders one 1024x1024 supersampled UV2 wireframe + 3D anatomical landmark overlay."""
    ts = CELL_W * SS
    cell = Image.new("RGBA", (ts, ts), (0, 0, 0, 0))
    d = ImageDraw.Draw(cell)
    font_sm = load_font(18)

    # 1. Crisp UV2 3D head mesh wireframe (cyan across face; warm amber on nose & lip ridges).
    wire_cyan = (18, 210, 240, 128)
    wire_amber = (255, 174, 42, 195)
    for a, b in edges:
        ua, va = float(uv2[a, 0]), float(uv2[a, 1])
        ub, vb = float(uv2[b, 0]), float(uv2[b, 1])
        mid_u = 0.5 * (ua + ub)
        mid_v = 0.5 * (va + vb)
        on_lip_ridge = (abs(mid_u - 0.5) < 0.14) and (0.735 <= mid_v <= 0.818)
        on_nose_bridge = (abs(mid_u - 0.5) < 0.065) and (0.38 <= mid_v <= 0.62)
        col = wire_amber if (on_lip_ridge or on_nose_bridge) else wire_cyan
        d.line([(ua * ts, va * ts), (ub * ts, vb * ts)], fill=col, width=2)

    # 2. Compute exact measured 3D nose tip peak from BaseBody neutral vertices.
    nose_m = in_face & (np.abs(uv2[:, 0] - 0.5) < 0.08) & (uv2[:, 1] > 0.45) & (uv2[:, 1] < 0.66)
    nose_idx = int(np.argmax(pos[nose_m, 2]))
    nose_u = float(uv2[nose_m][nose_idx, 0])
    nose_v = float(uv2[nose_m][nose_idx, 1])

    # 3. Safe UV2 clamp margin & vertical centerline + headgear/beard clearance guides.
    pad_px = SAFE_PAD * ts
    draw_dashed_rect(
        d, (pad_px, pad_px, ts - pad_px, ts - pad_px), (90, 232, 255, 185), width=3, dash=14, gap=10
    )
    # Centerline X = 0.500
    d.line([(ts * 0.5, pad_px), (ts * 0.5, ts - pad_px)], fill=(255, 210, 110, 130), width=2)
    # Hat brim / hair fringe warning line (V = 0.14) & beard/chin line (V = 0.89)
    draw_dashed_hline(d, pad_px, ts - pad_px, ts * 0.14, (255, 128, 96, 170), width=2, dash=12, gap=10)
    draw_label_pill(d, ts - 228, ts * 0.14 - 28, "HAT / FRINGE LINE", (255, 170, 140, 245), font_sm)
    draw_dashed_hline(d, pad_px, ts - pad_px, ts * 0.89, (255, 128, 96, 170), width=2, dash=12, gap=10)
    draw_label_pill(d, ts - 218, ts * 0.89 + 8, "BEARD / CHIN LINE", (255, 170, 140, 245), font_sm)

    # 4. Brow ridge band (G channel tint zone).
    brow_col = (100, 255, 145, 215)
    for x0_u, x1_u in ((0.155, 0.415), (0.585, 0.845)):
        draw_dashed_rect(
            d,
            (x0_u * ts, BROW_V_TOP * ts, x1_u * ts, BROW_V_BOT * ts),
            brow_col,
            width=3,
            dash=10,
            gap=8,
        )
    draw_label_pill(d, 0.155 * ts, BROW_V_TOP * ts - 28, "BROW ZONE (MASK.G)", (130, 255, 170, 245), font_sm)

    # 5. Eye center crosshairs & almond socket ovals (R channel iris zone).
    eye_col = (72, 238, 255, 250)
    for ex_u, ey_v, tag in ((EYE_L_UV[0], EYE_L_UV[1], "EYE L"), (EYE_R_UV[0], EYE_R_UV[1], "EYE R")):
        cx, cy = ex_u * ts, ey_v * ts
        rx, ry = EYE_RX_UV * ts, EYE_RY_UV * ts
        d.ellipse((cx - rx, cy - ry, cx + rx, cy + ry), outline=(72, 238, 255, 225), width=3)
        draw_crosshair(d, cx, cy, 18, eye_col, width=3, label=tag, font=font_sm)

    # 6. Nose bridge & measured 3D nose tip crosshair.
    nose_col = (255, 198, 74, 250)
    d.line([(ts * 0.5, ts * 0.41), (nose_u * ts, nose_v * ts)], fill=(255, 198, 74, 190), width=3)
    draw_crosshair(d, nose_u * ts, nose_v * ts, 16, nose_col, width=3, label="NOSE TIP", font=font_sm)

    # 7. Measured 3D lip ridge (upper peak, 3D parting seam, lower peak, mouth corners).
    lip_col = (255, 174, 68, 250)
    lx0, lx1 = LIP_CORNER_L_U * ts, LIP_CORNER_R_U * ts
    d.line([(lx0, LIP_SEAM_V * ts), (lx1, LIP_SEAM_V * ts)], fill=lip_col, width=4)
    draw_dashed_hline(d, lx0 + 20, lx1 - 20, LIP_UPPER_V * ts, (255, 210, 128, 195), width=2, dash=8, gap=8)
    draw_dashed_hline(d, lx0 + 20, lx1 - 20, LIP_LOWER_V * ts, (255, 210, 128, 195), width=2, dash=8, gap=8)
    draw_crosshair(d, ts * 0.5, LIP_SEAM_V * ts, 14, lip_col, width=3)
    for cx_u in (LIP_CORNER_L_U, LIP_CORNER_R_U):
        cx, cy = cx_u * ts, LIP_SEAM_V * ts
        d.ellipse((cx - 7, cy - 7, cx + 7, cy + 7), outline=lip_col, width=3)
    draw_label_pill(d, lx1 + 12, LIP_SEAM_V * ts - 12, "3D LIP SEAM", lip_col, font_sm)

    return cell


def build_uv2_guide(glb_path: str) -> Image.Image:
    pos, uv2, face_tris, in_face = load_base_body_uv2(glb_path)
    edges = collect_unique_edges(face_tris)
    print(f"[uv2-guide] Loaded BaseBody: {len(face_tris)} front-face UV2 tris, {len(edges)} unique edges")

    base_cell = build_single_cell_wireframe(pos, uv2, edges, in_face)

    canvas = Image.new("RGBA", (OUT_W * SS, OUT_H * SS), (0, 0, 0, 0))
    ts = CELL_W * SS
    font_title = load_font(26)
    font_sub = load_font(18)

    for col, row, title, sub in CELL_META:
        ox, oy = col * ts, row * ts
        canvas.alpha_composite(base_cell, dest=(ox, oy))
        d = ImageDraw.Draw(canvas)
        # Compact translucent top-left expression badge inside each cell.
        d.rounded_rectangle((ox + 22, oy + 20, ox + 465, oy + 88), radius=8, fill=(14, 20, 28, 175))
        d.text((ox + 34, oy + 26), title, fill=(246, 250, 255, 245), font=font_title)
        d.text((ox + 34, oy + 58), sub, fill=(140, 228, 248, 230), font=font_sub)

    # Crisp 4x2 tile grid borders.
    gd = ImageDraw.Draw(canvas)
    border_col = (80, 230, 255, 215)
    for c in range(COLS + 1):
        x = min(c * ts, OUT_W * SS - 2)
        gd.line([(x, 0), (x, OUT_H * SS)], fill=border_col, width=4)
    for r in range(ROWS + 1):
        y = min(r * ts, OUT_H * SS - 2)
        gd.line([(0, y), (OUT_W * SS, y)], fill=border_col, width=4)

    return canvas.resize((OUT_W, OUT_H), Image.Resampling.LANCZOS)


def save_overlay_preview(guide_img: Image.Image, atlas_path: str, out_path: str):
    atlas = Image.open(atlas_path).convert("RGBA")
    mask_path = atlas_path.replace(".png", "_mask.png")
    a_np = np.asarray(atlas, dtype=np.float32) / 255.0
    skin = np.array([0.878, 0.682, 0.533], dtype=np.float32)
    art = a_np[..., :3].copy()
    if os.path.exists(mask_path):
        m_np = np.asarray(Image.open(mask_path).convert("RGBA"), dtype=np.float32) / 255.0
        rm, gm, bm = m_np[..., 0:1], m_np[..., 1:2], m_np[..., 2:3]
        art = art * (1.0 - rm) + np.clip(art * np.array([0.24, 0.54, 0.90]) * 1.45, 0, 1) * rm
        art = art * (1.0 - gm) + np.clip(art * np.array([0.34, 0.22, 0.14]) * 1.25, 0, 1) * gm
        art = np.clip(art + bm * np.array([0.24, 0.56, 0.95]) * 0.45, 0, 1)
    alpha = a_np[..., 3:4]
    comp = skin * (1.0 - alpha) + art * alpha
    bg = Image.fromarray(np.clip(comp * 255.0, 0, 255).astype(np.uint8), "RGB").convert("RGBA")
    bg.alpha_composite(guide_img)
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    bg.convert("RGB").save(out_path, "JPEG", quality=92)
    print(f"[uv2-guide] Saved overlay preview {out_path}")


def main():
    args = parse_args()
    guide = build_uv2_guide(args.glb)
    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    guide.save(args.out, "PNG")
    print(f"[uv2-guide] Saved {args.out} ({os.path.getsize(args.out) // 1024} KB)")
    if args.overlay and os.path.exists(DEFAULT_ATLAS):
        save_overlay_preview(guide, DEFAULT_ATLAS, args.overlay)


if __name__ == "__main__":
    main()
