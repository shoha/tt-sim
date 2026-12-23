// Standalone pure C++17 unit runner for tt-sim's godot_cpp-free native core (libttcore.a).
// Built and executed completely outside Godot with plain clang++/g++ and zero godot-cpp headers.
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <string>
#include <vector>

#include <FastNoiseLite.h>

#include "manner_fit_core.h"
#include "terra_core.h"
#include "terra_hole_core.h"
#include "terra_kinds.h"
#include "terra_math.h"
#include "terra_sha256.h"
#include "terra_stage_table.h"
#include "terra_stages.h"
#include "terra_tile_hash.h"
#include "terrain_fields.h"
#include "visibility_core.h"

static void check(bool cond, const char *msg) {
	if (!cond) {
		std::fprintf(stderr, "FAIL: %s\n", msg);
		std::exit(1);
	}
}

static std::string hex32(const uint8_t h[32]) {
	static const char *HEX = "0123456789abcdef";
	std::string out(64, '0');
	for (int i = 0; i < 32; ++i) {
		out[i * 2] = HEX[h[i] >> 4];
		out[i * 2 + 1] = HEX[h[i] & 0xf];
	}
	return out;
}

static void test_terra_math_and_sha256() {
	check(std::fabs(terra::det_exp(0.0) - 1.0) < 1e-15, "det_exp(0) == 1");
	check(std::fabs(terra::det_exp(1.0) - std::exp(1.0)) < 1e-14, "det_exp(1) ~ e");
	check(std::fabs(terra::det_log(terra::det_exp(2.5)) - 2.5) < 1e-14, "det_log(det_exp(2.5))");
	check(std::fabs(terra::det_pow(0.5, 2.2) - std::pow(0.5, 2.2)) < 1e-14, "det_pow(0.5, 2.2)");
	check(std::fabs(terra::det_atan(1.0) - terra::PI * 0.25) < 1e-14, "det_atan(1) ~ pi/4");
	check(std::fabs(terra::det_tan(36.0 * terra::PI / 180.0) - std::tan(36.0 * terra::PI / 180.0)) < 1e-12,
			"det_tan(36 deg) accurate");
	check(std::fabs(terra::det_tan(65.0 * terra::PI / 180.0) - std::tan(65.0 * terra::PI / 180.0)) < 1e-11,
			"det_tan(65 deg) accurate");

	// NIST FIPS 180-4 test vector: SHA-256("abc")
	uint8_t digest[32] = {};
	terra::sha256(reinterpret_cast<const uint8_t *>("abc"), 3, digest);
	check(hex32(digest) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
			"sha256('abc') matches FIPS 180-4");
	std::printf("[PASS] terra_math + terra_sha256\n");
}

static void test_terra_kinds_and_compose_and_fields() {
	check(terra::kind_conflicts() == 0, "zero kind registration conflicts");
	const auto &defs = terra::kind_defs();
	check(defs.size() >= 10, "at least 10 terrain kinds registered via static initializers");
	const terra::KindDef *hill_def = terra::kind_def(1);
	check(hill_def != nullptr && std::strcmp(hill_def->name, "hill") == 0, "kind 1 is hill");
	check(terra::S_COUNT > 0 && terra::STAGES[terra::S_COMPOSE].id == terra::S_COMPOSE && terra::table_ok(),
			"stage table valid");

	// Compose a 33x33 grid (8m x 8m) with a hill primitive, then run terrain_fields::rule_fields.
	terra::Grid g;
	g.init(33, 33, 8.0, 8.0);
	terra::Prim hill;
	hill.id = 1;
	hill.type = 1; // hill: [cx, cz, height, radius, profile]
	hill.d = { 0.0f, 0.0f, 3.0f, 2.5f, 1.5f };

	std::vector<const terra::Prim *> cp = { &hill };
	std::vector<const terra::KindDef *> ck = { hill_def };
	std::vector<terra::Rect> cr = { g.all() };
	std::vector<float> H((size_t)(g.w * g.h), 0.0f);
	std::vector<float> SW((size_t)(g.w * g.h), 0.0f);
	terra::StampOut out;
	out.H = H.data();
	out.SW = SW.data();
	terra::stamp_rect(cp, ck, cr, g, g.all(), out);

	float center_h = H[(size_t)(16 * g.w + 16)];
	float corner_h = H[0];
	check(center_h > 2.5f && corner_h < 0.1f, "hill composed cleanly at grid center");

	// Compute deterministic SHA-256 of composed heights.
	uint8_t h_hash1[32] = {}, h_hash2[32] = {};
	terra::sha256(reinterpret_cast<const uint8_t *>(H.data()), H.size() * sizeof(float), h_hash1);
	std::fill(H.begin(), H.end(), 0.0f);
	std::fill(SW.begin(), SW.end(), 0.0f);
	terra::stamp_rect(cp, ck, cr, g, g.all(), out);
	terra::sha256(reinterpret_cast<const uint8_t *>(H.data()), H.size() * sizeof(float), h_hash2);
	check(std::memcmp(h_hash1, h_hash2, 32) == 0, "compose is bit-identical across runs");

	// Run decoupled terrain_fields::rule_fields over the composed grid.
	ttscatter::FieldsInput fi;
	fi.heights = H.data();
	fi.columns = g.w;
	fi.rows = g.h;
	fi.step_x = g.sx;
	fi.step_y = g.sz;
	fi.r = 2;
	fi.start_cos = 0.85;
	fi.end_cos = 0.6;
	std::vector<float> curv((size_t)(g.w * g.h), 0.0f);
	std::vector<float> steep((size_t)(g.w * g.h), 0.0f);
	ttscatter::rule_fields(fi, { 0, 0, g.w, g.h }, curv.data(), steep.data());
	check(curv[(size_t)(16 * g.w + 16)] > 0.05f, "hill summit has positive curvature");
	check(steep[(size_t)(16 * g.w + 11)] > 0.05f, "hill flank has positive steepness");

	std::printf("[PASS] terra_kinds (%zu kinds) + terra_compose (sha256=%s) + terrain_fields\n",
			defs.size(), hex32(h_hash1).substr(0, 12).c_str());
}

static void test_terra_hole_core() {
	const terra::KindDef *hole_def = terra::kind_def(20);
	check(hole_def != nullptr && std::strcmp(hole_def->name, "hole") == 0, "kind 20 is hole");

	terra::Grid g;
	g.init(17, 17, 8.0, 8.0);
	// Square hole [-1.5, 1.5] x [-1.5, 1.5]
	const float poly[8] = { -1.5f, -1.5f, 1.5f, -1.5f, 1.5f, 1.5f, -1.5f, 1.5f };
	std::vector<uint8_t> hm((size_t)(g.w * g.h), 0);
	terra::stamp_hole_polygon(poly, 4, false, g, g.all(), hm.data());
	check(hm[(size_t)(8 * g.w + 8)] == 1 && hm[0] == 0, "hole stamped inside polygon only");

	std::vector<uint8_t> bits;
	int64_t doc_holes = terra::doc_downsample_hole_bits(hm.data(), g.w, g.h, bits);
	check(doc_holes > 0 && terra::HoleBitset::get_checked(bits.data(), (int64_t)bits.size(), 4 * 9 + 4),
			"doc_downsample_hole_bits sets center bit");

	std::vector<float> h_in(81, 2.0f), h_out(81, 0.0f);
	terra::apply_nan_holes(h_in.data(), bits.data(), (int64_t)bits.size(), 81, h_out.data());
	check(std::isnan(h_out[4 * 9 + 4]) && h_out[0] == 2.0f, "apply_nan_holes masks holes with NaN");

	// Erase restores solid ground.
	terra::stamp_hole_polygon(poly, 4, true, g, g.all(), hm.data());
	check(hm[(size_t)(8 * g.w + 8)] == 0, "hole erase restores solid");

	std::printf("[PASS] terra_hole_core (kind 20 + bitset + downsample + NaN mask)\n");
}

