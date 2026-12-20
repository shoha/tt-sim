// Pure C++ OBB frame fitting, wall stand-off, and mean vertex color for ProcgenMannerFit
// (procgen/gen/manner_fit.gd and procgen/gen/manner.gd). Zero godot_cpp dependency so it compiles
// both inside the GDExtension and in the standalone pure C++17 core library (native/core/).
//
// Float precision contract (matching Godot 4's default real_t = float and GDScript's double floats):
//   - Vec3f / Color4f hold float32 and execute dot, cross, length, normalized in float32
//     with -ffp-contract=off (no FMA contraction).
//   - Scalar accumulators (extents, lo/hi projections, stand-off gaps) run in double, narrowing
//     to float32 only when multiplying a Vec3f, matching GDScript's Vector3 * float operator.
#pragma once

#include <cstdint>

namespace ttmanner {

struct Vec3f {
	float x = 0.0f;
	float y = 0.0f;
	float z = 0.0f;
};

struct Color4f {
	float r = 0.0f;
	float g = 0.0f;
	float b = 0.0f;
	float a = 1.0f;
};

struct Range {
	int32_t from = 0;
	int32_t to = 0;
};

struct WallFace {
	Vec3f origin;
	Vec3f along;
	Vec3f out;
	double length = 0.0;
};

struct FitResult {
	bool valid = false;
	Vec3f origin;
	Vec3f u;
	Vec3f v;
	Vec3f n;
	double u_len = 0.0;
	double v_len = 0.0;
	double thickness = 0.0;
	Vec3f centre;
};

struct StandOffResult {
	bool hit = false;
	int32_t side = -1;
	double proud = 0.0;
	double back = 0.0;
};

constexpr double FLUSH_BELOW = 1e-9;
constexpr double STAND_OFF_REACH_M = 0.4;

/// Fits an oriented bounding frame to `vertices`/`normals` across `ranges` (exact port of
/// ProcgenMannerFit.fit).
FitResult fit_piece(
		const Vec3f *vertices,
		int32_t vertex_count,
		const Vec3f *normals,
		int32_t normal_count,
		const Range *ranges,
		int32_t range_count);

/// Measures how far a fitted piece stands off the nearest layout wall face (exact port of
/// ProcgenMannerFit.stand_off).
StandOffResult stand_off(
		const Vec3f &centre,
		const Vec3f *vertices,
		int32_t vertex_count,
		const Range *ranges,
		int32_t range_count,
		const WallFace *faces,
		int32_t face_count,
		double half_thickness,
		double floor_level,
		double eave_level,
		double reach = STAND_OFF_REACH_M);

/// Mean RGB vertex color snapped to 0.0001 (exact port of ProcgenManner._mean_colour).
Color4f mean_colour(
		const Color4f *colors,
		int32_t color_count,
		const Range *ranges,
		int32_t range_count);

/// Flushes a scalar below FLUSH_BELOW to exact 0.0 (exact port of PlantGeometry.flushed_value).
inline double flush_double(double v) {
	return (v > -FLUSH_BELOW && v < FLUSH_BELOW) ? 0.0 : v;
}

inline float flush_float(float v) {
	return ((double)v > -FLUSH_BELOW && (double)v < FLUSH_BELOW) ? 0.0f : v;
}

inline Vec3f flush_vec3(const Vec3f &v) {
	return { flush_float(v.x), flush_float(v.y), flush_float(v.z) };
}

} // namespace ttmanner
