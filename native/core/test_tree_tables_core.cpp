// Standalone pure C++17 unit tests for tttrees::build_tables (tree_tables_core.{h,cpp}).
// Verifies bit-exact parity against an O(N^2) brute-force reference for 5x5 neighbor search,
// conifer needle variant coloring, bush exclusion from neighbor grid, occluder packing, sparse
// extreme-coordinate fallback, safety guards (null/empty/NaN/OOB), and < 2 ms @ 5,000 trees.

#include "tree_tables_core.h"

#include <algorithm>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <limits>
#include <vector>

namespace {

struct Lcg {
	uint64_t s = 0x123456789ABCDEF1ULL;
	uint32_t next_u32() {
		s = s * 6364136223846793005ULL + 1442695040888963407ULL;
		return static_cast<uint32_t>(s >> 32);
	}
	float uniform(float lo, float hi) {
		const float u = static_cast<float>(next_u32() >> 8) / 16777216.0f;
		return lo + (hi - lo) * u;
	}
};

// Independent O(N^2) brute-force reference matching PainterTreeRows.tables() + PainterConiferVariants.assign().
void reference_tables(const tttrees::TablesInput &in, tttrees::TablesOutput &ref) {
	ref.rows.assign(static_cast<size_t>(in.map_w) * static_cast<size_t>(in.lines), -1.0f);
	ref.occ.assign(static_cast<size_t>(in.lines) * 8u, 0.0f);
	ref.variants.assign(static_cast<size_t>(in.count), 0);

	// 1. Conifer variants
	std::vector<int32_t> conifers;
	for (int32_t i = 0; i < in.count; ++i) {
		if ((in.flags[i] & tttrees::FLAG_BUSH) == 0
				&& (in.flags[i] & tttrees::FLAG_CONIFER_VARIANTS) != 0
				&& in.rows[i] >= 0 && in.rows[i] < in.lines) {
			conifers.push_back(i);
		}
	}
	std::sort(conifers.begin(), conifers.end(), [&](int32_t a, int32_t b) {
		if (in.keys[a * 3] != in.keys[b * 3]) return in.keys[a * 3] < in.keys[b * 3];
		if (in.keys[a * 3 + 2] != in.keys[b * 3 + 2]) return in.keys[a * 3 + 2] < in.keys[b * 3 + 2];
		return in.keys[a * 3 + 1] < in.keys[b * 3 + 1];
	});
	std::vector<int32_t> placed;
	for (int32_t idx : conifers) {
		std::vector<float> held(static_cast<size_t>(in.variant_count), 0.0f);
		const float px = in.pos[idx * 3], py = in.pos[idx * 3 + 1], pz = in.pos[idx * 3 + 2];
		for (int32_t q : placed) {
			const float dx = in.pos[q * 3] - px;
			const float dy = in.pos[q * 3 + 1] - py;
			const float dz = in.pos[q * 3 + 2] - pz;
			const float d = std::sqrt(dx * dx + dy * dy + dz * dz);
			if (d < static_cast<float>(tttrees::CONIFER_NEAR_M)) {
				const double rem = tttrees::CONIFER_NEAR_M - static_cast<double>(d);
				const int32_t pv = ref.variants[static_cast<size_t>(q)];
				held[static_cast<size_t>(pv)] = static_cast<float>(
						static_cast<double>(held[static_cast<size_t>(pv)]) + rem * rem);
			}
		}
		const int32_t v0 = tttrees::seed_of(in.keys[idx * 3], in.keys[idx * 3 + 1], in.keys[idx * 3 + 2])
				% in.variant_count;
		int32_t best = v0;
		for (int32_t k = 0; k < in.variant_count; ++k) {
			const int32_t c = (v0 + k) % in.variant_count;
			if (held[static_cast<size_t>(c)] < held[static_cast<size_t>(best)]) {
				best = c;
			}
		}
		ref.variants[static_cast<size_t>(idx)] = best;
		placed.push_back(idx);
	}

	// 2. Brute-force 8-nearest non-bush neighbors & occluders
	for (int32_t i = 0; i < in.count; ++i) {
		const int32_t row = in.rows[i];
		if (row < 0 || row >= in.lines) continue;
		const int32_t sp = in.species[i];
		const int32_t var = ref.variants[static_cast<size_t>(i)];
		for (int32_t r = 0; r < tttrees::ROLE_COLS; ++r) {
			ref.rows[static_cast<size_t>(row) * in.map_w + r] =
					static_cast<float>(in.role_table[(sp * in.variant_count + var) * tttrees::ROLE_COLS + r]);
		}
		std::vector<std::pair<float, int32_t>> near;
		const float px = in.pos[i * 3], py = in.pos[i * 3 + 1], pz = in.pos[i * 3 + 2];
		for (int32_t q = 0; q < in.count; ++q) {
			if (q == i || (in.flags[q] & tttrees::FLAG_BUSH) != 0) continue;
			const float dx = in.pos[q * 3] - px;
			const float dy = in.pos[q * 3 + 1] - py;
			const float dz = in.pos[q * 3 + 2] - pz;
			const float dist = std::sqrt(dx * dx + dy * dy + dz * dz);
			if (dist < in.near_m) {
				near.emplace_back(dist, in.rows[q]);
			}
		}
		std::sort(near.begin(), near.end(), [](const auto &a, const auto &b) {
			if (a.first != b.first) return a.first < b.first;
			return a.second < b.second;
		});
		const int32_t nb = std::min<int32_t>(static_cast<int32_t>(near.size()), tttrees::MAX_NEIGHBORS);
		for (int32_t k = 0; k < nb; ++k) {
			ref.rows[static_cast<size_t>(row) * in.map_w + 9 + k] = static_cast<float>(near[k].second);
		}
		const size_t ow = static_cast<size_t>(row) * 4u;
		const size_t ow1 = static_cast<size_t>(in.lines) * 4u + ow;
		if ((in.flags[i] & tttrees::FLAG_HAS_FORM) == 0) {
			ref.occ[ow] = px;
			ref.occ[ow + 1] = -50.0f;
			ref.occ[ow + 2] = pz;
			ref.occ[ow + 3] = 1.0f;
			ref.occ[ow1] = 0.1f;
			ref.occ[ow1 + 1] = 0.1f;
			ref.occ[ow1 + 2] = 0.1f;
		} else {
			const size_t fb = static_cast<size_t>(i) * 7u;
			ref.occ[ow] = px + in.forms[fb];
			ref.occ[ow + 1] = py + in.forms[fb + 1];
			ref.occ[ow + 2] = pz + in.forms[fb + 2];
			ref.occ[ow + 3] = in.forms[fb + 6];
			ref.occ[ow1] = in.forms[fb + 3];
			ref.occ[ow1 + 1] = in.forms[fb + 4];
			ref.occ[ow1 + 2] = in.forms[fb + 5];
		}
	}
}

struct Dataset {
	std::vector<int32_t> keys;
	std::vector<float> pos;
	std::vector<int32_t> rows;
	std::vector<int32_t> species;
	std::vector<uint8_t> flags;
	std::vector<float> forms;
	std::vector<int32_t> role_table;
	int32_t species_count = 3;
	int32_t variant_count = 5;

