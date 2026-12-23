// Standalone pure C++17 unit tests and 512x512 benchmark for water_hydrology_core.{h,cpp}
// (libttcore.a, zero godot-cpp includes, deterministic Barnes 2014 Priority-Flood).
#include "water_hydrology_core.h"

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

// Builds a bowl centered at (cx, cz) with rim elevation 10 m, two rim notches (east at east_notch_y
// and south at south_notch_y), and exterior slopes descending smoothly toward the map boundary.
std::vector<float> make_bowl_terrain(
		int32_t nx, int32_t nz, int32_t cx, int32_t cz, float east_notch_y, float south_notch_y) {
	std::vector<float> h(static_cast<size_t>(nx) * static_cast<size_t>(nz), 0.0f);
	for (int32_t z = 0; z < nz; ++z) {
		for (int32_t x = 0; x < nx; ++x) {
			const int32_t dx = x - cx;
			const int32_t dz = z - cz;
			const int32_t r_inf = std::max(std::abs(dx), std::abs(dz));
			float elev = 0.0f;
			if (r_inf < 8) {
				// Smooth bowl interior: 0.0 m at center rising to 3.5 m inside the rim wall.
				elev = 0.5f * static_cast<float>(r_inf);
			} else if (r_inf == 8) {
				// Closed rim wall at 10.0 m.
				elev = 10.0f;
			} else {
				// Exterior slope descending toward the map edge.
				const float out = static_cast<float>(r_inf - 8);
				elev = std::max(0.0f, 3.0f - 0.35f * out);
			}
			h[static_cast<size_t>(z * nx + x)] = elev;
		}
	}
	// Carve east saddle notch at (cx + 8, cz).
	h[static_cast<size_t>(cz * nx + (cx + 8))] = east_notch_y;
	// Carve south saddle notch at (cx, cz + 8).
	h[static_cast<size_t>((cz + 8) * nx + cx)] = south_notch_y;
	return h;
}

void test_exact_depression_fill_to_lowest_saddle_and_dam_breach() {
	const int32_t nx = 33;
	const int32_t nz = 33;
	const int32_t cx = 16;
	const int32_t cz = 16;

	// East notch = 4.0 m, south notch = 6.5 m -> water MUST fill to exact lowest saddle 4.0 m.
	std::vector<float> h = make_bowl_terrain(nx, nz, cx, cz, 4.0f, 6.5f);

	ttwater::HydrologyParams p{};
	p.heights = h.data();
	p.nx = nx;
	p.nz = nz;
	p.origin_x = -8.0f;
	p.origin_z = -8.0f;
	p.step_x = 0.5f;
	p.step_z = 0.5f;
	p.seed_x = cx;
	p.seed_z = cz;

	const ttwater::HydrologyResult r1 = ttwater::solve_spring_basin(p);
	check(r1.valid, "bowl solve valid");
	check(r1.has_basin, "bowl has enclosed basin");
	check(r1.spills_over, "uncapped bowl reaches lowest spill saddle");
	check_near(r1.seed_ground_y, 0.0, 1e-6, "seed ground elevation 0.0");
	check_near(r1.saddle_y, 4.0, 1e-6, "exact lowest saddle == 4.0 m (east notch)");
	check_near(r1.surface_y, 4.0, 1e-6, "surface fills exactly to lowest saddle 4.0 m");
	check(r1.saddle_x == cx + 8 && r1.saddle_z == cz, "saddle located at east notch (24,16)");
	// Entire interior r_inf <= 7 is 15x15 = 225 cells, all with h <= 3.5 < 4.0.
	check(r1.flooded_count == 225, "all 225 interior bowl cells flooded");
	check(r1.bounds_x0 == cx - 7 && r1.bounds_x1 == cx + 7 &&
					r1.bounds_z0 == cz - 7 && r1.bounds_z1 == cz + 7,
			"flooded bounds match interior [9..23]x[9..23]");
	check(r1.spill_path_xz.size() >= 8u, "downstream spill path routes from east notch to edge");
	check(r1.spill_path_xz.size() == r1.spill_path_y.size() * 2u, "spill path xz/y lengths match");
	if (r1.spill_path_xz.size() >= 4u) {
		const float sx = p.origin_x + static_cast<float>(cx + 8) * p.step_x;
		const float sz = p.origin_z + static_cast<float>(cz) * p.step_z;
		check_near(r1.spill_path_xz[0], sx, 1e-5, "spill path starts at east saddle x");
		check_near(r1.spill_path_xz[1], sz, 1e-5, "spill path starts at east saddle z");
		// Spill path exits toward +X edge.
		const float end_x = r1.spill_path_xz[r1.spill_path_xz.size() - 2u];
		check(end_x > sx, "spill path runs east toward boundary");
	}

	// Dam breach: carve a breach channel through the south rim (z = cz + 4..cz + 8) down to 2.0 m!
	// Water must drain from 4.0 m -> 2.0 m, saddle must move to south breach, and spill path
	// must re-route southward out of the breach.
	for (int32_t z = cz + 4; z <= cz + 8; ++z) {
		h[static_cast<size_t>(z * nx + cx)] = 2.0f;
	}
	// Exterior slope south of the breach descends cleanly below 2.0 m to the map edge.
	for (int32_t z = cz + 9; z < nz; ++z) {
		h[static_cast<size_t>(z * nx + cx)] = std::max(0.0f, 1.8f - 0.2f * static_cast<float>(z - (cz + 9)));
	}
	const ttwater::HydrologyResult r2 = ttwater::solve_spring_basin(p);
	check(r2.valid && r2.has_basin && r2.spills_over, "breached dam still holds partial pool");
	check_near(r2.saddle_y, 2.0, 1e-6, "breached saddle drops to 2.0 m");
	check_near(r2.surface_y, 2.0, 1e-6, "surface drains to 2.0 m");
	// Interior cells with r_inf <= 3 have h <= 1.5 < 2.0 -> 7x7 = 49 cells; r_inf == 4 has h == 2.0!
	check(r2.flooded_count == 49, "breached lake shrinks to 7x7 = 49 cells");
	check(r2.flooded_count < r1.flooded_count, "dam breach drains lake area");
	// Saddle must lie on the south side (z > cz).
	check(r2.saddle_z > cz, "spill saddle re-routes to south breach");
	if (r2.spill_path_xz.size() >= 4u) {
		const float end_z = r2.spill_path_xz[r2.spill_path_xz.size() - 1u];
		check(end_z > p.origin_z + static_cast<float>(cz + 4) * p.step_z, "spill path re-routes south");
	}

	// Complete breach down to -0.5 m all the way from center to south edge: basin drains completely!
	for (int32_t z = cz; z < nz; ++z) {
		h[static_cast<size_t>(z * nx + cx)] = -0.5f - 0.05f * static_cast<float>(z - cz);
	}
	const ttwater::HydrologyResult r3 = ttwater::solve_spring_basin(p);
	check(r3.valid, "fully breached solve valid");
	check(!r3.has_basin && r3.flooded_count == 0, "fully breached basin drains completely");
	check(r3.spills_over && r3.spill_path_xz.size() >= 4u, "spring drains directly down breach");
}