static void test_manner_fit_core() {
	// 4m x 0.2m x 0.15m beam box along +X, sitting proud of wall face at z=0.
	const ttmanner::Vec3f verts[8] = {
		{ 0.0f, 1.0f, 0.0f }, { 4.0f, 1.0f, 0.0f }, { 4.0f, 1.2f, 0.0f }, { 0.0f, 1.2f, 0.0f },
		{ 0.0f, 1.0f, 0.15f }, { 4.0f, 1.0f, 0.15f }, { 4.0f, 1.2f, 0.15f }, { 0.0f, 1.2f, 0.15f },
	};
	const ttmanner::Vec3f norms[8] = {
		{ 0.0f, 0.0f, -1.0f }, { 0.0f, 0.0f, -1.0f }, { 0.0f, 1.0f, 0.0f }, { 0.0f, 1.0f, 0.0f },
		{ 0.0f, 0.0f, 1.0f }, { 1.0f, 0.0f, 0.0f }, { 0.0f, 0.0f, 1.0f }, { -1.0f, 0.0f, 0.0f },
	};
	const ttmanner::Color4f cols[8] = {
		{ 0.5f, 0.4f, 0.3f, 1.0f }, { 0.5f, 0.4f, 0.3f, 1.0f }, { 0.5f, 0.4f, 0.3f, 1.0f }, { 0.5f, 0.4f, 0.3f, 1.0f },
		{ 0.7f, 0.6f, 0.5f, 1.0f }, { 0.7f, 0.6f, 0.5f, 1.0f }, { 0.7f, 0.6f, 0.5f, 1.0f }, { 0.7f, 0.6f, 0.5f, 1.0f },
	};
	const ttmanner::Range r = { 0, 8 };
	ttmanner::FitResult f = ttmanner::fit_piece(verts, 8, norms, 8, &r, 1);
	check(f.valid, "fit_piece succeeded");
	check(std::fabs(f.u_len - 4.0) < 1e-5, "u_len == 4.0");
	check(std::fabs(f.v_len - 0.2) < 1e-5, "v_len == 0.2");
	check(std::fabs(f.thickness - 0.15) < 1e-5, "thickness == 0.15");

	// Flat quad (pane) with single normal direction.
	const ttmanner::Vec3f pane_v[4] = {
		{ 1.0f, 1.0f, 0.0f }, { 2.0f, 1.0f, 0.0f }, { 2.0f, 2.5f, 0.0f }, { 1.0f, 2.5f, 0.0f },
	};
	const ttmanner::Vec3f pane_n[4] = {
		{ 0.0f, 0.0f, 1.0f }, { 0.0f, 0.0f, 1.0f }, { 0.0f, 0.0f, 1.0f }, { 0.0f, 0.0f, 1.0f },
	};
	const ttmanner::Range pr = { 0, 4 };
	ttmanner::FitResult pf = ttmanner::fit_piece(pane_v, 4, pane_n, 4, &pr, 1);
	check(pf.valid && std::fabs(pf.u_len - 1.0) < 1e-5 && std::fabs(pf.v_len - 1.5) < 1e-5,
			"flat pane fit_piece exact");

	ttmanner::WallFace wf;
	wf.origin = { 0.0f, 0.0f, -0.1f };
	wf.along = { 1.0f, 0.0f, 0.0f };
	wf.out = { 0.0f, 0.0f, 1.0f };
	wf.length = 6.0;
	ttmanner::StandOffResult so = ttmanner::stand_off(f.centre, verts, 8, &r, 1, &wf, 1, 0.1, 0.0, 3.0);
	check(so.hit && so.side == 0, "stand_off hit side 0");
	check(std::fabs(so.proud - 0.15) < 1e-5 && std::fabs(so.back - 0.0) < 1e-5, "stand_off proud/back exact");

	ttmanner::Color4f c = ttmanner::mean_colour(cols, 8, &r, 1);
	check(std::fabs(c.r - 0.6f) < 1e-4f && std::fabs(c.g - 0.5f) < 1e-4f && std::fabs(c.b - 0.4f) < 1e-4f,
			"mean_colour exact");

	// Flush sub-1e-9 noise and preserve larger values.
	check(ttmanner::flush_double(1e-12) == 0.0 && ttmanner::flush_double(-5e-10) == 0.0, "flush_double zeros noise");
	check(ttmanner::flush_double(1e-6) == 1e-6, "flush_double preserves real values");
	ttmanner::Vec3f fv = ttmanner::flush_vec3({ 1e-11f, -2e-10f, 0.25f });
	check(fv.x == 0.0f && fv.y == 0.0f && fv.z == 0.25f, "flush_vec3 exact");

	// Bounds & null-pointer safety guards (negative ranges, null pointers, empty counts).
	const ttmanner::Range neg_r = { -5, 8 };
	ttmanner::FitResult f_neg = ttmanner::fit_piece(verts, 8, norms, 8, &neg_r, 1);
	check(f_neg.valid && std::fabs(f_neg.u_len - 4.0) < 1e-5, "fit_piece clamps negative from to 0");
	const ttmanner::Range neg_empty = { -10, -2 };
	check(!ttmanner::fit_piece(verts, 8, norms, 8, &neg_empty, 1).valid, "fit_piece rejects fully negative range");
	check(!ttmanner::fit_piece(nullptr, 8, norms, 8, &r, 1).valid, "fit_piece guards null vertices");
	check(!ttmanner::fit_piece(verts, 8, norms, 8, nullptr, 1).valid, "fit_piece guards null ranges");
	ttmanner::FitResult f_null_n = ttmanner::fit_piece(verts, 8, nullptr, 8, &r, 1);
	check(f_null_n.valid, "fit_piece handles null normals with fallback V_UP");

	ttmanner::StandOffResult so_neg = ttmanner::stand_off(f.centre, verts, 8, &neg_r, 1, &wf, 1, 0.1, 0.0, 3.0);
	check(so_neg.hit && std::fabs(so_neg.proud - 0.15) < 1e-5, "stand_off clamps negative from to 0");
	check(!ttmanner::stand_off(f.centre, nullptr, 8, &r, 1, &wf, 1, 0.1, 0.0, 3.0).hit, "stand_off guards null verts");
	check(!ttmanner::stand_off(f.centre, verts, 8, nullptr, 1, &wf, 1, 0.1, 0.0, 3.0).hit, "stand_off guards null ranges");
	check(!ttmanner::stand_off(f.centre, verts, 8, &r, 1, nullptr, 1, 0.1, 0.0, 3.0).hit, "stand_off guards null faces");

	ttmanner::Color4f c_neg = ttmanner::mean_colour(cols, 8, &neg_r, 1);
	check(std::fabs(c_neg.r - 0.6f) < 1e-4f, "mean_colour clamps negative from to 0");
	ttmanner::Color4f c_null = ttmanner::mean_colour(nullptr, 8, &r, 1);
	check(c_null.r == 1.0f && c_null.g == 1.0f && c_null.b == 1.0f, "mean_colour guards null colors");
	ttmanner::Color4f c_null_r = ttmanner::mean_colour(cols, 8, nullptr, 1);
	check(c_null_r.r == 1.0f && c_null_r.g == 1.0f && c_null_r.b == 1.0f, "mean_colour guards null ranges");

	std::printf("[PASS] manner_fit_core (fit_piece + flat pane + stand_off + mean_colour + flush + safety)\n");
}

static void test_fastnoiselite() {
	fastnoiselite::FastNoiseLite noise;
	noise.SetSeed(1234);
	noise.SetNoiseType(fastnoiselite::FastNoiseLite::NoiseType_OpenSimplex2);
	noise.SetFrequency(0.05f);
	float v1 = noise.GetNoise(12.5f, -7.25f);
	float v2 = noise.GetNoise(12.5f, -7.25f);
	check(v1 == v2 && v1 >= -1.0f && v1 <= 1.0f, "FastNoiseLite deterministic");
	std::printf("[PASS] FastNoiseLite (sample=%.6f)\n", v1);
}

static void add_vis_box(std::vector<ttvis::Seg2d> &segs, double x0, double z0, double x1, double z1) {
	segs.push_back({ { x0, z0 }, { x1, z0 } });
	segs.push_back({ { x1, z0 }, { x1, z1 } });
	segs.push_back({ { x1, z1 }, { x0, z1 } });
	segs.push_back({ { x0, z1 }, { x0, z0 } });
}

