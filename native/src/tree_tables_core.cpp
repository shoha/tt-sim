#include "tree_tables_core.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstring>
#include <limits>
#include <unordered_map>

namespace tttrees {

namespace {

constexpr int64_t MAX_DENSE_CELLS = 262144;

inline bool finite3(float x, float y, float z) {
	return std::isfinite(x) && std::isfinite(y) && std::isfinite(z);
}

inline int32_t cell_coord(float v, double cell_m) {
	return static_cast<int32_t>(std::floor(static_cast<double>(v) / cell_m));
}

inline uint64_t pack_cell_key(int32_t cx, int32_t cz) {
	return (static_cast<uint64_t>(static_cast<uint32_t>(cx)) << 32)
			| static_cast<uint64_t>(static_cast<uint32_t>(cz));
}

inline uint32_t float_to_u32(float f) {
	uint32_t u = 0u;
	std::memcpy(&u, &f, sizeof(u));
	return u;
}

inline float u32_to_float(uint32_t u) {
	float f = 0.0f;
	std::memcpy(&f, &u, sizeof(f));
	return f;
}

struct DenseGrid {
	int32_t min_x = 0;
	int32_t min_z = 0;
	int32_t width = 0;
	int32_t height = 0;
	bool active = false;
	std::vector<int32_t> head;

	void init(int32_t lo_x, int32_t hi_x, int32_t lo_z, int32_t hi_z) {
		if (lo_x > hi_x || lo_z > hi_z) {
			active = false;
			return;
		}
		const int64_t w = static_cast<int64_t>(hi_x) - static_cast<int64_t>(lo_x) + 1;
		const int64_t h = static_cast<int64_t>(hi_z) - static_cast<int64_t>(lo_z) + 1;
		if (w <= 0 || h <= 0 || w > MAX_DENSE_CELLS || h > MAX_DENSE_CELLS || w * h > MAX_DENSE_CELLS) {
			active = false;
			return;
		}
		min_x = lo_x;
		min_z = lo_z;
		width = static_cast<int32_t>(w);
		height = static_cast<int32_t>(h);
		head.assign(static_cast<size_t>(w * h), -1);
		active = true;
	}