void test_double_bowl_valley_and_depth_area_budgets() {
	const int32_t nx = 41;
	const int32_t nz = 21;
	std::vector<float> h(static_cast<size_t>(nx * nz), 10.0f);

	// Two adjacent sub-basins separated by an internal divide at 3.0 m, enclosed by a 10 m outer
	// wall with a single outer spill saddle at 5.0 m on the far right of Bowl 2.
	for (int32_t z = 4; z <= 16; ++z) {
		for (int32_t x = 4; x <= 18; ++x) {
			h[static_cast<size_t>(z * nx + x)] = 1.0f; // Bowl 1
		}
		for (int32_t x = 22; x <= 34; ++x) {
			h[static_cast<size_t>(z * nx + x)] = 0.5f; // Bowl 2 (deeper!)
		}
	}
	// Internal divide at x = 19..21, z = 10 has a 3.0 m col connecting Bowl 1 and Bowl 2.
	for (int32_t x = 19; x <= 21; ++x) {
		h[static_cast<size_t>(10 * nx + x)] = 3.0f;
	}
	// Outer spill saddle at x = 35..40, z = 10: 5.0 m at x=35 descending to 0.0 m at x=40.
	h[static_cast<size_t>(10 * nx + 35)] = 5.0f;
	for (int32_t x = 36; x < nx; ++x) {
		h[static_cast<size_t>(10 * nx + x)] = 4.5f - 0.8f * static_cast<float>(x - 36);
	}

	ttwater::HydrologyParams p{};
	p.heights = h.data();
	p.nx = nx;
	p.nz = nz;
	p.step_x = 0.5f;
	p.step_z = 0.5f;
	p.seed_x = 10;
	p.seed_z = 10;

	const ttwater::HydrologyResult full = ttwater::solve_spring_basin(p);
	check(full.valid && full.has_basin && full.spills_over, "double-bowl fills to outer saddle");
	check_near(full.saddle_y, 5.0, 1e-6, "double-bowl crosses 3 m inner col to 5 m outer saddle");
	check(full.flooded_mask[static_cast<size_t>(10 * nx + 28)] == 1u, "Bowl 2 flooded too");
	check(full.saddle_x == 35 && full.saddle_z == 10, "outer saddle exact at (35,10)");

	// Depth cap: max_depth_m = 1.5 m from seed (1.0 m) -> caps at 2.5 m (stays inside Bowl 1!).
	ttwater::HydrologyParams capped = p;
	capped.max_depth_m = 1.5f;
	const ttwater::HydrologyResult partial = ttwater::solve_spring_basin(capped);
	check(partial.valid && partial.has_basin, "depth-capped basin valid");
	check(!partial.spills_over, "depth-capped basin does not spill over saddle");
	check_near(partial.surface_y, 2.5, 1e-6, "surface capped at seed_y + max_depth_m = 2.5 m");
	check(partial.flooded_mask[static_cast<size_t>(10 * nx + 28)] == 0u, "Bowl 2 stays dry under cap");
	check(partial.spill_path_xz.empty(), "no spill path when capped below saddle");

	// Area budget cap: max_area_cells = 40 -> floods at most 40 cells.
	ttwater::HydrologyParams area_cap = p;
	area_cap.max_area_cells = 40;
	const ttwater::HydrologyResult limited = ttwater::solve_spring_basin(area_cap);
	check(limited.valid && limited.has_basin, "area-capped solve valid");
	check(limited.flooded_count <= 40 && limited.flooded_count > 0, "area cap respected");
}

