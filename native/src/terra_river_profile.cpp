// Spike river-profile (2026-12-08; docs/research/2026-12-08-smooth-terraform/approaches.md A1): a
// drawn river as a CONTINUOUS function of its stroke. Today's drawn-river derive is a chain of yes/no
// decisions (reaches, lips, fall records, holds) remade every held send, so a small pen move can flip
// one and the world pops (river_discontinuities.md). Here nothing is decided:
//
// - The line is the pen's points smoothed by a short symmetric window along their arc (no split
//   points, no stations), so a new pen point moves only the last PROFILE_SMOOTH_M of line.
// - The water level W(s) is the running minimum of the ground under the line (less the freeboard),
//   monotone and never over the ground (card river-lip: no longer averaged downstream, which started
//   the level down a metre before a brink). No lattice, no reaches.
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
// On by default (card river-ship, owner board 223: the continuous river is the game's model). The
// environment variable TT_RIVER_PROFILE=0 turns it off from the start, an escape hatch for A/B films
// against the 190-line reach model; any other value leaves it on.
bool profile_env() {
	const char *v = std::getenv("TT_RIVER_PROFILE");
	return v == nullptr || std::atoi(v) != 0;
}
std::atomic<bool> g_profile{ profile_env() };

// The line's smoothing half window along the pen's arc.
constexpr double PROFILE_SMOOTH_M = 1.5;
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
// Spike river-sketch: the pool's centre this far past the middle of the soft lip's run.
constexpr double POOL_FOOT_M = 0.6;
// The sharpen weight reads fall weights within SHARPEN_NEAR_M at full, easing out by SHARPEN_FAR_M.
constexpr double SHARPEN_NEAR_M = 1.0;
constexpr double SHARPEN_FAR_M = 2.0;
// A run of fall weight makes a record only when its level drops at least this much.
constexpr double FALL_REC_MIN_M = 0.05;
// A run's lip is where the running minimum has fallen this share of the run's drop.
constexpr double LIP_SHARE = 0.1;
// Card river-gap: the round end past the tip is held (an ordinary river end) while the closed ground
// out to a half width past the tip lies at most TIP_HELD0_M under the tip's level, not at all from
// TIP_HELD1_M (a ledge, or a downhill tip, keeps the past-the-tip rules: no green mound ahead of the pen).
constexpr double TIP_HELD0_M = 0.03;
constexpr double TIP_HELD1_M = 0.15;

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

// Card river-sketch6: the held tail. Before a fall forms, the level near the tip followed the ground
// down a ledge's rounded rim (m, the running minimum, falls with it while the drop is still under
// FALL_W0_M, so no fall weight sharpens it): the channel's round end sank up to 0.3 m under the pool
// and its banks were cut to that lower level, a brown U notch in the rim for as long as the pen
// hesitated at the brink. Here a point within TAIL_FULL_M of the tip keeps the level TAIL_BACK_M
// upstream of it, easing out by TAIL_FAR_M, while the lift is small (under TAIL_LIFT0_M, none by
// TAIL_LIFT1_M: the ground under a long face is never overflown) and no fall forms near the tail
// (none by a tail fall weight of TAIL_FW1). Every factor is a smoothstep of continuous inputs, so the
// water ends level at the brink and lets go continuously as the fall's drape takes over.
constexpr double TAIL_BACK_M = 1.5;
constexpr double TAIL_FULL_M = 1.0;
constexpr double TAIL_FAR_M = 2.5;
constexpr double TAIL_LIFT0_M = 0.3;
constexpr double TAIL_LIFT1_M = 0.6;
constexpr double TAIL_FW1 = 0.3;

void tail_hold(const Line &l, const std::vector<double> &fw, std::vector<double> &L) {
	const int n = l.n();
	if (n < 2) {
		return;
	}
	const double tip = l.s[n - 1];
	double fw_tail = 0.0;
	for (int k = n - 1; k >= 0 && tip - l.s[k] < TAIL_FAR_M + FALL_HALF_M; k--) {
		fw_tail = std::max(fw_tail, fw[k]);
	}
	const double free = 1.0 - smoothstep(0.0, TAIL_FW1, fw_tail);
	if (free <= 0.0) {
		return;
	}
	const std::vector<double> L0(L);
	for (int k = n - 1; k > 0 && tip - l.s[k] < TAIL_FAR_M; k--) {
		const double lift = at_arc(L0, l.s, l.s[k] - TAIL_BACK_M) - L0[k];
		if (lift <= 0.0) {
			continue;
		}
		const double w = free * (1.0 - smoothstep(TAIL_FULL_M, TAIL_FAR_M, tip - l.s[k])) *
				(1.0 - smoothstep(TAIL_LIFT0_M, TAIL_LIFT1_M, lift));
		L[k] = L0[k] + lift * w;
	}
	for (int k = 1; k < n; k++) {
		L[k] = std::min(L[k], L[k - 1]);
	}
}

// Card river-phantom: the closing's second look-ahead, along the ground's own downhill at the tip.
// The read along the tip's heading alone flipped with the pen's last segment: on perp the pen walked
// along a ledge's brink into the 2 m gap between two ridges at 16 deg to it, the heading ray ran 5.7 m
// down the gap's floor before it met the far ridge (past GAP_M), so for one send the gap read as a
// ledge (a fall 1.34 -> 0.33 and a white curtain over the pool), then filled again as the pen climbed
// out. The downhill is where the water would leave the tip, so a far rim across it within GAP_M is the
// gap's other side whatever the pen's heading. It is weighted by the tip's slope (DOWNHILL_W0/W1, in
// fall_facing's summed-drop units: none on flat ground, where the downhill is noise) and its reads only
// ever raise the heading's, so the closing is continuous in the stroke and in the ground.
constexpr double DOWNHILL_W0 = 0.3;
constexpr double DOWNHILL_W1 = 0.6;

