// Pure engine-agnostic C++17 fire & burning core for tt-sim (V2 overhaul).
// ZERO godot-cpp or gdextension_interface includes — builds standalone into libttcore.a
// with -ffp-contract=off (0 arm64 FMA) and passes ASan + UBSan + libc++ hardening.
#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace ttfire {

// Matches FireField / FireFires / FireClusters GDScript constants exactly.
static constexpr int32_t BLOCK_SAMPLES = 40;
static constexpr double FLAME_SPACING_M = 0.9;
static constexpr double JITTER = 0.45;
static constexpr int32_t EMBER_MIN = 40;
static constexpr int32_t FLAME_MIN = 110;
static constexpr int32_t BLAZE_MIN = 200;
static constexpr int32_t WET_LINE_MIN = 128;
static constexpr double STEEP_NORMAL_Y = 0.719339800339;
static constexpr int32_t STRIDE = 8;
static constexpr float KIND_FLAME = 0.0f;
static constexpr float KIND_SPARK = 1.0f;

static constexpr double FLAME_HEIGHT_MIN = 0.55;
static constexpr double FLAME_HEIGHT_MAX = 1.05;
static constexpr double BLAZE_HEIGHT_M = 1.8;
static constexpr double WIDTH_SHARE_MIN = 0.35;
static constexpr double WIDTH_SHARE_MAX = 0.75;
static constexpr double BLAZE_WIDTH_FROM = 0.55;

static constexpr double CLUMP_CELL_M = 4.2;
static constexpr double CLUMP_WARP_CELL = 6.0;
static constexpr double CLUMP_WARP_AMP = 3.0;
static constexpr double CLUMP_TURN_A_X = 0.847255111013;
static constexpr double CLUMP_TURN_A_Y = 0.531186197921;
static constexpr double CLUMP_TURN_B_X = 0.353019401219;
static constexpr double CLUMP_TURN_B_Y = 0.935616001553;
static constexpr double CLUMP_SCALE_MIN = 0.6;
static constexpr double CLUMP_SCALE_MAX = 1.6;
static constexpr double SCALE_JITTER = 0.25;
static constexpr double FLAME_GAP_MIN = 0.5;
static constexpr double FLAME_GAP_MAX = 0.36;
static constexpr double BLAZE_GAP = 0.2;
static constexpr double PLACE_WARP_CELL = 5.0;
static constexpr double PLACE_WARP_AMP = 2.0;
static constexpr double BIG_SCALE_MIN = 1.62;
static constexpr double BIG_SCALE_MAX = 1.8;
static constexpr double LICK_SCALE_MIN = 0.45;
static constexpr double LICK_SCALE_MAX = 0.7;
static constexpr int32_t SPARK_EVERY = 6;
static constexpr double SPARK_SIZE_M = 0.16;

static constexpr int32_t CENTER_REACH = 3;
static constexpr int32_t COVER_REACH = 3;
static constexpr int32_t WINDOW_MARGIN = CENTER_REACH + COVER_REACH + 1; // 7
static constexpr double HEAT_SCORE = 0.15;
static constexpr double FIRE_HEIGHT_MIN = 1.9;
static constexpr double FIRE_HEIGHT_MAX = 2.9;
static constexpr double BAND_SCALE_MIN = 0.9;
static constexpr double BAND_SCALE_MAX = 1.08;
static constexpr double OWN_SCALE_MIN = 0.92;
static constexpr double OWN_SCALE_MAX = 1.08;
static constexpr double FIRE_WIDTH_MIN = 0.9;
static constexpr double FIRE_WIDTH_MAX = 1.1;
static constexpr double SINGLE_SCALE_MIN = 0.8;
static constexpr double SINGLE_SCALE_MAX = 1.15;
static constexpr double SINGLE_WIDTH_MIN = 0.45;
static constexpr double SINGLE_WIDTH_MAX = 0.7;
static constexpr double SIM_BLAZE_SCALE = 0.6;
static constexpr double SIM_BLAZE_SHARE = 1.05;
static constexpr int32_t SPARK_REACH = 6;
static constexpr int32_t SPARK_FIRE_MIN = 35;

static constexpr double HEAT_STEP_M = 0.5;
static constexpr double HEAT_FULL_M = 4.5;
static constexpr double HEAT_REACH_BASE = 1.0;
static constexpr double HEAT_REACH_WIDTH = 1.0;
static constexpr double POOL_REACH_BASE = 0.4;
static constexpr double POOL_REACH_WIDTH = 0.85;

static constexpr double CLUSTER_CELL_M = 3.5;
static constexpr int32_t CLUSTER_FIELDS = 13;
static constexpr int32_t MAX_STATE_TEXELS = 512;

struct RectI {
	int32_t x = 0;
	int32_t y = 0;
	int32_t w = 0;
	int32_t h = 0;

	bool has_area() const {
		return w > 0 && h > 0;
	}
	int64_t end_x64() const {
		return static_cast<int64_t>(x) + static_cast<int64_t>(w);
	}
	int64_t end_y64() const {
		return static_cast<int64_t>(y) + static_cast<int64_t>(h);
	}
	int32_t end_x() const {
		return x + w;
	}
	int32_t end_y() const {
		return y + h;
	}
};

struct BlockCoord {
	int32_t x = 0;
	int32_t y = 0;
};

struct DocView {
	int32_t samples_x = 0;
	int32_t samples_z = 0;
	double extent_x = 0.0;
	double extent_z = 0.0;
	double step_x = 0.25;
	double step_z = 0.25;
	int64_t map_seed = 0;
	const uint8_t *fire_mask = nullptr;
	size_t fire_mask_len = 0;
	const float *heights = nullptr;
	size_t heights_len = 0;
	const uint8_t *water_dressing = nullptr; // optional RGBA8, len == samples_x * samples_z * 4
	size_t water_dressing_len = 0;
};

