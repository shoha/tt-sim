// Spike river-profile (2026-12-08; docs/research/2026-12-08-smooth-terraform/approaches.md A1): a
// drawn river as a CONTINUOUS function of its stroke. Today's drawn-river derive is a chain of yes/no
// decisions (reaches, lips, fall records, holds) remade every held send, so a small pen move can flip
// one and the world pops (river_discontinuities.md). Here nothing is decided:
//
// - The line is the pen's points smoothed by a short symmetric window along their arc (no split
//   points, no stations), so a new pen point moves only the last PROFILE_SMOOTH_M of line.
// - The water level W(s) is the running minimum of the ground under the line (less the freeboard),
//   averaged over a short window downstream (never above that minimum, so never over the ground) and
//   kept monotone. No lattice, no reaches.
// - The fall weight f(s) in [0, 1] is a smoothstep of W's drop over a short run round s: a fall grows
//   in as the drop appears. The plunge pool is a shape driven by the weight: just past a weighted run
//   the cross-section widens and deepens by an amount that scales with the weight and the drop.
// - The carve (carve_rect) reads W as its level line and the cross-section per point; WL is W
//   wherever the carved ground stands under it, so wetness follows a continuous depth.
//
// Every operation is a sum, product, min, max, clamp or smoothstep of continuous inputs (no sin, cos
// or exp), so the bits are the same on every platform and the output is continuous in the stroke.

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdlib>
#include <vector>

#include "terra_stages.h"

