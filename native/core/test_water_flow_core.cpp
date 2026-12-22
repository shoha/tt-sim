// Standalone pure C++17 unit tests and performance checks for ttwater::water_flow_core
// (zero godot-cpp / gdextension includes, -ffp-contract=off, zero arm64 FMA).

#include "water_flow_core.h"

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

void test_exact_edt_2d_and_bank_obstacle_sdf() {
	constexpr int32_t NX = 41;
	constexpr int32_t NZ = 31;
	constexpr float SX = 0.5f;
	constexpr float SZ = 0.25f;
	std::vector<uint8_t> feature(NX * NZ, 0);
	feature[10 * NX + 15] = 1;
	feature[22 * NX + 30] = 1;

	const std::vector<float> edt = ttwater::exact_edt_2d(feature.data(), NX, NZ, SX, SZ);
	check(edt.size() == NX * NZ, "exact_edt_2d output size");
	float max_err = 0.0f;
	for (int32_t j = 0; j < NZ; ++j) {
		for (int32_t i = 0; i < NX; ++i) {
			const float d1 = std::hypot((i - 15) * SX, (j - 10) * SZ);
			const float d2 = std::hypot((i - 30) * SX, (j - 22) * SZ);
			const float expected = std::min(d1, d2);
			const float err = std::fabs(edt[j * NX + i] - expected);
			if (err > max_err) {
				max_err = err;
			}
		}
	}
	check(max_err < 1.0e-5f, "exact_edt_2d matches brute-force anisotropic Euclidean distance");

	// Empty feature mask returns max_dist cleanly without NaN/Inf.
	std::vector<uint8_t> empty_feat(16, 0);
	const std::vector<float> empty_edt = ttwater::exact_edt_2d(empty_feat.data(), 4, 4, 0.25f, 0.25f, 99.0f);
	check(empty_edt.size() == 16 && std::fabs(empty_edt[5] - 99.0f) < 1.0e-5f, "empty feature returns max_dist");

	// Bank + obstacle SDF: positive in open water, negative inside obstacle and dry bank.
	std::vector<uint8_t> wet(NX * NZ, 1);
	for (int32_t i = 0; i < NX; ++i) {
		wet[i] = 0;
		wet[(NZ - 1) * NX + i] = 0;
	}
	ttwater::FlowObstacle rock;
	rock.kind = ttwater::ObstacleKind::Circle;
	rock.cx = 0.0f;
	rock.cz = 0.0f;
	rock.rx = 1.0f;
	rock.rz = 1.0f;
	const std::vector<float> sdf = ttwater::compute_bank_obstacle_sdf(
			wet.data(), NX, NZ, -10.0f, -3.75f, SX, SZ, &rock, 1);
	// Center cell (20, 15) is at (0.0, 0.0) inside rock -> sd = -1.0.
	check(std::fabs(sdf[15 * NX + 20] - (-1.0f)) < 1.0e-4f, "SDF inside rock center is -radius");
	// Cell (24, 15) is at (+2.0, 0.0) -> 1.0 m outside rock, > 3 m from banks -> +1.0.
	check(std::fabs(sdf[15 * NX + 24] - 1.0f) < 1.0e-4f, "SDF 1m outside rock is +1.0");
	// Bank row j=0 is dry -> <= 0.
	check(sdf[10] <= 0.0f, "SDF on dry bank is <= 0");
}

