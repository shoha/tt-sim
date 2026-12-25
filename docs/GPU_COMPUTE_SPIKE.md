# PERF-6 — RenderingDevice GPU Compute Spike for Visual-Only Derived Maps

## Executive Summary & GO / NO-GO Matrix

We prototyped and benchmarked standalone Godot 4.7.2 `#[compute]` GLSL 450 compute shaders (`tools/bench/shaders/spike_*.glsl`) on Apple M1 Max Metal 4.0 (`mobile` and `forward_plus`) across both **Local `RenderingDevice`** (CPU upload + compute + sync + GPU-to-CPU readback) and **Main `RenderingDevice` zero-readback** (`Texture2DRD` bound directly to a live `ShaderMaterial`), comparing directly against our PERF-3A / PERF-3B pure C++17 baselines (`TerraDerive` and `native/core/occlusion_core.cpp`), plus measured CPU baselines for `GroundFormMap` and `LightPoolField`.

> **Hard Determinism Boundary (Never Cross):** Gameplay-authoritative and multiplayer-synced maps (`H2`, `WL`, `WD`, `RIV`, `POND`, `SLOPE`, `COLLISION`, `NewMap` digests) **must stay deterministic CPU C++17** (`-ffp-contract=off`, 0 arm64 FMA) across macOS, Linux, and Windows. Only strictly visual-only derived maps were evaluated here.

| Visual-Only Map | 512 m Grid & Format | Current C++17 / CPU (512 m) | GPU Local RD (round-trip) | GPU Main RD (`Texture2DRD`, zero-readback) | Break-Even vs C++17 | Verdict |
|---|---|---:|---:|---:|---|---|
| **`occ_map`** (`PainterOcclusion`) | `1024x1024` `RGBA16F` (`8 MB`) / `2048x2048` (`32 MB`) | `9.2–9.3 ms` sync (`0.60–0.62 ms` async main) / `30.9–32.7 ms` sync at `2048` (`2.9–4.4 ms` async main, `p95 33–36 ms`) | `1.81–1.82 ms` (`1024`) / `5.38–5.76 ms` (`2048`) | **`0.146–0.147 ms` GPU** (`0.014–0.021 ms` main stall) / **`0.264–0.269 ms` GPU** at `2048` | **`>= 1024x1024` at any mark count** (63x vs sync, 30–44x lower main stall; **115–124x** at `2048x2048`) | **GO (Main RD `Texture2DRD`, scheduled follow-up)** — best paired with upgrading 512 m `occ_map` to `2048x2048` (`0.25 m`) or cutting `collect_ms`; keep C++17 `occlusion_core` for headless/CI |
| **`SHD`** (`GroundShadeField` / `TerraDerive`) | `2049x2049` `RGBA16F` (`32.0 MB` flat / `36.2 MB` tiled `grid_shd`) | **`23.9–26.2 ms`** full (`0.5%` of `derive_full()`); **`0.27–0.68 ms`** dirty sculpt dab | `12.9–13.1 ms` full (`6.0–8.9 ms` dirty w/ 16 MB upload) | **`0.728–0.731 ms`** if `H2` already GPU-resident (`0.011–0.012 ms` dirty); **`4.51–5.02 ms`** if uploading 16 MB `H` | Local RD: `>= 513x513` full only (loses on dirty rects). Main RD: **only if `H2` is already GPU-resident** (`>= 1025x1025`) | **CONDITIONAL NO-GO (DEFER)** — `SHD` is sun-independent and only `0.5%` of 512 m open / `0.43 ms` per sculpt dab; `+32–48 MB` scratch VRAM and `restaged()` CPU dependency outweigh gains today |
| **`form_map`** (`GroundFormMap`) | `128x128` `RGBA16F` (`128 KB`) from `2049x2049` `H` | **`0.005 ms`** main-thread upload (`0.000 ms` COW copy); `25.2 ms` off-thread worker (throttled 150 ms) | N/A — uploading 16 MB `H` alone costs `1.15 ms` | N/A — render-thread upload/coupling costs **230–900x more** than CPU main-thread `0.005 ms` | Never at `<= 512 m` | **HARD NO-GO** — already effectively zero main-thread cost (`0.005 ms`) |
| **`light_pool_tex`** (`LightPoolField` / `TTVisibilityNative`) | `1024x1024` `RGBA8` (`4.0 MB`) | **`0.17–0.42 ms`** dirty `64x64` (`7.5 ms` full @ 6 lights, `28.8 ms` @ 32 lights, `122 ms` @ 128 lights) + `0.20 ms` upload | Readback (`~1.0 ms`) slower than C++17 dirty raster | **Blocked by CPU reader** (`PoolTokenShadows` calls `LightPoolField.sample()` on CPU) + irregular 2D sweep-line visibility wedges | Only if `>= 100` simultaneously moving lights **and** `PoolTokenShadows` is refactored off CPU `sample()` | **HARD NO-GO** — C++17 dirty-rect raster is sub-millisecond and CPU-readable |

