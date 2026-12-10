// Stages 2 and 3, water (spike terraform-s2-cpu): the solve (pond levels from their rims, river
// levels as flat reaches downstream, steps of a fall's height as fall records, a join at the
// receiving body's level) and the carve (one composed bed: every body's cut, the lowest wins, and a
// bank fill so a level is always held; the controlling body's level is the water surface, one
// level per reach).
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <set>
#include <utility>
#include <vector>

#include "terra_kinds.h"
#include "terra_stages.h"

namespace terra {

// --- The dabbed pond (KIND_POND_CAPS, kind 19; card water-data-model) -------------------------------

/// Signed distance from (x, z) to the capsule c = (ax, az, bx, bz, r) (radius |r|: a dry dab's r is
/// negative).
static double cap_d(const float *c, double x, double z) {
	double ax = c[0], az = c[1], dx = double(c[2]) - ax, dz = double(c[3]) - az;
	double len2 = dx * dx + dz * dz;
	double t = len2 > 1e-12 ? std::clamp(((x - ax) * dx + (z - az) * dz) / len2, 0.0, 1.0) : 0.0;
	double qx = ax + dx * t - x, qz = az + dz * t - z;
	return std::sqrt(qx * qx + qz * qz) - std::abs(double(c[4]));
}

static bool cap_wet(const float *c) {
	return c[4] > 0.0f;
}

/// Buckets `b` (cell `cell` over [x0, x1] x [z0, z1]) of boxes k = [bx0, bx1] x [bz0, bz1]; each
/// bucket lists its boxes in increasing k.
static void build_buckets(Buckets &b, double cell, double x0, double z0, double x1, double z1,
		const std::vector<double> &bx0, const std::vector<double> &bz0, const std::vector<double> &bx1,
		const std::vector<double> &bz1) {
	b.cell = cell;
	b.x0 = x0;
	b.z0 = z0;
	b.nx = std::max(1, int(std::ceil((x1 - x0) / cell)));
	b.nz = std::max(1, int(std::ceil((z1 - z0) / cell)));
	auto span = [&](size_t k, int &i0, int &j0, int &i1, int &j1) {
		i0 = std::clamp(int(std::floor((bx0[k] - x0) / cell)), 0, b.nx - 1);
		i1 = std::clamp(int(std::floor((bx1[k] - x0) / cell)), 0, b.nx - 1);
		j0 = std::clamp(int(std::floor((bz0[k] - z0) / cell)), 0, b.nz - 1);
		j1 = std::clamp(int(std::floor((bz1[k] - z0) / cell)), 0, b.nz - 1);
	};
	b.start.assign(size_t(b.nx) * b.nz + 1, 0);
	for (size_t k = 0; k < bx0.size(); k++) {
		int i0, j0, i1, j1;
		span(k, i0, j0, i1, j1);
		for (int j = j0; j <= j1; j++) {
			for (int i = i0; i <= i1; i++) {
				b.start[size_t(j) * b.nx + i + 1]++;
			}
		}
	}
	for (size_t c = 1; c < b.start.size(); c++) {
		b.start[c] += b.start[c - 1];
	}
	b.items.assign(size_t(b.start.back()), 0);
	std::vector<int> fill(b.start.begin(), b.start.end() - 1);
	for (size_t k = 0; k < bx0.size(); k++) {
		int i0, j0, i1, j1;
		span(k, i0, j0, i1, j1);
		for (int j = j0; j <= j1; j++) {
			for (int i = i0; i <= i1; i++) {
				b.items[size_t(fill[size_t(j) * b.nx + i]++)] = int(k);
			}
		}
	}
}

/// Whether the boundary sample (x, z) of dab `self` is a rim sample: the water's state differs on
/// its two sides. With the last other dab over it (more than 0.1 mm inside) m: none, the rim when
/// `self` is wet; m after `self`, never (m decides both sides); m before, when the two differ in
/// wetness. For wet dabs only that is "no other dab covers it". The dabs after `self` are scanned
/// first (the next dabs of a stroke usually cover it, so the scan stops early).
static bool rim_keep(const Pond &p, int self, double x, double z) {
	const bool wet = cap_wet(&p.caps[size_t(self) * 5]);
	int c = p.cap_b.cell_of(x, z);
	if (c < 0) {
		return wet;
	}
	const int *b0 = p.cap_b.items.data() + p.cap_b.start[c], *b1 = p.cap_b.items.data() + p.cap_b.start[c + 1];
	const int *mid = std::upper_bound(b0, b1, self);
	for (const int *it = mid; it != b1; it++) {
		if (cap_d(&p.caps[size_t(*it) * 5], x, z) < -1e-4) {
			return false;
		}
	}
	for (const int *it = mid; it != b0;) {
		--it;
		if (*it != self && cap_d(&p.caps[size_t(*it) * 5], x, z) < -1e-4) {
			return cap_wet(&p.caps[size_t(*it) * 5]) != wet;
		}
	}
	return wet;
}

/// Appends to `out` the boundary samples of dab k (two sides and two end arcs, about 0.25 m apart).
static void cap_boundary(const float *c, std::vector<double> &out) {
	const double step = 0.25;
	constexpr double PI_D = 3.14159265358979323846;
	double ax = c[0], az = c[1], bx = c[2], bz = c[3], r = std::abs(double(c[4]));
	double dx = bx - ax, dz = bz - az, len = std::sqrt(dx * dx + dz * dz);
	if (r <= 0.0) {
		return;
	}
	if (len <= 1e-9) {
		int n = std::max(4, int(std::ceil(2.0 * PI_D * r / step)));
		for (int i = 0; i < n; i++) {
			double a = 2.0 * PI_D * i / n;
			out.push_back(ax + r * std::cos(a));
			out.push_back(az + r * std::sin(a));
		}
		return;
	}
	double ux = dx / len, uz = dz / len, nx = -uz, nz = ux;
	int ns = std::max(1, int(std::ceil(len / step)));
	for (int side = -1; side <= 1; side += 2) {
		for (int i = 0; i <= ns; i++) {
			double s = len * i / ns;
			out.push_back(ax + ux * s + nx * r * side);
			out.push_back(az + uz * s + nz * r * side);
		}
	}
	int na = std::max(2, int(std::ceil(PI_D * r / step)));
	double base = std::atan2(nz, nx);
	for (int i = 1; i < na; i++) {
		double a = base - PI_D * i / na; // from +n through +u to -n, at b
		out.push_back(bx + r * std::cos(a));
		out.push_back(bz + r * std::sin(a));
		double a2 = base + PI_D * i / na; // from +n through -u to -n, at a
		out.push_back(ax + r * std::cos(a2));
		out.push_back(az + r * std::sin(a2));
	}
}

/// Dab `c`'s box (its capsule grown by its radius).
static void cap_box(const float *c, double &x0, double &z0, double &x1, double &z1) {
	double r = std::abs(double(c[4]));
	x0 = double(std::min(c[0], c[2])) - r;
	x1 = double(std::max(c[0], c[2])) + r;
	z0 = double(std::min(c[1], c[3])) - r;
	z1 = double(std::max(c[1], c[3])) + r;
}

/// Builds capsule pond `p` from its primitive: its dabs, their buckets, its rim and the rim's
/// buckets. `old` (or null) is the last derive's build of the same pond: the dabs both share from the
/// start (all of old's for an append; all but its rewritten last capsule for a held frame) keep their
/// rim samples, tested only against the new dabs, unless a dab that went touched them; the new dabs'
/// boundaries are tested against all; the result is the full build's, bit for bit.
static void build_caps_pond(Pond &p, const Prim &pr, const Pond *old) {
	size_t n = (pr.d.size() - 1) / 5;
	p.caps.assign(pr.d.begin() + 1, pr.d.begin() + 1 + n * 5);
	std::vector<double> bx0(n), bz0(n), bx1(n), bz1(n);
	double x0 = 1e30, z0 = 1e30, x1 = -1e30, z1 = -1e30;
	p.rmax = 0.0;
	for (size_t k = 0; k < n; k++) {
		const float *c = &p.caps[k * 5];
		double r = std::abs(double(c[4]));
		bx0[k] = std::min(c[0], c[2]) - r;
		bx1[k] = std::max(c[0], c[2]) + r;
		bz0[k] = std::min(c[1], c[3]) - r;
		bz1[k] = std::max(c[1], c[3]) + r;
		p.rmax = std::max(p.rmax, r);
		x0 = std::min(x0, bx0[k]);
		x1 = std::max(x1, bx1[k]);
		z0 = std::min(z0, bz0[k]);
		z1 = std::max(z1, bz1[k]);
	}
	build_buckets(p.cap_b, 2.0, x0 - POND_REACH, z0 - POND_REACH, x1 + POND_REACH, z1 + POND_REACH, bx0, bz0, bx1,
			bz1);
	// The last build's dabs kept: the longest common prefix (an append keeps them all; a held pond's
	// frame rewrites its last capsule, with_capsule's merge, so its old last dab went). A kept dab that
	// a dab that went touched finds its rim again (redone); the rest keep their samples.
	const size_t m = old ? old->caps.size() / 5 : 0;
	size_t keep = 0;
	while (keep < std::min(m, n) &&
			std::memcmp(&old->caps[keep * 5], &p.caps[keep * 5], 5 * sizeof(float)) == 0) {
		keep++;
	}
	std::vector<double> wx0, wz0, wx1, wz1;
	for (size_t k = keep; keep > 0 && k < m; k++) {
		double a0, b0, a1, b1;
		cap_box(&old->caps[k * 5], a0, b0, a1, b1);
		wx0.push_back(a0 - 1e-3);
		wz0.push_back(b0 - 1e-3);
		wx1.push_back(a1 + 1e-3);
		wz1.push_back(b1 + 1e-3);
	}
	p.rx.clear();
	p.rz.clear();
	p.rim_start.assign(1, 0);
	p.kept_dabs = keep;
	p.gone_x.clear();
	p.gone_z.clear();
	p.edge_gone.clear();
	p.redone.clear();
	std::vector<double> pts;
	for (size_t k = 0; k < n; k++) {
		bool redo = false;
		for (size_t w = 0; k < keep && w < wx0.size() && !redo; w++) {
			redo = bx0[k] <= wx1[w] && wx0[w] <= bx1[k] && bz0[k] <= wz1[w] && wz0[w] <= bz1[k];
		}
		if (redo) {
			for (int q = old->rim_start[k]; q < old->rim_start[k + 1]; q++) {
				p.gone_x.push_back(old->rx[size_t(q)]);
				p.gone_z.push_back(old->rz[size_t(q)]);
			}
			p.redone.push_back(int(k));
		}
		if (k < keep && !redo) {
			// The last build's samples of dab k passed every dab before `keep`; a new dab over one ends
			// it (it decides both sides, rim_keep), whatever the dabs are.
			for (int q = old->rim_start[k]; q < old->rim_start[k + 1]; q++) {
				double x = old->rx[size_t(q)], z = old->rz[size_t(q)];
				bool covered = false;
				for (size_t j = keep; j < n && !covered; j++) {
					covered = cap_d(&p.caps[j * 5], x, z) < -1e-4;
				}
				if (!covered) {
					p.rx.push_back(x);
					p.rz.push_back(z);
				} else {
					p.gone_x.push_back(x);
					p.gone_z.push_back(z);
				}
			}
			if (old->rim_start[k + 1] > old->rim_start[k] && int(p.rx.size()) == p.rim_start.back()) {
				p.edge_gone.push_back(int(k));
			}
		} else {
			pts.clear();
			cap_boundary(&p.caps[k * 5], pts);
			for (size_t q = 0; q + 1 < pts.size(); q += 2) {
				if (rim_keep(p, int(k), pts[q], pts[q + 1])) {
					p.rx.push_back(pts[q]);
					p.rz.push_back(pts[q + 1]);
				}
			}
			if (redo && old->rim_start[k + 1] > old->rim_start[k] && int(p.rx.size()) == p.rim_start.back()) {
				p.edge_gone.push_back(int(k));
			}
		}
		p.rim_start.push_back(int(p.rx.size()));
	}
	// The rim samples of the dabs that went.
	for (int q = keep > 0 ? old->rim_start[keep] : 0; keep > 0 && q < old->rim_start[m]; q++) {
		p.gone_x.push_back(old->rx[size_t(q)]);
		p.gone_z.push_back(old->rz[size_t(q)]);
	}
	std::vector<double> rx1(p.rx.size()), rz1(p.rz.size());
	for (size_t q = 0; q < p.rx.size(); q++) {
		rx1[q] = p.rx[q];
		rz1[q] = p.rz[q];
	}
	build_buckets(p.rim_b, 1.0, x0 - 1.0, z0 - 1.0, x1 + 1.0, z1 + 1.0, p.rx, p.rz, rx1, rz1);
	// The union's nearest point from outside lies on an uncovered boundary, so only the dabs with a rim
	// sample can hold it (a sliver narrower than the 0.25 m sampling is read from its neighbours).
	std::vector<double> ex0, ez0, ex1, ez1;
	std::vector<int> edge;
	for (size_t k = 0; k < n; k++) {
		if (p.rim_start[k + 1] > p.rim_start[k]) {
			edge.push_back(int(k));
			ex0.push_back(bx0[k]);
			ez0.push_back(bz0[k]);
			ex1.push_back(bx1[k]);
			ez1.push_back(bz1[k]);
		}
	}
	build_buckets(p.edge_b, 2.0, x0 - POND_REACH, z0 - POND_REACH, x1 + POND_REACH, z1 + POND_REACH, ex0, ez0, ex1,
			ez1);
	for (int &it : p.edge_b.items) {
		it = edge[size_t(it)];
	}
}

/// How far a dry point (x, z) is from edge dab k's boundary: |cap_d|, except a wet dab over the point
/// (a later dry one erased it there), which is skipped. For wet dabs only that is cap_d itself (a dry
/// point lies outside every dab).
static double cap_edge_d(const float *c, double x, double z) {
	double v = cap_d(c, x, z);
	return (v < 0.0 && cap_wet(c)) ? 1e30 : std::abs(v);
}

static double caps_edge_d(const Pond &p, int k, double x, double z) {
	return cap_edge_d(&p.caps[size_t(k) * 5], x, z);
}

static double caps_rim_d(const Pond &p, double x, double z);

/// A capsule pond's signed distance: outside, the union's (the nearest dab, rings of buckets out to
/// POND_REACH); inside, minus the distance to the nearest rim sample (to 3 m: the basin's depth
/// curve is flat past 2.5 m).
static double caps_sd(const Pond &p, double x, double z) {
	const int c0 = p.cap_b.cell_of(x, z);
	if (c0 < 0) {
		return 1e30;
	}
	// Wet when the last dab over the point is wet (for wet dabs only: any dab over it).
	bool inside = false;
	for (int q = p.cap_b.start[c0 + 1]; q > p.cap_b.start[c0];) {
		const float *c = &p.caps[size_t(p.cap_b.items[size_t(--q)]) * 5];
		if (cap_d(c, x, z) < 0.0) {
			inside = cap_wet(c);
			break;
		}
	}
	const Buckets &b = p.edge_b;
	int ci = int(std::floor((x - b.x0) / b.cell)), cj = int(std::floor((z - b.z0) / b.cell));
	double best = inside ? -1.0 : 1e30;
	for (int ring = 0; !inside && ring <= std::max(b.nx, b.nz); ring++) {
		if (ring > 0 && (ring - 1) * b.cell > std::min(best, POND_REACH)) {
			break;
		}
		for (int j = cj - ring; j <= cj + ring; j++) {
			if (j < 0 || j >= b.nz) {
				continue;
			}
			bool edge_row = j == cj - ring || j == cj + ring;
			for (int i = ci - ring; i <= ci + ring; i += edge_row ? 1 : 2 * std::max(ring, 1)) {
				if (i < 0 || i >= b.nx) {
					continue;
				}
				int c = j * b.nx + i;
				for (int q = b.start[c]; q < b.start[c + 1]; q++) {
					best = std::min(best, caps_edge_d(p, b.items[size_t(q)], x, z));
				}
			}
		}
		if (best < 0.0) {
			break;
		}
	}
	if (best >= 0.0) {
		return best;
	}
	return -caps_rim_d(p, x, z);
}

/// The distance from (x, z) to the nearest rim sample of capsule pond `p`, capped at 3 m.
static double caps_rim_d(const Pond &p, double x, double z) {
	const Buckets &rb = p.rim_b;
	double dmin = 3.0;
	int ri = int(std::floor((x - rb.x0) / rb.cell)), rj = int(std::floor((z - rb.z0) / rb.cell));
	for (int j = std::max(0, rj - 3); j <= std::min(rb.nz - 1, rj + 3); j++) {
		for (int i = std::max(0, ri - 3); i <= std::min(rb.nx - 1, ri + 3); i++) {
			int c = j * rb.nx + i;
			for (int q = rb.start[c]; q < rb.start[c + 1]; q++) {
				size_t k = size_t(rb.items[size_t(q)]);
				double dx = p.rx[k] - x, dz = p.rz[k] - z;
				dmin = std::min(dmin, std::sqrt(dx * dx + dz * dz));
			}
		}
	}
	return dmin;
}

// The signed distance kept per sample between derives (every dabbed pond keeps one). The carve
// reads it instead of searching the dabs, and an append updates only what its dabs can change:
// outside, the union's distance is a minimum over the edge dabs, so it takes the new edge dabs by
// min() unless its value was a dropped edge dab's; inside, minus the distance to the nearest rim
// sample, so it takes the new rim samples by min() unless its value was a removed sample's; a sample
// a new dab covers, or one whose value came from what went, is found again whole (caps_sd). Every
// value is caps_sd's, bit for bit (a minimum does not depend on the order it is taken in), so an
// append's raster equals a whole build's.

static double sd_keep(double v) {
	return v > POND_REACH ? 1e30 : v;
}

static void caps_raster_full(Pond &p, const Grid &g) {
	const Rect &r = p.rect;
	p.sd_rect = r;
	p.sd.assign(size_t(std::max<int64_t>(r.area(), 0)), 1e30);
	const int w = r.x1 - r.x0;
	for (int j = r.y0; j < r.y1; j++) {
		for (int i = r.x0; i < r.x1; i++) {
			p.sd[size_t(j - r.y0) * w + (i - r.x0)] = sd_keep(caps_sd(p, g.wx(i), g.wz(j)));
		}
	}
}

/// `old`'s raster carried over to `p` (taken whole when the rect is the same), then updated where the
/// append can change it; `old` gives up its raster.
static void caps_raster_update(Pond &p, Pond &old, const Grid &g) {
	const Rect &r = p.rect;
	const Rect orc = old.sd_rect;
	const int w = r.x1 - r.x0, ow = orc.x1 - orc.x0;
	const size_t n = p.caps.size() / 5, keep = p.kept_dabs;
	p.sd_rect = r;
	const bool same = r.x0 == orc.x0 && r.y0 == orc.y0 && r.x1 == orc.x1 && r.y1 == orc.y1;
	if (same) {
		p.sd = std::move(old.sd);
	} else {
		p.sd.assign(size_t(std::max<int64_t>(r.area(), 0)), 1e30);
		for (int j = r.y0; j < r.y1; j++) {
			for (int i = r.x0; i < r.x1; i++) {
				const bool had = i >= orc.x0 && i < orc.x1 && j >= orc.y0 && j < orc.y1;
				p.sd[size_t(j - r.y0) * w + (i - r.x0)] =
						had ? old.sd[size_t(j - orc.y0) * ow + (i - orc.x0)] : sd_keep(caps_sd(p, g.wx(i), g.wz(j)));
			}
		}
	}
	// What changed: the new dabs, the new edge dabs among them, the rim samples added and removed.
	double ux0 = 1e30, uz0 = 1e30, ux1 = -1e30, uz1 = -1e30;
	auto grow_box = [](double &a0, double &b0, double &a1, double &b1, const float *c) {
		double rr = std::abs(double(c[4]));
		a0 = std::min(a0, double(std::min(c[0], c[2])) - rr);
		a1 = std::max(a1, double(std::max(c[0], c[2])) + rr);
		b0 = std::min(b0, double(std::min(c[1], c[3])) - rr);
		b1 = std::max(b1, double(std::max(c[1], c[3])) + rr);
	};
	std::vector<int> fresh_edges;
	for (size_t k = keep; k < n; k++) {
		grow_box(ux0, uz0, ux1, uz1, &p.caps[k * 5]);
		if (p.rim_start[k + 1] > p.rim_start[k]) {
			fresh_edges.push_back(int(k));
		}
	}
	for (int k : p.edge_gone) {
		grow_box(ux0, uz0, ux1, uz1, &p.caps[size_t(k) * 5]);
	}
	// The dabs that went (the old dabs past the common prefix): a sample under one is found again
	// whole, and so is one whose outside value was one of theirs (their edges, within U).
	const size_t m = old.caps.size() / 5;
	std::vector<int> went_edges;
	for (size_t k = keep; k < m; k++) {
		grow_box(ux0, uz0, ux1, uz1, &old.caps[k * 5]);
		if (old.rim_start[k + 1] > old.rim_start[k]) {
			went_edges.push_back(int(k));
		}
	}
	// The redone dabs count as new edges and their rim samples as added (taking the minimum again with
	// a sample or an edge the old value already held changes nothing).
	std::vector<size_t> added;
	for (int k : p.redone) {
		if (p.rim_start[size_t(k) + 1] > p.rim_start[size_t(k)]) {
			fresh_edges.push_back(k);
			grow_box(ux0, uz0, ux1, uz1, &p.caps[size_t(k) * 5]);
		}
		for (int q = p.rim_start[size_t(k)]; q < p.rim_start[size_t(k) + 1]; q++) {
			added.push_back(size_t(q));
		}
	}
	const int add0 = p.rim_start[keep];
	for (size_t q = size_t(add0); q < p.rx.size(); q++) {
		added.push_back(q);
	}
	double rx0 = 1e30, rz0 = 1e30, rx1 = -1e30, rz1 = -1e30;
	for (size_t q : added) {
		rx0 = std::min(rx0, p.rx[q]);
		rx1 = std::max(rx1, p.rx[q]);
		rz0 = std::min(rz0, p.rz[q]);
		rz1 = std::max(rz1, p.rz[q]);
	}
	for (size_t q = 0; q < p.gone_x.size(); q++) {
		rx0 = std::min(rx0, p.gone_x[q]);
		rx1 = std::max(rx1, p.gone_x[q]);
		rz0 = std::min(rz0, p.gone_z[q]);
		rz1 = std::max(rz1, p.gone_z[q]);
	}
	const Rect U = ux0 <= ux1 ? g.rect_world(ux0 - POND_REACH, uz0 - POND_REACH, ux1 + POND_REACH, uz1 + POND_REACH)
							  : Rect{ 0, 0, 0, 0 };
	const Rect V = rx0 <= rx1 ? g.rect_world(rx0 - 3.0, rz0 - 3.0, rx1 + 3.0, rz1 + 3.0) : Rect{ 0, 0, 0, 0 };
	// Only the samples the old raster held (the others were found whole above) in U or V can move.
	const Rect span = U.unite(V).inter(r).inter(orc);
	for (int j = span.y0; j < span.y1; j++) {
		for (int i = span.x0; i < span.x1; i++) {
			const bool in_u = i >= U.x0 && i < U.x1 && j >= U.y0 && j < U.y1;
			const bool in_v = i >= V.x0 && i < V.x1 && j >= V.y0 && j < V.y1;
			if (!in_u && !in_v) {
				continue;
			}
			const double x = g.wx(i), z = g.wz(j);
			double &out = p.sd[size_t(j - r.y0) * w + (i - r.x0)];
			const double was = out;
			// Under a new dab the last of them over it decides its state (it is the last dab there): wet,
			// the rim search alone (caps_sd's inside branch); dry, caps_sd whole.
			int over = -1;
			for (size_t k = n; k-- > keep && over < 0;) {
				over = cap_d(&p.caps[k * 5], x, z) < 0.0 ? int(k) : -1;
			}
			if (over >= 0) {
				out = cap_wet(&p.caps[size_t(over) * 5]) ? -caps_rim_d(p, x, z) : sd_keep(caps_sd(p, x, z));
				continue;
			}
			bool under_went = false;
			for (size_t k = keep; k < m && !under_went; k++) {
				under_went = cap_d(&old.caps[k * 5], x, z) < 0.0;
			}
			if (under_went) {
				out = sd_keep(caps_sd(p, x, z));
				continue;
			}
			// caps_sd's inside values are -dmin, so their sign bit is set even at a rim sample (-0.0).
			if (std::signbit(was)) {
				// Inside: minus the nearest rim sample within 3 m; searched again if that one went. Only a
				// rim sample added or removed within 3 m (V) can move it. The squared distances screen the
				// samples (with a margin, so the square roots that decide are the search's own bits).
				if (!in_v) {
					continue;
				}
				double d = -was;
				const double screen = d * d * (1.0 + 1e-9) + 1e-12;
				bool lost = false;
				for (size_t q = 0; q < p.gone_x.size() && !lost; q++) {
					double dx = p.gone_x[q] - x, dz = p.gone_z[q] - z, s2 = dx * dx + dz * dz;
					lost = s2 <= screen && std::sqrt(s2) == d;
				}
				if (lost) {
					out = -caps_rim_d(p, x, z);
					continue;
				}
				for (size_t q : added) {
					double dx = p.rx[q] - x, dz = p.rz[q] - z, s2 = dx * dx + dz * dz;
					if (s2 <= screen) {
						d = std::min(d, std::sqrt(s2));
					}
				}
				out = -d;
				continue;
			}
			// Outside: the nearest edge dab; found again whole if that one left the edge. Only an edge
			// dab that changed, all within U, can move it.
			if (!in_u) {
				continue;
			}
			bool lost = false;
			for (size_t q = 0; q < p.edge_gone.size() && !lost; q++) {
				lost = was < 1e29 && caps_edge_d(p, p.edge_gone[q], x, z) == was;
			}
			for (size_t q = 0; q < went_edges.size() && !lost; q++) {
				lost = was < 1e29 && cap_edge_d(&old.caps[size_t(went_edges[q]) * 5], x, z) == was;
			}
			if (lost) {
				out = sd_keep(caps_sd(p, x, z));
				continue;
			}
			double v = was;
			for (int k : fresh_edges) {
				v = std::min(v, caps_edge_d(p, k, x, z));
			}
			out = sd_keep(v);
		}
	}
}

/// The pond's signed distance at sample (i, j), world (x, z): its kept raster where it has one.
static double pond_sd_at(const Pond &p, int i, int j, double x, double z);

// --- The windowed conditioner (KIND_RIVER_DRAWN, kind 18; card water-data-model) --------------------

// The fit's half window in 0.5 m samples, its bend passes, and the station step of its output (the
// derive's Chaikin then rounds the stations), from the probe water-live-data's tuning.
static constexpr int COND_WIN = 8;
static constexpr int COND_BEND_PASSES = 1;
static constexpr double COND_STATION_M = 2.0;

/// The penalised least squares of WaterCourseFit.solve over y[0..n) (xy pairs), weights lam, the
/// first point pinned when pin0 and the last when pin1; writes the fit of point `at` to out[0..1].
static void solve_window(const double *yx, const double *yz, const double *lam, int n, bool pin0, bool pin1, int at,
		double *out) {
	const double PIN = 1.0e6;
	double a0[64], a1[64], a2[64], l0[64], l1[64], l2[64], zz[64], xx[64];
	for (int i = 0; i < n; i++) {
		a0[i] = 1.0;
		a1[i] = 0.0;
		a2[i] = 0.0;
	}
	if (pin0) {
		a0[0] = PIN;
	}
	if (pin1) {
		a0[n - 1] = PIN;
	}
	for (int i = 1; i < n - 1; i++) {
		double l = lam[i];
		a0[i - 1] += l;
		a0[i] += 4.0 * l;
		a0[i + 1] += l;
		a1[i - 1] -= 2.0 * l;
		a1[i] -= 2.0 * l;
		a2[i - 1] += l;
	}
	for (int i = 0; i < n; i++) {
		double d = a0[i];
		if (i >= 1) {
			d -= l1[i - 1] * l1[i - 1];
		}
		if (i >= 2) {
			d -= l2[i - 2] * l2[i - 2];
		}
		l0[i] = std::sqrt(std::max(d, 1e-12));
		if (i + 1 < n) {
			double v = a1[i];
			if (i >= 1) {
				v -= l2[i - 1] * l1[i - 1];
			}
			l1[i] = v / l0[i];
		}
		if (i + 2 < n) {
			l2[i] = a2[i] / l0[i];
		}
	}
	for (int axis = 0; axis < 2; axis++) {
		const double *y = axis == 0 ? yx : yz;
		for (int i = 0; i < n; i++) {
			bool pinned = (i == 0 && pin0) || (i == n - 1 && pin1);
			double b = y[i] * (pinned ? PIN : 1.0);
			if (i >= 1) {
				b -= l1[i - 1] * zz[i - 1];
			}
			if (i >= 2) {
				b -= l2[i - 2] * zz[i - 2];
			}
			zz[i] = b / l0[i];
		}
		for (int i = n - 1; i >= 0; i--) {
			double v = zz[i];
			if (i + 1 < n) {
				v -= l1[i] * xx[i + 1];
			}
			if (i + 2 < n) {
				v -= l2[i] * xx[i + 2];
			}
			xx[i] = v / l0[i];
		}
		out[axis] = xx[at];
	}
}

static double kappa3(double ax, double az, double bx, double bz, double cx, double cz) {
	double ab = std::hypot(bx - ax, bz - az), bc = std::hypot(cx - bx, cz - bz), ca = std::hypot(ax - cx, az - cz);
	double den = ab * bc * ca;
	if (den < 1e-12) {
		return 0.0;
	}
	return 2.0 * std::abs((bx - ax) * (cz - bz) - (bz - az) * (cx - bx)) / den;
}

// Local loop trimming and the chord hold, both kind 18's own.

// WaterCourseFit.CURL_PER_HALF_WIDTH: a self-loop within this many half-widths of its crossing is a
// pointer curl and is cut out; a larger loop is the author's.
static constexpr double CURL_PER_HW = 4.0;
// A curl's loop is at most this many half-widths of arc (a circle of the curl's reach is about 25),
// which keeps the search local: a crossing with a point further back along the line is no curl.
static constexpr double CURL_ARC_PER_HW = 30.0;

/// Where segments p0p1 and q0q1 cross (strictly inside p's, within q's), as p's parameter t.
static bool seg_cross(const float *p0, const float *p1, const float *q0, const float *q1, double &t) {
	double rx = double(p1[0]) - p0[0], rz = double(p1[1]) - p0[1];
	double sx = double(q1[0]) - q0[0], sz = double(q1[1]) - q0[1];
	double den = rx * sz - rz * sx;
	if (std::abs(den) < 1e-12) {
		return false;
	}
	double qx = double(q0[0]) - p0[0], qz = double(q0[1]) - p0[1];
	t = (qx * sz - qz * sx) / den;
	double u = (qx * rz - qz * rx) / den;
	return t >= 0.0 && t <= 1.0 && u >= 0.0 && u <= 1.0;
}

/// `line` (xz pairs) with every pointer curl cut out, the first pass kept and the loop's far side
/// rejoining at the crossing (WaterCourseFit.trim_loops' rule, with the loop's arc bounded so the
/// search is local: CURL_ARC_PER_HW). Segment pairs are tried in order, first segment first, so the
/// result depends on the line only; a curl closed by the tip changes the line from its crossing on,
/// within CURL_PER_HW half-widths of it.
static int trim_curls(std::vector<float> &line, double hw) {
	int loops = 0;
	const double reach = CURL_PER_HW * hw, max_arc = CURL_ARC_PER_HW * hw;
	for (bool again = true; again && loops < 64;) {
		again = false;
		const int n = int(line.size() / 2);
		for (int i = 0; i + 1 < n && !again; i++) {
			double arc = 0.0;
			const double seg = std::hypot(double(line[2 * i + 2]) - line[2 * i], double(line[2 * i + 3]) - line[2 * i + 1]);
			for (int j = i + 1; j + 1 < n && !again; j++) {
				arc += std::hypot(double(line[2 * j + 2]) - line[2 * j], double(line[2 * j + 3]) - line[2 * j + 1]);
				// A point further than the reach plus segment i from its start is further than the reach from
				// any crossing on it, so no later loop from segment i is a curl.
				if (arc > max_arc ||
						std::hypot(double(line[2 * j]) - line[2 * i], double(line[2 * j + 1]) - line[2 * i + 1]) > reach + seg) {
					break;
				}
				double t;
				if (j < i + 2 || !seg_cross(&line[2 * i], &line[2 * i + 2], &line[2 * j], &line[2 * j + 2], t)) {
					continue;
				}
				double cx = line[2 * i] + (double(line[2 * i + 2]) - line[2 * i]) * t;
				double cz = line[2 * i + 1] + (double(line[2 * i + 3]) - line[2 * i + 1]) * t;
				double extent = 0.0;
				for (int k = i + 1; k <= j; k++) {
					extent = std::max(extent, std::hypot(double(line[2 * k]) - cx, double(line[2 * k + 1]) - cz));
				}
				if (extent > reach) {
					continue;
				}
				std::vector<float> next(line.begin(), line.begin() + 2 * (i + 1));
				next.push_back(float(cx));
				next.push_back(float(cz));
				next.insert(next.end(), line.begin() + 2 * (j + 1), line.end());
				line.swap(next);
				loops++;
				again = true;
			}
		}
	}
	return loops;
}

/// WaterCourseFit.hold_cap, local: each chord between stations is sampled every 5 cm against the
/// drawn polyline (`kept`, arcs `karc`, its segments within 3 m of arc of the chord's ends); where
/// one strays more than `cap`, a station goes in at its worst point, pulled to 95 percent of the
/// cap, until every chord holds (8 rounds at most). A chord's stations and its stretch of the drawn
/// line decide it, so a pinned prefix stays pinned.
static void hold_chords(std::vector<float> &st, const std::vector<float> &kept, const std::vector<double> &karc,
		double cap) {
	const int nk = int(kept.size() / 2);
	const double R = 3.0;
	// The nearest point of the drawn segments within [s0 - R, s1 + R] of arc: its distance, the point
	// and its arc (which places the next chord's window: the stations' own arc drifts from the drawn).
	auto nearest = [&](double x, double z, double s0, double s1, double &fx, double &fz, double &fs) {
		double best = 1e30;
		int k0 = int(std::lower_bound(karc.begin(), karc.end(), s0 - R) - karc.begin());
		for (int k = std::max(0, k0 - 1); k < nk - 1; k++) {
			if (karc[k + 1] < s0 - R) {
				continue;
			}
			if (karc[k] > s1 + R) {
				break;
			}
			double ax = kept[2 * k], az = kept[2 * k + 1], ex = kept[2 * k + 2] - ax, ez = kept[2 * k + 3] - az;
			double len2 = ex * ex + ez * ez;
			double t = len2 > 1e-12 ? std::clamp(((x - ax) * ex + (z - az) * ez) / len2, 0.0, 1.0) : 0.0;
			double qx = ax + ex * t, qz = az + ez * t, d = std::hypot(x - qx, z - qz);
			if (d < best) {
				best = d;
				fx = qx;
				fz = qz;
				fs = karc[k] + (karc[k + 1] - karc[k]) * t;
			}
		}
		return best;
	};
	for (int pass = 0; pass < 8; pass++) {
		std::vector<float> next(st.begin(), st.begin() + 2);
		bool added = false;
		double s = 0.0;
		for (size_t i = 0; i + 3 < st.size(); i += 2) {
			double ax = st[i], az = st[i + 1], bx = st[i + 2], bz = st[i + 3];
			double len = std::hypot(bx - ax, bz - az);
			int count = std::max(1, int(std::ceil(len / 0.05)));
			double worst = 0.002, px = 0.0, pz = 0.0, fs = s;
			bool hit = false;
			for (int c = 1; c < count; c++) {
				double t = double(c) / count, x = ax + (bx - ax) * t, z = az + (bz - az) * t, fx = 0.0, fz = 0.0;
				double d = nearest(x, z, s, s + len, fx, fz, fs);
				if (d < 1e29 && d - cap > worst) {
					worst = d - cap;
					px = fx + (x - fx) / d * cap * 0.95;
					pz = fz + (z - fz) / d * cap * 0.95;
					hit = true;
				}
			}
			if (hit) {
				next.push_back(float(px));
				next.push_back(float(pz));
				added = true;
			}
			next.push_back(float(bx));
			next.push_back(float(bz));
			double fx = 0.0, fz = 0.0, at = s + len;
			s = nearest(bx, bz, s, s + len, fx, fz, at) < 1e29 ? at : s + len;
		}
		st.swap(next);
		if (!added) {
			break;
		}
	}
}

std::vector<float> condition_window(const float *pts, int count, double hw) {
	const int W = COND_WIN;
	std::vector<float> kept;
	for (int k = 0; k < count; k++) {
		float x = pts[2 * k], z = pts[2 * k + 1];
		if (k == 0 || k == count - 1 ||
				std::hypot(double(x) - kept[kept.size() - 2], double(z) - kept[kept.size() - 1]) >= 0.1) {
			kept.push_back(x);
			kept.push_back(z);
		}
	}
	if (kept.size() >= 8) {
		trim_curls(kept, hw);
	}
	Line raw = resample(kept.data(), int(kept.size() / 2), 0.5);
	int m = raw.n();
	// A last station closer than 0.25 m to the one before replaces it (no crowded tip).
	if (m >= 3 && raw.s[m - 1] - raw.s[m - 2] < 0.25) {
		raw.x.erase(raw.x.end() - 2);
		raw.z.erase(raw.z.end() - 2);
		raw.s.erase(raw.s.end() - 2);
		m--;
	}
	if (m < 3) {
		return std::vector<float>(pts, pts + count * 2);
	}
	const double lam_base = std::pow(2.0 / 0.5, 4.0) / 16.0;
	const size_t mm = static_cast<size_t>(m);
	std::vector<double> lam(mm, lam_base), fx(mm, 0.0), fz(mm, 0.0);
	auto fit_all = [&]() {
		fx[0] = raw.x[0];
		fz[0] = raw.z[0];
		fx[m - 1] = raw.x[m - 1];
		fz[m - 1] = raw.z[m - 1];
		for (int i = 1; i < m - 1; i++) {
			int a = std::max(0, i - W), b = std::min(m - 1, i + W);
			double o[2];
			solve_window(raw.x.data() + a, raw.z.data() + a, lam.data() + a, b - a + 1, a == 0, b == m - 1, i - a, o);
			fx[i] = o[0];
			fz[i] = o[1];
		}
	};
	fit_all();
	for (int pass = 0; pass < COND_BEND_PASSES; pass++) {
		bool hit = false;
		for (int i = 1; i < m - 1; i++) {
			if (kappa3(fx[i - 1], fz[i - 1], fx[i], fz[i], fx[i + 1], fz[i + 1]) * 2.0 * hw > 1.0 / 1.5) {
				lam[size_t(i)] *= 4.0;
				hit = true;
			}
		}
		if (!hit) {
			break;
		}
		fit_all();
	}
	std::vector<float> out;
	out.reserve(size_t(m) * 2);
	const double cap = 0.5 * hw;
	// The cap holds each fit point within `cap` of the DRAWN polyline (its segments within 2 m of arc
	// of the point's station: local), as WaterCourseFit's hold does, not of its own raw sample, which
	// would put the jitter back.
	const int nk = int(kept.size() / 2);
	std::vector<double> karc(size_t(nk), 0.0);
	for (int k = 1; k < nk; k++) {
		karc[k] = karc[k - 1] + std::hypot(double(kept[2 * k]) - kept[2 * k - 2], double(kept[2 * k + 1]) - kept[2 * k - 1]);
	}
	int lo = 0;
	for (int i = 0; i < m; i++) {
		const double s = raw.s[i], R = 2.0;
		while (lo < nk - 2 && karc[lo + 1] < s - R) {
			lo++;
		}
		double best = 1e30, bx = 0.0, bz = 0.0;
		for (int k = lo; k < nk - 1 && karc[k] <= s + R; k++) {
			double ax = kept[2 * k], az = kept[2 * k + 1], ex = kept[2 * k + 2] - ax, ez = kept[2 * k + 3] - az;
			double len2 = ex * ex + ez * ez;
			double t = len2 > 1e-12 ? std::clamp(((fx[i] - ax) * ex + (fz[i] - az) * ez) / len2, 0.0, 1.0) : 0.0;
			double qx = ax + ex * t, qz = az + ez * t, d = std::hypot(fx[i] - qx, fz[i] - qz);
			if (d < best) {
				best = d;
				bx = qx;
				bz = qz;
			}
		}
		if (best < 1e29 && best > cap) {
			fx[i] = bx + (fx[i] - bx) / best * cap;
			fz[i] = bz + (fz[i] - bz) / best * cap;
		}
		out.push_back(float(fx[i]));
		out.push_back(float(fz[i]));
	}
	// The ends are the drawn ends, exactly.
	out[0] = pts[0];
	out[1] = pts[1];
	out[out.size() - 2] = pts[2 * count - 2];
	out[out.size() - 1] = pts[2 * count - 1];
	// Stations every COND_STATION_M from the start, as WaterCourseFit stored them (the derive's Chaikin
	// then rounds them); a fixed step from the start keeps the prefix's stations.
	Line st = resample(out.data(), int(out.size() / 2), COND_STATION_M);
	std::vector<float> s2;
	for (int k = 0; k < st.n(); k++) {
		s2.push_back(float(st.x[k]));
		s2.push_back(float(st.z[k]));
	}
	hold_chords(s2, kept, karc, cap);
	return s2;
}

static double pond_sd(const Pond &p, double x, double z) {
	if (!p.caps.empty()) {
		return caps_sd(p, x, z);
	}
	int n = int(p.ox.size());
	double best = 1e30;
	bool inside = false;
	for (int a = 0, b = n - 1; a < n; b = a++) {
		double ax = p.ox[b], az = p.oz[b], bx = p.ox[a], bz = p.oz[a];
		double dx = bx - ax, dz = bz - az, len2 = dx * dx + dz * dz;
		double t = len2 > 0.0 ? std::clamp(((x - ax) * dx + (z - az) * dz) / len2, 0.0, 1.0) : 0.0;
		double qx = ax + dx * t - x, qz = az + dz * t - z;
		best = std::min(best, qx * qx + qz * qz);
		if ((az > z) != (bz > z) && x < ax + (z - az) * dx / dz) {
			inside = !inside;
		}
	}
	double d = std::sqrt(best);
	return inside ? -d : d;
}

static double pond_sd_at(const Pond &p, int i, int j, double x, double z) {
	const Rect &r = p.sd_rect;
	if (!p.sd.empty() && i >= r.x0 && i < r.x1 && j >= r.y0 && j < r.y1) {
		return p.sd[size_t(j - r.y0) * (r.x1 - r.x0) + (i - r.x0)];
	}
	return pond_sd(p, x, z);
}

static void pond_box(const Pond &p, double &x0, double &z0, double &x1, double &z1) {
	x0 = z0 = 1e30;
	x1 = z1 = -1e30;
	for (size_t k = 0; k < p.ox.size(); k++) {
		x0 = std::min(x0, p.ox[k]);
		x1 = std::max(x1, p.ox[k]);
		z0 = std::min(z0, p.oz[k]);
		z1 = std::max(z1, p.oz[k]);
	}
}

/// The lead past one end of `l` (its start, or its end when `tail`): points every RIVER_DS out to
/// GAP_M / 2, nearest first, along the line's direction over its last metre there. The ground there
/// is the rim behind a source (fill_gaps): a press in a gap between two raised grounds is on the
/// filled gap (rule 2), one at the foot of a single rise is not (rule 1 carves it). With `reach`
/// over 0 the lead runs that far instead, its direction over the last `back` metres (a held river's
/// look-ahead past its tip, River::ahead).
static void gap_lead(const Line &l, bool tail, std::vector<double> &x, std::vector<double> &z,
		double reach = 0.0, double back = 1.0) {
	x.clear();
	z.clear();
	const int n = l.n();
	if (n < 2) {
		return;
	}
	const int e = tail ? n - 1 : 0;
	int q = tail ? n - 2 : 1;
	while (q > 0 && q < n - 1 && std::abs(l.s[q] - l.s[e]) < back) {
		q += tail ? -1 : 1;
	}
	double dx = l.x[e] - l.x[q], dz = l.z[e] - l.z[q];
	double len = std::sqrt(dx * dx + dz * dz);
	if (len <= 0.0) {
		return;
	}
	dx /= len;
	dz /= len;
	const double span = reach > 0.0 ? reach : GAP_M * 0.5;
	const int count = int(std::floor(span / RIVER_DS + 1e-9));
	for (int k = 1; k <= count; k++) {
		x.push_back(l.x[e] + dx * RIVER_DS * k);
		z.push_back(l.z[e] + dz * RIVER_DS * k);
	}
}

// The held stroke's memory (set_held_hold, card fall-combine): the derive is stateless, so a held
// fall's foot level flipped on the level lattice and the look-ahead's front stepped back as each send
// moved the lead a little. While armed, a held river (River::ahead) keeps its last bottom level unless
// the new one moves by more than HOLD_BAND_M, and its flow extension reaches at least as far along the
// line as the last one did. Only held frames read it; the release's line has no look-ahead.
static std::atomic<bool> g_hold_on{ false };
static std::atomic<double> g_hold_bottom{ std::nan("") }, g_hold_front{ -1.0 };
// Wider than the lattice flips measured on the c film's face (0.20 m between -0.75 and -0.55).
static constexpr double HOLD_BAND_M = 0.25;

void set_held_hold(bool on) {
	g_hold_on.store(on);
	g_hold_bottom.store(std::nan(""));
	g_hold_front.store(-1.0);
}

/// The held bottom (set_held_hold) on a held river's solved levels `lv` (downstream): the foot level of
/// its first step of FALL_MIN or more, when within HOLD_BAND_M of the held one, moves to it (the water
/// past the foot within the band raised to it, or lowered to it); otherwise the new foot level is held
/// from now on.
static void hold_bottom(std::vector<double> &lv) {
	const int n = int(lv.size());
	int k = 1;
	while (k < n && lv[k - 1] - lv[k] < FALL_MIN - 1e-6) {
		k++;
	}
	if (k >= n) {
		return;
	}
	const double b = lv[k];
	const double held = g_hold_bottom.load();
	if (!std::isnan(held) && b != held && std::abs(b - held) <= HOLD_BAND_M + 1e-9 && lv[k - 1] > held) {
		for (int i = k; i < n; i++) {
			lv[i] = b < held ? (lv[i] >= b - 1e-9 ? std::max(lv[i], held) : lv[i]) : std::min(lv[i], held);
		}
	}
	g_hold_bottom.store(lv[k]);
}

// A fall's facing (fall_facing, card fall-face): the ground's downhill direction averaged over a disc
// of FACE_DISC_M or the curtain's half width round the lip, read with central differences FACE_DIFF_M
// apart on a FACE_GRID_M lattice fixed in the world (not laid along the line, so the line's re-shaping
// near the lip moves nothing but the disc's centre). The line's crossing direction steers it only
// where the line crosses the ledge very obliquely: from 50 deg off the downhill (none) to 75 deg
// (all), so a river drawn nearly along a ledge still pours off it the way it runs.
static constexpr double FACE_DISC_M = 1.5, FACE_DIFF_M = 0.5, FACE_GRID_M = 0.5;
// The summed drop (fall_facing's return) under which the ground round a held pen counts as flat and
// its carried flow keeps the pen's heading (card fall-pool): four samples at FACE_SLOPE's worth.
static constexpr double FLOW_FACE_DROP_M = 4.0 * FACE_SLOPE * FACE_DIFF_M;

/// The facing (unit XZ) of a fall at (cx, cz) whose line crosses the lip along unit (lx, lz), on the
/// ground `H0` before the water carves it. The downhill gradient summed over the disc (steep cells
/// weigh most, so the face itself decides, not the flat above and below it); the line's direction
/// where the ground is flat there, or where the downhill points back up the line. With `oblique`
/// false the line never steers it (the held flow past a pen, fall_flow_extend). Returns the summed
/// drop the downhill was read from (weighted metres over FACE_DIFF_M; 0 when flat).
double fall_facing(const Grid &g, const float *H0, double cx, double cz, double hw, double lx, double lz,
		double &fx, double &fz, bool oblique) {
	fx = lx;
	fz = lz;
	const double rad = std::max(FACE_DISC_M, hw);
	const int span = int(std::ceil(rad / FACE_GRID_M));
	// The lattice is anchored to world multiples of FACE_GRID_M, so a sample point never slides.
	const double ox = std::floor(cx / FACE_GRID_M + 0.5) * FACE_GRID_M;
	const double oz = std::floor(cz / FACE_GRID_M + 0.5) * FACE_GRID_M;
	double gx = 0.0, gz = 0.0;
	for (int i = -span; i <= span; i++) {
		for (int j = -span; j <= span; j++) {
			const double px = ox + i * FACE_GRID_M, pz = oz + j * FACE_GRID_M;
			const double r = std::sqrt((px - cx) * (px - cx) + (pz - cz) * (pz - cz));
			if (r > rad) {
				continue;
			}
			// A soft rim (weight 1 inside, falling to 0 over the last grid step) so a sample entering
			// or leaving the disc as its centre moves never tips the sum.
			const double w = std::clamp((rad - r) / FACE_GRID_M, 0.0, 1.0);
			const double h = FACE_DIFF_M * 0.5;
			gx += w * (double(g.bilinear(H0, px + h, pz)) - double(g.bilinear(H0, px - h, pz)));
			gz += w * (double(g.bilinear(H0, px, pz + h)) - double(g.bilinear(H0, px, pz - h)));
		}
	}
	const double len = std::sqrt(gx * gx + gz * gz);
	if (len < 1e-6) {
		return 0.0;
	}
	const double dx = -gx / len, dz = -gz / len;
	const double c = dx * lx + dz * lz;
	if (c <= 0.0) {
		return 0.0;
	}
	// The blend runs on the cosine (no libm trigonometry in the derive, terra_math.h): weight 0 at
	// cos FACE_OBLIQUE_DEG or closer, 1 at cos (FACE_OBLIQUE_DEG + FACE_BLEND_DEG) = cos 75 or wider.
	constexpr double C0 = 0.64278760968653933, C1 = 0.25881904510252074;
	const double u = oblique ? std::clamp((C0 - c) / (C0 - C1), 0.0, 1.0) : 0.0;
	const double bx = dx + (lx - dx) * u, bz = dz + (lz - dz) * u;
	const double bl = std::sqrt(bx * bx + bz * bz);
	fx = bx / bl;
	fz = bz / bl;
	return len;
}

static bool river_line(const Prim &pr, River &r) {
	const bool drawn = pr.type == KIND_RIVER_DRAWN;
	const size_t head = drawn ? 3 : 2;
	if (pr.d.size() < head + 4) {
		return false;
	}
	r.id = pr.id;
	r.hw = pr.d[0] * 0.5;
	r.depth = pr.d[1];
	// d[2], the drawn river's old flow slot (1, 0 or -1 in saved maps: read by nothing, the drawn
	// order is the flow), holds AHEAD_TAG less the look-ahead's reach on a held frame's data only
	// (River::ahead, card held-today; TerraWaterLive.AHEAD_M).
	r.anchored = drawn;
	r.ahead = drawn && pr.d[2] <= AHEAD_TAG ? std::min(double(AHEAD_TAG - pr.d[2]), 2.0 * GAP_M) : 0.0;
	const float *pts = pr.d.data() + head;
	int count = int((pr.d.size() - head) / 2);
	std::vector<float> fit;
	if (drawn && river_profile_on()) {
		// Spike river-profile: the short symmetric smoothing, no conditioner windows or lips, and no
		// look-ahead (the world follows the stroke, nothing past it).
		r.ahead = 0.0;
		r.raw.assign(pts, pts + count * 2);
		fit = profile_condition(pts, count);
		r.drawn = resample(fit.data(), int(fit.size() / 2), RIVER_DS);
		return r.drawn.n() >= 2;
	}
	if (drawn) {
		r.raw.assign(pts, pts + count * 2);
		fit = condition_window(pts, count, r.hw);
		pts = fit.data();
		count = int(fit.size() / 2);
	}
	std::vector<float> smooth = chaikin(pts, count, 3);
	r.drawn = resample(smooth.data(), int(smooth.size() / 2), RIVER_DS);
	return r.drawn.n() >= 2;
}

Line river_course(const Prim &p) {
	River r;
	river_line(p, r);
	return r.drawn;
}

void water_geometry(Water &w, const std::vector<const Prim *> &rivers, const std::vector<const Prim *> &ponds,
		const Grid &g, Water *old) {
	w.ponds.clear();
	w.rivers.clear();
	for (const Prim *pr : ponds) {
		if (pr->type == KIND_POND_CAPS) {
			if (pr->d.size() < 6) {
				continue;
			}
			Pond p;
			p.id = pr->id;
			p.depth = pr->d[0];
			Pond *was = nullptr;
			for (size_t i = 0; old && i < old->ponds.size(); i++) {
				was = old->ponds[i].id == pr->id ? &old->ponds[i] : was;
			}
			auto t0 = std::chrono::steady_clock::now();
			build_caps_pond(p, *pr, was);
			auto t1 = std::chrono::steady_clock::now();
			if (p.rx.empty()) {
				continue; // every dab erased: no water, and no rim to hold a level
			}
			double x0 = 1e30, z0 = 1e30, x1 = -1e30, z1 = -1e30;
			for (size_t k = 0; k + 4 < p.caps.size(); k += 5) {
				double r = std::abs(double(p.caps[k + 4]));
				x0 = std::min(x0, std::min(p.caps[k], p.caps[k + 2]) - r);
				x1 = std::max(x1, std::max(p.caps[k], p.caps[k + 2]) + r);
				z0 = std::min(z0, std::min(p.caps[k + 1], p.caps[k + 3]) - r);
				z1 = std::max(z1, std::max(p.caps[k + 1], p.caps[k + 3]) + r);
			}
			p.sample_rect = g.rect_world(x0, z0, x1, z1);
			p.rect = g.rect_world(x0 - POND_REACH, z0 - POND_REACH, x1 + POND_REACH, z1 + POND_REACH);
			if (was && p.kept_dabs > 0 && !was->sd.empty()) {
				caps_raster_update(p, *was, g);
			} else {
				caps_raster_full(p, g);
			}
			auto t2 = std::chrono::steady_clock::now();
			p.build_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
			p.raster_us = std::chrono::duration<double, std::micro>(t2 - t1).count();
			w.ponds.push_back(std::move(p));
			continue;
		}
		if (pr->d.size() < 7) {
			continue;
		}
		Pond p;
		p.id = pr->id;
		p.depth = pr->d[0];
		// The outline rounded as a closed loop (Chaikin, 3 passes), so no corner shows in the basin.
		std::vector<float> loop(pr->d.begin() + 1, pr->d.end());
		for (int it = 0; it < 3; it++) {
			int n = int(loop.size() / 2);
			std::vector<float> next;
			for (int k = 0; k < n; k++) {
				int q = (k + 1) % n;
				next.push_back(0.75f * loop[2 * k] + 0.25f * loop[2 * q]);
				next.push_back(0.75f * loop[2 * k + 1] + 0.25f * loop[2 * q + 1]);
				next.push_back(0.25f * loop[2 * k] + 0.75f * loop[2 * q]);
				next.push_back(0.25f * loop[2 * k + 1] + 0.75f * loop[2 * q + 1]);
			}
			loop.swap(next);
		}
		std::vector<float> closed(loop);
		closed.push_back(loop[0]);
		closed.push_back(loop[1]);
		Line o = resample(closed.data(), int(closed.size() / 2), 0.5);
		p.ox.assign(o.x.begin(), o.x.end() - 1);
		p.oz.assign(o.z.begin(), o.z.end() - 1);
		double x0, z0, x1, z1;
		pond_box(p, x0, z0, x1, z1);
		p.sample_rect = g.rect_world(x0, z0, x1, z1);
		p.rect = g.rect_world(x0 - POND_REACH, z0 - POND_REACH, x1 + POND_REACH, z1 + POND_REACH);
		w.ponds.push_back(p);
	}
	for (const Prim *pr : rivers) {
		River r;
		if (!river_line(*pr, r)) {
			continue;
		}
		double x0, z0, x1, z1;
		r.drawn.bounds(x0, z0, x1, z1);
		double reach = r.hw + BANK_REACH;
		// The solve also reads the ground GAP_M / 2 on past each end (gap_lead: a source in a gap needs
		// its rim behind the press).
		// A held frame's look-ahead reads further past the tip (River::ahead).
		const double lead = std::max(GAP_M * 0.5, r.ahead > 0.0 ? FLOW_AHEAD_M : 0.0);
		r.sample_rect = g.rect_world(x0 - lead, z0 - lead, x1 + lead, z1 + lead);
		r.rect = g.rect_world(x0 - reach, z0 - reach, x1 + reach, z1 + reach);
		r.l = r.drawn;
		r.rx = r.drawn.x; // the topology and the solve read H0 at the line's points and leads only
		r.rz = r.drawn.z;
		for (bool tail : { false, true }) {
			std::vector<double> lx, lz;
			gap_lead(r.drawn, tail, lx, lz, tail ? r.ahead : 0.0, tail && r.ahead > 0.0 ? AHEAD_BACK_M : 1.0);
			r.rx.insert(r.rx.end(), lx.begin(), lx.end());
			r.rz.insert(r.rz.end(), lz.begin(), lz.end());
		}
		w.rivers.push_back(r);
	}
}

static void held_face_lip(River &r, const Grid &g, const float *H0, int &last, double &lip, double &foot);

/// The held front (set_held_hold, card fall-combine): once a fall's flow extension has carried the
/// held line to some arc, every later held frame's line reaches at least that far, carried on along
/// the look-ahead, so the water down the face and over its foot never pulls back as the pen nears the
/// foot or the lead turns. True when it carried the line on (River::flow_extended, no face cut).
static bool hold_front(River &r, const Grid &g, const float *H0) {
	Line &d = r.drawn;
	const int n = d.n();
	const double floor_s = g_hold_front.load();
	if (!g_hold_on.load() || n < 2 || floor_s <= d.s[n - 1] + 1e-9) {
		return false;
	}
	std::vector<double> ax, az;
	gap_lead(d, true, ax, az, floor_s - d.s[n - 1] + RIVER_DS, AHEAD_BACK_M);
	const int need = std::min(int(ax.size()), int(std::ceil((floor_s - d.s[n - 1]) / RIVER_DS - 1e-9)));
	if (need < 1) {
		return false;
	}
	const double s0 = d.s[n - 1];
	for (int k = 0; k < need; k++) {
		d.x.push_back(ax[k]);
		d.z.push_back(az[k]);
		d.s.push_back(s0 + RIVER_DS * (k + 1));
	}
	double x0, z0, x1, z1;
	d.bounds(x0, z0, x1, z1);
	const double rr = r.hw + BANK_REACH;
	r.rect = g.rect_world(x0 - rr, z0 - rr, x1 + rr, z1 + rr);
	r.flow_extended = true;
	r.face_held = false;
	return true;
}

/// Card fall-flow: carries a held line on past its pen along the look-ahead ground (River::ahead)
/// down the face ahead and FACE_FOOT_M over the level ground past its foot, so the held solve lands
/// the fall at its full height now. `foot` is the drawn foot's arc when the pen is already past it
/// (held_face_lip), else -1; with the pen not yet on the face, the face's lip must lie within
/// `reach` of it. False (nothing changed) when the look-ahead does not reach the foot's run.
/// The carried line is the straight look-ahead along the pen's heading (`lip`, the arc of the lip the
/// pen is already past or -1, is unused since card fall-face removed the view-aware lead); a stroke
/// that turns at the foot leaves it, so the water measured along the final stroke steps back a
/// little as the pen turns (card fall-final).
static bool fall_flow_extend(River &r, const Grid &g, const float *H0, double reach, double foot, double lip) {
	Line &d = r.drawn;
	const int n = d.n();
	std::vector<double> ax, az;
	gap_lead(d, true, ax, az, FLOW_AHEAD_M, AHEAD_BACK_M);
	const int m = int(ax.size()) + 1;
	if (m < 2) {
		return false;
	}
	// Card fall-pool: the carried water runs down the ledge (the ground's downhill round the pen,
	// fall_facing without the line's oblique steer), not on along the pen's heading: a stroke turning
	// on the face swung the straight lead with it, carving a pit 3 m past where the stroke went and
	// sliding the pool past its settled place and back (the c film, 1.7..2.0 s).
	{
		const double hx = (ax[0] - d.x[n - 1]) / RIVER_DS, hz = (az[0] - d.z[n - 1]) / RIVER_DS;
		double fx, fz;
		const double drop = fall_facing(g, H0, d.x[n - 1], d.z[n - 1], r.hw, hx, hz, fx, fz, false);
		// Near-flat ground round the pen (no face within the disc) keeps the pen's heading.
		if (drop < FLOW_FACE_DROP_M) {
			fx = hx;
			fz = hz;
		}
		for (int k = 0; k < m - 1; k++) {
			ax[k] = d.x[n - 1] + fx * RIVER_DS * (k + 1);
			az[k] = d.z[n - 1] + fz * RIVER_DS * (k + 1);
		}
	}
	std::vector<double> px(m), pz(m), ph(m);
	px[0] = d.x[n - 1];
	pz[0] = d.z[n - 1];
	for (int k = 1; k < m; k++) {
		px[k] = ax[k - 1];
		pz[k] = az[k - 1];
	}
	for (int k = 0; k < m; k++) {
		ph[k] = g.bilinear(H0, px[k], pz[k]);
	}
	constexpr double eps = 1e-9;
	auto steep = [&](int k) { return ph[k] - ph[k + 1] >= FACE_SLOPE * RIVER_DS - eps; };
	int end;
	if (foot >= 0.0) {
		end = int(std::ceil((foot + FACE_FOOT_M - d.s[n - 1]) / RIVER_DS - 1e-9));
	} else {
		int k = 0;
		if (!r.face_held) {
			while (k + 1 < m && !steep(k)) {
				k++;
			}
			if (k + 1 >= m || RIVER_DS * k > reach + eps) {
				return false;
			}
		}
		const int top = k;
		// The foot: the first point the ground over the next FACE_FOOT_M of lead falls less than
		// FACE_MIN_DROP_M from (a soft step mid-face is not a foot; measured on the c film's face).
		const int run = int(std::ceil(FACE_FOOT_M / RIVER_DS - 1e-9));
		while (k + run < m && ph[k] - ph[k + run] >= FACE_MIN_DROP_M - eps) {
			k++;
		}
		if (k + run >= m) {
			return false;
		}
		if (ph[top] - ph[k] < FACE_MIN_DROP_M - eps && !r.face_held) {
			return false;
		}
		end = k + int(std::ceil(FACE_FOOT_M / RIVER_DS - 1e-9));
	}
	if (end >= m || end < 1) {
		return end < 1;
	}
	const double s0 = d.s[n - 1];
	if (g_hold_on.load()) {
		g_hold_front.store(std::max(g_hold_front.load(), s0 + RIVER_DS * end));
	}
	for (int k = 1; k <= end; k++) {
		d.x.push_back(px[k]);
		d.z.push_back(pz[k]);
		d.s.push_back(s0 + RIVER_DS * k);
	}
	double x0, z0, x1, z1;
	d.bounds(x0, z0, x1, z1);
	const double rr = r.hw + BANK_REACH;
	r.rect = g.rect_world(x0 - rr, z0 - rr, x1 + rr, z1 + rr);
	r.flow_extended = true;
	return true;
}

/// The arc of a held line's lip when the pen is within the channel's half width before a falling
/// face (the first step past the tip that falls at FACE_SLOPE or more, with the ground FACE_PEEK_M
/// past it FACE_MIN_DROP_M or more below the tip), or -1 when there is none.
static double lip_ahead(const River &r, const Grid &g, const float *H0) {
	const Line &d = r.drawn;
	const int n = d.n();
	std::vector<double> ax, az;
	gap_lead(d, true, ax, az, r.hw + FACE_PEEK_M, AHEAD_BACK_M);
	if (ax.empty()) {
		return -1.0;
	}
	constexpr double eps = 1e-9;
	const double tip = g.bilinear(H0, d.x[n - 1], d.z[n - 1]);
	if (tip - double(g.bilinear(H0, ax.back(), az.back())) < FACE_MIN_DROP_M - eps) {
		return -1.0;
	}
	double prev = tip;
	const int reach = std::min(int(ax.size()), int(std::floor(r.hw / RIVER_DS + 1e-9)));
	for (int j = 0; j < reach; j++) {
		const double gj = g.bilinear(H0, ax[j], az[j]);
		if (prev - gj >= FACE_SLOPE * RIVER_DS - eps) {
			return d.s[n - 1] + RIVER_DS * j;
		}
		prev = gj;
	}
	return -1.0;
}

/// A held frame's river (River::ahead) whose pen is on a falling face (FACE_*, terra_stages.h):
/// `r.drawn` ends at the face's lip instead, so the held solve shows no fall foot or pool at an
/// in-between bottom; the fall lands once the pen is at the foot. Sets River::face_held.
/// The held end is then cut back by the channel's half width from the lip, and so is a pen within
/// that of a lip (lip_ahead): the channel's round end reaches hw past its last point, and over the
/// face it stood the upper level's water over the lower ground (card water-draw-polish, the teal
/// ring at the lip before the fall landed). Nothing of the held river crosses the lip until the
/// fall is decided.
static void held_face(River &r, const Grid &g, const float *H0) {
	r.face_held = false;
	r.flow_extended = false;
	Line &d = r.drawn;
	const int n = d.n();
	if (!r.anchored || r.ahead <= 0.0 || n < 3) {
		return;
	}
	int last = n - 1;
	double lip = -1.0, foot = -1.0;
	held_face_lip(r, g, H0, last, lip, foot);
	// Card fall-flow: decide the fall from the look-ahead ground (the pen within hw of the lip or on
	// the face) instead of cutting at the lip; the cut below is the fallback before that.
	if (fall_flow_extend(r, g, H0, r.hw, foot, lip)) {
		r.face_held = false;
		hold_front(r, g, H0);
		return;
	}
	if (hold_front(r, g, H0)) {
		return;
	}
	if (lip < 0.0) {
		lip = lip_ahead(r, g, H0);
	}
	if (lip >= 0.0) {
		while (last > 1 && d.s[last] > lip - r.hw + 1e-9) {
			last--;
		}
	}
	if (last < n - 1) {
		d.x.resize(last + 1);
		d.z.resize(last + 1);
		d.s.resize(last + 1);
	}
}

/// held_face's face test: with the pen on a falling face, `last` the face's lip point, `lip` its
/// arc, and River::face_held set; else nothing changes.
static void held_face_lip(River &r, const Grid &g, const float *H0, int &last, double &lip, double &foot) {
	Line &d = r.drawn;
	const int n = d.n();
	auto ground = [&](int k) { return double(g.bilinear(H0, d.x[k], d.z[k])); };
	// Still falling past the tip: the ground FACE_PEEK_M on is that much lower again.
	std::vector<double> ax, az;
	gap_lead(d, true, ax, az, FACE_PEEK_M, AHEAD_BACK_M);
	if (ax.empty()) {
		return;
	}
	const double tip = ground(n - 1);
	const double peek = RIVER_DS * double(ax.size());
	constexpr double eps = 1e-9; // LEVEL_EPS (declared further down)
	auto steep = [&](int k) { return ground(k - 1) - ground(k) >= FACE_SLOPE * (d.s[k] - d.s[k - 1]) - eps; };
	// Past the face's foot by less than FACE_FOOT_M (the ground ahead level): back over the foot's
	// level ground to the face's bottom. FACE_FOOT_M of it means the pen is at the foot: no cut.
	int q = n - 1;
	if (tip - double(g.bilinear(H0, ax.back(), az.back())) < FACE_SLOPE * peek - eps) {
		while (q > 0 && !steep(q)) {
			if (d.s[n - 1] - d.s[q - 1] > FACE_FOOT_M) {
				return;
			}
			q--;
		}
	}
	// The face behind it: back while each step rises at FACE_SLOPE or more.
	int p = q;
	while (p > 0 && steep(p)) {
		p--;
	}
	if (p < 1 || d.s[q] - d.s[p] > FACE_MAX_M || ground(p) - tip < FACE_MIN_DROP_M - eps) {
		return;
	}
	last = p;
	lip = d.s[p];
	foot = q < n - 1 ? d.s[q] : -1.0;
	r.face_held = true;
}

/// Sets each river's downstream line, finds every receiver and the solve order (receivers first).
/// A drawn river (kind 18) flows in its drawn order, always (card river-direction, board item 171,
/// rule 1): the press is the source, held or settled, so a stroke from low ground up into high is
/// carved through at its source's level (the running minimum) and one from high down to low falls.
/// This replaced the flip of a river drawn uphill, its stored flow sign and its held special case
/// (cards water-data-model, live-fall-steady). A generator's course (kind 4) drawn uphill (by H0 at
/// its ends) is still flipped.
/// Card fall-curtain (board: "the falls are still rotating with the cursor"): the painted curtain,
/// the carve and the water down a face all follow the river's downstream line (fall_level along its
/// arc), and a drawn line crosses a face the way the pen went, so a stroke turning on the face drew
/// its curtain diagonally and turned it with the pen (52 deg over the c film's walk, max 7.5 deg per
/// send, while the fall record's facing held 90). Each face a drawn river (kind 18) falls down is
/// redrawn as a straight run from its lip down the ledge (fall_facing at the lip, the line's approach
/// over FALL_FACING_M steering only an oblique crossing) to the drop's foot; from there the line
/// rejoins the stroke at its nearest point past the stroke's own foot, so the river bends in the pool
/// below the fall, not on the face. The lip and the approach are behind the pen once it is on the
/// face, so the run holds still while the pen turns. A face the stroke climbs out of again within
/// GAP_M (a gap the fill bridges, read on past a held pen over its look-ahead) is left as drawn.
/// Card fall-curtain2: only a fall is straightened, the drop the fall code calls one (FALL_MIN or more
/// down the ledge, and CHUTE_MAX_M or more or as steep as STEEP_STEP_SLOPE over STEEP_STEP_WINDOW_M):
/// a chute's ramp, a held frame cut at the lip (face_held) and a stroke that ends on its face (no foot
/// yet: the release keeps the line the author drew) keep their line.
static void straighten_faces(River &r, const Grid &g, const float *H0) {
	const Line &l = r.l;
	const int n = l.n();
	if (!r.anchored || r.face_held || n < 3) {
		return;
	}
	constexpr double eps = 1e-9;
	auto ground = [&](double x, double z) { return double(g.bilinear(H0, x, z)); };
	auto gk = [&](int k) { return ground(l.x[k], l.z[k]); };
	// The first point of the stroke FACE_FOOT_M of arc past point k (or its end).
	auto ahead = [&](int k) {
		int j = k;
		while (j < n - 1 && l.s[j] - l.s[k] < FACE_FOOT_M - eps) {
			j++;
		}
		return j;
	};
	const int foot_steps = int(std::ceil(FACE_FOOT_M / RIVER_DS - eps));
	const int max_steps = int(std::ceil(2.0 * FACE_MAX_M / RIVER_DS - eps));
	std::vector<double> ox, oz;
	bool changed = false;
	int k = 0;
	while (k < n) {
		ox.push_back(l.x[k]);
		oz.push_back(l.z[k]);
		if (k + 1 >= n || gk(k) - gk(k + 1) < FACE_SLOPE * (l.s[k + 1] - l.s[k]) - eps) {
			k++;
			continue;
		}
		const int p = k;
		const double px = l.x[p], pz = l.z[p], top = gk(p);
		// The stroke's own foot: the first point past which FACE_FOOT_M more of it falls less than
		// FACE_MIN_DROP_M.
		int q = p + 1;
		while (q < n - 1 && gk(q) - gk(ahead(q)) >= FACE_MIN_DROP_M - eps) {
			q++;
		}
		const double drop = top - gk(q);
		bool gap = false;
		for (int j = q; j < n && l.s[j] - l.s[q] <= GAP_M + eps; j++) {
			gap = gap || gk(j) > top - 0.5 * drop;
		}
		// A held frame's gap fill reads r.ahead past the pen along the line's end: a far rim there is
		// the fill's too.
		const double left = GAP_M - (l.s[n - 1] - l.s[q]);
		if (!gap && r.ahead > 0.0 && left > 0.0) {
			int b = n - 1;
			while (b > 0 && l.s[n - 1] - l.s[b] < AHEAD_BACK_M - eps) {
				b--;
			}
			const double ex = l.x[n - 1] - l.x[b], ez = l.z[n - 1] - l.z[b];
			const double el = std::sqrt(ex * ex + ez * ez);
			for (double t = RIVER_DS; el > eps && t <= std::min(left, r.ahead) + eps; t += RIVER_DS) {
				gap = gap || ground(l.x[n - 1] + ex / el * t, l.z[n - 1] + ez / el * t) > top - 0.5 * drop;
			}
		}
		if (q >= n - 1 || drop < FACE_MIN_DROP_M - eps || l.s[q] - l.s[p] > 2.0 * FACE_MAX_M || gap) {
			k++;
			continue;
		}
		int a = p;
		while (a > 0 && l.s[p] - l.s[a] < FALL_FACING_M - eps) {
			a--;
		}
		double lx = a < p ? px - l.x[a] : l.x[p + 1] - px, lz = a < p ? pz - l.z[a] : l.z[p + 1] - pz;
		const double ll = std::sqrt(lx * lx + lz * lz);
		if (ll < eps) {
			k++;
			continue;
		}
		double fx, fz;
		fall_facing(g, H0, px, pz, r.hw, lx / ll, lz / ll, fx, fz);
		auto ray = [&](int m) { return ground(px + fx * RIVER_DS * m, pz + fz * RIVER_DS * m); };
		int m = 1;
		while (m < max_steps && ray(m) - ray(m + foot_steps) >= FACE_MIN_DROP_M - eps) {
			m++;
		}
		const double ledge = top - ray(m);
		const int win = std::max(1, int(std::floor(STEEP_STEP_WINDOW_M / RIVER_DS + 0.5)));
		double steep = 0.0;
		for (int i = 0; i < m; i++) {
			steep = std::max(steep, (ray(i) - ray(i + win)) / (win * RIVER_DS));
		}
		if (m >= max_steps || ledge < FALL_MIN - eps || (ledge < CHUTE_MAX_M - eps && steep < STEEP_STEP_SLOPE - eps)) {
			k++;
			continue;
		}
		// The painted curtain runs the carve's fall profile past the lip (fall_level's run, the
		// painter's WaterCarve.fall_foot), longer than the ground's own face; the run goes on straight
		// over it and the channel's half width, so the bend to the stroke starts in the pool.
		double run = 0.0;
		fall_level(0.0, top, ray(m), r.depth, &run);
		m = std::max(m, int(std::ceil((run + r.hw) / RIVER_DS - eps)));
		const double footx = px + fx * RIVER_DS * m, footz = pz + fz * RIVER_DS * m;
		for (int i = 1; i <= m; i++) {
			ox.push_back(px + fx * RIVER_DS * i);
			oz.push_back(pz + fz * RIVER_DS * i);
		}
		// Rejoin the stroke at its nearest point at or past its own foot, across the pool.
		int j = q;
		double best = 1e30;
		for (int i = q; i < n; i++) {
			const double dd = (l.x[i] - footx) * (l.x[i] - footx) + (l.z[i] - footz) * (l.z[i] - footz);
			if (dd < best) {
				best = dd;
				j = i;
			}
		}
		const int c = int(std::floor(std::sqrt(best) / RIVER_DS + 0.5));
		for (int i = 1; i < c; i++) {
			const double u = double(i) / c;
			ox.push_back(footx + (l.x[j] - footx) * u);
			oz.push_back(footz + (l.z[j] - footz) * u);
		}
		changed = true;
		k = j;
		if (c < 1) {
			k = j + 1; // the foot sits on the stroke's point j: it stands in for it
		}
	}
	if (!changed) {
		return;
	}
	Line out;
	out.x = ox;
	out.z = oz;
	out.s.assign(ox.size(), 0.0);
	for (size_t i = 1; i < ox.size(); i++) {
		out.s[i] = out.s[i - 1] + std::sqrt((ox[i] - ox[i - 1]) * (ox[i] - ox[i - 1]) + (oz[i] - oz[i - 1]) * (oz[i] - oz[i - 1]));
	}
	r.l = out;
	r.rx.insert(r.rx.end(), ox.begin(), ox.end());
	r.rz.insert(r.rz.end(), oz.begin(), oz.end());
	double x0, z0, x1, z1;
	r.l.bounds(x0, z0, x1, z1);
	const double rr = r.hw + BANK_REACH;
	const Rect a = g.rect_world(x0 - rr, z0 - rr, x1 + rr, z1 + rr);
	r.rect = { std::min(r.rect.x0, a.x0), std::min(r.rect.y0, a.y0), std::max(r.rect.x1, a.x1),
		std::max(r.rect.y1, a.y1) };
	const double lead = GAP_M * 0.5;
	const Rect b = g.rect_world(x0 - lead, z0 - lead, x1 + lead, z1 + lead);
	r.sample_rect = { std::min(r.sample_rect.x0, b.x0), std::min(r.sample_rect.y0, b.y0),
		std::max(r.sample_rect.x1, b.x1), std::max(r.sample_rect.y1, b.y1) };
}

/// Card fall-slide (board 189, "still quite a bit of jitter around the falls"): the conditioner fits
/// each point over a window of COND_WIN samples either side and the stations every COND_STATION_M, so
/// the pen's points past a lip re-shaped the line above it: on the c film the pen turns west on the
/// face and the lip slid 0.64 -> -0.41 -> -0.27 m in x (1.06 m, up to 0.17 m per send) while it drew,
/// carrying the whole fall sideways. A drawn river (kind 18) whose pen has crossed the lip of a fall
/// is conditioned in pieces split at each such lip, so the line up to a lip reads only the pen's
/// points before it and holds still once the pen is past, held or settled alike (the derive stays
/// stateless: the release lands where the held frames showed). A lip is found on the pen's own points
/// resampled every RIVER_DS from the press (a prefix's samples never move): a step falling FACE_SLOPE
/// or more whose face, straight on down the ledge (fall_facing) while the ground FACE_FOOT_M on falls
/// FACE_MIN_DROP_M or more, drops FALL_MIN or more, and CHUTE_MAX_M or more or as steep as
/// STEEP_STEP_SLOPE (straighten_faces' fall, not a chute). Each piece past one starts at its lip;
/// straighten_faces then redraws the face.
static void split_at_lip(River &r, const Grid &g, const float *H0) {
	if (!r.anchored || r.raw.size() < 8) {
		return;
	}
	const int count = int(r.raw.size() / 2);
	const Line s = resample(r.raw.data(), count, RIVER_DS);
	const int n = s.n();
	constexpr double eps = 1e-9;
	auto ground = [&](double x, double z) { return double(g.bilinear(H0, x, z)); };
	const int win = std::max(1, int(std::floor(STEEP_STEP_WINDOW_M / RIVER_DS + 0.5)));
	const int reach = int(std::ceil(2.0 * FACE_MAX_M / RIVER_DS - eps));
	const int foot_steps = int(std::ceil(FACE_FOOT_M / RIVER_DS - eps));
	std::vector<int> lips;
	// The hit test reads what the split read (River::rx): the pen's samples and each ray walked.
	r.rx.insert(r.rx.end(), s.x.begin(), s.x.end());
	r.rz.insert(r.rz.end(), s.z.begin(), s.z.end());
	for (int i = 1; i + 1 < n; i++) {
		const double top = ground(s.x[i], s.z[i]);
		if (top - ground(s.x[i + 1], s.z[i + 1]) < FACE_SLOPE * RIVER_DS - eps) {
			continue;
		}
		// Down the ledge (fall_facing, as straighten_faces runs the face), not along the pen: a pen
		// crossing the lip obliquely walks the face at a slant that reads as a chute.
		double dx, dz;
		fall_facing(g, H0, s.x[i], s.z[i], r.hw, (s.x[i + 1] - s.x[i]) / RIVER_DS, (s.z[i + 1] - s.z[i]) / RIVER_DS, dx, dz);
		// The face runs on while the ground FACE_FOOT_M further falls FACE_MIN_DROP_M or more
		// (straighten_faces' ledge), so a drop further on is not this step's.
		auto ray = [&](int m) {
			const double x = s.x[i] + dx * RIVER_DS * m, z = s.z[i] + dz * RIVER_DS * m;
			r.rx.push_back(x);
			r.rz.push_back(z);
			return ground(x, z);
		};
		int m = 1;
		while (m < reach && ray(m) - ray(m + foot_steps) >= FACE_MIN_DROP_M - eps) {
			m++;
		}
		double steep = 0.0;
		for (int j = 0; j < m; j++) {
			steep = std::max(steep, (ray(j) - ray(j + win)) / (win * RIVER_DS));
		}
		const double ledge = top - ray(m);
		// A face the pen climbs out of again within GAP_M of its foot is a gap the fill bridges, as
		// straighten_faces leaves it: no split.
		bool gap = false;
		for (int j = i + 1; j < n && s.s[j] - s.s[i] <= RIVER_DS * m + GAP_M + eps; j++) {
			gap = gap || (s.s[j] - s.s[i] >= RIVER_DS * m - eps && ground(s.x[j], s.z[j]) > top - 0.5 * ledge);
		}
		if (!gap && m < reach && ledge >= FALL_MIN - eps && (ledge >= CHUTE_MAX_M - eps || steep >= STEEP_STEP_SLOPE - eps)) {
			lips.push_back(i);
			i += m; // the next fall starts past this one's face
		}
	}
	{
		double x0 = 1e30, z0 = 1e30, x1 = -1e30, z1 = -1e30;
		for (size_t q = 0; q < r.rx.size(); q++) {
			x0 = std::min(x0, r.rx[q]);
			x1 = std::max(x1, r.rx[q]);
			z0 = std::min(z0, r.rz[q]);
			z1 = std::max(z1, r.rz[q]);
		}
		const Rect b = g.rect_world(x0, z0, x1, z1);
		r.sample_rect = { std::min(r.sample_rect.x0, b.x0), std::min(r.sample_rect.y0, b.y0),
			std::max(r.sample_rect.x1, b.x1), std::max(r.sample_rect.y1, b.y1) };
	}
	if (lips.empty()) {
		return;
	}
	// Pieces of the pen's points split at each lip: each ends on the lip and the next starts on it.
	std::vector<std::vector<float>> pieces(1);
	double arc = 0.0;
	size_t next = 0;
	for (int k = 0; k < count; k++) {
		if (k > 0) {
			arc += std::hypot(double(r.raw[2 * k]) - r.raw[2 * k - 2], double(r.raw[2 * k + 1]) - r.raw[2 * k - 1]);
		}
		while (next < lips.size() && arc >= s.s[lips[next]] - 1e-6) {
			const float lx = float(s.x[lips[next]]), lz = float(s.z[lips[next]]);
			pieces.back().push_back(lx);
			pieces.back().push_back(lz);
			pieces.push_back({ lx, lz });
			next++;
		}
		const std::vector<float> &cur = pieces.back();
		if (cur.empty() ||
				std::hypot(double(r.raw[2 * k]) - cur[cur.size() - 2], double(r.raw[2 * k + 1]) - cur[cur.size() - 1]) > 1e-4) {
			pieces.back().push_back(r.raw[2 * k]);
			pieces.back().push_back(r.raw[2 * k + 1]);
		}
	}
	std::vector<float> line;
	for (const std::vector<float> &p : pieces) {
		if (p.size() < 4) {
			continue; // a lip on the press or the tip: nothing to split
		}
		const std::vector<float> fit = condition_window(p.data(), int(p.size() / 2), r.hw);
		const std::vector<float> c = chaikin(fit.data(), int(fit.size() / 2), 3);
		line.insert(line.end(), c.begin() + (line.empty() ? 0 : 2), c.end());
	}
	if (line.size() < 4) {
		return;
	}
	r.drawn = resample(line.data(), int(line.size() / 2), RIVER_DS);
	r.rx.insert(r.rx.end(), r.drawn.x.begin(), r.drawn.x.end());
	r.rz.insert(r.rz.end(), r.drawn.z.begin(), r.drawn.z.end());
	double x0, z0, x1, z1;
	r.drawn.bounds(x0, z0, x1, z1);
	const double rr = r.hw + BANK_REACH;
	const Rect ra = g.rect_world(x0 - rr, z0 - rr, x1 + rr, z1 + rr);
	r.rect = { std::min(r.rect.x0, ra.x0), std::min(r.rect.y0, ra.y0), std::max(r.rect.x1, ra.x1),
		std::max(r.rect.y1, ra.y1) };
}

void water_topology(Water &w, const Grid &g, const float *H0) {
	for (River &r : w.rivers) {
		const bool profile = r.anchored && river_profile_on();
		if (!profile) {
			split_at_lip(r, g, H0);
			held_face(r, g, H0);
		}
		const Line &d = r.drawn;
		r.l = d;
		r.flipped = false;
		if (!r.anchored) {
			float a = g.bilinear(H0, d.x[0], d.z[0]);
			float b = g.bilinear(H0, d.x[d.n() - 1], d.z[d.n() - 1]);
			r.flipped = b > a;
		}
		if (r.flipped) {
			std::reverse(r.l.x.begin(), r.l.x.end());
			std::reverse(r.l.z.begin(), r.l.z.end());
			double total = d.s.back();
			for (int k = 0; k < r.l.n(); k++) {
				r.l.s[k] = total - d.s[d.n() - 1 - k];
			}
		}
		if (!profile) {
			straighten_faces(r, g, H0);
		} else {
			profile_shape(r, g, H0);
		}
		r.recv_river = -1;
		r.recv_pond = -1;
	}
	for (int i = 0; i < int(w.rivers.size()); i++) {
		River &r = w.rivers[i];
		double ex = r.l.x.back(), ez = r.l.z.back();
		for (int p = 0; p < int(w.ponds.size()); p++) {
			if (pond_sd(w.ponds[p], ex, ez) < 0.0) {
				r.recv_pond = p;
				break;
			}
		}
		if (r.recv_pond >= 0) {
			continue;
		}
		for (int j = 0; j < int(w.rivers.size()); j++) {
			if (j == i) {
				continue;
			}
			const River &o = w.rivers[j];
			double best = 1e30, t;
			for (int k = 0; k + 1 < o.l.n(); k++) {
				best = std::min(best, seg_d2(o.l, k, ex, ez, t));
			}
			if (best < o.hw * o.hw) {
				r.recv_river = j;
				break;
			}
		}
	}
	// Order: a river after its receiver; a cycle is cut where it closes.
	int n = int(w.rivers.size());
	std::vector<int> state(n, 0);
	w.order.clear();
	for (int i = 0; i < n; i++) {
		std::vector<int> chain;
		int c = i;
		while (c >= 0 && state[c] == 0) {
			state[c] = 1;
			chain.push_back(c);
			c = w.rivers[c].recv_river;
		}
		if (c >= 0 && state[c] == 1) {
			w.rivers[chain.back()].recv_river = -1; // the cycle closes here
		}
		for (int k = int(chain.size()) - 1; k >= 0; k--) {
			state[chain[k]] = 2;
			w.order.push_back(chain[k]);
		}
	}
}

/// The points of a pond's rim its solve reads: the outline closed and resampled every 0.25 m.
static Line pond_rim(const Pond &p) {
	if (!p.caps.empty()) {
		Line o;
		o.x = p.rx;
		o.z = p.rz;
		return o;
	}
	std::vector<float> closed;
	for (size_t k = 0; k < p.ox.size(); k++) {
		closed.push_back(float(p.ox[k]));
		closed.push_back(float(p.oz[k]));
	}
	closed.push_back(float(p.ox[0]));
	closed.push_back(float(p.oz[0]));
	return resample(closed.data(), int(closed.size() / 2), 0.25);
}

void solve_pond(Pond &p, const Grid &g, const float *H0) {
	double lo = 1e30;
	Line o = pond_rim(p);
	for (int k = 0; k < o.n(); k++) {
		lo = std::min(lo, double(g.bilinear(H0, o.x[k], o.z[k])));
	}
	p.level0 = float(lo - POND_FREEBOARD);
	p.level = p.level0;
}

// The conditioner's comparisons, as WaterConditioner (_EPS, and dead band and fall drop each
// less it).
static constexpr double LEVEL_EPS = 1e-9;

/// The nearest lattice level at or under x (WaterConditioner._lattice).
static double level_lattice(double x) {
	return std::floor(x / LEVEL_QUANTUM_M + 1e-6) * LEVEL_QUANTUM_M;
}

/// The sections of a level profile (card terraform-p2-reaches): `cut[i]` marks a fall-sized step
/// from point i to i + 1 (a pinned fall, a sharp drop of the running minimum, the join), which
/// bounds a section; `dead[i]` is the dead band of point i's section, its mean slope (the levels'
/// drop over its arc, the bounding steps left out) times REACH_TARGET_M within the band's limits.
static void section_bands(const std::vector<double> &lv, const std::vector<double> &s, std::vector<double> &dead,
		std::vector<char> &cut) {
	const int n = int(lv.size());
	dead.assign(n, REACH_DEAD_BAND_M);
	cut.assign(n, 0);
	int a = 0;
	for (int i = 0; i < n; i++) {
		bool bound = i + 1 < n && lv[i] - lv[i + 1] >= FALL_MIN - LEVEL_EPS;
		if (!bound && i + 1 < n) {
			continue;
		}
		cut[i] = bound ? 1 : 0;
		double arc = s[i] - s[a];
		double slope = arc > 0.0 ? (lv[a] - lv[i]) / arc : 0.0;
		double band = std::clamp(slope * REACH_TARGET_M, REACH_DEAD_BAND_M, REACH_DEAD_BAND_MAX_M);
		for (int q = a; q <= i; q++) {
			dead[q] = band;
		}
		a = i + 1;
	}
}

/// The dead band swept from the outlet upstream (WaterConditioner._sweep): a level within its
/// section's dead band above the final level below it drops onto it, never across a section's
/// bound, and not so as to make a fall of the step above out of a smaller one (the band is under
/// FALL_MIN, so the sweep makes riffles only).
static void sweep_levels(std::vector<double> &lv, const std::vector<double> &dead, const std::vector<char> &cut) {
	const double fall = FALL_MIN - LEVEL_EPS;
	for (int i = int(lv.size()) - 2; i >= 0; i--) {
		double gap = lv[i] - lv[i + 1];
		if (cut[i] || gap <= LEVEL_EPS || gap >= dead[i] - LEVEL_EPS) {
			continue;
		}
		double above = i > 0 ? lv[i - 1] - lv[i] : 0.0;
		if (i > 0 && above < fall && above + gap >= fall) {
			continue;
		}
		lv[i] = lv[i + 1];
	}
}

/// Every reach shorter than MIN_REACH_M merged into the neighbour it differs from least, the
/// upper dropping onto the lower, never across a section's bound, then the dead band swept again
/// (WaterConditioner._merge_short, without cuts). A merge may make a fall out of riffles or a
/// taller fall out of two, so where the slope steepens the steps group into fewer, taller ones.
static void merge_short_reaches(std::vector<double> &lv, const std::vector<double> &len,
		const std::vector<double> &dead, const std::vector<char> &cut) {
	const int n = int(lv.size());
	std::set<int> stuck;
	for (;;) {
		std::vector<std::pair<int, int>> spans;
		int first = 0;
		for (int i = 0; i < n; i++) {
			if (i == n - 1 || lv[i + 1] != lv[i]) {
				spans.push_back({ first, i });
				first = i + 1;
			}
		}
		int pick = -1;
		double shortest = 1e300;
		for (int j = 0; j < int(spans.size()); j++) {
			double length = 0.0;
			for (int i = spans[j].first; i <= spans[j].second; i++) {
				length += len[i];
			}
			if (spans.size() > 1 && length < MIN_REACH_M && length < shortest && !stuck.count(spans[j].first)) {
				pick = j;
				shortest = length;
			}
		}
		if (pick < 0) {
			return;
		}
		int best = -1;
		double best_step = 1e300;
		for (int nb : { pick + 1, pick - 1 }) {
			if (nb < 0 || nb >= int(spans.size())) {
				continue;
			}
			double step = std::abs(lv[spans[pick].first] - lv[spans[nb].first]);
			if (cut[spans[std::min(pick, nb)].second]) {
				continue;
			}
			if (step < best_step) {
				best = nb;
				best_step = step;
			}
		}
		if (best < 0) {
			stuck.insert(spans[pick].first);
			continue;
		}
		const std::pair<int, int> &upper = spans[std::min(pick, best)];
		const double to = lv[spans[std::max(pick, best)].first];
		for (int i = upper.first; i <= upper.second; i++) {
			lv[i] = to;
		}
		sweep_levels(lv, dead, cut);
		stuck.clear();
	}
}

// The drawn river's reach rule (card water-data-model, from the probe water-live-data's rule 1):
// causal from the end the author pressed on, so a held river that grows at its tip never moves a
// level more than 12 m behind it. The generators' course (kind 4) is never held and keeps the
// outlet sweep above. The anchored rule steps by the sweep's grammar (card water-data-model W1b; the
// reaches and low-falls tests run every ground as both kinds): a band under each reach's top, short
// reaches grouped into fewer, taller steps (chutes, falls), a fall with no riffle on its lip and a
// plunge pool under it; only the tip zone (TIP_M) is re-decided as the outlet sweep would, so an
// open river's last few metres may keep a step the sweep would have merged 25 m back. The press is
// the source (anchored_down), whichever way the ground runs (card river-direction: the drawn order is
// the flow; anchored_up, the outlet-first rule of a river drawn uphill, went with the flip). It reads
// `base`, the running minimum
// with the falls pinned (causal from the source: a sharp drop's face takes its foot's level within
// FALL_RUN and the cliff's run), and set each reach from the points on the pressed side of it, its
// own and, where it has no trailing arc, the ground LEAD_M ahead.

// A reach anchored at its top sinks under its bank by its band; on near-flat ground the band tapers
// with the slope, so a reach there stays brim full (the slope times this many metres). The outlet
// sweep's least dead band (REACH_DEAD_BAND_M) makes its reaches up to that band over the slope long:
// 50 m on a 1 % meadow, one calm reach. At 25 m (W1b) the taper cut a gentle river every 25 m, a
// riffle with a bank jog the sweep never makes (W1e: 1 % plane, a 0.35 m step 24 m down a 38 m line);
// at this length the taper only starts under 1 %, where the sweep's own reaches pass 50 m.
static constexpr double REACH_LONG_M = REACH_DEAD_BAND_M / 0.01;
// The trailing slope reads at most this much arc, and none if under the minimum.
static constexpr double TRAIL_M = REACH_TARGET_M;
static constexpr double TRAIL_MIN_M = 2.0;

/// The slope of `base` over the arc on the pressed side of point a (dir -1: the points before a,
/// +1: after), up to TRAIL_M and never across a fall-sized step; -1 under TRAIL_MIN_M of arc (the
/// head, a fall's foot: lead_slope reads those).
static double trail_slope(const std::vector<double> &base, const std::vector<double> &s, int a, int dir) {
	const int n = int(base.size());
	int p = a;
	for (;;) {
		int q = p + dir;
		if (q < 0 || q >= n || std::abs(s[q] - s[a]) > TRAIL_M ||
				std::abs(base[q] - base[p]) >= FALL_MIN - LEVEL_EPS) {
			break;
		}
		p = q;
	}
	double arc = std::abs(s[p] - s[a]);
	return arc >= TRAIL_MIN_M ? std::abs(base[p] - base[a]) / arc : -1.0;
}

// A reach with no trailing arc (the head, a fall's foot) reads the ground's slope this far ahead (a
// reach's least length): the course there has settled once the tip is a conditioner's tail past
// it, inside the hold's 12 m.
static constexpr double LEAD_M = MIN_REACH_M;
// The tip zone: a reach whose top lies within this of the line's end is still open to today's
// outlet rules (a short last group drops no lower than the end's ground; a short last reach merges
// into the one above it, the upper onto the lower), as the outlet sweep would make it. Behind it
// the anchored levels are final, so a held stroke never moves a level 12 m behind its tip (the
// 0.25 m profile puts the hold test's last checked point 11.75 m back).
static constexpr double TIP_M = 11.0;
// A short reach a fall or the open end cuts off takes the level above it while the drawn ground
// stands this much over that level (a lattice step; the freeboard is 0.15 m).
static constexpr double HOLD_M = 0.05;

/// The fall per metre of the unquantized ground `raw` (its running minimum) from point a over the
/// arc ahead, up to LEAD_M and never across a fall-sized step of `base`; 0 under TRAIL_MIN_M of arc.
static double lead_slope(const std::vector<double> &base, const std::vector<double> &raw, const std::vector<double> &s,
		int a) {
	const int n = int(base.size());
	double lo = raw[a];
	int p = a;
	while (p + 1 < n && s[p + 1] - s[a] <= LEAD_M && base[p] - base[p + 1] < FALL_MIN - LEVEL_EPS) {
		p++;
		lo = std::min(lo, raw[p]);
	}
	double arc = s[p] - s[a];
	return arc >= TRAIL_MIN_M ? std::max(raw[a] - lo, 0.0) / arc : 0.0;
}

/// Reaches built from the source down (drawn downhill). A reach starting at a stands its band
/// (today's dead band of its trailing slope, or of the ground ahead where it has none, tapered on
/// near-flat ground) under base[a], on the lattice, never under the receiver's level, and runs on
/// while the ground holds it (base at or over its level) and no fall-sized step comes. A reach
/// shorter than MIN_REACH_M that ends on a small step runs on as the reach the ground would start
/// there (today's merge, the upper dropping onto the lower), so on a steep even slope the steps
/// group into fewer, taller ones (chutes, falls) as the outlet sweep groups them. In the tip zone
/// (TIP_M) a short last group drops no lower than the end's ground, and a short last reach merges
/// into the one above it. `raw` is the ground under the course less the freeboard, unquantized.
static void anchored_down(std::vector<double> &lv, const std::vector<double> &s, const std::vector<double> &len,
		const std::vector<double> &raw, double recv) {
	const int n = int(lv.size());
	const std::vector<double> base(lv);
	auto cut = [&](int i) { return base[i] - base[i + 1] >= FALL_MIN - LEVEL_EPS; };
	auto level_at = [&](int a) {
		double slope = trail_slope(base, s, a, -1);
		slope = slope >= 0.0 ? slope : lead_slope(base, raw, s, a);
		double band = std::min(std::clamp(slope * REACH_TARGET_M, REACH_DEAD_BAND_M, REACH_DEAD_BAND_MAX_M),
				slope * REACH_LONG_M);
		double L = base[a] - LEVEL_QUANTUM_M * std::floor(std::max(band - LEVEL_EPS, 0.0) / LEVEL_QUANTUM_M);
		return std::isnan(recv) ? L : std::max(L, recv);
	};
	std::vector<int> starts;
	int a = 0;
	while (a < n) {
		starts.push_back(a);
		double L = level_at(a);
		int k = a;
		double length = len[a];
		for (;;) {
			while (k + 1 < n && !cut(k) && base[k + 1] >= L - LEVEL_EPS) {
				k++;
				length += len[k];
			}
			if (k + 1 >= n || cut(k) || length >= MIN_REACH_M) {
				break;
			}
			k++;
			length += len[k];
			double next = level_at(k);
			if (s[n - 1] - s[a] <= TIP_M) {
				next = std::max(next, base[n - 1]);
			}
			L = std::min(L, next);
		}
		// Short and cut off by a fall or the open end: it stands at the reach above's level while the
		// drawn ground holds that with HOLD_M to spare (the outlet sweep puts no riffle there: the lip's
		// reach, the outlet's, is brim full); else one under FALL_RUN above a fall is the fall's face,
		// at its foot's level (one tall fall, no riffle on its lip). A joined end is the merge's below.
		const bool at_fall = k + 1 < n && cut(k);
		if (a > 0 && length < MIN_REACH_M && !cut(a - 1) && ((k + 1 >= n && std::isnan(recv)) || at_fall)) {
			bool holds = true;
			for (int i = a; i <= k; i++) {
				holds = holds && raw[i] + RIVER_FREEBOARD - HOLD_M >= lv[a - 1] - LEVEL_EPS;
			}
			L = holds ? lv[a - 1] : (at_fall && s[k] - s[a] < FALL_RUN ? level_at(k + 1) : L);
		}
		for (int i = a; i <= k; i++) {
			lv[i] = L;
		}
		a = k + 1;
	}
	// A short joined last reach (not under a fall): the reach above drops onto it while that one's top
	// is in the tip zone (today's merge into the join).
	const int m = int(starts.size());
	if (m >= 2 && !std::isnan(recv)) {
		const int last = starts[m - 1], prev = starts[m - 2];
		if (s[n - 1] - s[last] < MIN_REACH_M && !cut(last - 1) && s[n - 1] - s[prev] <= TIP_M) {
			for (int i = prev; i < last; i++) {
				lv[i] = lv[last];
			}
		}
	}
	if (!std::isnan(recv)) {
		lv[n - 1] = recv;
	}
}

// A gap along the course narrower than GAP_M at its rims (the gap a Sculpt Tier outline leaves
// between two of its strokes, a ditch, a notch between two raised grounds) is FILLED before the
// running minimum (card river-direction, board item 171, rule 2): the river's ground there is raised
// to the gap's higher rim, so a river from a raised tier keeps the tier's level across the gap and
// the carve raises the ground beside its channel to match (River::fill, carve_rect), instead of
// taking the gap's floor as its level and trenching the rest of the tier (card fall-release,
// 2026-12-03: a radius-3 outline round a 7 m tier left a 1.5 m meadow-level gap) or carrying the
// water over the gap as an aqueduct (fall-release raised the level only). Wider valleys keep the
// running minimum: water is only lowered across them, a fall where it was drawn down into one.

/// `raw` with every gap narrower than GAP_M and at least FALL_MIN deep filled to its higher rim (a
/// shallower dip is left as it is), and `fill` (per point: the filled gap's ground top, the raised
/// `raw` plus RIVER_FREEBOARD, or NO_GAP_FILL; empty when nothing was filled). The gaps are
/// found by the closing (a running maximum, then a running minimum, over GAP_M of arc) of the ground
/// along the course. Past the mouth the ground stays at the mouth's, so a profile falling to its
/// mouth is unchanged there; before the start likewise (no rim past the first point). solve_river puts the ground behind the
/// source (gap_lead) first, so a source in a gap between two rims is on the filled gap (a pen
/// pressed in a tier outline's gap is on the tier) and one at the foot of a single rise is not.
static std::vector<double> fill_gaps(const std::vector<double> &raw, const std::vector<double> &s,
		std::vector<float> &fill) {
	const int n = int(raw.size());
	const double h = GAP_M * 0.5;
	fill.clear();
	std::vector<char> filled(n, 0);
	std::vector<double> dil(n), tail(n), out(raw);
	for (int k = n - 1; k >= 0; k--) {
		tail[k] = k + 1 < n ? std::max(raw[k], tail[k + 1]) : raw[k];
	}
	for (int k = 0; k < n; k++) {
		double v = raw[k];
		for (int j = k - 1; j >= 0 && s[k] - s[j] <= h; j--) {
			v = std::max(v, raw[j]);
		}
		for (int j = k + 1; j < n && s[j] - s[k] <= h; j++) {
			v = std::max(v, raw[j]);
		}
		dil[k] = v;
	}
	for (int k = 0; k < n; k++) {
		double v = dil[k];
		for (int j = k - 1; j >= 0 && s[k] - s[j] <= h; j--) {
			v = std::min(v, dil[j]);
		}
		for (int j = k + 1; j < n && s[j] - s[k] <= h; j++) {
			v = std::min(v, dil[j]);
		}
		if (s[n - 1] - s[k] < h) {
			v = std::min(v, tail[k]);
		}
		// Before the start likewise: no rim stands past the first point (for a river, the far end of
		// the ground read behind its source, gap_lead), so a dip near the start needs its rim inside.
		if (s[k] - s[0] < h) {
			double head = raw[0];
			for (int j = 1; j <= k; j++) {
				head = std::max(head, raw[j]);
			}
			v = std::min(v, head);
		}
		out[k] = std::max(raw[k], v);
	}
	// Only a gap FALL_MIN or more under its rim (one deep enough to part a fall) is filled: a
	// shallower one stays the dead band's riffle, and the ground's ripples keep their levels. A filled
	// gap takes its higher rim (the ground just outside it on either side; only the one there is at
	// the source or the mouth), so the river runs on at the upper ground's level and any step is at
	// the lower rim's edge, never inside the gap.
	for (int a = 0; a < n;) {
		int b = a;
		double deep = 0.0;
		while (b < n && out[b] - raw[b] > LEVEL_EPS) {
			deep = std::max(deep, out[b] - raw[b]);
			b++;
		}
		if (b == a) {
			a++;
			continue;
		}
		if (deep < FALL_MIN - LEVEL_EPS) {
			for (int i = a; i < b; i++) {
				out[i] = raw[i];
			}
		} else {
			// Each rim's crest: the highest ground within GAP_M / 2 of the gap on its side (a tier's
			// soft edge lies between its top and the gap's floor), and the gap reaches out to both.
			int cu = -1, cd = -1;
			for (int j = a - 1; j >= 0 && s[a] - s[j] <= h; j--) {
				cu = (cu < 0 || raw[j] > raw[cu]) ? j : cu;
			}
			for (int j = b; j < n && s[j] - s[b - 1] <= h; j++) {
				cd = (cd < 0 || raw[j] > raw[cd]) ? j : cd;
			}
			double rim = std::max(cu >= 0 ? raw[cu] : -1e30, cd >= 0 ? raw[cd] : -1e30);
			if (fill.empty()) {
				fill.assign(n, NO_GAP_FILL);
			}
			const int end = cd >= 0 ? cd : n;
			for (int i = cu + 1; i < end; i++) {
				out[i] = std::max(out[i], rim);
				filled[i] = 1;
			}
			b = std::max(b, end); // the next gap is looked for past this one's far crest
		}
		a = b;
	}
	for (int i = 0; i < n; i++) {
		if (filled[i]) {
			fill[i] = float(out[i] + RIVER_FREEBOARD);
		}
	}
	return out;
}

/// Whether the ground `raw` under a course (arc `s`) falls STEEP_STEP_SLOPE or more per metre over
/// some STEEP_STEP_WINDOW_M of arc lying within FALL_RUN of arc `s0` (a step's shared point): a
/// ledge's face rather than an even slope (card straight-falls).
static bool steep_step(const std::vector<double> &raw, const std::vector<double> &s, double s0) {
	const int n = int(raw.size());
	for (int a = 0, b = 0; a < n; a++) {
		if (s[a] < s0 - FALL_RUN) {
			continue;
		}
		if (s[a] > s0 + FALL_RUN) {
			break;
		}
		b = std::max(b, a + 1);
		while (b < n && s[b] - s[a] < STEEP_STEP_WINDOW_M - 1e-9) {
			b++;
		}
		if (b >= n || s[b] > s0 + FALL_RUN + 1e-9) {
			break;
		}
		if (raw[a] - raw[b] >= STEEP_STEP_SLOPE * (s[b] - s[a]) - LEVEL_EPS) {
			return true;
		}
	}
	return false;
}

void solve_river(River &r, const Grid &g, const float *H0, double recv_level) {
	if (r.anchored && river_profile_on()) {
		solve_river_profile(r, g, H0, recv_level);
		return;
	}
	r.profile = false;
	const Line &l = r.l;
	int n = l.n();
	std::vector<double> m(n), raw(n);
	for (int k = 0; k < n; k++) {
		raw[k] = g.bilinear(H0, l.x[k], l.z[k]) - RIVER_FREEBOARD;
	}
	{
		// The ground behind the source (gap_lead) goes first, so a source in a gap has both rims.
		std::vector<double> lx, lz;
		gap_lead(l, false, lx, lz);
		const int m = int(lx.size());
		// A held frame's look-ahead (River::ahead): the ground past the tip goes last, so a gap the
		// pen is in whose far rim lies ahead is filled now, as the finished river fills it; the
		// lead's own values are dropped (never carved, never levels).
		std::vector<double> ax, az;
		if (r.ahead > 0.0) {
			gap_lead(l, true, ax, az, r.ahead, AHEAD_BACK_M);
		}
		const int t = int(ax.size());
		std::vector<double> ext(m + n + t), es(m + n + t);
		for (int k = 0; k < m; k++) {
			ext[m - 1 - k] = g.bilinear(H0, lx[k], lz[k]) - RIVER_FREEBOARD;
			es[m - 1 - k] = -RIVER_DS * (k + 1);
		}
		for (int k = 0; k < n; k++) {
			ext[m + k] = raw[k];
			es[m + k] = l.s[k];
		}
		for (int k = 0; k < t; k++) {
			ext[m + n + k] = g.bilinear(H0, ax[k], az[k]) - RIVER_FREEBOARD;
			es[m + n + k] = l.s[n - 1] + RIVER_DS * (k + 1);
		}
		std::vector<float> fill;
		r.ahead_used = false;
		if (t > 0) {
			// Whether the look-ahead decides anything: the fill of the line alone, compared.
			std::vector<double> alone(ext.begin(), ext.begin() + m + n), as(es.begin(), es.begin() + m + n);
			std::vector<float> fill_alone;
			alone = fill_gaps(alone, as, fill_alone);
			std::vector<double> with = fill_gaps(ext, es, fill);
			for (int k = 0; k < n && !r.ahead_used; k++) {
				r.ahead_used = with[m + k] != alone[m + k];
			}
			ext = with;
		} else {
			ext = fill_gaps(ext, es, fill);
		}
		raw.assign(ext.begin() + m, ext.begin() + m + n);
		if (t > 0 && !fill.empty()) {
			fill.resize(m + n);
		}
		r.fill.clear();
		if (!fill.empty()) {
			r.fill.assign(fill.begin() + m, fill.end());
			bool any = false;
			for (float v : r.fill) {
				any = any || v > NO_GAP_FILL;
			}
			if (!any) {
				r.fill.clear();
			}
		}
	}
	for (int k = 0; k < n; k++) {
		double t = level_lattice(raw[k]);
		m[k] = k == 0 ? t : std::min(m[k - 1], t);
	}
	bool join = !std::isnan(recv_level);
	if (join) {
		for (int k = 0; k < n; k++) {
			m[k] = std::max(m[k], recv_level);
		}
	}
	r.level.assign(n, 0.0f);
	r.falls.clear();
	auto add_fall = [&](int k, double top, double bottom) {
		int a = std::max(k - 1, 0), b = std::min(k, n - 1);
		if (a == b) {
			a = std::max(b - 1, 0);
		}
		// The line's crossing is its chord FALL_FACING_M either side of the lip, not the one segment
		// straddling it (card fall-steady2): a stroke kinks at a lip as the pen's ground drops, and the
		// segment there turned tens of degrees per send as the smoothing met new points. The facing is
		// the ground's (fall_facing, card fall-face): even the chord swung 45 deg over 0.8 s on the c
		// film as real points replaced the look-ahead, while the ledge it falls down stays put.
		int fa = a, fb = b;
		while (fa > 0 && l.s[a] - l.s[fa] < FALL_FACING_M - 1e-9) {
			fa--;
		}
		while (fb < n - 1 && l.s[fb] - l.s[b] < FALL_FACING_M - 1e-9) {
			fb++;
		}
		double tx = l.x[fb] - l.x[fa], tz = l.z[fb] - l.z[fa];
		double len = std::sqrt(tx * tx + tz * tz);
		len = len > 0.0 ? len : 1.0;
		Fall f;
		f.x = (l.x[a] + l.x[b]) * 0.5;
		f.z = (l.z[a] + l.z[b]) * 0.5;
		fall_facing(g, H0, f.x, f.z, r.hw, tx / len, tz / len, f.tx, f.tz);
		f.top = top;
		f.bottom = bottom;
		f.width = r.hw * 2.0;
		f.s0 = l.s[a];
		f.s1 = l.s[b];
		f.lip = (l.s[a] + l.s[b]) * 0.5;
		fall_level(1.0, top, bottom, r.depth, &f.run);
		r.falls.push_back(f);
	};
	// Flat reaches (card terraform-p2-bridge, from WaterConditioner.fit_levels' rule; card
	// terraform-p2-reaches scaled it with the slope): the running minimum on the lattice (m, above),
	// the falls pinned, then per section the dead band swept from the outlet up, then short reaches
	// merged. Every step is then 0, a riffle or a fall, and water is only ever lowered, never raised
	// over its banks.
	std::vector<double> lv(m);
	if (join) {
		lv[n - 1] = recv_level;
	}
	// The falls first (FALL_RUN, FALL_GAP): a sharp drop's points take the level at its foot, so
	// the whole drop is one step, which the conditioner below never moves. A fall runs on down the
	// cliff while each further FALL_CLIFF_RUN of arc still drops at FALL_CLIFF_SLOPE or more, so a
	// riser is one tall fall at its lip, not a stair of small ones down its face.
	// The arcs are sums of the resampled line's segments (resample: total + t), so an arc of
	// exactly FALL_RUN (six RIVER_DS steps) or FALL_CLIFF_RUN (four) lands a last bit either side
	// of it, and which side moves with every point of the line. On a held frame the pen's tip
	// reshapes the line each frame, so the fall's foot flipped by one point (its bottom by a
	// lattice step, the carve under the curtain with it) on alternate held derives (card held-ease:
	// -0.80 / -0.65 m over 0.15 m a frame), and a settled river took either foot by the same noise
	// (and so by platform). Such an arc counts as within, as the rule is written (<=), held or not.
	constexpr double arc_eps = 1e-9;
	double last_fall_s = -1e30;
	for (int k = 1; k < n;) {
		if (lv[k] < lv[k - 1]) {
			int j = k;
			while (j + 1 < n && l.s[j + 1] - l.s[k - 1] <= FALL_RUN + arc_eps && lv[j + 1] < lv[j]) {
				j++;
			}
			if (lv[k - 1] - lv[j] >= FALL_MIN - LEVEL_EPS && l.s[k] - last_fall_s >= FALL_GAP) {
				for (;;) {
					int q = j;
					while (q + 1 < n && l.s[q + 1] - l.s[j] <= FALL_CLIFF_RUN + arc_eps) {
						q++;
					}
					if (q == j || lv[j] - lv[q] < FALL_CLIFF_SLOPE * (l.s[q] - l.s[j]) - LEVEL_EPS) {
						break;
					}
					j = q;
				}
				for (int q = k; q < j; q++) {
					lv[q] = lv[j];
				}
				last_fall_s = l.s[j];
				k = j + 1;
				continue;
			}
		}
		k++;
	}
	std::vector<double> len(n);
	for (int i = 0; i < n; i++) {
		len[i] = (l.s[std::min(i + 1, n - 1)] - l.s[std::max(i - 1, 0)]) * 0.5;
	}
	if (r.anchored) {
		anchored_down(lv, l.s, len, raw, join ? recv_level : NAN);
	} else {
		std::vector<double> dead;
		std::vector<char> cut;
		section_bands(lv, l.s, dead, cut);
		sweep_levels(lv, dead, cut);
		merge_short_reaches(lv, len, dead, cut);
	}
	if (r.ahead > 0.0 && r.flow_extended && g_hold_on.load()) {
		hold_bottom(lv);
	}
	for (int i = 0; i < n; i++) {
		r.level[i] = float(lv[i]);
	}
	// The steps in order (index k: from point k - 1 to k), each starting at its shared point (the
	// segment's middle, where the bridge splits the reaches).
	std::vector<int> steps;
	for (int i = 1; i < n; i++) {
		if (lv[i - 1] - lv[i] > LEVEL_EPS) {
			steps.push_back(i);
		}
	}
	// A step of CHUTE_MAX_M or more is a fall record, and so is a step of FALL_MIN up to it whose
	// ground is steep (steep_step, STEEP_STEP_*); any other step of FALL_MIN up to CHUTE_MAX_M is a
	// chute: the carve's level line eases down over chute_run of arc from the shared point (CHUTE_*),
	// never past the next step's shared point, so it meets the next chute's start.
	r.chute.assign(r.level.begin(), r.level.end());
	for (int q = 0; q < int(steps.size()); q++) {
		int k = steps[q];
		double drop = lv[k - 1] - lv[k];
		double s0 = (l.s[k - 1] + l.s[k]) * 0.5;
		if (drop >= CHUTE_MAX_M - LEVEL_EPS || (drop >= FALL_MIN - LEVEL_EPS && steep_step(raw, l.s, s0))) {
			add_fall(k, lv[k - 1], lv[k]);
			continue;
		}
		if (drop < FALL_MIN - LEVEL_EPS) {
			continue;
		}
		double end = q + 1 < int(steps.size()) ? (l.s[steps[q + 1] - 1] + l.s[steps[q + 1]]) * 0.5 : l.s[n - 1];
		double run = chute_run(drop, end - s0);
		if (run <= 0.0) {
			continue;
		}
		for (int j = k; j < n && l.s[j] - s0 < run; j++) {
			r.chute[j] = float(lv[k] + drop * (1.0 - smoothstep(0.0, run, l.s[j] - s0)));
		}
	}
}

// The soft fall lip (card terraform-p3-falls; look study section 7, probe P6): WaterCarve.fall_profile
// and HeightBrush.soft_tier_offset ported, so the carve's level line over a fall record curves over and
// down as the painted curtain does (TerraWaterField's table follows WaterCarve.fall_shape's bank from
// the lip), where it crossed the step over its one segment with a sharp edge. Their constants:
// HeightBrush.TIER_*, WaterCarve.FALL_LIP_*, CREST_M, FALL_CREST_DEPTH_M, WaterFalls.PLUNGE_DEPTH_*.
namespace {
constexpr double TIER_FACE_DEG = 74.0;
constexpr double TIER_MIN_FACE_M = 0.3;
constexpr double TIER_LIP_SHARE = 0.3;
constexpr double TIER_SOFTEN_M = 0.5;
constexpr double FALL_LIP_M = 0.1;
constexpr double FALL_LIP_WIDTH_M = 0.25;
constexpr double CREST_M = -0.05;
constexpr double FALL_CREST_DEPTH_M = 0.12;
constexpr double PLUNGE_DEPTH_PER_DROP = 0.3;
constexpr double PLUNGE_DEPTH_MIN_M = 0.2;
constexpr double PLUNGE_DEPTH_MAX_M = 0.9;

double tier_face_width(double rise) {
	return std::max(TIER_MIN_FACE_M, std::abs(rise) / std::tan(TIER_FACE_DEG * (3.14159265358979323846 / 180.0)));
}

// Second antiderivative (from 0) of the sharp raising profile, its lip easing out over `w`.
double tier_g2(double x, double rise, double lip, double face, double w) {
	if (x <= 0.0) {
		return 0.0;
	}
	double slope = (rise - lip) / face;
	if (x < face) {
		return slope * x * x * x / 6.0;
	}
	double g1_face = slope * face * face * 0.5;
	double g2_face = slope * face * face * face / 6.0;
	if (x < face + w) {
		double d = x - face;
		double q = 1.0 - d / w;
		return g2_face + g1_face * d + rise * d * d * 0.5 - lip * w / 3.0 * (d - w * (1.0 - q * q * q * q) * 0.25);
	}
	double e = x - face - w;
	double g1_top = g1_face + rise * w - lip * w / 3.0;
	double g2_top = g2_face + g1_face * w + rise * w * w * 0.5 - lip * w * w * 0.25;
	return g2_top + g1_top * e + rise * e * e * 0.5;
}

// The sharp raising profile averaged over the tent of half-width TIER_SOFTEN_M centred on `x`.
double soft_tier_offset(double x, double rise, double lip, double face, double lip_width) {
	double b = TIER_SOFTEN_M;
	if (x + b <= 0.0) {
		return 0.0;
	}
	if (x - b >= face + lip_width) {
		return rise;
	}
	double g = tier_g2(x + b, rise, lip, face, lip_width) - 2.0 * tier_g2(x, rise, lip, face, lip_width) +
			tier_g2(x - b, rise, lip, face, lip_width);
	return std::clamp(g / (b * b), 0.0, rise);
}
} // namespace

double fall_profile(double x, double drop) {
	if (drop <= 0.0 || x <= 0.0) {
		return 0.0;
	}
	double lip = std::min(FALL_LIP_M, drop * TIER_LIP_SHARE);
	double face = tier_face_width(drop - lip);
	double top = face + FALL_LIP_WIDTH_M + TIER_SOFTEN_M;
	return drop - soft_tier_offset(top - x, drop, lip, face, FALL_LIP_WIDTH_M);
}

double fall_level(double x, double top, double bottom, double depth, double *run) {
	double drop = top - bottom;
	double sill = std::clamp(depth, -CREST_M, std::max(FALL_CREST_DEPTH_M, -CREST_M));
	double plunge = std::clamp(PLUNGE_DEPTH_PER_DROP * drop, PLUNGE_DEPTH_MIN_M, PLUNGE_DEPTH_MAX_M);
	double rise = drop - sill + depth + plunge;
	if (run != nullptr) {
		double lip = std::min(FALL_LIP_M, rise * TIER_LIP_SHARE);
		*run = tier_face_width(rise - lip) + FALL_LIP_WIDTH_M + 2.0 * TIER_SOFTEN_M;
	}
	if (x <= 0.0) {
		return top;
	}
	return std::max(bottom, top - fall_profile(x, rise));
}

double river_level_at(const River &r, double x, double z) {
	double best = 1e30, bt = 0.0;
	int bk = 0;
	for (int k = 0; k + 1 < r.l.n(); k++) {
		double t;
		double d2 = seg_d2(r.l, k, x, z, t);
		if (d2 < best) {
			best = d2;
			bk = k;
			bt = t;
		}
	}
	return r.level[bk] + (double(r.level[bk + 1]) - r.level[bk]) * bt;
}

/// Smooth value noise along a river's length, in [0, 1): the bank's unevenness.
static double bank_noise_raw(int id, double s) {
	double c = s / 3.0;
	int64_t i = int64_t(std::floor(c));
	double f = c - double(i), u = f * f * (3.0 - 2.0 * f);
	double a = hash01(i * 7919 + id * 104729), b = hash01((i + 1) * 7919 + id * 104729);
	return a + (b - a) * u;
}

/// The bank noise at arc `s` of rv.l, read by the DRAWN arc (from the drawn start, a flipped river's
/// end), so a growing tip does not shift the noise along the whole bank.
static double bank_noise(const River &rv, double s) {
	return bank_noise_raw(rv.id, rv.flipped ? rv.l.s.back() - s : s);
}

/// Whether segment k of river `rv` lies on a chute's ramp or on its approach (CHUTE_SHOULDER_M of
/// arc above the ramp, where a cross slope leaves the downhill bank under the upper level, as on the
/// bend's diagonal): the carve's line leaves the level at a point of it or that far downstream.
static bool chute_beside(const River &rv, int k) {
	double s_end = rv.l.s[k + 1] + CHUTE_SHOULDER_M;
	for (int j = k; j < rv.l.n() && rv.l.s[j] <= s_end; j++) {
		if (rv.chute[j] != rv.level[j]) {
			return true;
		}
	}
	return false;
}

/// What river `rv` holds a pond's rim at, at (x, z): its bank's cut (carve_rect's formulas for its
/// nearest segment, every segment a candidate) and, in its channel, its own water's level (a rim
/// across the channel stands in the river's water, which holds it there), or 1e30 out of its reach.
static double river_hold_at(const River &rv, double x, double z) {
	double best = 1e30, bt = 0.0;
	int bk = -1;
	for (int k = 0; k + 1 < rv.l.n(); k++) {
		double t;
		double d2 = seg_d2(rv.l, k, x, z, t);
		if (d2 < best) {
			best = d2;
			bk = k;
			bt = t;
		}
	}
	double d = std::sqrt(best);
	if (bk < 0 || d > rv.hw + BANK_REACH) {
		return 1e30;
	}
	double L = rv.chute[bk] + (double(rv.chute[bk + 1]) - rv.chute[bk]) * bt;
	if (d < rv.hw) {
		double u = d / rv.hw;
		double Lw = bt < 0.5 ? rv.level[bk] : rv.level[bk + 1];
		return std::max(L - rv.depth * (1.0 - u * u), Lw);
	}
	double s = rv.l.s[bk] + (rv.l.s[bk + 1] - rv.l.s[bk]) * bt;
	double xb = d - rv.hw;
	double bs = BANK_SLOPE + BANK_NOISE * bank_noise(rv, s);
	return L + xb * bs + xb * xb * BANK_CURVE;
}

float pond_carved_level(const Water &w, int pi, const Grid &g, const float *H0) {
	const Pond &p = w.ponds[pi];
	std::vector<int> beside;
	for (int i = 0; i < int(w.rivers.size()); i++) {
		const River &rv = w.rivers[i];
		if (rv.recv_pond != pi && !rv.level.empty() && !rv.rect.inter(p.rect).empty()) {
			beside.push_back(i);
		}
	}
	if (beside.empty()) {
		return p.level0;
	}
	double lo = 1e30;
	Line o = pond_rim(p);
	for (int k = 0; k < o.n(); k++) {
		double h = g.bilinear(H0, o.x[k], o.z[k]);
		for (int i : beside) {
			h = std::min(h, river_hold_at(w.rivers[i], o.x[k], o.z[k]));
		}
		lo = std::min(lo, h);
	}
	return std::min(p.level0, float(lo - POND_FREEBOARD));
}

void carve_rect(const Water &w, const Grid &g, const Rect &r, const float *H0, float *H1, float *WL, float *LN) {
	double bx0, bz0, bx1, bz1;
	rect_world_box(g, r, bx0, bz0, bx1, bz1);
	std::vector<std::vector<int>> segs(w.rivers.size());
	std::vector<int> near_rivers, near_ponds;
	for (int i = 0; i < int(w.rivers.size()); i++) {
		const River &rv = w.rivers[i];
		if (rv.level.empty() || rv.rect.inter(r).empty()) {
			continue;
		}
		segments_near(rv.l, rv.hw + BANK_REACH, bx0, bz0, bx1, bz1, segs[i]);
		if (!segs[i].empty()) {
			near_rivers.push_back(i);
		}
	}
	for (int i = 0; i < int(w.ponds.size()); i++) {
		if (!w.ponds[i].rect.inter(r).empty()) {
			near_ponds.push_back(i);
		}
	}
	// Round 2: per 8 x 8 block, only the segments that can be nearest for some sample of it (exact,
	// see block_candidates); a river out of reach of the whole block is skipped.
	std::vector<std::vector<int>> cand(w.rivers.size());
	std::vector<double> tmp;
	for_blocks(g, r, [&](const Rect &blk, double cx, double cz, double bh) {
	for (int ri : near_rivers) {
		const River &rv = w.rivers[ri];
		block_candidates(rv.l, segs[ri], cx, cz, bh, rv.hw + BANK_REACH, cand[ri], tmp);
	}
	for (int j = blk.y0; j < blk.y1; j++) {
		for (int i = blk.x0; i < blk.x1; i++) {
			int64_t o = int64_t(j) * g.w + i;
			double x = g.wx(i), z = g.wz(j);
			double h = H0[o];
			double cut = 1e30, fill = -1e30, ctrl_c = 1e30, ctrl_l = 0.0, ctrl_b = 0.0;
			bool ctrl = false, ctrl_zone = false;
			// The water level of each river channel over the sample (its ctrl_b), for the WL below.
			double chans[8];
			int n_chans = 0;
			for (int ri : near_rivers) {
				const River &rv = w.rivers[ri];
				double best = 1e30, bt = 0.0;
				int bk = -1;
				for (int k : cand[ri]) {
					double t;
					double d2 = seg_d2(rv.l, k, x, z, t);
					if (d2 < best) {
						best = d2;
						bk = k;
						bt = t;
					}
				}
				const double d = std::sqrt(best);
				if (bk < 0 || d > rv.hw + BANK_REACH) {
					continue;
				}
				// The bed follows the carve's level line (River::chute: down a chute's ramp, else
				// across a step over its one segment); the water stands at the nearer point's
				// reach, so WL holds one level per reach (the bridge's bodies), but in a chute's
				// channel, where it follows the line down the ramp (below).
				double L = rv.chute[bk] + (double(rv.chute[bk + 1]) - rv.chute[bk]) * bt;
				double Lw = bt < 0.5 ? rv.level[bk] : rv.level[bk + 1];
				// Spike river-profile: the level is continuous along the line, so the water stands
				// at the line itself, and the cross-section (half width, bed depth) is the point's.
				double hw = rv.hw, depth = rv.depth;
				if (rv.profile) {
					Lw = L;
					hw = rv.phw[bk] + (double(rv.phw[bk + 1]) - rv.phw[bk]) * bt;
					depth = rv.pdepth[bk] + (double(rv.pdepth[bk + 1]) - rv.pdepth[bk]) * bt;
				}
				// On a chute's ramp the water meets the bank at the line, above the reach's level
				// (CHUTE_SHOULDER_M): the smooth minimum is gated on it and the fill holds a wider
				// shoulder. Off a ramp the line is the level and nothing changes.
				// Card river-lip: past a profile river's tip (the round end of its last segment) the channel
				// holds water only where the ground stands at its level or above (a bowl). Where the ground
				// falls under it (the pen at or over a ledge's brink) the round end's cut and its water
				// stood out over the face at the upper level, a box of water as wide as the channel and
				// reaching up to a half width past the pen, for as long as the pen approached and crossed
				// the brink before the fall formed (scene c: about 15 frames).
				// Card river-gap: only where the ground ahead falls away (River::tip_held under 0.9: on
				// scene c's ledge it steps 0.99, 0.55, 0 over the pen's last sends before the brink, and a
				// bridged gap reads 1); where the closing bridges it the round end holds its water like
				// any river's end.
				if (rv.profile && bk == rv.l.n() - 2 && rv.tip_held < 0.9) {
					const int e = rv.l.n() - 1;
					const double ex = rv.l.x[e] - rv.l.x[e - 1], ez = rv.l.z[e] - rv.l.z[e - 1];
					if ((x - rv.l.x[e]) * ex + (z - rv.l.z[e]) * ez > 0.0 && h < L) {
						continue;
					}
				}
				bool ramp = rv.chute[bk] != rv.level[bk] || rv.chute[bk + 1] != rv.level[bk + 1];
				double Lb = ramp ? std::max(L, Lw) : Lw;
				double s = rv.l.s[bk] + (rv.l.s[bk + 1] - rv.l.s[bk]) * bt;
				// Over a fall record the line is the soft lip (fall_level): the upper level up to the
				// lip, then curving over and down the face; past the step's segment it only ever
				// raises the line (a chute starting there keeps its ramp).
				// Past the lip the bank's fill holds the water's own level, not the curving line
				// (card straight-falls): the ground beside the curtain is never raised under it.
				bool face = false;
				// Spike river-sketch2: over a forming fall's face (lip to run end, and the channel's half
				// width round it) a profile river cuts the ground by the fall's weight only, so the
				// carve never runs ahead of the painted curtain (no bare carved pit while it forms).
				// Spike river-sketch3: by the fall's front (fall_front) rather than its weight alone: the cut
				// and the line's shape stand whole behind a front that runs down the face with the weight,
				// as the painted curtain does, so no carved face stands ahead of the water.
				// Card river-lip: the shape is blended by the fall's WEIGHT along the whole face, not by
				// the front. Behind the front the line stood whole at the soft lip (the upper level held
				// past the brink) and ahead of it at the line, so the level and the bed stepped down
				// at the front in one cell: a vertical wall of water that walked down the face as the
				// weight grew, the forming box. Blended by the weight the line goes from the face's own
				// ground (the running minimum) to the curtain's shape everywhere at once, continuously.
				// The painted field's white still grows down the face behind the front.
				double hold = 1.0;
				for (const Fall &fa : rv.falls) {
					const double fw = fa.weight;
					if (rv.profile && s >= fa.s0 - hw && s <= fa.lip + fa.run + hw) {
						hold = std::min(hold, fw);
					}
					if (s < fa.s0 || s > fa.lip + fa.run) {
						continue;
					}
					double fl = fall_level(s - fa.lip, fa.top, fa.bottom, rv.depth);
					double to = s <= fa.s1 ? fl : std::max(L, fl);
					// Spike river-sketch: a forming fall (weight under 1) shapes the line by its weight.
					L = fw >= 1.0 ? to : L + (to - L) * fw;
					face = face || s > fa.lip;
				}
				double c, f = -1e30;
				if (d < hw) {
					if (n_chans < 8) {
						chans[n_chans++] = Lb;
					}
					double u = d / hw;
					c = L - depth * (1.0 - u * u);
				} else {
					// Round 3: a bank that eases out of the water and steepens with distance (a
					// valley side, never a trench wall at the reach).
					double x = d - hw;
					double bs = BANK_SLOPE + BANK_NOISE * bank_noise(rv, s);
					double shoulder = chute_beside(rv, bk) ? CHUTE_SHOULDER_M : BANK_SHOULDER_M;
					c = L + x * bs + x * x * BANK_CURVE;
					// Card river-uphill: a profile river cut deep into high ground (a stroke drawn up into a
					// tier carves its path, the owner's rule) stands in a gorge. The valley side above
					// reaches 2 m of ground only 2.8 m out, so the cut through a tier was a broad V of bare
					// earth and sand up onto the plateau (the up case's dark trench and orange smear, and
					// its release jump). Where the ground stands GORGE0_M over the line or more (full by
					// GORGE1_M) the bank rises as a wall of GORGE_SLOPE from the waterline instead: a
					// narrow slot with rock faces like the tier's own. Ordinary banks (ground a freeboard
					// over the water) never reach it, and it is continuous in the ground.
					if (rv.profile) {
						const double gw = smoothstep(GORGE0_M, GORGE1_M, h - L);
						if (gw > 0.0) {
							c += (std::max(c, L + x * GORGE_SLOPE) - c) * gw;
						}
					}
					// Below a fall the lower reach's bank never cuts back into the ledge the fall drops
					// from (card water-bits g2): where the line bends after the face, the lower bank
					// reached the upper ground behind the face and left a flat-topped fin of ledge
					// between it and the upper channel's bank. Ground at the fall's top or above, near
					// the fall, keeps its height (BANK_SOFT over it, so the smooth minimum leaves it).
					for (const Fall &fa : rv.falls) {
						if (s <= fa.lip || L >= fa.top - FALL_LEDGE_M) {
							continue;
						}
						double near = 1.0 - smoothstep(hw + BANK_REACH, 2.0 * (hw + BANK_REACH),
								std::hypot(g.wx(i) - fa.x, z - fa.z));
						double keep = near * smoothstep(fa.top - FALL_LEDGE_M, fa.top, h) * fa.weight;
						c += (std::max(c, h + BANK_SOFT) - c) * keep;
					}
					double held = face ? std::min(L, Lw) : L;
					f = std::min(c, held + 0.08 - std::max(0.0, x - shoulder) * 0.7);
				}
				// A filled gap (River::fill, GAP_M): the ground beside the channel stands at the gap's
				// top out to GAP_SHOULDER_M past the water, then falls away; the cut still shapes the
				// channel and its banks into it, so the river runs on raised ground, never an aqueduct.
				// Card river-sketch4: past a profile river's tip (the round end of its last segment) no
				// bank or gap fill raises the ground. There the water ends; the fill stood a round green
				// mound out in front of the pen (the level over ground that falls away ahead: a ledge the
				// pen is about to cross, or any downhill tip), and the upper pool sat on it until the fall
				// formed.
				bool past_tip = false;
				double ahead = 0.0;
				if (rv.profile && bk == rv.l.n() - 2) {
					const int e = rv.l.n() - 1;
					const double ex = rv.l.x[e] - rv.l.x[e - 1], ez = rv.l.z[e] - rv.l.z[e - 1];
					const double proj = (x - rv.l.x[e]) * ex + (z - rv.l.z[e]) * ez;
					past_tip = proj > 0.0;
					const double el = std::hypot(ex, ez);
					ahead = past_tip && el > 1e-12 ? proj / el : 0.0;
				}
				// Card river-gap: where the closing bridges the ground ahead (River::tip_held) the end keeps
				// its bank and the gap's fill, raised by that weight, so its water stands in a bowl.
				// Card river-wedge2: the bank's own fill only as the round end's rim, though. It falls off at
				// its side slope out to hw + BANK_REACH, so past the tip it stood a ramp of raised ground
				// fanning down a ledge's face ahead of the pen: on scene c, sends before the fall record
				// raised the face 3.2 m ahead +0.1 m a send (0.47 m in four) where the river had not reached,
				// and the painted ground shaded it as a dark wedge until the fall's carve took it away. Past
				// the tip the bank's raise eases out from a half width to GAP_SHOULDER_M beyond it. A gap's
				// fill (below) is the closing's own bridge of the ground ahead and keeps its reach.
				if (past_tip && f > -1e29) {
					const double reach_keep = 1.0 - smoothstep(hw, hw + GAP_SHOULDER_M, ahead);
					f = f > h ? h + (f - h) * reach_keep : -1e30;
				}
				const double tip_keep = past_tip ? rv.tip_held : 1.0;
				if (!rv.fill.empty() && tip_keep > 0.0) {
					const float g0 = rv.fill[bk], g1 = rv.fill[bk + 1];
					if (g0 > NO_GAP_FILL || g1 > NO_GAP_FILL) {
						double top = g0 > NO_GAP_FILL && g1 > NO_GAP_FILL ? g0 + (double(g1) - g0) * bt
								: std::max(g0, g1);
						f = std::max(f, top - std::max(0.0, d - hw - GAP_SHOULDER_M) * GAP_SIDE_SLOPE);
					}
				}
				if (tip_keep <= 0.0) {
					f = -1e30;
				} else if (tip_keep < 1.0) {
					f = f > h ? h + (f - h) * tip_keep : -1e30;
				}
				// Card river-sketch5: the carve follows the water. Inside the channel the cut is the
				// forming line's own (L, shaped by the front, the level the painted field draws), so
				// its bed always lies under the drawn water. Held back toward the ground by the front
				// there, it stood over the water wherever the ground stood over the line (the upper
				// face): a part-cut bare pit under the curtain's growing lip for a frame or two. Only
				// the banks, dry anyway, are still held.
				if (hold < 1.0 && h > c && d >= hw) {
					c += (h - c) * (1.0 - hold);
				}
				cut = std::min(cut, c);
				fill = std::max(fill, f);
				if (c < ctrl_c) {
					ctrl_c = c;
					ctrl_l = Lw;
					ctrl_b = Lb;
					ctrl = true;
					ctrl_zone = d < hw;
				}
			}
			for (int pi : near_ponds) {
				const Pond &p = w.ponds[pi];
				double sd = pond_sd_at(p, i, j, x, z);
				if (sd > POND_REACH) {
					continue;
				}
				double L = p.level, c, f = -1e30;
				if (sd < 0.0) {
					c = L - p.depth * smoothstep(0.0, 2.5, -sd);
				} else {
					c = L + (sd < 2.0 ? 0.12 * sd : 0.24 + 0.5 * (sd - 2.0));
					f = std::min(c, L + 0.06 - std::max(0.0, sd - 0.3) * 0.7);
				}
				cut = std::min(cut, c);
				fill = std::max(fill, f);
				if (c < ctrl_c) {
					ctrl_c = c;
					ctrl_l = L;
					ctrl_b = L;
					ctrl = true;
					ctrl_zone = sd < 0.0;
				}
			}
			double hf = std::max(h, fill);
			double hh = std::min(hf, cut);
			// Round 3: where the cut meets higher ground, a smooth minimum (no crease), only up
			// the bank (k is 0 within 0.1 m of the water, so the waterline is never moved; on a
			// chute's ramp the water stands at the line, ctrl_b, not the reach's level).
			if (ctrl && cut < 1e29) {
				double k = BANK_SOFT * smoothstep(0.1, 0.6, cut - ctrl_b);
				double e = std::max(k - std::abs(hf - cut), 0.0);
				hh -= k > 0.0 ? e * e / (4.0 * k) : 0.0;
			}
			float out = float(hh);
			H1[o] = out;
			// In a chute's channel the water stands at the carve's level line, ctrl_b (card
			// water-chute-dry): the ramp's bed is cut to that line, and the reach's level left the
			// ramp's upper part dry (its bed stands up to the drop less the depth over the lower
			// level), where the painted field drew the ramp's water over no bed and no wet hide.
			// Off a ramp ctrl_b is the reach's (or the pond's) level and nothing changes.
			const float wl_at = float(ctrl_zone ? ctrl_b : ctrl_l);
			float wl = out - 1.0f;
			if (ctrl && ((ctrl_zone && out < wl_at) || out >= wl_at)) {
				wl = wl_at;
			}
			// Any river channel whose water stands over the ground holds the sample, the highest
			// winning (TerraWaterField's fill draws the same): at a join the receiver's bank can cut
			// lower than the tributary's channel and control the sample, which left the end of a
			// chute's ramp over that bank dry under the drawn water.
			for (int q = 0; q < n_chans; q++) {
				const float lq = float(chans[q]);
				if (out < lq && (wl <= out || lq > wl)) {
					wl = lq;
				}
			}
			WL[o] = wl;
			LN[o] = ctrl ? float(ctrl_l) : NO_LEVEL;
		}
	}
	});
}

// The water kinds: one graph stage solves every body together, so they are registered here rather
// than in src/kinds/ (a new water kind is an edit of this file; terra_kinds.h).
static bool river_bounds(const Prim &p, double &x0, double &z0, double &x1, double &z1) {
	return line_bounds(p, 2, p.d[0] * 0.5 + CARVE_REACH_M, x0, z0, x1, z1);
}

static bool pond_bounds(const Prim &p, double &x0, double &z0, double &x1, double &z1) {
	return line_bounds(p, 1, POND_REACH + 0.5, x0, z0, x1, z1);
}

static bool river_drawn_bounds(const Prim &p, double &x0, double &z0, double &x1, double &z1) {
	// The conditioned line stays within half a half-width of the drawn one.
	return line_bounds(p, 3, p.d[0] * 0.75 + CARVE_REACH_M, x0, z0, x1, z1);
}

static bool pond_caps_bounds(const Prim &p, double &x0, double &z0, double &x1, double &z1) {
	x0 = z0 = 1e30;
	x1 = z1 = -1e30;
	for (size_t k = 1; k + 4 < p.d.size(); k += 5) {
		double r = std::abs(double(p.d[k + 4])) + POND_REACH + 0.5; // a dry dab's radius is negative
		x0 = std::min(x0, std::min(p.d[k], p.d[k + 2]) - r);
		x1 = std::max(x1, std::max(p.d[k], p.d[k + 2]) + r);
		z0 = std::min(z0, std::min(p.d[k + 1], p.d[k + 3]) - r);
		z1 = std::max(z1, std::max(p.d[k + 1], p.d[k + 3]) + r);
	}
	return x0 <= x1;
}

TERRA_KIND(KIND_RIVER, "river", STAGE_WATER, 2, 2, river_bounds, nullptr);
TERRA_KIND(KIND_POND, "pond", STAGE_WATER, 1, 2, pond_bounds, nullptr);
TERRA_KIND(KIND_RIVER_DRAWN, "river_drawn", STAGE_WATER, 3, 2, river_drawn_bounds, nullptr);
TERRA_KIND(KIND_POND_CAPS, "pond_dabs", STAGE_WATER, 1, 5, pond_caps_bounds, nullptr);

} // namespace terra