void test_determinism_and_extreme_hostile_inputs() {
	// Invalid / extreme inputs must never crash, NaN, or trigger ASan/UBSan.
	{
		ttwater::HydrologyParams bad{};
		check(!ttwater::solve_spring_basin(bad).valid, "null heights invalid");

		std::vector<float> tiny = { 1.0f };
		bad.heights = tiny.data();
		bad.nx = 1;
		bad.nz = 1;
		check(!ttwater::solve_spring_basin(bad).valid, "1x1 grid invalid");

		std::vector<float> vals(16, 0.0f);
		bad.heights = vals.data();
		bad.nx = 4;
		bad.nz = 4;
		bad.seed_x = -1;
		bad.seed_z = 2;
		check(!ttwater::solve_spring_basin(bad).valid, "negative seed invalid");
		bad.seed_x = 4;
		check(!ttwater::solve_spring_basin(bad).valid, "oob seed invalid");
		bad.seed_x = 2;
		bad.step_x = 0.0f;
		check(!ttwater::solve_spring_basin(bad).valid, "zero step invalid");
		bad.step_x = std::numeric_limits<float>::quiet_NaN();
		check(!ttwater::solve_spring_basin(bad).valid, "NaN step invalid");
	}

	// Heightfield polluted with NaN, +Inf, -Inf, huge values -> finite output, zero UB.
	{
		const int32_t nx = 17;
		const int32_t nz = 17;
		std::vector<float> h(static_cast<size_t>(nx * nz), 2.0f);
		h[8 * nx + 8] = 0.0f;
		h[8 * nx + 7] = std::numeric_limits<float>::quiet_NaN();
		h[7 * nx + 8] = std::numeric_limits<float>::infinity();
		h[9 * nx + 8] = -std::numeric_limits<float>::infinity();
		h[0] = 1.0e30f;

		ttwater::HydrologyParams p{};
		p.heights = h.data();
		p.nx = nx;
		p.nz = nz;
		p.seed_x = 8;
		p.seed_z = 8;
		p.max_depth_m = std::numeric_limits<float>::quiet_NaN();
		p.min_depth_m = -5.0f;

		const ttwater::HydrologyResult a = ttwater::solve_spring_basin(p);
		const ttwater::HydrologyResult b = ttwater::solve_spring_basin(p);
		check(a.valid, "extreme heights still produce valid finite result");
		check(std::isfinite(a.surface_y) && std::isfinite(a.saddle_y) && std::isfinite(a.seed_ground_y),
				"no NaN/Inf in scalar outputs");
		for (float v : a.spill_path_xz) {
			check(std::isfinite(v), "finite spill_path_xz");
		}
		for (float v : a.spill_path_y) {
			check(std::isfinite(v), "finite spill_path_y");
		}
		check(a.surface_y == b.surface_y && a.saddle_y == b.saddle_y &&
						a.flooded_mask == b.flooded_mask && a.spill_path_xz == b.spill_path_xz,
				"bit-for-bit determinism across repeated solves");
	}
}

