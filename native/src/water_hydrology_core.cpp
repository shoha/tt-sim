#include "water_hydrology_core.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <limits>

namespace ttwater {

namespace {

inline float sanitize_height(float v) {
	if (std::isnan(v)) {
		return HYDROLOGY_SAFE_LIMIT;
	}
	if (v > HYDROLOGY_SAFE_LIMIT) {
		return HYDROLOGY_SAFE_LIMIT;
	}
	if (v < -HYDROLOGY_SAFE_LIMIT) {
		return -HYDROLOGY_SAFE_LIMIT;
	}
	return v == 0.0f ? 0.0f : v;
}

struct HeapNode {
	float elev = 0.0f;
	int32_t idx = 0;
};

// Total order: lower elevation first, linear cell index breaks ties deterministically.
inline bool heap_less(const HeapNode &a, const HeapNode &b) {
	return a.elev < b.elev || (a.elev == b.elev && a.idx < b.idx);
}

// Deterministic 4-ary min-heap with hole-sifting (half the tree height and cache misses of a
// binary heap while producing the exact same pop order for every total-ordered key).
class DeterministicMinHeap {
public:
	void reserve(size_t n) {
		data_.reserve(n);
	}

	bool empty() const {
		return data_.empty();
	}

	const HeapNode &top() const {
		return data_[0];
	}

	void push(float elev, int32_t idx) {
		const HeapNode node{ elev, idx };
		size_t i = data_.size();
		data_.push_back(node);
		while (i > 0) {
			const size_t parent = (i - 1) >> 2;
			if (!heap_less(node, data_[parent])) {
				break;
			}
			data_[i] = data_[parent];
			i = parent;
		}
		data_[i] = node;
	}