static void test_visibility_core() {
	// 1. Room + toggleable door exact 2D angular sweep.
	std::vector<ttvis::Seg2d> room_segs;
	add_vis_box(room_segs, -5.0, -5.0, 5.0, 5.0);
	room_segs.push_back({ { 0.0, -5.0 }, { 0.0, -0.8 } });
	room_segs.push_back({ { 0.0, 0.8 }, { 0.0, 5.0 } });

	std::vector<ttvis::Seg2d> closed_segs = room_segs;
	closed_segs.push_back({ { 0.0, -0.8 }, { 0.0, 0.8 } });

	const ttvis::Vec2d eye2{ -2.5, 0.0 };
	const auto poly_closed = ttvis::compute_visibility_polygon_2d(eye2, 15.0, closed_segs);
	check(poly_closed.size() >= 4, "closed room visibility polygon generated");
	check(ttvis::point_in_polygon_2d({ -1.0, 2.0 }, poly_closed, false), "left room visible");
	check(!ttvis::point_in_polygon_2d({ 0.5, 0.0 }, poly_closed, false), "closed door blocks right room");
	check(!ttvis::point_in_polygon_2d({ 3.0, 3.0 }, poly_closed, false), "far right corner blocked");

	const auto poly_open = ttvis::compute_visibility_polygon_2d(eye2, 15.0, room_segs);
	check(ttvis::point_in_polygon_2d({ 2.5, 0.0 }, poly_open, false), "open door reveals right room");
	check(!ttvis::point_in_polygon_2d({ 0.5, 4.5 }, poly_open, false), "deep corner stays shadowed");
	check(!ttvis::point_in_polygon_2d({ 0.5, -4.5 }, poly_open, false), "south deep corner stays shadowed");

	// 2. 228-segment grazing-ray & light-pool corner-leak stress fixture.
	std::vector<ttvis::Seg2d> segs;
	add_vis_box(segs, -20.0, -20.0, 20.0, 20.0);
	for (int gx = -2; gx <= 2; ++gx) {
		for (int gz = -2; gz <= 2; ++gz) {
			if (gx == 0 && gz == 0) {
				continue;
			}
			const double cx = gx * 6.0 + 0.3 * gz;
			const double cz = gz * 6.0 - 0.2 * gx;
			add_vis_box(segs, cx - 0.6, cz - 0.6, cx + 0.6, cz + 0.6);
		}
	}
	for (int k = 0; k < 32; ++k) {
		const double ang = (k / 32.0) * 2.0 * terra::PI + 0.07;
		const double r = 4.2 + (k % 4) * 3.1;
		const double cx = std::cos(ang) * r;
		const double cz = std::sin(ang) * r;
		const double tx = -std::sin(ang);
		const double tz = std::cos(ang);
		const double nx = std::cos(ang);
		const double nz = std::sin(ang);
		const ttvis::Vec2d corner{ cx, cz };
		const ttvis::Vec2d corner_jitter{ cx + 3e-6, cz - 2e-6 };
		segs.push_back({ { cx + tx * 1.4, cz + tz * 1.4 }, corner });
		segs.push_back({ corner_jitter, { cx + nx * 1.4, cz + nz * 1.4 } });
		segs.push_back({ { cx - tx * 0.9, cz - tz * 0.9 }, corner });
		segs.push_back({ { cx + tx * 0.5, cz + tz * 0.5 },
				{ cx + tx * 0.5 + nx * 1.1, cz + tz * 0.5 + nz * 1.1 } });
	}
	check(segs.size() >= 220, "grazing stress fixture has >= 220 segments");

	const ttvis::Vec2d origin{ 0.13, -0.09 };
	const double radius = 25.0;
	const auto t0 = std::chrono::steady_clock::now();
	const auto vis_poly = ttvis::compute_visibility_polygon_2d(origin, radius, segs);
	const auto t1 = std::chrono::steady_clock::now();
	const double sweep_ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
	check(vis_poly.size() >= 20, "228-segment sweep produced polygon");

	const double grazing_deg[] = { 10.0, 5.0, 1.0, 0.1, -0.1, -1.0, -5.0, -10.0 };
	int32_t rays_tested = 0;
	int32_t leaks = 0;
	for (const ttvis::Seg2d &s : segs) {
		const ttvis::Vec2d endpoints[2] = { s.a, s.b };
		for (const ttvis::Vec2d &v : endpoints) {
			const double dx = v.x - origin.x;
			const double dy = v.y - origin.y;
			const double dist = std::hypot(dx, dy);
			if (dist < 0.5 || dist > radius - 1.5) {
				continue;
			}
			const double base_ang = std::atan2(dy, dx);
			for (double deg : grazing_deg) {
				const double ang = base_ang + deg * (terra::PI / 180.0);
				const double probe_d = std::min(dist + 0.8, radius - 0.5);
				const ttvis::Vec2d probe{
					origin.x + std::cos(ang) * probe_d,
					origin.y + std::sin(ang) * probe_d,
				};
				++rays_tested;
				if (ttvis::point_in_polygon_2d(probe, vis_poly, false, 1e-4) &&
						!ttvis::test_los_2d(origin, probe, segs)) {
					++leaks;
				}
			}
		}
	}
	check(rays_tested > 1000 && leaks == 0, "zero grazing-ray corner leaks across 228 segments");

	int32_t joint_leaks = 0;
	for (int k = 0; k < 32; ++k) {
		const double ang = (k / 32.0) * 2.0 * terra::PI + 0.07;
		const double r = 4.2 + (k % 4) * 3.1;
		const double cx = std::cos(ang) * r;
		const double cz = std::sin(ang) * r;
		const ttvis::Vec2d behind{ cx + std::cos(ang) * 0.25, cz + std::sin(ang) * 0.25 };
		if (!ttvis::test_los_2d(origin, behind, segs) &&
				ttvis::point_in_polygon_2d(behind, vis_poly, false, 1e-4)) {
			++joint_leaks;
		}
	}
	check(joint_leaks == 0, "zero micro-jittered L-joint corner leaks");

	std::vector<ttvis::LightSource2d> lights(1);
	lights[0].x = origin.x;
	lights[0].z = origin.y;
	lights[0].radius = 16.0;
	lights[0].strength = 1.0f;
	std::vector<uint8_t> rgba;
	std::vector<uint8_t> empty_mask;
	const int32_t gw = 160;
	const int32_t gh = 160;
	ttvis::raster_light_pools_rect(gw, gh, -20.0, -20.0, 0.25, 0, 0, gw, gh, lights, segs,
			empty_mask, rgba, 0.2, 0.15);
	int32_t light_leaks = 0;
	for (int32_t j = 0; j < gh; ++j) {
		const double pz = -20.0 + (j + 0.5) * 0.25;
		for (int32_t i = 0; i < gw; ++i) {
			const double px = -20.0 + (i + 0.5) * 0.25;
			if (rgba[static_cast<size_t>((j * gw + i) * 4 + 3)] > 0 &&
					!ttvis::test_los_2d(origin, { px, pz }, segs)) {
				++light_leaks;
			}
		}
	}
	check(light_leaks == 0, "zero light-pool raster leaks across 228 segments");

	// 3. Exact 3D cross-floor balcony LoS through slab_openings[] + atrium projection.
	ttvis::FloorSlab3d slab1;
	slab1.y_slab = 3.2;
	slab1.thickness = 0.25;
	slab1.id = 1;
	slab1.outline = { { -8, -6 }, { 8, -6 }, { 8, 6 }, { -8, 6 } };
	slab1.openings.push_back({ { -4, -3 }, { 4, -3 }, { 4, 2 }, { -4, 2 } });

	std::vector<ttvis::WallQuad3d> walls;
	walls.push_back({ -4.0, 2.0, 4.0, 2.0, 3.2, 4.2, 10 }); // 1.0 m balustrade
	walls.push_back({ 2.0, -3.0, 2.0, 2.0, 0.0, 3.2, 11 }); // Floor 0 partition
	const std::vector<ttvis::FloorSlab3d> slabs = { slab1 };
	const ttvis::Vec3d eye3{ 0.0, 4.7, 2.3 };

	check(ttvis::test_los_3d(eye3, { 0.0, 1.2, 0.0 }, walls, slabs).visible,
			"balcony sees atrium floor through slab_openings[]");
	const auto r_south = ttvis::test_los_3d(eye3, { 0.0, 1.2, 4.5 }, walls, slabs);
	check(!r_south.visible && r_south.hit_kind == ttvis::HIT_SLAB,
			"solid south balcony slab blocks sight underneath");
	const auto r_west = ttvis::test_los_3d({ -3.0, 4.7, 2.3 }, { -6.5, 1.2, 1.5 }, walls, slabs);
	check(!r_west.visible && r_west.hit_kind == ttvis::HIT_SLAB,
			"solid west balcony slab blocks sight underneath");
	const auto r_wall = ttvis::test_los_3d(eye3, { 3.2, 1.2, 0.0 }, walls, slabs);
	check(!r_wall.visible && r_wall.hit_kind == ttvis::HIT_WALL && r_wall.hit_id == 11,
			"downstairs partition blocks balcony sight");
	const auto r_rail = ttvis::test_los_3d({ 0.0, 4.7, 3.2 }, { 0.0, 1.2, 0.0 }, walls, slabs);
	check(!r_rail.visible && r_rail.hit_kind == ttvis::HIT_WALL && r_rail.hit_id == 10,
			"balustrade blocks steep back-set sightline");

	std::vector<ttvis::Seg2d> f1_segs, f0_segs;
	add_vis_box(f1_segs, -8, -6, 8, 6);
	add_vis_box(f0_segs, -8, -6, 8, 6);
	f0_segs.push_back({ { 2.0, -3.0 }, { 2.0, 2.0 } });
	const auto f1_vis = ttvis::compute_visibility_polygon_2d({ eye3.x, eye3.z }, 20.0, f1_segs);
	const auto proj = ttvis::project_opening_visibility_2d(
			eye3, 3.2, 0.0, 20.0, f1_vis, slab1.openings, f0_segs);
	check(!proj.empty(), "atrium projection generated polygons");
	auto in_any = [&](const ttvis::Vec2d &pt) {
		for (const auto &p : proj) {
			if (ttvis::point_in_polygon_2d(pt, p, false, 1e-5)) {
				return true;
			}
		}
		return false;
	};
	check(in_any({ 0.0, 0.0 }), "projected atrium center visible");
	check(!in_any({ 0.0, 4.5 }), "projected under-slab area stays hidden");
	check(!in_any({ 3.2, 0.0 }), "projected area behind Floor 0 wall stays hidden");

	// 3b. MUST-FIX #1 regression: Floor 1 observer standing above an enclosed Floor 0 room
	//     (Floor 0 wall sits directly between e2 and slab_openings[] underneath the solid Floor 1
	//     slab). Must see into the atrium through slab_openings[], matching test_los_3d!
	std::vector<ttvis::Seg2d> f0_enclosed_segs;
	add_vis_box(f0_enclosed_segs, -8, -6, 8, 6);
	// Floor 0 wall at z = 2.0 (directly under Floor 1 south balcony lip between eye at z=2.3
	// and atrium opening at z in [-3, 2]) + full Floor 0 room enclosure around (0, 3.5).
	f0_enclosed_segs.push_back({ { -8.0, 2.0 }, { 8.0, 2.0 } });
	// Also test observer over enclosed Floor 0 storeroom (e.g. eye at (4.5, 4.7, 0.0) looking
	// west over closed Floor 0 wall at x = 3.0 into atrium [-3.8, 2.6] x [-3.8, 1.8]):
	// ray passes OVER y=3.2 at x=3.0 and enters opening to see atrium floor at (-1.5, 0.0)!
	const ttvis::Vec3d eye_over_room{ 4.5, 4.7, 0.0 };
	std::vector<ttvis::Seg2d> f1_open_segs, f0_store_segs;
	add_vis_box(f1_open_segs, -7, -5, 7, 5);
	add_vis_box(f0_store_segs, -7, -5, 7, 5);
	f0_store_segs.push_back({ { 3.0, -5.0 }, { 3.0, 5.0 } }); // closed Floor 0 storeroom wall
	std::vector<std::vector<ttvis::Vec2d>> tav_openings;
	tav_openings.push_back({ { -3.8, -3.8 }, { 2.6, -3.8 }, { 2.6, 1.8 }, { -3.8, 1.8 } });
	const auto f1_vis_over =
			ttvis::compute_visibility_polygon_2d({ eye_over_room.x, eye_over_room.z }, 18.0, f1_open_segs);
	const auto proj_over = ttvis::project_opening_visibility_2d(
			eye_over_room, 3.2, 0.0, 18.0, f1_vis_over, tav_openings, f0_store_segs);
	check(!proj_over.empty(), "Floor 0 wall under Floor 1 balcony must not blind atrium FoW");
	auto in_over = [&](const ttvis::Vec2d &pt) {
		for (const auto &p : proj_over) {
			if (ttvis::point_in_polygon_2d(pt, p, false, 1e-5)) {
				return true;
			}
		}
		return false;
	};
	// Verify parity with 3D LoS: (-1.5, 0.0) clears x=3.0 wall at y=3.525 > 3.2 -> VISIBLE;
	// (1.0, 0.0) hits x=3.0 wall at y=2.686 < 3.2 -> BLOCKED!
	std::vector<ttvis::WallQuad3d> store_walls3d;
	store_walls3d.push_back({ 3.0, -5.0, 3.0, 5.0, 0.0, 3.2, 20 });
	ttvis::FloorSlab3d tav_slab1;
	tav_slab1.y_slab = 3.2;
	tav_slab1.thickness = 0.22;
	tav_slab1.id = 1;
	tav_slab1.outline = { { -7, -5 }, { 7, -5 }, { 7, 5 }, { -7, 5 } };
	tav_slab1.openings = tav_openings;
	check(ttvis::test_los_3d(eye_over_room, { -1.5, 0.0, 0.0 }, store_walls3d, { tav_slab1 }).visible,
			"3D LoS clears Floor 0 wall under balcony into atrium");
	check(in_over({ -1.5, 0.0 }), "projected FoW reveals atrium floor past Floor 0 wall shadow");
	check(!ttvis::test_los_3d(eye_over_room, { 1.0, 0.0, 0.0 }, store_walls3d, { tav_slab1 }).visible,
			"3D LoS blocked in true 3D umbra of Floor 0 wall");
	check(!in_over({ 1.0, 0.0 }), "projected FoW blocks true 3D umbra of Floor 0 wall");

	// Also verify balcony observer at (0, 4.7, 2.3) directly over closed z=2.0 Floor 0 wall sees
	// open atrium at (0, -1.5) (ray crosses z=2.0 at y=4.33 > 3.2).
	const auto proj_enc = ttvis::project_opening_visibility_2d(
			eye3, 3.2, 0.0, 20.0, f1_vis, slab1.openings, f0_enclosed_segs);
	check(!proj_enc.empty(), "Floor 0 wall directly along balcony lip does not blind atrium");
	bool sees_far_atrium = false;
	for (const auto &p : proj_enc) {
		if (ttvis::point_in_polygon_2d({ 0.0, -1.5 }, p, false, 1e-5)) {
			sees_far_atrium = true;
			break;
		}
	}
	check(sees_far_atrium, "balcony observer over enclosed Floor 0 room sees atrium below");

	// 3c. MUST-FIX #3 regression: exact corner-ray wedge boundary (PI/2, 3*PI/2, 0, PI) in
	//     raster_light_pools_rect for both mirrored orientations (near-first & far-first wedges).
	for (int mirror = 0; mirror < 2; ++mirror) {
		std::vector<ttvis::Seg2d> corner_segs;
		if (mirror == 0) {
			// Wall extending to -X ending at x = 0.0 (corner exactly on th = PI/2 ray from origin).
			corner_segs.push_back({ { -6.0, 1.0 }, { 0.0, 1.0 } });
			// Wall extending to +Y ending at z = 0.0 (corner exactly on th = 0 ray from origin).
			corner_segs.push_back({ { 1.0, 0.0 }, { 1.0, 6.0 } });
		} else {
			// Mirrored wall extending to +X ending at x = 0.0 (reverses wedge order at th = PI/2).
			corner_segs.push_back({ { 0.0, 1.0 }, { 6.0, 1.0 } });
			// Mirrored wall extending to -Y ending at z = 0.0 (reverses wedge order at th = 0).
			corner_segs.push_back({ { 1.0, -6.0 }, { 1.0, 0.0 } });
		}
		std::vector<ttvis::LightSource2d> clights(1);
		// Place light on exact texel center (0.125, 0.125) shifted to (0.0, 0.0) with origin -4.125
		// so texel (16, j) has px == 0.0 exactly (th == PI/2!) and texel (i, 16) has pz == 0.0 (th == 0!).
		clights[0].x = 0.0;
		clights[0].z = 0.0;
		clights[0].radius = 6.0;
		clights[0].strength = 1.0f;
		std::vector<uint8_t> crgba;
		ttvis::raster_light_pools_rect(33, 33, -4.125, -4.125, 0.25, 0, 0, 33, 33, clights,
				corner_segs, {}, crgba, 0.0, 0.1);
		// Texel (16, 24) -> (0.0, 2.0): exact th = PI/2 ray past corner (0.0, 1.0)!
		// Texel (24, 16) -> (2.0, 0.0): exact th = 0 ray past corner (1.0, 0.0)!
		check(crgba[static_cast<size_t>((24 * 33 + 16) * 4 + 3)] == 0,
				"exact PI/2 corner ray behind wall stays strictly 0 in both wedge orders");
		check(crgba[static_cast<size_t>((16 * 33 + 24) * 4 + 3)] == 0,
				"exact 0-rad corner ray behind wall stays strictly 0 in both wedge orders");
		// Also verify EVERY texel where test_los_2d is false has strictly 0 alpha.
		for (int32_t j = 0; j < 33; ++j) {
			const double pz = -4.125 + (j + 0.5) * 0.25;
			for (int32_t i = 0; i < 33; ++i) {
				const double px = -4.125 + (i + 0.5) * 0.25;
				if (!ttvis::test_los_2d({ 0.0, 0.0 }, { px, pz }, corner_segs)) {
					check(crgba[static_cast<size_t>((j * 33 + i) * 4 + 3)] == 0,
							"zero light leak behind corner wall");
				}
			}
		}
	}

	// 4. Bounds, interior_mask gating, NaN/Inf, overflow & strength-clamping safety guards.
	const double nan_v = std::numeric_limits<double>::quiet_NaN();
	const double inf_v = std::numeric_limits<double>::infinity();
	check(ttvis::compute_visibility_polygon_2d({ nan_v, 0.0 }, 10.0, room_segs).empty(),
			"NaN origin returns empty polygon");
	check(ttvis::compute_visibility_polygon_2d({ 0.0, 0.0 }, -5.0, room_segs).empty(),
			"negative radius returns empty polygon");
	check(!ttvis::test_los_2d({ nan_v, 0.0 }, { 1.0, 0.0 }, room_segs), "NaN LoS returns false");
	check(!ttvis::point_in_polygon_2d({ inf_v, 0.0 }, poly_open, true), "Inf point returns false");
	check(!ttvis::test_los_3d({ nan_v, 1.0, 0.0 }, { 0.0, 1.0, 0.0 }, walls, slabs).visible,
			"NaN 3D LoS returns not visible");
	check(ttvis::project_opening_visibility_2d(
				  { 0.0, 2.0, 0.0 }, 3.2, 0.0, 10.0, f1_vis, slab1.openings, f0_segs)
					.empty(),
			"eye below slab returns empty projection");

	// Interior mask gating & over-range light strength clamping (must never wrap uint8).
	std::vector<ttvis::LightSource2d> bright_lights(2);
	bright_lights[0].x = 0.0;
	bright_lights[0].z = 0.0;
	bright_lights[0].radius = 4.0;
	bright_lights[0].strength = 5.0f; // Over 1.0 -> clamped safely to 1.0
	bright_lights[0].r = -1.0f; // Negative channel -> clamped safely to 0.0
	bright_lights[0].g = 1.0f;
	bright_lights[0].b = 0.5f;
	bright_lights[0].clip_to_interior = true;
	bright_lights[1].x = nan_v; // Invalid light -> skipped safely
	std::vector<uint8_t> mask(16 * 16, 0);
	mask[8 * 16 + 8] = 255; // Single interior texel
	std::vector<uint8_t> small_rgba;
	ttvis::raster_light_pools_rect(16, 16, -2.0, -2.0, 0.25, -5, -5, 99, 99, bright_lights, {},
			mask, small_rgba, 0.2, 0.2);
	check(small_rgba.size() == 16 * 16 * 4, "raster allocates exact RGBA buffer");
	check(small_rgba[(8 * 16 + 8) * 4 + 3] > 200, "masked interior texel is lit without wrap");
	check(small_rgba[(8 * 16 + 8) * 4 + 0] == 0, "negative color channel clamped to 0");
	check(small_rgba[(8 * 16 + 9) * 4 + 3] == 0, "outdoor texel (mask=0) stays strictly 0");

	// Overflow grid dimensions are rejected cleanly without allocating.
	std::vector<uint8_t> bad_rgba;
	ttvis::raster_light_pools_rect(100000, 100000, 0.0, 0.0, 0.25, 0, 0, 10, 10, bright_lights, {},
			{}, bad_rgba, 0.2, 0.2);
	check(bad_rgba.empty(), "oversized grid rejected cleanly");

	// 5. Closed outline containment: a light strictly inside a closed outline is not stopped by
	//    it, while a simultaneous light outside that same outline IS stopped by its walls.
	{
		const std::vector<std::vector<ttvis::Vec2d>> hall_outlines = {
			{ { -3.0, -3.0 }, { 3.0, -3.0 }, { 3.0, 3.0 }, { -3.0, 3.0 } }
		};
		std::vector<ttvis::LightSource2d> two_lights(2);
		// Inside light (red): at (0, 0), radius 5 -> must light beyond the outline at (3.5, 0).
		two_lights[0].x = 0.0;
		two_lights[0].z = 0.0;
		two_lights[0].radius = 5.0;
		two_lights[0].r = 1.0f;
		two_lights[0].g = 0.0f;
		two_lights[0].b = 0.0f;
		two_lights[0].strength = 1.0f;
		// Outside light (blue): at (5.0, 0.0), radius 5 -> must NOT light inside the outline at
		// (1.5, 0.0), while lighting outside at (5.0, 0.0).
		two_lights[1].x = 5.0;
		two_lights[1].z = 0.0;
		two_lights[1].radius = 5.0;
		two_lights[1].r = 0.0f;
		two_lights[1].g = 0.0f;
		two_lights[1].b = 1.0f;
		two_lights[1].strength = 1.0f;

		std::vector<uint8_t> out_rgba;
		// Grid: 64x64 at 0.25 m covering [-8, 8) x [-8, 8).
		ttvis::raster_light_pools_rect(64, 64, -8.0, -8.0, 0.25, 0, 0, 64, 64, two_lights, {}, {},
				out_rgba, 0.2, 0.3, hall_outlines);
		// Inside outline at (1.625, 0.125) -> i=38, j=32: lit purely by inside red light (blue=0).
		const size_t at_in = static_cast<size_t>((32 * 64 + 38) * 4);
		check(out_rgba[at_in + 3] > 100, "inside light lights interior of containing outline");
		check(out_rgba[at_in + 0] == 255 && out_rgba[at_in + 2] == 0,
				"outside blue light blocked from entering closed outline");
		// Just outside outline at (3.625, 0.125) -> i=46, j=32: lit by BOTH red and blue lights.
		const size_t at_out = static_cast<size_t>((32 * 64 + 46) * 4);
		check(out_rgba[at_out + 0] > 10 && out_rgba[at_out + 2] > 10,
				"inside light shines past its own outline and blends with outside light");
	}

	// 6. Compact 1-bit explored polygon bitset rasterization: exact parity with point_in_polygon_2d,
	//    idempotency, OR-accumulation, and malformed-input guards.
	{
		const std::vector<ttvis::Vec2d> l_poly = {
			{ -4.0, -4.0 }, { 4.0, -4.0 }, { 4.0, -1.0 },
			{ -1.0, -1.0 }, { -1.0, 4.0 }, { -4.0, 4.0 }
		};
		std::vector<uint8_t> bits;
		const int64_t added1 = ttvis::raster_polygons_bitset(
				64, 64, -8.0, -8.0, 16.0, 16.0, { l_poly }, bits);
		check(bits.size() == (64 * 64 + 7) / 8, "bitset has exact packed byte count");
		check(added1 > 0, "bitset sets interior bits");
		const int64_t added_dup = ttvis::raster_polygons_bitset(
				64, 64, -8.0, -8.0, 16.0, 16.0, { l_poly }, bits);
		check(added_dup == 0, "re-rasterizing identical polygon sets 0 new bits");
		for (int32_t j = 0; j < 64; ++j) {
			const double pz = -8.0 + (j + 0.5) * (16.0 / 64.0);
			for (int32_t i = 0; i < 64; ++i) {
				const double px = -8.0 + (i + 0.5) * (16.0 / 64.0);
				const size_t idx = static_cast<size_t>(j * 64 + i);
				const bool bit_on = (bits[idx >> 3] & (1u << (idx & 7u))) != 0u;
				const bool pip = ttvis::point_in_polygon_2d({ px, pz }, l_poly, false, 1e-9);
				check(bit_on == pip, "bitset matches exact point_in_polygon_2d on concave L-shape");
			}
		}
		std::vector<uint8_t> bad_bits;
		check(ttvis::raster_polygons_bitset(100000, 100000, 0.0, 0.0, 10.0, 10.0, { l_poly },
					  bad_bits) == 0 && bad_bits.empty(),
				"oversized bitset rejected cleanly");
	}

	std::printf("[PASS] visibility_core (228-seg sweep=%.3f ms, rays=%d leaks=0, 3D balcony LoS + "
				"light-pool + outlines + bitset + safety)\n",
			sweep_ms, rays_tested);
}

