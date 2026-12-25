// Standalone pure C++17 unit & sanitizer test for native/core/terra_open_core.{h,cpp}.
// Compiled and run both at -O2 and under ASan + UBSan + libc++ extensive hardening.
#include "terra_open_core.h"

#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <vector>

using namespace ttopen;

static void check(bool cond, const char *msg) {
	if (!cond) {
		std::fprintf(stderr, "FAIL: %s\n", msg);
		std::exit(1);
	}
}

static uint32_t lcg(uint32_t &s) {
	s = s * 1664525u + 1013904223u;
	return s;
}

static void test_zones_partial_and_mt_parity() {
	const int32_t sx = 520;
	const int32_t sz = 520;
	const size_t n = size_t(sx) * size_t(sz);
	std::vector<uint8_t> slots(n), density(n), weights(n * 8), wet(n * 4);
	uint32_t rng = 12345u;
	for (size_t i = 0; i < n; i++) {
		const uint32_t r = lcg(rng) % 100u;
		slots[i] = r < 50 ? 1 : (r < 68 ? 2 : (r < 85 ? 3 : 0));
		density[i] = uint8_t(lcg(rng) & 255u);
		wet[i * 4] = (lcg(rng) % 10u == 0) ? uint8_t(lcg(rng) & 255u) : 0;
		wet[i * 4 + 1] = (lcg(rng) % 15u == 0) ? uint8_t(lcg(rng) & 255u) : 0;
		wet[i * 4 + 2] = 0;
		wet[i * 4 + 3] = 0;
		for (int e = 0; e < 4; e++) {
			weights[i * 4 + size_t(e)] = uint8_t(lcg(rng) % 4u);
			weights[n * 4 + i * 4 + size_t(e)] = (lcg(rng) & 1u) ? uint8_t(lcg(rng) % 180u) : 0;
		}
	}

	const int32_t biome_ch[3] = { 0, -1, -1 };
	const float biome_tgt[3] = { 0.0f, 0.0f, 0.0f };
	const int32_t surf_ch[4] = { 1, 2, 3, -1 };
	const float surf_tgt[4] = { 1.0f, 1.0f, 1.0f, 0.0f };
	const uint8_t surf_char[4] = { 0, 0, 0, 1 };
	const int32_t biome_tgts[3] = { -1, 0, 2 };

	ZoneInputs in;
	in.sx = sx;
	in.sz = sz;
	in.base[0] = 1.0f;
	in.biome_channel = biome_ch;
	in.biome_target = biome_tgt;
	in.biome_count = 3;
	in.surface_channel = surf_ch;
	in.surface_target = surf_tgt;
	in.surface_char = surf_char;
	in.surface_count = 4;
	in.surface_char_count = 4;
	in.biome_targets = biome_tgts;
	in.biome_targets_count = 3;
	in.dominant = -1;
	in.has_biomes = true;
	in.has_surfaces = true;
	in.has_wet = true;
	in.slots = slots.data();
	in.slots_size = slots.size();
	in.density = density.data();
	in.density_size = density.size();
	in.weights = weights.data();
	in.weights_size = weights.size();
	in.wet = wet.data();
	in.wet_size = wet.size();

	const RectI full{ 0, 0, sx, sz };
	std::vector<uint8_t> z_st(n * 4), z_mt(n * 4);
	std::vector<uint8_t> c_st(n), c_mt(n);
	std::vector<uint8_t> b_st(n * 4), b_mt(n * 4);

	check(zone_region(in, full, z_st.data(), false), "zone_region ST");
	check(zone_region(in, full, z_mt.data(), true), "zone_region MT");
	check(z_st == z_mt, "zone_region ST == MT bit-exact");

	check(char_region(in, full, c_st.data(), false), "char_region ST");
	check(char_region(in, full, c_mt.data(), true), "char_region MT");
	check(c_st == c_mt, "char_region ST == MT bit-exact");

	check(biome_region(in, full, b_st.data(), false), "biome_region ST");
	check(biome_region(in, full, b_mt.data(), true), "biome_region MT");
	check(b_st == b_mt, "biome_region ST == MT bit-exact");

	// Verify partial rects (center, edges, corners, 1x1, compact COW-free slice) match whole build bit-exact.
	const RectI rects[] = {
		{ 0, 0, 12, 9 },
		{ sx - 7, 0, 7, 11 },
		{ 0, sz - 8, 10, 8 },
		{ sx - 1, sz - 1, 1, 1 },
		{ 123, 211, 47, 63 },
		{ sx - 1, 100, 1, 30 },
		{ 50, 0, 40, 1 },
	};
	for (const RectI &r : rects) {
		std::vector<uint8_t> pz(size_t(r.w) * size_t(r.h) * 4);
		std::vector<uint8_t> pc(size_t(r.w) * size_t(r.h));
		std::vector<uint8_t> pb(size_t(r.w) * size_t(r.h) * 4);
		check(zone_region(in, r, pz.data(), false), "partial zone_region");
		check(char_region(in, r, pc.data(), false), "partial char_region");
		check(biome_region(in, r, pb.data(), false), "partial biome_region");
		for (int32_t y = 0; y < r.h; y++) {
			for (int32_t x = 0; x < r.w; x++) {
				const size_t full_i = size_t(r.y + y) * size_t(sx) + size_t(r.x + x);
				const size_t loc_i = size_t(y) * size_t(r.w) + size_t(x);
				check(std::memcmp(&pz[loc_i * 4], &z_st[full_i * 4], 4) == 0, "partial zone == whole");
				check(pc[loc_i] == c_st[full_i], "partial char == whole");
				check(std::memcmp(&pb[loc_i * 4], &b_st[full_i * 4], 4) == 0, "partial biome == whole");
			}
		}

		// Compact local snapshot slice parity (eliminates 58.8 MB COW on 512 m edits).
		const int32_t sx0 = std::max<int32_t>(r.x - ZONE_BLUR, 0);
		const int32_t sy0 = std::max<int32_t>(r.y - ZONE_BLUR, 0);
		const int32_t sx1 = std::min<int32_t>(r.end_x() + ZONE_BLUR, sx);
		const int32_t sy1 = std::min<int32_t>(r.end_y() + ZONE_BLUR, sz);
		const RectI src{ sx0, sy0, sx1 - sx0, sy1 - sy0 };
		const size_t sm = size_t(src.w) * size_t(src.h);
		std::vector<uint8_t> s_slots(sm), s_density(sm), s_weights(sm * 8), s_wet(sm * 4);
		check(slice_grid_rect(slots.data(), slots.size(), sx, sz, 1, src, s_slots.data()), "slice slots");
		check(slice_grid_rect(density.data(), density.size(), sx, sz, 1, src, s_density.data()), "slice density");
		check(slice_surface_weights_rect(weights.data(), weights.size(), sx, sz, src, s_weights.data()), "slice weights");
		check(slice_grid_rect(wet.data(), wet.size(), sx, sz, 4, src, s_wet.data()), "slice wet");

		ZoneInputs loc = in;
		loc.sx = src.w;
		loc.sz = src.h;
		loc.slots = s_slots.data();
		loc.slots_size = s_slots.size();
		loc.density = s_density.data();
		loc.density_size = s_density.size();
		loc.weights = s_weights.data();
		loc.weights_size = s_weights.size();
		loc.wet = s_wet.data();
		loc.wet_size = s_wet.size();
		const RectI loc_out{ r.x - src.x, r.y - src.y, r.w, r.h };
		std::vector<uint8_t> lz(size_t(r.w) * size_t(r.h) * 4);
		std::vector<uint8_t> lc(size_t(r.w) * size_t(r.h));
		std::vector<uint8_t> lb(size_t(r.w) * size_t(r.h) * 4);
		check(zone_region(loc, loc_out, lz.data(), false), "sliced zone_region");
		check(char_region(loc, loc_out, lc.data(), false), "sliced char_region");
		check(biome_region(loc, loc_out, lb.data(), false), "sliced biome_region");
		check(lz == pz, "sliced snapshot zone == full-grid zone");
		check(lc == pc, "sliced snapshot char == full-grid char");
		check(lb == pb, "sliced snapshot biome == full-grid biome");
	}
}

