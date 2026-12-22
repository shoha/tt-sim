#pragma once

// Pure engine-agnostic C++17 visibility, 3D cross-floor LoS, and fast light-pool rasterizer.
// Zero godot_cpp includes: compiles standalone inside native/core/ (libttcore.a) with plain
// clang++ and is exposed to Godot through thin GDExtension bindings (visibility_native.h/.cpp).

#include <cstdint>
#include <vector>

namespace ttvis {

struct Vec2d {
	double x = 0.0;
	double y = 0.0;
};

struct Vec3d {
	double x = 0.0;
	double y = 0.0;
	double z = 0.0;
};

struct Seg2d {
	Vec2d a;
	Vec2d b;
};

struct WallQuad3d {
	double ax = 0.0;
	double az = 0.0;
	double bx = 0.0;
	double bz = 0.0;
	double y_min = 0.0;
	double y_max = 3.0;
	int32_t id = 0;
};

struct FloorSlab3d {
	double y_slab = 0.0;
	double thickness = 0.2;
	std::vector<Vec2d> outline;
	std::vector<std::vector<Vec2d>> openings;
	int32_t id = 0;
};

enum HitKind : int32_t {
	HIT_NONE = 0,
	HIT_WALL = 1,
	HIT_SLAB = 2,
};

struct LosResult3d {
	bool visible = true;
	double hit_t = 1.0;
	Vec3d hit_point;
	int32_t hit_kind = HIT_NONE;
	int32_t hit_id = -1;
};

struct LightSource2d {
	double x = 0.0;
	double z = 0.0;
	double radius = 5.0;
	float r = 1.0f;
	float g = 0.7f;
	float b = 0.35f;
	float strength = 1.0f;
	float breathe = 0.0f;
	float firm = 0.0f;
	float phase = 0.0f;
	// Optional interior-room clipping: if clip_to_interior is true, light only affects
	// texels where interior_mask > 0 (when a mask is supplied).
	bool clip_to_interior = false;
};

// Maximum light-pool grid texels allowed in one raster call (4096 x 4096 = 16M texels / 64 MiB).
constexpr uint64_t MAX_LIGHT_GRID_TEXELS = 16777216ULL;

// Exact point-in-polygon test (even-odd ray cast in double precision; points on boundary
// within eps count as inside when include_boundary is true).
bool point_in_polygon_2d(const Vec2d &p, const std::vector<Vec2d> &poly,
		bool include_boundary = true, double eps = 1e-7);

// Exact 2D segment-segment intersection in double precision (excluding endpoint touches if strict).
bool segment_intersects_segment_2d(const Vec2d &a, const Vec2d &b, const Vec2d &c, const Vec2d &d,
		double *out_t = nullptr, double *out_u = nullptr, double eps = 1e-9);

// Exact 2D angular-sweep visibility polygon around `origin`, clipped to a 32-gon of radius
// `max_radius`. Performs vertex welding, interior intersection splitting (T-junctions and
// crossings), +X branch-cut splitting, and distinct-angle wedge sweeping in double precision
// so shared corners and grazing rays have strictly zero corner leaks.
// Returns ordered CCW boundary vertices in world XZ.
std::vector<Vec2d> compute_visibility_polygon_2d(
		const Vec2d &origin, double max_radius, const std::vector<Seg2d> &raw_segments);

// Exact 2D line-of-sight query between `origin` and `target` against `segments` (no angular
// binning; zero grazing corner leaks).
bool test_los_2d(const Vec2d &origin, const Vec2d &target, const std::vector<Seg2d> &segments);

// Exact 3D eye-to-target segment test against vertical wall quads (excluding open doors and
// window glass spans) and horizontal floor slabs punched by `slab_openings[]`.
LosResult3d test_los_3d(const Vec3d &eye, const Vec3d &target,
		const std::vector<WallQuad3d> &walls, const std::vector<FloorSlab3d> &slabs);

// Projects visible portions of upper-floor `openings` (at elevation `slab_y`) from `eye` down onto
// `target_y` (e.g. Floor 0), first clipping each opening by the observer's upper-floor visibility
// polygon `upper_vis_poly` (so an observer inside a closed upstairs room sees nothing through the
// atrium), and then intersecting the projected polygons with the lower floor's exact 2D visibility
// polygon from `(eye.x, eye.z)` against `lower_segments`.
std::vector<std::vector<Vec2d>> project_opening_visibility_2d(const Vec3d &eye, double slab_y,
		double target_y, double max_radius, const std::vector<Vec2d> &upper_vis_poly,
		const std::vector<std::vector<Vec2d>> &openings,
		const std::vector<Seg2d> &lower_segments);

// Intersects polygon `subject` against star-shaped `star_poly` centered at `star_origin`,
// returning convex clipped triangle-fan pieces.
std::vector<std::vector<Vec2d>> intersect_poly_with_star_2d(const std::vector<Vec2d> &subject,
		const Vec2d &star_origin, const std::vector<Vec2d> &star_poly);

// Fast pure-C++ RGBA8 light-pool rasterizer for one floor over a dirty texel rectangle
// `[x0, x1) x [z0, z1)`. Each light uses an exact 2D visibility polygon against `segments` and
// closed `outlines` (skipping any closed outline that strictly contains the light so a lamp inside
// a building hall or torch set into a pillar still lights its room, and skipping occluder segments
// within `near_m` of the light), guaranteeing zero grazing corner leaks and sub-millisecond
// door-toggle refreshes.
// Writes directly into `rgba_out` (size = grid_w * grid_h * 4).
// If `interior_mask` is non-empty (size = grid_w * grid_h), lights with `clip_to_interior` are
// gated by `interior_mask[idx] / 255.0`.
void raster_light_pools_rect(int32_t grid_w, int32_t grid_h, double origin_x, double origin_z,
		double texel_m, int32_t x0, int32_t z0, int32_t x1, int32_t z1,
		const std::vector<LightSource2d> &lights, const std::vector<Seg2d> &segments,
		const std::vector<uint8_t> &interior_mask, std::vector<uint8_t> &rgba_out,
		double wall_soft_m = 0.2, double near_m = 0.2,
		const std::vector<std::vector<Vec2d>> &outlines = {});

// OR-rasterizes 2D polygons into a packed 1-bit-per-texel row-major bitset
// (size = (grid_w * grid_h + 7) / 8 bytes) over [origin_x, origin_x + width_m] x
// [origin_z, origin_z + height_m]. Each texel center is tested with the exact even-odd rule
// matching `point_in_polygon_2d(..., include_boundary = false)`. Returns the count of newly
// flipped 0 -> 1 bits.
int64_t raster_polygons_bitset(int32_t grid_w, int32_t grid_h, double origin_x, double origin_z,
		double width_m, double height_m, const std::vector<std::vector<Vec2d>> &polygons,
		std::vector<uint8_t> &bitset_io);

} // namespace ttvis