// The ground's downhill (unit XZ) round (cx, cz), summed over fall_facing's world-fixed disc lattice
// with its soft rim; returns the summed drop (0 and the input unchanged where it is flat).
double downhill_at(const Grid &g, const float *H0, double cx, double cz, double &dx, double &dz) {
	constexpr double DISC_M = 1.5, DIFF_M = 0.5, GRID_M = 0.5;
	const int span = int(std::ceil(DISC_M / GRID_M));
	const double ox = std::floor(cx / GRID_M + 0.5) * GRID_M;
	const double oz = std::floor(cz / GRID_M + 0.5) * GRID_M;
	double gx = 0.0, gz = 0.0;
	for (int i = -span; i <= span; i++) {
		for (int j = -span; j <= span; j++) {
			const double px = ox + i * GRID_M, pz = oz + j * GRID_M;
			const double r = std::sqrt((px - cx) * (px - cx) + (pz - cz) * (pz - cz));
			if (r > DISC_M) {
				continue;
			}
			const double w = std::clamp((DISC_M - r) / GRID_M, 0.0, 1.0);
			const double h = DIFF_M * 0.5;
			gx += w * (double(g.bilinear(H0, px + h, pz)) - double(g.bilinear(H0, px - h, pz)));
			gz += w * (double(g.bilinear(H0, px, pz + h)) - double(g.bilinear(H0, px, pz - h)));
		}
	}
	const double len = std::sqrt(gx * gx + gz * gz);
	if (len < 1e-6) {
		return 0.0;
	}
	dx = -gx / len;
	dz = -gz / len;
	return len;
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

// Spike river-sketch2: the face shaping (profile_shape). A face's brink is where the line's ground has
// fallen BRINK_DROP_M below the top of its first steep segment (interpolated, so it slides).
constexpr double BRINK_DROP_M = 0.1;
// The pen has crossed the brink by the ground the drawn line has fallen past it within GATE_READ_M:
// weight 0 at GATE0_M, 1 at GATE1_M (on a 45 degree face, a third of a metre past the brink).
constexpr double GATE_READ_M = 1.0;
constexpr double GATE0_M = 0.02;
constexpr double GATE1_M = 0.15;
// ... and by how far the drawn line runs past the brink: weight 0 at the brink, 1 POUR_M past it.
// Card river-front: 0.4 (was 1.0, lip to full curtain 1.1 s on the c and perp films).
constexpr double POUR_M = 0.4;
// Spike river-sketch3: ... or by how far the tip's ground has come down the face, as a share of the ledge
// (card river-front: 0.3, was 0.5).
constexpr double POUR_DROP_SHARE = 0.3;
// The approach eases onto the straight run over this much arc above the brink; past the run's end the
// line eases back to the stroke over SHAPE_REJOIN_M.
constexpr double SHAPE_APPROACH_M = 1.0;
constexpr double SHAPE_REJOIN_M = 1.5;
// Card river-front: the approach is on the face's run once the pen is this far past the brink.
constexpr double SHAPE_TURN_M = 0.4;

// Card river-snap (owner, board 217): the simplified fall. A river whose pen comes within SNAP_AHEAD of
// a ledge it is heading for IS a fall from that send on, and the fall is a template the stroke does not
// move afterwards: its brink B is where the heading meets the ledge's edge, its run goes straight down
// the cliff's own downhill F (fall_facing) whatever angle the stroke crossed at, its foot is the
// cliff's base below B. The line is rebuilt from the pen's points: the upper river (smoothed, only the
// part no later pen point can move), a curve onto B square to the edge, the run down the face to the
// pool, and then the lower river from the first pen point down on the lower ground. Pen points between
// the decision and the lower ground (hesitating at the brink, walking along it, down the face) shape
// nothing. Every input is the stroke's own prefix and the ground, so a peer derives the same fall; the
// reveal over time is the painter's (PainterFallLanding).
// Card river-snap2: a bit mask of SNAP_* (terra_stages.h); a number adds its rules (TT_RIVER_SNAP=63
// every rule); any other value is 1. Card river-snap3: TT_RIVER_SNAP=1 alone is the recommended set
// SNAP_DEFAULT; SNAP_BARE (64) asks for the snapped fall with no rule, for A/B. Card river-ship: unset
// is SNAP_DEFAULT too (the game's model), and TT_RIVER_SNAP=0 turns the snapped fall off for A/B.
int snap_env() {
	const char *v = std::getenv("TT_RIVER_SNAP");
	if (v == nullptr) {
		return SNAP_DEFAULT;
	}
	const int f = std::max(std::atoi(v), 0);
	if (f == 0) {
		return 0;
	}
	if (f == SNAP_ON) {
		return SNAP_DEFAULT;
	}
	return (f & ~SNAP_BARE) | SNAP_ON;
}
std::atomic<int> g_snap{ snap_env() };

void set_river_snap(int flags) {
	g_snap.store(flags != 0 ? (flags | SNAP_ON) : 0);
}

int river_snap_flags() {
	return g_snap.load();
}

// Rule SNAP_EDGE: the brink moves along the edge line at most this far from where the heading met it,
// and the crossing's projection onto the edge marches at most this far across it.
constexpr double SNAP_EDGE_SLIDE_M = 4.0;
constexpr double SNAP_EDGE_MARCH_M = 3.0;
// Rule SNAP_POOL: a later decision whose brink is within this of an earlier snapped brink is the same
// ledge crossed again, not a new fall.
constexpr double SNAP_REUSE_M = 3.0;
// Rule SNAP_EXIT: the lower river leaves the pool straight along F for this many half widths (at
// least SNAP_EXIT_MIN_M) before it turns to the pen.
constexpr double SNAP_EXIT_HW = 2.0;
constexpr double SNAP_EXIT_MIN_M = 1.5;
// Rule SNAP_FREEZE: a face (or fall record) within this of a snapped brink is that snapped fall.
constexpr double SNAP_NEAR_M = 1.5;
// The look-ahead: twice the half width, clamped.
constexpr double SNAP_AHEAD_MIN_M = 1.5;
constexpr double SNAP_AHEAD_MAX_M = 2.5;
// The heading at a pen point: the chord over this much arc back.
constexpr double SNAP_HEAD_M = 1.0;
// A ledge is a fall when its ledge weight times its no-gap weight reaches this.
constexpr double SNAP_DECIDE = 0.5;
// A pen point within this of the foot's ground stands on the lower river.
constexpr double SNAP_LOWER_M = 0.35;
// The lower river starts this many half widths from the run's end (the pool).
constexpr double SNAP_POOL_HW = 1.5;

struct SnapFall {
	int k = -1; // the deciding pen point (index of the resampled pen points)
	double bx = 0, bz = 0, fx = 0, fz = 0, flat = 0, foot = 0, top = 0;
};

// The ledge below brink (bx, bz) met along unit heading (hx, hz): F, its foot and its run, into `out`
// (all but k). Whether it is a fall (its ledge weight times its no-gap weight reaches SNAP_DECIDE).
bool snap_ledge(double bx, double bz, double hx, double hz, double hw, const Grid &g, const float *H0,
		std::vector<double> &rx, std::vector<double> &rz, SnapFall &out) {
	constexpr double eps = 1e-9;
	auto ground = [&](double x, double z) { return double(g.bilinear(H0, x, z)); };
	double fx, fz;
	fall_facing(g, H0, bx, bz, hw, hx, hz, fx, fz);
	const int foot_steps = int(std::ceil(FACE_FOOT_M / RIVER_DS - eps));
	const int max_steps = int(std::ceil(2.0 * FACE_MAX_M / RIVER_DS - eps));
	const int gap_steps = int(std::ceil(GAP_M / RIVER_DS - eps));
	auto ray = [&](int s) {
		const double x = bx + fx * RIVER_DS * s, z = bz + fz * RIVER_DS * s;
		rx.push_back(x);
		rz.push_back(z);
		return ground(x, z);
	};
	int m = 1;
	while (m < max_steps && ray(m) - ray(m + foot_steps) >= FACE_MIN_DROP_M - eps) {
		m++;
	}
	const double gtop = ground(bx, bz) + BRINK_DROP_M;
	const double foot = ray(m);
	const double ledge = gtop - foot;
	// A ledge whose ground climbs back within GAP_M past its foot is a gap the closing fills.
	double rise = -1e30;
	for (int s = m; s <= m + gap_steps; s++) {
		rise = std::max(rise, ray(s));
	}	const double lw = smoothstep(FALL_W0_M, FALL_W1_M, ledge);
	const double gw = 1.0 - smoothstep(gtop - 0.6 * ledge, gtop - 0.4 * ledge, rise);
	if (lw * gw < SNAP_DECIDE) {
		return false;
	}
	double run = 0.0;
	fall_level(0.0, gtop, foot, 0.5, &run);
	out.bx = bx;
	out.bz = bz;
	out.fx = fx;
	out.fz = fz;
	out.flat = std::max(m * RIVER_DS, run + hw);
	out.foot = foot;
	out.top = gtop;
	return true;
}

// Rule SNAP_EDGE: the brink moved along the ledge's edge line to the point nearest pen point (px, pz):
// from it straight across the edge (along f's F) to where the ground stands at f's brink level. Keeps
// f when the march finds no edge, the point is past SNAP_EDGE_SLIDE_M, or the ledge there is no fall.
void snap_edge(SnapFall &f, double px, double pz, double hw, const Grid &g, const float *H0, std::vector<double> &rx,
		std::vector<double> &rz) {
	auto ground = [&](double x, double z) { return double(g.bilinear(H0, x, z)); };
	const double level = f.top - BRINK_DROP_M;
	const double sgn = ground(px, pz) > level ? 1.0 : -1.0;
	const double step = RIVER_DS * 0.25;
	const int steps = int(std::ceil(SNAP_EDGE_MARCH_M / step));
	double x0 = px, z0 = pz, g0 = ground(px, pz);
	for (int i = 1; i <= steps; i++) {
		const double x1 = px + f.fx * sgn * step * i, z1 = pz + f.fz * sgn * step * i;
		const double g1 = ground(x1, z1);
		rx.push_back(x1);
		rz.push_back(z1);
		if ((g0 - level) * (g1 - level) <= 0.0) {
			const double t = std::abs(g0 - g1) > 1e-9 ? std::clamp((g0 - level) / (g0 - g1), 0.0, 1.0) : 0.0;
			const double bx = x0 + (x1 - x0) * t, bz = z0 + (z1 - z0) * t;
			if (std::hypot(bx - f.bx, bz - f.bz) > SNAP_EDGE_SLIDE_M) {
				return;
			}
			SnapFall e;
			if (snap_ledge(bx, bz, f.fx, f.fz, hw, g, H0, rx, rz, e)) {
				e.k = f.k;
				f = e;
			}
			return;
		}
		x0 = x1;
		z0 = z1;
		g0 = g1;
	}
}

// The fall decided from pen point k (resampled pen points `a`), if any.
bool snap_at(const Line &a, int k, double hw, const Grid &g, const float *H0, std::vector<double> &rx,
		std::vector<double> &rz, SnapFall &out) {
	constexpr double eps = 1e-9;
	auto ground = [&](double x, double z) { return double(g.bilinear(H0, x, z)); };
	int j = k;
	while (j > 0 && a.s[k] - a.s[j] < SNAP_HEAD_M - eps) {
		j--;
	}
	if (j == k) {
		return false;
	}
	double hx = a.x[k] - a.x[j], hz = a.z[k] - a.z[j];
	const double hl = std::sqrt(hx * hx + hz * hz);
	if (hl < eps) {
		return false;
	}
	hx /= hl;
	hz /= hl;
	const double ahead = std::clamp(2.0 * hw, SNAP_AHEAD_MIN_M, SNAP_AHEAD_MAX_M);
	const int steps = int(std::ceil(ahead / RIVER_DS - eps));
	auto at = [&](int i, double &x, double &z) {
		x = a.x[k] + hx * RIVER_DS * i;
		z = a.z[k] + hz * RIVER_DS * i;
		rx.push_back(x);
		rz.push_back(z);
		return ground(x, z);
	};
	// The face's top along the heading: the first steep segment within the look-ahead.
	double x0, z0, x1, z1;
	double g0 = at(0, x0, z0);
	int i = 0;
	double g1 = at(1, x1, z1);
	while (i < steps && g0 - g1 < FACE_SLOPE * RIVER_DS - eps) {
		i++;
		g0 = g1;
		g1 = at(i + 1, x1, z1);
	}
	if (i >= steps) {
		return false;
	}
	// The brink: where the ground along the heading stands BRINK_DROP_M under the face's top.
	const double top = g0;
	int b = i + 1;
	double gp = g0, gb = g1;
	double xb, zb;
	at(b, xb, zb);
	while (gb > top - BRINK_DROP_M && b < i + 1 + steps) {
		gp = gb;
		b++;
		gb = at(b, xb, zb);
	}
	const double t = gp - gb > eps ? std::clamp((gp - (top - BRINK_DROP_M)) / (gp - gb), 0.0, 1.0) : 1.0;
	const double bx = a.x[k] + hx * RIVER_DS * (b - 1 + t);
	const double bz = a.z[k] + hz * RIVER_DS * (b - 1 + t);
	if (!snap_ledge(bx, bz, hx, hz, hw, g, H0, rx, rz, out)) {
		return false;
	}
	out.k = k;
	return true;
}

// Appends a cubic from (px, pz) leaving along unit (tx, tz) to (qx, qz) arriving along unit (ux, uz),
// excluding its first point.
void snap_curve(std::vector<float> &pts, double px, double pz, double tx, double tz, double qx, double qz,
		double ux, double uz) {
	const double d = std::sqrt((qx - px) * (qx - px) + (qz - pz) * (qz - pz));
	const double c = d / 3.0;
	const double ax = px + tx * c, az = pz + tz * c, bx = qx - ux * c, bz = qz - uz * c;
	const int steps = std::max(2, int(std::ceil(d / RIVER_DS)));
	for (int i = 1; i <= steps; i++) {
		const double t = double(i) / steps, u = 1.0 - t;
		pts.push_back(float(u * u * u * px + 3 * u * u * t * ax + 3 * u * t * t * bx + t * t * t * qx));
		pts.push_back(float(u * u * u * pz + 3 * u * u * t * az + 3 * u * t * t * bz + t * t * t * qz));
	}
}

// Rebuilds r.l from the pen's points around every snapped fall (see g_snap). Returns whether any fell.
bool snap_line(River &r, const Grid &g, const float *H0) {
	const int count = int(r.raw.size() / 2);
	const int flags = g_snap.load();
	r.snaps.clear();
	if (count < 2) {
		return false;
	}
	constexpr double eps = 1e-9;
	auto ground = [&](double x, double z) { return double(g.bilinear(H0, x, z)); };
	const Line a = resample(r.raw.data(), count, RIVER_DS);
	const std::vector<float> fit = profile_condition(r.raw.data(), count);
	const int n = a.n();
	if (int(fit.size()) != 2 * n) {
		return false;
	}
	// The arc of the pen's last point but one along the resampled line.
	double settled = 0.0;
	for (int i = 1; i < count - 1; i++) {
		const double dx = r.raw[2 * i] - r.raw[2 * i - 2], dz = r.raw[2 * i + 1] - r.raw[2 * i - 1];
		settled += std::sqrt(dx * dx + dz * dz);
	}
	std::vector<float> pts;
	int start = 0;
	bool any = false;
	// The tangent of the smoothed line at point j (unit), forward.
	auto tangent = [&](int j, double &tx, double &tz) {
		const int j0 = std::max(j - 1, 0), j1 = std::min(j + 1, n - 1);
		tx = fit[2 * j1] - fit[2 * j0];
		tz = fit[2 * j1 + 1] - fit[2 * j0 + 1];
		const double tl = std::sqrt(tx * tx + tz * tz);
		tx = tl > eps ? tx / tl : 1.0;
		tz = tl > eps ? tz / tl : 0.0;
	};
	while (start < n) {
		SnapFall f;
		// Only points on the pen's settled segments: the last segment ends at the live pen and moves
		// with it (a fall decided on it slid 4 cm a send and came and went on wig).
		for (int k = start + 1; k < n - 1 && a.s[k] <= settled + eps; k++) {
			if (!snap_at(a, k, r.hw, g, H0, r.rx, r.rz, f)) {
				continue;
			}
			// Rule SNAP_POOL: the same ledge crossed again (its brink near an earlier one) is no new fall.
			bool again = false;
			for (const SnapRec &o : r.snaps) {
				again = again || ((flags & SNAP_POOL) && std::hypot(f.bx - o.bx, f.bz - o.bz) < SNAP_REUSE_M);
			}
			if (!again) {
				break;
			}
			f = SnapFall();
		}
		if (f.k >= 0 && (flags & SNAP_EDGE)) {
			// Rule SNAP_EDGE: the brink is the edge point nearest the deciding pen point, pinned there.
			// Card river-snap3: river-snap2 followed the pen's last settled point until it crossed, so
			// the brink slid along the edge while the pen walked the brink (0.33 m on perp); the
			// deciding point never moves once settled, so neither does the brink.
			snap_edge(f, a.x[f.k], a.z[f.k], r.hw, g, H0, r.rx, r.rz);
		}
		if (f.k < 0) {
			for (int j = start; j < n; j++) {
				pts.push_back(fit[2 * j]);
				pts.push_back(fit[2 * j + 1]);
			}
			break;
		}
		any = true;
		r.snaps.push_back({ f.bx, f.bz, f.fx, f.fz, f.top, f.foot, f.flat, f.k });
		// The upper river: the smoothed points no later pen point moves (PROFILE_SMOOTH_M back).
		int ju = start;
		while (ju + 1 < f.k && a.s[f.k] - a.s[ju + 1] >= PROFILE_SMOOTH_M - eps) {
			ju++;
		}
		for (int j = start; j <= ju; j++) {
			pts.push_back(fit[2 * j]);
			pts.push_back(fit[2 * j + 1]);
		}
		double tx, tz;
		tangent(ju, tx, tz);
		snap_curve(pts, fit[2 * ju], fit[2 * ju + 1], tx, tz, f.bx, f.bz, f.fx, f.fz);
		// The run down the face to the pool.
		for (double s = RIVER_DS; s < f.flat + eps; s += RIVER_DS) {
			pts.push_back(float(f.bx + f.fx * s));
			pts.push_back(float(f.bz + f.fz * s));
		}
		double ex = f.bx + f.fx * f.flat, ez = f.bz + f.fz * f.flat;
		double clear = SNAP_POOL_HW * r.hw;
		if (flags & SNAP_EXIT) {
			// Rule SNAP_EXIT: a fixed straight exit along F before the lower river follows the pen.
			const double exit = std::max(SNAP_EXIT_HW * r.hw, SNAP_EXIT_MIN_M);
			for (double s = RIVER_DS; s < exit + eps; s += RIVER_DS) {
				pts.push_back(float(ex + f.fx * s));
				pts.push_back(float(ez + f.fz * s));
			}
			ex += f.fx * exit;
			ez += f.fz * exit;
			clear = r.hw;
		}
		// The lower river: from the first pen point on the lower ground that stands clear of the pool
		// out from the cliff (along F). Round 1 took the first one clear of the pool in any direction:
		// on c the pen came down beside the fall, so the lower river ran back along the cliff's toe and
		// its bank cut a dark gash into the face beside the curtain, with a wide pool along the base.
		// Rule SNAP_FREEZE: only a point whose smoothed place and tangent no later pen point moves.
		int j1 = -1;
		bool low = false;
		for (int j = f.k + 1; j < n; j++) {
			if ((flags & SNAP_FREEZE) && (j + 1 >= n || a.s[j + 1] + PROFILE_SMOOTH_M > settled + eps)) {
				break;
			}
			low = low || ground(a.x[j], a.z[j]) <= f.foot + SNAP_LOWER_M;
			const double dx = fit[2 * j] - ex, dz = fit[2 * j + 1] - ez;
			if (low && dx * f.fx + dz * f.fz >= clear) {
				j1 = j;
				break;
			}
		}
		if (j1 < 0) {
			break;
		}
		double ux, uz;
		tangent(j1, ux, uz);
		snap_curve(pts, ex, ez, f.fx, f.fz, fit[2 * j1], fit[2 * j1 + 1], ux, uz);
		start = j1 + 1;
	}
	if (!any) {
		return false;
	}
	r.l = resample(pts.data(), int(pts.size() / 2), RIVER_DS);
	// The rebuilt line leaves the drawn one (the run, the pool, the lower river's join): its samples
	// and reads grow the river's rects, so a derive that marks the river marks all of it.
	r.rx.insert(r.rx.end(), r.l.x.begin(), r.l.x.end());
	r.rz.insert(r.rz.end(), r.l.z.begin(), r.l.z.end());
	double x0, z0, x1, z1;
	r.l.bounds(x0, z0, x1, z1);
	const double rr = r.hw * (1.0 + POOL_WIDEN) + BANK_REACH;
	const Rect ra = g.rect_world(x0 - rr, z0 - rr, x1 + rr, z1 + rr);
	r.rect = r.rect.unite(ra);
	const double lead = GAP_M * 0.5;
	r.sample_rect = r.sample_rect.unite(g.rect_world(x0 - lead, z0 - lead, x1 + lead, z1 + lead));
	return true;
}

void profile_shape(River &r, const Grid &g, const float *H0) {
	r.snaps.clear();
	if (g_snap.load()) {
		snap_line(r, g, H0);
	}
	const Line &l = r.l;
	const int n = l.n();
	if (n < 3) {
		return;
	}
	constexpr double eps = 1e-9;
	auto ground = [&](double x, double z) { return double(g.bilinear(H0, x, z)); };
	std::vector<double> G(n);
	for (int k = 0; k < n; k++) {
		G[k] = ground(l.x[k], l.z[k]);
	}
	const int foot_steps = int(std::ceil(FACE_FOOT_M / RIVER_DS - eps));
	const int max_steps = int(std::ceil(2.0 * FACE_MAX_M / RIVER_DS - eps));
	const int gap_steps = int(std::ceil(GAP_M / RIVER_DS - eps));
	struct Face {
		double sb, bx, bz, fx, fz, run, w, shape, turn;
	};
	std::vector<Face> faces;
	std::vector<double> reads_x, reads_z;
	int k = 0;
	while (k < n - 1) {
		if (G[k] - G[k + 1] < FACE_SLOPE * (l.s[k + 1] - l.s[k]) - eps) {
			k++;
			continue;
		}
		const int p = k;
		// The drawn face's foot: the first point whose next segment is no longer steep.
		int q = p + 1;
		while (q < n - 1 && G[q] - G[q + 1] >= FACE_SLOPE * (l.s[q + 1] - l.s[q]) - eps) {
			q++;
		}
		// The brink, interpolated: where the line's ground first stands BRINK_DROP_M under G[p].
		const double top = G[p];
		int b = p + 1;
		while (b < n - 1 && G[b] > top - BRINK_DROP_M) {
			b++;
		}
		const double gb0 = G[b - 1], gb1 = G[b];
		const double t = gb0 - gb1 > eps ? std::clamp((gb0 - (top - BRINK_DROP_M)) / (gb0 - gb1), 0.0, 1.0) : 1.0;
		const double sb = l.s[b - 1] + (l.s[b] - l.s[b - 1]) * t;
		const double bx = l.x[b - 1] + (l.x[b] - l.x[b - 1]) * t;
		const double bz = l.z[b - 1] + (l.z[b] - l.z[b - 1]) * t;
		// The approach heading: the chord over FALL_FACING_M up to the brink (the segment's own at the
		// source).
		int a = b - 1;
		while (a > 0 && sb - l.s[a] < FALL_FACING_M - eps) {
			a--;
		}
		double lx = a < b - 1 || sb - l.s[a] > eps ? bx - l.x[a] : l.x[b] - l.x[b - 1];
		double lz = a < b - 1 || sb - l.s[a] > eps ? bz - l.z[a] : l.z[b] - l.z[b - 1];
		const double ll = std::sqrt(lx * lx + lz * lz);
		if (ll < eps) {
			k = q;
			continue;
		}
		double fx, fz;
		fall_facing(g, H0, bx, bz, r.hw, lx / ll, lz / ll, fx, fz);
		auto ray = [&](int i) { return ground(bx + fx * RIVER_DS * i, bz + fz * RIVER_DS * i); };
		int m = 1;
		while (m < max_steps && ray(m) - ray(m + foot_steps) >= FACE_MIN_DROP_M - eps) {
			m++;
		}
		const double gtop = ground(bx, bz) + BRINK_DROP_M;
		const double ledge = gtop - ray(m);
		// A ledge whose ground climbs back within GAP_M past its foot (along the run or the stroke) is a
		// gap the solve's closing fills, not a fall.
		double rise = -1e30;
		for (int i = m; i <= m + gap_steps; i++) {
			rise = std::max(rise, ray(i));
			reads_x.push_back(bx + fx * RIVER_DS * i);
			reads_z.push_back(bz + fz * RIVER_DS * i);
		}
		for (int j = q + 1; j < n && l.s[j] - l.s[q] <= GAP_M + eps; j++) {
			rise = std::max(rise, G[j]);
		}		const double lw = smoothstep(FALL_W0_M, FALL_W1_M, ledge);
		const double gw = 1.0 - smoothstep(gtop - 0.6 * ledge, gtop - 0.4 * ledge, rise);
		double low = G[b - 1];
		for (int j = b; j < n && l.s[j] - sb <= GATE_READ_M + eps; j++) {
			low = std::min(low, G[j]);
		}
		// The pour: the pen over the brink (its drawn ground falling past it) and how far past, so the
		// fall pours out ahead of the pen over its first POUR_M rather than landing in one pen point.
		// Spike river-sketch3: or by how far the pen has come down the face (the tip's ground under the
		// brink, whole at POUR_DROP_SHARE of the ledge): seen from below a fall the pointer picks the
		// face itself and walks down it while its arc past the brink barely grows (front film: the pen
		// held about 0.5 s on the face with the weight at 0).
		const double tip_drop = gtop - BRINK_DROP_M - G[n - 1];
		const double pour = std::max(smoothstep(0.0, POUR_M, l.s[n - 1] - sb),
				l.s[n - 1] > sb ? smoothstep(0.0, POUR_DROP_SHARE * std::max(ledge, 0.1), tip_drop) : 0.0);
		double gate = smoothstep(GATE0_M, GATE1_M, gtop - BRINK_DROP_M - low) * pour;
		// Rule SNAP_FREEZE: a snapped fall's face is whole from its decision on (no pen gate, which moved
		// with the pen's tip down the run while held).
		if (g_snap.load() & SNAP_FREEZE) {
			for (const SnapRec &sr : r.snaps) {
				gate = std::hypot(bx - sr.bx, bz - sr.bz) < SNAP_NEAR_M ? 1.0 : gate;
			}
		}
		const double w = lw * gw * gate;
		// Card river-front: the line past the brink runs down the face by the ledge's own weight (lw gw,
		// none of the pen's crossing in it), so the curtain faces down the ledge from the first frame it
		// shows instead of turning from the pen's heading as the pour grows (18 deg on the fall-facing walk).
		const double shape = lw * gw;
		double run = 0.0;
		fall_level(0.0, gtop, ray(m), r.depth, &run);
		const double flat = std::max(m * RIVER_DS, run + r.hw);
		if (shape > 0.0) {
			// The approach turns onto the run within SHAPE_TURN_M of pen past the brink, before the pour's
			// weight shows anything, so the curtain's top does not swing with it.
			const double turn = std::max(w, shape * smoothstep(0.0, SHAPE_TURN_M, l.s[n - 1] - sb));
			faces.push_back({ sb, bx, bz, fx, fz, flat, w, shape, turn });
			for (int i = 1; i <= m; i++) {
				reads_x.push_back(bx + fx * RIVER_DS * i);
				reads_z.push_back(bz + fz * RIVER_DS * i);
			}
		}
		int next = q;
		while (w > 0.0 && next < n - 1 && l.s[next] < sb + flat) {
			next++;
		}
		k = std::max(next, p + 1);
	}
	r.rx.insert(r.rx.end(), reads_x.begin(), reads_x.end());
	r.rz.insert(r.rz.end(), reads_z.begin(), reads_z.end());
	if (faces.empty()) {
		return;
	}
	// Blend each point toward its face's straight run (B + F (s - sb)) by the face's weight, eased in
	// over the approach and out past the run; then carry the tip on down an unfinished run.
	std::vector<float> pts;
	pts.reserve(size_t(n) * 2 + 64);
	for (int j = 0; j < n; j++) {
		double x = l.x[j], z = l.z[j];
		for (const Face &f : faces) {
			const double s = l.s[j];
			const double tau = smoothstep(f.sb - SHAPE_APPROACH_M, f.sb, s) *
					(1.0 - smoothstep(f.sb + f.run, f.sb + f.run + SHAPE_REJOIN_M, s));
			// Above the brink the approach eases over as the pen gets past it; past the brink the face
			// run holds by the ledge's weight alone.
			const double beta = (s > f.sb ? f.shape : f.turn) * tau;
			if (beta <= 0.0) {
				continue;
			}
			x += (f.bx + f.fx * (s - f.sb) - x) * beta;
			z += (f.bz + f.fz * (s - f.sb) - z) * beta;
		}
		pts.push_back(float(x));
		pts.push_back(float(z));
	}
	const Face &last = faces.back();
	const double tip = l.s[n - 1];
	if (tip < last.sb + last.run) {
		const double ext = last.w * (last.sb + last.run - tip);
		const double ex = pts[pts.size() - 2], ez = pts[pts.size() - 1];
		for (double d = RIVER_DS; d < ext + RIVER_DS - eps; d += RIVER_DS) {
			const double e = std::min(d, ext);
			if (e <= eps) {
				break;
			}
			pts.push_back(float(ex + last.fx * e));
			pts.push_back(float(ez + last.fz * e));
		}
	}
	r.l = resample(pts.data(), int(pts.size() / 2), RIVER_DS);
	r.face_w.assign(size_t(r.l.n()), -1.0f);
	for (int j = 0; j < r.l.n(); j++) {
		for (const Face &f : faces) {
			if (r.l.s[j] >= f.sb - SHARPEN_FAR_M && r.l.s[j] <= f.sb + f.run + SHAPE_REJOIN_M) {
				r.face_w[j] = std::max(r.face_w[j], float(f.w));
			}
		}
	}
	r.rx.insert(r.rx.end(), r.l.x.begin(), r.l.x.end());
	r.rz.insert(r.rz.end(), r.l.z.begin(), r.l.z.end());
	double x0, z0, x1, z1;
	r.l.bounds(x0, z0, x1, z1);
	const double rr = r.hw + BANK_REACH;
	const Rect ra = g.rect_world(x0 - rr, z0 - rr, x1 + rr, z1 + rr);
	r.rect = { std::min(r.rect.x0, ra.x0), std::min(r.rect.y0, ra.y0), std::max(r.rect.x1, ra.x1),
		std::max(r.rect.y1, ra.y1) };
	const double lead = GAP_M * 0.5;
	const Rect rb = g.rect_world(x0 - lead, z0 - lead, x1 + lead, z1 + lead);
	r.sample_rect = { std::min(r.sample_rect.x0, rb.x0), std::min(r.sample_rect.y0, rb.y0),
		std::max(r.sample_rect.x1, rb.x1), std::max(r.sample_rect.y1, rb.y1) };
}

void solve_river_profile(River &r, const Grid &g, const float *H0, double recv_level) {
	const Line &l = r.l;
	const int n = l.n();
	const int snap = r.snaps.empty() ? 0 : g_snap.load();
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
	// Card river-sketch4: the closing reads the GROUND AHEAD of the tip (GAP_M along the tip's heading)
	// rather than stopping at the pen. Cut off at the tip, the closing's windows saw only ground behind
	// it, so a pen just over a ledge closed the drop up to the ledge's top: for the first half GAP_M past
	// the brink the fill raised a green causeway out over the face with the upper pool on it, then
	// dropped it in one frame. The ground ahead tells a dip (its far rim is there, so it fills as before,
	// ahead of the pen) from a ledge (no rim: nothing fills, the water runs over the brink).
	std::vector<double> sx(l.s.begin(), l.s.end()), raw(n);
	for (int k = 0; k < n; k++) {
		raw[k] = g.bilinear(H0, l.x[k], l.z[k]) - RIVER_FREEBOARD;
	}
	if (n >= 2) {
		double hx = l.x[n - 1] - l.x[n - 2], hz = l.z[n - 1] - l.z[n - 2];
		const double hl = std::sqrt(hx * hx + hz * hz);
		if (hl > 1e-9) {
			hx /= hl;
			hz /= hl;
			const double tx = l.x[n - 1], tz = l.z[n - 1];
			// Card river-phantom: the downhill read (downhill_at) raises the heading's by the tip's slope.
			double ux = hx, uz = hz;
			const double uw = smoothstep(DOWNHILL_W0, DOWNHILL_W1, downhill_at(g, H0, tx, tz, ux, uz));
			for (double d = RIVER_DS; d <= GAP_M + 1e-9; d += RIVER_DS) {
				sx.push_back(l.s[n - 1] + d);
				const double ga = g.bilinear(H0, tx + hx * d, tz + hz * d);
				double gd = ga;
				if (uw > 0.0) {
					gd = g.bilinear(H0, tx + ux * d, tz + uz * d);
					r.rx.push_back(tx + ux * d);
					r.rz.push_back(tz + uz * d);
				}
				raw.push_back(ga + uw * std::max(0.0, gd - ga) - RIVER_FREEBOARD);
				r.rx.push_back(tx + hx * d);
				r.rz.push_back(tz + hz * d);
			}
		}
	}
	const int ne = int(raw.size());
	std::vector<double> dil(ne), clo(n), m(n);
	const double half = GAP_M * 0.5;
	for (int k = 0; k < ne; k++) {
		double v = raw[k];
		for (int j = k - 1; j >= 0 && sx[k] - sx[j] <= half; j--) {
			v = std::max(v, raw[j]);
		}
		for (int j = k + 1; j < ne && sx[j] - sx[k] <= half; j++) {
			v = std::max(v, raw[j]);
		}
		dil[k] = v;
	}
	for (int k = 0; k < n; k++) {
		double v = dil[k];
		for (int j = k - 1; j >= 0 && sx[k] - sx[j] <= half; j--) {
			v = std::min(v, dil[j]);
		}
		for (int j = k + 1; j < ne && sx[j] - sx[k] <= half; j++) {
			v = std::min(v, dil[j]);
		}
		clo[k] = std::max(v, raw[k]);
		m[k] = k == 0 ? clo[k] : std::min(m[k - 1], clo[k]);
	}
	// Card river-gap: whether the ground past the tip holds the tip's level, read from the same closing
	// over the ahead samples out to the round end's reach (a half width). On scene c the stroke starts on
	// the upper tier's rim and its first sends head down the slope into the 2 m trough between the two
	// tier strips: the closing held the level (the far rim lies within GAP_M), but carve_rect's
	// past-the-tip rule, written for a pen over a ledge's brink, left every sample of the round end
	// whose ground lies under the level dry and unbanked. While the line was shorter than its half width
	// that end covered the trough's slope beside the source, so the source's water stood 1.37 m over
	// the dry slope next to it (an open edge 1.3 m high, drawn as a white curtain into the trough) for
	// about 30 sends. Where the closing bridges what lies ahead the end is a river's ordinary round end;
	// over a ledge (the closed ground falls away) it is today's.
	r.tip_held = 0.0;
	if (n >= 1) {
		double low = m[n - 1];
		for (int k = n; k < ne && sx[k] - sx[n - 1] <= r.hw + 1e-9; k++) {
			double v = dil[k];
			for (int j = k - 1; j >= 0 && sx[k] - sx[j] <= half; j--) {
				v = std::min(v, dil[j]);
			}
			for (int j = k + 1; j < ne && sx[j] - sx[k] <= half; j++) {
				v = std::min(v, dil[j]);
			}
			low = std::min(low, std::max(v, raw[k]));
		}
		r.tip_held = 1.0 - smoothstep(TIP_HELD0_M, TIP_HELD1_M, m[n - 1] - low);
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
	// W: the running minimum itself. Card river-lip: it was m averaged over LEVEL_AHEAD_M (1 m)
	// downstream, which starts down a metre BEFORE the brink; the sharpen weight (a, below) takes that
	// sag out only as the fall's weight grows, so while a fall formed (weight 0.25 to 0.98 over about
	// five sends on c) the level line sank 0.2 to 0.4 m over the flat top up to 0.6 m above the lip,
	// the carve cut the channel's bed under it, and the painted table, which holds the record's top up
	// to the lip, stood the upper water over that pit: the forming box. m holds the top to the brink
	// and follows the face's own ground past it, so the line never anticipates a drop.
	const std::vector<double> &lv = m;
	// The fall weight and the local drop. Spike river-sketch2: the drop of the ground's own running
	// minimum m, not of the averaged level (W starts down a metre early and reached its full drop only
	// with the pen past the foot); profile_shape carries the line down a face the pen is over, so m
	// holds the ledge's drop as the pen crosses the brink.
	std::vector<double> drop(n), fw(n);
	for (int k = 0; k < n; k++) {
		drop[k] = at_arc(m, l.s, l.s[k] - FALL_HALF_M) - at_arc(m, l.s, l.s[k] + FALL_HALF_M);
		fw[k] = smoothstep(FALL_W0_M, FALL_W1_M, drop[k]);
		// A face profile_shape weighed: no more than its weight (the ledge's drop saturates the
		// smoothstep long before the pour is whole).
		if (k < int(r.face_w.size()) && r.face_w[k] >= 0.0f) {
			fw[k] = std::min(fw[k], double(r.face_w[k]));
		}
	}
	// Spike river-sketch: the SHARPENED level. The averaged level W starts down a metre before the
	// ground does (a sloped white ramp at the face, the profile film's look). The level blends from W to
	// a sharp target S (below) by the sharpen weight a (the largest fall weight within SHARPEN_NEAR_M,
	// easing to 0 by SHARPEN_FAR_M), so as a fall forms its drop gathers into one step at the ledge,
	// continuously. Kept monotone; never under W.
	std::vector<double> a(n, 0.0), L(n);
	for (int k = 0; k < n; k++) {
		if (fw[k] <= 0.0) {
			continue;
		}
		for (int j = k; j >= 0 && l.s[k] - l.s[j] < SHARPEN_FAR_M; j--) {
			a[j] = std::max(a[j], fw[k] * (1.0 - smoothstep(SHARPEN_NEAR_M, SHARPEN_FAR_M, l.s[k] - l.s[j])));
		}
		for (int j = k + 1; j < n && l.s[j] - l.s[k] < SHARPEN_FAR_M; j++) {
			a[j] = std::max(a[j], fw[k] * (1.0 - smoothstep(SHARPEN_NEAR_M, SHARPEN_FAR_M, l.s[j] - l.s[k])));
		}
	}
	// The target S: m, but over each run of weighted points a STEP (sketch v2: m itself follows a tier's
	// sloped face, a 45 degree white ramp; 190's level is a step the carve's soft lip then cuts into
	// the ledge): the run's top up to its lip (at the brink, LIP_SHARE), its bottom after it.
	struct Run {
		int k0, k1, b;
		double peak;
	};
	std::vector<Run> runs;
	std::vector<double> S(m);
	for (int k = 0; k < n;) {
		if (fw[k] <= 0.0) {
			k++;
			continue;
		}
		int k0 = k;
		double peak = 0.0;
		while (k < n && fw[k] > 0.0) {
			peak = std::max(peak, fw[k]);
			k++;
		}
		int k1 = k - 1;
		k0 = std::max(k0 - 1, 0);
		k1 = std::min(k1 + 1, n - 1);
		if (m[k0] - m[k1] < FALL_REC_MIN_M || k1 <= k0) {
			continue;
		}
		// The lip at the ledge's brink, where m has fallen LIP_SHARE of the drop (at the middle of the
		// face the soft lip's curve stood over the face's lower half: dry ground in the channel).
		const double brink = m[k0] - LIP_SHARE * (m[k0] - m[k1]);
		int b = k0 + 1;
		while (b < k1 && m[b] > brink) {
			b++;
		}
		for (int j = k0; j <= k1; j++) {
			S[j] = j < b ? m[k0] : m[k1];
		}
		runs.push_back({ k0, k1, b, peak });
	}
	for (int k = 0; k < n; k++) {
		L[k] = lv[k] + a[k] * (S[k] - lv[k]);
		if (k > 0) {
			L[k] = std::min(L[k], L[k - 1]);
		}
	}
	tail_hold(l, fw, L);
	// One fall record per run: top and bottom the blended level at its ends, its weight the run's peak
	// fall weight. The carve shapes the soft lip and the painted field draws 190's curtain, brink and
	// foot from it, each scaled by the weight.
	for (const Run &run : runs) {
		const int b = run.b;
		const double peak = run.peak;
		double top = L[run.k0], bottom = L[run.k1];
		if (top - bottom < FALL_REC_MIN_M) {
			continue;
		}
		int fa = b - 1, fb = b;
		while (fa > 0 && l.s[b - 1] - l.s[fa] < FALL_FACING_M - 1e-9) {
			fa--;
		}
		while (fb < n - 1 && l.s[fb] - l.s[b] < FALL_FACING_M - 1e-9) {
			fb++;
		}
		double tx = l.x[fb] - l.x[fa], tz = l.z[fb] - l.z[fa];
		double len = std::sqrt(tx * tx + tz * tz);
		len = len > 0.0 ? len : 1.0;
		// Card river-front: the lip slides along its segment where m crosses the brink level, so it
		// moves continuously with the line instead of a whole RIVER_DS when b steps (0.23 m jumps).
		const double brink = m[run.k0] - LIP_SHARE * (m[run.k0] - m[run.k1]);
		const double dm = m[b - 1] - m[b];
		const double u = dm > 1e-9 ? std::clamp((m[b - 1] - brink) / dm, 0.0, 1.0) : 0.5;
		Fall f;
		f.x = l.x[b - 1] + (l.x[b] - l.x[b - 1]) * u;
		f.z = l.z[b - 1] + (l.z[b] - l.z[b - 1]) * u;
		fall_facing(g, H0, f.x, f.z, r.hw, tx / len, tz / len, f.tx, f.tz);
		f.top = top;
		f.bottom = bottom;
		f.width = r.hw * 2.0;
		f.s0 = l.s[b - 1];
		f.s1 = l.s[b];
		f.lip = l.s[b - 1] + (l.s[b] - l.s[b - 1]) * u;
		f.weight = peak;
		fall_level(1.0, top, bottom, r.depth, &f.run);
		// Rule SNAP_FREEZE: a snapped fall's record stands at its template's brink, facing its F.
		if (snap & SNAP_FREEZE) {
			for (const SnapRec &sr : r.snaps) {
				if (std::hypot(f.x - sr.bx, f.z - sr.bz) < SNAP_NEAR_M) {
					f.x = sr.bx;
					f.z = sr.bz;
					f.tx = sr.fx;
					f.tz = sr.fz;
				}
			}
		}
		r.falls.push_back(f);
	}
	// The plunge pool: a hump past each record's foot, scaled by its weight and drop, nothing on the
	// face above the foot.
	std::vector<double> pool(n, 0.0), plunge(n, 0.0), widen(n, 0.0);
	for (const Fall &f : r.falls) {
		const double d = f.top - f.bottom;
		const double c = f.lip + 0.5 * f.run + POOL_FOOT_M;
		double run = POOL_RUN_M + POOL_RUN_PER_DROP * d;
		double weight = f.weight, wide = POOL_WIDEN * r.hw;
		if (snap & SNAP_POOL) {
			// Rule SNAP_POOL: a snapped fall's pool is whole and sized by its drop and the river's width.
			for (const SnapRec &sr : r.snaps) {
				if (std::hypot(f.x - sr.bx, f.z - sr.bz) < SNAP_NEAR_M) {
					weight = 1.0;
					run = std::max(POOL_RUN_M, 1.5 * r.hw) + POOL_RUN_PER_DROP * d;
					wide = std::clamp(0.5 * r.hw + 0.25 * d, 0.5, 1.5);
				}
			}
		}
		const double deep = std::clamp(PLUNGE_PER_DROP * d, PLUNGE_MIN_M, PLUNGE_MAX_M);
		for (int j = 0; j < n; j++) {
			if (l.s[j] <= f.lip || l.s[j] > c + run) {
				continue;
			}
			double w = weight * hump((l.s[j] - c) / run) * smoothstep(f.lip, c, l.s[j]);
			if (w > pool[j]) {
				pool[j] = w;
				plunge[j] = deep * w;
				widen[j] = wide * w;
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
		double p = pool[k];
		r.level[k] = float(L[k]);
		r.chute[k] = float(L[k]);
		r.fw[k] = float(fw[k]);
		r.pool[k] = float(p);
		r.phw[k] = r.snaps.empty() ? float(r.hw * (1.0 + POOL_WIDEN * p)) : float(r.hw + widen[k]);
		r.pdepth[k] = float(r.depth + plunge[k]);
	}
}

} // namespace terra
