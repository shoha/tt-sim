# Artist Guide — Hand-Painting 2D Miniature Faces (All 3 H4 Face Styles)

`tt-sim` renders character faces onto the H4 Planar Tabletop 3D `BaseBody` head using **three selectable `2048×1024` RGBA gouache sheets** (`4 × 2` grid of `512×512` expression tiles) paired with RGB tint masks, loaded into a single shared 3-layer `Texture2DArray` (`+0` extra draw calls). You can hand-paint straight over any style atlas in Photoshop, Procreate, Krita, or Clip Studio Paint — no Blender or code required.

## 1. Files You Edit (All 3 Styles + Face Marks + Locked Guide)

| Layer | Style ID & Name | Atlas (`2048×1024` RGBA) | Tint Mask (`2048×1024` RGBA, `A=255`) | Art Direction |
|---:|---|---|---|---|
| **`0` (Default)** | **`minimal_mini`** — Minimalist | `assets/materials/face_atlas_2d.png` | `assets/materials/face_atlas_2d_mask.png` | *For The King / Tunic*: hand-painted tapered walnut-oval zero-sclera eyes with soft upper-lash cap, warm cream gouache glint & subtle lower eye-color sheen, tapered gouache brush brows, warm upturned Neutral smile, subtle nose warmth. |
| **`1`** | **`graphic_cel`** — Graphic Cel | `assets/materials/face_atlas_2d_graphic_cel.png` | `assets/materials/face_atlas_2d_graphic_cel_mask.png` | *Hades / Fire Emblem / BotW*: calligraphic thick-to-thin winged lashes, warm parchment sclera with upper-lid cast shadow, multi-layered painted jewel irises (`R` mask), bold tapered brows, triangular nose-base shadow, charismatic hand-inked lips. |
| **`2`** | **`sculpted_iconic`** — Iconic | `assets/materials/face_atlas_2d_sculpted_iconic.png` | `assets/materials/face_atlas_2d_sculpted_iconic_mask.png` | *Tunic / Pentiment / Carved Woodblock Mini*: crisp hand-inked dark almond/crescent eye silhouettes with subtle warm matte iris tint (`R` mask) & warm micro-glint inside velvety warm-umber orbital socket washes, calligraphic brows (`G` mask), carved nose accent, radiant `CAST` glow. |

Additional face files:

| File | Size | Purpose |
|---|---:|---|
| `assets/materials/face_marks_atlas.png` | `1024×512` RGBA | `4 × 2` grid of `256×256` UV2 decals (scars, freckles, blush, warpaint, beauty mark, nose bandage) aligned to H4 landmarks and tinted by `face_mark_color`. |
| `tools/artist_guides/face_atlas_uv2_guide.png` | `2048×1024` RGBA | **Locked guide overlay** extracted directly from H4 `assets/base_mesh/base_body.glb`'s `UV2` triangles + 3D eye, brow, nose-tip, and mouth landmarks. Hide before exporting! |
| `tools/artist_guides/h4_face_uv2_landmarks.json` | JSON | Exact machine-readable H4 `UV2` eye/brow/nose/mouth/chin landmark coordinates emitted by `tools/build_socketless_head.py`. |

### Exact H4 Planar Tabletop Head `UV2` Coordinates (Normalized `[0..1]` per `512×512` Tile)

| Landmark | `U` (Left → Right) | `V` (Top → Bottom) | Pixel in `512×512` Tile |
|---|---:|---:|---:|
| **Brow ridge center** (`MASK.G`) | `0.155..0.415` / `0.585..0.845` | `0.2498` (`0.214..0.286`) | `y = 128 px` |
| **Left / Right eye center** (`MASK.R`) | `0.2831` / `0.7169` | `0.3900` | `(145, 200)` / `(367, 200)` |
| **3D planar wedge nose tip** | `0.5000` | `0.5786` | `(256, 296)` |
| **3D nose base** | `0.5000` | `0.6521` | `(256, 334)` |
| **Mouth plane center** | `0.3800..0.6200` | `0.7970` (`0.772..0.818`) | `y = 408 px` |
| **Carved chin front** | `0.5000` | `0.9650` | `y = 494 px` |

*(Projection cylinder in Basis space: `z_min = 1.4485 m`, `z_max = 1.5996 m`, `cyl_y = -0.056 m`, `half_angle = 0.90 rad`.)*

Regenerate all 3 procedural H4 style atlas pairs, face marks, or the UV2 wireframe guide anytime:
```bash
uv run --with pillow --with numpy python3 tools/generate_face_atlas_2d.py
uv run --with pillow --with numpy python3 tools/generate_face_marks_atlas.py
uv run --with pillow --with numpy python3 tools/generate_face_atlas_uv2_guide.py
```

