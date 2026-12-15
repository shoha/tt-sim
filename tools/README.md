# tools/

The top-level entries of `tools/`, one row each. `render_jobs/` has its own README
(`tools/render_jobs/README.md`) and its job catalogue (`tools/render_jobs/JOBS.md`); its contents are
not listed here.

Status: "gate" is run by the gate or CI; "procedure" is a step of a documented procedure (the doc is
named); "one-off" is a diagnostic or a generator run by hand when its subject changes, with no
workflow that calls it. Every `.gd` run with `--script` is `godot --headless --path <project>
--script res://tools/<file>` unless the row says it needs a window. Each `.gd` has a `.gd.uid`
sidecar beside it.

## Scripts and files

| Entry | What it does | How it is run | Status |
|---|---|---|---|
| `bake_painter.gd` | Draws the painted look's generated textures and saves them under `res://painter/baked/` | `--script` | procedure: `docs/systems/painter.md` (after a brush or atlas change) |
| `boot_graph.gd` | Prints the static script graph the game compiles before its first frame and the edges worth cutting | `--script`, options after `--` | procedure: `docs/systems/lazy_loading.md`; `tests/unit/test_boot_graph.gd` reads it |
| `boot_rounds.gd` | Runs the game's boot N times with the boot trace on and prints the median and range of each mark | `--script`; takes the Godot lane | procedure: `docs/PERFORMANCE.md` |
| `camera_trace.gd` | Drives the camera rig through a fixed scripted sequence and writes (or compares) a number-by-number trace of two trees | `--script --fixed-fps 60`, `-- <out.txt>` or `-- --compare A B` | one-off (named as a check in `docs/CONVENTIONS.md`) |
| `compile_library_cli.gd` | Reads a content library folder, validates it and prints its compiled palette as JSON | `--script`, options after `--` | procedure: `AGENTS.md` (library compile for plantgen), `docs/systems/library.md` |
| `contact_sheet.gd` | Tiles PNG captures into one contact sheet | `--script`, `-- <out.png> <cols> <tile_width> <in>...` | procedure: render-job sheet steps (`tools/render_jobs/JOBS.md`) |
| `curate_skies.gd` | Curates the shipped HDRI skies from `skies_manifest.json` into `assets/skies/` and a curation report | `--headless --editor --script ... --quit-after 3` | procedure: `AGENTS.md` (sky curation) |
| `determinism_report.gd` | Cross-platform determinism digests for the structure pipeline; starts `determinism_report_run.gd` | `--script` | gate: `.github/workflows/determinism.yml`; `docs/systems/structures.md` |
| `determinism_report_run.gd` | The implementation of `determinism_report.gd`, loaded once the autoloads exist | loaded by `determinism_report.gd` | gate (part of the above) |
| `driver_slice_qa.gd` | Garment QA for the character kit: pokes, gaps and stretch of every outfit on every family, in poses | `--script` | procedure: `AGENTS.md`, `docs/systems/characters.md` |
| `export_core_structures.gd` | Writes (or with `--check 1` checks) the `structures/` kind of the core library; starts `export_core_structures_run.gd` | `--script`, `-- --out <library dir> [--check 1]` | procedure: `docs/systems/structures.md`, `docs/systems/library.md` |
| `export_core_structures_run.gd` | The implementation of `export_core_structures.gd`, loaded once the autoloads exist | loaded by `export_core_structures.gd` | procedure (part of the above) |
| `core_starters_town.gd`, `core_starters_world.gd` | The starter set of `export_core_structures_run.gd`, as data in index order: the houses and styles, then the courtyards, regional styles, round plans and ruins | loaded by `export_core_structures_run.gd` | procedure (part of the above) |
| `eyelook_sheets.gd` | Builds the pitch-by-yaw contact sheets of the `el_*` eye-view render jobs | `--script`, `-- <out_dir> <job:map>...` | one-off (named in `docs/systems/eye_view.md`) |
| `eyepin_sheets.gd` | Builds a labeled contact sheet from `label|path` items | windowed `--script`, `-- <out.png> <columns> <tile_width> <item>...` | procedure: `tools/render_jobs/JOBS.md` (eye pin jobs) |
| `eyesky_radiance_probe.gd` | Renders three spheres under the old and the painted eye-sky environment to check their lighting is equivalent | windowed `--script` | one-off (named in `docs/systems/eye_view.md`) |
| `garment_preview.gd` | The garment live loop's preview: every family wearing an outfit, rebuilt whenever the watcher publishes a slice | scene-less `--script`, with `character_pipeline/live_watch.py` | procedure: `docs/systems/characters.md` |
| `generate_sfx.py` | Generates, auditions, verifies and installs the sound effect palette | `python tools/generate_sfx.py` | procedure: `docs/SOUND_EFFECTS.md` |
| `gut_shards.gd` | Runs a GUT config's scripts across several Godot processes and prints the totals | `--script`, options after `--` | gate: the pre-push gate (`CLAUDE.md`) and `.github/workflows/build.yml` |
| `install_avatar_kit.gd` | Installs the figurine avatar kit under `res://assets/avatar_kit/` | `--script` | one-off: the retired avatar path (`docs/ASSET_PIPELINE.md` section 10 describes it as history) |
| `library_hashes.gd` | `LibraryHashes`: recomputes a built library's file hashes and byte totals from the files on disk | class, used by `recompute_library_hashes.gd` | procedure (part of the next row) |
| `make_tile_job.gd` | Writes the render job that redraws the thumbnails of named structures of a library | `--script`, options after `--` | procedure: `docs/systems/library.md`, `docs/systems/structures.md` |
| `native_scatter_bench.gd` | Times the native scatter generator against GDScript, task by task | through `native_scatter_run.gd` | one-off (numbers in `docs/PERFORMANCE.md`, `docs/systems/scatter.md`) |
| `native_scatter_run.gd` | Runner that loads `native_scatter_bench.gd` once the tree runs | `--script`, `-- --task=<task>` | one-off (part of the above) |
| `normalize_audio.py` | Normalizes the audio files in `assets/audio/` to one perceived loudness with ffmpeg | `python tools/normalize_audio.py` | procedure: `docs/SOUND_EFFECTS.md` |
| `normalize_icons.py` | Normalizes Tabler SVG icons so Godot can tint them | `python tools/normalize_icons.py SRC DEST NAME...` | procedure: `docs/THEME_GUIDE.md` |
| `perf_budget.gd` | Prints the performance budget table and exits 1 when a counter is over budget | `--script` | gate: the same rows run in `tests/unit/test_perf_budget.gd` |
| `perf_budget_counters.gd` | The deterministic counters the budget holds (bytes sent, surfaces drawn, collision tiles, shader writes) | class, used by `perf_budget.gd` and the test | gate (part of the above) |
| `recompute_library_hashes.gd` | Recomputes `stats.file_sha256`, `surface_bytes` and `thumb_bytes` of a built library's `library.json` | `--script`, `-- --library <folder> [--check 1]` | procedure: `docs/RELEASE_CHECKLIST.md`, `docs/systems/structures.md` |
| `regen_theme.gd` | Regenerates the paper and glass themes under `themes/generated/` from their leaf scripts | `--headless --editor --script ... --quit-after 3` | procedure: `docs/THEME_GUIDE.md` |
| `render_library_thumbnails.gd` | Renders the biome thumbnails of a library with the real game | windowed render job (extends `render_jobs/run.gd`) | procedure: `docs/systems/library.md` |
| `render_map.gd`, `render_map.tscn` | Renders a map GLB through the real map pipeline and saves two screenshots a second apart to show wind | windowed scene run | procedure: `docs/ASSET_PIPELINE.md` (round-trip check) |
| `render_splash.gd` | Renders the boot splash image from the d20 model | windowed `--script` | procedure: `docs/PERFORMANCE.md` (splash) |
| `render_structure_thumbnails.gd` | Renders the tiles of a library's structures with the real game | windowed render job (extends `render_jobs/run.gd`) | procedure: `docs/systems/library.md` |
| `sfx_measure.py`, `sfx_recording.py`, `sfx_render.py`, `sfx_spec.py`, `sfx_synth.py` | The modules of `generate_sfx.py`: measurement, recording, rendering, the specs and the synthesis engine | imported by `generate_sfx.py` | procedure: `docs/SOUND_EFFECTS.md` |
| `skies_manifest.json` | The input list of `curate_skies.gd` | read by `curate_skies.gd` | procedure (part of sky curation) |

