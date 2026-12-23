// The hill (built-in kind 1; utils/terraform/kinds/hill/): [cx, cz, height, radius, profile].
//   profile >= 0: legacy Knoll/hill power curve, height * (1 - d^2 / r^2)^profile (bit-exact legacy)
//   profile == -1: Mesa stamp (flat plateau top, rock-triggering cliff shoulder, concave talus toe)
//   profile == -2: Crater stamp (recessed circular bowl, raised rim crest, outer ejecta slope)
#include <cmath>

#include "terra_kinds.h"

namespace terra {

namespace {

inline double hill_stamp_profile(double t2, double prof) {
	if (prof >= 0.0) {
		return det_pow(1.0 - t2, prof);
	}
	const double t = std::sqrt(std::max(0.0, t2));
	if (prof > -1.5) {
		// Mesa (-1.0): flat plateau (0..0.55), steep cliff scarp (0.55..0.85), concave talus (0.85..1.0).
		if (t <= 0.55) {
			return 1.0;
		}
		if (t < 0.85) {
			return 1.0 - 0.88 * smoothstep(0.55, 0.85, t);
		}
		const double q = (t - 0.85) / 0.15;
		return 0.12 * (1.0 - q) * (1.0 - q);
	}
	// Crater (-2.0): depressed bowl (-1.0 at center) rising to raised rim (+0.32 at t=0.72), tapering out.
	constexpr double RIM_T = 0.72;
	constexpr double RIM_H = 0.32;
	if (t < RIM_T) {
		const double u = t / RIM_T;
		return -1.0 + (1.0 + RIM_H) * smoothstep(0.0, 1.0, u * u);
	}
	const double v = (t - RIM_T) / (1.0 - RIM_T);
	return RIM_H * (1.0 - smoothstep(0.0, 1.0, v));
}

} // namespace

static bool hill_bounds(const Prim &p, double &x0, double &z0, double &x1, double &z1) {
	if (p.d.size() < 4 || !std::isfinite(p.d[0]) || !std::isfinite(p.d[1]) || !std::isfinite(p.d[3]) || !(p.d[3] > 0.0f)) {
		x0 = z0 = 1.0;
		x1 = z1 = -1.0;
		return true;
	}
	double r = double(p.d[3]);
	x0 = double(p.d[0]) - r;
	z0 = double(p.d[1]) - r;
	x1 = double(p.d[0]) + r;
	z1 = double(p.d[1]) + r;
	return true;
}

static void hill_apply(const Prim &p, const Grid &g, const Rect &r, const StampOut &out) {
	if (out.H == nullptr || p.d.size() < 5 || !(g.sx > 0.0) || !(g.sz > 0.0) || !std::isfinite(g.sx) ||
			!std::isfinite(g.sz)) {
		return;
	}
	float *H = out.H;
	double cx = double(p.d[0]), cz = double(p.d[1]), hgt = double(p.d[2]), rad = double(p.d[3]),
		   prof = double(p.d[4]);
	if (!std::isfinite(cx) || !std::isfinite(cz) || !std::isfinite(hgt) || !std::isfinite(rad) ||
			!std::isfinite(prof) || !(rad > 0.0)) {
		return;
	}
	Rect b = g.rect_world(cx - rad, cz - rad, cx + rad, cz + rad).inter(r);
	for (int j = b.y0; j < b.y1; j++) {
		for (int i = b.x0; i < b.x1; i++) {
			double dx = g.wx(i) - cx, dz = g.wz(j) - cz;
			double t2 = (dx * dx + dz * dz) / (rad * rad);
			if (t2 >= 1.0) {
				continue;
			}
			float &h = H[out.idx(i, j, g.w)];
			h = float(h + hgt * hill_stamp_profile(t2, prof));
		}
	}
}

TERRA_KIND(1, "hill", STAGE_COMPOSE, 5, 0, hill_bounds, hill_apply);

} // namespace terra