## 2. Exact `4 × 2` Tile Grid (`512×512` px per cell)

Match `Mpfb2ExpressionController`'s exact cell coordinates `(col, row)` in all 3 style atlases:

| Col 0 (`x: 0..511`) | Col 1 (`x: 512..1023`) | Col 2 (`x: 1024..1535`) | Col 3 (`x: 1536..2047`) |
|---|---|---|---|
| **`(0,0)` Idle / Neutral**<br>Default relaxed expression & warm mouth (`R` + `G`) | **`(1,0)` Combat / Determined**<br>Focused gaze, furrowed brows, fierce demeanor baseline (`R` + `G`) | **`(2,0)` Attack / Battle Cry**<br>Fierce brows/eyes & open shout during melee slash (`R` + `G`) | **`(3,0)` Cast / Mystic Focus**<br>Focused chant + subtle arcane shimmer (`R` + `G` + `B`) |
| **`(0,1)` Hurt / Wince**<br>Squeezed lids & grimace on damage / heavy drop (`G`) | **`(1,1)` KO / Downed**<br>Drowsy closed lids & slack mouth while downed (`G`) | **`(2,1)` Victory / Joy**<br>Happy smiling lids & joyful grin on victory / wave (`G`) | **`(3,1)` Blink / Friendly Wave**<br>Closed blink matching Neutral mouth for smooth 0.12 s blinks (`G`) |

> **Tile Safe Padding:** `body_cutout.gdshader` clamps `UV2` to `[0.012..0.988]` inside each cell and fades washes smoothly before cell edges to prevent mipmap bleed between neighbors. Keep all opaque brushwork inside the dashed cyan safe box, below the **Hat / Fringe Line** (`V = 0.14`), and above the **Beard / Chin Line** (`V = 0.89`).

## 3. Mask Channels (`*_mask.png`)

Paint on a pure black (`#000000`, `alpha = 255`) canvas using pure RGB channels:

- **Red (`R`, `#FF0000`) — Iris Tint (`face_eye_color`):** Neutral grayscale pixels where `mask.r > 0` are multiplied by the player's **Eyes** swatch (`× 1.68`, slight saturation lift).
  - On `minimal_mini`, keep `R` concentrated in the subtle lower iris glaze crescent so dark walnut-oval zero-sclera eyes stay iconic while still reflecting Eye Color swatches up close.
  - On `graphic_cel`, paint `R` across the faceted jewel iris (leaving pupils, sclera, lashes, and catchlight at `R = 0`).
  - On `sculpted_iconic`, paint subtle `R` inside the dark woodblock almond eyes (and bright `R` + `B` on `CAST`) so Eye Color swatches lend refined dark-matte tint without breaking the hand-inked storybook aesthetic.
- **Green (`G`, `#00FF00`) — Eyebrow Tint (`face_brow_color`):** Neutral light-warm brush strokes where `mask.g > 0` are multiplied by the player's contrast-floored **Hair & Brows** swatch (`× 1.32`). Keep `R` and `G` cleanly separated (`>= 16 px` gap) so BC7 compression never bleeds tint across eye/brow borders.
- **Blue (`B`, `#0000FF`) — Arcane Eye Glow (`EMISSION`):** Active **only** on **`(3,0) Cast / Mystic Focus`** during `cast_spell` (`× 0.52` unlit `face_eye_color`). Keep `B = 0` on all other 7 tiles.

## 4. Hand-Painting Workflow, `Texture2DArray` Format Parity & Hot-Reload

1. Open any of the three style atlases in Photoshop / Procreate / Krita and place `tools/artist_guides/face_atlas_uv2_guide.png` on top as a **locked guide layer** (toggle visibility off before export).
2. Keep every style atlas at **`2048×1024` 8-bit RGBA PNG** and every mask at **`2048×1024` 8-bit RGBA PNG with opaque `alpha = 255`** so Godot imports all 3 layers with identical BPTC/ASTC VRAM compression and mipmaps for `MaterialLibrary.get_face_atlas_array()` / `get_face_mask_array()`.
3. Keep sclera and eye glints in **warm parchment cream** (`#F2ECE0` / `#FAF0DE`, never pure `#FFFFFF`) so faces blend naturally on pale, olive, Deep Brown (`#6b412a`), and Cool Sage (`#9bb4a0`) skin tones.
4. **Save & Re-Import:** Overwrite the `.png` file(s) and run:
   ```bash
   /Applications/Godot.app/Contents/MacOS/Godot --headless --import --path .
   ```
   All 3 style atlases and `face_marks_atlas.png` are tracked in Git LFS (`assets/materials/**/*.png`).
