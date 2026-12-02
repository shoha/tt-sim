# Render jobs

A scripted harness that drives the real game (main scene, real window, real frames) through
a list of steps from a JSON job file: open new maps or existing levels in authoring, paint
strokes, place props, move the camera, and capture both the composited window and the raw
3D SubViewport as PNGs, with an `INDEX.md` listing every capture. It exists so judgment
passes on authoring visuals (what a biome looks like out of the box, what a hand-painted
composition looks like at game zoom, how it compares with the Blender reference maps) can be
re-run identically after a change instead of being rebuilt by hand each time. It needs no
validation bridge, no Python and no shell script: one `godot` command runs the job and quits.

This page is the quick reference. [REFERENCE.md](REFERENCE.md) holds the job file format,
every op and probe script, the capture readers and the caveats; [JOBS.md](JOBS.md) is the
catalogue of the jobs in `jobs/`.

## Running a job

One fixed command form, so it is approved once; only the job and the flags change:

```
godot --path D:/dev/tabletop/tt-sim --windowed --resolution 1920x1080 --position 320,120 --script res://tools/render_jobs/run.gd -- <job> [flags]
```

Do not pass `--headless`: captures need real pixels. `run.gd` loads the main scene, waits
about 3 seconds for it to settle, forces the window onto the primary screen at 1920x1080
(REFERENCE.md "Why 1920x1080 is forced") and adds `driver.gd`, which runs the steps. The
run takes as long as its steps (`dressing_smoke` about 15 s, a judgment set several
minutes) and quits by itself when the last step is done or `timeout_s` passes.

Progress lines start with `RJ|`. A PreToolUse hook (`.claude/hooks/godot_output.sh`) shows
an agent only the job line (with the output folder's absolute path), each capture with its
image sizes, flags, saved-level loads, measurements (`gpu`, `record`) and probe results,
errors with their `at:` lines, and the end (`done in`, or `TIMEOUT` / `HANG` after the last
step line). The whole output is kept in `.godot/last_godot_output.txt`; every step is also
in the job's own `log.txt`.

## Flags

Arguments after `--`:

- `<job>`: a path to a JSON job file, or the name of one under `res://tools/render_jobs/jobs/`
  (the `.json` is optional). A card's one-use jobs (before, build, look, sheet, cleanup) live in
  the gitignored `res://tools/render_jobs/local/<topic>/` and run by that path; copy a job into
  `jobs/` (and `JOBS.md`) only when it becomes a repeatable regression check (2026-11-04). The
  topic's closing deletes the folder, so a job its note cites is copied beside the note first.
- `--full`: captures at the window's size (1920x1080), for a final verdict. Without it every
  capture, window and `_sub`, is saved at half size (960x540), about a quarter of the tokens
  to read. A capture step's own `scale` wins over both (perf jobs pin 0.5;
  `avatar_probe.json`'s pixel-diff twins pin 1.0).
- `--saved`: skip every step tagged `"phase": "build"` and, where the first of them was, load
  the job's saved level instead (the `saved` key or op). The level must have been built by a
  run without the flag; a missing one stops the job.
- `--only <names>` (or `--only=<names>`): comma-separated capture names, `*` and `?`
  wildcards allowed (quote them in a shell: `--only "*_2_tier_z8"`). Only the matching
  `capture` steps run; a step tagged `"phase": "look"` with a `for` runs only when a capture
  it serves runs. Untagged steps always run.
- `--out <dir>` (or `--out=<dir>`): overrides the job's `out_dir`.
- `--warm-graphics`: force the first-launch graphics warm-up (`GraphicsWarmup.FORCE_ARG`).
  The editor binary skips it otherwise, so a job run from it never sees the warm-up unless
  it passes this. Start such a job with `wait_title`.
- `--half`: accepted and ignored. It was the half-size flag before half size became the
  default (2026-10-09), so older commands still run.

## Where captures land

- The job's `out_dir`, or `--out` when given. A path that is already absolute (`user://...`,
  `res://...`, `D:/...`) is used as is; a relative one resolves under `user://`
  (`--out render_jobs/verify` writes to `user://render_jobs/verify`). With neither,
  `user://render_jobs/<job file name>/`, for example `user://render_jobs/dressing_smoke/`.
- `user://` is `%APPDATA%/Godot/app_userdata/TTSim/`; the job line prints the absolute folder.
- Each capture writes `<name>.png` (the composited window, including the lo-fi pass) and
  `<name>_sub.png` (the raw 3D SubViewport); with no map open, `<name>.png` alone. Its
  `captured` line logs both image sizes and the camera size, so a wrong size shows.
- `log.txt` gets one line per step and per result; it is appended to, not replaced, so delete
  it between runs into the same folder if you want a clean log. The `index` op writes
  `INDEX.md`.