## Folders

| Entry | What it does | How it is run | Status |
|---|---|---|---|
| `bench/` | The press bench: how long a press after a river release holds the frame, with the terraforming core off and on | a render job (`bench/noblock_bench.json`); `bench/README.md` | one-off (`docs/systems/terraform.md` "Never blocking") |
| `character_pipeline/` | Blender and Python tools that build, convert and QA the character kit's bases, garments and slices | Python and Blender (`live.py`, `build_slice.py`, ...) | procedure: `docs/systems/characters.md`, `docs/systems/README.md` |
| `fire_sim/` | Bakes the fire's drawing book (`assets/fire/fire_book.res`) from a small 2D fire simulation | `bake_fire_book.py`, `pack_fire_book.gd`; `fire_sim/README.md` | procedure: `docs/systems/fire.md` |
| `fonts/` | Writes `Urbanist-Text.ttf`, Urbanist with the figures 0-9 removed so the fallback font draws the digits | `--script` | one-off generator |
| `gdscript_warnings/` | Loads and recompiles every project script so the analyzer reports its warnings to a debugger (`collect.py`) | `probe.tscn` as a scene, with `collect.py` | procedure: `AGENTS.md` (GDScript warnings) |
| `hooks/` | The version-controlled git pre-commit hook and its installer | `python tools/hooks/install.py` | procedure: `docs/README.md` |
| `map_size/` | Re-measures map size limits (reference tooling for map format 1 to 3) | render jobs and probes; `map_size/README.md` | one-off |
| `mcp/` | The validation bridge's MCP server (Node, TypeScript) and its launcher `run-server.cmd` | registered in `.mcp.json`, started by the harness | procedure: `AGENTS.md` "Validation Bridge (MCP)" |
| `render_jobs/` | The render-job harness: `run.gd`, jobs, probes and the job catalogue | one fixed `godot` command; see its README | procedure: `tools/render_jobs/README.md` |
| `river_testbed/` | Films each river stroke case once per arm and measures the sheets | `pwsh tools/river_testbed/run_suite.ps1 -Worktree <path>`; takes the Godot lane | one-off |
| `roster/` | Builds the built-in Folk and Beasts token packs from their CC0 sources | `--script` builders; `roster/README.md` | procedure: `docs/licenses/builtin_packs/folk.md`, `beasts.md` |
| `tests/` | Python unit tests of the sfx tools | `python -m unittest` from `tools/` | procedure: `docs/SOUND_EFFECTS.md` |
| `texture_ab/` | Compares candidate surface texture formats by what the player sees after `SurfaceBake` | `--script` runs and Python summaries; `texture_ab/README.md` | one-off (`docs/ASSET_PIPELINE.md`) |
| `ui_audit/` | Counts theme bypasses (color literals, theme overrides) for the UI ratchet; `bypass_baseline.gd` rewrites the baseline | `--script`; `tests/unit/test_ui_theme_bypass.gd` reads it | gate (the ratchet test) |