### Key Takeaways
1. **Never use Local `RenderingDevice` for production derived maps.** `texture_get_data()` GPU-to-CPU readback costs `1.20–1.35 ms` (`8 MB` `1024x1024`) to `4.47–4.72 ms` (`32 MB` `2049x2049`) plus `submit()+sync()` fence latency (`0.3–6.1 ms`) and then requires re-uploading to a Godot `ImageTexture` (`0.37–2.43 ms`). Only **Main `RenderingDevice` + `Texture2DRD` zero-readback** unlocks real 30–125x GPU speedups and eliminates CPU-side shadow copies.
2. **Godot 4.7 `RenderingDevice.texture_update()` has no sub-rect region API.** Updating a single sculpt brush dab in a `2049x2049` `R32F` height texture naively re-uploads all `16.0 MB` (`1.15–4.5 ms`), making naive GPU dirty-rect updates **10x slower than CPU C++17 (`0.43 ms`)**. Any GPU terrain pass must either read textures already resident on GPU (e.g., `GroundGrid`'s `grid_h2` `Texture2DArray`) or upload sparse patches via a tiny staging SSBO (`rd.buffer_update(offset, size)`) + patch compute kernel.
3. **`SHD` is NOT re-run on sun or atmosphere edits.** Code inspection (`native/src/terra_painted.cpp`, `painter/shaders/painter_ground_body.gdshaderinc`) confirmed `SHD` packs sun-independent geometry derivatives (`gx, gz, convexity, softened_steepness`); the `421 ms` PERF-0 atmosphere-scrub bottleneck is `PainterSurfaces.paint()` walking scene nodes, not `SHD` recomputation.
4. **`occ_map` is the clear standout GPU compute candidate** — pure visual-only (zero CPU readers), tiny `117 KB` marks SSBO upload (zero repacking from `PainterOcclusion.pack_marks_flat()`), `+2.1 MB` net VRAM (`10.16 MB` total while saving `24 MB` of CPU `_data` + `_last_rgbah` RAM!), `0.146 ms` full `1024x1024` bake (**63x** faster than C++17 sync), and `0.264–0.269 ms` at `2048x2048` (**115–124x** faster, eliminating the `33–36 ms` p95 main-thread upload stall of a `32 MB` `ImageTexture`).

---

## Hardware, Engine & Measurement Methodology

- **Machine:** Apple MacBook Pro (`MacBookPro18,4`), Apple M1 Max — 10 CPU cores (8P + 2E), 24-core GPU, 64 GB unified memory (~400 GB/s), macOS `26.7.2`
- **Engine:** Godot `4.7.2-stable (official)` (`/Applications/Godot.app/Contents/MacOS/Godot`), Metal `4.0` backend, tested under both **`mobile`** (Forward Mobile) and **`forward_plus`** (Forward+) at `1920x1080` windowed, vsync disabled (`DisplayServer.VSYNC_DISABLED`, `Engine.max_fps = 0`)
- **CPU Reference:** Freshly built worktree native GDExtension (`python3 tools/native_sync.py --build`, verified all 8 native classes via `tests/unit/test_native_versions.gd`) including PERF-3A (`terra_open_core`) and PERF-3B (`occlusion_core`) pure C++17 (`-ffp-contract=off`)
- **Iterations:** `3` warm-up + `10` measured iterations for CPU and Local RD; `8` warm-up + `20` measured frames for Main RD `1x` live rendering, plus adaptive `K` vs `2K` burst differential timing (`>= 6` frames each after warm-up).

### Metal 4.0 Timing Findings (Important for Future GPU Benchmarks)
1. **Godot 4.7.2 Metal RD timestamps currently return `0`:** Both `RenderingServer.viewport_get_measured_render_time_gpu()` and `RenderingDevice.get_captured_timestamp_gpu_time()` (even with `--gpu-profile`) report `0` on Metal 4.0.
2. **macOS 120 Hz Metal drawable pacing floor (`~8.0–8.5 ms`):** Even with `VSYNC_DISABLED`, a windowed single-quad scene on macOS 26 hits a `~8.0 ms` presentation cadence floor, masking any single compute dispatch under `~8 ms`.
3. **Solution — Adaptive `K` vs `2K` Burst Differential Timing:** On the Main `RenderingDevice` (where calling `rd.submit()`/`rd.sync()` is forbidden), `tools/bench/gpu_derive_spike.gd` doubles the per-frame dispatch burst `K` inside `RenderingServer.call_on_render_thread()` until `wall_median(K) >= 20 ms` (strictly GPU-bound, well above presentation pacing), then measures `wall_median(2K)` and computes `(wall(2K) - wall(K)) / K`. Measured `2K / K` ratios were `1.97–2.01x` across all full-grid modes, confirming true linear GPU execution with zero render-graph culling and cancelling constant frame/swapchain overhead.
4. **Local RD `10x` Amortized Kernel (`k10`):** Local RD also runs 10 back-to-back dispatches inside a single `submit()+sync()` to separate Metal command-buffer submission/fence latency from raw shader execution time.

---

## Prototype Shaders (`tools/bench/shaders/`)

All four shaders are standard Godot 4.7 `#[compute]` `#version 450` GLSL (FP32-only, push constants `<= 48 B`, `r32f` / `rgba16f` storage images, `std430` `vec4`-aligned SSBOs):

1. **`spike_shd_blur.glsl`** (`6,208 B` SPIR-V): Exact separable `[1, 4, 6, 4, 1] / 16` binomial blur (`R32F -> R32F`) matching `terra::blur_rect()` (`native/src/terra_painted.cpp`) and `GroundShadeField._blur()`. A `16x16` workgroup loads a clamped `20x20` tile into `2.88 KB` shared memory, runs horizontal blur into `20x16`, then vertical blur to `16x16` (1 global read + 1 global write per texel, full dirty-rect support).
2. **`spike_shd_pack.glsl`** (`12,560 B` SPIR-V): Fuses `shade_gradient` + `shade_steep` + `shade_pack` into a single pass (`R32F smooth + R32F raw -> RGBA16F SHD`) using `8.2 KB` shared memory (`20x20` inputs -> `18x18` `(gx, gz, ny, steep)` -> `16x16` packed output), matching border one-sided differences and eliminating `64 MB` of intermediate `RGBA32F` VRAM at 512 m.
3. **`spike_occ_bin.glsl`** (`10,612 B` SPIR-V): Per-mark (`64`-thread workgroups) `16x16` texel tile broadphase binner mirroring `ttocc::mark_span()` (`native/core/occlusion_core.cpp`). Reads `PainterOcclusion`'s flat 12-float (`3 x vec4`) mark array directly with zero repacking, atomically appends mark indices to per-tile lists (`MAX_PER_TILE = 128`), and counts overflows in a trailing atomic counter.
4. **`spike_occ_raster.glsl`** (`17,584 B` SPIR-V): Tile-binned `16x16` rasterizer (`6.5 KB` shared memory). Empty tiles clear immediately; non-empty tiles cooperatively sort their mark indices in canonical ascending order using a uniform-barrier shared-memory bitonic sort (preserving exact `foot_x, foot_y` overwrite order), load marks into shared memory, evaluate discs and rounded boxes with a UB-free `safe_smoothstep()`, and write `RGBA16F` directly.

---

## Benchmark 1: `SHD` Shade Pack (`GroundShadeField` / `TerraDerive`)

### Full-Map Scaling Sweep (Median ms)

| Grid (Map Size) | `SHD` Size | CPU C++17 5-Stage (`mob` / `fp`) | CPU + `ImageTexture` Upload (`mob` / `fp`) | Local RD Total Round-Trip (`mob` / `fp`) | Local RD `disp+sync` / `k10` (`mob` / `fp`) | Local RD Readback (`mob` / `fp`) | Main RD Zero-Readback Resident GPU (`mob` / `fp`) | Main RD w/ Full `H` Upload (`mob` / `fp`) | GDScript `GroundShadeField.bake()` |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `257x257` (`64 m`) | `0.50 MB` | `0.63 / 0.67` | `0.70 / 0.74` | `0.64 / 0.89` | `0.38 / 0.51` (`0.06 / 0.10`) | `0.25 / 0.36` | — | — | `117 ms` |
| `513x513` (`128 m`) | `2.01 MB` | `2.45 / 4.26` | `2.74 / 4.57` | `1.61 / 1.66` | `1.01 / 1.04` (`0.20 / 0.20`) | `0.53 / 0.55` | — | — | `433 ms` |
| `1025x1025` (`256 m`) | `8.02 MB` | `6.70 / 8.69` | `8.09 / 9.98` | `3.30 / 3.54` | `1.82 / 1.88` (`0.33 / 0.34`) | `1.20 / 1.35` | **`0.180 / 0.179`** | `1.17 / 1.34` | `1,754 ms` |
| **`2049x2049` (`512 m`)** | **`32.03 MB`** | **`23.85 / 26.24`** | **`26.27 / 28.59`** | **`12.91 / 13.12`** | `7.34 / 7.54` (`1.42 / 1.40`) | `4.50 / 4.47` | **`0.731 / 0.728`** | `5.02 / 4.51` | `6,836 ms` |

- **C++17 `TerraDerive` 5-stage breakdown at `2049x2049` (`mobile`):** `shade_blur` `4.90 ms`, `shade_smooth` `3.45 ms`, `shade_gradient` `4.82 ms`, `shade_steep` `4.60 ms`, `shade_pack` `6.98 ms` (`total = 23.85 ms` med / `24.74 ms` p95).
- **Main RD overhead at `2049x2049`:**
  - `full_resident`: main-thread call **`0.014–0.023 ms`**, render-thread encode **`0.012–0.020 ms`**, GPU compute **`0.728–0.731 ms`** (**32.6–36.0x faster** than C++17!).
  - `full_with_upload` (`16.0 MB` `R32F` `texture_update`): main-thread call `1.14 ms`, render-thread encode `1.14–1.15 ms`, GPU+staging **`4.51–5.02 ms`**.
  - **VRAM footprint at `2049x2049`:** `80.08 MB` calculated (`raw` `16 MB` + `blur1` `16 MB` + `smooth` `16 MB` + `SHD` `32 MB`), **`84.56 MB` measured** `RENDER_VIDEO_MEM_USED` delta (net `+48.4 MB` above existing `36.2 MB` `grid_shd`, or `+32.4 MB` if reading GPU-resident `grid_h2` directly).

### Incremental Dirty-Rect Latency at 512 m (`2049x2049`, Sculpt Brush Dab)

| Dirty Rect (Doc Samples) | CPU C++17 `TerraDerive` (`mob` / `fp`) | Local RD GPU-Resident (`mob` / `fp`) | Local RD w/ 16 MB Full Upload (`mob` / `fp`) | Main RD `Texture2DRD` GPU-Resident (`mob` / `fp`) |
|---|---:|---:|---:|---:|
| `64x64` (`~16 m` dab) | **`0.266 / 0.300 ms`** | `0.270 / 0.261 ms` | `8.71 / 8.93 ms` | — |
| `128x128` (`~32 m` dab) | **`0.433 / 0.434 ms`** | `0.286 / 0.275 ms` | `6.11 / 6.05 ms` | **`0.012 / 0.011 ms`** (`0.015–0.021 ms` main stall) |
| `256x256` (`~64 m` carve) | **`0.655 / 0.677 ms`** | `0.273 / 0.264 ms` | `6.24 / 6.04 ms` | — |

### `SHD` Pixel Parity vs C++17 `TerraDerive`

| Grid | PSNR (dB) | MAE | RMSE | Max Abs Error `[R, G, B, A]` | Exact FP16 Match | `<= 1` FP16 ULP | NaN / Inf |
|---|---:|---:|---:|---|---:|---:|---:|
| `257x257` | `118.47 dB` | `3.62e-7` | `6.51e-6` | `[0.000488, 0.000977, 0.000488, 0.000244]` | `90.45%` | `91.72%` | `0` |
| `513x513` | `122.18 dB` | `3.43e-7` | `4.27e-6` | `[0.000488, 0.000977, 0.000488, 0.000122]` | `70.74%` | `89.04%` | `0` |
| `1025x1025` | `124.23 dB` | `3.24e-7` | `3.34e-6` | `[0.000244, 0.000977, 0.000488, 0.000061]` | `88.22%` | `90.56%` | `0` |
| **`2049x2049`** | **`116.74 dB`** | **`3.50e-6`** | **`8.03e-6`** | **`[0.000244, 0.000488, 0.000488, 0.000061]`** | `66.31%` | `68.93%` | **`0`** |

- All differences come purely from FP32 GPU intermediate accumulation vs FP64 (`double`) CPU accumulation in `native/src/terra_painted.cpp`, concentrated in near-zero flat regions where FP16 spacing is `~1e-7`. Max absolute error across all 16.8 million channels on a 512 m map is **`0.000488`** — visually indistinguishable. Dirty-rect parity matched full-map parity (`maxErr <= 0.000244`).

### `SHD` Decision: **CONDITIONAL NO-GO (DEFER)**
- Despite a **33–36x** raw GPU speedup on Main RD (`23.9–26.2 ms -> 0.73 ms`), `SHD` accounts for only **`0.5%`** of 512 m `TerraDerive.derive_full()` (`4.4–5.1 s`) and **`0.43 ms`** during live sculpt dabs.
- Production adoption would add **`+32–48 MB` VRAM** (on a Play 512 m footprint already at `2.54–2.86 GB` against a 3 GB target), require replacing `GroundGrid`'s tiled `grid_shd` + writing a custom `grid_h2` tile-sampling compute shader (to avoid `16 MB` full uploads), keep a CPU twin for `PainterGroundField.restaged()` waterfall-pour previews and headless CI, and incur `249–272 ms` cold Metal PSO warm-up.
- **Revisit trigger:** Only if `tt-sim` adds `1024 m+` (`4097x4097`) terrain grids (where CPU `SHD` hits `~95 ms`) OR restructures `GroundGrid` into a unified GPU-resident clipmap/heightfield pipeline.

---

## Benchmark 2: `occ_map` Contact Occlusion (`PainterOcclusion` / `occlusion_core`)

### Full-Map & Mark-Density Scaling Sweep (Median ms)

| Case (Grid, Step, Marks) | `occ_map` Size | CPU C++17 Sync (`mob` / `fp`) | CPU Async Main Stall (`mob` / `fp`) | CPU Inc `1`-Mark (`mob` / `fp`) | Local RD Round-Trip (`mob` / `fp`) | Local RD `disp+sync` / `k10` (`mob` / `fp`) | Main RD Zero-Readback Full GPU (`mob` / `fp`) | Main RD `1`-Mark Dirty GPU (`mob` / `fp`) | Main RD Main-Thread Stall |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `1024x1024`, `0.516 m`, `512` marks | `8.0 MB` | `3.86 / 3.74` | `0.61 / 0.60` | `2.60 / 2.54` | `1.72 / 1.48` | `0.40 / 0.31` (`0.20 / 0.15`) | — | — | — |
| **`1024x1024`, `0.516 m`, `2,444` marks** *(512 m baseline)* | **`8.0 MB`** | **`9.28 / 9.18`** (+`0.39 / 0.37` up) | **`0.60 / 0.62`** | **`3.74 / 3.88`** | `1.81 / 1.82` (`1.22` rb) | `0.59 / 0.57` (`0.39 / 0.39`) | **`0.146 / 0.147`** | **`0.078 / 0.108`** | **`0.014–0.021 ms`** |
| `1024x1024`, `0.516 m`, `10,000` marks *(stress)* | `8.0 MB` | `29.82 / 28.96` | `0.63 / 0.65` | `6.54 / 6.38` | `2.08 / 1.96` | `0.75 / 0.67` (`0.48 / 0.47`) | **`0.338 / 0.339`**\* | **`0.099 / 0.091`**\* | `0.034–0.043 ms` |
| **`2048x2048`, `0.258 m`, `2,444` marks** *(full `0.25 m` @ 512 m)* | **`32.0 MB`** | **`30.87 / 32.70`** (+`1.99 / 2.22` up) | **`4.40 / 2.93`** (`p95 35.7 / 33.2`) | **`13.94 / 13.99`** | `5.38 / 5.76` (`4.51 / 4.72` rb) | `1.01 / 1.08` (`0.79 / 0.83`) | **`0.269 / 0.264`** | **`0.111 / 0.085`** | **`0.021–0.032 ms`** |
| `2048x2048`, `0.258 m`, `10,000` marks *(stress)* | `32.0 MB` | `93.68 / 94.54` | `2.76 / 3.03` (`p95 33.9 / 31.5`) | `22.22 / 22.70` | `5.65 / 6.14` | `1.48 / 1.51` (`1.61 / 1.16`) | — | — | — |

*\*`10,000` clustered marks exceeded `MAX_PER_TILE = 128` (`tile_overflow = 3,170` at `1024`, `2,504` at `2048`); see Parity & Tile Capacity below.*

- **Why CPU incremental `1`-mark update still costs `3.74–3.88 ms` (`1024`) / `13.94–13.99 ms` (`2048`):** Even when only `~552` texels change, `occlusion_core.cpp:718` repacks the entire `RGBAF -> RGBAH` buffer (`4.19M` / `16.78M` half-float conversions) before `ImageTexture.update()`. GPU Main RD writes `RGBA16F` natively in hardware and updates a single moved mark in **`0.078–0.111 ms`**.
- **VRAM & RAM Trade-Off:**
  - `1024x1024` (`2,444` marks): **`10.16 MB` measured VRAM** (`8.0 MB` `RGBA16F` output + `2.0 MB` tile index SSBO + `16 KB` counts + `117 KB` marks = **`+2.16 MB` net VRAM** over the existing `8.0 MB` `occ_map`), while eliminating `16.0 MB` `_data` + `8.0 MB` `_last_rgbah` = **`-24.0 MB` CPU RAM**!
  - `2048x2048` (`2,444` marks): **`40.20 MB` measured VRAM** (`+8.20 MB` tile buffers above `32.0 MB` `occ_map`), while eliminating **`-96.0 MB` CPU RAM** and eliminating the `33–36 ms` p95 main-thread `ImageTexture.update()` frame spike!

### `occ_map` Pixel Parity & Tile Overflow Behavior

| Case | Tile Overflow (`MAX=128`) | RG (`POOL/CORE`) PSNR | Full RGBA PSNR | Max Abs Error `[R, G, B, A]` | Exact FP16 Match | `<= 1` FP16 ULP | NaN / Inf |
|---|---:|---:|---:|---|---:|---:|---:|
| `1024_m512` | **`0`** | **`87.30 dB`** | `98.91 dB` | `[0.000488, 0.000488, 0.007812, 0.000977]` | `98.95%` | **`99.998%`** | `0` |
| **`1024_m2444`** | **`0`** | **`81.40 dB`** | `87.72 dB` | **`[0.000488, 0.000488, 0.188232, 0.715820]`** | `96.05%` | **`99.990%`** | **`0`** |
| **`2048_m2444`** | **`0`** | **`81.54 dB`** | `71.03 dB` | **`[0.000488, 0.000488, 7.632812, 0.962891]`** | `96.14%` | **`99.988%`** | **`0`** |
| `1024_m10000` *(dense cluster stress)* | `3,170` | `30.43 dB` | `40.91 dB` | `[1.0, 1.0, 9.627930, 1.248047]` | `90.45%` | `99.736%` | `0` |
| `2048_m10000` *(dense cluster stress)* | `2,504` | `43.38 dB` | `46.83 dB` | `[0.437988, 1.0, 8.820312, 1.214844]` | `90.87%` | `99.927%` | `0` |

Two critical findings for production engineering:
1. **Why `B/A` (`foot_x, foot_y`) shows isolated spikes while `R/G` is exact to 1 FP16 ULP (`0.000488`):** At `<= 2,444` marks (`0` overflow), `99.99%` of all 4.19M values match within 1 FP16 ULP, and **`R` (`POOL`) and `G` (`CORE`) never exceed `0.000488` (1 ULP)**. The remaining `~0.01%` texels sit on exact coverage ties between two overlapping footed boxes where `v > acc.r` evaluates `true` in CPU FP64 and `false` in GPU FP32, choosing the adjacent box's `foot_y`. Visually negligible (and identical if tie-broken with `v >= acc.r - 1e-6` or kept as-is).
2. **Fixed tile cap overflow on extreme `10,000`-mark clusters:** Our synthetic stress corpus concentrated 2,500 marks into 8 tight `28 m` clusters (~312 marks per cluster), exceeding `MAX_PER_TILE = 128` in hot tiles. Production adoption **must** either use a 2-pass prefix-sum dynamic tile list (count -> prefix sum -> scatter, eliminating fixed capacity caps and shrinking tile-index VRAM to `< 0.5 MB`!) or pair a higher cap (`256`) with an overflow fallback to C++17 `occlusion_core`.

### `occ_map` Decision: **GO (Main RD `Texture2DRD`, Targeted Follow-Up)**
- **Why GO:** `63x` faster at `1024x1024` (`0.146 ms`), **`115–124x` faster at `2048x2048` (`0.264 ms`)**, `0.014–0.032 ms` main-thread stall, zero CPU readers, `+2.1 MB` net VRAM (`-24 MB` CPU RAM), and directly unlocks full `0.25 m` stone-scale grounding (`2048x2048`) on 512 m maps without the `33–36 ms` p95 upload hitch!
- **Sequencing note:** On current `1024x1024` maps, PERF-3B's async C++17 `occlusion_core` already keeps main-thread bake+upload stall at `0.60 ms`, while scene collection (`collect_ms` ~`69 ms` on cold rebuilds) is the larger win. Land `occ_map` Main-RD `Texture2DRD` (with prefix-sum dynamic tile binning and C++17 headless/CI fallback) when either upgrading 512 m `occ_map` to `2048x2048` or after cutting `collect_ms`.

---

## Benchmark 3 & 4: `form_map` & `light_pool_tex` CPU Reference Baselines

### `form_map` (`GroundFormMap.form_image()`, Median ms)

| Input Heightfield | Map Extent | Output `form_map` (`RGBA16F`) | Main-Thread `heights.duplicate()` (COW) | Main-Thread `ImageTexture.update()` | Off-Thread Worker `form_image()` (`mob` / `fp`) |
|---|---:|---|---:|---:|---:|
| `513x513` | `128 m` | `32x32` (`8 KB`) | `0.000 ms` | `0.001 ms` | `1.51 / 1.52 ms` |
| `1025x1025` | `256 m` | `64x64` (`32 KB`) | `0.000 ms` | `0.001 ms` | `6.20 / 6.14 ms` |
| **`2049x2049`** | **`512 m`** | **`128x128` (`128 KB`)** | **`0.000 ms`** | **`0.005 ms`** | **`25.15 / 25.16 ms`** *(throttled 150 ms)* |

- **Verdict: HARD NO-GO.** Main-thread cost is already **`0.005 ms`**. Uploading `16 MB` heights to GPU would cost `> 1.15 ms` (**230x worse** on the main/render thread) and require custom GPU Lanczos, parallel least-squares plane detrending, and bicubic shaders for a `128 KB` texture.

### `light_pool_tex` (`TTVisibilityNative.raster_light_pools_outlines()`, `1024x1024` `RGBA8`, `4.0 MB`, Median ms)

| Light Count (32 Wall Segs + 16 Bldg Polygons) | Full `1024x1024` Raster (`mob` / `fp`) | Dirty `64x64` Single-Light Raster (`mob` / `fp`) | `ImageTexture.update()` (`mob` / `fp`) |
|---|---:|---:|---:|
| **`6` lights** *(PERF-0 512 m village baseline)* | `7.49 / 7.45 ms` | **`0.185 / 0.167 ms`** | `0.199 / 0.200 ms` |
| `32` lights | `28.81 / 28.82 ms` | **`0.260 / 0.284 ms`** | `0.198 / 0.199 ms` |
| `128` lights *(heavy stress)* | `122.20 / 121.86 ms` | **`0.401 / 0.424 ms`** | `0.198 / 0.196 ms` |

- **Verdict: HARD NO-GO.** `LightPoolField` already updates dirty rects in **`0.17–0.42 ms`** on C++17, uses branchy 2D angular sweep-line visibility wedges (`native/src/visibility_core.cpp`), and **cannot go zero-readback** because `PoolTokenShadows` (`utils/light/pool_token_shadows.gd:83`) calls `LightPoolField.shared().sample(at).a` on the CPU for every token.

---

## Portability, Warm-Up & Headless CI Strategy

| Concern | Finding & Production Rule |
|---|---|
| **Metal 4.0 vs Vulkan 1.2 portability** | All spike shaders compile to clean SPIR-V and run identically on Metal 4.0 `mobile` and `forward_plus` (`<= 1%` variance). Keep compute shaders strictly FP32 (Apple Metal lacks `shaderFloat64`), push constants `<= 128 B` (ours are `32–48 B`), standard `r32f`/`rgba16f` storage images, explicit `safe_smoothstep()`, and workgroup-uniform `barrier()` inside bitonic sort. |
| **Cold Metal PSO compilation** | First-run Metal pipeline compile measured **`248.6–271.9 ms`** (`SHD` pair) and **`88.5–112.4 ms`** (`occ_map` pair), dropping to **`2.4–4.0 ms`** once cached by macOS. Any shipped compute shader **must** be warmed inside `GraphicsWarmup` on first launch. |
| **Main RD thread safety & teardown** | Always dispatch Main RD compute inside `RenderingServer.call_on_render_thread()`, never call `submit()`/`sync()` on the main `RenderingDevice`, and on teardown unbind the material uniform, clear `Texture2DRD.texture_rd_rid = RID()`, await a frame, then free all RD RIDs on the render thread before exit. |
| **Headless CI & non-RD fallback** | Under `--headless` (and `gl_compatibility`), `RenderingServer.get_rendering_device()` and `create_local_rendering_device()` return `null`. Any production GPU compute owner must keep the C++17 CPU path (`occlusion_core` / `TerraDerive`) as an automatic fallback when `rd == null`, while CI still validates SPIR-V compilation via `load("res://.../*.glsl") as RDShaderFile` (tested in `tests/unit/test_gpu_compute_spike.gd`). |

---

## Reproducing the Spike

```bash
# 1. Build native C++17 library (PERF-3A + PERF-3B reference) & import shaders
python3 tools/native_sync.py --build
/Applications/Godot.app/Contents/MacOS/Godot --headless --import --path .

# 2. Run Metal 4.0 Forward Mobile benchmark
/Applications/Godot.app/Contents/MacOS/Godot --path . --windowed --resolution 1920x1080 \
  --rendering-method mobile --script res://tools/bench/gpu_derive_spike.gd -- \
  --out=/tmp/perf6_mobile.json

# 3. Run Metal 4.0 Forward+ benchmark
/Applications/Godot.app/Contents/MacOS/Godot --path . --windowed --resolution 1920x1080 \
  --rendering-method forward_plus --script res://tools/bench/gpu_derive_spike.gd -- \
  --out=/tmp/perf6_forward_plus.json

# 4. Run headless-safe & windowed GPU parity unit tests
/Applications/Godot.app/Contents/MacOS/Godot --headless --path . \
  --script res://addons/gut/gut_cmdln.gd -- -gconfig=tests/.gutconfig.json -gselect=test_gpu_compute_spike
```
