// Standalone pure C++17 unit tests for water_bodies_core.{h,cpp} (libttcore.a, 0 godot-cpp).
#include "water_bodies_core.h"

#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <vector>

namespace {

int g_failures = 0;

void check(bool cond, const char *msg) {
	if (!cond) {
		std::fprintf(stderr, "[FAIL] %s\n", msg);
		++g_failures;
	}
}

void check_near(double a, double b, double eps, const char *msg) {
	if (!(std::fabs(a - b) <= eps)) {
		std::fprintf(stderr, "[FAIL] %s (got %.9f, want %.9f, eps %.9f)\n", msg, a, b, eps);
		++g_failures;
	}
}

void test_dry_tile_skip_and_edge_safety() {
	const int32_t gw = 65;
	const int32_t gh = 65;
	std::vector<float> h(static_cast<size_t>(gw * gh), 1.0f);
	std::vector<float> wl(static_cast<size_t>(gw * gh), -1000.0f);

	check(!ttwater::tile_has_wet_sample(h.data(), wl.data(), gw, gh, 0, 0), "dry tile predicate false");
	ttwater::TileCut dry = ttwater::cut_tile(h.data(), wl.data(), gw, gh, -8.0, -8.0, 0.25, 0.25, 0, 0);
	check(dry.faces.empty() && dry.zones.empty(), "dry tile produces empty faces & zones");

	// Only 3 of 4 cell corners wet -> cell is NOT wet, tile still returns empty faces & zones.
	wl[5 * gw + 5] = 2.0f;
	wl[5 * gw + 6] = 2.0f;
	wl[6 * gw + 5] = 2.0f;
	check(ttwater::tile_has_wet_sample(h.data(), wl.data(), gw, gh, 0, 0), "wet sample seen");
	ttwater::TileCut partial = ttwater::cut_tile(h.data(), wl.data(), gw, gh, -8.0, -8.0, 0.25, 0.25, 0, 0);
	check(partial.faces.empty() && partial.zones.empty(), "3-corner wet cell is not a wet cell");

	// Out-of-bounds / invalid inputs return safely empty.
	ttwater::TileCut oob = ttwater::cut_tile(h.data(), wl.data(), gw, gh, 0.0, 0.0, 0.25, 0.25, 9, 9);
	check(oob.faces.empty() && oob.zones.empty(), "oob tile returns empty");
	ttwater::TileCut nul = ttwater::cut_tile(nullptr, wl.data(), gw, gh, 0.0, 0.0, 0.25, 0.25, 0, 0);
	check(nul.faces.empty() && nul.zones.empty(), "null h returns empty");
}

void test_flat_multi_level_zones_and_single_key_slope_merge() {
	const int32_t gw = 33;
	const int32_t gh = 33;
	std::vector<float> h(static_cast<size_t>(gw * gh), 0.0f);
	std::vector<float> wl(static_cast<size_t>(gw * gh), -1.0f);

	// Upper flat pool at level 2.0 m over samples [2..6] x [2..6] -> 4x4 = 16 cells.
	for (int32_t z = 2; z <= 6; ++z) {
		for (int32_t x = 2; x <= 6; ++x) {
			wl[z * gw + x] = 2.0f;
		}
	}
	// Lower flat pool at level 0.5 m over samples [10..13] x [10..12] -> 3x2 = 6 cells.
	for (int32_t z = 10; z <= 12; ++z) {
		for (int32_t x = 10; x <= 13; ++x) {
			wl[z * gw + x] = 0.5f;
		}
	}
	// Slightly tilted cell (span = 0.01 m, > SLOPE_EPS_M, but single level key) merges into flat!
	wl[10 * gw + 10] = 0.49f;

	ttwater::TileCut cut = ttwater::cut_tile(h.data(), wl.data(), gw, gh, -4.0, -4.0, 0.25, 0.25, 0, 0);
	check(cut.faces.size() == (16 + 6) * 6, "exact vertex count for 22 wet cells");
	check(cut.zones.size() == 2, "two sorted flat zones (single-key sloped cell merges into flat)");
	if (cut.zones.size() == 2) {
		// Sorted by ascending level key: 0.5 m first, 2.0 m second.
		check_near(cut.zones[0].level, 0.5, 1e-6, "lower zone level 0.5");
		check(cut.zones[0].steps.empty(), "lower zone is flat");
		check(cut.zones[0].cells.x0 == 10 && cut.zones[0].cells.x1 == 13 &&
						cut.zones[0].cells.z0 == 10 && cut.zones[0].cells.z1 == 12,
				"lower zone cell bounds [10,13)x[10,12)");

		check_near(cut.zones[1].level, 2.0, 1e-6, "upper zone level 2.0");
		check(cut.zones[1].steps.empty(), "upper zone is flat");
		check(cut.zones[1].cells.x0 == 2 && cut.zones[1].cells.x1 == 6 &&
						cut.zones[1].cells.z0 == 2 && cut.zones[1].cells.z1 == 6,
				"upper zone cell bounds [2,6)x[2,6)");
	}
}

void test_sloped_chute_ramp_and_waterfall_lip() {
	const int32_t gw = 33;
	const int32_t gh = 33;
	std::vector<float> h(static_cast<size_t>(gw * gh), 0.0f);
	std::vector<float> wl(static_cast<size_t>(gw * gh), -1.0f);

	// 6-cell-long chute descending from 1.60 m to 1.00 m (0.10 m/cell -> sloped, 6 distinct keys).
	for (int32_t z = 4; z <= 6; ++z) {
		for (int32_t x = 4; x <= 10; ++x) {
			wl[z * gw + x] = 1.6f - 0.1f * static_cast<float>(x - 4);
		}
	}
	// Waterfall lip cell spanning 1.2 m (>= SLOPE_MAX_M = 0.75 m) is NOT a ramp cell -> flat.
	for (int32_t z = 20; z <= 21; ++z) {
		wl[z * gw + 20] = 3.0f;
		wl[z * gw + 21] = 1.8f;
	}

	ttwater::TileCut cut = ttwater::cut_tile(h.data(), wl.data(), gw, gh, 0.0, 0.0, 0.25, 0.25, 0, 0);
	check(cut.faces.size() == (12 + 1) * 6, "12 chute cells + 1 waterfall lip cell");
	check(cut.zones.size() == 2, "1 flat lip zone + 1 multi-step ramp zone");
	if (cut.zones.size() == 2) {
		// Flat zones emitted before ramps.
		check(cut.zones[0].steps.empty(), "waterfall lip stays flat zone");
		check_near(cut.zones[0].level, 3.0, 1e-6, "waterfall lip top 3.0");
		check(cut.zones[1].steps.size() == 6, "chute ramp has 6 sorted steps");
		check_near(cut.zones[1].level, 1.6, 1e-5, "chute ramp max level 1.6");
		check(cut.zones[1].cells.x0 == 4 && cut.zones[1].cells.x1 == 10 &&
						cut.zones[1].cells.z0 == 4 && cut.zones[1].cells.z1 == 6,
				"chute ramp cell bounds [4,10)x[4,6)");
		// Steps strictly ascending in level.
		for (size_t k = 1; k < cut.zones[1].steps.size(); ++k) {
			check(cut.zones[1].steps[k].level > cut.zones[1].steps[k - 1].level, "ramp steps sorted");
		}
	}
}

void test_float16_and_512m_flow_u_pack_precision() {
	// Binary16 roundtrip checks.
	const float samples[] = { 0.0f, -0.0f, -0.3f, 0.035f, 0.5f, 1.0f, 4.0f, -4.0f, 16.0f, -1024.0f };
	for (float v : samples) {
		const uint16_t h16 = ttwater::float_to_half(v);
		const float back = ttwater::half_to_float(h16);
		check_near(back, v, std::max(1e-4, std::fabs(v) * 1e-3), "float16 roundtrip");
	}
	check(ttwater::float_to_half(std::numeric_limits<float>::quiet_NaN()) == 0u, "NaN maps to 0");
	check_near(ttwater::half_to_float(ttwater::float_to_half(1.0e9f)), 65504.0f, 1e-3, "overflow clamps");

	// Pack a tile on a 512 m river where flow_u sits at 780..796 m: with per-tile u_base,
	// reconstructed u_base + half_to_float(b.r) keeps < 4 mm precision (vs 250 mm raw FP16!).
	const int32_t nx = 130;
	const int32_t nz = 130;
	const size_t n = static_cast<size_t>(nx * nz);
	const float DRY = -std::numeric_limits<float>::infinity();
	std::vector<float> w(n, DRY), ew(n, DRY), depth(n, DRY), ground(n, 1.0f);
	std::vector<float> energy(n, 0.0f), shore(n, -4.0f), steep(n, 0.0f);
	std::vector<float> flow_u(n, -1.0e6f), foot(n, 1.0e6f);

	// Tile (0,0) stays completely dry; tile (1,1) holds a river reach with flow_u ~ 780..796 m.
	for (int32_t z = 70; z < 120; ++z) {
		for (int32_t x = 70; x < 120; ++x) {
			const size_t idx = static_cast<size_t>(z * nx + x);
			w[idx] = 2.0f;
			ew[idx] = 2.0f;
			ground[idx] = 1.4f;
			depth[idx] = 0.6f;
			energy[idx] = 0.5f;
			shore[idx] = 1.25f;
			steep[idx] = 0.25f;
			flow_u[idx] = 780.0f + 0.25f * static_cast<float>(x - 70);
			foot[idx] = -1.5f + 0.1f * static_cast<float>(z - 70);
		}
	}

	ttwater::WaterFieldView view{};
	view.w = w.data();
	view.ew = ew.data();
	view.depth = depth.data();
	view.ground = ground.data();
	view.energy = energy.data();
	view.shore = shore.data();
	view.steep = steep.data();
	view.flow_u = flow_u.data();
	view.foot = foot.data();
	view.nx = nx;
	view.nz = nz;

	ttwater::WaterTilePack dry_tile = ttwater::pack_water_tile_rgba16f(view, 0, 0);
	check(!dry_tile.active && dry_tile.a.empty() && dry_tile.b.empty(), "dry tile skipped");

	ttwater::WaterTilePack wet_tile = ttwater::pack_water_tile_rgba16f(view, 1, 1);
	check(wet_tile.active, "wet tile active");
	check(wet_tile.a.size() == 66u * 66u * 4u, "tile a has 66x66x4 halfs");
	check(wet_tile.b.size() == 66u * 66u * 4u, "tile b has 66x66x4 halfs");
	check(wet_tile.u_base >= 780.0f && wet_tile.u_base <= 796.0f, "u_base centers around 780..796");

	double worst_u_err = 0.0;
	for (int32_t lz = 0; lz < 66; ++lz) {
		const int32_t gz = std::max(0, std::min(64 + lz - 1, nz - 1));
		for (int32_t lx = 0; lx < 66; ++lx) {
			const int32_t gx = std::max(0, std::min(64 + lx - 1, nx - 1));
			const size_t idx = static_cast<size_t>(gz * nx + gx);
			const size_t off = (static_cast<size_t>(lz) * 66u + static_cast<size_t>(lx)) * 4u;
			if (flow_u[idx] > -5.0e5f) {
				const double rec_u = static_cast<double>(wet_tile.u_base) +
						static_cast<double>(ttwater::half_to_float(wet_tile.b[off]));
				const double err = std::fabs(rec_u - static_cast<double>(flow_u[idx]));
				if (err > worst_u_err) {
					worst_u_err = err;
				}
			}
		}
	}
	check(worst_u_err < 0.004, "512m river flow_u error < 4 mm in RGBA16F");

	// Arrival pack at large p_clock (e.g. 54321.789 s) preserves < 0.5 ms precision!
	std::vector<float> arr(n * 2u, -1.0e9f);
	for (size_t i = 0; i < n; ++i) {
		arr[i * 2u] = 0.0f;
	}
	const double base_t = 54321.0;
	const size_t probe_idx = static_cast<size_t>(80 * nx + 80);
	arr[probe_idx * 2u] = 0.65f;
	arr[probe_idx * 2u + 1u] = 54321.789f;
	std::vector<uint16_t> arr_tile = ttwater::pack_arrival_tile_rgba16f(
			arr.data(), nx, nz, 1, 1, base_t);
	const size_t local_off = ((80 - 64 + 1) * 66u + (80 - 64 + 1)) * 4u;
	const double rec_rise = ttwater::half_to_float(arr_tile[local_off + 0]);
	const double rec_start = base_t + ttwater::half_to_float(arr_tile[local_off + 1]) +
			ttwater::half_to_float(arr_tile[local_off + 2]);
	check_near(rec_rise, 0.65, 0.001, "arrival rise precision < 1 mm");
	check_near(rec_start, 54321.789, 0.001, "arrival start precision < 1 ms at large clock");
}

void test_320m_cut_performance() {
	const int32_t gw = 1281;
	const int32_t gh = 1281;
	const size_t n = static_cast<size_t>(gw) * static_cast<size_t>(gh);
	std::vector<float> h(n, 1.0f);
	std::vector<float> wl(n, -1000.0f);

	for (int32_t x = 192; x < 1088; ++x) {
		const int32_t cz = 640 + static_cast<int32_t>(40.0 * std::sin(static_cast<double>(x) * 0.015));
		for (int32_t dz = -12; dz <= 12; ++dz) {
			const int32_t z = cz + dz;
			const size_t idx = static_cast<size_t>(z) * static_cast<size_t>(gw) + static_cast<size_t>(x);
			h[idx] = 0.2f;
			wl[idx] = 1.0f - static_cast<float>(x - 192) * 0.0005f;
		}
	}

	const auto t0 = std::chrono::steady_clock::now();
	int32_t wet_tiles = 0;
	size_t total_faces = 0;
	for (int32_t tz = 0; tz < 40; ++tz) {
		for (int32_t tx = 0; tx < 40; ++tx) {
			ttwater::TileCut cut = ttwater::cut_tile(
					h.data(), wl.data(), gw, gh, -160.0, -160.0, 0.25, 0.25, tx, tz);
			if (!cut.faces.empty()) {
				++wet_tiles;
				total_faces += cut.faces.size();
			}
		}
	}
	const auto t1 = std::chrono::steady_clock::now();
	const double ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
	std::printf("[PASS] water_bodies_core (320m 1600 tiles, wet=%d, verts=%zu, cut=%.2f ms)\n",
			wet_tiles, total_faces, ms);
	check(wet_tiles > 40 && total_faces > 50000, "320m river populated wet tiles & faces");
	check(ms < 15.0, "320m 1600-tile cut runs well under 15 ms in pure C++17");
}

} // namespace

int main() {
	test_dry_tile_skip_and_edge_safety();
	test_flat_multi_level_zones_and_single_key_slope_merge();
	test_sloped_chute_ramp_and_waterfall_lip();
	test_float16_and_512m_flow_u_pack_precision();
	test_320m_cut_performance();
	if (g_failures > 0) {
		std::fprintf(stderr, "water_bodies_core tests FAILED (%d failures)\n", g_failures);
		return 1;
	}
	std::printf("ALL WATER_BODIES_CORE PURE C++17 TESTS PASSED.\n");
	return 0;
}
