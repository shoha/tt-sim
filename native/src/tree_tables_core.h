#pragma once

// Pure C++17 engine-agnostic core for PainterTreeRows.tables() and PainterConiferVariants.assign().
// ZERO godot-cpp / gdextension includes: compiles cleanly into standalone libttcore.a with
// -std=c++17 -O2 -ffp-contract=off (zero arm64 FMA instructions) for deterministic cross-platform
// parity with the GDScript fallback.

#include <cstdint>
#include <vector>

namespace tttrees {

constexpr int32_t ROLE_COLS = 9;
constexpr int32_t MAX_NEIGHBORS = 8;
constexpr double GRID_CELL_M = 9.0;
constexpr double CONIFER_NEAR_M = 9.0;

constexpr uint8_t FLAG_BUSH = 1u << 0;
constexpr uint8_t FLAG_CONIFER_VARIANTS = 1u << 1;
constexpr uint8_t FLAG_HAS_FORM = 1u << 2;

struct TablesInput {
	int32_t count = 0;
	int32_t lines = 0;
	int32_t map_w = 17;
	float near_m = 18.0f;
	int32_t species_count = 0;
	int32_t variant_count = 5;

	// Per-tree flat input views (length >= count unless noted):
	// keys: 3 * count (kx, ky, kz)
	const int32_t *keys = nullptr;
	// pos: 3 * count (px, py, pz)
	const float *pos = nullptr;
	// rows: count (row index in [0, lines))
	const int32_t *rows = nullptr;
	// species: count (species index in [0, species_count))
	const int32_t *species = nullptr;
	// flags: count (bitmask of FLAG_*)
	const uint8_t *flags = nullptr;
	// forms: 7 * count (cx, cy, cz, rx, ry, rz, kind); c is world-offset from pos, r already * 0.85
	const float *forms = nullptr;

	// Role lookup table: species_count * variant_count * ROLE_COLS int32 values.
	// Entry for (species_idx, variant_idx, role_col) is at:
	//   ((species_idx * variant_count + variant_idx) * ROLE_COLS + role_col).
	const int32_t *role_table = nullptr;
};

struct TablesOutput {
	// map_w * lines floats (initialized to -1.0f)
	std::vector<float> rows;
	// lines * 8 floats (initialized to 0.0f)
	std::vector<float> occ;
	// Assigned variant per input tree (length count, 0 for non-conifers/bushes)
	std::vector<int32_t> variants;
};

// Matches PainterTreeSpecies.seed_of(Vector3i(kx, ky, kz)) in exact 64-bit signed arithmetic.
inline int32_t seed_of(int32_t kx, int32_t ky, int32_t kz) {
	const int64_t h = (static_cast<int64_t>(kx) * 73856093LL)
			^ (static_cast<int64_t>(ky) * 19349663LL)
			^ (static_cast<int64_t>(kz) * 83492791LL);
	const int64_t ah = h < 0 ? -h : h;
	return static_cast<int32_t>(ah % 1000000007LL);
}

// Computes the row map (role rows + 8 nearest crown neighbors within near_m), conifer needle
// variants, and occluder table. Returns true on valid input; false leaves empty output.
bool build_tables(const TablesInput &in, TablesOutput &out);

} // namespace tttrees