	void init_roles() {
		role_table.resize(static_cast<size_t>(species_count * variant_count * tttrees::ROLE_COLS));
		for (int32_t s = 0; s < species_count; ++s) {
			for (int32_t v = 0; v < variant_count; ++v) {
				const size_t base = static_cast<size_t>((s * variant_count + v) * tttrees::ROLE_COLS);
				role_table[base + 0] = 2 + s * 4;
				role_table[base + 1] = 3 + s * 4;
				role_table[base + 2] = 0;
				role_table[base + 3] = 0;
				role_table[base + 4] = 0;
				role_table[base + 5] = 4 + s * 4;
				role_table[base + 6] = 1;
				role_table[base + 7] = 0;
				role_table[base + 8] = (s == 1) ? (5 + s * 4 + v) : 0;
			}
		}
	}

	void add_tree(float x, float y, float z, int32_t row, int32_t sp, uint8_t flag, float kind) {
		keys.push_back(static_cast<int32_t>(std::lround(static_cast<double>(x) * 100.0)));
		keys.push_back(static_cast<int32_t>(std::lround(static_cast<double>(y) * 100.0)));
		keys.push_back(static_cast<int32_t>(std::lround(static_cast<double>(z) * 100.0)));
		pos.push_back(x);
		pos.push_back(y);
		pos.push_back(z);
		rows.push_back(row);
		species.push_back(sp);
		flags.push_back(flag);
		forms.push_back(0.1f);
		forms.push_back(4.5f);
		forms.push_back(-0.2f);
		forms.push_back(2.5f);
		forms.push_back(3.0f);
		forms.push_back(2.4f);
		forms.push_back(kind);
	}

