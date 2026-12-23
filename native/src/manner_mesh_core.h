// Pure C++17 core geometry pipeline for PainterMannerMesh (painter/buildings/manner_mesh.gd):
// piece-frame UV projection (planar, cylindrical, conical, profile), wash-edge SDF, per-vertex
// cavity mask, cylindrical/conical seam unwrapping, wall T-junction detection and closure,
// adaptive triangle subdivision (_cut), thatch eave fringe teeth, beam/frame brush & door lean &
// chimney scaling (_hand), building wander & mason's hand displacement (wander_at / hand_at),
// trim sinking, LOD1 un-subdivided mesh extraction, shadow inset, and collider subdivision +
// displacement.
//
// Zero godot_cpp / gdextension_interface includes so it compiles cleanly into standalone
// libttcore.a (native/core/build_and_test.sh) with -ffp-contract=off (zero arm64 FMA).
//
// Precision contract (matching Godot 4 real_t = float and GDScript's float = double):
//   - Vec2f / Vec3f / Color4f hold float32 and execute vector ops in float32.
//   - Scalar intermediates (wander weights, smoothstep, wash SDF, cavity, brush, sag) run in
//     double and narrow to float32 when written into a vector or packed float32 array.
#pragma once

#include <cstdint>
#include <vector>

#include "manner_fit_core.h"

namespace ttmanner {

struct Vec2f {
	float x = 0.0f;
	float y = 0.0f;
};

struct HoleRect {
	float u0 = 0.0f;
	float u1 = 0.0f;
	float v0 = 0.0f;
	float v1 = 0.0f;
};

struct EdgeSeg {
	Vec3f a;
	Vec3f b;
};

constexpr int32_t CODE_NONE = 0;
constexpr int32_t CODE_WALL = 1;
constexpr int32_t CODE_ROOF = 2;
constexpr int32_t CODE_GABLE = 3;
constexpr int32_t CODE_BOX = 4;
constexpr int32_t CODE_LEAF = 5;
constexpr int32_t CODE_RIDGE = 6;
constexpr int32_t CODE_FRINGE = 7;
constexpr int32_t CODE_FLAT = 8;

constexpr int32_t FRAME_PLANAR = 0;
constexpr int32_t FRAME_CYLINDRICAL = 1;
constexpr int32_t FRAME_CONICAL = 2;
constexpr int32_t FRAME_PROFILE = 3;

constexpr int32_t FLOATS_PER_PIECE = 8;

constexpr double MIN_PROUD_M = 0.03;
constexpr double SEG_M = 1.0;
constexpr double TOOTH_M = 0.2;
constexpr double TOOTH_LEN_M = 0.22;
constexpr double BEAM_SEG_M = 1.6;
constexpr double BEAM_WIDEN_M = 0.016;
constexpr double BEAM_WANDER_M = 0.04;
constexpr double BEAM_BOW_M = 0.09;
constexpr double FRAME_BRUSH = 0.6;
constexpr double CHIMNEY_SCALE = 1.35;
constexpr double CHIMNEY_VARY = 0.4;
constexpr double DOOR_LEAN = 0.045;
constexpr double COLLIDER_CUT_ABOVE = 0.6;
constexpr double T_EDGE_M = 0.5;
constexpr double WALL_SEG_M = 1.1;
constexpr double HAND_EAVE_SAG_M = 0.09;
constexpr double HAND_SAG_M = 0.15;
constexpr double HAND_BULGE_M = 0.06;
constexpr double HAND_LEAN_M = 0.12;
constexpr double HAND_TRIM_SINK_M = 0.08;
constexpr double TRIM_SINK_BAND_M = 1.0;
constexpr double SHADOW_INSET_M = 0.04;

/// Flattened manner record for one piece referenced by a surface's tag table.
struct RecordSpec {
	int32_t code = CODE_NONE;
	float code_f = 0.0f; // code_and_accent().x = code + course_m
	float accent_f = 0.5f; // code_and_accent().y = accent * 0.999 + taper16
	int32_t frame_kind = FRAME_PLANAR;
	double u_len = 0.0;
	double v_len = 0.0;
	Vec3f origin;
	Vec3f u;
	Vec3f v;
	Vec3f n;
	uint8_t has_n = 1;
	Vec3f down;
	Vec3f axis_centre;
	double angle0 = 0.0;
	Vec3f base;
	Vec3f apex;
	Vec3f profile_across;
	int32_t profile_offset = 0;
	int32_t profile_count = 0;
	int32_t hole_offset = 0;
	int32_t hole_count = 0;
	int32_t floor_num = 0;
	uint8_t is_wall_or_gable = 0;
	uint8_t is_beam = 0;
	uint8_t is_frame_kind = 0;
	uint8_t is_chimney = 0;
	uint8_t is_thatch_roof = 0;
	double fringe_len = 0.22;
	int32_t eave_offset = 0;
	int32_t eave_count = 0;
	uint64_t fringe_seed = 0;
	Vec3f stand_off_lift;
};

/// Field and build switches matching PainterMannerMesh.build() / collider() opts.
struct FieldOpts {
	double amp = 0.0;
	Vec3f phase;
	double foot = 0.0;
	double eave = 0.0;
	bool has_eave = false;
	double hand = 0.0;
	Vec3f center;
	Vec3f axis{ 1.0f, 0.0f, 0.0f };
	Vec2f half{ 1.0f, 1.0f };
	double top = 0.0;
	bool has_top = false;
	Vec3f door_dir;
	bool cut = true;
	bool fringe = true;
};

/// Complete input bundle for build_manner_mesh().
struct MeshBuildInput {
	const Vec3f *vertices = nullptr;
	int32_t vertex_count = 0;
	const Vec3f *normals = nullptr;
	int32_t normal_count = 0;
	const Color4f *colors = nullptr;
	int32_t color_count = 0;
	const Vec2f *uvs = nullptr;
	int32_t uv_count = 0;
	const float *ledges = nullptr;
	int32_t ledge_count = 0;
	const int32_t *indices = nullptr;
	int32_t index_count = 0;
	/// Per-vertex index into `records` (-1 for unrecorded vertices).
	const int32_t *vert_record = nullptr;
	int32_t vert_record_count = 0;
	const RecordSpec *records = nullptr;
	int32_t record_count = 0;
	const Vec3f *profile_pts = nullptr;
	int32_t profile_pt_count = 0;
	const HoleRect *holes = nullptr;
	int32_t hole_count = 0;
	const EdgeSeg *eave_edges = nullptr;
	int32_t eave_edge_count = 0;
	FieldOpts opts;
};

/// Output arrays of build_manner_mesh(): LOD0 draw, LOD1 un-subdivided draw (when subdivision
/// expanded the mesh), shadow vertices, packed piece_tex floats, and triangle counts.
struct MeshBuildOutput {
	std::vector<Vec3f> draw_pos;
	std::vector<Vec3f> draw_nor;
	std::vector<Color4f> draw_col;
	std::vector<Vec2f> draw_uv;
	std::vector<Vec2f> draw_uv2;
	std::vector<float> draw_cus; // 4 floats per vertex
	std::vector<float> draw_ledge; // 1 float per vertex
	std::vector<int32_t> draw_index;

