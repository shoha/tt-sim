# The ground clipmap

The composited ground (all layer blending, accents, paths, cobble) is the most expensive part of the
frame on a typical map. `GroundClipmap` (a child of `AuthoredTerrain`) bakes it top down into a
camera-following pyramid of textures and the ground shader reads the bake where it covers a pixel,
keeping the layer blend everywhere else. Cards clipmap1 and clipmap2 (2026-11-09); numbers and the
design history are in `docs/history/performance_log.md` "Ground clipmap".

## Model

- **Levels.** Five fixed-density levels, L0 to L4 at 200, 100, 50, 25 and 12.5 texels per meter. Each is a
  toroidal window of 2048 x 2048 texels (8 x 8 tiles of 256) in two RGBA8 textures: lit albedo with AO
  in alpha, then normal.xz and roughness. 32 MB a level; 160 MB with all five. The four strip viewports
  (3D, with depth and the renderer's buffers; `GroundClipmapStrips`) are half a window long and exist
  only while strips are drawn: made by the first strip due, freed 2 s (`STRIPS_IDLE_S`) after the last.
  Measured at zoom 4 (texture memory against detached, clipmap4): 96 MB at rest on a 100 ft map, 128 MB
  at 200 ft, 160 MB at 320 ft, plus 24 MB while drawing (before clipmap4 the full-length strips held
  48 MB for the map's life: 144, 176 and 208 MB). Making them again costs 2.7 to 4.3 ms of CPU and no
  frame-time step was seen. The coarsest level that spans the map (with a tile to spare) is static;
  finer ones follow the view's focus.
- **Held levels.** From the finest the zoom needs (the screen's texels per meter) up to the top; a level
  stops being held 4 s after the view stops needing it. Zoom needs no rebake. The Ground detail setting
  (`GroundClipmapSetting`: 5, 4, 3 or Off) caps how many are held, dropping the sharpest first.
- **Strips.** A window is written a column or row of tiles at a time, drawn in parts of `PART_TILES`
  (4) tiles. A strip viewport renders the chunk meshes of a part top down with the bake shader
  (`authored_ground_bake*.gdshader`, the ground include with `GROUND_BAKE_OUT`, two passes), and the
  frame after a 2D draw copies the part's tiles into the window with blending off. One part per two
  frames, coarsest level first; a part costs 0.34 to 0.63 ms of GPU (both passes, L0 to L3 on the
  200 ft badlands map; a whole 8-tile strip was 0.56 to 1.04 ms in clipmap1), so no frame draws more
  than about 0.65 ms of bake. `GroundClipmapPlan` is the pure geometry (blocks, next job, parts, blit
  pieces, patch jobs; unit-tested).
- **Sampling.** `clip_fetch` in `shaders/authored_ground.gdshaderinc`: window uv = world xz / extent
  (toroidal, `repeat_enable`), level = floor(log2(footprint x 200)), a crossfade to the next level above
  the 0.7 fraction, a fade at a window's edge, and a coverage share; at 0.5 or more the pixel reads the
  bake, else the layer blend runs.
- **What stays per pixel.** Steep faces (`n.y` under 0.6), a pixel whose level is more than one octave
  finer than any covered one (unbaked, not held, the eye view, a level cap), a footprint under half a
  texel of L0, a footprint past the top level (full zoom-out: the top level fades out, the windows have
  no mips), the skirt, the fire block and the wet line. The look matches the per-pixel path to a mean of
  0.1 to 0.5 levels; the differences are 1-texel shifts of accent rims.

## Edits

`AuthoredTerrain.ground_edited(sample_rect)` is emitted by `update_ground_region`, `queue_heights` (with
the rule fields' reach), `settle_heights` and `refresh_water_dressing`. The clipmap marks the rectangle
(`clip_hole`, a uniform): at once every pixel inside it uses the layer blend, which reads the live ground,
so an edit shows in the next frame. After `EDIT_QUIET_S` (0.25 s) without edits and without height work,
the bake materials are synced to the live ground (uniforms, rebuilt chunk meshes), the touched tiles are
rebaked (`patch_jobs`: the fewer of columns and rows, each covering only the touched tiles along it) and
the hole closes. A restamp of the look's grass masses arrives the same way
(`GroundLookBake.masses_restamped`, the rectangle of the masses whose moments changed, `GroundMassStamps
.changed_rect`). An edit over half the grid, a new ground material, a look rebake (a new set of looked
biomes, a sun change) or a chunk-count change rebakes everything.

What changes the composited ground at runtime, and how each reaches the clipmap (audit, clipmap3):

- Every editor edit, in authoring and in play (the GM's live edits through `LiveEdits`' AuthoringEditor,
  their undo and redo, a peer's `LiveEditReader`, `TerrainEvents`' fire, forest fall and bridge collapse):
  biome, thin, clear and Paint strokes call `update_ground_region` (a rectangle); sculpt and water
  carves call `queue_heights` and `settle_heights`; water calls `refresh_water_dressing` (the whole grid).
  A Paint stroke's end re-plans the tables with an empty rectangle: since clipmap4 that emits nothing
  unless it rebuilt the broad tint whole (`GroundLayerBinding.update_region` returns true; then the whole
  grid), because the stroke's dabs already emitted their samples and a re-plan only appends layers.
- The ground look (`GroundLookBake`): a rebake and a sun change (the Sun pane, the gizmo) bump `bakes`, in
  the signature: a whole rebake. A restamp of the grass masses after the scatter regenerates emits
  `masses_restamped` with the changed masses' rectangle (since clipmap4; it bumped `bakes` before, so every
  regrowth on a looked map ended in a whole rebake).
- A new material (a rebuild, a resize), `look_present` (the looked shaders), the chunk count.
- `replan_ground_layers` (on save, a session past `MAX_LAYERS`) emits the whole grid (it did not before
  clipmap3; authoring only, where the clipmap is off unless forced).
- Not baked, read live every frame: the fire glow (`FireField`), the wet line, sun and shadows, SSAO, fog.

Verified with the real tools (clipmap3, 2026-11-09): biome, Paint, sculpt raise and lower, clear, a
second looked biome and a river, with undo and redo, in authoring with the clipmap forced on, and the
saved map played: after each the settled clipmap matched the per-pixel ground to 0.13-0.30 levels mean
(0.44 with the river), no stale patch. A joining client in a window (`enet_live_edits` with
`--windowed=client`) builds its own clipmap from the host's map and patches each of the host's live
edits and terrain events (sculpt, clear, forest fall, bridge collapse, fire, undo) with no stale patch.
`MapFingerprint` leaves out a SubViewport with its own world, so the clipmap's strip copies of the chunk
meshes do not count against a headless peer.

## Switches

- `GroundClipmap.ON_BY_DEFAULT` (play mode only: a clipmap in a `GameMap` with `authoring_mode` frees
  itself on its first frame, before it binds its shader or makes a window), `--ground-clipmap` and
  `--no-ground-clipmap` on the command line (the first also keeps it in authoring), the Ground detail
  setting (Settings > Graphics, `graphics/ground_detail_levels`). On Apply a cap and Off take effect at
  once (a live clipmap frees itself within 30 frames and the plain shaders return); turning it back on
  takes effect at the next map (checked through the Settings UI on the bridge, clipmap3).
- The first-launch graphics warm-up covers the clip, bake and blit shaders, with chunk samples of the
  clip read (they were excluded while the clipmap was off by default).
- Headless runs never attach one (no renderer).
- `CLIP_NO_ANISO`, `CLIP_NO_BLEND`, `CLIP_ONLY`, `CLIP_NO_FAR`, `CLIP_NO_OCTAVE`: measurement defines.
- Render-job probe `tools/render_jobs/probes/clipmap.gd` (on, off, read, await, view, stats, pan,
  pan_ab, cost, cliff, prepare, edit) and the `clip` knob of `perfaudit_gpu.gd`.

## Painted mode (`set_target` & per-chunk lean/combined selection)

While Painted is active (`PainterSurfaces._sync_clipmap`), the terrain's single `GroundClipmap` is
retargeted onto the Painted ground via `GroundClipmap.set_target(...)` (zero `painter/` imports from
`scenes/terrain/`), eliminating the unused Classic clipmap pyramid underneath and keeping net VRAM at
or below Classic. `painter_ground_bake.gdshader` (`PAINTER_BAKE_OUT`) packs the static world-space
layers (27-tap brush search, 34-tap earth shelves, 27-tap Voronoi facets, zone/path/biome/field/swathe
mixing) into two RGBA8 passes safe on Forward Mobile's 2-bit-alpha `R10G10B10A2` SubViewports (pass 0:
`lit / 1.5`; pass 1: `shd / 1.5` or `pstep * 0.25` under light pools, with a 1-bit scree mask in alpha),
while dynamic shadows, relief, fire, contact occlusion, room ink, light pools, and the O(1) 255-token
shadow grid stay live.

To avoid Metal VGPR register pressure from compiling the live fallback loops into every fragment,
`GroundClipmap` routes each chunk or `GroundGrid` tile independently: flat, validly covered chunks
outside `clip_hole` (`TerrainMeshBuilder.rect_min_normal_y >= LEAN_STEEP_COS`) use the lean shader
(`painter_ground_clip_fast.gdshader`, `PAINTER_CLIP_ONLY`), while steep cliff/gorge chunks, active edit
holes, uncovered chunks, and extreme close/far zoom use the combined shader
(`painter_ground_clip.gdshader`). Toggling Painted <-> Classic reuses the single `GroundClipmap` node
and cooperates with `AuthoredTerrain.set_painted_only` so Classic PBR layers and `GroundLookBake`
never allocate alongside Painted. `GroundClipmapStrips.warm_viewports()` warms both Classic and Painted
bake passes in strip framebuffer format on first launch, and strip/window commits gate on
`RenderingServer.frame_post_draw` so macOS WindowServer pauses never commit undrawn strips.
