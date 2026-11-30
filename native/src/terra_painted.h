// The Painted stages of the derive (card terraform-p3-painted-native, 2026-11-29; from spike
// terraform-s2-cpu round 5, 74cc9c1c; docs/systems/terraform.md "The stage chain"): the inputs the
// Painted ground reads, made by the derive over dirty tiles instead of by GDScript over the bridged
// document. Nothing in the game reads them yet: phase 3's later cards switch the consumers.
//
// They run on the DOCUMENT grid, every second derive sample (document sample (a, b) is derive sample
// (2a, 2b)), and read H2, PI and PW there directly, at stride 2. Each body is a line-for-line port
// of the GDScript pass named beside it, so its bytes equal the game's bit for bit: every sum and
// quotient in double, every stored value rounded to float, expressions grouped as the GDScript
// groups them, Vector maths in float as the engine's (test_terra_painted_native.gd checks each):
//   shade        GroundShadeField: raw (H2) -> blur -> blur (smooth) -> gradient -> convexity, and
//                raw -> steep -> softened, packed as four half floats a sample (its texture's texels);
//   rule fields  TerrainRules.sample_fields (curvature, steepness nearby) over each tile's document
//                block: its sliding sums start at the rect's corner, so a fixed partition is what
//                makes a sample's bits independent of the region (the row snaps the region to tiles);
//   zone         PainterZoneMaps.zone_region and char_region for a map without biomes (the surface
//                weights, the wet dressing's shore), three-tap box blurred, as RGBA8 and R8;
//   skirt        TerrainMeshBuilder.write_skirt_region: per boundary sample and ring the skirt vertex
//                mirror's position and its octahedral normal and tangent (skirt_vertex_mirror()).
#pragma once

#include <cstdint>
#include <vector>

#include "terra_core.h"

namespace terra {

/// The skirt's rings past the inner edge (TerrainMeshBuilder.SKIRT_RINGS).
constexpr int SKIRT_RINGS = 8;

/// The whole-map inputs every Painted texel reads alike (TerraCore.painted_plan): the document grid,
/// the rule fields' constants, the zone map's plan and the skirt's rings. `on` is false until the
/// first set_painted_plan, and the Painted stages do not run before.
struct PaintedPlan {
	bool on = false;
	int w = 0, h = 0; // document samples per axis
	float step_x = 0.25f, step_z = 0.25f; // MapDocument.sample_step(), float as the game's Vector2
	float ext_x = 0.0f, ext_z = 0.0f; // MapDocument.extent_m()
	// TerrainRules.radius_samples, cliff_start_cos, cliff_end_cos.
	int rule_r = 6;
	double start_cos = 0.0, end_cos = 1.0;
	// PainterZoneMaps.plan: the zone map runs only for a map without biomes.
	bool zone = false;
	float base[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
	std::vector<int> channel; // per surface slot, -1 none
	std::vector<float> target;
	std::vector<uint8_t> is_char; // per surface slot, 1 for an ash surface
	bool char_any = false;
	// The skirt: its fall (metres) and each ring's distance past the edge (GDScript's pow).
	double fall = 1.0;
	double ring_d[SKIRT_RINGS + 1] = {};
};

/// Read-only views of the derive arrays the Painted stages read: H2 (one float a derive sample) and
/// the paint planes PI, PW (four bytes a derive sample), `pitch` derive samples a row.
struct PaintedIn {
	const float *H2 = nullptr;
	const uint8_t *PI = nullptr, *PW = nullptr;
	int pitch = 0;
	const uint8_t *WD = nullptr; // the wet stage's dressing, w * h * 4 bytes (document grid)
	float h2(int a, int b) const { return H2[int64_t(2 * b) * pitch + 2 * a]; }
};

// The wet stage (card terraform-p3-shore-and-rock; replaces WaterDressing.refresh on a map with a
// terrain section). Per document sample, RGBA8 in WaterDressing's layout so every reader keeps its
// bytes' meaning: R the bed and G the shore, each the union of the ground table's rows whose class
// carries that "wet" key, over the rules' fields at the sample (so a row added to the table is the
// look's whole extension); B the depth in centimetres; A the wet line, 1 in the water and falling to
// 0 over WET_LINE_M of its distance field (DW), and with the rise over the water's level.
constexpr int WET_BED = 1;
constexpr int WET_SHORE = 2;
constexpr double WET_LINE_M = 0.8;
constexpr double WET_RISE_START_M = 0.12;
constexpr double WET_RISE_END_M = 0.45;
constexpr double WET_DEPTH_SCALE = 100.0;

/// The document rect a derive rect holds: the even derive samples inside it.
inline Rect doc_rect(const Rect &r) {
	return { (r.x0 + 1) >> 1, (r.y0 + 1) >> 1, (r.x1 + 1) >> 1, (r.y1 + 1) >> 1 };
}

/// The derive rect of a document rect's samples.
inline Rect derive_rect(const Rect &d) {
	return d.empty() ? Rect{} : Rect{ 2 * d.x0, 2 * d.y0, 2 * (d.x1 - 1) + 1, 2 * (d.y1 - 1) + 1 };
}

// The bodies, each over a document rect `r` (clipped to the plan's grid); every array is whole-map on
// the document grid, row-major, w samples a row.
void shade_blur_raw(const PaintedPlan &p, const PaintedIn &in, const Rect &r, float *blur1);
void shade_blur(const PaintedPlan &p, const float *src, const Rect &r, float *dst);
/// gx, gz, ny: three floats a sample.
void shade_gradient(const PaintedPlan &p, const float *smooth, const Rect &r, float *grad);
void shade_steep(const PaintedPlan &p, const PaintedIn &in, const Rect &r, float *steep);
/// Four half floats a sample: gradient x, gradient z, convexity, softened steepness.
void shade_pack(const PaintedPlan &p, const float *grad, const float *steep, const Rect &r, uint8_t *texels);
/// curvature, steep: two floats a sample, over `r` as one sample_fields rect.
void rule_fields_block(const PaintedPlan &p, const PaintedIn &in, const Rect &r, float *fields);
/// RGBA8 zone texels and R8 char texels (left as they are when the plan has no ash surface).
void zone_rect(const PaintedPlan &p, const PaintedIn &in, const Rect &r, uint8_t *zone, uint8_t *char_map);

/// The boundary loop (TerrainMeshBuilder.boundary_samples): its length and the loop index of
/// document sample (a, b), -1 off the boundary.
int skirt_count(const PaintedPlan &p);
int skirt_index(const PaintedPlan &p, int a, int b);
/// Rings 0..SKIRT_RINGS of boundary sample (a, b): pos 3 floats and nrm 2 words a ring, ring k at
/// pos[k * stride3], nrm[k * stride2] (the mirror's r * count + i layout).
void skirt_sample(const PaintedPlan &p, const PaintedIn &in, int a, int b, float *pos, int stride3, int32_t *nrm,
		int stride2);

} // namespace terra
