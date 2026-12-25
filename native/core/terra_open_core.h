// Pure engine-agnostic C++17 core for tt-sim's PERF-3A fast map open & ground zone maps.
// ZERO godot-cpp or gdextension_interface includes — builds standalone into libttcore.a
// with -ffp-contract=off (0 arm64 FMA) and passes ASan + UBSan + libc++ hardening.
//
// Every formula mirrors the GDScript reference line for line (float for Vector2 / packed floats,
// double for GDScript float expressions, std::round for roundi, Godot's exact smoothstep and
// closest-point-to-segment, FastNoiseLite OpenSimplex2S FBM, SurfaceEntries insertion sort)
// so macOS, Linux and Windows produce bit-exact outputs across all NewMap & GroundZoneMaps cases.
#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

#include "terra_stages.h"

namespace ttopen {

struct RectI {
	int32_t x = 0;
	int32_t y = 0;
	int32_t w = 0;
	int32_t h = 0;

	bool has_area() const {
		return w > 0 && h > 0;
	}
	int64_t end_x64() const {
		return int64_t(x) + int64_t(w);
	}
	int64_t end_y64() const {
		return int64_t(y) + int64_t(h);
	}
	int32_t end_x() const {
		return int32_t(end_x64());
	}
	int32_t end_y() const {
		return int32_t(end_y64());
	}
};

struct Vec2f {
	float x = 0.0f;
	float y = 0.0f;
};

struct ClearingSpec {
	float x = 0.0f;
	float z = 0.0f;
	double radius = 0.0;
};

// GroundZoneMaps constants (must match utils/terrain/ground_zone_maps.gd).
static constexpr int32_t ZONE_BLUR = 1;
static constexpr double BIOME_PULL = 1.5;

// NewMap starting cover constants (must match utils/new_map.gd).
static constexpr double COVER_CENTER_DENSITY = 0.14;
static constexpr double COVER_EDGE_DENSITY = 0.6;
static constexpr double COVER_NOISE_AMPLITUDE = 0.32;
static constexpr double COVER_MIN_DENSITY = 0.05;
static constexpr double COVER_GLADE_RADIUS = 0.35;
static constexpr double COVER_EDGE_RADIUS = 0.95;
static constexpr double GLADE_NEAR_FULL_DOT = 0.65;
static constexpr double CLEARING_INNER = 0.55;
static constexpr double CLEARING_OPEN_SHARE = 0.5;
static constexpr double CLEARING_WARP = 0.25;
static constexpr double EDGE_FEATHER_WOBBLE = 0.6;
static constexpr float EDGE_WOBBLE_OFFSET_X = 911.0f;
static constexpr float EDGE_WOBBLE_OFFSET_Z = -517.0f;
static constexpr double WOOD_LEAN_SPAN = 0.6;

// LandformPlacement constants (must match utils/landform/landform_placement.gd).
static constexpr double OPEN_CORE_SHARE = 0.45;
static constexpr double OPEN_WARP = 0.25;
static constexpr int64_t SPARSE_STREAM = 0x5C3E9;
static constexpr double SPARSE_FULL = 0.18;
static constexpr double SPARSE_NONE = 0.45;
static constexpr double SPARSE_NOISE = 0.45;
static constexpr double SPARSE_THRESHOLD = 0.6;
static constexpr double SPARSE_SOFT = 0.12;
static constexpr double EDGE_GREEN_FULL = 0.35;
static constexpr double EDGE_GREEN_NONE = 0.9;

struct ZoneInputs {
	int32_t sx = 0;
	int32_t sz = 0;
	float base[4] = { 0.0f, 0.0f, 0.0f, 0.0f };

	const int32_t *biome_channel = nullptr;
	const float *biome_target = nullptr;
	int32_t biome_count = 0;

	const int32_t *surface_channel = nullptr;
	const float *surface_target = nullptr;
	const uint8_t *surface_char = nullptr;
	int32_t surface_count = 0;
	int32_t surface_char_count = 0;

	const int32_t *biome_targets = nullptr;
	int32_t biome_targets_count = 0;
	int32_t dominant = -1;

	bool has_biomes = false;
	bool has_surfaces = false;
	bool has_wet = false;
	bool local_weights = false;

