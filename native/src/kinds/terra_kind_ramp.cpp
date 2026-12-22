// Two-point ramp / slope primitive (kind 21; utils/terraform/kinds/ramp/):
// [x0, z0, y0, x1, z1, y1, width, bank_width, curve_mode].
// Grades a flat-topped walkable ramp from (x0, z0) at elevation y0 to (x1, z1) at elevation y1
// across full width `width` meters, with a smooth C1 embankment of `bank_width` meters around
// the sides and ends. `curve_mode`: 0 = linear grade, 1 = S-curve (smoothstep).
// Reads and blends the composed height so far in document order, per sample, using only exact
// arithmetic and std::sqrt (zero libm calls, bit-identical across platforms and tile seams).
#include <algorithm>
#include <cmath>

#include "../terra_kinds.h"

namespace terra {

namespace {

constexpr int RAMP_HEADER = 9;

} // namespace

static bool ramp_bounds(const Prim &p, double &x0, double &z0, double &x1, double &z1) {
	if (p.d.size() < RAMP_HEADER) {
		return false;
	}
	const double ax = double(p.d[0]);
	const double az = double(p.d[1]);
	const double bx = double(p.d[3]);
	const double bz = double(p.d[4]);
	const double reach = std::max(0.0, double(p.d[6])) * 0.5 + std::max(0.0, double(p.d[7]));
	x0 = std::min(ax, bx) - reach;
	z0 = std::min(az, bz) - reach;
	x1 = std::max(ax, bx) + reach;
	z1 = std::max(az, bz) + reach;
	return true;
}

static void ramp_apply(const Prim &p, const Grid &g, const Rect &r, const StampOut &out) {
	if (out.H == nullptr || p.d.size() < RAMP_HEADER) {
		return;
	}
	const double ax = double(p.d[0]);
	const double az = double(p.d[1]);
	const double y0 = double(p.d[2]);
	const double bx = double(p.d[3]);
	const double bz = double(p.d[4]);
	const double y1 = double(p.d[5]);
	const double wid = double(p.d[6]);
	const double bank = std::max(0.0, double(p.d[7]));
	const bool s_curve = p.d[8] >= 0.5f;
	if (wid <= 0.0) {
		return;
	}
	const double dx = bx - ax;
	const double dz = bz - az;
	const double len2 = dx * dx + dz * dz;
	if (len2 < 1e-12) {
		return;
	}
	const double len = std::sqrt(len2);
	const double tx = dx / len;
	const double tz = dz / len;
	const double nx = -tz;
	const double nz = tx;
	const double hw = wid * 0.5;
	const double reach = hw + bank;
	const Rect box = g.rect_world(
							  std::min(ax, bx) - reach,
							  std::min(az, bz) - reach,
							  std::max(ax, bx) + reach,
							  std::max(az, bz) + reach)
							 .inter(r);
	if (box.empty()) {
		return;
	}
	float *H = out.H;
	for (int j = box.y0; j < box.y1; j++) {
		const double pz = g.wz(j) - az;
		for (int i = box.x0; i < box.x1; i++) {
			const double px = g.wx(i) - ax;
			const double s = px * tx + pz * tz;
			const double lat = std::fabs(px * nx + pz * nz);
			const double s_out = s < 0.0 ? -s : (s > len ? s - len : 0.0);
			const double d_lat = std::max(0.0, lat - hw);
			const double d_out = std::sqrt(d_lat * d_lat + s_out * s_out);
			double w = 0.0;
			if (d_out <= 0.0) {
				w = 1.0;
			} else if (bank > 1e-9 && d_out < bank) {
				w = 1.0 - smoothstep(0.0, bank, d_out);
			} else {
				continue;
			}
			const double u = std::clamp(s / len, 0.0, 1.0);
			const double f = s_curve ? (u * u * (3.0 - 2.0 * u)) : u;
			const double target_y = y0 + (y1 - y0) * f;
			const int64_t o = int64_t(j) * g.w + i;
			H[o] = float(double(H[o]) + (target_y - double(H[o])) * w);
		}
	}
}

TERRA_KIND(21, "ramp", STAGE_COMPOSE, 9, 0, ramp_bounds, ramp_apply);

} // namespace terra
