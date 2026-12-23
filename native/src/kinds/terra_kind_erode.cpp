// Thermal & hydraulic erosion brush (kind 23; utils/terraform/kinds/erode/):
// Dabs [cx, cz, radius, strength, talus_deg, hydraulic] (STRIDE = 6).
// Runs ERODE_PASSES (6) synchronous double-buffered iterations over a local padded window:
//   1. Symmetric 8-neighbor thermal talus relaxation (~36 deg default scree angle, mass-conserving
//      inside the brush disc with smooth edge taper via min(w_a, w_b), unconditionally monotone).
//   2. Deterministic multi-flow hydraulic rill routing + shallow gully incision / gentle-slope
//      deposition scaled by `hydraulic` in [0, 1].
// Pure C++17 (zero godot-cpp, zero libm calls, -ffp-contract=off, bit-exact across TILE=128 seams
// via stamp_rect's backward halo window).
#include <algorithm>
#include <cmath>
#include <vector>

#include "../terra_kinds.h"

namespace terra {

namespace {

constexpr int ERODE_STRIDE = 6;
constexpr double DEG_TO_RAD = PI / 180.0;
constexpr int NB_DX[8] = { -1, 0, 1, -1, 1, -1, 0, 1 };
constexpr int NB_DZ[8] = { -1, -1, -1, 0, 0, 1, 1, 1 };

} // namespace

static bool erode_bounds(const Prim &p, double &x0, double &z0, double &x1, double &z1) {
	return dab_bounds(p, ERODE_STRIDE, x0, z0, x1, z1);
}

static void erode_apply(const Prim &p, const Grid &g, const Rect &r, const StampOut &out) {
	if (out.H == nullptr || p.d.size() < size_t(ERODE_STRIDE) || r.empty() || !(g.sx > 0.0) || !(g.sz > 0.0) ||
			!std::isfinite(g.sx) || !std::isfinite(g.sz)) {
		return;
	}
	Rect src = r.grow(ERODE_HALO).clip(g.w, g.h);
	if (out.pitch > 0) {
		const int max_y = out.rows > 0 ? (out.y0 + out.rows) : g.h;
		src = src.inter(Rect{ out.x0, out.y0, out.x0 + out.pitch, max_y });
	}
	if (src.empty()) {
		return;
	}

	const int sw = src.x1 - src.x0;
	const int sh = src.y1 - src.y0;
	const size_t n = size_t(sw) * size_t(sh);

	std::vector<double> mask(n, 0.0);
	std::vector<double> strength(n, 0.0);
	std::vector<double> talus_tan(n, 0.0);
	std::vector<double> hydro(n, 0.0);
	std::vector<double> wsum(n, 0.0);

	double sbx0, sbz0, sbx1, sbz1;
	rect_world_box(g, src, sbx0, sbz0, sbx1, sbz1);

	bool any_mask = false;
	bool any_hydro = false;
	for (size_t k = 0; k + ERODE_STRIDE <= p.d.size(); k += ERODE_STRIDE) {
		const double cx = double(p.d[k]);
		const double cz = double(p.d[k + 1]);
		const double rad = double(p.d[k + 2]);
		const double raw_str = double(p.d[k + 3]);
		const double raw_tdeg = double(p.d[k + 4]);
		const double raw_hy = double(p.d[k + 5]);
		if (!std::isfinite(cx) || !std::isfinite(cz) || !std::isfinite(rad) || !std::isfinite(raw_str) ||
				!std::isfinite(raw_tdeg) || !std::isfinite(raw_hy) || !(rad > 0.0)) {
			continue;
		}
		if (cx + rad < sbx0 || cx - rad > sbx1 || cz + rad < sbz0 || cz - rad > sbz1) {
			continue;
		}
		const double str = std::clamp(raw_str, 0.0, 4.0);
		if (str <= 0.0) {
			continue;
		}
		const double tdeg = std::clamp(raw_tdeg, 15.0, 65.0);
		const double ttan = det_tan(tdeg * DEG_TO_RAD);
		const double hy = std::clamp(raw_hy, 0.0, 1.0);
		if (hy > 0.0) {
			any_hydro = true;
		}

		const Rect box = g.rect_world(cx - rad, cz - rad, cx + rad, cz + rad).inter(src);
		if (box.empty()) {
			continue;
		}
		const double inv_r2 = 1.0 / (rad * rad);
		for (int j = box.y0; j < box.y1; j++) {
			const double dz = g.wz(j) - cz;
			const size_t row = size_t(j - src.y0) * size_t(sw);
			for (int i = box.x0; i < box.x1; i++) {
				const double dx = g.wx(i) - cx;
				const double t2 = (dx * dx + dz * dz) * inv_r2;
				if (t2 >= 1.0) {
					continue;
				}
				const double q = 1.0 - t2;
				const double w = q * q;
				if (w <= 0.0) {
					continue;
				}
				any_mask = true;
				const size_t idx = row + size_t(i - src.x0);
				if (w > mask[idx]) {
					mask[idx] = w;
				}
				strength[idx] = std::min(2.5, strength[idx] + str * w);
				talus_tan[idx] += ttan * w;
				hydro[idx] += hy * w;
				wsum[idx] += w;
			}
		}
	}
	if (!any_mask) {
		return;
	}

	std::vector<double> cur_h(n, 0.0);
	std::vector<double> nxt_h(n, 0.0);
	std::vector<double> rain;
	std::vector<double> cur_w;
	std::vector<double> nxt_w;
	std::vector<double> inv_down;
	if (any_hydro) {
		rain.assign(n, 0.0);
		cur_w.assign(n, 0.0);
		nxt_w.assign(n, 0.0);
		inv_down.assign(n, 0.0);
	}

	for (int j = src.y0; j < src.y1; j++) {
		const size_t row = size_t(j - src.y0) * size_t(sw);
		for (int i = src.x0; i < src.x1; i++) {
			const size_t idx = row + size_t(i - src.x0);
			cur_h[idx] = double(out.H[out.idx(i, j, g.w)]);
			if (wsum[idx] > 0.0) {
				const double inv_ws = 1.0 / wsum[idx];
				talus_tan[idx] *= inv_ws;
				hydro[idx] *= inv_ws;
				if (any_hydro) {
					const uint64_t key = uint64_t(j) * 1000003ull ^ uint64_t(i) * 9176ull ^ uint64_t(p.id) * 131ull;
					const double rn = (0.35 + 0.65 * hash01(int64_t(key))) * mask[idx];
					rain[idx] = rn;
					cur_w[idx] = rn;
				}
			}
		}
	}

	const double d_diag = std::sqrt(g.sx * g.sx + g.sz * g.sz);
	const double nb_dist[8] = { d_diag, g.sz, d_diag, g.sx, g.sx, d_diag, g.sz, d_diag };
	const double nb_inv_dist[8] = {
		1.0 / d_diag, 1.0 / g.sz, 1.0 / d_diag, 1.0 / g.sx, 1.0 / g.sx, 1.0 / d_diag, 1.0 / g.sz, 1.0 / d_diag
	};

	for (int pass = 0; pass < ERODE_PASSES; pass++) {
		if (any_hydro) {
			for (int ly = 0; ly < sh; ly++) {
				const size_t row = size_t(ly) * size_t(sw);
				for (int lx = 0; lx < sw; lx++) {
					const size_t idx = row + size_t(lx);
					if (mask[idx] <= 0.0) {
						inv_down[idx] = 0.0;
						continue;
					}
					const double hc = cur_h[idx];
					double sum_d = 0.0;
					for (int d = 0; d < 8; d++) {
						const int nx = lx + NB_DX[d];
						const int ny = ly + NB_DZ[d];
						if (nx < 0 || nx >= sw || ny < 0 || ny >= sh) {
							continue;
						}
						const size_t nidx = size_t(ny) * size_t(sw) + size_t(nx);
						if (mask[nidx] <= 0.0) {
							continue;
						}
						const double dh = hc - cur_h[nidx];
						if (dh > 1e-6) {
							sum_d += dh * nb_inv_dist[d];
						}
					}
					inv_down[idx] = sum_d > 1e-9 ? (1.0 / sum_d) : 0.0;
				}
			}
		}

		for (int ly = 0; ly < sh; ly++) {
			const size_t row = size_t(ly) * size_t(sw);
			for (int lx = 0; lx < sw; lx++) {
				const size_t idx = row + size_t(lx);
				const double wc = mask[idx];
				const double hc = cur_h[idx];
				if (wc <= 0.0) {
					nxt_h[idx] = hc;
					if (any_hydro) {
						nxt_w[idx] = 0.0;
					}
					continue;
				}
				const double sc = strength[idx];
				const double tc = talus_tan[idx];
				const double hyc = hydro[idx];
				double delta_h = 0.0;
				double in_w = 0.0;
				double max_slope = 0.0;

				for (int d = 0; d < 8; d++) {
					const int nx = lx + NB_DX[d];
					const int ny = ly + NB_DZ[d];
					if (nx < 0 || nx >= sw || ny < 0 || ny >= sh) {
						continue;
					}
					const size_t nidx = size_t(ny) * size_t(sw) + size_t(nx);
					const double wn = mask[nidx];
					if (wn <= 0.0) {
						continue;
					}
					const double edge_w = std::min(wc, wn);
					const double hn = cur_h[nidx];
					const double dh = hc - hn;
					const double talus_h = 0.5 * (tc + talus_tan[nidx]) * nb_dist[d];
					const double rate = std::clamp(0.045 * 0.5 * (sc + strength[nidx]), 0.0, 0.055);
					if (dh > talus_h) {
						delta_h -= (dh - talus_h) * rate * edge_w;
					} else if (-dh > talus_h) {
						delta_h += (-dh - talus_h) * rate * edge_w;
					}
					if (any_hydro) {
						if (dh > 1e-6) {
							const double sl = dh * nb_inv_dist[d];
							if (sl > max_slope) {
								max_slope = sl;
							}
						} else if (dh < -1e-6 && inv_down[nidx] > 0.0) {
							const double sl_in = (-dh) * nb_inv_dist[d];
							in_w += cur_w[nidx] * (sl_in * inv_down[nidx]);
						}
					}
				}

				if (any_hydro) {
					if (hyc > 0.0) {
						const double flow = cur_w[idx];
						if (flow > 0.0 && max_slope > 0.08) {
							const double sl_cap = std::min(max_slope, 2.5);
							const double incise = std::clamp(0.032 * sc * hyc * flow * sl_cap * wc, 0.0, 0.045);
							delta_h -= incise;
						} else if (in_w > 0.25 && max_slope < 0.14) {
							const double dep_k = std::clamp(1.0 - max_slope / 0.14, 0.0, 1.0);
							const double dep = std::clamp(0.012 * sc * hyc * in_w * dep_k * wc, 0.0, 0.02);
							delta_h += dep;
						}
					}
					nxt_w[idx] = std::clamp(0.18 * rain[idx] + 0.82 * in_w, 0.0, 4.0) * wc;
				}
				nxt_h[idx] = hc + delta_h;
			}
		}

		cur_h.swap(nxt_h);
		if (any_hydro) {
			cur_w.swap(nxt_w);
		}
	}

	float *H = out.H;
	for (int j = r.y0; j < r.y1; j++) {
		const size_t row = size_t(j - src.y0) * size_t(sw);
		for (int i = r.x0; i < r.x1; i++) {
			const size_t idx = row + size_t(i - src.x0);
			if (mask[idx] > 0.0) {
				H[out.idx(i, j, g.w)] = float(cur_h[idx]);
			}
		}
	}
}

TERRA_KIND(23, "erode", STAGE_COMPOSE, 0, ERODE_STRIDE, erode_bounds, erode_apply);

} // namespace terra