void test_bridson_curl_circle_obstacle() {
	constexpr int32_t NX = 129;
	constexpr int32_t NZ = 129;
	constexpr float STEP = 0.25f;
	constexpr float ORIGIN = -16.0f;
	constexpr float BASE_SPEED = 0.7f;

	std::vector<float> vx(NX * NZ, BASE_SPEED);
	std::vector<float> vz(NX * NZ, 0.0f);
	std::vector<float> fade(NX * NZ, 1.0f);

	ttwater::FlowObstacle pier;
	pier.kind = ttwater::ObstacleKind::Circle;
	pier.cx = 0.0f;
	pier.cz = 0.0f;
	pier.rx = 1.0f;
	pier.rz = 1.0f;

	std::vector<float> bow;
	std::vector<float> wake;
	ttwater::apply_bridson_obstacle_wrap(
			vx.data(), vz.data(), fade.data(), NX, NZ, ORIGIN, ORIGIN, STEP, STEP, &pier, 1, bow, wake);

	// 1. Exact discrete divergence-free property: div_h(v - v_0) == 0 everywhere in interior.
	float max_div = 0.0f;
	for (int32_t j = 2; j < NZ - 2; ++j) {
		for (int32_t i = 2; i < NX - 2; ++i) {
			const float dvx_dx = (vx[j * NX + (i + 1)] - vx[j * NX + (i - 1)]) / (2.0f * STEP);
			const float dvz_dz = (vz[(j + 1) * NX + i] - vz[(j - 1) * NX + i]) / (2.0f * STEP);
			const float div = std::fabs(dvx_dx + dvz_dz);
			if (div > max_div) {
				max_div = div;
			}
		}
	}
	check(max_div < 1.0e-4f, "circular obstacle Bridson flow is discretely divergence-free (< 1e-4)");

	auto idx_at = [](float wx, float wz) -> size_t {
		const int32_t i = static_cast<int32_t>(std::lround((wx - ORIGIN) / STEP));
		const int32_t j = static_cast<int32_t>(std::lround((wz - ORIGIN) / STEP));
		return static_cast<size_t>(j) * NX + static_cast<size_t>(i);
	};

	// 2. Upstream stagnation & lateral parting around nose (-1.25, 0) and (-1.25, +-0.75).
	const size_t nose = idx_at(-1.25f, 0.0f);
	check(vx[nose] < BASE_SPEED * 0.45f, "upstream stagnation slows flow at obstacle nose");
	const size_t part_pos = idx_at(-1.25f, 0.75f);
	const size_t part_neg = idx_at(-1.25f, -0.75f);
	check(vz[part_pos] > 0.08f, "upstream flow parts toward +Z on upper shoulder");
	check(vz[part_neg] < -0.08f, "upstream flow parts toward -Z on lower shoulder");
	check(std::fabs(vz[part_pos] + vz[part_neg]) < 1.0e-4f, "parting is symmetric about centerline");

	// 3. Flank acceleration & tangential slip at (0, +-1.25).
	const size_t flank_pos = idx_at(0.0f, 1.25f);
	const size_t flank_neg = idx_at(0.0f, -1.25f);
	check(vx[flank_pos] > BASE_SPEED * 1.15f, "flank +Z accelerates tangentially (> 1.15x)");
	check(vx[flank_neg] > BASE_SPEED * 1.15f, "flank -Z accelerates tangentially (> 1.15x)");
	check(std::fabs(vz[flank_pos]) < 0.05f, "flank +Z has near-zero normal component");

	// 4. Downstream lee wake deceleration behind obstacle at (+2.5, 0).
	const size_t lee = idx_at(2.5f, 0.0f);
	check(vx[lee] < BASE_SPEED * 0.80f, "downstream lee behind obstacle decelerates");

	// 5. Bow-wave B peaks upstream vs downstream, and wake A peaks downstream vs upstream.
	const size_t bow_up = idx_at(-1.25f, 0.0f);
	const size_t bow_down = idx_at(1.25f, 0.0f);
	check(bow[bow_up] > 0.55f, "bow wave strong on upstream nose");
	check(bow[bow_up] > bow[bow_down] * 2.0f, "bow wave concentrates on upstream side");
	const size_t wake_arm = idx_at(2.5f, 1.5f);
	const size_t wake_up = idx_at(-2.5f, 1.5f);
	check(wake[wake_arm] > 0.35f, "downstream V-wake arm mask active behind pier");
	check(wake[wake_up] < 1.0e-5f, "wake mask is zero upstream of pier");

	// 6. Far field is untouched.
	const size_t far_pt = idx_at(-12.0f, -12.0f);
	check(std::fabs(vx[far_pt] - BASE_SPEED) < 1.0e-6f && std::fabs(vz[far_pt]) < 1.0e-6f,
			"far field equals ambient velocity identically");
}

