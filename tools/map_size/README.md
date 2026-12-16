# Map size measurement (reference tooling)

Kept for re-measuring map size limits, not live tooling: nothing in the game or the test suite
uses it. Findings are recorded in `docs/ARCHITECTURE.md`, "Map document (map.ttmap)", the
**Size** bullet (measured 2026-10-09), and in `docs/history/performance_log.md`, "Map size sweep
(2026-10-09)". The 2026-10-09 jobs and `measure.gd` were written for map format 1 to 3, whose
rows were JSON (`scatter.json`, `props.json`); format 4 (2026-11-09, card mapformat) stores them
as the binary `scatter.bin` and `props.bin` (`MapRowsCodec`), which replaced the prototype layout
at the end of this file. The JSON comparison lines in `measure.gd` no longer describe a saved
file. For format 4 numbers use `doc_probe.tscn` (below).

`doc_probe.tscn` (topic mapformat): builds the perfaudit net forest valley (seed 3) at the sizes
given, scatters it headless, and prints `MF|` lines: file bytes (and zstd, what `AssetStreamer`
sends), the large entries, capture / encode / write_snapshot milliseconds and the read time.
`godot --headless --path <project> res://tools/map_size/doc_probe.tscn -- 100:0 100:1 200:1 320:1`
(`<size ft>:<fill>`, fill 1 is full paint). It writes under `user://_mapformat_/`; `-- clean`
deletes those files. Timings count only under the lane and `docs/PERFORMANCE.md`'s procedure.

## What is here

| File | What it does |
|------|--------------|
| `msize_build.json` | Render job: four fresh maps (grassland valley 200 ft and forest valley 200 ft, both seed 3; forest flat 100 ft; bare flat 200 ft), each dumped by `dump.gd`. |
| `msize_full.json` | Render job: the same valley maps (plus grassland flat) painted to full density with `dump.gd`'s `fill` action, then dumped. |
| `msize_sizes_build.json` | Render job, the size sweep: forest Terraces seed 3 (a river with two falls and a plank crossing at every size) at 200, 400 x 200, 250, 300, 350 and 400 ft, each opened with `perf.gd author` (timed), given full ground paint and a full-density forest (`dump.gd` `paint`, `fill`, the regeneration timed by `mark` / `since`), saved as `user://levels/_psize_<W>x<D>` and captured at whole-map zoom. |
| `msize_sizes_play.json` | Render job, the size sweep in play: warm load times (two rounds), then per level the GPU and CPU frame time at Home, at the play camera's zoom-out (20) and at whole-map zoom (`dump.gd` `fit_zoom`), memory, and the authoring frame time at whole-map zoom. Drop in the pinned `override.cfg` first (`docs/PERFORMANCE.md`); the job removes it at startup. |
| `dump.gd` | Render-job `call` probe (actions in its header). `dump` syncs the open authoring document as a save does and writes it to `user://_msize_/<name>.ttmap` through `MapDocumentIO.write`. `fill` paints the first biome at density 255 over every sample and regenerates the scatter; `paint` covers every sample with eight ground surfaces; `mark` / `since` time a span; `fit_zoom` lets the play camera zoom out to the whole map; `save` writes a level, only into a `user://levels/_psize_*` folder. |
| `measure.gd` | Offline, headless. Per-entry raw and in-ZIP sizes, the whole file on disk and zstd-compressed (what `AssetStreamer` sends), and the prototypes: packed binary scatter, fewer-decimals JSON, uint16 row-delta heights, each with round-trip errors. With `-- levels`: one line per `_psize_` level, its size on disk and sent, and the time to send it to four peers in turn at 1 MiB/s. |
| `gen.gd` | Headless, the size sweep's document build: `-- seeds <landform> <first> <last>` lists what each seed's recipe draws at every size (rivers, falls, crossings); `-- time <landform> <seed> <runs>` times `NewMap.from_spec` per size against Flat. |
| `seeds.gd` | Headless: which grassland valley seeds draw a river and a crossing (`NewMap.from_spec`). |
| `cleanup.gd` | Deletes `user://_msize_/`, `user://render_jobs/_msize_/` and the `user://levels/_psize_*` levels, nothing else. |

Sizes over 320 ft and non-square sizes need two patches the 2026-10-09 sweep made and then
reverted: `MapDocument.MAX_SIZE_CELLS` raised from 64 to 80, and a `depth_ft` key in
`NewMap.from_spec` passed on to `MapDocument.create_flat` as the Z cell count. Without them
`create_flat` silently clamps a larger size to 64 cells and ignores the depth (`perf.gd
author` already takes `"size": "400x200"` and passes `depth_ft`).

## Running it

```
godot --path D:/dev/tabletop/tt-sim --windowed --resolution 1920x1080 --script res://tools/render_jobs/run.gd -- res://tools/map_size/msize_build.json
godot --path D:/dev/tabletop/tt-sim --windowed --resolution 1920x1080 --script res://tools/render_jobs/run.gd -- res://tools/map_size/msize_full.json
godot --headless --path D:/dev/tabletop/tt-sim --script res://tools/map_size/measure.gd
godot --path D:/dev/tabletop/tt-sim --windowed --resolution 1920x1080 --position 320,120 --script res://tools/render_jobs/run.gd -- res://tools/map_size/msize_sizes_build.json
godot --path D:/dev/tabletop/tt-sim --windowed --resolution 1920x1080 --position 320,120 --script res://tools/render_jobs/run.gd -- res://tools/map_size/msize_sizes_play.json
godot --headless --path D:/dev/tabletop/tt-sim --script res://tools/map_size/measure.gd -- levels
godot --headless --path D:/dev/tabletop/tt-sim --script res://tools/map_size/cleanup.gd
```

`measure.gd` takes optional user args `-- <lean_max_deg> <lean_bits> p`: the range and bit
depth of the yaw-plus-lean rotation variant, and `p` to run only the prototype maps. Its
output lines start with `MS|`. Headless `--script` runs print autoload "Identifier not
found" compile errors; they are noise, the scripts still run to completion.

## Gotchas that cost time

- `NewMap.from_spec` leaves the scatter empty: rows are generated by `AuthoredScatter`
  once the map is shown. Real documents have to come from the render harness and a
  `dump`.
- A fresh map's starting cover is light (about 3K rows). The 31K to 43K counts in
  `PERFORMANCE.md` are full-density paint; use `fill` to reach them (grassland flat full
  gives exactly 43,433 rows).
- Rows lean up to 64 degrees on slopes, so a yaw-plus-small-lean rotation does not fit;
  the smallest-three quaternion (32 bits) won.
- The y offset is computed against the float heights. If `height.bin` is quantized too,
  encode y against the decoded heights.

## Prototype layout (binary scatter, superseded)

This offline prototype (smallest-three quaternion, uint16 positions) is not the shipped layout:
format 4 chose a lossless integer-column form on a 2^-10 m grid (`utils/map/map_rows_codec.gd`)
because the session and the reload must hold identical rows. Per asset: u8 id length, the id, u32 row count, a mode byte, then column-wise: z as uint16
deltas (rows sorted by z, x), x as uint16 over the extent plus 1 m, y as an int16 mm offset
from the height field (bilinear at the decoded x, z), rotation as a u32 smallest-three
quaternion, scale as one uint16 log2 value (every measured row had uniform scale).
Result: 3.6 to 4x smaller than `scatter.json` after compression, under 1 mm and 0.16 degree
error.