namespace terra {

namespace {
// Off by default; the environment variable TT_RIVER_PROFILE turns it on from the start (the spike's
// test run with the model on).
std::atomic<bool> g_profile{ std::getenv("TT_RIVER_PROFILE") != nullptr };

// The line's smoothing half window along the pen's arc.
constexpr double PROFILE_SMOOTH_M = 1.5;
// W(s) averages the running minimum over this much arc downstream of s (triangle weights).
constexpr double LEVEL_AHEAD_M = 1.0;
// The fall weight reads W's drop between s - FALL_HALF_M and s + FALL_HALF_M ...
constexpr double FALL_HALF_M = 0.75;
// ... and is 0 at a drop of FALL_W0_M, 1 at FALL_W1_M (around FALL_MIN, 0.75).
constexpr double FALL_W0_M = 0.45;
constexpr double FALL_W1_M = 1.05;
// The plunge pool: past a weighted run it reaches POOL_RUN_M + POOL_RUN_PER_DROP * drop downstream,
// deepens the bed by PLUNGE_PER_DROP * drop (clamped) and widens the half width by POOL_WIDEN.
constexpr double POOL_RUN_M = 1.5;
constexpr double POOL_RUN_PER_DROP = 0.4;
constexpr double PLUNGE_PER_DROP = 0.3;
constexpr double PLUNGE_MIN_M = 0.2;
constexpr double PLUNGE_MAX_M = 0.9;
constexpr double POOL_WIDEN = 0.6;

double hump(double u) {
	double v = 1.0 - u * u;
	return v > 0.0 ? v * v : 0.0;
}

// Linear read of the per-point array `v` at arc `s` of evenly resampled arcs `arc` (clamped).
double at_arc(const std::vector<double> &v, const std::vector<double> &arc, double s) {
	const int n = int(v.size());
	if (s <= arc[0]) {
		return v[0];
	}
	if (s >= arc[n - 1]) {
		return v[n - 1];
	}
	int k = std::clamp(int(s / RIVER_DS), 0, n - 2);
	while (k + 1 < n - 1 && arc[k + 1] < s) {
		k++;
	}
	while (k > 0 && arc[k] > s) {
		k--;
	}
	double span = std::max(arc[k + 1] - arc[k], 1e-9);
	double t = std::clamp((s - arc[k]) / span, 0.0, 1.0);
	return v[k] + (v[k + 1] - v[k]) * t;
}
} // namespace

void set_river_profile(bool on) {
	g_profile.store(on);
}

bool river_profile_on() {
	return g_profile.load();
}

std::vector<float> profile_condition(const float *pts, int count) {
	Line a = resample(pts, count, RIVER_DS);
	const int n = a.n();
	std::vector<float> out;
	out.reserve(size_t(n) * 2);
	if (n < 2) {
		for (int k = 0; k < n; k++) {
			out.push_back(float(a.x[k]));
			out.push_back(float(a.z[k]));
		}
		return out;
	}
	const double total = a.s[n - 1];
	for (int k = 0; k < n; k++) {
		// The window shrinks to the ends, so the source and the pen's tip stay where they are drawn
		// and the window is symmetric everywhere (no drift toward either end).
		double h = std::min({ PROFILE_SMOOTH_M, a.s[k], total - a.s[k] });
		double sx = 0.0, sz = 0.0, sw = 0.0;
		for (int j = k; j >= 0 && a.s[k] - a.s[j] <= h; j--) {
			double w = h > 0.0 ? 1.0 - (a.s[k] - a.s[j]) / (h + RIVER_DS) : 1.0;
			sx += a.x[j] * w;
			sz += a.z[j] * w;
			sw += w;
		}
		for (int j = k + 1; j < n && a.s[j] - a.s[k] <= h; j++) {
			double w = 1.0 - (a.s[j] - a.s[k]) / (h + RIVER_DS);
			sx += a.x[j] * w;
			sz += a.z[j] * w;
			sw += w;
		}
		out.push_back(float(sx / sw));
		out.push_back(float(sz / sw));
	}
	return out;
}

void solve_river_profile(River &r, const Grid &g, const float *H0, double recv_level) {
	const Line &l = r.l;
	const int n = l.n();
	r.profile = true;
	r.falls.clear();
	r.fill.clear();
	r.ahead_used = false;
	r.face_held = false;
	r.flow_extended = false;
	// The running minimum of the ground under the line, less the freeboard (and never under a
	// receiver's level: the river joins it).
	// First the ground profile CLOSED over GAP_M (a max over a window, then a min over a window: a
	// dip narrower than GAP_M is filled to its lower rim, a monotone step is left as it is). The
	// closing is continuous in the ground: a far rim the pen climbs raises the fill with it.
	std::vector<double> raw(n), dil(n), clo(n), m(n);
	for (int k = 0; k < n; k++) {
		raw[k] = g.bilinear(H0, l.x[k], l.z[k]) - RIVER_FREEBOARD;
	}
	const double half = GAP_M * 0.5;
	for (int k = 0; k < n; k++) {
		double v = raw[k];
		for (int j = k - 1; j >= 0 && l.s[k] - l.s[j] <= half; j--) {
			v = std::max(v, raw[j]);
		}
		for (int j = k + 1; j < n && l.s[j] - l.s[k] <= half; j++) {
			v = std::max(v, raw[j]);
		}
		dil[k] = v;
	}
	for (int k = 0; k < n; k++) {
		double v = dil[k];
		for (int j = k - 1; j >= 0 && l.s[k] - l.s[j] <= half; j--) {
			v = std::min(v, dil[j]);
		}
		for (int j = k + 1; j < n && l.s[j] - l.s[k] <= half; j++) {
			v = std::min(v, dil[j]);
		}
		clo[k] = std::max(v, raw[k]);
		m[k] = k == 0 ? clo[k] : std::min(m[k - 1], clo[k]);
	}
	// The filled gap's ground top beside the channel (River::fill, read by carve_rect): the level
	// plus a freeboard that eases in with the fill's height, so a fill starting is no step.
	bool any_fill = false;
	std::vector<float> fill(n, NO_GAP_FILL);
	for (int k = 0; k < n; k++) {
		double up = m[k] - raw[k];
		if (up > 1e-4) {
			fill[k] = float(raw[k] + RIVER_FREEBOARD + up * smoothstep(0.0, 0.3, up));
			any_fill = true;
		}
	}
	if (any_fill) {
		r.fill = fill;
	}
	if (!std::isnan(recv_level)) {
		for (int k = 0; k < n; k++) {
			m[k] = std::max(m[k], recv_level);
		}
	}
	// W: the minimum averaged over LEVEL_AHEAD_M downstream (each term is at most m[k], so the water
	// never stands over the running minimum), then kept monotone (a truncated window at the tip).
	std::vector<double> lv(n);
	for (int k = 0; k < n; k++) {
		double sum = 0.0, sw = 0.0;
		for (int j = k; j < n && l.s[j] - l.s[k] < LEVEL_AHEAD_M; j++) {
			double w = 1.0 - (l.s[j] - l.s[k]) / LEVEL_AHEAD_M;
			sum += m[j] * w;
			sw += w;
		}
		lv[k] = sum / sw;
		if (k > 0) {
			lv[k] = std::min(lv[k], lv[k - 1]);
		}
	}
	// The fall weight and the local drop.
	std::vector<double> drop(n), fw(n);
	for (int k = 0; k < n; k++) {
		drop[k] = at_arc(lv, l.s, l.s[k] - FALL_HALF_M) - at_arc(lv, l.s, l.s[k] + FALL_HALF_M);
		fw[k] = smoothstep(FALL_W0_M, FALL_W1_M, drop[k]);
	}
	// The plunge pool: each weighted point pushes a hump downstream of it; the pool at a point is the
	// largest push it receives, less where the point is itself on the face.
	std::vector<double> pool(n, 0.0), plunge(n, 0.0);
	for (int k = 0; k < n; k++) {
		if (fw[k] <= 0.0) {
			continue;
		}
		double run = POOL_RUN_M + POOL_RUN_PER_DROP * drop[k];
		double deep = std::clamp(PLUNGE_PER_DROP * drop[k], PLUNGE_MIN_M, PLUNGE_MAX_M);
		for (int j = k; j < n && l.s[j] - l.s[k] <= 2.0 * run; j++) {
			// The hump peaks `run` past the point and is zero at the point and 2 * run past it.
			double w = fw[k] * hump((l.s[j] - l.s[k] - run) / run);
			if (w > pool[j]) {
				pool[j] = w;
				plunge[j] = deep * w;
			}
		}
	}
	r.level.assign(n, 0.0f);
	r.chute.assign(n, 0.0f);
	r.fw.assign(n, 0.0f);
	r.phw.assign(n, 0.0f);
	r.pdepth.assign(n, 0.0f);
	r.pool.assign(n, 0.0f);
	for (int k = 0; k < n; k++) {
		double p = pool[k] * (1.0 - fw[k]);
		r.level[k] = float(lv[k]);
		r.chute[k] = float(lv[k]);
		r.fw[k] = float(fw[k]);
		r.pool[k] = float(p);
		r.phw[k] = float(r.hw * (1.0 + POOL_WIDEN * p));
		r.pdepth[k] = float(r.depth + plunge[k] * (1.0 - fw[k]));
	}
}

} // namespace terra
