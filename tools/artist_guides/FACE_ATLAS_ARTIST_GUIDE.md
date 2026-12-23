# Artist Guide — Hand-Painting 2D Miniature Faces (`face_atlas_2d.png`)

`tt-sim` renders character faces onto the smooth socketless 3D `BaseBody` head using a single **2048×1024** RGBA gouache sheet (`4 × 2` grid of `512×512` expression tiles) paired with an RGB tint mask. You can hand-paint straight over the atlas in Photoshop, Procreate, Krita, or Clip Studio Paint — no Blender or code required.

## 1. Files You Edit (and the Locked Guide Layer)

| File | Size | Purpose |
|---|---:|---|
| `assets/materials/face_atlas_2d.png` | `2048×1024` RGBA | Painted eyes, brows, cheek/nose warmth, and mouths on a **transparent** background (skin tone shows through from the player's Skin Color swatch). |
| `assets/materials/face_atlas_2d_mask.png` | `2048×1024` RGBA | **Opaque-alpha** (`A = 255`, black `#000000` background) per-channel tint mask controlling live Character Creator color swatches (`R`, `G`, `B`). |
| `tools/artist_guides/face_atlas_uv2_guide.png` | `2048×1024` RGBA | **Locked guide overlay** extracted directly from `assets/base_mesh/base_body.glb`'s `UV2` triangles + 3D eye, brow, nose-tip, and 3D lip-seam landmarks. Hide before exporting! |

Regenerate the default procedural Style B+ atlas or UV2 wireframe guide anytime:
```bash
uv run --with pillow --with numpy python3 tools/generate_face_atlas_2d.py
uv run --with pillow --with numpy python3 tools/generate_face_atlas_uv2_guide.py
```

## 2. Exact `4 × 2` Tile Grid (`512×512` px per cell)

Match `Mpfb2ExpressionController`'s exact cell coordinates `(col, row)`:

| Col 0 (`x: 0..511`) | Col 1 (`x: 512..1023`) | Col 2 (`x: 1024..1535`) | Col 3 (`x: 1536..2047`) |
|---|---|---|---|
| **`(0,0)` Idle / Neutral**<br>Default relaxed gaze & warm mouth (`R` + `G`) | **`(1,0)` Combat / Determined**<br>Focused gaze, furrowed brows, fierce demeanor baseline (`R` + `G`) | **`(2,0)` Attack / Battle Cry**<br>Fierce eyes & open shout during melee slash (`R` + `G`) | **`(3,0)` Cast / Mystic Focus**<br>Focused chant + subtle arcane shimmer (`R` + `G` + `B`) |
| **`(0,1)` Hurt / Wince**<br>Squeezed lids & grimace on damage / heavy drop (`G`) | **`(1,1)` KO / Downed**<br>Drowsy closed lids & slack mouth while downed (`G`) | **`(2,1)` Victory / Joy**<br>Happy smiling lids & open grin on victory / wave (`G`) | **`(3,1)` Blink / Friendly Wave**<br>Closed blink matching Neutral mouth for smooth 0.12 s blinks (`G`) |

> **Tile Safe Padding:** `body_cutout.gdshader` clamps `UV2` to `[0.015..0.985]` inside each cell (~8 px border) and fades washes smoothly before cell edges to prevent mipmap bleed between neighbors. Keep all opaque brushwork inside the dashed cyan safe box, below the **Hat / Fringe Line** (`V = 0.14`), and above the **Beard / Chin Line** (`V = 0.89`).

## 3. Mask Channels (`face_atlas_2d_mask.png`)

Paint on a pure black (`#000000`, `alpha = 255`) canvas using pure RGB channels:

- **Red (`R`, `#FF0000`) — Iris Tint (`face_eye_color`):** White/grayscale pixels painted in `face_atlas_2d.png` where `mask.r > 0` are multiplied by the player's **Eyes** swatch (`× 1.65`, slight saturation lift). Keep pupils, sclera, lash lines, and matte light dabs at `R = 0` so they stay neutral.
- **Green (`G`, `#00FF00`) — Eyebrow Tint (`face_brow_color`):** Neutral light-warm brush strokes where `mask.g > 0` are multiplied by the player's contrast-floored **Hair & Brows** swatch (`× 1.30`). Keep `R` and `G` cleanly separated so BC7 compression never bleeds tint across eye/brow borders.
- **Blue (`B`, `#0000FF`) — Arcane Eye Glow (`EMISSION`):** Active **only** on **`(3,0) Cast / Mystic Focus`** during `cast_spell` (`× 0.52` unlit `face_eye_color`). Keep `B = 0` on all other 7 tiles.

## 4. Hand-Painting Workflow & Live Godot Hot-Reload

1. Open `assets/materials/face_atlas_2d.png` in Photoshop / Procreate / Krita and place `tools/artist_guides/face_atlas_uv2_guide.png` on top as a **locked guide layer** (toggle visibility off before export).
2. **Option A — Tintable Neutral Irises (Recommended, keeps Character Creator Eye Color working):** Paint irises in warm mid-gray values (`#686460..#A8A098`) in `face_atlas_2d.png` and paint their mask in **Red (`#FF0000`)** on `face_atlas_2d_mask.png`.
3. **Option B — Full-Color Hand-Painted Eyes (Custom Fixed Palette):** Paint any full-color irises/brows straight into `face_atlas_2d.png` and leave `R = 0` (and/or `G = 0`) in `face_atlas_2d_mask.png` wherever you want your exact brushwork un-tinted.
4. **Painted Tabletop Miniature Tips (Style B+):**
   - Keep sclera **muted warm parchment-cream** (`#DED2C0`, never pure `#FFFFFF`) with a soft sepia upper-lid shadow so eyes blend harmoniously on both porcelain and deep brown complexions.
   - Use **warm roasted-sepia** (`#321E17`) for upper lids rather than flat `#000000`, and keep catchlights to at most one subtle matte warm dab.
   - Align Neutral & Blink mouth lines along the amber **`3D LIP SEAM`** guide (`V = 0.780`, corners `U = 0.385..0.615`) with a very gentle under-lip shadow so painted lips reinforce `BaseBody`'s sculpted 3D lips instead of doubling them.
5. **Save & Hot-Reload:** Overwrite `assets/materials/face_atlas_2d.png` (and `face_atlas_2d_mask.png` if edited) as 8-bit RGBA PNG. With the Godot editor open, saving triggers automatic hot-reimport (`mipmaps/generate = true`, BPTC high-quality) and updates live previews on the spot; from CLI, run:
   ```bash
   /Applications/Godot.app/Contents/MacOS/Godot --headless --import --path .
   ```