static void test_terra_tile_hash() {
	// Non-multiple-of-128 grid exercises partial edge tiles along both X and Y.
	terra::Grid g;
	g.init(263, 259, 32.75, 32.25);
	check(terra::TILE == 128 && terra::MAX_GRID_SIDE == 8193, "TILE == 128 and MAX_GRID_SIDE == 8193");
	check(g.tx == 3 && g.ty == 3 && g.ntiles() == 9, "3x3 tile grid for 263x259");
	// Verify 512 m @ 0.25 m (doc=2049, derive=4097) stays at 33x33 = 1,089 layers (<= 2,048 cap).
	terra::Grid g512;
	g512.init(4097, 4097, 512.0, 512.0);
	check(g512.tx == 33 && g512.ty == 33 && g512.ntiles() == 1089, "512m derive grid is 33x33 = 1089 tiles");
	std::vector<float> arr(size_t(g.w) * size_t(g.h), 0.0f);
	for (int j = 0; j < g.h; j++) {
		for (int i = 0; i < g.w; i++) {
			arr[size_t(j) * size_t(g.w) + size_t(i)] = float(i * 3 - j * 5) * 0.125f;
		}
	}
	const uint8_t *bytes = reinterpret_cast<const uint8_t *>(arr.data());
	const uint64_t ref0 = terra::TileHasher::full(bytes, 4, g);

	terra::TileHasher hasher;
	hasher.reset(g.ntiles());
	std::atomic<bool> cancel{ false };
	uint64_t h0 = 0;
	check(hasher.update(bytes, 4, g, cancel, h0), "initial update completes");
	check(h0 == ref0, "initial incremental hash equals full reference");
	check(hasher.dirty_count() == 0, "all tiles clean after update");

	// Mutate a single sample inside an interior tile and a sample on the partial right-bottom edge tile.
	arr[size_t(10) * size_t(g.w) + 12] += 0.5f;
	hasher.mark_sample(g, 12, 10);
	arr[size_t(g.h - 1) * size_t(g.w) + size_t(g.w - 1)] -= 1.25f;
	hasher.mark_sample(g, g.w - 1, g.h - 1);
	check(hasher.dirty_count() == 2, "only 2 tiles dirtied");

	// Verify cancellation leaves dirty tiles intact and a subsequent non-canceled update matches full().
	cancel.store(true);
	uint64_t h_canceled = 0;
	check(!hasher.update(bytes, 4, g, cancel, h_canceled), "canceled update returns false");
	cancel.store(false);
	uint64_t h1 = 0;
	check(hasher.update(bytes, 4, g, cancel, h1), "resumed update completes");
	const uint64_t ref1 = terra::TileHasher::full(bytes, 4, g);
	check(h1 == ref1 && h1 != ref0, "incremental update after cancel equals full reference");

	// Revert both samples and confirm hash returns to ref0.
	arr[size_t(10) * size_t(g.w) + 12] -= 0.5f;
	hasher.mark_sample(g, 12, 10);
	arr[size_t(g.h - 1) * size_t(g.w) + size_t(g.w - 1)] += 1.25f;
	hasher.mark_sample(g, g.w - 1, g.h - 1);
	uint64_t h2 = 0;
	check(hasher.update(bytes, 4, g, cancel, h2), "revert update completes");
	check(h2 == ref0, "reverted incremental hash returns to initial digest");

	std::printf("[PASS] terra_tile_hash (9-tile partial-edge + cancel-safe incremental == full)\n");
}

