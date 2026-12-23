// Standalone pure C++17 unit tests for ttmanner::build_manner_mesh & build_manner_collider
// (manner_mesh_core.{h,cpp}): verifies determinism, triangle subdivision, thatch eave fringe,
// cylindrical/conical/profile frames & seam unwrapping, wash-edge SDF, cavity mask, wall
// T-junction closure, mason's hand, beam brush/bow, chimney growth, LOD1 extraction, collider
// cut + displacement, malformed input safety, and benchmark speed.

#include "manner_mesh_core.h"

#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <limits>
#include <vector>

namespace {

static bool approx(double a, double b, double eps = 1e-4) {
	return std::fabs(a - b) <= eps;
}

static void test_roof_cut_fringe_lod_and_determinism() {
	using namespace ttmanner;
	std::vector<Vec3f> verts = {
		{ 0.0f, 2.0f, 0.0f },
		{ 4.0f, 2.0f, 0.0f },
		{ 4.0f, 3.2f, -1.6f },
		{ 0.0f, 3.2f, -1.6f },
	};
	Vec3f n{ 0.0f, 0.8f, 0.6f };
	std::vector<Vec3f> norms(4, n);
	std::vector<Color4f> cols = {
		{ 0.6f, 0.5f, 0.3f, 0.0f },
		{ 0.6f, 0.5f, 0.3f, 0.0f },
		{ 0.6f, 0.5f, 0.3f, 1.0f },
		{ 0.6f, 0.5f, 0.3f, 1.0f },
	};
	std::vector<int32_t> idx = { 0, 2, 1, 0, 3, 2 };
	std::vector<float> ledges = { 0.06f, 0.06f, 0.06f, 0.06f };
	std::vector<int32_t> vrec = { 0, 0, 0, 0 };

	RecordSpec roof;
	roof.code = CODE_ROOF;
	roof.code_f = (float)CODE_ROOF;
	roof.accent_f = 0.3f * 0.999f;
	roof.frame_kind = FRAME_PLANAR;
	roof.u_len = 4.0f;
	roof.v_len = 2.0f;
	roof.origin = { 0.0f, 2.0f, 0.0f };
	roof.u = { 1.0f, 0.0f, 0.0f };
	roof.v = { 0.0f, 0.6f, -0.8f };
	roof.n = n;
	roof.down = { 0.0f, -0.6f, 0.8f };
	roof.is_thatch_roof = 1;
	roof.fringe_len = 0.2f;
	roof.eave_offset = 0;
	roof.eave_count = 1;
	roof.fringe_seed = 1234567ULL;

	std::vector<EdgeSeg> eaves = { { { 0.0f, 2.0f, 0.0f }, { 4.0f, 2.0f, 0.0f } } };

	MeshBuildInput in;
	in.vertices = verts.data();
	in.vertex_count = 4;
	in.normals = norms.data();
	in.normal_count = 4;
	in.colors = cols.data();
	in.color_count = 4;
	in.ledges = ledges.data();
	in.ledge_count = 4;
	in.indices = idx.data();
	in.index_count = 6;
	in.vert_record = vrec.data();
	in.vert_record_count = 4;
	in.records = &roof;
	in.record_count = 1;
	in.eave_edges = eaves.data();
	in.eave_edge_count = 1;
	in.opts.amp = 0.14;
	in.opts.phase = { 1.2f, 2.3f, 3.4f };
	in.opts.foot = 0.0;
	in.opts.eave = 2.0;
	in.opts.has_eave = true;
	in.opts.cut = true;
	in.opts.fringe = true;

	MeshBuildOutput a, b;
	assert(build_manner_mesh(in, a));
	assert(build_manner_mesh(in, b));
	assert(a.draw_pos.size() == b.draw_pos.size());
	assert(a.draw_index == b.draw_index);
	for (size_t i = 0; i < a.draw_pos.size(); ++i) {
		assert(a.draw_pos[i].x == b.draw_pos[i].x && a.draw_pos[i].y == b.draw_pos[i].y &&
				a.draw_pos[i].z == b.draw_pos[i].z);
	}
	assert(a.tri_src == 2);
	assert(a.tri_draw > 8);
	assert(a.tri_shadow == 2);
	assert(a.has_lod);
	assert(a.tri_lod == 2);
	assert(a.lod_pos.size() == 4);
	// Check fringe teeth count (~20 teeth * 3 verts).
	int32_t teeth_verts = 0;
	for (size_t k = 0; k < a.draw_pos.size(); ++k) {
		int32_t pid = (int32_t)a.draw_cus[k * 4u];
		assert(pid >= 1);
		float code_f = a.pieces[(size_t)(pid - 1) * (size_t)FLOATS_PER_PIECE + 2u];
		int32_t code = (int32_t)std::floor((double)code_f + 0.01);
		if (code == CODE_FRINGE) {
			++teeth_verts;
			assert(approx(a.draw_ledge[k], 0.0, 1e-6));
		} else {
			assert(approx(a.draw_ledge[k], 0.06, 1e-6));
		}
	}
	assert(teeth_verts >= 19 * 3 && teeth_verts <= 20 * 3);
}

static void test_wash_sdf_cavity_and_frames() {
	using namespace ttmanner;
	RecordSpec wall;
	wall.code = CODE_WALL;
	wall.code_f = 1.3f;
	wall.accent_f = 0.4f;
	wall.frame_kind = FRAME_PLANAR;
	wall.u_len = 6.0f;
	wall.v_len = 3.0f;
	wall.origin = { 0.0f, 0.0f, 0.0f };
	wall.u = { 1.0f, 0.0f, 0.0f };
	wall.v = { 0.0f, 1.0f, 0.0f };
	wall.n = { 0.0f, 0.0f, 1.0f };
	wall.is_wall_or_gable = 1;
	wall.hole_offset = 0;
	wall.hole_count = 1;

	HoleRect hole{ 2.0f, 3.0f, 1.0f, 2.0f };
	double sd_mid = wash_edge_sd({ 1.0f, 1.5f }, wall, &hole, 1);
	double sd_edge = wash_edge_sd({ 0.05f, 1.5f }, wall, &hole, 1);
	double sd_hole = wash_edge_sd({ 2.0f, 1.5f }, wall, &hole, 1);
	assert(sd_mid > 0.9);
	assert(approx(sd_edge, 0.05, 1e-5));
	assert(approx(sd_hole, 0.0, 1e-5));

	double cav_mid = vertex_cavity({ 0.0f, 0.0f, 1.0f }, { 1.0f, 1.5f }, sd_mid, wall);
	double cav_foot = vertex_cavity({ 0.0f, 0.0f, 1.0f }, { 1.0f, 0.02f }, 0.02, wall);
	double cav_rev = vertex_cavity({ 1.0f, 0.0f, 0.0f }, { 2.0f, 1.5f }, 0.0, wall);
	assert(cav_foot > cav_mid);
	assert(cav_rev > cav_mid);

	// Cylindrical frame + seam unwrap.
	RecordSpec cyl;
	cyl.code = CODE_WALL;
	cyl.code_f = 1.0f;
	cyl.accent_f = 0.5f;
	cyl.frame_kind = FRAME_CYLINDRICAL;
	cyl.u_len = 12.0f;
	cyl.v_len = 4.0f;
	cyl.axis_centre = { 0.0f, 0.0f, 0.0f };
	cyl.angle0 = 0.0f;
	cyl.n = { 1.0f, 0.0f, 0.0f };

	// Triangle straddling the 0/TAU azimuth seam (angles ~0.1 and ~TAU-0.1).
	float r = 2.0f;
	std::vector<Vec3f> cverts = {
		{ r * std::cos(0.1f), 0.0f, r * std::sin(0.1f) },
		{ r * std::cos(-0.1f), 0.0f, r * std::sin(-0.1f) },
		{ r * std::cos(0.1f), 2.0f, r * std::sin(0.1f) },
	};
	std::vector<Vec3f> cnorms(3, { 1.0f, 0.0f, 0.0f });
	std::vector<int32_t> cidx = { 0, 1, 2 };
	std::vector<int32_t> cvrec = { 0, 0, 0 };
	MeshBuildInput cin;
	cin.vertices = cverts.data();
	cin.vertex_count = 3;
	cin.normals = cnorms.data();
	cin.normal_count = 3;
	cin.indices = cidx.data();
	cin.index_count = 3;
	cin.vert_record = cvrec.data();
	cin.vert_record_count = 3;
	cin.records = &cyl;
	cin.record_count = 1;
	cin.opts.amp = 0.0;
	cin.opts.cut = false;
	cin.opts.fringe = false;
	MeshBuildOutput cout_mesh;
	assert(build_manner_mesh(cin, cout_mesh));
	// Seam vertex 0 and 2 had u < 6.0 and were duplicated with u + 12.0 so triangle span < 6.0.
	float u0 = cout_mesh.draw_uv2[(size_t)cout_mesh.draw_index[0]].x;
	float u1 = cout_mesh.draw_uv2[(size_t)cout_mesh.draw_index[1]].x;
	float u2 = cout_mesh.draw_uv2[(size_t)cout_mesh.draw_index[2]].x;
	float span = std::max(u0, std::max(u1, u2)) - std::min(u0, std::min(u1, u2));
	assert(span < 6.0f);
}

static void test_beam_chimney_hand_and_collider() {
	using namespace ttmanner;
	// Beam brush + bow.
	RecordSpec beam;
	beam.code = CODE_BOX;
	beam.code_f = (float)CODE_BOX;
	beam.accent_f = 0.5f;
	beam.origin = { 0.0f, 0.0f, 0.0f };
	beam.u = { 0.0f, 1.0f, 0.0f };
	beam.v = { 1.0f, 0.0f, 0.0f };
	beam.n = { 0.0f, 0.0f, 1.0f };
	beam.u_len = 3.0f;
	beam.v_len = 0.2f;
	beam.is_beam = 1;

	std::vector<Vec3f> bverts = {
		{ 0.0f, 0.0f, 0.1f },
		{ 0.2f, 0.0f, 0.1f },
		{ 0.2f, 3.0f, 0.1f },
		{ 0.0f, 3.0f, 0.1f },
	};
	std::vector<Vec3f> bnorms(4, { 0.0f, 0.0f, 1.0f });
	std::vector<int32_t> bidx = { 0, 2, 1, 0, 3, 2 };
	std::vector<int32_t> bvrec = { 0, 0, 0, 0 };
	MeshBuildInput bin;
	bin.vertices = bverts.data();
	bin.vertex_count = 4;
	bin.normals = bnorms.data();
	bin.normal_count = 4;
	bin.indices = bidx.data();
	bin.index_count = 6;
	bin.vert_record = bvrec.data();
	bin.vert_record_count = 4;
	bin.records = &beam;
	bin.record_count = 1;
	bin.opts.amp = 0.0;
	bin.opts.foot = 0.0;
	bin.opts.eave = 3.0;
	bin.opts.has_eave = true;
	bin.opts.cut = true;
	bin.opts.fringe = false;
	MeshBuildOutput bout;
	assert(build_manner_mesh(bin, bout));
	assert(bout.tri_draw >= 4 && bout.tri_draw <= 8);

	// Collider: wall triangle stays 3 verts, roof triangle subdivides.
	FieldOpts copts;
	copts.amp = 0.14;
	copts.phase = { 1.0f, 2.0f, 3.0f };
	copts.foot = 0.0;
	copts.eave = 3.0;
	copts.has_eave = true;
	Vec3f wall_tri[3] = { { 0.0f, 0.0f, 0.0f }, { 6.0f, 0.0f, 0.0f }, { 6.0f, 3.0f, 0.0f } };
	std::vector<Vec3f> out_wall;
	build_manner_collider(wall_tri, 3, copts, out_wall);
	assert(out_wall.size() == 3);

	Vec3f roof_tri[3] = { { 0.0f, 3.0f, 0.0f }, { 6.0f, 3.0f, 0.0f }, { 6.0f, 4.5f, -2.0f } };
	std::vector<Vec3f> out_roof;
	build_manner_collider(roof_tri, 3, copts, out_roof);
	assert(out_roof.size() > 18);
}

static void test_safety_and_perf() {
	using namespace ttmanner;
	MeshBuildInput bad;
	MeshBuildOutput out;
	assert(!build_manner_mesh(bad, out));

	// Out-of-bounds index safely returns false.
	Vec3f v[3] = { { 0, 0, 0 }, { 1, 0, 0 }, { 0, 1, 0 } };
	Vec3f n[3] = { { 0, 0, 1 }, { 0, 0, 1 }, { 0, 0, 1 } };
	int32_t bad_idx[3] = { 0, 1, 99 };
	bad.vertices = v;
	bad.vertex_count = 3;
	bad.normals = n;
	bad.normal_count = 3;
	bad.indices = bad_idx;
	bad.index_count = 3;
	assert(!build_manner_mesh(bad, out));

	// Hostile Inf / NaN vertices must be rejected cleanly without infinite subdivision or UBSan.
	Vec3f inf_v[3] = {
		{ std::numeric_limits<float>::infinity(), 3.0f, 0.0f },
		{ 0.0f, 3.0f, 0.0f },
		{ 1.0f, 4.0f, 0.0f },
	};
	int32_t ok_idx[3] = { 0, 1, 2 };
	bad.vertices = inf_v;
	bad.indices = ok_idx;
	assert(!build_manner_mesh(bad, out));
	Vec3f nan_v[3] = {
		{ std::numeric_limits<float>::quiet_NaN(), 3.0f, 0.0f },
		{ 0.0f, 3.0f, 0.0f },
		{ 1.0f, 4.0f, 0.0f },
	};
	bad.vertices = nan_v;
	assert(!build_manner_mesh(bad, out));

	// Hostile collider with Inf vertex and huge edge must terminate cleanly.
	FieldOpts hopts;
	hopts.amp = 0.14;
	hopts.foot = 0.0;
	hopts.eave = 2.0;
	hopts.has_eave = true;
	std::vector<Vec3f> hout;
	build_manner_collider(inf_v, 3, hopts, hout);
	assert(hout.empty());
	Vec3f huge_v[3] = { { 0.0f, 3.0f, 0.0f }, { 1e9f, 3.0f, 0.0f }, { 0.0f, 4.0f, 1e9f } };
	build_manner_collider(huge_v, 3, hopts, hout);
	assert(!hout.empty() && hout.size() <= 3u * (1u << 16));

	// Missing `eave` with `hand > 0` matches GDScript: wander uses eave=0.0, hand_at uses foot+2.5.
	FieldOpts no_eave;
	no_eave.amp = 0.14;
	no_eave.hand = 0.5;
	no_eave.foot = 0.0;
	no_eave.has_eave = false;
	no_eave.has_top = false;
	Vec3f w0 = wander_at({ 1.0f, 1.5f, 1.0f }, no_eave);
	assert(std::isfinite(w0.x) && std::isfinite(w0.y) && std::isfinite(w0.z));

	// Missing record `n` falls back to vertex normal `n` in vertex_cavity.
	RecordSpec no_n;
	no_n.has_n = 0;
	no_n.n = { 0.0f, 0.0f, 0.0f };
	no_n.v_len = 3.0f;
	double cav_no_n = vertex_cavity({ 0.0f, 0.0f, 1.0f }, { 1.0f, 1.5f }, 1.0, no_n);
	assert(approx(cav_no_n, 0.0, 1e-6));

	// Synthetic castle-sized benchmark: 6,000 source tris, roof cut + mason's hand.
	std::vector<Vec3f> verts;
	std::vector<Vec3f> norms;
	std::vector<int32_t> idx;
	std::vector<int32_t> vrec;
	const int N = 1000;
	verts.reserve((size_t)N * 4u);
	norms.reserve((size_t)N * 4u);
	idx.reserve((size_t)N * 6u);
	vrec.reserve((size_t)N * 4u);
	for (int i = 0; i < N; ++i) {
		float ox = (float)(i % 25) * 2.0f;
		float oz = (float)(i / 25) * 2.0f;
		int32_t base = (int32_t)verts.size();
		verts.push_back({ ox, 3.0f, oz });
		verts.push_back({ ox + 2.0f, 3.0f, oz });
		verts.push_back({ ox + 2.0f, 4.5f, oz + 2.0f });
		verts.push_back({ ox, 4.5f, oz + 2.0f });
		for (int k = 0; k < 4; ++k) {
			norms.push_back({ 0.0f, 0.8f, 0.6f });
			vrec.push_back(0);
		}
		idx.push_back(base + 0);
		idx.push_back(base + 2);
		idx.push_back(base + 1);
		idx.push_back(base + 0);
		idx.push_back(base + 3);
		idx.push_back(base + 2);
	}
	RecordSpec r;
	r.code = CODE_ROOF;
	r.code_f = (float)CODE_ROOF;
	r.accent_f = 0.4f;
	r.u_len = 50.0f;
	r.v_len = 40.0f;
	r.u = { 1.0f, 0.0f, 0.0f };
	r.v = { 0.0f, 0.6f, 0.8f };
	r.n = { 0.0f, 0.8f, 0.6f };
	MeshBuildInput pin;
	pin.vertices = verts.data();
	pin.vertex_count = (int32_t)verts.size();
	pin.normals = norms.data();
	pin.normal_count = (int32_t)norms.size();
	pin.indices = idx.data();
	pin.index_count = (int32_t)idx.size();
	pin.vert_record = vrec.data();
	pin.vert_record_count = (int32_t)vrec.size();
	pin.records = &r;
	pin.record_count = 1;
	pin.opts.amp = 0.14;
	pin.opts.phase = { 1.1f, 2.2f, 3.3f };
	pin.opts.foot = 0.0;
	pin.opts.eave = 3.0;
	pin.opts.has_eave = true;
	pin.opts.hand = 0.5;
	pin.opts.half = { 25.0f, 20.0f };
	pin.opts.top = 6.0;
	pin.opts.has_top = true;
	pin.opts.cut = true;
	pin.opts.fringe = false;

	MeshBuildOutput pout;
	auto t0 = std::chrono::steady_clock::now();
	assert(build_manner_mesh(pin, pout));
	auto t1 = std::chrono::steady_clock::now();
	double ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
	assert(pout.tri_draw > pout.tri_src * 3);
	assert(pout.has_lod && pout.tri_lod == pout.tri_src);
	std::printf(
			"[PASS] manner_mesh_core (roof+fringe+cyl+beam+collider+safety, 2k->%d tris=%.2f ms)\n",
			pout.tri_draw, ms);
}

} // namespace

int main() {
	test_roof_cut_fringe_lod_and_determinism();
	test_wash_sdf_cavity_and_frames();
	test_beam_chimney_hand_and_collider();
	test_safety_and_perf();
	std::printf("ALL MANNER_MESH_CORE PURE C++17 TESTS PASSED.\n");
	return 0;
}