void test_bridson_curl_obb_obstacle() {
	constexpr int32_t NX = 129;
	constexpr int32_t NZ = 129;
	constexpr float STEP = 0.25f;
	constexpr float ORIGIN = -16.0f;
	constexpr float BASE_SPEED = 0.7f;

	std::vector<float> vx(NX * NZ, BASE_SPEED);
	std::vector<float> vz(NX * NZ, 0.0f);
	std::vector<float> fade(NX * NZ, 1.0f);

	// Rotated stone bridge pier OBB (yaw = 30 deg).
	ttwater::FlowObstacle obb;
	obb.kind = ttwater::ObstacleKind::Obb;
	obb.cx = 0.0f;
	obb.cz = 0.0f;
	obb.rx = 1.2f;
	obb.rz = 0.6f;
	const float yaw = 0.5235987756f;
	obb.cos_yaw = std::cos(yaw);
	obb.sin_yaw = std::sin(yaw);

	std::vector<float> bow;
	std::vector<float> wake;
	ttwater::apply_bridson_obstacle_wrap(
			vx.data(), vz.data(), fade.data(), NX, NZ, ORIGIN, ORIGIN, STEP, STEP, &obb, 1, bow, wake);

	float max_div = 0.0f;
	for (int32_t j = 2; j < NZ - 2; ++j) {
		for (int32_t i = 2; i < NX - 2; ++i) {
			const float dvx_dx = (vx[j * NX + (i + 1)] - vx[j * NX + (i - 1)]) / (2.0f * STEP);
			const float dvz_dz = (vz[(j + 1) * NX + i] - vz[(j - 1) * NX + i]) / (2.0f * STEP);
			const float div = std::fabs(dvx_dx + dvz_dz);
			if (div > max_div) {
				max_div = div;
			}
		}
	}
	check(max_div < 1.0e-4f, "OBB obstacle Bridson flow is discretely divergence-free (< 1e-4)");

	float max_bow = 0.0f;
	float max_wake = 0.0f;
	float max_flank = 0.0f;
	for (size_t k = 0; k < NX * NZ; ++k) {
		max_bow = std::max(max_bow, bow[k]);
		max_wake = std::max(max_wake, wake[k]);
		const float spd = std::hypot(vx[k], vz[k]);
		if (spd > max_flank) {
			max_flank = spd;
		}
	}
	check(max_bow > 0.5f, "OBB generates upstream bow wave");
	check(max_wake > 0.35f, "OBB generates downstream V-wake");
	check(max_flank > BASE_SPEED * 1.15f, "OBB generates flank acceleration");
}

