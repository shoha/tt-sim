#pragma once

// Pure C++17 deterministic Barnes (2014) Priority-Flood depression-filling and spring/basin
// hydraulic spill-saddle solver.
// Zero godot-cpp / gdextension includes: compiles standalone into libttcore.a with
// -ffp-contract=off (0 arm64 FMA instructions) and is wrapped for Godot by TTWaterBodiesNative.

#include <cstdint>
#include <vector>

namespace ttwater {

constexpr int32_t HYDROLOGY_MAX_AXIS = 8193;
constexpr int64_t HYDROLOGY_MAX_CELLS = 16777216;
constexpr float HYDROLOGY_SAFE_LIMIT = 1.0e6f;
constexpr float HYDROLOGY_MIN_DEPTH_DEFAULT = 0.005f;
constexpr int32_t HYDROLOGY_DEFAULT_MAX_SPILL_STEPS = 4096;

struct HydrologyParams {
	const float *heights = nullptr;
	int32_t nx = 0;
	int32_t nz = 0;
	float origin_x = 0.0f;
	float origin_z = 0.0f;
	float step_x = 0.25f;
	float step_z = 0.25f;
	int32_t seed_x = 0;
	int32_t seed_z = 0;
	// <= 0 means unlimited (flood up to exact natural lowest spill saddle).
	float max_depth_m = 0.0f;
	// <= 0 means unlimited (bounded only by natural basin & grid size).
	int32_t max_area_cells = 0;
	// Minimum water column depth (m) for a sample to be marked flooded.
	float min_depth_m = HYDROLOGY_MIN_DEPTH_DEFAULT;
	// Safety cap on downstream spill polyline vertex count.
	int32_t max_spill_steps = HYDROLOGY_DEFAULT_MAX_SPILL_STEPS;
};

struct HydrologyResult {
	bool valid = false;
	bool has_basin = false;
	bool spills_over = false;
	float seed_ground_y = 0.0f;
	float saddle_y = 0.0f;
	float surface_y = 0.0f;
	int32_t saddle_x = -1;
	int32_t saddle_z = -1;
	int32_t flooded_count = 0;
	// Inclusive flooded cell bounding box ([x0..x1] x [z0..z1]); empty when x1 < x0.
	int32_t bounds_x0 = 0;
	int32_t bounds_z0 = 0;
	int32_t bounds_x1 = -1;
	int32_t bounds_z1 = -1;
	// Row-major nx * nz mask: 1 = flooded (surface_y - h >= min_depth_m), 0 = dry.
	std::vector<uint8_t> flooded_mask;
	// Interleaved map-frame world XZ coordinates [x0, z0, x1, z1, ...] of downstream spill path.
	std::vector<float> spill_path_xz;
	// Ground elevation (m) at each spill path vertex.
	std::vector<float> spill_path_y;
};

// Full-grid Barnes (2014) Improved Priority-Flood deterministic depression fill.
// Non-finite heights (NaN/Inf) are sanitized so strict weak ordering and outputs are always finite.
// Writes exact filled surface elevation per sample into `out_filled` (size nx * nz), optional
// monotone drainage parent index (-1 on map edges) into `out_parent`, and optional monotonic pop
// sequence order into `out_order`.
bool priority_flood_fill(
		const float *heights,
		int32_t nx,
		int32_t nz,
		std::vector<float> &out_filled,
		std::vector<int32_t> *out_parent = nullptr,
		std::vector<uint32_t> *out_order = nullptr);

// Deterministic Priority-Flood spring / basin hydraulic solver from seed (seed_x, seed_z).
// Finds the exact lowest spill saddle of the enclosing depression, fills the basin up to
// min(saddle_y, seed_ground_y + max_depth_m) (respecting optional max_area_cells budget), and
// traces the deterministic downstream steepest-descent spill path polyline when water spills.
HydrologyResult solve_spring_basin(const HydrologyParams &params);

} // namespace ttwater