	HeapNode pop() {
		const HeapNode out = data_[0];
		const HeapNode last = data_.back();
		data_.pop_back();
		const size_t n = data_.size();
		if (n > 0) {
			size_t i = 0;
			for (;;) {
				const size_t c0 = (i << 2) + 1;
				if (c0 >= n) {
					break;
				}
				size_t smallest = c0;
				const size_t c_end = (c0 + 4 < n) ? (c0 + 4) : n;
				for (size_t c = c0 + 1; c < c_end; ++c) {
					if (heap_less(data_[c], data_[smallest])) {
						smallest = c;
					}
				}
				if (!heap_less(data_[smallest], last)) {
					break;
				}
				data_[i] = data_[smallest];
				i = smallest;
			}
			data_[i] = last;
		}
		return out;
	}

private:
	std::vector<HeapNode> data_;
};

// State tags for seed-outward Priority-Flood.
constexpr uint8_t ST_UNVISITED = 0u;
constexpr uint8_t ST_OPEN = 1u;
constexpr uint8_t ST_BASIN = 2u;   // Committed flooded cells (all strictly < current W)
constexpr uint8_t ST_PENDING = 3u; // Cells at current level W or enclosed sub-basins at W
constexpr uint8_t ST_PROBE = 4u;   // Transient tag during < W sub-basin / escape BFS

inline bool is_boundary(int32_t x, int32_t z, int32_t nx, int32_t nz) {
	return x == 0 || x == nx - 1 || z == 0 || z == nz - 1;
}

// Allocation-free strictly-descending 4-neighbor probe from `start` (where h[start] < limit_y).
// Because elevation decreases strictly at every step, cycles are impossible and zero visited array
// is needed. Returns true iff the probe reaches the domain boundary directly.
bool greedy_escape_probe(const float *heights, int32_t nx, int32_t nz, int32_t start) {
	int32_t cur = start;
	float cur_h = sanitize_height(heights[cur]);
	for (;;) {
		const int32_t cz = cur / nx;
		const int32_t cx = cur - cz * nx;
		if (is_boundary(cx, cz, nx, nz)) {
			return true;
		}
		int32_t best = -1;
		float best_h = cur_h;
		const int32_t nbs[4] = { cur - 1, cur + 1, cur - nx, cur + nx };
		for (int32_t d = 0; d < 4; ++d) {
			const int32_t nb = nbs[d];
			const float nh = sanitize_height(heights[nb]);
			if (nh < best_h || (nh == best_h && best >= 0 && nb < best)) {
				best = nb;
				best_h = nh;
			}
		}
		if (best < 0) {
			return false;
		}
		cur = best;
		cur_h = best_h;
	}
}

// Traces deterministic steepest-descent spill path from `start_idx` (saddle or open-slope seed)
// out to the map boundary, never re-entering `ST_BASIN` cells. If steepest descent encounters a
// flat plateau or secondary exterior pit, runs a bounded local BFS over cells with h <= limit_y
// to step cleanly to a strictly lower exterior cell or the map boundary.
void trace_spill_path(
		const float *heights,
		const uint8_t *state,
		int32_t nx,
		int32_t nz,
		float origin_x,
		float origin_z,
		float step_x,
		float step_z,
		int32_t start_idx,
		float limit_y,
		int32_t max_steps,
		std::vector<float> &out_xz,
		std::vector<float> &out_y) {
	if (start_idx < 0 || max_steps <= 0) {
		return;
	}
	const size_t total = static_cast<size_t>(nx) * static_cast<size_t>(nz);
	std::vector<uint8_t> in_path(total, 0u);
	std::vector<int32_t> bfs_parent;
	std::vector<int32_t> bfs_queue;
	std::vector<uint32_t> bfs_stamp;
	uint32_t cur_stamp = 0u;

	const float diag_step = std::sqrt(step_x * step_x + step_z * step_z);
	static constexpr int32_t kDx8[8] = { -1, 1, 0, 0, -1, 1, -1, 1 };
	static constexpr int32_t kDz8[8] = { 0, 0, -1, 1, -1, -1, 1, 1 };
	static constexpr int32_t kDx4[4] = { -1, 1, 0, 0 };
	static constexpr int32_t kDz4[4] = { 0, 0, -1, 1 };

	int32_t cur = start_idx;
	while (static_cast<int32_t>(out_y.size()) < max_steps) {
		const size_t cs = static_cast<size_t>(cur);
		if (in_path[cs] != 0u) {
			break;
		}
		in_path[cs] = 1u;
		const int32_t cz = cur / nx;
		const int32_t cx = cur - cz * nx;
		const float cur_h = sanitize_height(heights[cs]);
		out_xz.push_back(origin_x + static_cast<float>(cx) * step_x);
		out_xz.push_back(origin_z + static_cast<float>(cz) * step_z);
		out_y.push_back(cur_h);

		if (is_boundary(cx, cz, nx, nz)) {
			break;
		}

		// Steepest-descent 8-neighbor strictly downhill outside the flooded basin.
		int32_t best_nb = -1;
		float best_slope = -1.0f;
		float best_h = std::numeric_limits<float>::infinity();
		for (int32_t d = 0; d < 8; ++d) {
			const int32_t nx_i = cx + kDx8[d];
			const int32_t nz_i = cz + kDz8[d];
			if (nx_i < 0 || nx_i >= nx || nz_i < 0 || nz_i >= nz) {
				continue;
			}
			const int32_t nb = nz_i * nx + nx_i;
			const size_t nbs = static_cast<size_t>(nb);
			if (in_path[nbs] != 0u || state[nbs] == ST_BASIN) {
				continue;
			}
			const float nh = sanitize_height(heights[nbs]);
			if (nh >= cur_h) {
				continue;
			}
			const float dist = (d < 2) ? step_x : ((d < 4) ? step_z : diag_step);
			const float slope = (cur_h - nh) / dist;
			bool better = false;
			if (best_nb < 0 || slope > best_slope) {
				better = true;
			} else if (slope == best_slope) {
				if (nh < best_h || (nh == best_h && nb < best_nb)) {
					better = true;
				}
			}
			if (better) {
				best_nb = nb;
				best_slope = slope;
				best_h = nh;
			}
		}

		if (best_nb >= 0) {
			cur = best_nb;
			continue;
		}

		// Flat plateau or secondary pit: bounded deterministic BFS across cells <= limit_y
		// (outside ST_BASIN and in_path) to find the shortest exit to a lower cell or boundary.
		if (bfs_stamp.empty()) {
			bfs_stamp.assign(total, 0u);
			bfs_parent.assign(total, -1);
		}
		++cur_stamp;
		bfs_queue.clear();
		bfs_queue.push_back(cur);
		bfs_stamp[cs] = cur_stamp;
		bfs_parent[cs] = -1;

		int32_t target = -1;
		size_t qh = 0;
		while (qh < bfs_queue.size()) {
			const int32_t u = bfs_queue[qh++];
			const int32_t uz = u / nx;
			const int32_t ux = u - uz * nx;
			if (u != cur) {
				const float uh = sanitize_height(heights[u]);
				if (uh < cur_h || is_boundary(ux, uz, nx, nz)) {
					target = u;
					break;
				}
			}
			for (int32_t d = 0; d < 4; ++d) {
				const int32_t vx = ux + kDx4[d];
				const int32_t vz = uz + kDz4[d];
				if (vx < 0 || vx >= nx || vz < 0 || vz >= nz) {
					continue;
				}
				const int32_t v = vz * nx + vx;
				const size_t vs = static_cast<size_t>(v);
				if (bfs_stamp[vs] == cur_stamp || in_path[vs] != 0u || state[vs] == ST_BASIN) {
					continue;
				}
				const float vh = sanitize_height(heights[vs]);
				if (vh > limit_y) {
					continue;
				}
				bfs_stamp[vs] = cur_stamp;
				bfs_parent[vs] = u;
				bfs_queue.push_back(v);
			}
		}

		if (target < 0) {
			break;
		}
		// Reconstruct path (cur -> ... -> target) excluding cur itself.
		std::vector<int32_t> leg;
		for (int32_t node = target; node != cur && node >= 0; node = bfs_parent[static_cast<size_t>(node)]) {
			leg.push_back(node);
		}
		std::reverse(leg.begin(), leg.end());
		for (size_t k = 0; k + 1 < leg.size() && static_cast<int32_t>(out_y.size()) < max_steps; ++k) {
			const int32_t step_cell = leg[k];
			const size_t ss = static_cast<size_t>(step_cell);
			in_path[ss] = 1u;
			const int32_t sz = step_cell / nx;
			const int32_t sx = step_cell - sz * nx;
			out_xz.push_back(origin_x + static_cast<float>(sx) * step_x);
			out_xz.push_back(origin_z + static_cast<float>(sz) * step_z);
			out_y.push_back(sanitize_height(heights[ss]));
		}
		cur = target;
	}
}

} // namespace

bool priority_flood_fill(
		const float *heights,
		int32_t nx,
		int32_t nz,
		std::vector<float> &out_filled,
		std::vector<int32_t> *out_parent,
		std::vector<uint32_t> *out_order) {
	if (heights == nullptr || nx < 2 || nz < 2 || nx > HYDROLOGY_MAX_AXIS || nz > HYDROLOGY_MAX_AXIS) {
		out_filled.clear();
		if (out_parent != nullptr) {
			out_parent->clear();
		}
		if (out_order != nullptr) {
			out_order->clear();
		}
		return false;
	}
	const int64_t total64 = static_cast<int64_t>(nx) * static_cast<int64_t>(nz);
	if (total64 <= 0 || total64 > HYDROLOGY_MAX_CELLS) {
		out_filled.clear();
		if (out_parent != nullptr) {
			out_parent->clear();
		}
		if (out_order != nullptr) {
			out_order->clear();
		}
		return false;
	}
	const size_t total = static_cast<size_t>(total64);
	out_filled.assign(total, 0.0f);
	std::vector<int32_t> local_parent;
	std::vector<int32_t> &parent_ref = out_parent != nullptr ? *out_parent : local_parent;
	parent_ref.assign(total, -1);
	if (out_order != nullptr) {
		out_order->assign(total, 0u);
	}

	std::vector<uint8_t> visited(total, 0u);
	DeterministicMinHeap open;
	open.reserve(static_cast<size_t>(nx + nz) * 8u);
	std::vector<int32_t> pit;
	pit.reserve(total / 2u + 64u);
	size_t pit_head = 0;

	float *fp = out_filled.data();
	uint8_t *vp = visited.data();
	int32_t *pp = parent_ref.data();
	uint32_t *op = out_order != nullptr ? out_order->data() : nullptr;

	// Seed every boundary cell in row-major order.
	for (int32_t z = 0; z < nz; ++z) {
		const int32_t row = z * nx;
		if (z == 0 || z == nz - 1) {
			for (int32_t x = 0; x < nx; ++x) {
				const int32_t idx = row + x;
				const float hv = sanitize_height(heights[idx]);
				vp[idx] = 1u;
				fp[idx] = hv;
				open.push(hv, idx);
			}
		} else {
			const int32_t left = row;
			const int32_t right = row + (nx - 1);
			const float hl = sanitize_height(heights[left]);
			vp[left] = 1u;
			fp[left] = hl;
			open.push(hl, left);
			if (right != left) {
				const float hr = sanitize_height(heights[right]);
				vp[right] = 1u;
				fp[right] = hr;
				open.push(hr, right);
			}
		}
	}

	auto visit_neighbor = [&](int32_t u, int32_t v, float elev) {
		if (vp[v] != 0u) {
			return;
		}
		vp[v] = 1u;
		pp[v] = u;
		const float hv = sanitize_height(heights[v]);
		if (hv <= elev) {
			fp[v] = elev;
			pit.push_back(v);
		} else {
			fp[v] = hv;
			open.push(hv, v);
		}
	};

	uint32_t seq = 0u;
	while (pit_head < pit.size() || !open.empty()) {
		int32_t u = 0;
		float elev = 0.0f;
		if (pit_head < pit.size()) {
			u = pit[pit_head++];
			elev = fp[u];
		} else {
			const HeapNode top = open.pop();
			u = top.idx;
			elev = top.elev;
		}
		if (op != nullptr) {
			op[u] = seq;
		}
		++seq;

		if (pp[u] >= 0) {
			visit_neighbor(u, u - 1, elev);
			visit_neighbor(u, u + 1, elev);
			visit_neighbor(u, u - nx, elev);
			visit_neighbor(u, u + nx, elev);
		} else {
			const int32_t uz = u / nx;
			const int32_t ux = u - uz * nx;
			if (ux > 0) visit_neighbor(u, u - 1, elev);
			if (ux + 1 < nx) visit_neighbor(u, u + 1, elev);
			if (uz > 0) visit_neighbor(u, u - nx, elev);
			if (uz + 1 < nz) visit_neighbor(u, u + nx, elev);
		}
	}
	return true;
}

HydrologyResult solve_spring_basin(const HydrologyParams &params) {
	HydrologyResult res;
	if (params.heights == nullptr || params.nx < 2 || params.nz < 2 ||
			params.nx > HYDROLOGY_MAX_AXIS || params.nz > HYDROLOGY_MAX_AXIS) {
		return res;
	}
	const int64_t total64 = static_cast<int64_t>(params.nx) * static_cast<int64_t>(params.nz);
	if (total64 <= 0 || total64 > HYDROLOGY_MAX_CELLS) {
		return res;
	}
	if (params.seed_x < 0 || params.seed_x >= params.nx ||
			params.seed_z < 0 || params.seed_z >= params.nz) {
		return res;
	}
	if (!std::isfinite(params.origin_x) || !std::isfinite(params.origin_z) ||
			!std::isfinite(params.step_x) || !std::isfinite(params.step_z) ||
			params.step_x <= 0.0f || params.step_z <= 0.0f) {
		return res;
	}

	const int32_t nx = params.nx;
	const int32_t nz = params.nz;
	const size_t total = static_cast<size_t>(total64);
	const float *heights = params.heights;

	const float max_depth_m = (std::isfinite(params.max_depth_m) && params.max_depth_m > 0.0f)
			? std::min(params.max_depth_m, HYDROLOGY_SAFE_LIMIT)
			: 0.0f;
	const float min_depth_m = (std::isfinite(params.min_depth_m) && params.min_depth_m >= 0.0f)
			? std::min(params.min_depth_m, HYDROLOGY_SAFE_LIMIT)
			: HYDROLOGY_MIN_DEPTH_DEFAULT;
	const bool has_area_cap = params.max_area_cells > 0;
	const int32_t max_area_cells = has_area_cap
			? std::min<int32_t>(params.max_area_cells, static_cast<int32_t>(total))
			: static_cast<int32_t>(total);
	const int32_t max_spill_steps = params.max_spill_steps > 0
			? std::min<int32_t>(params.max_spill_steps, static_cast<int32_t>(total))
			: HYDROLOGY_DEFAULT_MAX_SPILL_STEPS;

	const int32_t seed_idx = params.seed_z * nx + params.seed_x;
	const float seed_y = sanitize_height(heights[seed_idx]);
	const bool has_depth_cap = max_depth_m > 0.0f;
	const float depth_cap_y = has_depth_cap ? (seed_y + max_depth_m) : std::numeric_limits<float>::infinity();

	res.valid = true;
	res.seed_ground_y = seed_y;
	res.saddle_y = seed_y;
	res.surface_y = seed_y;
	res.flooded_mask.assign(total, 0u);

	// Seed-outward O(N_wet log N_wet) deterministic Priority-Flood:
	// Expands strictly outward from seed in ascending ground elevation order, touching ONLY the
	// flooded watershed + escape probe (never dry exterior mountains). Mathematically identical
	// to Barnes (2014) global Priority-Flood for the seed's basin, lowest saddle, and spill path.
	std::vector<uint8_t> state(total, ST_UNVISITED);
	DeterministicMinHeap open;
	open.reserve(1024u);
	std::vector<int32_t> committed;
	committed.reserve(1024u);
	std::vector<int32_t> pending;
	pending.reserve(256u);
	std::vector<int32_t> level_q;
	level_q.reserve(256u);
	std::vector<int32_t> sub_cells;
	std::vector<int32_t> sub_rim;

	state[static_cast<size_t>(seed_idx)] = ST_OPEN;
	open.push(seed_y, seed_idx);

	bool escaped = false;
	bool capped_depth = false;
	bool capped_area = false;
	float cur_w = seed_y;
	int32_t saddle_idx = seed_idx;

	while (!open.empty()) {
		const float next_w = open.top().elev;

		// Check depth cap before rising to next_w: every cell in `committed` is < next_w.
		if (has_depth_cap && next_w >= depth_cap_y) {
			cur_w = depth_cap_y;
			capped_depth = true;
			break;
		}

		cur_w = next_w;
		pending.clear();
		level_q.clear();
		size_t lq_head = 0;

		// Pop every frontier cell sitting at elevation == cur_w into level_q.
		while (!open.empty() && open.top().elev == cur_w) {
			const HeapNode node = open.pop();
			state[static_cast<size_t>(node.idx)] = ST_PENDING;
			level_q.push_back(node.idx);
			pending.push_back(node.idx);
		}

		while (lq_head < level_q.size() && !escaped) {
			const int32_t u = level_q[lq_head++];
			const int32_t uz = u / nx;
			const int32_t ux = u - uz * nx;

			// Reaching the map boundary at elevation cur_w means water spills directly off the edge.
			if (is_boundary(ux, uz, nx, nz)) {
				escaped = true;
				saddle_idx = u;
				break;
			}

			// Interior cell u has all 4 cardinal neighbors in-bounds.
			const int32_t nbs[4] = { u - 1, u + 1, u - nx, u + nx };
			for (int32_t d = 0; d < 4; ++d) {
				const int32_t v = nbs[d];
				const size_t vs = static_cast<size_t>(v);
				if (state[vs] != ST_UNVISITED) {
					continue;
				}
				const float hv = sanitize_height(heights[vs]);
				if (hv > cur_w) {
					state[vs] = ST_OPEN;
					open.push(hv, v);
				} else if (hv == cur_w) {
					state[vs] = ST_PENDING;
					level_q.push_back(v);
					pending.push_back(v);
				} else {
					// hv < cur_w: `u` is a pass/col into a strictly lower region!
					// Step 1: O(L) zero-allocation greedy steepest-descent probe to map boundary.
					if (greedy_escape_probe(heights, nx, nz, v)) {
						escaped = true;
						saddle_idx = u;
						break;
					}
					// Step 2: Bounded BFS over < cur_w cells to decide enclosed sub-basin vs escape.
					sub_cells.clear();
					sub_rim.clear();
					state[vs] = ST_PROBE;
					sub_cells.push_back(v);
					size_t sq_head = 0;
					bool sub_escaped = false;

					while (sq_head < sub_cells.size()) {
						const int32_t s = sub_cells[sq_head++];
						const int32_t sz = s / nx;
						const int32_t sx = s - sz * nx;
						if (is_boundary(sx, sz, nx, nz)) {
							sub_escaped = true;
							break;
						}
						const int32_t snbs[4] = { s - 1, s + 1, s - nx, s + nx };
						for (int32_t k = 0; k < 4; ++k) {
							const int32_t nb = snbs[k];
							const size_t nbs_idx = static_cast<size_t>(nb);
							if (state[nbs_idx] != ST_UNVISITED) {
								continue;
							}
							const float nh = sanitize_height(heights[nbs_idx]);
							if (nh < cur_w) {
								state[nbs_idx] = ST_PROBE;
								sub_cells.push_back(nb);
							} else {
								// Rim neighbor (>= cur_w) of the sub-basin: push if sub-basin turns
								// out to be enclosed.
								sub_rim.push_back(nb);
							}
						}
					}

					if (sub_escaped) {
						// Revert probe marks so spill path tracer sees exterior cleanly.
						for (int32_t s : sub_cells) {
							state[static_cast<size_t>(s)] = ST_UNVISITED;
						}
						escaped = true;
						saddle_idx = u;
						break;
					}

					// Enclosed sub-basin (e.g. Bowl 2 inside a double-bowl valley): promote all
					// its cells into pending at cur_w and push its >= cur_w rim into the frontier.
					for (int32_t s : sub_cells) {
						state[static_cast<size_t>(s)] = ST_PENDING;
						pending.push_back(s);
					}
					for (int32_t nb : sub_rim) {
						const size_t nbs_idx = static_cast<size_t>(nb);
						if (state[nbs_idx] != ST_UNVISITED) {
							continue;
						}
						const float nh = sanitize_height(heights[nbs_idx]);
						if (nh == cur_w) {
							state[nbs_idx] = ST_PENDING;
							level_q.push_back(nb);
							pending.push_back(nb);
						} else {
							state[nbs_idx] = ST_OPEN;
							open.push(nh, nb);
						}
					}
				}
			}
		}

		if (escaped) {
			break;
		}

		// No pass at cur_w escaped: commit pending cells into the flooded basin!
		if (has_area_cap &&
				static_cast<int32_t>(committed.size() + pending.size()) >= max_area_cells) {
			// Deterministic partial commit up to exact max_area_cells budget.
			std::sort(pending.begin(), pending.end(), [&](int32_t a, int32_t b) {
				const float ha = sanitize_height(heights[a]);
				const float hb = sanitize_height(heights[b]);
				return ha < hb || (ha == hb && a < b);
			});
			const int32_t remaining = max_area_cells - static_cast<int32_t>(committed.size());
			for (int32_t k = 0; k < remaining && k < static_cast<int32_t>(pending.size()); ++k) {
				const int32_t idx = pending[static_cast<size_t>(k)];
				state[static_cast<size_t>(idx)] = ST_BASIN;
				committed.push_back(idx);
			}
			const float next_elev = (remaining < static_cast<int32_t>(pending.size()))
					? sanitize_height(heights[pending[static_cast<size_t>(remaining)]])
					: (!open.empty() ? open.top().elev : cur_w);
			float max_h = seed_y;
			for (int32_t idx : committed) {
				const float hi = sanitize_height(heights[idx]);
				if (hi > max_h) {
					max_h = hi;
				}
			}
			if (next_elev > max_h) {
				cur_w = has_depth_cap ? std::min(depth_cap_y, next_elev) : next_elev;
			} else {
				const float bumped = max_h + std::max(min_depth_m, 0.01f);
				cur_w = has_depth_cap ? std::min(depth_cap_y, bumped) : bumped;
			}
			capped_area = true;
			break;
		}

		for (int32_t idx : pending) {
			state[static_cast<size_t>(idx)] = ST_BASIN;
			committed.push_back(idx);
		}
	}

	res.saddle_y = cur_w;
	res.surface_y = cur_w;
	res.spills_over = escaped && !capped_depth && !capped_area;

	if (escaped && saddle_idx >= 0) {
		res.saddle_z = saddle_idx / nx;
		res.saddle_x = saddle_idx - res.saddle_z * nx;
	}

	int32_t x0 = nx;
	int32_t z0 = nz;
	int32_t x1 = -1;
	int32_t z1 = -1;
	int32_t flooded = 0;
	for (int32_t idx : committed) {
		const size_t s = static_cast<size_t>(idx);
		const float hi = sanitize_height(heights[s]);
		if ((res.surface_y - hi) >= min_depth_m) {
			res.flooded_mask[s] = 1u;
			++flooded;
			const int32_t cz = idx / nx;
			const int32_t cx = idx - cz * nx;
			if (cx < x0) x0 = cx;
			if (cz < z0) z0 = cz;
			if (cx > x1) x1 = cx;
			if (cz > z1) z1 = cz;
		}
	}
	res.flooded_count = flooded;
	res.has_basin = flooded > 0;
	if (flooded > 0) {
		res.bounds_x0 = x0;
		res.bounds_z0 = z0;
		res.bounds_x1 = x1;
		res.bounds_z1 = z1;
	}

	if (res.spills_over && saddle_idx >= 0) {
		trace_spill_path(
				heights, state.data(), nx, nz,
				params.origin_x, params.origin_z, params.step_x, params.step_z,
				saddle_idx, cur_w, max_spill_steps, res.spill_path_xz, res.spill_path_y);
	}

	return res;
}

} // namespace ttwater