void test_bake_determinism_and_timing() {
	auto make_scene = [](int32_t n) {
		const float extent = 64.0f;
		const float step = extent / static_cast<float>(n);
		const float origin = -extent * 0.5f + step * 0.5f;
		struct Scene {
			std::vector<uint8_t> wet;
			std::vector<float> pts;
			std::vector<float> hw;
			std::vector<ttwater::FlowObstacle> obs;
			ttwater::RiverCourse course;
			ttwater::WaterFlowBakeInput input;
		};
		Scene s;
		s.wet.assign(static_cast<size_t>(n) * static_cast<size_t>(n), 0);
		for (int32_t j = 0; j < n; ++j) {
			const float wz = origin + j * step;
			for (int32_t i = 0; i < n; ++i) {
				const float wx = origin + i * step;
				const float river_z = 5.0f * std::sin(wx * 0.09f);
				if (std::fabs(wz - river_z) <= 4.0f) {
					s.wet[static_cast<size_t>(j) * n + i] = 1;
				}
			}
		}
		for (int32_t k = 0; k < 64; ++k) {
			const float wx = -30.0f + 60.0f * static_cast<float>(k) / 63.0f;
			const float wz = 5.0f * std::sin(wx * 0.09f);
			s.pts.push_back(wx);
			s.pts.push_back(wz);
			s.hw.push_back(3.5f);
		}
		// 6 river obstacles (bridge piers & boulders along the river).
		for (int32_t o = 0; o < 6; ++o) {
			ttwater::FlowObstacle fo;
			fo.kind = (o % 2 == 0) ? ttwater::ObstacleKind::Circle : ttwater::ObstacleKind::Obb;
			fo.cx = -20.0f + o * 8.0f;
			fo.cz = 5.0f * std::sin(fo.cx * 0.09f) + ((o % 2 == 0) ? 0.6f : -0.5f);
			fo.rx = 0.7f;
			fo.rz = (o % 2 == 0) ? 0.7f : 0.45f;
			fo.cos_yaw = 0.9659258f;
			fo.sin_yaw = 0.2588190f;
			s.obs.push_back(fo);
		}
		s.course.points_xz = s.pts.data();
		s.course.half_widths = s.hw.data();
		s.course.point_count = static_cast<int32_t>(s.hw.size());
		s.course.speed = 0.85f;
		s.course.bank_m = 0.75f;

		s.input.nx = n;
		s.input.nz = n;
		s.input.origin_x = origin;
		s.input.origin_z = origin;
		s.input.step_x = step;
		s.input.step_z = step;
		s.input.wet_mask = s.wet.data();
		s.input.rivers = &s.course;
		s.input.river_count = 1;
		s.input.obstacles = s.obs.data();
		s.input.obstacle_count = static_cast<int32_t>(s.obs.size());
		s.input.smoothing_m = 0.75f;
		s.input.bank_fade_passes = n >= 512 ? 3 : 1;
		s.input.edge_inset = 1;
		s.input.rgba8 = true;
		return s;
	};

	// Determinism on 256x256.
	auto s256 = make_scene(256);
	s256.course.points_xz = s256.pts.data();
	s256.course.half_widths = s256.hw.data();
	s256.input.wet_mask = s256.wet.data();
	s256.input.rivers = &s256.course;
	s256.input.obstacles = s256.obs.data();
	const auto a = ttwater::bake_water_flow(s256.input);
	const auto b = ttwater::bake_water_flow(s256.input);
	check(a.pixels.size() == 256u * 256u * 4u, "256x256 RGBA8 pixel count");
	check(a.pixels == b.pixels, "bake_water_flow is bit-for-bit deterministic");

	// Timing on 256x256 (best of 5).
	double best_256_ms = 1.0e9;
	for (int iter = 0; iter < 5; ++iter) {
		const auto t0 = std::chrono::steady_clock::now();
		const auto res = ttwater::bake_water_flow(s256.input);
		const auto t1 = std::chrono::steady_clock::now();
		const double ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
		if (ms < best_256_ms) {
			best_256_ms = ms;
		}
		check(!res.pixels.empty(), "256x256 result non-empty");
	}

	// Timing on 512x512 (best of 5).
	auto s512 = make_scene(512);
	s512.course.points_xz = s512.pts.data();
	s512.course.half_widths = s512.hw.data();
	s512.input.wet_mask = s512.wet.data();
	s512.input.rivers = &s512.course;
	s512.input.obstacles = s512.obs.data();
	double best_512_ms = 1.0e9;
	for (int iter = 0; iter < 5; ++iter) {
		const auto t0 = std::chrono::steady_clock::now();
		const auto res = ttwater::bake_water_flow(s512.input);
		const auto t1 = std::chrono::steady_clock::now();
		const double ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
		if (ms < best_512_ms) {
			best_512_ms = ms;
		}
		check(res.pixels.size() == 512u * 512u * 4u, "512x512 RGBA8 pixel count");
	}

	// Timing wrap_water_flow_rgba8 on 256x256.
	std::vector<uint8_t> rg256(256u * 256u * 2u, ttwater::FLOW_STILL_BYTE);
	for (size_t k = 0; k < 256u * 256u; ++k) {
		if (s256.wet[k]) {
			rg256[k * 2] = 220;
			rg256[k * 2 + 1] = 128;
		}
	}
	ttwater::WaterFlowWrapInput win;
	win.nx = 256;
	win.nz = 256;
	win.origin_x = s256.input.origin_x;
	win.origin_z = s256.input.origin_z;
	win.step_x = s256.input.step_x;
	win.step_z = s256.input.step_z;
	win.rg_flow = rg256.data();
	win.wet_mask = s256.wet.data();
	win.obstacles = s256.obs.data();
	win.obstacle_count = static_cast<int32_t>(s256.obs.size());
	double best_wrap_ms = 1.0e9;
	for (int iter = 0; iter < 5; ++iter) {
		const auto t0 = std::chrono::steady_clock::now();
		const auto wres = ttwater::wrap_water_flow_rgba8(win);
		const auto t1 = std::chrono::steady_clock::now();
		const double ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
		if (ms < best_wrap_ms) {
			best_wrap_ms = ms;
		}
		check(wres.pixels.size() == 256u * 256u * 4u, "wrap_water_flow_rgba8 256x256 pixel count");
	}

	std::printf(
			"[PASS] water_flow_core (256x256 bake=%.2f ms, 512x512 bake=%.2f ms, 256x256 wrap=%.2f ms)\n",
			best_256_ms,
			best_512_ms,
			best_wrap_ms);
	// Under sanitizer builds (-fsanitize=address,undefined) execution is ~3x slower, so enforce
	// strict < 3 ms target on non-sanitized release builds and generous safety cap under ASan.
#if defined(__SANITIZE_ADDRESS__)
	check(best_256_ms < 25.0, "256x256 bake < 25 ms under ASan");
	check(best_512_ms < 60.0, "512x512 bake < 60 ms under ASan");
#elif defined(__has_feature)
#if __has_feature(address_sanitizer)
	check(best_256_ms < 25.0, "256x256 bake < 25 ms under ASan");
	check(best_512_ms < 60.0, "512x512 bake < 60 ms under ASan");
#else
	check(best_256_ms < 3.0, "256x256 bake < 3.0 ms");
	check(best_512_ms < 3.0, "512x512 bake < 3.0 ms");
	check(best_wrap_ms < 3.0, "256x256 wrap < 3.0 ms");
#endif
#else
	check(best_256_ms < 3.0, "256x256 bake < 3.0 ms");
	check(best_512_ms < 3.0, "512x512 bake < 3.0 ms");
	check(best_wrap_ms < 3.0, "256x256 wrap < 3.0 ms");
#endif
}