	bool has_lod = false;
	std::vector<Vec3f> lod_pos;
	std::vector<Vec3f> lod_nor;
	std::vector<Color4f> lod_col;
	std::vector<Vec2f> lod_uv;
	std::vector<Vec2f> lod_uv2;
	std::vector<float> lod_cus;
	std::vector<float> lod_ledge;
	std::vector<int32_t> lod_index;

	std::vector<Vec3f> shadow_pos;
	std::vector<float> pieces;

	int32_t tri_src = 0;
	int32_t tri_draw = 0;
	int32_t tri_shadow = 0;
	int32_t tri_lod = 0;
};

/// Smooth building wander displacement (exact port of PainterMannerMesh.wander).
Vec3f wander(const Vec3f &p, double amp, const Vec3f &phase, double foot, double eave);

/// Mason's hand displacement for stone-walled buildings (exact port of PainterMannerMesh.hand_at).
Vec3f hand_at(const Vec3f &p, const FieldOpts &opts);

/// Combined wander + optional mason's hand displacement (PainterMannerMesh.wander_at).
Vec3f wander_at(const Vec3f &p, const FieldOpts &opts);

/// Beam brush widening at map point `p` (PainterMannerMesh.brush_at).
double brush_at(const Vec3f &p, const Vec3f &phase);

/// Door leaf lean at map point `p` (PainterMannerMesh.door_lean).
Vec3f door_lean(const Vec3f &p, const Vec3f &n, double foot, const Vec3f &phase);

/// Piece-local (u, v) meters for vertex `p` on record `r` (PainterMannerMesh.frame_uv).
Vec2f frame_uv(const Vec3f &p, const RecordSpec &r, const Vec3f *profile_pts, int32_t profile_pt_count);

/// Distance in meters to the nearest wash boundary (PainterMannerMesh.wash_edge_sd).
double wash_edge_sd(const Vec2f &fuv, const RecordSpec &r, const HoleRect *holes, int32_t hole_count);

/// Concave cavity pooling weight 0..1 (PainterMannerMesh.vertex_cavity).
double vertex_cavity(const Vec3f &n, const Vec2f &fuv, double wash_sd, const RecordSpec &r);

/// Full manner draw + LOD1 + shadow mesh pipeline (exact port of PainterMannerMesh.build).
bool build_manner_mesh(const MeshBuildInput &in, MeshBuildOutput &out);

/// Collision triangle soup subdivision + wander (exact port of PainterMannerMesh.collider).
void build_manner_collider(
		const Vec3f *faces,
		int32_t face_vertex_count,
		const FieldOpts &opts,
		std::vector<Vec3f> &out_faces);

} // namespace ttmanner