static void test_terra_ramp_and_cliff() {
	const terra::KindDef *ramp_def = terra::kind_def(terra::KIND_RAMP);
	const terra::KindDef *cliff_def = terra::kind_def(terra::KIND_CLIFF);
	check(ramp_def != nullptr && std::strcmp(ramp_def->name, "ramp") == 0, "kind 21 is ramp");
	check(cliff_def != nullptr && std::strcmp(cliff_def->name, "cliff") == 0, "kind 22 is cliff");
	check(ramp_def->stage == terra::STAGE_COMPOSE && ramp_def->header == 9 && ramp_def->stride == 0,
			"ramp KindDef layout");
	check(cliff_def->stage == terra::STAGE_COMPOSE && cliff_def->header == 6 && cliff_def->stride == 2,
			"cliff KindDef layout");

	// Use a 257x257 grid (32m x 32m, 0.125m step) spanning 2x2 TILE=128 seams across the origin.
	terra::Grid g;
	g.init(257, 257, 32.0, 32.0);
	check(g.tx == 3 && g.ty == 3, "grid spans TILE=128 seams");

	const terra::KindDef *plane_def = terra::kind_def(0);
	terra::Prim base;
	base.id = 1;
	base.type = 0;
	base.d = { 1.0f, 0.0f, 0.0f };

	// Ramp crossing the TILE=128 seam at x=0 (i=128), linear and S-curve comparison.
	terra::Prim ramp_lin;
	ramp_lin.id = 2;
	ramp_lin.type = terra::KIND_RAMP;
	ramp_lin.d = { -6.0f, 0.0f, 1.0f, 6.0f, 0.0f, 5.0f, 3.0f, 2.0f, 0.0f };

	terra::Prim ramp_sc = ramp_lin;
	ramp_sc.id = 3;
	ramp_sc.d[8] = 1.0f;

	// Cliff spline crossing TILE=128 seams at x=0 and z=0.
	terra::Prim cliff_pos;
	cliff_pos.id = 4;
	cliff_pos.type = terra::KIND_CLIFF;
	cliff_pos.d = { 5.0f, 3.5f, 5.0f, 1.0f, 0.8f, 0.6f, -8.0f, -6.0f, 0.0f, 0.0f, 8.0f, 6.0f };

	terra::Prim cliff_neg = cliff_pos;
	cliff_neg.id = 5;
	cliff_neg.d[3] = -1.0f;

	auto eval_all_and_tiles = [&](const std::vector<const terra::Prim *> &prims,
									  const std::vector<const terra::KindDef *> &kinds,
									  std::vector<float> &full_h) {
		std::vector<terra::Rect> bounds;
		for (size_t k = 0; k < prims.size(); ++k) {
			double x0 = 0, z0 = 0, x1 = 0, z1 = 0;
			if (kinds[k]->bounds(*prims[k], x0, z0, x1, z1)) {
				bounds.push_back(g.rect_world(x0, z0, x1, z1));
			} else {
				bounds.push_back(g.all());
			}
		}
		const size_t n = size_t(g.w) * size_t(g.h);
		full_h.assign(n, 0.0f);
		std::vector<float> full_sw(n, 0.0f);
		terra::StampOut full_out{ full_h.data(), full_sw.data(), nullptr, nullptr, nullptr };
		terra::stamp_rect(prims, kinds, bounds, g, g.all(), full_out);

		std::vector<float> tiled_h(n, 0.0f);
		std::vector<float> tiled_sw(n, 0.0f);
		terra::StampOut tiled_out{ tiled_h.data(), tiled_sw.data(), nullptr, nullptr, nullptr };
		for (int t = 0; t < g.ntiles(); ++t) {
			terra::stamp_rect(prims, kinds, bounds, g, g.tile_rect(t), tiled_out);
		}
		check(std::memcmp(full_h.data(), tiled_h.data(), n * sizeof(float)) == 0,
				"tile-by-tile TILE=128 compose equals full-map compose bit-for-bit");
	};

	std::vector<float> h_lin, h_sc, h_cpos, h_cneg, h_cnarrow;
	eval_all_and_tiles({ &base, &ramp_lin }, { plane_def, ramp_def }, h_lin);
	eval_all_and_tiles({ &base, &ramp_sc }, { plane_def, ramp_def }, h_sc);
	eval_all_and_tiles({ &base, &cliff_pos }, { plane_def, cliff_def }, h_cpos);
	eval_all_and_tiles({ &base, &cliff_neg }, { plane_def, cliff_def }, h_cneg);

	// Narrow cliff (wid = 0.5 m < 0.35 / 0.55 ~= 0.6364 m): must never trip std::clamp hi < lo UB.
	terra::Prim cliff_narrow = cliff_pos;
	cliff_narrow.id = 6;
	cliff_narrow.d[2] = 0.5f;
	eval_all_and_tiles({ &base, &cliff_narrow }, { plane_def, cliff_def }, h_cnarrow);

	// Check ramp endpoints, midpoint, and linear vs S-curve quarter-point difference.
	auto at = [&](const std::vector<float> &h, double wx, double wz) -> float {
		return g.bilinear(h.data(), wx, wz);
	};
	check(std::fabs(at(h_lin, -6.0, 0.0) - 1.0f) < 1e-4f, "linear ramp start == y0");
	check(std::fabs(at(h_lin, 0.0, 0.0) - 3.0f) < 1e-4f, "linear ramp mid == (y0+y1)/2");
	check(std::fabs(at(h_lin, 6.0, 0.0) - 5.0f) < 1e-4f, "linear ramp end == y1");
	check(std::fabs(at(h_lin, -3.0, 0.0) - 2.0f) < 1e-4f, "linear ramp quarter == 2.0");
	// S-curve at u=0.25: 3*(0.25)^2 - 2*(0.25)^3 = 0.15625 -> 1 + 4*0.15625 = 1.625.
	check(std::fabs(at(h_sc, -3.0, 0.0) - 1.625f) < 1e-4f, "S-curve ramp quarter == 1.625");
	check(std::fabs(at(h_lin, 0.0, 1.0) - 3.0f) < 1e-4f, "ramp flat cross-section inside width");

	// Check cliff drop-side flip across the diagonal (-8,-6)->(8,6): left normal is (-0.6, +0.8).
	const double nx = -0.6, nz = 0.8;
	const float cpos_left = at(h_cpos, 2.5 * nx, 2.5 * nz);
	const float cpos_right = at(h_cpos, -2.5 * nx, -2.5 * nz);
	const float cneg_left = at(h_cneg, 2.5 * nx, 2.5 * nz);
	const float cneg_right = at(h_cneg, -2.5 * nx, -2.5 * nz);
	check(cpos_right > 4.8f && cpos_left < 2.2f, "cliff drop_side=+1 drops left, holds right");
	check(cneg_left > 4.8f && cneg_right < 2.2f, "cliff drop_side=-1 flips drop side cleanly");
	// Check steep face slope >= tan(50 deg) ~= 1.192 at scarp midpoint.
	const float h_lip = at(h_cpos, 0.1 * nx, 0.1 * nz);
	const float h_face = at(h_cpos, 0.7 * nx, 0.7 * nz);
	const double face_slope = (double(h_lip) - double(h_face)) / 0.6;
	check(face_slope > 1.5, "cliff face slope triggers rock band (> 56 deg)");
	// Check concave scree foot: second difference along drop foot is positive.
	const float s0 = at(h_cpos, 1.3 * nx, 1.3 * nz);
	const float s1 = at(h_cpos, 1.8 * nx, 1.8 * nz);
	const float s2 = at(h_cpos, 2.3 * nx, 2.3 * nz);
	check((s0 - 2.0f * s1 + s2) > 0.01f, "cliff drop foot has concave scree curvature");

	std::printf("[PASS] terra_ramp_and_cliff (kind 21 + kind 22, TILE=128 seam bit-exact, "
				"slope=%.2f)\n",
			face_slope);
}