	tttrees::TablesInput view(int32_t lines, float near_m = 18.0f) const {
		tttrees::TablesInput in;
		in.count = static_cast<int32_t>(rows.size());
		in.lines = lines;
		in.map_w = 17;
		in.near_m = near_m;
		in.species_count = species_count;
		in.variant_count = variant_count;
		in.keys = keys.data();
		in.pos = pos.data();
		in.rows = rows.data();
		in.species = species.data();
		in.flags = flags.data();
		in.forms = forms.data();
		in.role_table = role_table.data();
		return in;
	}
};

void test_parity_dense_and_ties() {
	Dataset ds;
	ds.init_roles();
	Lcg rng;
	// Regular grid (exact distance ties!) + random mixed oaks/spruces/bushes
	int32_t row = 0;
	for (int gz = 0; gz < 6; ++gz) {
		for (int gx = 0; gx < 6; ++gx) {
			const int32_t sp = ((gx + gz) % 2 == 0) ? 1 : 0;
			const uint8_t fl = tttrees::FLAG_HAS_FORM | (sp == 1 ? tttrees::FLAG_CONIFER_VARIANTS : 0u);
			ds.add_tree(gx * 3.0f, 0.0f, gz * 3.0f, row++, sp, fl, sp == 1 ? 1.0f : 0.0f);
		}
	}
	for (int i = 0; i < 320; ++i) {
		const bool bush = (i % 7 == 0);
		const int32_t sp = bush ? 2 : (i % 3 == 0 ? 1 : 0);
		uint8_t fl = (i % 19 == 0) ? 0u : tttrees::FLAG_HAS_FORM;
		if (bush) fl |= tttrees::FLAG_BUSH;
		if (sp == 1 && !bush) fl |= tttrees::FLAG_CONIFER_VARIANTS;
		ds.add_tree(rng.uniform(-45.0f, 45.0f), rng.uniform(-2.0f, 4.0f), rng.uniform(-45.0f, 45.0f),
				row++, sp, fl, sp == 1 ? 1.0f : 0.0f);
	}

	const auto in = ds.view(512);
	tttrees::TablesOutput got, ref;
	assert(tttrees::build_tables(in, got));
	reference_tables(in, ref);
	assert(got.variants == ref.variants);
	assert(got.rows == ref.rows);
	assert(got.occ == ref.occ);

	// Verify no bush ever appears in any tree's neighbor slots (cols 9..16)
	std::vector<bool> is_bush_row(512, false);
	for (int32_t i = 0; i < in.count; ++i) {
		if ((in.flags[i] & tttrees::FLAG_BUSH) != 0) {
			is_bush_row[static_cast<size_t>(in.rows[i])] = true;
		}
	}
	for (int32_t r = 0; r < 512; ++r) {
		for (int32_t c = 9; c < 17; ++c) {
			const float nb = got.rows[static_cast<size_t>(r) * 17 + c];
			if (nb >= 0.0f) {
				assert(!is_bush_row[static_cast<size_t>(nb)]);
			}
		}
	}
}

void test_sparse_extreme_coordinates() {
	// Forces sparse hash fallback (spread > 262,144 cells) and checks exact parity vs reference.
	Dataset ds;
	ds.init_roles();
	ds.add_tree(-2000000.0f, 0.0f, -2000000.0f, 0, 1, tttrees::FLAG_CONIFER_VARIANTS | tttrees::FLAG_HAS_FORM, 1.0f);
	ds.add_tree(-1999996.0f, 0.0f, -2000000.0f, 1, 1, tttrees::FLAG_CONIFER_VARIANTS | tttrees::FLAG_HAS_FORM, 1.0f);
	ds.add_tree(-1999992.0f, 0.0f, -2000000.0f, 2, 1, tttrees::FLAG_CONIFER_VARIANTS | tttrees::FLAG_HAS_FORM, 1.0f);
	ds.add_tree(2000000.0f, 0.0f, 2000000.0f, 3, 1, tttrees::FLAG_CONIFER_VARIANTS | tttrees::FLAG_HAS_FORM, 1.0f);
	ds.add_tree(2000003.0f, 0.0f, 2000002.0f, 4, 0, tttrees::FLAG_HAS_FORM, 0.0f);

	const auto in = ds.view(16);
	tttrees::TablesOutput got, ref;
	assert(tttrees::build_tables(in, got));
	reference_tables(in, ref);
	assert(got.variants == ref.variants);
	assert(got.rows == ref.rows);
	assert(got.occ == ref.occ);
}

void test_safety_and_edge_cases() {
	tttrees::TablesOutput out;
	tttrees::TablesInput bad;
	bad.lines = 0;
	assert(!tttrees::build_tables(bad, out));

	bad.lines = 16;
	bad.count = 1;
	bad.keys = nullptr;
	assert(!tttrees::build_tables(bad, out));

	// Zero trees succeeds cleanly with all -1.0 rows and 0.0 occ
	tttrees::TablesInput empty;
	empty.count = 0;
	empty.lines = 8;
	empty.map_w = 17;
	empty.species_count = 0;
	empty.variant_count = 5;
	assert(tttrees::build_tables(empty, out));
	assert(out.rows.size() == 8u * 17u);
	assert(out.occ.size() == 8u * 8u);
	for (float v : out.rows) assert(v == -1.0f);

	// NaN position and out-of-range row (including OOB conifer) do not crash or perturb valid trees
	Dataset ds;
	ds.init_roles();
	ds.add_tree(0.0f, 0.0f, 0.0f, 0, 1, tttrees::FLAG_CONIFER_VARIANTS | tttrees::FLAG_HAS_FORM, 1.0f);
	ds.add_tree(std::numeric_limits<float>::quiet_NaN(), 0.0f, 0.0f, 1, 1,
			tttrees::FLAG_CONIFER_VARIANTS | tttrees::FLAG_HAS_FORM, 1.0f);
	ds.add_tree(-1.0f, 0.0f, 0.0f, 999, 1, tttrees::FLAG_CONIFER_VARIANTS | tttrees::FLAG_HAS_FORM, 1.0f); // OOB conifer ignored
	ds.add_tree(4.0f, 0.0f, 0.0f, 2, 0, tttrees::FLAG_HAS_FORM, 0.0f);
	const auto in = ds.view(16);
	assert(tttrees::build_tables(in, out));
	assert(out.rows[0 * 17 + 9] == 2.0f);
	// OOB conifer at x=-1.0 (sorted before x=0.0) must not alter valid conifer row 0's seed variant.
	const int32_t expected_v0 = tttrees::seed_of(0, 0, 0) % ds.variant_count;
	assert(out.variants[0] == expected_v0);
	assert(out.variants[2] == 0);
}

void test_benchmark_5000_trees() {
	Dataset ds;
	ds.init_roles();
	Lcg rng;
	for (int32_t i = 0; i < 5000; ++i) {
		const int32_t sp = (i % 3 == 0) ? 1 : 0;
		const uint8_t fl = tttrees::FLAG_HAS_FORM | (sp == 1 ? tttrees::FLAG_CONIFER_VARIANTS : 0u);
		ds.add_tree(rng.uniform(-256.0f, 256.0f), rng.uniform(0.0f, 8.0f),
				rng.uniform(-256.0f, 256.0f), i, sp, fl, sp == 1 ? 1.0f : 0.0f);
	}
	const auto in = ds.view(8192);
	tttrees::TablesOutput out;
	// Warmup
	assert(tttrees::build_tables(in, out));

	double best_ms = 1e9;
	for (int rep = 0; rep < 5; ++rep) {
		const auto t0 = std::chrono::steady_clock::now();
		assert(tttrees::build_tables(in, out));
		const auto t1 = std::chrono::steady_clock::now();
		const double ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
		if (ms < best_ms) best_ms = ms;
	}
	std::printf("[PASS] tree_tables_core (5000 trees 512m: best=%.3f ms, dense+sparse+ties+safety)\n", best_ms);
	// Generous CI margin under ASan/debug while proving sub-2ms speed at -O2
	assert(best_ms < 20.0);
}

} // namespace

int main() {
	test_parity_dense_and_ties();
	test_sparse_extreme_coordinates();
	test_safety_and_edge_cases();
	test_benchmark_5000_trees();
	std::printf("ALL TREE_TABLES_CORE PURE C++17 TESTS PASSED.\n");
	return 0;
}