void test_512x512_performance_benchmark() {
	const int32_t nx = 512;
	const int32_t nz = 512;
	const size_t total = static_cast<size_t>(nx) * static_cast<size_t>(nz);
	std::vector<float> h(total, 0.0f);

	// 512x512 terrain with a realistic central crater basin, surrounding ridges, and one low gorge
	// saddle so both Priority-Flood and spill-path routing exercise a full 500 m @ ~1 m map.
	const float cx = 256.0f;
	const float cz = 256.0f;
	for (int32_t z = 0; z < nz; ++z) {
		for (int32_t x = 0; x < nx; ++x) {
			const float dx = static_cast<float>(x) - cx;
			const float dz = static_cast<float>(z) - cz;
			const float r = std::sqrt(dx * dx + dz * dz);
			float elev = 0.0f;
			if (r < 90.0f) {
				elev = (r / 90.0f) * 8.0f;
			} else if (r < 110.0f) {
				elev = 12.0f;
			} else {
				elev = std::max(0.0f, 5.0f - (r - 110.0f) * 0.03f);
			}
			// Gentle rolling relief to exercise the min-heap on non-flat cells.
			elev += 0.35f * std::sin(static_cast<float>(x) * 0.07f) * std::cos(static_cast<float>(z) * 0.07f);
			h[static_cast<size_t>(z * nx + x)] = elev;
		}
	}
	// Carve a 5.5 m saddle notch across the east rim at z = 256 (crest flat at 5.5 m over x=335..345,
	// then sloping down across the rim to exterior).
	for (int32_t x = 315; x <= 375; ++x) {
		const float notch_y = (x <= 345) ? 5.5f : (5.5f - 0.08f * static_cast<float>(x - 345));
		h[static_cast<size_t>(256 * nx + x)] = notch_y;
	}

	ttwater::HydrologyParams p{};
	p.heights = h.data();
	p.nx = nx;
	p.nz = nz;
	p.origin_x = -256.0f;
	p.origin_z = -256.0f;
	p.step_x = 1.0f;
	p.step_z = 1.0f;
	p.seed_x = 256;
	p.seed_z = 256;

	double best_ms = 1e9;
	ttwater::HydrologyResult res;
	for (int run = 0; run < 3; ++run) {
		const auto t0 = std::chrono::steady_clock::now();
		res = ttwater::solve_spring_basin(p);
		const auto t1 = std::chrono::steady_clock::now();
		const double ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
		if (ms < best_ms) {
			best_ms = ms;
		}
	}

	check(res.valid && res.has_basin && res.spills_over, "512x512 basin solved cleanly");
	check_near(res.saddle_y, 5.5, 0.01, "512x512 saddle hits 5.5 m east notch");
	check(res.flooded_count > 10000, "512x512 central basin flooded > 10k cells");
	check(res.spill_path_xz.size() >= 100u, "512x512 spill path reaches boundary");
#if defined(__SANITIZE_ADDRESS__)
	check(best_ms < 50.0, "512x512 priority-flood under 50 ms with ASan");
#else
	check(best_ms < 10.0, "512x512 priority-flood < 10 ms");
#endif
	std::printf(
			"[PASS] water_hydrology_core (512x512: best=%.2f ms, flooded=%d, saddle_y=%.3f, spill_pts=%zu)\n",
			best_ms,
			res.flooded_count,
			res.saddle_y,
			res.spill_path_y.size());
}

void test_barnes_global_oracle_parity() {
	const int32_t onx = 65;
	const int32_t onz = 65;
	std::vector<float> oh(static_cast<size_t>(onx * onz), 0.0f);
	for (int32_t z = 0; z < onz; ++z) {
		for (int32_t x = 0; x < onx; ++x) {
			const float fx = static_cast<float>(x) * 0.19f;
			const float fz = static_cast<float>(z) * 0.23f;
			oh[static_cast<size_t>(z * onx + x)] =
					3.0f * std::sin(fx) * std::cos(fz) + 1.5f * std::cos(fx * 0.5f + fz * 0.7f);
		}
	}
	std::vector<float> filled;
	check(ttwater::priority_flood_fill(oh.data(), onx, onz, filled), "global Barnes fill ok");
	for (int32_t sz = 8; sz <= 56; sz += 12) {
		for (int32_t sx = 8; sx <= 56; sx += 12) {
			ttwater::HydrologyParams op{};
			op.heights = oh.data();
			op.nx = onx;
			op.nz = onz;
			op.seed_x = sx;
			op.seed_z = sz;
			const ttwater::HydrologyResult r = ttwater::solve_spring_basin(op);
			check(r.valid, "oracle seed valid");
			check_near(r.saddle_y, filled[static_cast<size_t>(sz * onx + sx)], 1e-6,
					"seed-outward saddle_y == Barnes (2014) global fill[seed]");
		}
	}
}

} // namespace

int main() {
	test_exact_depression_fill_to_lowest_saddle_and_dam_breach();
	test_double_bowl_valley_and_depth_area_budgets();
	test_determinism_and_extreme_hostile_inputs();
	test_barnes_global_oracle_parity();
	test_512x512_performance_benchmark();
	if (g_failures != 0) {
		std::fprintf(stderr, "FAILED: %d water_hydrology_core test(s)\n", g_failures);
		return 1;
	}
	std::printf("ALL WATER_HYDROLOGY_CORE PURE C++17 TESTS PASSED.\n");
	return 0;
}