	const uint8_t *slots = nullptr;
	size_t slots_size = 0;
	const uint8_t *density = nullptr;
	size_t density_size = 0;
	const uint8_t *weights = nullptr;
	size_t weights_size = 0;
	const uint8_t *wet = nullptr;
	size_t wet_size = 0;
};

struct StartingCoverParams {
	int32_t sx = 0;
	int32_t sz = 0;
	float step_x = 0.25f;
	float step_z = 0.25f;
	float half_x = 0.0f;
	float half_z = 0.0f;
	float center_x = 0.0f;
	float center_z = 0.0f;
	int32_t noise_seed = 0;
	float noise_frequency = 1.0f / 12.0f;
	double feather = 0.0;

	// Optional line glade (when glade_line_count >= 2).
	const Vec2f *glade_line = nullptr;
	int32_t glade_line_count = 0;
	double glade_half_width = 0.0;
	double glade_rise = 0.0;
	float glade_near_x = 0.0f;
	float glade_near_z = 0.0f;
	double glade_near_open = 0.0;
	double glade_near_cap = 1.0;
	double glade_near_edge = 1.0;

	// Optional clearings.
	const ClearingSpec *clearings = nullptr;
	int32_t clearing_count = 0;

	// Optional wood thinning.
	bool has_wood = false;
	double wood_density = 1.0;
	float wood_side_x = 0.0f;
	float wood_side_z = 0.0f;
	double wood_lean = 0.0;
};

struct PaintSparseParams {
	int32_t sx = 0;
	int32_t sz = 0;
	float step_x = 0.25f;
	float step_z = 0.25f;
	float half_x = 0.0f;
	float half_z = 0.0f;
	int32_t sparse_seed = 0;
	float sparse_frequency = 1.0f / 14.0f;
	int32_t cover_seed = 0;
	float cover_frequency = 1.0f / 12.0f;
	double feather_width = 0.0;
	int32_t slot = 0;
};

struct PaintOpenParams {
	int32_t sx = 0;
	int32_t sz = 0;
	float step_x = 0.25f;
	float step_z = 0.25f;
	float half_x = 0.0f;
	float half_z = 0.0f;
	int32_t x0 = 0;
	int32_t x1 = 0;
	int32_t z0 = 0;
	int32_t z1 = 0;
	bool is_disc = true;
	float at_x = 0.0f;
	float at_z = 0.0f;
	const Vec2f *line = nullptr;
	int32_t line_count = 0;
	double radius = 0.0;
	int32_t noise_seed = 0;
	float noise_frequency = 1.0f;
	int32_t slot = 0;
};

struct PaintLineParams {
	int32_t sx = 0;
	int32_t sz = 0;
	float step_x = 0.25f;
	float step_z = 0.25f;
	float half_x = 0.0f;
	float half_z = 0.0f;
	float box_pos_x = 0.0f;
	float box_pos_y = 0.0f;
	float box_end_x = 0.0f;
	float box_end_y = 0.0f;
	const Vec2f *points = nullptr;
	int32_t point_count = 0;
	double half_width = 0.0;
	double soft = 0.0;
	int32_t slot = 0;
};

/// GroundZoneMaps.zone_region over `out` (RGBA8: out.w * out.h * 4 bytes).
/// Returns true on success (output written into `out_bytes`, which must be sized >= out.w * out.h * 4).
bool zone_region(const ZoneInputs &in, const RectI &out, uint8_t *out_bytes, bool allow_threads = true);

/// GroundZoneMaps.char_region over `out` (R8: out.w * out.h bytes).
bool char_region(const ZoneInputs &in, const RectI &out, uint8_t *out_bytes, bool allow_threads = true);

/// GroundZoneMaps.biome_region over `out` (RGBA8: out.w * out.h * 4 bytes, alpha 0).
bool biome_region(const ZoneInputs &in, const RectI &out, uint8_t *out_bytes, bool allow_threads = true);

/// Copies a rectangular sub-block `src` from a whole-map byte buffer of `bytes_per_sample` bytes per sample
/// (row-major, `sx` wide). For surface_weights (two 4-byte planes), use slice_surface_weights_rect().
bool slice_grid_rect(const uint8_t *whole, size_t whole_size, int32_t sx, int32_t sz, int32_t bytes_per_sample,
		const RectI &src, uint8_t *out_bytes);

/// Copies a rectangular sub-block `src` from MapDocument.surface_weights (two 4-byte planes: index plane
/// followed by weight plane) into a compact local-grid surface_weights buffer of `src.w * src.h * 8` bytes.
bool slice_surface_weights_rect(
		const uint8_t *whole, size_t whole_size, int32_t sx, int32_t sz, const RectI &src, uint8_t *out_bytes);

/// NewMap.paint_starting_cover: writes `out_slots` and `out_density` (each `sx * sz` bytes).
bool paint_starting_cover(
		const StartingCoverParams &p, uint8_t *out_slots, uint8_t *out_density, bool allow_threads = true);

/// LandformPlacement.paint_sparse: raises `slot` in `surface_weights` (2 * 4 * sx * sz bytes) in place.
bool paint_sparse(const PaintSparseParams &p, const uint8_t *biome_density, size_t density_size,
		uint8_t *surface_weights, size_t weights_size, bool allow_threads = true);

/// LandformPlacement.paint_open: raises `slot` in `surface_weights` in place over [x0, x1) x [z0, z1).
bool paint_open(
		const PaintOpenParams &p, uint8_t *surface_weights, size_t weights_size, bool allow_threads = true);

/// StartingLandform.paint_line: raises `slot` in `surface_weights` in place; returns painted sample count,
/// or -1 on invalid/non-finite inputs.
int64_t paint_line(
		const PaintLineParams &p, uint8_t *surface_weights, size_t weights_size, bool allow_threads = true);

// ============================================================================
// Bit-exact pure C++17 TerraDerive compose, rules & water-level kernels
// ============================================================================

/// Pre-parsed metadata for one flatten dab (KIND_LEVEL, edge == 0).
struct LevelFlattenDab {
	double ax = 0.0, az = 0.0, bx = 0.0, bz = 0.0;
	double rad = 0.0, target = 0.0, sec = 0.0;
	float target_f = 0.0f;
	double sx = 0.0, sz = 0.0, l2 = 0.0;
	double rad2 = 0.0, inv_rad2 = 0.0, k_scale = 0.0;
	double x0 = 0.0, z0 = 0.0, x1 = 0.0, z1 = 0.0;
	bool valid_fast = false;
};

/// Pre-parsed metadata for one tier dab (KIND_LEVEL, edge == 1 or 2).
struct LevelTierDab {
	double ax = 0.0, az = 0.0, bx = 0.0, bz = 0.0;
	double reach_m = 0.0, reach2 = 0.0;
	double sx = 0.0, sz = 0.0, l2 = 0.0;
	double x0 = 0.0, z0 = 0.0, x1 = 0.0, z1 = 0.0;
};

/// One contiguous run inside a KIND_LEVEL primitive (flatten or tier).
struct LevelRun {
	bool is_tier = false;
	bool tier_up = true;
	double tier_target = 0.0;
	double x0 = 1e30, z0 = 1e30, x1 = -1e30, z1 = -1e30;
	size_t start = 0; // index into PreparedLevel::flatten or PreparedLevel::tier
	size_t count = 0;
};

/// Pre-parsed KIND_LEVEL primitive (built once per derive_now() pass, read concurrently across tiles).
struct PreparedLevel {
	std::vector<LevelFlattenDab> flatten;
	std::vector<LevelTierDab> tier;
	std::vector<LevelRun> runs;
};

/// Parses a KIND_LEVEL primitive's float stream once into pre-indexed flatten/tier runs.
void prepare_level(const terra::Prim &p, PreparedLevel &out);

/// Bit-exact KIND_LEVEL compose over rect `r` (identical bits to terra_kind_level.cpp).
void compose_level_rect(
		const PreparedLevel &pl, const terra::Grid &g, const terra::Rect &r, float *H, int pitch, int x0, int y0);

/// Bit-exact KIND_HILL compose over rect `r` (identical bits to terra_kind_hill.cpp).
void compose_hill_rect(
		const terra::Prim &p, const terra::Grid &g, const terra::Rect &r, float *H, int pitch, int x0, int y0);

/// Bit-exact KIND_RIDGE compose over rect `r` (identical bits to terra_kind_ridge.cpp).
void compose_ridge_rect(
		const terra::Prim &p, const terra::Grid &g, const terra::Rect &r, float *H, int pitch, int x0, int y0);

/// Bit-exact Stage 6 rules_rect over rect `r` (identical bits to terra_fields.cpp rules_rect).
void rules_rect_fast(const std::vector<terra::Rule> &rules, const terra::Grid &g, const terra::Rect &r,
		const terra::FieldInputs &in, uint8_t *CT);

/// Extracts document-grid water levels (-inf where dry) and wet mask (0/1) directly from H2/WL.
void derived_water_levels_wet(const terra::Grid &g, const float *H2, const float *WL, int doc_w, int doc_h,
		float *out_levels, uint8_t *out_wet);

} // namespace ttopen