struct ClusterRecord {
	int32_t cell_x = 0;
	int32_t cell_z = 0;
	double size = 0.0;
	double blaze = 0.0;
	float at_x = 0.0f;
	float at_y = 0.0f;
	float at_z = 0.0f;
	float top = 0.0f;
	float peak_x = 0.0f;
	float peak_y = 0.0f;
	float peak_z = 0.0f;
	float peak_top = 0.0f;
};

struct ClusterSpots {
	int32_t cell_x = 0;
	int32_t cell_z = 0;
	std::vector<float> xyz; // flat triples (x, y, z)
};

struct ClusterResult {
	std::vector<ClusterRecord> burning; // sorted largest first, ties in row order
	std::vector<ClusterSpots> spots;    // steepest-ascent spot centroids per burning cluster
};

struct SpreadParams {
	int32_t width = 0;
	int32_t height = 0;
	int64_t map_seed = 0;
	int64_t tick_index = 0;
	float dt = 0.25f;
	float wind_x = 0.0f;
	float wind_z = 0.0f;
	float rain_intensity = 0.0f;
};

struct SpreadResult {
	RectI changed_rect;
	int32_t active_cells = 0;
};

/// Exact GDScript MaskBrush.sample_noise parity (32-bit hash in [0, 1)).
double sample_noise(int64_t map_seed, int64_t index);

/// Exact GDScript FireField.plan_seed parity.
float plan_seed(int64_t map_seed, int32_t ix, int32_t iz);

/// Exact GDScript FireField.clump parity.
double clump_at(int64_t map_seed, double px, double pz);

/// Computes the exact conservative sample padding around a diff block that LatticeWindow +
/// PLACE_WARP can read.
int32_t block_pad_samples(double step_x, double step_z);

/// Fast SWAR-accelerated check: true iff any sample inside block (bx, bz) grown by `pad_samples`
/// has `fire_mask >= ember_min`.
bool block_has_fire(
		const uint8_t *fire_mask,
		int32_t samples_x,
		int32_t samples_z,
		int32_t bx,
		int32_t bz,
		int32_t block_size,
		int32_t pad_samples,
		uint8_t ember_min);

/// Sparse active-block scanner: finds all diff blocks intersecting `sample_rect` whose padded
/// footprint contains at least one sample >= `ember_min`, in deterministic row order.
void find_active_blocks(
		const uint8_t *fire_mask,
		int32_t samples_x,
		int32_t samples_z,
		const RectI &sample_rect,
		int32_t block_size,
		int32_t pad_samples,
		uint8_t ember_min,
		std::vector<BlockCoord> &out_blocks);

/// Exact FireFires.plan_block implementation with built-in empty-block early-out.
/// Appends STRIDE floats per planned flame/spark into `out_plan`, sorted by SEED.
void plan_block(const DocView &doc, int32_t bx, int32_t bz, std::vector<float> &out_plan);

/// Splats `plan` flames (skipping sparks) into `heat` and optional `pools` inside `clip`.
void splat_heat(
		float *heat,
		float *pools,
		int32_t grid_w,
		int32_t grid_h,
		double half_x,
		double half_z,
		const float *plan,
		int32_t flame_count,
		const RectI &clip);

/// Incrementally encodes only `dirty` texels of `(heat, pools)` into `out_rg8` (2 bytes/texel).
/// `out_rg8` must already have size `grid_w * grid_h * 2`.
void pack_heat_bytes_rect(
		const float *heat,
		const float *pools,
		int32_t grid_w,
		int32_t grid_h,
		const RectI &dirty,
		double heat_full_m,
		uint8_t *out_rg8);

/// Incrementally packs the compact `<= 512x512` (0.5 MB max) RG8 `fire_state` texture inside
/// `dirty`:
///   R = active fire_intensity (0..255, blending fire_mask + flame foot pools)
///   G = char_progress (0..255: 1..64 dried straw, 65..160 glowing coal crust, 161..220 ash,
///       221..255 blackened char; merges optional `char_mask` when non-null).
/// `out_rg8` must already have size `state_w * state_h * 2`.
void pack_fire_state_rect(
		const uint8_t *fire_mask,
		const uint8_t *char_mask,
		int32_t mask_w,
		int32_t mask_h,
		const float *heat,
		const float *pools,
		int32_t heat_w,
		int32_t heat_h,
		int32_t state_w,
		int32_t state_h,
		double extent_x,
		double extent_z,
		const RectI &dirty,
		double heat_full_m,
		uint8_t *out_rg8);

/// Computes FireClusters (`merge` + `find(false)` + `spots`) in deterministic row order from
/// a flat array of all burning blocks' flames (STRIDE floats per flame, already in block row order).
void compute_clusters(
		const float *flames,
		int32_t flame_count,
		double cell_m,
		ClusterResult &out_result);

/// Deterministic 4 Hz fixed-step cellular spread, fuel burnout, char progression, and
/// rain/water auto-douse step. Modifies `fire`, `char_progress`, and `fuel` in place using
/// double-buffered scratch storage (zero heap allocations when `scratch` is reused).
SpreadResult step_spread(
		const SpreadParams &params,
		uint8_t *fire,
		uint8_t *char_progress,
		uint8_t *fuel,
		const uint8_t *wet_mask,
		std::vector<uint8_t> &scratch);

} // namespace ttfire