- The pixel readers (`sample_pixels.gd`, `probes/avatar_diff.gd`) take coordinates in the
  PNG's own pixels: halve coordinates read off a full-size capture (REFERENCE.md "Capture
  readers").

## Build once, look many

A job that builds a map (new map, strokes, carves, bakes) before its captures pays that build
on every run: 60-95 s for one map, 13-17 minutes for the eight-biome judgment sets. Shader
and mesh-constant iteration does not need the rebuild, so a job can split its steps into two
phases (REFERENCE.md "Tagging a job for build and look") and run in look mode:

1. **Build run** (no flags): the job runs as written. Its build steps end with a `water.gd
   save` into a `_<task>_` test level (`_p4c_falls_look`, `_p4c_{biome}`), with `"replace":
   true` so a rebuild overwrites the last one. The saved levels are kept on purpose.
2. **Look runs**: `--saved --only <captures>`. The build steps are skipped, the saved level
   is loaded in their place (`dress` by default, so the look steps find the authoring
   controller they expect), and only the named captures and the look steps serving them run.
   `falls_look` drops from 93 s to 15 s for two captures; the judgment set from about 100 s
   per biome to about 9 s.
3. A carve, plan or terrain change (anything the saved document bakes in) needs a new build
   run; a shader, material or mesh-constant change does not. Full-size captures (`--full`)
   are for the final verdict.
4. `jobs/cleanup_levels.json` (`water.gd cleanup`) deletes every `_p43_` to `_p4d_`, `_p5_`,
   `_p5j_` and `_p6_` test level when the task is done; JOBS.md names each job's own cleanup.

## Repeatable captures and package rounds

A job whose captures are compared run to run (an A/B, a treecube species round) needs the
same pixels from the same inputs. Three ops give that (REFERENCE.md "State and maps"):

- `place_seed` after `wait_ready`: placed props pick the same variants and yaws every run.
- `wind` (`freeze`): plants hold still, so the shader clock no longer shows in the pixels.
- Painted water: `falls.gd clock {scale: 0}` then `water_field.gd clock_set {t}` before the capture
  (and `clock {scale: 1}` after it). The first freezes the engine's `TIME` at whatever the run had
  reached, which differs by milliseconds from run to run; the second sets the water's one clock,
  which the field surface AND the fall mist read (`PainterWater.clock_t`), so the water's pixels
  are the same run after run: three runs of five views, 0 pixels (2026-11-21, card
  painter-water-lap; before it the mist ran on `TIME` and two runs of one job differed by up to 68
  levels in soft pale shapes at the falls). `water_field.gd state {dir, tag}` writes what
  the water's materials and meshes hold (uniforms, textures and vertex arrays as hashes, the
  camera) to `state_<tag>.txt`, to diff two runs when a pixel proof fails; the engine's `TIME` and
  the global shader parameters are not in it, so equal dumps with different pixels point at one of
  those. A new shader that animates on `TIME` is not pinned by any of this: put it on a clock a
  probe can set. To prove a change leaves the water's surface alone when the mist's phase differs
  between two arms, capture both under `falls.gd quality {low: true}` (it drops the mist).
- `settle` in place of `wait` after a camera move, a placement or a toggle: it ends when the
  camera and the scatter are at rest, and snaps the zoom onto its target.