	inline int32_t index(int32_t cx, int32_t cz) const {
		const int32_t rx = cx - min_x;
		const int32_t rz = cz - min_z;
		if (rx < 0 || rx >= width || rz < 0 || rz >= height) {
			return -1;
		}
		return rz * width + rx;
	}
};

void assign_conifer_variants(const TablesInput &in, std::vector<int32_t> &variants) {
	variants.assign(static_cast<size_t>(in.count), 0);
	if (in.variant_count <= 1 || in.count <= 0) {
		return;
	}

	std::vector<int32_t> conifers;
	conifers.reserve(static_cast<size_t>(in.count));
	int32_t lo_x = std::numeric_limits<int32_t>::max();
	int32_t hi_x = std::numeric_limits<int32_t>::min();
	int32_t lo_z = std::numeric_limits<int32_t>::max();
	int32_t hi_z = std::numeric_limits<int32_t>::min();

	for (int32_t i = 0; i < in.count; ++i) {
		const uint8_t f = in.flags[i];
		if ((f & FLAG_BUSH) != 0 || (f & FLAG_CONIFER_VARIANTS) == 0) {
			continue;
		}
		if (in.rows[i] < 0 || in.rows[i] >= in.lines) {
			continue;
		}
		const float px = in.pos[i * 3 + 0];
		const float py = in.pos[i * 3 + 1];
		const float pz = in.pos[i * 3 + 2];
		if (!finite3(px, py, pz)) {
			continue;
		}
		conifers.push_back(i);
		const int32_t cx = cell_coord(px, CONIFER_NEAR_M);
		const int32_t cz = cell_coord(pz, CONIFER_NEAR_M);
		if (cx < lo_x) lo_x = cx;
		if (cx > hi_x) hi_x = cx;
		if (cz < lo_z) lo_z = cz;
		if (cz > hi_z) hi_z = cz;
	}

	if (conifers.empty()) {
		return;
	}

	// Sort in PainterConiferVariants._key_before order: (x, z, y).
	std::sort(conifers.begin(), conifers.end(), [&](int32_t a, int32_t b) {
		const int32_t ax = in.keys[a * 3 + 0];
		const int32_t bx = in.keys[b * 3 + 0];
		if (ax != bx) return ax < bx;
		const int32_t az = in.keys[a * 3 + 2];
		const int32_t bz = in.keys[b * 3 + 2];
		if (az != bz) return az < bz;
		return in.keys[a * 3 + 1] < in.keys[b * 3 + 1];
	});

	DenseGrid dense;
	dense.init(lo_x, hi_x, lo_z, hi_z);
	std::unordered_map<uint64_t, int32_t> sparse_head;
	if (!dense.active) {
		sparse_head.reserve(conifers.size());
	}

	const size_t nc = conifers.size();
	std::vector<int32_t> next_node(nc, -1);
	struct PlacedConifer {
		float x, y, z;
		int32_t v;
	};
	std::vector<PlacedConifer> placed(nc);

	const int32_t vcount = in.variant_count;
	std::vector<float> held(static_cast<size_t>(vcount), 0.0f);
	const float near_f = static_cast<float>(CONIFER_NEAR_M);
	const float near2_f = near_f * near_f;

	for (size_t ci = 0; ci < nc; ++ci) {
		const int32_t idx = conifers[ci];
		const float px = in.pos[idx * 3 + 0];
		const float py = in.pos[idx * 3 + 1];
		const float pz = in.pos[idx * 3 + 2];
		const int32_t gcx = cell_coord(px, CONIFER_NEAR_M);
		const int32_t gcz = cell_coord(pz, CONIFER_NEAR_M);

		std::fill(held.begin(), held.end(), 0.0f);

		for (int32_t dz = -1; dz <= 1; ++dz) {
			for (int32_t dx = -1; dx <= 1; ++dx) {
				int32_t node = -1;
				if (dense.active) {
					const int32_t cell_i = dense.index(gcx + dx, gcz + dz);
					if (cell_i >= 0) {
						node = dense.head[static_cast<size_t>(cell_i)];
					}
				} else {
					const auto it = sparse_head.find(pack_cell_key(gcx + dx, gcz + dz));
					if (it != sparse_head.end()) {
						node = it->second - 1;
					}
				}
				while (node >= 0) {
					const PlacedConifer &pc = placed[static_cast<size_t>(node)];
					const float ddx = pc.x - px;
					const float ddy = pc.y - py;
					const float ddz = pc.z - pz;
					const float d2 = ddx * ddx + ddy * ddy + ddz * ddz;
					if (d2 < near2_f) {
						const float d = std::sqrt(d2);
						if (d < near_f) {
							const double rem = CONIFER_NEAR_M - static_cast<double>(d);
							held[static_cast<size_t>(pc.v)] = static_cast<float>(
									static_cast<double>(held[static_cast<size_t>(pc.v)]) + rem * rem);
						}
					}
					node = next_node[static_cast<size_t>(node)];
				}
			}
		}

		const int32_t v0 = seed_of(in.keys[idx * 3 + 0], in.keys[idx * 3 + 1], in.keys[idx * 3 + 2]) % vcount;
		int32_t best = v0;
		for (int32_t k = 0; k < vcount; ++k) {
			const int32_t c = (v0 + k) % vcount;
			if (held[static_cast<size_t>(c)] < held[static_cast<size_t>(best)]) {
				best = c;
			}
		}

		variants[static_cast<size_t>(idx)] = best;
		placed[ci] = PlacedConifer{ px, py, pz, best };

		const int32_t ci_i32 = static_cast<int32_t>(ci);
		if (dense.active) {
			const int32_t cell_i = dense.index(gcx, gcz);
			next_node[ci] = dense.head[static_cast<size_t>(cell_i)];
			dense.head[static_cast<size_t>(cell_i)] = ci_i32;
		} else {
			const uint64_t key = pack_cell_key(gcx, gcz);
			auto &slot = sparse_head[key];
			next_node[ci] = slot - 1;
			slot = ci_i32 + 1;
		}
	}
}

struct SparseBucket {
	uint32_t start = 0;
	uint32_t count = 0;
};

} // namespace

bool build_tables(const TablesInput &in, TablesOutput &out) {
	if (in.count < 0 || in.lines <= 0 || in.map_w < ROLE_COLS || in.species_count < 0 || in.variant_count <= 0) {
		return false;
	}
	if (in.count > 0 && (!in.keys || !in.pos || !in.rows || !in.species || !in.flags || !in.forms)) {
		return false;
	}
	if (in.species_count > 0 && !in.role_table) {
		return false;
	}

	const size_t rows_size = static_cast<size_t>(in.map_w) * static_cast<size_t>(in.lines);
	const size_t occ_size = static_cast<size_t>(in.lines) * 8u;
	out.rows.assign(rows_size, -1.0f);
	out.occ.assign(occ_size, 0.0f);
	out.variants.assign(static_cast<size_t>(in.count), 0);

	if (in.count == 0) {
		return true;
	}

	// 1. Conifer needle variant graph coloring.
	assign_conifer_variants(in, out.variants);

	// 2. Build SOA CSR spatial grid of all valid non-bush trees (9.0 m cells).
	int32_t lo_x = std::numeric_limits<int32_t>::max();
	int32_t hi_x = std::numeric_limits<int32_t>::min();
	int32_t lo_z = std::numeric_limits<int32_t>::max();
	int32_t hi_z = std::numeric_limits<int32_t>::min();
	int32_t grid_tree_count = 0;
	bool has_bushes = false;

	std::vector<int32_t> tree_cx(static_cast<size_t>(in.count), 0);
	std::vector<int32_t> tree_cz(static_cast<size_t>(in.count), 0);

	// Pass A: populate role rows, occluders, and cell coords in 100% sequential memory order.
	for (int32_t i = 0; i < in.count; ++i) {
		const float px = in.pos[i * 3 + 0];
		const float py = in.pos[i * 3 + 1];
		const float pz = in.pos[i * 3 + 2];
		const int32_t row = in.rows[i];
		const uint8_t fl = in.flags[i];
		const bool is_bush = (fl & FLAG_BUSH) != 0;
		if (is_bush) {
			has_bushes = true;
		}
		if (row >= 0 && row < in.lines) {
			const size_t row_base = static_cast<size_t>(row) * static_cast<size_t>(in.map_w);
			const int32_t sp = in.species[i];
			const int32_t var = out.variants[static_cast<size_t>(i)];
			if (sp >= 0 && sp < in.species_count && var >= 0 && var < in.variant_count) {
				const size_t role_off =
						(static_cast<size_t>(sp) * static_cast<size_t>(in.variant_count)
								+ static_cast<size_t>(var))
						* static_cast<size_t>(ROLE_COLS);
				float *dst = out.rows.data() + row_base;
				const int32_t *src = in.role_table + role_off;
				for (int32_t r = 0; r < ROLE_COLS; ++r) {
					dst[r] = static_cast<float>(src[r]);
				}
			}
			const size_t ow = static_cast<size_t>(row) * 4u;
			const size_t ow1 = static_cast<size_t>(in.lines) * 4u + ow;
			if ((fl & FLAG_HAS_FORM) == 0) {
				out.occ[ow + 0u] = px;
				out.occ[ow + 1u] = -50.0f;
				out.occ[ow + 2u] = pz;
				out.occ[ow + 3u] = 1.0f;
				out.occ[ow1 + 0u] = 0.1f;
				out.occ[ow1 + 1u] = 0.1f;
				out.occ[ow1 + 2u] = 0.1f;
			} else {
				const size_t fb = static_cast<size_t>(i) * 7u;
				out.occ[ow + 0u] = px + in.forms[fb + 0u];
				out.occ[ow + 1u] = py + in.forms[fb + 1u];
				out.occ[ow + 2u] = pz + in.forms[fb + 2u];
				out.occ[ow + 3u] = in.forms[fb + 6u];
				out.occ[ow1 + 0u] = in.forms[fb + 3u];
				out.occ[ow1 + 1u] = in.forms[fb + 4u];
				out.occ[ow1 + 2u] = in.forms[fb + 5u];
			}
		}
		if (!finite3(px, py, pz)) {
			continue;
		}
		const int32_t cx = cell_coord(px, GRID_CELL_M);
		const int32_t cz = cell_coord(pz, GRID_CELL_M);
		tree_cx[static_cast<size_t>(i)] = cx;
		tree_cz[static_cast<size_t>(i)] = cz;
		if (!is_bush && row >= 0 && row < in.lines) {
			++grid_tree_count;
			if (cx < lo_x) lo_x = cx;
			if (cx > hi_x) hi_x = cx;
			if (cz < lo_z) lo_z = cz;
			if (cz > hi_z) hi_z = cz;
		}
	}

	const int32_t max_nb = std::min<int32_t>(MAX_NEIGHBORS, std::max<int32_t>(0, in.map_w - ROLE_COLS));
	if (grid_tree_count <= 0 || max_nb <= 0 || !(in.near_m > 0.0f)) {
		return true;
	}

	bool use_dense = false;
	int32_t grid_w = 0;
	int32_t grid_h = 0;
	std::vector<uint32_t> cell_offsets;
	std::vector<float> sx_a(static_cast<size_t>(grid_tree_count));
	std::vector<float> sy_a(static_cast<size_t>(grid_tree_count));
	std::vector<float> sz_a(static_cast<size_t>(grid_tree_count));
	std::vector<int32_t> srow_a(static_cast<size_t>(grid_tree_count));
	std::vector<int32_t> scx_a(static_cast<size_t>(grid_tree_count));
	std::vector<int32_t> scz_a(static_cast<size_t>(grid_tree_count));
	std::unordered_map<uint64_t, SparseBucket> sparse_buckets;

	{
		const int64_t w64 = static_cast<int64_t>(hi_x) - static_cast<int64_t>(lo_x) + 1;
		const int64_t h64 = static_cast<int64_t>(hi_z) - static_cast<int64_t>(lo_z) + 1;
		if (w64 > 0 && h64 > 0 && w64 <= MAX_DENSE_CELLS && h64 <= MAX_DENSE_CELLS
				&& w64 * h64 <= MAX_DENSE_CELLS) {
			use_dense = true;
			grid_w = static_cast<int32_t>(w64);
			grid_h = static_cast<int32_t>(h64);
			const size_t ncells = static_cast<size_t>(grid_w) * static_cast<size_t>(grid_h);
			cell_offsets.assign(ncells + 1u, 0u);
			for (int32_t i = 0; i < in.count; ++i) {
				if ((in.flags[i] & FLAG_BUSH) != 0 || in.rows[i] < 0 || in.rows[i] >= in.lines) continue;
				if (!finite3(in.pos[i * 3 + 0], in.pos[i * 3 + 1], in.pos[i * 3 + 2])) continue;
				const size_t ci = static_cast<size_t>(tree_cz[static_cast<size_t>(i)] - lo_z)
						* static_cast<size_t>(grid_w)
						+ static_cast<size_t>(tree_cx[static_cast<size_t>(i)] - lo_x);
				cell_offsets[ci + 1u] += 1u;
			}
			for (size_t c = 0; c < ncells; ++c) {
				cell_offsets[c + 1u] += cell_offsets[c];
			}
			std::vector<uint32_t> write_pos = cell_offsets;
			for (int32_t i = 0; i < in.count; ++i) {
				if ((in.flags[i] & FLAG_BUSH) != 0 || in.rows[i] < 0 || in.rows[i] >= in.lines) continue;
				const float px = in.pos[i * 3 + 0];
				const float py = in.pos[i * 3 + 1];
				const float pz = in.pos[i * 3 + 2];
				if (!finite3(px, py, pz)) continue;
				const int32_t cx = tree_cx[static_cast<size_t>(i)];
				const int32_t cz = tree_cz[static_cast<size_t>(i)];
				const size_t ci = static_cast<size_t>(cz - lo_z) * static_cast<size_t>(grid_w)
						+ static_cast<size_t>(cx - lo_x);
				const uint32_t dst = write_pos[ci]++;
				sx_a[dst] = px;
				sy_a[dst] = py;
				sz_a[dst] = pz;
				srow_a[dst] = in.rows[i];
				scx_a[dst] = cx;
				scz_a[dst] = cz;
			}
		} else {
			std::vector<std::pair<uint64_t, int32_t>> pairs;
			pairs.reserve(static_cast<size_t>(grid_tree_count));
			for (int32_t i = 0; i < in.count; ++i) {
				if ((in.flags[i] & FLAG_BUSH) != 0 || in.rows[i] < 0 || in.rows[i] >= in.lines) continue;
				if (!finite3(in.pos[i * 3 + 0], in.pos[i * 3 + 1], in.pos[i * 3 + 2])) continue;
				pairs.emplace_back(
						pack_cell_key(tree_cx[static_cast<size_t>(i)], tree_cz[static_cast<size_t>(i)]), i);
			}
			std::sort(pairs.begin(), pairs.end(), [](const auto &a, const auto &b) {
				return a.first < b.first;
			});
			sparse_buckets.reserve(pairs.size());
			size_t k = 0;
			while (k < pairs.size()) {
				const uint64_t ck = pairs[k].first;
				const uint32_t start = static_cast<uint32_t>(k);
				while (k < pairs.size() && pairs[k].first == ck) {
					const int32_t ti = pairs[k].second;
					sx_a[k] = in.pos[ti * 3 + 0];
					sy_a[k] = in.pos[ti * 3 + 1];
					sz_a[k] = in.pos[ti * 3 + 2];
					srow_a[k] = in.rows[ti];
					scx_a[k] = tree_cx[static_cast<size_t>(ti)];
					scz_a[k] = tree_cz[static_cast<size_t>(ti)];
					++k;
				}
				sparse_buckets[ck] = SparseBucket{ start, static_cast<uint32_t>(k) - start };
			}
		}
	}

	// Pass B: 8-nearest neighbors in 100% contiguous SOA order (zero random gathers of `in.*`).
	const int32_t search_rad = std::max<int32_t>(
			2, static_cast<int32_t>(std::ceil(static_cast<double>(in.near_m) / GRID_CELL_M)));
	const float near_m = in.near_m;
	float near_limit_d2 = near_m * near_m;
	while (near_limit_d2 > 0.0f && !(std::sqrt(std::nextafter(near_limit_d2, 0.0f)) < near_m)) {
		near_limit_d2 = std::nextafter(near_limit_d2, 0.0f);
	}
	while (std::isfinite(near_limit_d2) && std::sqrt(near_limit_d2) < near_m) {
		near_limit_d2 = std::nextafter(near_limit_d2, std::numeric_limits<float>::infinity());
	}
	const uint64_t SENTINEL_KEY = (static_cast<uint64_t>(float_to_u32(near_limit_d2)) << 32) | 0xFFFFFFFFULL;

	uint64_t best[MAX_NEIGHBORS];
	std::vector<float> d2buf(256);
	const float *__restrict sx_ptr = sx_a.data();
	const float *__restrict sy_ptr = sy_a.data();
	const float *__restrict sz_ptr = sz_a.data();
	const int32_t *__restrict srow_ptr = srow_a.data();
	const uint32_t *__restrict offs_ptr = cell_offsets.data();
	const int32_t last_slot = max_nb - 1;

	auto find_neighbors = [&](float px, float py, float pz, int32_t gcx, int32_t gcz, int32_t self_slot,
			int32_t row) {
		for (int32_t k = 0; k < max_nb; ++k) {
			best[k] = SENTINEL_KEY;
		}
		float worst_d2 = near_limit_d2;
		uint64_t worst_key = SENTINEL_KEY;

		auto scan_strip = [&](uint32_t beg, uint32_t end) {
			const uint32_t len = end - beg;
			if (len == 0u) {
				return;
			}
			if (len > d2buf.size()) {
				d2buf.resize(len);
			}
			const float *__restrict bx = sx_ptr + beg;
			const float *__restrict by = sy_ptr + beg;
			const float *__restrict bz = sz_ptr + beg;
			float *__restrict bd = d2buf.data();
			for (uint32_t j = 0u; j < len; ++j) {
				const float ddx = bx[j] - px;
				const float ddy = by[j] - py;
				const float ddz = bz[j] - pz;
				bd[j] = ddx * ddx + ddy * ddy + ddz * ddz;
			}
			const int32_t *__restrict br = srow_ptr + beg;
			for (uint32_t j = 0u; j < len; ++j) {
				const float d2 = bd[j];
				if (d2 <= worst_d2 && static_cast<int32_t>(beg + j) != self_slot && d2 < near_limit_d2) {
					const uint64_t key =
							(static_cast<uint64_t>(float_to_u32(d2)) << 32) | static_cast<uint32_t>(br[j]);
					if (key < worst_key) {
						int32_t p = last_slot;
						while (p > 0 && key < best[p - 1]) {
							best[p] = best[p - 1];
							--p;
						}
						best[p] = key;
						worst_key = best[last_slot];
						worst_d2 = u32_to_float(static_cast<uint32_t>(worst_key >> 32));
					}
				}
			}
		};

		if (use_dense) {
			const int32_t z0 = std::max<int32_t>(lo_z, gcz - search_rad);
			const int32_t z1 = std::min<int32_t>(hi_z, gcz + search_rad);
			const int32_t x0 = std::max<int32_t>(lo_x, gcx - search_rad);
			const int32_t x1 = std::min<int32_t>(hi_x, gcx + search_rad);
			if (x0 <= x1) {
				const size_t dx0 = static_cast<size_t>(x0 - lo_x);
				const size_t dx1_end = static_cast<size_t>(x1 - lo_x) + 1u;
				for (int32_t nz = z0; nz <= z1; ++nz) {
					const size_t row_off = static_cast<size_t>(nz - lo_z) * static_cast<size_t>(grid_w);
					scan_strip(offs_ptr[row_off + dx0], offs_ptr[row_off + dx1_end]);
				}
			}
		} else {
			for (int32_t dz = -search_rad; dz <= search_rad; ++dz) {
				const int32_t nz = gcz + dz;
				for (int32_t dx = -search_rad; dx <= search_rad; ++dx) {
					const int32_t nx = gcx + dx;
					const auto it = sparse_buckets.find(pack_cell_key(nx, nz));
					if (it == sparse_buckets.end()) {
						continue;
					}
					scan_strip(it->second.start, it->second.start + it->second.count);
				}
			}
		}

		float *nb_dst = out.rows.data() + static_cast<size_t>(row) * static_cast<size_t>(in.map_w) + ROLE_COLS;
		for (int32_t k = 0; k < max_nb; ++k) {
			if (best[k] == SENTINEL_KEY) {
				break;
			}
			nb_dst[k] = static_cast<float>(static_cast<int32_t>(best[k] & 0xFFFFFFFFULL));
		}
	};

	for (int32_t k = 0; k < grid_tree_count; ++k) {
		find_neighbors(sx_ptr[k], sy_ptr[k], sz_ptr[k], scx_a[k], scz_a[k], k, srow_ptr[k]);
	}
	if (has_bushes) {
		for (int32_t i = 0; i < in.count; ++i) {
			if ((in.flags[i] & FLAG_BUSH) == 0) continue;
			const int32_t row = in.rows[i];
			if (row < 0 || row >= in.lines) continue;
			const float px = in.pos[i * 3 + 0];
			const float py = in.pos[i * 3 + 1];
			const float pz = in.pos[i * 3 + 2];
			if (!finite3(px, py, pz)) continue;
			find_neighbors(px, py, pz, tree_cx[static_cast<size_t>(i)], tree_cz[static_cast<size_t>(i)], -1, row);
		}
	}

	return true;
}

} // namespace tttrees