void test_debris_sim_advection_bounce_and_speed() {
	constexpr int32_t NX = 65;
	constexpr int32_t NZ = 65;
	constexpr float STEP = 0.25f;
	constexpr float ORIGIN = -8.0f;
	std::vector<float> w(NX * NZ, -1.0e9f);
	std::vector<float> ew(NX * NZ, -1.0e9f);
	std::vector<float> shore(NX * NZ, -4.0f);
	std::vector<float> spawns;
	for (int32_t j = 0; j < NZ; ++j) {
		const float wz = ORIGIN + j * STEP;
		const float d_bank = 4.0f - std::fabs(wz);
		for (int32_t i = 0; i < NX; ++i) {
			const size_t k = static_cast<size_t>(j) * NX + i;
			shore[k] = d_bank;
			if (d_bank > 0.0f) {
				w[k] = 0.0f;
				ew[k] = 0.0f;
				if (d_bank >= 0.3f && (i % 4 == 0) && (j % 4 == 0)) {
					spawns.push_back(ORIGIN + i * STEP);
					spawns.push_back(wz);
				}
			}
		}
	}
	std::vector<uint8_t> rg(NX * NZ * 2, ttwater::FLOW_STILL_BYTE);
	for (size_t k = 0; k < NX * NZ; ++k) {
		rg[k * 2] = 236; // +X flow (~0.85)
		rg[k * 2 + 1] = 128;
	}
	const float pal[8] = {0.3f, 0.7f, 0.25f, 1.0f, 0.9f, 0.85f, 0.4f, 1.0f};
	ttwater::DebrisSim sim;
	sim.sync(256, NX, NZ, ORIGIN, ORIGIN, STEP, STEP, w.data(), ew.data(), shore.data(),
			rg.data(), NX, NZ, 2, spawns.data(), static_cast<int32_t>(spawns.size() / 2), pal, 2, false);
	check(sim.count == 256 && sim.buf.size() == 256u * 16u, "DebrisSim synced 256 instances");

	// Advection downstream.
	sim.set_particle(0, -2.0f, 0.0f, 0.5f, 0.0f);
	for (int s = 0; s < 10; ++s) {
		sim.step(0.05f);
	}
	float px0 = 0.0f, pz0 = 0.0f;
	sim.get_particle_xz(0, px0, pz0);
	check(px0 > -1.75f, "DebrisSim advects downstream along +X flow");

	// Bank bounce near +Z shore.
	sim.set_particle(1, 0.0f, 3.88f, 0.2f, 0.6f);
	sim.step(0.05f);
	float px1 = 0.0f, pz1 = 0.0f;
	sim.get_particle_xz(1, px1, pz1);
	check(pz1 < 3.88f, "DebrisSim bounces gently inward off bank");

	// Timing benchmark for 256 instances.
	double best_ms = 1.0e9;
	for (int iter = 0; iter < 20; ++iter) {
		const auto t0 = std::chrono::steady_clock::now();
		sim.step(0.016f);
		const auto t1 = std::chrono::steady_clock::now();
		const double ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
		if (ms < best_ms) {
			best_ms = ms;
		}
	}
	std::printf("[PASS] water_debris_core (256 instances step=%.4f ms)\n", best_ms);
#if !defined(__SANITIZE_ADDRESS__)
#if !defined(__has_feature) || !__has_feature(address_sanitizer)
	check(best_ms < 0.04, "DebrisSim 256-instance step < 0.04 ms");
#endif
#endif

	// Extreme OOB / non-finite obstacles must be safely rejected with zero UBSan float-cast-overflow.
	std::vector<float> oob_vx(32 * 32, 0.5f);
	std::vector<float> oob_vz(32 * 32, 0.0f);
	std::vector<float> oob_fade(32 * 32, 1.0f);
	std::vector<float> oob_bow;
	std::vector<float> oob_wake;
	std::vector<ttwater::FlowObstacle> bad_obs(4);
	bad_obs[0] = {ttwater::ObstacleKind::Circle, 1.0e20f, 1.0e20f, 1.0f, 1.0f, 1.0f, 0.0f};
	bad_obs[1] = {ttwater::ObstacleKind::Circle, -1.0e20f, -1.0e20f, 1.0e15f, 1.0e15f, 1.0f, 0.0f};
	bad_obs[2] = {ttwater::ObstacleKind::Obb, std::numeric_limits<float>::quiet_NaN(), 0.0f, 1.0f, 1.0f, 1.0f, 0.0f};
	bad_obs[3] = {ttwater::ObstacleKind::Circle, 0.0f, std::numeric_limits<float>::infinity(), 1.0f, 1.0f, 1.0f, 0.0f};
	ttwater::apply_bridson_obstacle_wrap(
			oob_vx.data(), oob_vz.data(), oob_fade.data(), 32, 32, -4.0f, -4.0f, 0.25f, 0.25f,
			bad_obs.data(), static_cast<int32_t>(bad_obs.size()), oob_bow, oob_wake);
	check(std::fabs(oob_vx[16 * 32 + 16] - 0.5f) < 1.0e-6f && oob_bow[16 * 32 + 16] == 0.0f,
			"extreme OOB and NaN/Inf obstacles safely ignored with zero overflow");

	// DebrisSim downsamples grids > 512 per axis to avoid 50 MB full-map copies on 512 m maps.
	constexpr int32_t BIG = 1025;
	std::vector<float> big_w(static_cast<size_t>(BIG) * BIG, 0.0f);
	std::vector<float> big_sh(static_cast<size_t>(BIG) * BIG, 2.0f);
	ttwater::DebrisSim big_sim;
	big_sim.sync(64, BIG, BIG, -128.0f, -128.0f, 0.25f, 0.25f, big_w.data(), big_w.data(), big_sh.data(),
			nullptr, 0, 0, 2, spawns.data(), static_cast<int32_t>(spawns.size() / 2), pal, 2, false);
	check(big_sim.nx <= 512 && big_sim.nz <= 512, "DebrisSim downsamples >512 grids to cap RAM");
}

} // namespace

int main() {
	test_exact_edt_2d_and_bank_obstacle_sdf();
	test_bridson_curl_circle_obstacle();
	test_bridson_curl_obb_obstacle();
	test_bake_determinism_and_timing();
	test_debris_sim_advection_bounce_and_speed();
	if (g_failures != 0) {
		std::fprintf(stderr, "WATER_FLOW_CORE TESTS FAILED (%d failures)\n", g_failures);
		return 1;
	}
	std::printf("ALL WATER_FLOW_CORE PURE C++17 TESTS PASSED.\n");
	return 0;
}
