#pragma once

// Pure C++17 Bridson curl-free SDF obstacle-wrapping water flow solver and river flow baker.
// Zero godot-cpp / gdextension includes: compiles standalone into libttcore.a with
// -ffp-contract=off (zero arm64 FMA) and is wrapped for Godot by TTWaterBodiesNative.
//
// Computes:
//   1. Exact 2D Felzenszwalb-Huttenlocher Euclidean distance transform (exact_edt_2d) over
//      bank/obstacle masks plus analytical continuous SDFs for circular & OBB river obstacles
//      (bridge piers, river boulders, structure bases).
//   2. River IDW spline velocity field + separable box-mean smoothing + bank wet fade (matching
//      WaterFlowBaker's convention bit-for-bit when no obstacles are present).
//   3. Bridson (SIGGRAPH 2007) stream-function curl modulation:
//        v = v_0 + (d_z phi, -d_x phi)
//      guaranteeing exact discrete divergence-free flow (div(v - v_0) == 0), upstream stagnation
//      and parting, tangential slip & flank acceleration around smooth piers/boulders, and a
//      divergence-free counter-rotating lee wake dipole behind obstacles.
//   4. Packed RGBA8 flow+obstacle map:
//        R, G = wrapped velocity (vx, -vz) * 0.5 + 0.5
//        B    = upstream obstacle bow-wave & collar proximity (0..255)
//        A    = downstream V-wake & shear mask (0..255)
//      (or RG8 when rgba8 == false for MapDocument.water_flow compatibility).

#include <cstddef>
#include <cstdint>
#include <vector>

namespace ttwater {

constexpr uint8_t FLOW_STILL_BYTE = 128;
constexpr float FLOW_IDW_EPS = 1.0e-3f;
constexpr float FLOW_DEFAULT_SMOOTHING_M = 0.75f;
constexpr float FLOW_DEFAULT_BANK_M = 0.75f;
constexpr int32_t FLOW_DEFAULT_EDGE_INSET = 1;

enum class ObstacleKind : uint8_t {
	Circle = 0,
	Obb = 1,
};

struct FlowObstacle {
	ObstacleKind kind = ObstacleKind::Circle;
	float cx = 0.0f;
	float cz = 0.0f;
	// Circle: rx = radius (m), rz = radius (m). OBB: rx = half_x, rz = half_z.
	float rx = 0.5f;
	float rz = 0.5f;
	// OBB local X axis unit vector (cos(yaw), sin(yaw)); unused for Circle.
	float cos_yaw = 1.0f;
	float sin_yaw = 0.0f;
};

struct RiverCourse {
	// Interleaved [x0, z0, x1, z1, ...] world meters (Chaikin-smoothed course).
	const float *points_xz = nullptr;
	const float *half_widths = nullptr;
	int32_t point_count = 0;
	float speed = 1.0f;
	float bank_m = FLOW_DEFAULT_BANK_M;
	// Optional water surface elevation (m), fed pond id & flush end flags for native doc_levels
	// derivation when doc_levels is omitted (replaces slow GDScript WaterGeometry.levels()).
	float level_m = -1.0e9f;
	uint8_t fed_pond_id = 0;
	bool flush_start = false;
	bool flush_end = false;
};

struct WaterFlowBakeInput {
	int32_t nx = 0;
	int32_t nz = 0;
	float origin_x = 0.0f;
	float origin_z = 0.0f;
	float step_x = 0.25f;
	float step_z = 0.25f;

	// Wet mask source: either precomputed wet[nx * nz] (0 or 1), OR document height/level grids
	// from which wet[nx * nz] is evaluated directly in C++ (matching WaterFlowBaker._wet()).
	// When doc_levels is null and doc_heights is provided, levels are derived natively from
	// `rivers` (level_m, fed_pond_id) + `pond_mask` + `pond_levels[256]`.
	const uint8_t *wet_mask = nullptr;
	const float *doc_heights = nullptr;
	const float *doc_levels = nullptr;
	const uint8_t *doc_sheets = nullptr; // optional cascade/fall sheet flags on doc grid
	const uint8_t *pond_mask = nullptr;  // optional doc_nx * doc_nz pond ids (0 = none)
	const float *pond_levels = nullptr;  // optional 256-entry pond level_m LUT
	int32_t doc_nx = 0;
	int32_t doc_nz = 0;
	float doc_origin_x = 0.0f;
	float doc_origin_z = 0.0f;
	float doc_step_x = 0.25f;
	float doc_step_z = 0.25f;
	float dry_sentinel = -1.0e9f;

	const RiverCourse *rivers = nullptr;
	int32_t river_count = 0;

	const FlowObstacle *obstacles = nullptr;
	int32_t obstacle_count = 0;

	float smoothing_m = FLOW_DEFAULT_SMOOTHING_M;
	int32_t bank_fade_passes = 1;
	int32_t edge_inset = FLOW_DEFAULT_EDGE_INSET;
	bool rgba8 = true;
};

struct WaterFlowWrapInput {
	int32_t nx = 0;
	int32_t nz = 0;
	float origin_x = 0.0f;
	float origin_z = 0.0f;
	float step_x = 0.25f;
	float step_z = 0.25f;

	// Input RG8 flow bytes (nx * nz * 2), encoded as (vx, -vz) * 0.5 + 0.5.
	const uint8_t *rg_flow = nullptr;
	// Optional shore SDF in meters (> 0 wet, <= 0 dry) OR wet mask (nx * nz).
	// When both are null, wet is inferred from |rg - 128| > 0.
	const float *shore_sdf = nullptr;
	const uint8_t *wet_mask = nullptr;

