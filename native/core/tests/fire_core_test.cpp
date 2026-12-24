#include "fire_core.h"

#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <vector>

namespace {

int g_failed = 0;

#define CHECK(cond, msg) \
	do { \
		if (!(cond)) { \
			std::fprintf(stderr, "FAIL [%s:%d]: %s\n", __FILE__, __LINE__, msg); \
			++g_failed; \
		} \
	} while (0)

void test_noise_and_clump_determinism() {
	double a = ttfire::sample_noise(5, 123456);
	double b = ttfire::sample_noise(5, 123456);
	CHECK(a == b, "sample_noise deterministic");
	CHECK(a >= 0.0 && a < 1.0, "sample_noise in [0,1)");

	float s1 = ttfire::plan_seed(5, 12, -7);
	float s2 = ttfire::plan_seed(5, 12, -7);
	float s3 = ttfire::plan_seed(5, -12, 7);
	CHECK(s1 == s2, "plan_seed deterministic");
	CHECK(s1 != s3, "plan_seed distinguishes opposite lattice points");

	double c1 = ttfire::clump_at(5, 3.7, -11.2);
	double c2 = ttfire::clump_at(5, 3.7, -11.2);
	CHECK(c1 == c2, "clump_at deterministic");
	CHECK(c1 >= 0.0 && c1 <= 1.0, "clump_at in [0,1]");
}

void test_512m_sparse_campfire_speed_and_accuracy() {
	// 512 m map: 2047 x 2047 samples at 0.25 m step (~4.19M samples, 2,704 blocks).
	const int32_t sx = 2047;
	const int32_t sz = 2047;
	const size_t count = static_cast<size_t>(sx) * static_cast<size_t>(sz);
	std::vector<uint8_t> mask(count, 0);
	std::vector<float> heights(count, 0.0f);

	// Paint a 3 m radius campfire (Flames = 176) at center of the 512 m map.
	const double step = 0.25;
	const double half = (sx - 1) * step * 0.5;
	const int32_t cx = sx / 2;
	const int32_t cz = sz / 2;
	for (int32_t z = cz - 14; z <= cz + 14; ++z) {
		for (int32_t x = cx - 14; x <= cx + 14; ++x) {
			double dx = (x - cx) * step;
			double dz = (z - cz) * step;
			if (dx * dx + dz * dz <= 9.0) {
				mask[static_cast<size_t>(z) * sx + x] = 176;
			}
		}
	}

	ttfire::DocView doc;
	doc.samples_x = sx;
	doc.samples_z = sz;
	doc.extent_x = (sx - 1) * step;
	doc.extent_z = (sz - 1) * step;
	doc.step_x = step;
	doc.step_z = step;
	doc.map_seed = 42;
	doc.fire_mask = mask.data();
	doc.fire_mask_len = mask.size();
	doc.heights = heights.data();
	doc.heights_len = heights.size();

	auto t0 = std::chrono::steady_clock::now();
	int32_t pad = ttfire::block_pad_samples(step, step);
	std::vector<ttfire::BlockCoord> active;
	ttfire::find_active_blocks(
			mask.data(),
			sx,
			sz,
			{ 0, 0, sx, sz },
			ttfire::BLOCK_SAMPLES,
			pad,
			static_cast<uint8_t>(ttfire::EMBER_MIN),
			active);

	std::vector<float> all_flames;
	std::vector<float> block_plan;
	for (const auto &b : active) {
		ttfire::plan_block(doc, b.x, b.y, block_plan);
		all_flames.insert(all_flames.end(), block_plan.begin(), block_plan.end());
	}
	auto t1 = std::chrono::steady_clock::now();
	double ms = std::chrono::duration<double, std::milli>(t1 - t0).count();

	std::printf(
			"fire_core 512m campfire: active_blocks=%zu flames=%zu time=%.3f ms\n",
			active.size(),
			all_flames.size() / ttfire::STRIDE,
			ms);
	CHECK(active.size() > 0 && active.size() <= 16, "sparse campfire activates <= 16 blocks out of 2704");
	CHECK(all_flames.size() >= ttfire::STRIDE, "campfire produces flames");
	CHECK(all_flames.size() % ttfire::STRIDE == 0, "plan stride intact");
	// Generous ceiling for ASan+UBSan debug/sanitized run; release is < 2 ms!
	CHECK(ms < 150.0, "512m campfire sparse rebuild fast even under sanitizers");

	// Empty block far away returns empty immediately.
	ttfire::plan_block(doc, 0, 0, block_plan);
	CHECK(block_plan.empty(), "far empty block plans zero flames");

	// Dirty-rect heat_bytes & compact 512x512 RG8 fire_state packing.
	const int32_t hw = 1024;
	const int32_t hh = 1024;
	std::vector<float> heat(static_cast<size_t>(hw) * hh, 0.0f);
	std::vector<float> pools(static_cast<size_t>(hw) * hh, 0.0f);
	std::vector<uint8_t> heat_bytes(static_cast<size_t>(hw) * hh * 2, 0);
	std::vector<uint8_t> state_bytes(512 * 512 * 2, 0);

	ttfire::RectI dirty_heat = { 496, 496, 32, 32 };
	ttfire::RectI dirty_state = { 248, 248, 16, 16 };
	auto tp0 = std::chrono::steady_clock::now();
	ttfire::splat_heat(
			heat.data(),
			pools.data(),
			hw,
			hh,
			half,
			half,
			all_flames.data(),
			static_cast<int32_t>(all_flames.size() / ttfire::STRIDE),
			dirty_heat);
	ttfire::pack_heat_bytes_rect(
			heat.data(), pools.data(), hw, hh, dirty_heat, ttfire::HEAT_FULL_M, heat_bytes.data());
	ttfire::pack_fire_state_rect(
			mask.data(),
			nullptr,
			sx,
			sz,
			heat.data(),
			pools.data(),
			hw,
			hh,
			512,
			512,
			doc.extent_x,
			doc.extent_z,
			dirty_state,
			ttfire::HEAT_FULL_M,
			state_bytes.data());
	auto tp1 = std::chrono::steady_clock::now();
	double pack_ms = std::chrono::duration<double, std::milli>(tp1 - tp0).count();
	std::printf("fire_core 512m dirty-rect splat+pack: %.3f ms\n", pack_ms);
	CHECK(pack_ms < 25.0, "dirty-rect splat + RG8 state pack fast");

	// Center texel of compact RG8 fire_state has non-zero intensity (R) and char (G).
	size_t center_idx = (256 * 512 + 256) * 2;
	CHECK(state_bytes[center_idx] > 40, "fire_state R > 40 at campfire center");
	CHECK(state_bytes[center_idx + 1] > 60, "fire_state G > 60 (coal crust) at campfire center");
	// Far corner untouched.
	CHECK(state_bytes[0] == 0 && state_bytes[1] == 0, "fire_state untouched outside dirty rect");
}

void test_clusters_and_spots() {
	std::vector<float> flames;
	auto add_flame = [&](float x, float z, float intensity, float h) {
		flames.push_back(x);
		flames.push_back(0.0f);
		flames.push_back(z);
		flames.push_back(intensity);
		flames.push_back(0.5f);
		flames.push_back(h);
		flames.push_back(h * 0.8f);
		flames.push_back(ttfire::KIND_FLAME);
	};
	// Cluster A (blaze at origin, larger)
	add_flame(0.5f, 0.5f, 1.0f, 3.0f);
	add_flame(1.0f, 0.8f, 1.0f, 2.5f);
	// Cluster B (flames far away, smaller)
	add_flame(22.0f, 18.0f, 0.7f, 1.8f);

	ttfire::ClusterResult res;
	ttfire::compute_clusters(
			flames.data(),
			static_cast<int32_t>(flames.size() / ttfire::STRIDE),
			ttfire::CLUSTER_CELL_M,
			res);
	CHECK(res.burning.size() == 2, "two distinct clusters found");
	CHECK(res.burning[0].size > res.burning[1].size, "sorted largest first");
	CHECK(res.burning[0].blaze > 10.0, "cluster A records blaze area");
	CHECK(res.burning[1].blaze == 0.0, "cluster B has zero blaze");
	CHECK(res.spots.size() == 2, "steepest-ascent spots per cluster");
	CHECK(res.spots[0].xyz.size() >= 3, "cluster A has spot coordinates");
}

void test_deterministic_spread_burnout_and_rain_douse() {
	const int32_t w = 32;
	const int32_t h = 32;
	const size_t n = static_cast<size_t>(w) * h;

	auto run_sim = [&](float wind_x, float rain, int64_t ticks, std::vector<uint8_t> &fire_out, std::vector<uint8_t> &char_out) {
		fire_out.assign(n, 0);
		char_out.assign(n, 0);
		std::vector<uint8_t> fuel(n, 220);
		std::vector<uint8_t> wet(n, 0);
		// River firebreak at x == 24.
		for (int32_t z = 0; z < h; ++z) {
			wet[static_cast<size_t>(z) * w + 24] = 255;
		}
		// Ignite 3x3 patch around (12, 16).
		for (int32_t dz = -1; dz <= 1; ++dz) {
			for (int32_t dx = -1; dx <= 1; ++dx) {
				fire_out[static_cast<size_t>(16 + dz) * w + (12 + dx)] = 200;
			}
		}
		std::vector<uint8_t> scratch;
		for (int64_t tick = 0; tick < ticks; ++tick) {
			ttfire::SpreadParams p;
			p.width = w;
			p.height = h;
			p.map_seed = 777;
			p.tick_index = tick;
			p.dt = 0.25f;
			p.wind_x = wind_x;
			p.wind_z = 0.0f;
			p.rain_intensity = rain;
			ttfire::step_spread(p, fire_out.data(), char_out.data(), fuel.data(), wet.data(), scratch);
		}
	};

	std::vector<uint8_t> fm, cm;
	run_sim(1.5f, 0.0f, 16, fm, cm);
	int32_t downwind_char = 0;
	int32_t upwind_char = 0;
	for (int32_t z = 0; z < h; ++z) {
		for (int32_t x = 14; x < 24; ++x) {
			downwind_char += cm[static_cast<size_t>(z) * w + x] >= 64 ? 1 : 0;
		}
		for (int32_t x = 1; x < 11; ++x) {
			upwind_char += cm[static_cast<size_t>(z) * w + x] >= 64 ? 1 : 0;
		}
	}
	CHECK(downwind_char > upwind_char, "wind biases fire spread downwind");

	std::vector<uint8_t> f1, c1, f2, c2;
	run_sim(1.0f, 0.0f, 80, f1, c1);
	run_sim(1.0f, 0.0f, 80, f2, c2);
	CHECK(f1 == f2 && c1 == c2, "spread simulation bit-identical across runs");

	// Water firebreak at x=24 must stay zero fire, and x > 24 must not catch across river.
	int32_t past_river_fire = 0;
	for (int32_t z = 0; z < h; ++z) {
		CHECK(f1[static_cast<size_t>(z) * w + 24] == 0, "water firebreak never burns");
		for (int32_t x = 25; x < w; ++x) {
			past_river_fire += f1[static_cast<size_t>(z) * w + x] >= ttfire::EMBER_MIN ? 1 : 0;
		}
	}
	CHECK(past_river_fire == 0, "fire does not jump river firebreak");
	// Center cell should have accumulated char progress toward blackened char.
	CHECK(c1[16 * w + 12] >= 180, "origin cell progresses into ash/blackened char");

	// Heavy rain douses the fire completely.
	std::vector<uint8_t> fr, cr;
	run_sim(1.0f, 1.0f, 80, fr, cr);
	int32_t rain_burning = 0;
	for (uint8_t v : fr) {
		if (v >= ttfire::EMBER_MIN) {
			++rain_burning;
		}
	}
	CHECK(rain_burning == 0, "heavy rain douses active fire");

	// Blackened char (210) on an unlit cell next to a burning neighbor must NEVER regress to 64.
	std::vector<uint8_t> fb(9, 0);
	std::vector<uint8_t> cb(9, 0);
	std::vector<uint8_t> fuel_b(9, 200);
	std::vector<uint8_t> wet_b(9, 0);
	std::vector<uint8_t> scratch_b;
	fb[4] = 220;   // burning center
	cb[5] = 210;   // already blackened neighbor
	ttfire::SpreadParams pb;
	pb.width = 3;
	pb.height = 3;
	pb.map_seed = 42;
	pb.tick_index = 0;
	pb.dt = 0.25f;
	ttfire::step_spread(pb, fb.data(), cb.data(), fuel_b.data(), wet_b.data(), scratch_b);
	CHECK(cb[5] >= 210, "blackened char never regresses when heated by neighbor");
}

void test_edge_cases() {
	std::vector<ttfire::BlockCoord> active;
	ttfire::find_active_blocks(nullptr, 0, 0, { 0, 0, 10, 10 }, 40, 5, 40, active);
	CHECK(active.empty(), "null mask handled safely");

	// Negative blocks, INT32_MAX overflow rects, negative pad_samples, NaN/Inf floats under UBSan.
	std::vector<uint8_t> tiny_mask(16, 200);
	std::vector<float> tiny_h(16, 0.0f);
	constexpr int32_t IMAX = std::numeric_limits<int32_t>::max();
	CHECK(!ttfire::block_has_fire(tiny_mask.data(), 4, 4, -1, 0, 40, 5, 40), "negative bx rejected");
	CHECK(!ttfire::block_has_fire(tiny_mask.data(), 4, 4, 0, -5, 40, 5, 40), "negative bz rejected");
	CHECK(!ttfire::block_has_fire(tiny_mask.data(), 4, 4, IMAX, IMAX, 40, IMAX, 40), "INT32_MAX bx/bz safe");
	CHECK(ttfire::block_has_fire(tiny_mask.data(), 4, 4, 0, 0, 40, -10, 40), "negative pad clamped to 0");

	ttfire::find_active_blocks(tiny_mask.data(), 4, 4, { IMAX - 2, IMAX - 2, 100, 100 }, 40, IMAX, 40, active);
	CHECK(active.empty(), "overflow sample_rect handled safely");
	ttfire::find_active_blocks(tiny_mask.data(), 4, 4, { -10, -10, 20, 20 }, 40, -5, 40, active);
	CHECK(active.size() == 1, "negative-origin rect with negative pad handled safely");

	ttfire::DocView hostile_doc;
	hostile_doc.samples_x = 4;
	hostile_doc.samples_z = 4;
	hostile_doc.fire_mask = tiny_mask.data();
	hostile_doc.fire_mask_len = tiny_mask.size();
	hostile_doc.heights = tiny_h.data();
	hostile_doc.heights_len = tiny_h.size();
	hostile_doc.extent_x = 1.0;
	hostile_doc.extent_z = 1.0;
	hostile_doc.step_x = 0.25;
	hostile_doc.step_z = 0.25;
	std::vector<float> plan;
	ttfire::plan_block(hostile_doc, -1, 0, plan);
	CHECK(plan.empty(), "negative block rejected in plan_block");
	ttfire::plan_block(hostile_doc, IMAX, 0, plan);
	CHECK(plan.empty(), "INT32_MAX block rejected in plan_block");
	hostile_doc.step_x = std::numeric_limits<double>::quiet_NaN();
	ttfire::plan_block(hostile_doc, 0, 0, plan);
	CHECK(plan.empty(), "NaN step_x rejected in plan_block");
	hostile_doc.step_x = 0.25;
	hostile_doc.extent_x = std::numeric_limits<double>::infinity();
	ttfire::plan_block(hostile_doc, 0, 0, plan);
	CHECK(plan.empty(), "Inf extent_x rejected in plan_block");

	// Hostile NaN/Inf/1e20f flames in splat_heat, pack_heat_bytes_rect, pack_fire_state_rect, compute_clusters.
	const float qnan = std::numeric_limits<float>::quiet_NaN();
	const float pinf = std::numeric_limits<float>::infinity();
	std::vector<float> hostile_flames = {
		qnan, 0.0f, 0.0f, 1.0f, 0.5f, 2.0f, 1.0f, ttfire::KIND_FLAME,
		1e20f, 0.0f, -1e20f, 1.0f, 0.5f, 2.0f, 1e20f, ttfire::KIND_FLAME,
		0.0f, 0.0f, 0.0f, 1.0f, 0.5f, pinf, -5.0f, ttfire::KIND_FLAME,
	};
	std::vector<float> heat(16, qnan);
	std::vector<float> pools(16, 1e20f);
	heat[0] = 1e20f;
	pools[1] = -pinf;
	ttfire::splat_heat(heat.data(), pools.data(), 4, 4, 2.0, 2.0, hostile_flames.data(), 3, { 0, 0, IMAX, IMAX });
	std::vector<uint8_t> rg8(32, 0);
	ttfire::pack_heat_bytes_rect(heat.data(), pools.data(), 4, 4, { 0, 0, IMAX, IMAX }, ttfire::HEAT_FULL_M, rg8.data());
	CHECK(rg8[0] == 255, "huge positive heat clamps safely to 255");
	CHECK(rg8[2] == 0, "NaN heat safely maps to 0");
	ttfire::pack_fire_state_rect(
			tiny_mask.data(), nullptr, 4, 4, heat.data(), pools.data(), 4, 4, 4, 4, 4.0, 4.0,
			{ 0, 0, IMAX, IMAX }, ttfire::HEAT_FULL_M, rg8.data());

	ttfire::ClusterResult cres;
	ttfire::compute_clusters(hostile_flames.data(), 3, 3.5, cres);
	CHECK(cres.burning.empty(), "hostile NaN/Inf/1e20f flames skipped safely in compute_clusters");
	ttfire::compute_clusters(nullptr, 0, 3.5, cres);
	CHECK(cres.burning.empty() && cres.spots.empty(), "null flames handled safely");

	std::vector<uint8_t> scratch;
	ttfire::SpreadParams sp;
	auto sr = ttfire::step_spread(sp, nullptr, nullptr, nullptr, nullptr, scratch);
	CHECK(!sr.changed_rect.has_area() && sr.active_cells == 0, "null spread handled safely");
}

} // namespace

int main() {
	test_noise_and_clump_determinism();
	test_512m_sparse_campfire_speed_and_accuracy();
	test_clusters_and_spots();
	test_deterministic_spread_burnout_and_rain_douse();
	test_edge_cases();
	if (g_failed != 0) {
		std::fprintf(stderr, "fire_core_test: %d FAILED\n", g_failed);
		return 1;
	}
	std::printf("fire_core_test: ALL PASSED\n");
	return 0;
}