static void test_cover_sparse_open_line_mt_parity() {
	const int32_t sx = 513;
	const int32_t sz = 513;
	const size_t n = size_t(sx) * size_t(sz);
	const float ext = 128.0f;
	const float step = ext / float(sx - 1);
	const float half = ext * 0.5f;

	const Vec2f line[3] = { { -80.0f, -40.0f }, { 0.0f, 5.0f }, { 80.0f, 45.0f } };
	const ClearingSpec clearings[2] = { { -25.0f, 20.0f, 10.0 }, { 30.0f, -18.0f, 12.0 } };

	StartingCoverParams cp;
	cp.sx = sx;
	cp.sz = sz;
	cp.step_x = step;
	cp.step_z = step;
	cp.half_x = half;
	cp.half_z = half;
	cp.noise_seed = 1234;
	cp.noise_frequency = 1.0f / 18.0f;
	cp.feather = 12.0;
	cp.glade_line = line;
	cp.glade_line_count = 3;
	cp.glade_half_width = 16.0;
	cp.glade_rise = 12.0;
	cp.glade_near_x = 0.70710678f;
	cp.glade_near_z = 0.70710678f;
	cp.glade_near_open = 30.0;
	cp.glade_near_cap = 0.1;
	cp.glade_near_edge = 0.15;
	cp.clearings = clearings;
	cp.clearing_count = 2;
	cp.has_wood = true;
	cp.wood_density = 0.75;
	cp.wood_side_x = 1.0f;
	cp.wood_side_z = 0.0f;
	cp.wood_lean = 0.6;

	std::vector<uint8_t> slots_st(n), dens_st(n), slots_mt(n), dens_mt(n);
	check(paint_starting_cover(cp, slots_st.data(), dens_st.data(), false), "cover ST");
	check(paint_starting_cover(cp, slots_mt.data(), dens_mt.data(), true), "cover MT");
	check(slots_st == slots_mt && dens_st == dens_mt, "cover ST == MT bit-exact");
	// Edge samples must be feathered to 0.
	check(dens_st[0] == 0 && slots_st[0] == 0, "cover edge sample 0");
	check(dens_st[n - 1] == 0 && slots_st[n - 1] == 0, "cover edge sample end");

	// paint_sparse ST == MT.
	std::vector<uint8_t> w_st(n * 8, 0), w_mt(n * 8, 0);
	PaintSparseParams sp;
	sp.sx = sx;
	sp.sz = sz;
	sp.step_x = step;
	sp.step_z = step;
	sp.half_x = half;
	sp.half_z = half;
	sp.sparse_seed = int32_t((1234 ^ SPARSE_STREAM) & 0x7fffffff);
	sp.sparse_frequency = 1.0f / 20.0f;
	sp.cover_seed = 1234;
	sp.cover_frequency = cp.noise_frequency;
	sp.feather_width = 12.0;
	sp.slot = 0;
	check(paint_sparse(sp, dens_st.data(), dens_st.size(), w_st.data(), w_st.size(), false), "sparse ST");
	check(paint_sparse(sp, dens_st.data(), dens_st.size(), w_mt.data(), w_mt.size(), true), "sparse MT");
	check(w_st == w_mt, "sparse ST == MT bit-exact");
	// Map edge must be fully greened (255).
	check(w_st[n * 4 + 0] == 255, "sparse edge sample weight == 255");

	// paint_open (band + disc) ST == MT on top of existing slot 0 weights.
	PaintOpenParams op;
	op.sx = sx;
	op.sz = sz;
	op.step_x = step;
	op.step_z = step;
	op.half_x = half;
	op.half_z = half;
	op.x0 = 0;
	op.x1 = sx;
	op.z0 = 0;
	op.z1 = sz;
	op.is_disc = false;
	op.line = line;
	op.line_count = 3;
	op.radius = 22.0;
	op.noise_seed = 777;
	op.noise_frequency = 1.0f / 22.0f;
	op.slot = 1;
	check(paint_open(op, w_st.data(), w_st.size(), false), "paint_open band ST");
	check(paint_open(op, w_mt.data(), w_mt.size(), true), "paint_open band MT");
	check(w_st == w_mt, "paint_open band ST == MT bit-exact");

	// paint_line ST == MT.
	PaintLineParams lp;
	lp.sx = sx;
	lp.sz = sz;
	lp.step_x = step;
	lp.step_z = step;
	lp.half_x = half;
	lp.half_z = half;
	lp.box_pos_x = -90.0f;
	lp.box_pos_y = -50.0f;
	lp.box_end_x = 90.0f;
	lp.box_end_y = 55.0f;
	lp.points = line;
	lp.point_count = 3;
	lp.half_width = 4.0;
	lp.soft = 1.5;
	lp.slot = 2;
	const int64_t c1 = paint_line(lp, w_st.data(), w_st.size(), false);
	const int64_t c2 = paint_line(lp, w_mt.data(), w_mt.size(), true);
	check(c1 > 0 && c1 == c2 && w_st == w_mt, "paint_line ST == MT bit-exact");

	// Verify canonical surface weights invariant: descending weights, sum <= 255.
	for (size_t i = 0; i < n; i++) {
		int32_t sum = 0;
		int32_t prev = 256;
		for (int e = 0; e < 4; e++) {
			const int32_t wt = int32_t(w_st[n * 4 + i * 4 + size_t(e)]);
			check(wt <= prev, "canonical descending weight");
			if (wt == 0) {
				check(w_st[i * 4 + size_t(e)] == 0, "unused slot index == 0");
			}
			sum += wt;
			prev = wt;
		}
		check(sum <= 255, "canonical weight sum <= 255");
	}
}

