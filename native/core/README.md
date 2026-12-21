# Standalone Pure C++17 Core (`libttcore.a`)

This folder defines the standalone, engine-agnostic C++17 build and unit-test runner for TTSim's
`godot-cpp`-free native core algorithms in `native/src/`:

- **Terrain derive core**: `terra_compose.cpp`, `terra_fields.cpp`, `terra_kinds.cpp`,
  `terra_paths.cpp`, `terra_river_profile.cpp`, `terra_stage_table.cpp`, `terra_water.cpp`,
  `terra_hole_core.h`, and all 11 self-registering kinds under `native/src/kinds/terra_kind_*.cpp`.
- **Rule fields**: `terrain_fields.{h,cpp}` (`FieldsRect`, decoupled from `godot::Rect2i`).
- **Manner OBB fitter**: `manner_fit_core.{h,cpp}` (`fit_piece`, `stand_off`, `mean_colour`, `flush_*`).
- **2D/3D visibility & light pools**: `visibility_core.{h,cpp}` (`compute_visibility_polygon_2d`,
  `test_los_2d`, `test_los_3d`, `project_opening_visibility_2d`, `raster_light_pools_rect`).
- **Third-party noise**: `native/thirdparty/FastNoiseLite.h`.

## Build and Run

```bash
bash native/core/build_and_test.sh
# Optional: keep libttcore.a in a directory of your choice
bash native/core/build_and_test.sh --out-dir /tmp/ttcore-out
```

`build_and_test.sh` enforces zero `godot_cpp` / `gdextension_interface` references across all core
headers and sources, compiles all 21 translation units with
`clang++ -std=c++17 -O2 -ffp-contract=off -Wall -Wextra` (no `godot-cpp` include paths), archives
`libttcore.a`, and links and executes `native/core/test_core.cpp`.
