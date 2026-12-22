// Cliff / escarpment spline primitive (kind 22; utils/terraform/kinds/cliff/):
// [high_y, drop_height, width, drop_side, crispness, scree, x0, z0, x1, z1, ...].
// Along the Chaikin-conditioned polyline, the high side holds `high_y` behind a convex grassy lip,
// the scarp drops steeply (53..74 deg, triggering rock-band rules) by `drop_height` on `drop_side`
// (+1 left / -1 right of travel), and the drop foot forms a concave scree apron before blending
// cleanly back into surrounding terrain within `width` meters. Strictly per-sample with exact
// block-pruned nearest-segment search (zero libm calls, bit-identical across tile seams).
#include <algorithm>
#include <cmath>
#include <vector>

#include "../terra_kinds.h"

namespace terra {

namespace {

constexpr int CLIFF_HEADER = 6;
// tan(53.5 deg) .. tan(74 deg): constants, zero libm calls.
constexpr double TAN_MIN_SLOPE = 1.351422449755599;
constexpr double TAN_MAX_SLOPE = 3.4874144438409087;
constexpr double LIP_SHARE = 0.96;

} // namespace

static bool cliff_bounds(const Prim &p, double &x0, double &z0, double &x1, double &z1) {
	if (p.d.size() < CLIFF_HEADER + 4) {
		return false;
	}
	const double wid = std::max(0.0, double(p.d[2]));
	return line_bounds(p, CLIFF_HEADER, wid, x0, z0, x1, z1);
}

static void cliff_apply(const Prim &p, const Grid &g, const Rect &r, const StampOut &out) {
	if (out.H == nullptr || p.d.size() < CLIFF_HEADER + 4) {
		return;
	}
	const double high_y = double(p.d[0]);
	const double drop_h = double(p.d[1]);
	const double wid = double(p.d[2]);
	const double drop_side = p.d[3] >= 0.0f ? 1.0 : -1.0;
	const double crispness = std::clamp(double(p.d[4]), 0.0, 1.0);
	const double scree = std::clamp(double(p.d[5]), 0.0, 1.0);
	if (drop_h <= 0.0 || wid <= 1e-6) {
		return;
	}
	const int raw_count = int((p.d.size() - CLIFF_HEADER) / 2);
	if (raw_count < 2) {
		return;
	}
	const std::vector<float> smooth_pts = chaikin(p.d.data() + CLIFF_HEADER, raw_count, 2);
	const Line l = resample(smooth_pts.data(), int(smooth_pts.size() / 2), 0.5);
	const int n_pts = l.n();
	if (n_pts < 2) {
		return;
	}
	const double total_len = l.s.back();
	if (total_len <= 1e-6) {
		return;
	}

	// Precompute per-segment left normals and angle-bisector vertex normals for continuous sign.
	const int n_segs = n_pts - 1;
	std::vector<double> snx(size_t(n_segs), 0.0), snz(size_t(n_segs), 0.0);
	for (int k = 0; k < n_segs; k++) {
		const double dx = l.x[k + 1] - l.x[k];
		const double dz = l.z[k + 1] - l.z[k];
		const double len = std::sqrt(dx * dx + dz * dz);
		if (len > 1e-12) {
			snx[size_t(k)] = -dz / len;
			snz[size_t(k)] = dx / len;
		}
	}
	std::vector<double> vnx(size_t(n_pts), 0.0), vnz(size_t(n_pts), 0.0);
	for (int v = 0; v < n_pts; v++) {
		double ax = 0.0, az = 0.0;
		if (v > 0) {
			ax += snx[size_t(v - 1)];
			az += snz[size_t(v - 1)];
		}
		if (v < n_segs) {
			ax += snx[size_t(v)];
			az += snz[size_t(v)];
		}
		const double len = std::sqrt(ax * ax + az * az);
		if (len > 1e-12) {
			vnx[size_t(v)] = ax / len;
			vnz[size_t(v)] = az / len;
		} else if (v < n_segs) {
			vnx[size_t(v)] = snx[size_t(v)];
			vnz[size_t(v)] = snz[size_t(v)];
		} else {
			vnx[size_t(v)] = snx[size_t(v - 1)];
			vnz[size_t(v)] = snz[size_t(v - 1)];
		}
	}

	// Cross-section profile parameters.
	const double low_y = high_y - drop_h;
	const double foot_share = scree * 0.20;
	const double drop_share = LIP_SHARE - foot_share;
	const double tan_slope = TAN_MIN_SLOPE + (TAN_MAX_SLOPE - TAN_MIN_SLOPE) * crispness;
	const double face_hi = std::max(1e-6, wid * 0.55);
	const double face_lo = std::min(0.35, face_hi);
	const double face_w = std::clamp((drop_h * drop_share) / tan_slope, face_lo, face_hi);
	const double lip_w = std::max(0.25, (1.0 - 0.65 * crispness) * 0.8);
	const double scree_w = std::max(0.4, std::min(wid - face_w, 0.6 + scree * 2.4));
	const double inner_w = wid * 0.55;
	const double end_taper = std::min(wid * 0.45, total_len * 0.25);

	double bx0, bz0, bx1, bz1;
	rect_world_box(g, r, bx0, bz0, bx1, bz1);
	std::vector<int> segs;
	segments_near(l, wid, bx0, bz0, bx1, bz1, segs);
	if (segs.empty()) {
		return;
	}

	float *H = out.H;
	std::vector<int> cand;
	std::vector<double> tmp;
	for_blocks(g, r, [&](const Rect &b, double cx, double cz, double h) {
		block_candidates(l, segs, cx, cz, h, wid, cand, tmp);
		if (cand.empty()) {
			return;
		}
		for (int j = b.y0; j < b.y1; j++) {
			const double wz = g.wz(j);
			for (int i = b.x0; i < b.x1; i++) {
				const double wx = g.wx(i);
				double best_d2 = 1e30;
				double best_t = 0.0;
				int best_k = -1;
				for (int k : cand) {
					double t = 0.0;
					const double d2 = seg_d2(l, k, wx, wz, t);
					if (d2 < best_d2) {
						best_d2 = d2;
						best_t = t;
						best_k = k;
					}
				}
				if (best_k < 0 || best_d2 >= wid * wid) {
					continue;
				}
				const double dist = std::sqrt(best_d2);
				const double qx = l.x[best_k] + (l.x[best_k + 1] - l.x[best_k]) * best_t;
				const double qz = l.z[best_k] + (l.z[best_k + 1] - l.z[best_k]) * best_t;
				const double rx = wx - qx;
				const double rz = wz - qz;
				double side_dot = 0.0;
				if (best_t > 1e-6 && best_t < 1.0 - 1e-6) {
					side_dot = rx * snx[size_t(best_k)] + rz * snz[size_t(best_k)];
				} else {
					const int v = best_t <= 0.5 ? best_k : best_k + 1;
					side_dot = rx * vnx[size_t(v)] + rz * vnz[size_t(v)];
				}
				const double sd = (side_dot * drop_side >= 0.0) ? dist : -dist;
				const double arc = l.s[best_k] + (l.s[best_k + 1] - l.s[best_k]) * best_t;

				double w = dist <= inner_w ? 1.0 : (1.0 - smoothstep(inner_w, wid, dist));
				if (end_taper > 1e-6) {
					w *= smoothstep(0.0, end_taper, arc) * smoothstep(0.0, end_taper, total_len - arc);
				}
				if (w <= 0.0) {
					continue;
				}

				double prof = 0.0;
				if (sd <= -lip_w) {
					prof = 1.0;
				} else if (sd <= 0.0) {
					const double u = (sd + lip_w) / lip_w;
					prof = 1.0 - (1.0 - LIP_SHARE) * u * u;
				} else if (sd <= face_w) {
					const double u = sd / face_w;
					prof = LIP_SHARE - drop_share * u;
				} else if (sd < face_w + scree_w) {
					const double q = (sd - face_w) / scree_w;
					prof = foot_share * (1.0 - q) * (1.0 - q);
				} else {
					prof = 0.0;
				}

				const double target_y = low_y + drop_h * prof;
				const int64_t o = int64_t(j) * g.w + i;
				H[o] = float(double(H[o]) + (target_y - double(H[o])) * w);
			}
		}
	});
}

TERRA_KIND(22, "cliff", STAGE_COMPOSE, 6, 2, cliff_bounds, cliff_apply);

} // namespace terra