static void test_hostile_safety() {
	const int32_t imax = std::numeric_limits<int32_t>::max();
	const double dnan = std::numeric_limits<double>::quiet_NaN();
	const double dinf = std::numeric_limits<double>::infinity();
	const float fnan = std::numeric_limits<float>::quiet_NaN();
	const float finf = std::numeric_limits<float>::infinity();

	ZoneInputs bad;
	uint8_t dummy[64] = {};
	check(!zone_region(bad, RectI{ 0, 0, 4, 4 }, dummy, false), "zero grid rejected");
	check(!zone_region(bad, RectI{ 0, 0, 4, 4 }, nullptr, false), "null out rejected");
	bad.sx = 4;
	bad.sz = 4;
	check(!zone_region(bad, RectI{ -1, 0, 4, 4 }, dummy, false), "negative rect rejected");
	check(!zone_region(bad, RectI{ 0, 0, 5, 4 }, dummy, false), "oob rect rejected");
	// Signed int32 overflow in RectI x+w / y+h must be rejected without UB.
	check(!zone_region(bad, RectI{ imax, 0, 2, 2 }, dummy, false), "INT32_MAX x+w rejected");
	check(!zone_region(bad, RectI{ 2, 2, imax, 1 }, dummy, false), "INT32_MAX w overflow rejected");
	check(!char_region(bad, RectI{ 0, imax, 1, 2 }, dummy, false), "INT32_MAX char y+h rejected");
	check(!biome_region(bad, RectI{ 1, 1, imax, imax }, dummy, false), "INT32_MAX biome rect rejected");
	check(!char_region(bad, RectI{ 0, 0, 0, 4 }, dummy, false), "empty rect rejected");
	check(!biome_region(bad, RectI{ 0, 0, 4, 4 }, dummy, false), "null biome buffers rejected");
	check(!slice_grid_rect(nullptr, 16, 4, 4, 1, RectI{ 0, 0, 2, 2 }, dummy), "null slice rejected");
	check(!slice_grid_rect(dummy, 64, imax, imax, 4, RectI{ 0, 0, 2, 2 }, dummy), "INT32_MAX slice grid rejected");
	check(!slice_grid_rect(dummy, 64, 4, 4, 1, RectI{ imax, 0, 2, 2 }, dummy), "INT32_MAX slice rect rejected");
	check(!slice_surface_weights_rect(dummy, 8, 4, 4, RectI{ 0, 0, 2, 2 }, dummy), "short weights slice rejected");
	check(!slice_surface_weights_rect(dummy, 64, imax, imax, RectI{ 0, 0, 2, 2 }, dummy),
			"INT32_MAX weights slice rejected");

	StartingCoverParams cp;
	check(!paint_starting_cover(cp, dummy, dummy, false), "empty cover rejected");
	cp.sx = 2;
	cp.sz = 2;
	cp.feather = dnan;
	check(!paint_starting_cover(cp, dummy, dummy + 4, false), "NaN feather rejected");
	cp.feather = dinf;
	check(!paint_starting_cover(cp, dummy, dummy + 4, false), "Inf feather rejected");
	cp.feather = 1.0;
	cp.step_x = fnan;
	check(!paint_starting_cover(cp, dummy, dummy + 4, false), "NaN step_x rejected");
	cp.step_x = 0.25f;
	cp.noise_frequency = finf;
	check(!paint_starting_cover(cp, dummy, dummy + 4, false), "Inf noise_frequency rejected");
	cp.noise_frequency = 0.1f;
	const Vec2f bad_line[2] = { { 0.0f, 0.0f }, { fnan, 1.0f } };
	cp.glade_line = bad_line;
	cp.glade_line_count = 2;
	check(!paint_starting_cover(cp, dummy, dummy + 4, false), "NaN glade point rejected");
	cp.glade_line = nullptr;
	cp.glade_line_count = 0;
	const ClearingSpec bad_cl{ 0.0f, 0.0f, dnan };
	cp.clearings = &bad_cl;
	cp.clearing_count = 1;
	check(!paint_starting_cover(cp, dummy, dummy + 4, false), "NaN clearing radius rejected");

	PaintSparseParams sp;
	sp.sx = 2;
	sp.sz = 2;
	sp.slot = 300;
	check(!paint_sparse(sp, dummy, 4, dummy, 32, false), "oob slot rejected");
	sp.slot = 0;
	sp.sparse_frequency = fnan;
	check(!paint_sparse(sp, dummy, 4, dummy, 32, false), "NaN sparse_frequency rejected");
	sp.sparse_frequency = 0.1f;
	sp.feather_width = dinf;
	check(!paint_sparse(sp, dummy, 4, dummy, 32, false), "Inf feather_width rejected");
	sp.feather_width = 1.0;
	sp.sx = imax;
	sp.sz = imax;
	check(!paint_sparse(sp, dummy, 4, dummy, 32, false), "INT32_MAX sparse grid rejected");

	PaintOpenParams op;
	op.sx = 2;
	op.sz = 2;
	op.is_disc = false;
	op.radius = 5.0;
	op.line = nullptr;
	op.line_count = 2;
	check(!paint_open(op, dummy, 32, false), "null line rejected");
	op.is_disc = true;
	op.radius = dnan;
	check(!paint_open(op, dummy, 32, false), "NaN radius rejected");
	op.radius = dinf;
	check(!paint_open(op, dummy, 32, false), "Inf radius rejected");
	op.radius = 5.0;
	op.at_x = fnan;
	check(!paint_open(op, dummy, 32, false), "NaN disc center rejected");

	PaintLineParams lp;
	lp.sx = 2;
	lp.sz = 2;
	lp.point_count = 1;
	check(paint_line(lp, dummy, 32, false) == -1, "short polyline rejected (-1)");
	const Vec2f ok_line[2] = { { -0.5f, -0.5f }, { 0.5f, 0.5f } };
	lp.points = ok_line;
	lp.point_count = 2;
	lp.half_width = 0.5;
	lp.soft = 0.5;
	lp.half_x = 0.5f;
	lp.half_z = 0.5f;
	// Extreme box extents (-1e20f..+1e20f) must clamp safely in double without float->int32 UB!
	lp.box_pos_x = -1e20f;
	lp.box_pos_y = -1e20f;
	lp.box_end_x = 1e20f;
	lp.box_end_y = 1e20f;
	std::memset(dummy, 0, sizeof(dummy));
	check(paint_line(lp, dummy, 32, false) >= 0, "extreme -1e20f/+1e20f paint_line box safe");
	// Non-finite box / step / points rejected with -1.
	lp.box_pos_x = fnan;
	check(paint_line(lp, dummy, 32, false) == -1, "NaN box_pos_x rejected (-1)");
	lp.box_pos_x = -1.0f;
	lp.step_x = 0.0f;
	check(paint_line(lp, dummy, 32, false) == -1, "zero step_x rejected (-1)");
	lp.step_x = 0.25f;
	lp.points = bad_line;
	check(paint_line(lp, dummy, 32, false) == -1, "NaN polyline point rejected (-1)");
}

