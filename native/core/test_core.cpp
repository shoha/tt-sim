// Standalone pure C++17 unit runner for tt-sim's godot_cpp-free native core (libttcore.a).
// Built and executed completely outside Godot with plain clang++/g++ and zero godot-cpp headers.
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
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
#include "terrain_fields.h"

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

int main() {
	test_terra_math_and_sha256();
	test_terra_kinds_and_compose_and_fields();
	test_terra_hole_core();
	test_manner_fit_core();
	test_fastnoiselite();
	std::printf("ALL STANDALONE PURE C++17 CORE TESTS PASSED.\n");
	return 0;
}