	const FlowObstacle *obstacles = nullptr;
	int32_t obstacle_count = 0;
	int32_t edge_inset = 0;
};

struct WaterFlowOutput {
	int32_t nx = 0;
	int32_t nz = 0;
	// Unclamped float velocity field (m/s normalized 0..1+ scale) after Bridson curl wrap.
	std::vector<float> vx;
	std::vector<float> vz;
	// Continuous obstacle masks in [0, 1].
	std::vector<float> bow;
	std::vector<float> wake;
	// Packed RG8 (nx * nz * 2) or RGBA8 (nx * nz * 4) bytes ready for GPU upload.
	std::vector<uint8_t> pixels;
};

// Exact continuous signed distance to a single circular or OBB obstacle in world XZ meters
// (< 0 inside, 0 on boundary, > 0 outside).
float signed_dist_obstacle(const FlowObstacle &obs, float x, float z);

// Exact O(nx * nz) 2D Euclidean distance transform (Felzenszwalb & Huttenlocher 2012) returning
// distance in world meters to the nearest nonzero cell in `feature`. Returns `max_dist` when
// `feature` has no nonzero cells.
std::vector<float> exact_edt_2d(
		const uint8_t *feature,
		int32_t nx,
		int32_t nz,
		float step_x,
		float step_z,
		float max_dist = 1.0e6f);

// Evaluates bank + static obstacle SDF on the grid: exact 2D EDT of dry bank cells combined with
// exact continuous SDFs of circular/OBB obstacles (negative inside obstacles or dry banks).
std::vector<float> compute_bank_obstacle_sdf(
		const uint8_t *wet_mask,
		int32_t nx,
		int32_t nz,
		float origin_x,
		float origin_z,
		float step_x,
		float step_z,
		const FlowObstacle *obstacles,
		int32_t obstacle_count);

// Applies Bridson curl-free SDF obstacle wrapping in place on (vx, vz), writing bow and wake
// masks (each resized to nx * nz). Guaranteed discrete divergence-free:
//   div_h(v_out - v_in) == 0 everywhere in the interior.
void apply_bridson_obstacle_wrap(
		float *vx,
		float *vz,
		const float *fade,
		int32_t nx,
		int32_t nz,
		float origin_x,
		float origin_z,
		float step_x,
		float step_z,
		const FlowObstacle *obstacles,
		int32_t obstacle_count,
		std::vector<float> &bow_out,
		std::vector<float> &wake_out);

// Full river flow bake + optional Bridson SDF obstacle wrap + RG8/RGBA8 packing.
WaterFlowOutput bake_water_flow(const WaterFlowBakeInput &in);

// Wraps an existing RG8 flow field (e.g. TerraWaterField.flow) around static river obstacles into
// a full RGBA8 flow+bow+wake texture.
WaterFlowOutput wrap_water_flow_rgba8(const WaterFlowWrapInput &in);

// Pure C++17 flow-advected floating debris simulator (64..256 leaves/petals/ice chips) writing
// directly into a flat MultiMesh buffer (16 floats/instance: 12 transform + 4 RGBA color).
// Runs in < 0.01 ms CPU per frame at 256 instances with zero godot-cpp dependencies and zero FMA.
struct DebrisSim {
	static constexpr int32_t BUF_STRIDE = 16;
	static constexpr float BANK_BOUNCE_M = 0.25f;
	static constexpr float FLOAT_LIFT_M = 0.018f;
	static constexpr float FLOW_SPEED_SCALE = 0.72f;
	static constexpr float CALM_DRIFT_M_S = 0.045f;

	int32_t count = 0;
	int32_t nx = 0;
	int32_t nz = 0;
	float origin_x = 0.0f;
	float origin_z = 0.0f;
	float step_x = 0.25f;
	float step_z = 0.25f;
	float dry_sentinel = -5.0e8f;

	int32_t flow_w = 0;
	int32_t flow_h = 0;
	int32_t flow_stride = 2;

	float phase = 0.0f;
	uint32_t rng_state = 0x5731D3B5u;

	std::vector<float> w;
	std::vector<float> ew;
	std::vector<float> shore;
	std::vector<uint8_t> flow_bytes;
	std::vector<float> spawns_xz; // interleaved x, z

	std::vector<float> px;
	std::vector<float> pz;
	std::vector<float> vx;
	std::vector<float> vz;
	std::vector<float> yaw;
	std::vector<float> spin;
	std::vector<float> scale;
	std::vector<float> age;
	std::vector<float> life;
	std::vector<float> buf; // count * BUF_STRIDE

	void sync(
			int32_t target_count,
			int32_t field_nx,
			int32_t field_nz,
			float field_origin_x,
			float field_origin_z,
			float field_step_x,
			float field_step_z,
			const float *field_w,
			const float *field_ew,
			const float *field_shore,
			const uint8_t *in_flow,
			int32_t in_flow_w,
			int32_t in_flow_h,
			int32_t in_flow_stride,
			const float *in_spawns_xz,
			int32_t spawn_count,
			const float *palette_rgba,
			int32_t palette_count,
			bool is_winter);

	void retone(const float *palette_rgba, int32_t palette_count);
	void step(float dt);
	void set_particle(int32_t index, float x, float z, float vx_val, float vz_val);
	void get_particle_xz(int32_t index, float &out_x, float &out_z) const;
};

} // namespace ttwater