- `view` (`yaw`, `pitch`, `zoom` in one step, through the camera controller's public API) to put
  the view at a known pose; it logs the yaw, pitch and fov the bridge's camera block reports.
  `streetseam_town` and `streetseam_wild` are the still-by-still regression pair for camera
  changes (home, snap turn, tilt to 45, top-down, Home reset, close, far): run each once for a
  baseline, again with `--out render_jobs/<other> --saved`, and compare the PNGs (a baseline taken
  in the building run is not comparable: take it with `--saved` too; two runs of the same code
  differ by up to about 75 levels on a few percent of the pixels). They save the levels
  `_camera_ss_town` and `_camera_ss_wild` (the `_camera_` prefix is one `water.gd` accepts);
  `streetseam_cleanup` removes every `_camera_*` level.

### Comparing runs and worktrees

Measured on card painter-pixel-noise (2026-11-22; evidence and masks in
`D:/dev/tabletop/docs/research/2026-11-22-pixel-noise/`): one job (a summer forest, two painted rivers,
wind frozen, the water's clock pinned, three full-size views) run twice in one worktree and once in a
second worktree of the same commit.

- **The worktree is not an input.** Two worktrees of one commit, each with its own user folder,
  `.godot/` import and absolute path, differ no more than two runs in one worktree: a second-worktree
  run matched a first-worktree run to 0 pixels in two of the three views. No cache, import or path
  needs swapping before an A/B across worktrees.
- **The lo-fi film grain was the big number, and every capture now pins it.** The grain
  (`shaders/lofi_canvas.gdshader`) ran on the engine's `TIME`, which `falls.gd clock {scale: 0}`
  freezes at whatever the run had reached, so the window captures (`<name>.png`) of two runs differed
  on 0.67-1.3 million pixels by 1-3 levels while the raw `_sub` captures did not. Every `capture` now
  sets the grain's own clock (`grain_clock`) to 0 first (`Steady.pin_grain`); the game keeps it
  on `TIME`. After the fix the window captures of the two worktrees were identical wherever the
  `_sub` ones were.
- **What remains: a few hundred isolated pixels per wide view, run to run.** 500-1200 single pixels
  (0.03-0.06 %, up to 185 levels) on the painted birch crowns' fine strokes and along a river's bank
  edge flip between runs; at zoom 12 the close views were usually identical (0 px), once 600-1000 px.
  They do not move when `TIME` moves within one run (two captures 0.7 s of clock apart: 0 px), so
  they come from how a run built the scene, not from a clock. Suspect, not yet tested: the painted
  trees install nearest the camera first (`PainterTrees._grow` sorts by the camera's position at that
  moment) on a per-frame time budget, so the install order, and with it draw order and atlas
  packing, can differ run to run.

To compare two runs, run the same job with `--out` per arm and diff the folders with
`capture_diff.gd`, which prints one line per pair and, with a mask folder, writes masks that show
where the pixels differ:

```
godot --headless --path D:/dev/tabletop/tt-sim --script res://tools/render_jobs/capture_diff.gd -- <folder a> <folder b> <mask folder or -> pix_f2.png pix_f2_sub.png
```

Read the result against that floor: a few hundred scattered single pixels on fine foliage or a
water edge is run noise; a connected region, or thousands of pixels, is a real change. Run one arm
twice when you need the floor of a particular view.

A species round is then: `wait_title`, `library_dev` (a plantgen library folder as the developer override), `new_map`,
`wait_ready` (`settle` 0.5), `no_autosave`, `place_seed`, `wind`, the probes' setup, and for
each view its camera ops, a `settle` and the `capture`. Measured on the alpine bellflower
round (12 full-size captures, 2026-10-20): every raw (`_sub`) capture identical between two
runs, the job 33 s against 72 s with fixed waits; against merge plus import the plant and
bare views are identical and the home views differ on under a thousand pixels, where a
changed asset the import compressed differently drew (the retired `PaletteOverlay`; since
step S10 a library's GLBs are parsed the same way everywhere, so the difference is gone).

## Levels, hangs and the process check

The harness itself never saves a level. The `title` op switches state directly, bypassing the
leave prompt, and `no_autosave` stops the authoring autosave timer. `user://levels/_autosave` is
neither read nor written: reading it is what raised "Recover an unsaved map?" on a job's first
`new_map` or `dress` when the author had left an autosave there, and the job then never opened
a map. So before its first step the driver points the authoring autosave at a slot of its own,
`user://render_jobs/_autosave_slot/`, emptied first, and discards exactly that slot when the job
ends, also a failed one or one stopped at the timeout (a killed run's slot is emptied by the
next run); the folder goes through `SafeDelete`. If the prompt is up all the same, `wait_ready`
names it in the log. Existing level folders are only ever read. Use `no_autosave` after every
`new_map` or `dress` in a job that paints. The only writes under `user://levels/` are the explicit `save`
steps a job carries (`water.gd`, `crossing.gd` and the avatar probes), into `_<task>_` test
folders, and the only deletes are their `cleanup` actions.

A hung run kills itself (`hang_s`, REFERENCE.md "Job file format"): `timeout_s` is checked on
the main thread, which a hang blocks, and on Windows stopping the shell task that launched
Godot (TaskStop, or the Bash tool's own timeout) does not stop Godot. A hung Mobile-renderer
run in September 2026 kept its window and GPU context for 26 minutes after its task was
"stopped", contending with every later run. After every job, check with the PowerShell tool,
in exactly this form (it is allowlisted):

```
Get-Process blender*, godot* -ErrorAction SilentlyContinue
```

and stop your own leftovers with `Stop-Process -Id <id>`. Frame and GPU timings from a job are
indicative only (REFERENCE.md "Caveats").

## Never move the real cursor

A job never calls `warp_mouse` (`Viewport.warp_mouse` or `Input.warp_mouse`): it moves the OS
cursor on the owner's desktop, where they may be working or playing (2026-12-01, ui-play-polish
round 6 moved it once). It did not even work: a window ignores hover until the OS reports the
mouse entering it, so the warped hover hovered nothing. Press a control through its own signal
(`pressed`) or `grab_focus()` plus `ui_accept`; check a tooltip's text in a unit test rather
than in a capture.
