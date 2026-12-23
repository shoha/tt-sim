// The sculpt stroke (built-in kind 3; utils/terraform/kinds/stroke/): dabs [cx, cz, radius,
// strength, mode]. `mode` packs exact integers in [0, 97870]:
//   bits  0..1: base_mode (0 raise, 1 lower, 2 smooth)
//   bits  2..3: falloff profile (0 Soft, 1 Dome, 2 Plateau, 3 Sharp)
//   bits 4..10: noise_pct (0..100 -> 0.00..1.00 deterministic hash-FBM jitter)
//   bits 11..16: seed_tag (0..47; 0 falls back to p.id when noise_pct > 0)
// Default Soft + noise=0 + seed_tag=0 encodes as exact legacy 0, 1, 2 and takes the exact legacy
// (1 - d^2 / r^2)^2 fast path bit-for-bit, preserving all 204 golden digests.
#include <algorithm>
#include <cmath>

#include "terra_kinds.h"
#include "terra_stages.h"

namespace terra {

namespace {

constexpr int FALLOFF_SOFT = 0;
constexpr int FALLOFF_DOME = 1;
constexpr int FALLOFF_PLATEAU = 2;
constexpr int FALLOFF_SHARP = 3;

inline double stroke_falloff(double t2, int profile) {
	if (profile == FALLOFF_SOFT) {
		const double q = 1.0 - t2;
		return q * q;
	}
	if (profile == FALLOFF_DOME) {
		return std::sqrt(std::max(0.0, 1.0 - t2));
	}
	const double t = std::sqrt(std::max(0.0, t2));
	if (profile == FALLOFF_PLATEAU) {
		return t <= 0.55 ? 1.0 : (1.0 - smoothstep(0.55, 1.0, t));
	}
	if (profile == FALLOFF_SHARP) {
		const double u = std::max(0.0, 1.0 - t);
		return u * u;
	}
	const double q = 1.0 - t2;
	return q * q;
}

inline double value_noise_2d(double x, double z, int64_t seed) {
	const int64_t ix = int64_t(std::floor(x));
	const int64_t iz = int64_t(std::floor(z));
	const double fx = x - double(ix);
	const double fz = z - double(iz);
	const double ux = fx * fx * (3.0 - 2.0 * fx);
	const double uz = fz * fz * (3.0 - 2.0 * fz);
	auto corner = [&](int64_t cx, int64_t cz) -> double {
		const uint64_t h = uint64_t(cx) * 73856093ull ^ uint64_t(cz) * 19349663ull ^ uint64_t(seed) * 83492791ull;
		return hash01(int64_t(h));
	};
	const double v00 = corner(ix, iz);
	const double v10 = corner(ix + 1, iz);
	const double v01 = corner(ix, iz + 1);
	const double v11 = corner(ix + 1, iz + 1);
	const double top = v00 + (v10 - v00) * ux;
	const double bot = v01 + (v11 - v01) * ux;
	return top + (bot - top) * uz;
}

// 3-octave deterministic hash-FBM in [0, 1], zero libm, pure function of world (wx, wz).
inline double stroke_noise_fbm(double wx, double wz, double radius, int64_t seed) {
	const double base_freq = 1.2 / std::max(radius, 0.5);
	double freq = base_freq;
	double amp = 0.5;
	double sum = 0.0;
	for (int oct = 0; oct < 3; oct++) {
		sum += amp * value_noise_2d(wx * freq, wz * freq, seed + int64_t(oct) * 1013LL);
		freq *= 2.0;
		amp *= 0.5;
	}
	return sum * (1.0 / 0.875);
}

} // namespace

static bool stroke_bounds(const Prim &p, double &x0, double &z0, double &x1, double &z1) {
	return dab_bounds(p, 5, x0, z0, x1, z1);
}

static void stroke_apply(const Prim &p, const Grid &g, const Rect &r, const StampOut &out) {
	float *H = out.H, *SW = out.SW;
	if (!(g.sx > 0.0) || !(g.sz > 0.0) || !std::isfinite(g.sx) || !std::isfinite(g.sz)) {
		return;
	}
	double bx0, bz0, bx1, bz1;
	rect_world_box(g, r, bx0, bz0, bx1, bz1);
	for (size_t k = 0; k + 5 <= p.d.size(); k += 5) {
		const double cx = double(p.d[k]);
		const double cz = double(p.d[k + 1]);
		const double rad = double(p.d[k + 2]);
		double str = double(p.d[k + 3]);
		const double raw_mode = double(p.d[k + 4]);
		if (!std::isfinite(cx) || !std::isfinite(cz) || !std::isfinite(rad) || !std::isfinite(str) ||
				!std::isfinite(raw_mode) || !(rad > 0.0)) {
			continue;
		}
		if (raw_mode < -0.5 || raw_mode > 131071.5) {
			continue;
		}
		const int packed = int(std::floor(raw_mode + 0.5));
		if (packed < 0) {
			continue;
		}
		const int mode = packed & 3;
		if (mode > 2) {
			continue;
		}
		if ((mode == 0 || mode == 1) && H == nullptr) {
			continue;
		}
		if (mode == 2 && SW == nullptr) {
			continue;
		}
		const int falloff = (packed >> 2) & 3;
		const int noise_q = std::clamp((packed >> 4) & 127, 0, 100);
		const int seed_tag = (packed >> 11) & 63;
		if (cx + rad < bx0 || cx - rad > bx1 || cz + rad < bz0 || cz - rad > bz1) {
			continue;
		}
		if (mode == 2) {
			str *= smooth_box_var(rad, std::max(g.sx, g.sz));
		}
		Rect b = g.rect_world(cx - rad, cz - rad, cx + rad, cz + rad).inter(r);
		const bool legacy = (falloff == FALLOFF_SOFT && noise_q == 0);
		const double noise_amp = double(noise_q) * 0.01;
		const int64_t seed = seed_tag > 0 ? int64_t(seed_tag) : int64_t(p.id);
		for (int j = b.y0; j < b.y1; j++) {
			const double wz = g.wz(j);
			const double dz = wz - cz;
			for (int i = b.x0; i < b.x1; i++) {
				const double wx = g.wx(i);
				const double dx = wx - cx;
				const double t2 = (dx * dx + dz * dz) / (rad * rad);
				if (t2 >= 1.0) {
					continue;
				}
				double f;
				if (legacy) {
					f = (1.0 - t2) * (1.0 - t2) * str;
				} else {
					double w = stroke_falloff(t2, falloff);
					if (noise_q > 0) {
						const double n = stroke_noise_fbm(wx, wz, rad, seed);
						const double jitter = std::clamp(1.0 + noise_amp * 0.65 * (2.0 * n - 1.0), 0.15, 1.65);
						w *= jitter;
					}
					f = w * str;
				}
				int64_t o = out.idx(i, j, g.w);
				if (mode == 0) {
					H[o] = float(H[o] + f);
				} else if (mode == 1) {
					H[o] = float(H[o] - f);
				} else {
					SW[o] = float(SW[o] + f);
				}
			}
		}
	}
}

TERRA_KIND(3, "stroke", STAGE_COMPOSE, 0, 5, stroke_bounds, stroke_apply);

} // namespace terra
