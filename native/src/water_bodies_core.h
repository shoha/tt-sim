#pragma once

// Pure C++17 water-body tile cutter and sparse RGBA16F water-field tile packer.
// Zero godot-cpp / gdextension includes: compiles standalone into libttcore.a with
// -ffp-contract=off (zero arm64 FMA) and is wrapped for Godot by TTWaterBodiesNative.

#include <cstdint>
#include <limits>
#include <vector>

namespace ttwater {

constexpr int32_t BODY_TILE = 32;
constexpr double LEVEL_STEP_M = 0.05;
constexpr double SLOPE_EPS_M = 0.001;
constexpr double SLOPE_MAX_M = 0.75;
constexpr int32_t NO_KEY = std::numeric_limits<int32_t>::min();

constexpr int32_t PACK_TILE = 64;
constexpr int32_t PACK_PAD = 1;
constexpr int32_t PACK_LAYER = PACK_TILE + 2 * PACK_PAD;

struct Vec3f {
	float x = 0.0f;
	float y = 0.0f;
	float z = 0.0f;
};

// Half-open document cell rectangle [x0, x1) x [z0, z1).
struct CellRect {
	int32_t x0 = 0;
	int32_t z0 = 0;
	int32_t x1 = 0;
	int32_t z1 = 0;

	bool valid() const {
		return x1 > x0 && z1 > z0;
	}
};

struct ZoneStep {
	double level = 0.0;
	CellRect cells;
};

struct ZoneSpec {
	double level = 0.0;
	CellRect cells;
	std::vector<ZoneStep> steps;
};

struct TileCut {
	std::vector<Vec3f> faces;
	std::vector<ZoneSpec> zones;
};

// Fast dry-tile predicate over document samples covering tile (tile_x, tile_z).
// Returns false iff no sample in the tile's cell corners has wl > h (so zero cells can be wet).
bool tile_has_wet_sample(
		const float *h,
		const float *wl,
		int32_t grid_w,
		int32_t grid_h,
		int32_t tile_x,
		int32_t tile_z,
		int32_t tile_size = BODY_TILE);

// Exact C++17 port of TerraWaterBodies.cut() + _zones_of() for one tile.
// Skips dry tiles with zero heap allocations.
TileCut cut_tile(
		const float *h,
		const float *wl,
		int32_t grid_w,
		int32_t grid_h,
		double origin_x,
		double origin_z,
		double step_x,
		double step_z,
		int32_t tile_x,
		int32_t tile_z,
		int32_t tile_size = BODY_TILE);

// IEEE 754 binary32 <-> binary16 conversion (round-to-nearest-even, clamps finite overflow to
// +-65504 and maps NaN to 0 so no NaN/Inf enters GPU textures).
uint16_t float_to_half(float value);
float half_to_float(uint16_t bits);

struct WaterFieldView {
	const float *w = nullptr;
	const float *ew = nullptr;
	const float *depth = nullptr;
	const float *ground = nullptr;
	const float *energy = nullptr;
	const float *shore = nullptr;
	const float *steep = nullptr;
	const float *flow_u = nullptr;
	const float *foot = nullptr;
	int32_t nx = 0;
	int32_t nz = 0;
	float depth_floor = -0.3f;
	float shore_far = 4.0f;
	float no_flow_u = -1.0e6f;
	float no_foot = 1.0e6f;
};

struct WaterTilePack {
	bool active = false;
	float u_base = 0.0f;
	// Packed RGBA16F (4 uint16_t per texel, layer_size * layer_size texels) when active.
	std::vector<uint16_t> a;
	std::vector<uint16_t> b;
};

// Packs one padded (tile_size + 2*pad)^2 tile of WaterField into RGBA16F buffers for fld_a and
// fld_b, centering flow_u around u_base so 512 m rivers stay within sub-4 mm FP16 precision.
// Returns {active = false} with empty vectors when every sample in the padded tile is dry.
WaterTilePack pack_water_tile_rgba16f(
		const WaterFieldView &view,
		int32_t tile_x,
		int32_t tile_z,
		int32_t tile_size = PACK_TILE,
		int32_t pad = PACK_PAD);

// Packs one padded (tile_size + 2*pad)^2 tile of PainterWaterArrival interleaved (rise, start)
// floats into an RGBA16F buffer:
//   r = rise, g = floor(start - base_t), b = (start - base_t) - floor(...), a = 0.0.
// Inactive samples (start <= none_t * 0.5) encode (0.0, -1024.0, 0.0, 0.0).
std::vector<uint16_t> pack_arrival_tile_rgba16f(
		const float *arr_data,
		int32_t nx,
		int32_t nz,
		int32_t tile_x,
		int32_t tile_z,
		double base_t,
		float none_t = -1.0e9f,
		int32_t tile_size = PACK_TILE,
		int32_t pad = PACK_PAD);

} // namespace ttwater