static void bench_512m() {
	using Clock = std::chrono::steady_clock;
	const int32_t sx = 2049;
	const int32_t sz = 2049;
	const size_t n = size_t(sx) * size_t(sz);
	const float ext = 512.0f;
	const float step = ext / float(sx - 1);
	const float half = ext * 0.5f;

	std::vector<uint8_t> slots(n), dens(n), weights(n * 8, 0), wet(n * 4, 0), zone_out(n * 4);
	StartingCoverParams cp;
	cp.sx = sx;
	cp.sz = sz;
	cp.step_x = step;
	cp.step_z = step;
	cp.half_x = half;
	cp.half_z = half;
	cp.noise_seed = 1234;
	cp.noise_frequency = 1.0f / 18.0f;
	cp.feather = 12.0;

	auto t0 = Clock::now();
	check(paint_starting_cover(cp, slots.data(), dens.data(), true), "512m cover");
	auto t1 = Clock::now();

	PaintSparseParams sp;
	sp.sx = sx;
	sp.sz = sz;
	sp.step_x = step;
	sp.step_z = step;
	sp.half_x = half;
	sp.half_z = half;
	sp.sparse_seed = int32_t((1234 ^ SPARSE_STREAM) & 0x7fffffff);
	sp.sparse_frequency = 1.0f / 23.8f;
	sp.cover_seed = 1234;
	sp.cover_frequency = cp.noise_frequency;
	sp.feather_width = 12.0;
	sp.slot = 0;
	check(paint_sparse(sp, dens.data(), dens.size(), weights.data(), weights.size(), true), "512m sparse");
	auto t2 = Clock::now();

	const int32_t bch[1] = { 0 };
	const float btgt[1] = { 0.0f };
	const int32_t sch[1] = { 0 };
	const float stgt[1] = { 1.0f };
	ZoneInputs zi;
	zi.sx = sx;
	zi.sz = sz;
	zi.base[0] = 0.0f;
	zi.biome_channel = bch;
	zi.biome_target = btgt;
	zi.biome_count = 1;
	zi.surface_channel = sch;
	zi.surface_target = stgt;
	zi.surface_count = 1;
	zi.has_biomes = true;
	zi.has_surfaces = true;
	zi.has_wet = false;
	zi.slots = slots.data();
	zi.slots_size = slots.size();
	zi.density = dens.data();
	zi.density_size = dens.size();
	zi.weights = weights.data();
	zi.weights_size = weights.size();
	check(zone_region(zi, RectI{ 0, 0, sx, sz }, zone_out.data(), true), "512m zone");
	auto t3 = Clock::now();

	const double cover_ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
	const double sparse_ms = std::chrono::duration<double, std::milli>(t2 - t1).count();
	const double zone_ms = std::chrono::duration<double, std::milli>(t3 - t2).count();
	std::printf("terra_open_core 512m (2049x2049): cover=%.2f ms sparse=%.2f ms zone=%.2f ms\n", cover_ms, sparse_ms,
			zone_ms);
}

