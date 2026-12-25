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

int main() {
	test_zones_partial_and_mt_parity();
	test_cover_sparse_open_line_mt_parity();
	test_hostile_safety();
	bench_512m();
	std::printf("terra_open_core_test: ALL PASSED\n");
	return 0;
}