static void test_t2_falloff_stamps_and_erode() {
	const terra::KindDef *plane_def = terra::kind_def(0);
	const terra::KindDef *hill_def = terra::kind_def(1);
	const terra::KindDef *ridge_def = terra::kind_def(2);
	const terra::KindDef *stroke_def = terra::kind_def(3);
	const terra::KindDef *erode_def = terra::kind_def(terra::KIND_ERODE);
	check(erode_def != nullptr && std::strcmp(erode_def->name, "erode") == 0, "kind 23 is erode");
	check(erode_def->stage == terra::STAGE_COMPOSE && erode_def->header == 0 && erode_def->stride == 6,
			"erode KindDef layout");

	// 257x257 grid (32m x 32m, 0.125m step) spans TILE=128 seams across x=0 and z=0.
	terra::Grid g;
	g.init(257, 257, 32.0, 32.0);
	const size_t n = size_t(g.w) * size_t(g.h);

	auto eval_all_and_tiles = [&](const std::vector<const terra::Prim *> &prims,
									  const std::vector<const terra::KindDef *> &kinds,
									  std::vector<float> &full_h) {
		std::vector<terra::Rect> bounds;
		for (size_t k = 0; k < prims.size(); ++k) {
			double x0 = 0, z0 = 0, x1 = 0, z1 = 0;
			if (kinds[k]->bounds(*prims[k], x0, z0, x1, z1)) {
				bounds.push_back(g.rect_world(x0, z0, x1, z1));
			} else {
				bounds.push_back(g.all());
			}
		}
		full_h.assign(n, 0.0f);
		std::vector<float> full_sw(n, 0.0f);
		terra::StampOut full_out;
		full_out.H = full_h.data();
		full_out.SW = full_sw.data();
		terra::stamp_rect(prims, kinds, bounds, g, g.all(), full_out);

		std::vector<float> tiled_h(n, 0.0f);
		std::vector<float> tiled_sw(n, 0.0f);
		terra::StampOut tiled_out;
		tiled_out.H = tiled_h.data();
		tiled_out.SW = tiled_sw.data();
		for (int t = 0; t < g.ntiles(); ++t) {
			terra::stamp_rect(prims, kinds, bounds, g, g.tile_rect(t), tiled_out);
		}
		check(std::memcmp(full_h.data(), tiled_h.data(), n * sizeof(float)) == 0,
				"T2 tile-by-tile TILE=128 compose equals full-map compose bit-for-bit");
	};
	auto at = [&](const std::vector<float> &h, double wx, double wz) -> float {
		return g.bilinear(h.data(), wx, wz);
	};

	// 1. Brush falloff profiles (Soft/Dome/Plateau/Sharp) & deterministic FBM noise.
	terra::Prim s_soft, s_dome, s_plat, s_sharp, s_noise, s_noise2;
	s_soft.id = 10;
	s_soft.type = 3;
	s_soft.d = { 0.0f, 0.0f, 4.0f, 2.0f, 0.0f }; // mode=0, falloff=0 (Soft), noise=0
	s_dome = s_soft;
	s_dome.id = 11;
	s_dome.d[4] = float(0 | (1 << 2)); // Dome
	s_plat = s_soft;
	s_plat.id = 12;
	s_plat.d[4] = float(0 | (2 << 2)); // Plateau
	s_sharp = s_soft;
	s_sharp.id = 13;
	s_sharp.d[4] = float(0 | (3 << 2)); // Sharp
	s_noise = s_soft;
	s_noise.id = 14;
	s_noise.d[4] = float(0 | (0 << 2) | (80 << 4) | (7 << 11)); // Soft + 80% noise + seed 7
	s_noise2 = s_soft;
	s_noise2.id = 15;
	s_noise2.d[4] = float(0 | (0 << 2) | (80 << 4) | (19 << 11)); // different seed

	std::vector<float> h_soft, h_dome, h_plat, h_sharp, h_noise, h_noise2;
	eval_all_and_tiles({ &s_soft }, { stroke_def }, h_soft);
	eval_all_and_tiles({ &s_dome }, { stroke_def }, h_dome);
	eval_all_and_tiles({ &s_plat }, { stroke_def }, h_plat);
	eval_all_and_tiles({ &s_sharp }, { stroke_def }, h_sharp);
	eval_all_and_tiles({ &s_noise }, { stroke_def }, h_noise);
	eval_all_and_tiles({ &s_noise2 }, { stroke_def }, h_noise2);

	// At mid-radius r=2.0 (t=0.5): Plateau=2.0 > Dome=1.732 > Soft=1.125 > Sharp=0.5.
	check(std::fabs(at(h_plat, 2.0, 0.0) - 2.0f) < 1e-4f, "Plateau flat at t=0.5");
	check(at(h_dome, 2.0, 0.0) > at(h_soft, 2.0, 0.0) + 0.4f, "Dome fuller than Soft at t=0.5");
	check(at(h_soft, 2.0, 0.0) > at(h_sharp, 2.0, 0.0) + 0.4f, "Sharp tighter than Soft at t=0.5");
	check(std::memcmp(h_noise.data(), h_soft.data(), n * sizeof(float)) != 0, "Noise modulates height");
	check(std::memcmp(h_noise.data(), h_noise2.data(), n * sizeof(float)) != 0, "Noise seed changes pattern");

	// 2. Landform Stamp profiles (Knoll, Mesa, Crater, Ridge, Ravine) across TILE=128 seams.
	terra::Prim knoll{ 20, 1, { 0.0f, 0.0f, 4.0f, 6.0f, 2.0f } };
	terra::Prim mesa{ 21, 1, { 0.0f, 0.0f, 4.0f, 6.0f, -1.0f } };
	terra::Prim crater{ 22, 1, { 0.0f, 0.0f, 4.0f, 6.0f, -2.0f } };
	terra::Prim crest{ 23, 2, { 4.0f, 4.0f, -1.0f, -6.0f, 0.0f, 6.0f, 0.0f } };
	terra::Prim ravine{ 24, 2, { -4.0f, 4.0f, -2.0f, -6.0f, 0.0f, 6.0f, 0.0f } };
	std::vector<float> h_knoll, h_mesa, h_crater, h_crest, h_ravine;
	eval_all_and_tiles({ &knoll }, { hill_def }, h_knoll);
	eval_all_and_tiles({ &mesa }, { hill_def }, h_mesa);
	eval_all_and_tiles({ &crater }, { hill_def }, h_crater);
	eval_all_and_tiles({ &crest }, { ridge_def }, h_crest);
	eval_all_and_tiles({ &ravine }, { ridge_def }, h_ravine);

	check(std::fabs(at(h_knoll, 0.0, 0.0) - 4.0f) < 1e-4f, "Knoll summit == height");
	check(std::fabs(at(h_mesa, 0.0, 0.0) - 4.0f) < 1e-4f && std::fabs(at(h_mesa, 3.0, 0.0) - 4.0f) < 1e-4f,
			"Mesa holds flat plateau top to 50% radius");
	check(at(h_crater, 0.0, 0.0) < -3.9f && at(h_crater, 4.32, 0.0) > 1.1f,
			"Crater depresses bowl and raises ejecta rim");
	check(std::fabs(at(h_crest, 0.0, 0.0) - 4.0f) < 1e-4f && at(h_crest, 0.0, 2.0) < 1.6f,
			"Crested ridge sharp peak");
	check(std::fabs(at(h_ravine, 0.0, 0.0) + 4.0f) < 1e-4f && std::fabs(at(h_ravine, 0.0, 1.0) + 4.0f) < 1e-4f,
			"Ravine carves flat canyon floor");

	// 3. Kind 23 Erosion (thermal talus + hydraulic rills) across TILE=128 seams + timing < 1 ms.
	terra::Prim base{ 30, 0, { 1.0f, 0.0f, 0.0f } };
	// Steep Mesa centered on origin (TILE=128 seam), then eroded across its scarp edge!
	terra::Prim steep_mesa{ 31, 1, { 0.0f, 0.0f, 5.0f, 5.0f, -1.0f } };
	terra::Prim erode_th{ 32, terra::KIND_ERODE, { 0.0f, 0.0f, 4.0f, 1.5f, 36.0f, 0.0f, 3.5f, 0.0f, 3.5f, 1.5f, 36.0f, 0.0f } };
	terra::Prim erode_hy{ 33, terra::KIND_ERODE, { 0.0f, 0.0f, 4.0f, 1.5f, 36.0f, 0.8f, 3.5f, 0.0f, 3.5f, 1.5f, 36.0f, 0.8f } };
	// Extreme-bound edge case for libc++ hardening (zero/negative/huge clamps).
	terra::Prim erode_edge{ 34, terra::KIND_ERODE, { 0.0f, 0.0f, 2.0f, 99.0f, 5.0f, 5.0f } };

	std::vector<float> h_pre, h_eth, h_ehy, h_edge;
	eval_all_and_tiles({ &base, &steep_mesa }, { plane_def, hill_def }, h_pre);
	eval_all_and_tiles({ &base, &steep_mesa, &erode_th }, { plane_def, hill_def, erode_def }, h_eth);
	eval_all_and_tiles({ &base, &steep_mesa, &erode_hy }, { plane_def, hill_def, erode_def }, h_ehy);
	eval_all_and_tiles({ &base, &steep_mesa, &erode_edge }, { plane_def, hill_def, erode_def }, h_edge);

	// Verify thermal relaxation lowers cliff crest and raises scree toe (mass conservation + softening).
	check(std::memcmp(h_eth.data(), h_pre.data(), n * sizeof(float)) != 0, "Thermal erosion modifies steep cliff");
	check(std::memcmp(h_ehy.data(), h_eth.data(), n * sizeof(float)) != 0, "Hydraulic rills add distinct carving");
	double sum_pre = 0.0, sum_th = 0.0;
	for (size_t i = 0; i < n; ++i) {
		check(std::isfinite(h_eth[i]) && std::isfinite(h_ehy[i]) && std::isfinite(h_edge[i]), "eroded heights finite");
		sum_pre += double(h_pre[i]);
		sum_th += double(h_eth[i]);
	}
	check(std::fabs(sum_th - sum_pre) < 0.05, "Pure thermal erosion conserves volume");

	// Benchmark single 4 m brush window (64x64 derive samples) — must be < 1.0 ms.
	terra::Prim erode_bench{ 35, terra::KIND_ERODE, { 3.5f, 0.0f, 3.5f, 1.2f, 36.0f, 0.5f } };
	std::vector<float> h_bench = h_pre;
	terra::StampOut bout;
	bout.H = h_bench.data();
	double bx0, bz0, bx1, bz1;
	erode_def->bounds(erode_bench, bx0, bz0, bx1, bz1);
	const terra::Rect brect = g.rect_world(bx0, bz0, bx1, bz1);
	double best_ms = 1e9;
	for (int iter = 0; iter < 5; ++iter) {
		h_bench = h_pre;
		auto t0 = std::chrono::steady_clock::now();
		erode_def->apply(erode_bench, g, brect, bout);
		auto t1 = std::chrono::steady_clock::now();
		const double ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
		if (ms < best_ms) {
			best_ms = ms;
		}
	}
#if defined(__SANITIZE_ADDRESS__) || defined(__SANITIZE_UNDEFINED__)
	constexpr double ERODE_BUDGET_MS = 10.0;
#elif defined(__has_feature)
#if __has_feature(address_sanitizer) || __has_feature(undefined_behavior_sanitizer)
	constexpr double ERODE_BUDGET_MS = 10.0;
#else
	constexpr double ERODE_BUDGET_MS = 1.0;
#endif
#else
	constexpr double ERODE_BUDGET_MS = 1.0;
#endif
	check(best_ms < ERODE_BUDGET_MS, "Erosion 3.5m brush window runs under budget");

	// 4. Hostile float regression suite (NaN, +-Inf, 1e20f mode/coord overflow, zero grid steps).
	// Verified cleanly under ASan + UBSan + libc++ extensive hardening.
	const float qnan = std::numeric_limits<float>::quiet_NaN();
	const float pinf = std::numeric_limits<float>::infinity();
	const float ninf = -std::numeric_limits<float>::infinity();
	std::vector<float> h_hostile(n, 1.0f);
	std::vector<float> sw_hostile(n, 0.0f);
	terra::StampOut hout;
	hout.H = h_hostile.data();
	hout.SW = sw_hostile.data();

	const std::vector<terra::Prim> hostile_strokes = {
		{ 40, 3, { 0.0f, 0.0f, 2.0f, 1.0f, 1e20f } },
		{ 41, 3, { 0.0f, 0.0f, 2.0f, 1.0f, -1e20f } },
		{ 42, 3, { 0.0f, 0.0f, qnan, 1.0f, 0.0f } },
		{ 43, 3, { qnan, 0.0f, 2.0f, 1.0f, 0.0f } },
		{ 44, 3, { 0.0f, 0.0f, 2.0f, pinf, qnan } },
		{ 45, 3, { 1e20f, 0.0f, 1e20f, 1.0f, 0.0f } },
	};
	for (const terra::Prim &hp : hostile_strokes) {
		double x0, z0, x1, z1;
		stroke_def->bounds(hp, x0, z0, x1, z1);
		stroke_def->apply(hp, g, g.all(), hout);
	}

	const std::vector<terra::Prim> hostile_erodes = {
		{ 50, terra::KIND_ERODE, { 0.0f, 0.0f, qnan, 1.0f, 36.0f, 0.5f } },
		{ 51, terra::KIND_ERODE, { 0.0f, 0.0f, 3.0f, qnan, 36.0f, 0.5f } },
		{ 52, terra::KIND_ERODE, { 0.0f, 0.0f, 3.0f, 1.0f, qnan, 0.5f } },
		{ 53, terra::KIND_ERODE, { 0.0f, 0.0f, 3.0f, 1.0f, 36.0f, pinf } },
		{ 54, terra::KIND_ERODE, { ninf, pinf, 3.0f, 1.0f, 36.0f, 0.5f } },
		{ 55, terra::KIND_ERODE, { 1e20f, 0.0f, 1e20f, 1.0f, 36.0f, 0.5f } },
	};
	for (const terra::Prim &hp : hostile_erodes) {
		double x0, z0, x1, z1;
		erode_def->bounds(hp, x0, z0, x1, z1);
		erode_def->apply(hp, g, g.all(), hout);
	}

	const std::vector<terra::Prim> hostile_hills = {
		{ 60, 1, { 0.0f, 0.0f, 3.0f, qnan, 2.0f } },
		{ 61, 1, { qnan, 0.0f, 3.0f, 4.0f, -1.0f } },
		{ 62, 1, { 0.0f, 0.0f, pinf, 4.0f, -2.0f } },
		{ 63, 1, { 0.0f, 0.0f, 3.0f, 4.0f, qnan } },
		{ 64, 1, { 1e20f, 0.0f, 3.0f, 1e20f, -1.0f } },
	};
	for (const terra::Prim &hp : hostile_hills) {
		double x0, z0, x1, z1;
		hill_def->bounds(hp, x0, z0, x1, z1);
		hill_def->apply(hp, g, g.all(), hout);
	}

	const std::vector<terra::Prim> hostile_ridges = {
		{ 70, 2, { 3.0f, qnan, -1.0f, -2.0f, 0.0f, 2.0f, 0.0f } },
		{ 71, 2, { 3.0f, 2.0f, qnan, -2.0f, 0.0f, 2.0f, 0.0f } },
		{ 72, 2, { pinf, 2.0f, -2.0f, -2.0f, 0.0f, 2.0f, 0.0f } },
		{ 73, 2, { 3.0f, 2.0f, -2.0f, qnan, 0.0f, 2.0f, ninf } },
	};
	for (const terra::Prim &hp : hostile_ridges) {
		double x0, z0, x1, z1;
		ridge_def->bounds(hp, x0, z0, x1, z1);
		ridge_def->apply(hp, g, g.all(), hout);
	}

	// Degenerate zero grid spacing must no-op cleanly with zero div-by-zero.
	terra::Grid bad_g = g;
	bad_g.sx = 0.0;
	bad_g.sz = 0.0;
	erode_def->apply(erode_bench, bad_g, g.all(), hout);
	stroke_def->apply(s_soft, bad_g, g.all(), hout);
	hill_def->apply(mesa, bad_g, g.all(), hout);
	ridge_def->apply(ravine, bad_g, g.all(), hout);
	check(g.rect_world(qnan, 0.0, 1.0, 1.0).empty(), "rect_world rejects NaN");
	check(g.rect_world(ninf, 0.0, pinf, 1.0).empty(), "rect_world rejects Inf");
	for (size_t i = 0; i < n; ++i) {
		check(std::isfinite(h_hostile[i]) && std::isfinite(sw_hostile[i]),
				"hostile inputs never corrupt heights or smooth weights with NaN/Inf");
	}

	std::printf("[PASS] t2_falloff_stamps_erode (falloff+FBM, 5 stamps, kind 23 TILE=128 bit-exact, "
				"hostile NaN/Inf/1e20f safe, erode=%.3f ms)\n",
			best_ms);
}

int main() {
	test_terra_math_and_sha256();
	test_terra_kinds_and_compose_and_fields();
	test_terra_hole_core();
	test_terra_ramp_and_cliff();
	test_t2_falloff_stamps_and_erode();
	test_terra_tile_hash();
	test_manner_fit_core();
	test_fastnoiselite();
	test_visibility_core();
	std::printf("ALL STANDALONE PURE C++17 CORE TESTS PASSED.\n");
	return 0;
}
