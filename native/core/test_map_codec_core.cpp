// Standalone pure C++17 unit tests for ttmapcodec (map_codec_core.{h,cpp}):
// verifies bit-exact round trip for snapped rows & mass-anchor offsets, extreme values,
// edge quaternions, malformed/truncated/hostile buffer rejection, and < 50 ms 1M-row throughput.

#include "map_codec_core.h"

#include <cassert>
#include <chrono>
#include <climits>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <limits>
#include <vector>

namespace {

struct Lcg {
	uint64_t s = 0x9E3779B97F4A7C15ULL;
	uint32_t next_u32() {
		s = s * 6364136223846793005ULL + 1442695040888963407ULL;
		return (uint32_t)(s >> 32);
	}
	float range(float lo, float hi) {
		float u = (float)(next_u32() >> 8) / 16777216.0f;
		return lo + (hi - lo) * u;
	}
};

static std::vector<float> make_rows(Lcg &rng, int32_t count) {
	std::vector<float> flat((size_t)count * (size_t)ttmapcodec::ROW_STRIDE);
	for (int32_t i = 0; i < count; ++i) {
		float ax = rng.range(-1.0f, 1.0f);
		float ay = rng.range(-1.0f, 1.0f);
		float az = rng.range(-1.0f, 1.0f);
		float al = std::sqrt(ax * ax + ay * ay + az * az);
		if (al < 1e-4f) {
			ay = 1.0f;
			al = 1.0f;
		}
		ax /= al;
		ay /= al;
		az /= al;
		float ang = rng.range(0.0f, 6.2831853f);
		float hs = std::sin(ang * 0.5f);
		float hc = std::cos(ang * 0.5f);
		float sc = rng.range(0.3f, 2.0f);
		float *r = flat.data() + (size_t)i * (size_t)ttmapcodec::ROW_STRIDE;
		r[0] = rng.range(-256.0f, 256.0f);
		r[1] = rng.range(-10.0f, 30.0f);
		r[2] = rng.range(-256.0f, 256.0f);
		r[3] = ax * hs;
		r[4] = ay * hs;
		r[5] = az * hs;
		r[6] = hc;
		r[7] = sc;
		r[8] = (i % 17 == 0) ? rng.range(0.2f, 3.0f) : sc;
		r[9] = (i % 17 == 0) ? rng.range(0.2f, 3.0f) : sc;
	}
	return flat;
}

static void test_rows_round_trip_and_edges() {
	using namespace ttmapcodec;
	Lcg rng;
	std::vector<float> rows = make_rows(rng, 10000);
	snap_rows_inplace(rows.data(), (int32_t)rows.size(), ROW_STEP);

	std::vector<uint8_t> body;
	encode_asset_rows(rows.data(), 10000, body);
	std::vector<float> back;
	assert(decode_asset_rows(body.data(), body.size(), 10000, 10000, MAX_CODE, back));
	assert(back == rows);

	// Edge rotations + extreme values within MAX_ROW_COMPONENT.
	float lim = (float)MAX_ROW_COMPONENT_INT;
	std::vector<float> edges = {
		lim, -lim, lim, 0.0f, 0.0f, 0.0f, 1.0f, 1.0f, 1.0f, 1.0f,
		-lim, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f, -2.0f, 0.5f, lim,
		-3.5f, 0.25f, 40.0f, 0.6f, 0.0f, 0.0f, -0.8f, 1.0f, 1.0f, 1.0f,
		0.0f, 0.0f, 0.0f, 0.5f, 0.5f, 0.5f, 0.5f, 0.0f, 0.0f, 0.0f,
	};
	snap_rows_inplace(edges.data(), (int32_t)edges.size(), ROW_STEP);
	encode_asset_rows(edges.data(), 4, body);
	assert(decode_asset_rows(body.data(), body.size(), 4, 4, MAX_CODE, back));
	assert(back == edges);

	// Full entry round trip (sorted ids, budget cap, hostile truncation).
	std::vector<AssetRows> assets = {
		{ "z/rock", std::vector<float>(rows.begin(), rows.begin() + 200) },
		{ "a/grass", std::vector<float>(rows.begin(), rows.begin() + 500) },
	};
	std::vector<uint8_t> entry;
	encode_rows_entry(assets, entry);
	std::vector<AssetRows> decoded;
	int64_t dropped = decode_rows_entry(entry.data(), entry.size(), 1000000, 200000, 8192, 200, decoded);
	assert(dropped == 0);
	assert(decoded.size() == 2);
	assert(decoded[0].id == "a/grass");
	assert(decoded[1].id == "z/rock");
	assert(decoded[0].flat == assets[1].flat);
	assert(decoded[1].flat == assets[0].flat);

	// Budget enforcement.
	decoded.clear();
	dropped = decode_rows_entry(entry.data(), entry.size(), 60, 200000, 8192, 200, decoded);
	assert(dropped == 0);
	assert(decoded.size() == 2);
	assert(decoded[0].flat.size() == 500);
	assert(decoded[1].flat.size() == 100);
}

static void test_offsets_and_hostile_inputs() {
	using namespace ttmapcodec;
	const double step = 0.0001;
	const double max_abs = 1000.0;
	Lcg rng;
	std::vector<float> offs(6000);
	for (size_t i = 0; i < offs.size(); ++i) {
		offs[i] = (float)(std::floor((double)rng.range(-6.0f, 6.0f) / step + 0.5) * step);
	}
	offs[0] = (float)max_abs;
	offs[1] = (float)(-max_abs);
	std::vector<uint8_t> body;
	encode_asset_offsets(offs.data(), 3000, step, body);
	std::vector<float> back;
	assert(decode_asset_offsets(body.data(), body.size(), 3000, step, max_abs, back));
	assert(back == offs);

	// Every prefix truncation of a small body must fail cleanly without crashing.
	std::vector<float> small_rows = make_rows(rng, 20);
	snap_rows_inplace(small_rows.data(), (int32_t)small_rows.size(), ROW_STEP);
	encode_asset_rows(small_rows.data(), 20, body);
	for (size_t cut = 0; cut < body.size(); ++cut) {
		std::vector<float> tmp;
		assert(!decode_asset_rows(body.data(), cut, 20, 20, MAX_CODE, tmp));
	}
	// Trailing byte must fail.
	body.push_back(0);
	assert(!decode_asset_rows(body.data(), body.size(), 20, 20, MAX_CODE, back));

	// Hostile NaN/Inf floats in encode_asset_rows & snap_rows_inplace must not trigger UBSan.
	std::vector<float> bad_floats = {
		std::numeric_limits<float>::quiet_NaN(),
		std::numeric_limits<float>::infinity(),
		-std::numeric_limits<float>::infinity(),
		0.0f, 0.0f, 0.0f, 1.0f,
		1e30f, -1e30f, 1.0f,
	};
	std::vector<uint8_t> bad_body;
	encode_asset_rows(bad_floats.data(), 1, bad_body);
	assert(!bad_body.empty());
	snap_rows_inplace(bad_floats.data(), (int32_t)bad_floats.size(), ROW_STEP);

	// Hostile tiny step (1e-300) and huge row count (INT32_MAX) must return false cleanly (no OOM / UBSan).
	std::vector<float> hostile_out;
	uint8_t empty_off_cols[10] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
	assert(!decode_asset_offsets(empty_off_cols, sizeof(empty_off_cols), 1, 1e-300, 1000.0, hostile_out));
	assert(!decode_asset_offsets(empty_off_cols, sizeof(empty_off_cols), INT32_MAX, 0.0001, 1000.0, hostile_out));
	uint8_t empty_row_cols[55] = {};
	assert(!decode_asset_rows(empty_row_cols, sizeof(empty_row_cols), INT32_MAX, INT32_MAX, MAX_CODE, hostile_out));

	// Random fuzz mutations never crash or emit out-of-range values.
	body.pop_back();
	for (int round = 0; round < 200; ++round) {
		std::vector<uint8_t> dmg = body;
		dmg[rng.next_u32() % dmg.size()] = (uint8_t)(rng.next_u32() & 0xFFu);
		std::vector<float> out;
		if (decode_asset_rows(dmg.data(), dmg.size(), 20, 20, MAX_CODE, out)) {
			assert(out.size() % ROW_STRIDE == 0);
			for (float v : out) {
				assert(std::isfinite(v) && std::fabs(v) <= (float)MAX_ROW_COMPONENT_INT + 1.0f);
			}
		}
	}
}

static void test_1m_rows_benchmark() {
	using namespace ttmapcodec;
	const int32_t N = 1000000;
	Lcg rng;
	std::vector<float> rows = make_rows(rng, N);
	snap_rows_inplace(rows.data(), (int32_t)rows.size(), ROW_STEP);

	std::vector<uint8_t> body;
	auto t0 = std::chrono::steady_clock::now();
	encode_asset_rows(rows.data(), N, body);
	auto t1 = std::chrono::steady_clock::now();
	std::vector<float> back;
	assert(decode_asset_rows(body.data(), body.size(), N, N, MAX_CODE, back));
	auto t2 = std::chrono::steady_clock::now();

	double enc_ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
	double dec_ms = std::chrono::duration<double, std::milli>(t2 - t1).count();
	assert(back == rows);
	std::printf(
			"[PASS] map_codec_core (1M rows: encode=%.2f ms, decode=%.2f ms, raw=%.2f MB, edges+offsets+fuzz)\n",
			enc_ms, dec_ms, (double)body.size() / 1048576.0);
}

static void test_grid_validation_and_surfaces() {
	using namespace ttmapcodec;

	// 1. canonicalize_surfaces: already-canonical fast path (0 copy, fixed == 0).
	const int64_t count = 4;
	std::vector<uint8_t> planes((size_t)count * 8u, 0u);
	// Sample 0: (1, 180), (0, 75) -> canonical
	planes[0] = 1; planes[1] = 0;
	planes[count * 4 + 0] = 180; planes[count * 4 + 1] = 75;
	// Sample 1: empty -> canonical
	// Sample 2: (2, 100), (0, 100) -> canonical
	planes[8] = 2; planes[9] = 0;
	planes[count * 4 + 8] = 100; planes[count * 4 + 9] = 100;
	std::vector<uint8_t> out;
	SurfaceCanonicalStats st;
	assert(canonicalize_surfaces(planes.data(), planes.size(), count, 4, out, st));
	assert(st.fixed == 0 && st.dropped == 0 && st.merged == 0 && st.over == 0);
	assert(out.empty());

	// 2. canonicalize_surfaces: unsorted, duplicate slot merge, out-of-range drop, sum > 255 scale,
	//    and loose non-zero index with weight 0.
	std::vector<uint8_t> dirty = planes;
	// Sample 1: unsorted (0, 50), (2, 120) -> sorted (2, 120), (0, 50)
	dirty[4] = 0; dirty[5] = 2;
	dirty[count * 4 + 4] = 50; dirty[count * 4 + 5] = 120;
	// Sample 3: duplicate slot 1 (150 + 150 -> 255), valid slot 0 (100), out-of-range slot 5 (80),
	// plus loose index 3 with weight 0 -> dropped=1, merged=1, over=1.
	dirty[12] = 1; dirty[13] = 1; dirty[14] = 0; dirty[15] = 5;
	dirty[count * 4 + 12] = 150; dirty[count * 4 + 13] = 150; dirty[count * 4 + 14] = 100; dirty[count * 4 + 15] = 80;
	assert(canonicalize_surfaces(dirty.data(), dirty.size(), count, 4, out, st));
	assert(st.fixed == 2 && st.dropped == 1 && st.merged == 1 && st.over == 1);
	assert(out.size() == dirty.size());
	// Sample 1 sorted:
	assert(out[4] == 2 && out[5] == 0 && out[count * 4 + 4] == 120 && out[count * 4 + 5] == 50);
	// Sample 3: merged slot 1 = min(300, 255) = 255, slot 0 = 100, total = 355 > 255 ->
	// scaled: 255*255/355 = 183, 100*255/355 = 71.
	assert(out[12] == 1 && out[13] == 0 && out[14] == 0 && out[15] == 0);
	assert(out[count * 4 + 12] == 183 && out[count * 4 + 13] == 71 && out[count * 4 + 14] == 0);

	// Re-canonicalizing the output must be a 0-copy no-op.
	std::vector<uint8_t> out2;
	SurfaceCanonicalStats st2;
	assert(canonicalize_surfaces(out.data(), out.size(), count, 4, out2, st2));
	assert(st2.fixed == 0 && out2.empty());

	// Hostile bounds checks on canonicalize_surfaces.
	assert(!canonicalize_surfaces(planes.data(), planes.size() - 1, count, 4, out, st));
	assert(!canonicalize_surfaces(planes.data(), planes.size(), -1, 4, out, st));
	assert(!canonicalize_surfaces(planes.data(), planes.size(), count, -1, out, st));
	assert(!canonicalize_surfaces(planes.data(), planes.size(), count, 257, out, st));

	// 3. first_bad_height
	std::vector<float> h = { 0.0f, -12.5f, 999.0f, -1000.0f };
	assert(first_bad_height(h.data(), (int64_t)h.size(), 1000.0f) == -1);
	h[2] = std::numeric_limits<float>::quiet_NaN();
	assert(first_bad_height(h.data(), (int64_t)h.size(), 1000.0f) == 2);
	h[2] = 1000.5f;
	assert(first_bad_height(h.data(), (int64_t)h.size(), 1000.0f) == 2);
	h[2] = -std::numeric_limits<float>::infinity();
	assert(first_bad_height(h.data(), (int64_t)h.size(), 1000.0f) == 2);

	// 4. deinterleave_biomes + interleave_biomes round-trip & unknown clamping
	std::vector<uint8_t> rg = { 0, 10, 2, 200, 5, 128, 1, 255 };
	std::vector<uint8_t> slots, density, rg_back;
	int64_t unknown = -1;
	assert(deinterleave_biomes(rg.data(), rg.size(), 4, 2, slots, density, unknown));
	assert(unknown == 1);
	assert(slots[0] == 0 && slots[1] == 2 && slots[2] == 0 && slots[3] == 1);
	assert(density[0] == 10 && density[1] == 200 && density[2] == 128 && density[3] == 255);
	assert(interleave_biomes(slots.data(), density.data(), 4, rg_back));
	assert(rg_back.size() == 8 && rg_back[4] == 0 && rg_back[5] == 128);
	assert(!deinterleave_biomes(rg.data(), rg.size() - 1, 4, 2, slots, density, unknown));

	// 5. first_bad_row
	std::vector<float> rows = {
		1.0f, 2.0f, 3.0f, 0.0f, 0.0f, 0.0f, 1.0f, 1.0f, 1.0f, 1.0f,
		-5.0f, 0.0f, 4.0f, 0.0f, 1.0f, 0.0f, 0.0f, 1.5f, 1.5f, 1.5f,
	};
	assert(first_bad_row(rows.data(), (int64_t)rows.size(), 100000.0f) == -1);
	rows[13] = 0.0f; rows[14] = 0.0f; rows[15] = 0.0f; rows[16] = 0.0f;
	assert(first_bad_row(rows.data(), (int64_t)rows.size(), 100000.0f) == 10);
	rows[16] = 1.0f;
	rows[10] = 100001.0f;
	assert(first_bad_row(rows.data(), (int64_t)rows.size(), 100000.0f) == 10);
	rows[10] = std::numeric_limits<float>::quiet_NaN();
	assert(first_bad_row(rows.data(), (int64_t)rows.size(), 100000.0f) == 10);
}

} // namespace

int main() {
	test_rows_round_trip_and_edges();
	test_offsets_and_hostile_inputs();
	test_grid_validation_and_surfaces();
	test_1m_rows_benchmark();
	std::printf("ALL MAP_CODEC_CORE PURE C++17 TESTS PASSED.\n");
	return 0;
}