static void test_perf10_compose_and_rules_bit_exact() {
	// 1. KIND_LEVEL: 200 overlapping flatten dabs (triggers 64x64 suffix proof) + tier run + hostile NaN/Inf/neg sec.
	terra::Grid g;
	g.init(160, 160, 20.0, 20.0);
	const size_t n = size_t(g.w) * size_t(g.h);
	std::vector<float> h_ref(n), h_fast(n);
	uint32_t rng = 987654u;
	for (size_t i = 0; i < n; i++) {
		const float v = -8.0f + 16.0f * (float(lcg(rng) & 0xffffu) / 65535.0f);
		h_ref[i] = v;
		h_fast[i] = v;
	}
	terra::Prim lp;
	lp.id = 3;
	lp.type = 17;
	// 160 overlapping flatten dabs with gradual slope & flat head (exercises suffix + eq-skip + fallback).
	for (int d = 0; d < 160; d++) {
		const float ax = -8.0f + float(d) * 0.1f;
		const float az = -6.0f + float(d) * 0.08f;
		const float bx = ax + 0.1f;
		const float bz = az + 0.08f;
		const float rad = 9.5f;
		const float ty = d < 40 ? -3.25f : (-3.25f + float(d - 40) * 0.01f);
		const float sec = (d == 159) ? 12.0f : 1.0f; // last dab has k_scale < -36 (tests scalar fallback)
		lp.d.insert(lp.d.end(), { ax, az, bx, bz, rad, ty, sec, 0.0f });
	}
	// Tier up run + tier cut run.
	for (int d = 0; d < 12; d++) {
		lp.d.insert(lp.d.end(), { -4.0f + d * 0.5f, 3.0f, -3.5f + d * 0.5f, 3.5f, 2.5f, 4.5f, 1.0f, 1.0f });
	}
	for (int d = 0; d < 8; d++) {
		lp.d.insert(lp.d.end(), { 1.0f + d * 0.4f, -3.0f, 1.4f + d * 0.4f, -2.5f, 2.0f, -4.0f, 1.0f, 2.0f });
	}
	// Reference level evaluation (mirrors terra_kind_level.cpp).
	auto ref_flatten = [&](size_t k, std::vector<float> &H) {
		const double ax = lp.d[k], az = lp.d[k + 1], bx = lp.d[k + 2], bz = lp.d[k + 3];
		const double rad = lp.d[k + 4], target = lp.d[k + 5], sec = lp.d[k + 6];
		const terra::Rect b =
				g.rect_world(std::min(ax, bx) - rad, std::min(az, bz) - rad, std::max(ax, bx) + rad,
						std::max(az, bz) + rad);
		for (int j = b.y0; j < b.y1; j++) {
			for (int i = b.x0; i < b.x1; i++) {
				const double sx = bx - ax, sz = bz - az;
				const double px = g.wx(i) - ax, pz = g.wz(j) - az;
				const double l2 = sx * sx + sz * sz;
				const double t = l2 > 0.0 ? std::clamp((px * sx + pz * sz) / l2, 0.0, 1.0) : 0.0;
				const double dx = px - sx * t, dz = pz - sz * t;
				const double t2 = (dx * dx + dz * dz) / (rad * rad);
				if (t2 >= 1.0) {
					continue;
				}
				const double w = (1.0 - t2) * (1.0 - t2);
				const double a = 1.0 - terra::det_exp(-4.0 * w * sec);
				float &h = H[size_t(j) * g.w + i];
				h = float(h + (target - h) * a);
			}
		}
	};
	for (int d = 0; d < 160; d++) {
		ref_flatten(size_t(d) * 8, h_ref);
	}
	PreparedLevel pl_flat;
	terra::Prim lp_flat = lp;
	lp_flat.d.resize(160 * 8);
	prepare_level(lp_flat, pl_flat);
	compose_level_rect(pl_flat, g, g.all(), h_fast.data(), 0, 0, 0);
	for (size_t i = 0; i < n; i++) {
		check(std::memcmp(&h_ref[i], &h_fast[i], 4) == 0, "compose_level_rect flatten bit-exact");
	}
	// Check tiled (128x128) compose_level_rect matches whole-map bit-for-bit including tier runs.
	std::vector<float> h_whole = h_ref;
	std::vector<float> h_tiled = h_ref;
	PreparedLevel pl_all;
	prepare_level(lp, pl_all);
	compose_level_rect(pl_all, g, g.all(), h_whole.data(), 0, 0, 0);
	for (int t = 0; t < g.ntiles(); t++) {
		compose_level_rect(pl_all, g, g.tile_rect(t), h_tiled.data(), 0, 0, 0);
	}
	for (size_t i = 0; i < n; i++) {
		check(std::memcmp(&h_whole[i], &h_tiled[i], 4) == 0, "compose_level_rect tile-seam bit-exact");
	}

	// Hostile NaN/Inf/huge floats in KIND_LEVEL (including NaN edge & NaN target) must terminate
	// cleanly with bounded run count and never loop infinitely, UB, or crash.
	terra::Prim hostile;
	hostile.id = 99;
	hostile.type = 17;
	const float qnan = std::numeric_limits<float>::quiet_NaN();
	const float pinf = std::numeric_limits<float>::infinity();
	hostile.d = {
		qnan, 0.0f, 1.0f, 1.0f, 5.0f, 0.0f, 1.0f, 0.0f, // NaN ax, flatten
		0.0f, 0.0f, 1e20f, -1e20f, pinf, 1.0f, -5.0f, 0.0f, // Inf rad, flatten
		0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f, // zero rad, flatten
		0.0f, 0.0f, 1.0f, 1.0f, 3.0f, 2.0f, 1.0f, qnan, // NaN edge (must advance k once)
		0.0f, 0.0f, 1.0f, 1.0f, 3.0f, qnan, 1.0f, 1.0f, // NaN target with tier edge=1
		0.0f, 0.0f, 1.0f, 1.0f, 3.0f, qnan, 1.0f, qnan, // NaN target and NaN edge
	};
	PreparedLevel pl_hostile;
	prepare_level(hostile, pl_hostile);
	check(pl_hostile.runs.size() == 4, "prepare_level terminates on NaN edge/target (1 flatten + 3 tier runs)");
	check(pl_hostile.tier.size() == 3, "prepare_level consumes each NaN tier dab once");
	std::vector<float> h_hostile(n, 1.0f);
	compose_level_rect(pl_hostile, g, g.all(), h_hostile.data(), 0, 0, 0);

	// Non-zero local scratch window (pitch > 0, ox0 > 0, oy0 > 0) for erode-halo path: must match
	// whole-map bit-for-bit with zero pointer-before-buffer UB under ASan.
	{
		const terra::Rect loc_r{ 60, 64, 92, 96 };
		const int lw = loc_r.x1 - loc_r.x0;
		const int lh = loc_r.y1 - loc_r.y0;
		std::vector<float> h_loc(size_t(lw) * size_t(lh));
		for (int j = loc_r.y0; j < loc_r.y1; j++) {
			for (int i = loc_r.x0; i < loc_r.x1; i++) {
				h_loc[size_t(j - loc_r.y0) * size_t(lw) + size_t(i - loc_r.x0)] = h_ref[size_t(j) * g.w + i];
			}
		}
		compose_level_rect(pl_all, g, loc_r, h_loc.data(), lw, loc_r.x0, loc_r.y0);
		for (int j = loc_r.y0; j < loc_r.y1; j++) {
			for (int i = loc_r.x0; i < loc_r.x1; i++) {
				const float got = h_loc[size_t(j - loc_r.y0) * size_t(lw) + size_t(i - loc_r.x0)];
				const float want = h_whole[size_t(j) * g.w + i];
				check(std::memcmp(&got, &want, 4) == 0, "compose_level_rect local scratch window bit-exact");
			}
		}
		terra::Prim hloc_p;
		hloc_p.id = 11;
		hloc_p.type = 1;
		hloc_p.d = { 0.0f, 0.0f, 4.0f, 6.0f, 2.3f };
		terra::Prim rloc_p;
		rloc_p.id = 12;
		rloc_p.type = 2;
		rloc_p.d = { -3.0f, 5.0f, 2.0f, -4.0f, -4.0f, 4.0f, 4.0f };
		std::vector<float> hw_hr(n, 0.5f), hl_hr(size_t(lw) * size_t(lh), 0.5f);
		compose_hill_rect(hloc_p, g, loc_r, hw_hr.data(), 0, 0, 0);
		compose_ridge_rect(rloc_p, g, loc_r, hw_hr.data(), 0, 0, 0);
		compose_hill_rect(hloc_p, g, loc_r, hl_hr.data(), lw, loc_r.x0, loc_r.y0);
		compose_ridge_rect(rloc_p, g, loc_r, hl_hr.data(), lw, loc_r.x0, loc_r.y0);
		for (int j = loc_r.y0; j < loc_r.y1; j++) {
			for (int i = loc_r.x0; i < loc_r.x1; i++) {
				const float got = hl_hr[size_t(j - loc_r.y0) * size_t(lw) + size_t(i - loc_r.x0)];
				const float want = hw_hr[size_t(j) * g.w + i];
				check(std::memcmp(&got, &want, 4) == 0, "compose_hill/ridge_rect local scratch window bit-exact");
			}
		}
	}

	// 2. KIND_HILL bit-exact (prof=2.3, prof=2.0, prof=1.0, prof=-1.0 mesa, prof=-2.0 crater).
	for (float prof : { 2.3f, 2.0f, 1.0f, 0.0f, -1.0f, -2.0f }) {
		terra::Prim hp;
		hp.id = 1;
		hp.type = 1;
		hp.d = { 1.25f, -0.75f, 6.5f, 7.2f, prof };
		std::vector<float> a(n, -1.5f), b(n, -1.5f);
		compose_hill_rect(hp, g, g.all(), a.data(), 0, 0, 0);
		for (int j = 0; j < g.h; j++) {
			for (int i = 0; i < g.w; i++) {
				const double dx = g.wx(i) - double(hp.d[0]), dz = g.wz(j) - double(hp.d[1]);
				const double t2 = (dx * dx + dz * dz) / (double(hp.d[3]) * double(hp.d[3]));
				if (t2 >= 1.0) {
					continue;
				}
				double pr = 0.0;
				if (prof >= 0.0f) {
					pr = terra::det_pow(1.0 - t2, double(prof));
				} else {
					const double t = std::sqrt(std::max(0.0, t2));
					if (prof > -1.5f) {
						pr = t <= 0.55 ? 1.0 : (t < 0.85 ? 1.0 - 0.88 * terra::smoothstep(0.55, 0.85, t) :
														   0.12 * (1.0 - (t - 0.85) / 0.15) * (1.0 - (t - 0.85) / 0.15));
					} else {
						pr = t < 0.72 ? (-1.0 + 1.32 * terra::smoothstep(0.0, 1.0, (t / 0.72) * (t / 0.72))) :
										(0.32 * (1.0 - terra::smoothstep(0.0, 1.0, (t - 0.72) / 0.28)));
					}
				}
				float &hv = b[size_t(j) * g.w + i];
				hv = float(hv + double(hp.d[2]) * pr);
			}
		}
		for (size_t i = 0; i < n; i++) {
			check(std::memcmp(&a[i], &b[i], 4) == 0, "compose_hill_rect bit-exact");
		}
	}

	// 3. KIND_RIDGE bit-exact (prof=2.0 valley trough, prof=2.3).
	for (float prof : { 2.0f, 2.3f }) {
		terra::Prim rp;
		rp.id = 2;
		rp.type = 2;
		rp.d = { -5.0f, 6.5f, prof, -7.0f, -4.0f, 0.5f, 1.0f, 7.5f, 5.0f };
		std::vector<float> a(n, 2.0f), b(n, 2.0f);
		compose_ridge_rect(rp, g, g.all(), a.data(), 0, 0, 0);
		terra::Line l;
		l.x = { -7.0, 0.5, 7.5 };
		l.z = { -4.0, 1.0, 5.0 };
		for (int j = 0; j < g.h; j++) {
			for (int i = 0; i < g.w; i++) {
				double best = 1e30, t;
				for (int s = 0; s < 2; s++) {
					best = std::min(best, terra::seg_d2(l, s, g.wx(i), g.wz(j), t));
				}
				const double t2 = best / (6.5 * 6.5);
				if (t2 >= 1.0) {
					continue;
				}
				float &hv = b[size_t(j) * g.w + i];
				hv = float(hv + (-5.0) * terra::det_pow(1.0 - t2, double(prof)));
			}
		}
		for (size_t i = 0; i < n; i++) {
			check(std::memcmp(&a[i], &b[i], 4) == 0, "compose_ridge_rect bit-exact");
		}
	}

	// 4. rules_rect_fast bit-exact + derived_water_levels_wet.
	std::vector<float> H2(n), WL(n), SL(n), DW(n), DP(n, 3.0f), DF(n, 3.0f), CV(n, 0.0f), LN(n, terra::NO_LEVEL);
	std::vector<uint8_t> PI(n * 4, 2), PW(n * 4, 0), PM(n, 0);
	const float cap_f = float(double(terra::DIST_CAP_WATER) * g.step_min());
	for (size_t i = 0; i < n; i++) {
		H2[i] = float(int(i % 20) - 10) * 0.25f;
		WL[i] = (i % 7 == 0) ? (H2[i] + 0.5f) : (H2[i] - 1.0f);
		SL[i] = float(i % 60);
		DW[i] = (i % 5 == 0) ? float(i % 6) * 0.5f : cap_f;
		PW[i * 4] = uint8_t((i % 11 == 0) ? 200 : 0);
	}
	std::vector<terra::Rule> rules;
	{
		terra::Rule r0;
		r0.cls = 0;
		rules.push_back(r0);
		terra::Rule r1;
		r1.cls = 3;
		r1.terms.push_back(terra::Term{ terra::F_SLOPE, 30.0f, 1e9f, 4.0f });
		rules.push_back(r1);
		terra::Rule r2;
		r2.cls = 5;
		r2.wet = terra::WET_SHORE;
		r2.terms.push_back(terra::Term{ terra::F_BANK, -1e9f, 1.5f, 0.4f });
		rules.push_back(r2);
		terra::Rule r3;
		r3.cls = -1;
		r3.terms.push_back(terra::Term{ terra::F_PAINT, 0.1f, 1e9f, 0.05f });
		rules.push_back(r3);
	}
	terra::FieldInputs fin{ H2.data(), WL.data(), SL.data(), DW.data(), DP.data(), DF.data(), PW.data(), PM.data(),
		PI.data(), CV.data(), LN.data() };
	std::vector<uint8_t> ct_fast(n * 4, 0), ct_tiled(n * 4, 0);
	rules_rect_fast(rules, g, g.all(), fin, ct_fast.data());
	for (int t = 0; t < g.ntiles(); t++) {
		rules_rect_fast(rules, g, g.tile_rect(t), fin, ct_tiled.data());
	}
	check(ct_fast == ct_tiled, "rules_rect_fast tile parity");

	// Direct reference check for float32 (t.hi + t.soft) / (t.lo - t.soft) edge rounding on F_BANK
	// and F_DWATER (hi=10.0f, soft=6e-7f: float(10.0f + 6e-7f) = 10.000001f > double(10.0f) + double(6e-7f)).
	{
		terra::Grid gs;
		gs.init(16, 16, 4.0, 4.0);
		const size_t sn = size_t(gs.w) * size_t(gs.h);
		const float cap_w = float(double(terra::DIST_CAP_WATER) * gs.step_min());
		const float cap_p = float(double(terra::DIST_CAP_PATH) * gs.step_min());
		const float cap_f_s = float(double(terra::DIST_CAP_FOOT) * gs.step_min());
		std::vector<float> sH2(sn, 0.0f), sWL(sn, -1.0f), sSL(sn, 0.0f), sDW(sn, cap_w), sDP(sn, cap_p),
				sDF(sn, cap_f_s), sCV(sn, 0.0f), sLN(sn, terra::NO_LEVEL);
		std::vector<uint8_t> sPI(sn * 4, 0), sPW(sn * 4, 0), sPM(sn, 0);
		// Pick DW so DW - BANK_WANDER_M lands right inside (10.0 + 6e-7, float(10.0f + 6e-7f)).
		// float(13.200001f) - 3.2 = 10.000000762939453, strictly > 10.0000006 and < 10.000000953674316!
		for (size_t i = 0; i < sn; i++) {
			sDW[i] = (i % 2 == 0) ? 13.200001f : cap_w;
		}
		std::vector<terra::Rule> f32_rules;
		{
			terra::Rule b0;
			b0.cls = 0;
			f32_rules.push_back(b0);
			terra::Rule b1;
			b1.cls = 4;
			b1.terms.push_back(terra::Term{ terra::F_BANK, -1e9f, 10.0f, 6e-7f });
			f32_rules.push_back(b1);
			// Also test plain_rules F_DWATER edge where cap_w sits at a float32-rounded boundary.
			terra::Rule b2;
			b2.cls = 6;
			b2.terms.push_back(terra::Term{ terra::F_DWATER, -1e9f, cap_w - 6e-7f, 6e-7f });
			f32_rules.push_back(b2);
		}
		terra::FieldInputs sfin{ sH2.data(), sWL.data(), sSL.data(), sDW.data(), sDP.data(), sDF.data(), sPW.data(),
			sPM.data(), sPI.data(), sCV.data(), sLN.data() };
		std::vector<uint8_t> ct_got(sn * 4, 0), ct_ref(sn * 4, 0);
		rules_rect_fast(f32_rules, gs, gs.all(), sfin, ct_got.data());

		// Reference evaluation matching terra_fields.cpp field_values + rule_weight + rules_rect exactly.
		auto ref_vn = [](double x, double z, uint64_t salt) {
			const double fx = std::floor(x), fz = std::floor(z);
			const uint64_t ix = uint64_t(int64_t(fx)), iz = uint64_t(int64_t(fz));
			auto hh = [&](uint64_t a, uint64_t b) {
				return terra::hash01(int64_t((a * 0x8DA6B343ull) ^ (b * 0xD8163841ull) ^ salt));
			};
			const double tx = x - fx, tz = z - fz;
			const double sx = tx * tx * (3.0 - 2.0 * tx), sz = tz * tz * (3.0 - 2.0 * tz);
			const double a = hh(ix, iz) + (hh(ix + 1, iz) - hh(ix, iz)) * sx;
			const double b = hh(ix, iz + 1) + (hh(ix + 1, iz + 1) - hh(ix, iz + 1)) * sx;
			return a + (b - a) * sz;
		};
		for (int j = 0; j < gs.h; j++) {
			for (int i = 0; i < gs.w; i++) {
				const int64_t o = int64_t(j) * gs.w + i;
				double f[terra::F_COUNT] = {};
				const double depth = std::max(0.0, double(sWL[o]) - sH2[o]);
				f[terra::F_DEPTH] = depth;
				f[terra::F_DWATER] = sDW[o];
				f[terra::F_DPATH] = sDP[o];
				f[terra::F_DFOOT] = sDF[o];
				f[terra::F_WET] = depth > 0.0 ? 1.0 : terra::det_exp(-double(sDW[o]) / 1.2);
				f[terra::F_RISE] = terra::NO_RISE;
				const double bw_n =
						ref_vn(gs.wx(i) / terra::WANDER_BROAD_M, gs.wz(j) / terra::WANDER_BROAD_M, 0x5EA5104Eull) *
								0.72 +
						ref_vn(gs.wx(i) / terra::WANDER_FINE_M + 17.3, gs.wz(j) / terra::WANDER_FINE_M - 4.1,
								0xB0A7F00Dull) *
								0.28;
				f[terra::F_BANK] = double(sDW[o]) - terra::BANK_WANDER_M * terra::smoothstep(0.3, 0.7, bw_n);
				double acc[32] = {};
				double rem = 1.0;
				for (int ri = int(f32_rules.size()) - 1; ri >= 0 && rem > 0.0; ri--) {
					double w = 1.0;
					for (const terra::Term &t : f32_rules[ri].terms) {
						const double val = f[t.field];
						if (t.lo > -1e8f) {
							w *= t.soft > 0.0f ? terra::smoothstep(t.lo - t.soft, t.lo + t.soft, val) :
												 (val >= t.lo ? 1.0 : 0.0);
						}
						if (t.hi < 1e8f) {
							w *= 1.0 -
									(t.soft > 0.0f ? terra::smoothstep(t.hi - t.soft, t.hi + t.soft, val) :
													 (val > t.hi ? 1.0 : 0.0));
						}
					}
					if (w <= 0.0) {
						continue;
					}
					acc[f32_rules[ri].cls] += w * rem;
					rem *= 1.0 - w;
				}
				int a = 0, b = 0;
				double ca = -1.0, cb = -1.0;
				for (int c = 0; c < 32; c++) {
					if (acc[c] > ca) {
						b = a;
						cb = ca;
						a = c;
						ca = acc[c];
					} else if (acc[c] > cb) {
						b = c;
						cb = acc[c];
					}
				}
				const double blend = (ca + cb) > 0.0 && cb > 0.0 ? cb / (ca + cb) : 0.0;
				ct_ref[o * 4 + 0] = uint8_t(a);
				ct_ref[o * 4 + 1] = uint8_t(cb > 0.0 ? b : a);
				ct_ref[o * 4 + 2] = terra::unit_u8(blend);
				ct_ref[o * 4 + 3] = terra::unit_u8(f[terra::F_WET]);
			}
		}
		check(ct_got == ct_ref, "rules_rect_fast F_BANK/F_DWATER float32 edge rounding bit-exact");
	}

	const int dw = (g.w + 1) / 2, dh = (g.h + 1) / 2;
	std::vector<float> dlev(size_t(dw) * dh);
	std::vector<uint8_t> dwet(size_t(dw) * dh);
	derived_water_levels_wet(g, H2.data(), WL.data(), dw, dh, dlev.data(), dwet.data());
	for (int b = 0; b < dh; b++) {
		for (int a = 0; a < dw; a++) {
			const int64_t o = int64_t(2 * b) * g.w + 2 * a;
			const size_t idx = size_t(b) * dw + a;
			if (WL[o] > H2[o]) {
				check(dwet[idx] == 1 && dlev[idx] == WL[o], "derived_water_levels_wet wet");
			} else {
				check(dwet[idx] == 0 && std::isinf(dlev[idx]) && dlev[idx] < 0.0f, "derived_water_levels_wet dry");
			}
		}
	}
}

int main() {
	test_zones_partial_and_mt_parity();
	test_cover_sparse_open_line_mt_parity();
	test_hostile_safety();
	test_perf10_compose_and_rules_bit_exact();
	bench_512m();
	std::printf("terra_open_core_test: ALL PASSED\n");
	return 0;
}
