#include "visibility_core.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <unordered_map>
#include <utility>
#include <vector>

namespace ttvis {

namespace {

constexpr double PI = 3.14159265358979323846264338327950288;
constexpr double TWO_PI = 2.0 * PI;
constexpr double ANGLE_EPS = 1e-10;
constexpr double WELD_EPS = 1e-5;
constexpr double SPLIT_EPS = 1e-7;
constexpr double EDGE_REACH = 1.1;
constexpr double MAX_COORD = 1e9;

inline bool is_finite2(const Vec2d &v) {
	return std::isfinite(v.x) && std::isfinite(v.y);
}

inline bool is_finite3(const Vec3d &v) {
	return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z);
}

inline uint8_t to_u8(double v) {
	if (!std::isfinite(v) || v <= 0.0) {
		return 0;
	}
	if (v >= 255.0) {
		return 255;
	}
	const long r = std::lround(v);
	return static_cast<uint8_t>(r < 0 ? 0 : (r > 255 ? 255 : r));
}

inline double cross2(const Vec2d &a, const Vec2d &b) {
	return a.x * b.y - a.y * b.x;
}

inline double dot2(const Vec2d &a, const Vec2d &b) {
	return a.x * b.x + a.y * b.y;
}

inline Vec2d sub2(const Vec2d &a, const Vec2d &b) {
	return { a.x - b.x, a.y - b.y };
}

inline Vec2d add2(const Vec2d &a, const Vec2d &b) {
	return { a.x + b.x, a.y + b.y };
}

inline Vec2d mul2(const Vec2d &a, double s) {
	return { a.x * s, a.y * s };
}

inline double dist_sq2(const Vec2d &a, const Vec2d &b) {
	const double dx = a.x - b.x;
	const double dy = a.y - b.y;
	return dx * dx + dy * dy;
}

inline double norm_angle(const Vec2d &p) {
	double a = std::atan2(p.y, p.x);
	if (a < 0.0) {
		a += TWO_PI;
	}
	if (a >= TWO_PI) {
		a = 0.0;
	}
	return a;
}

inline double point_segment_dist_sq(
		const Vec2d &p, const Vec2d &a, const Vec2d &b, double *out_u = nullptr) {
	const Vec2d ab = sub2(b, a);
	const double len_sq = dot2(ab, ab);
	if (len_sq <= 1e-18) {
		if (out_u) {
			*out_u = 0.0;
		}
		return dist_sq2(p, a);
	}
	double u = dot2(sub2(p, a), ab) / len_sq;
	if (u < 0.0) {
		u = 0.0;
	} else if (u > 1.0) {
		u = 1.0;
	}
	if (out_u) {
		*out_u = u;
	}
	const Vec2d proj = add2(a, mul2(ab, u));
	return dist_sq2(p, proj);
}

struct CellKey {
	int64_t x = 0;
	int64_t y = 0;
	bool operator==(const CellKey &o) const {
		return x == o.x && y == o.y;
	}
};

struct CellKeyHash {
	size_t operator()(const CellKey &k) const {
		uint64_t h = static_cast<uint64_t>(k.x) * 0x9e3779b97f4a7c15ULL;
		h ^= static_cast<uint64_t>(k.y) + 0x9e3779b97f4a7c15ULL + (h << 6) + (h >> 2);
		return static_cast<size_t>(h);
	}
};

struct OrientedSeg {
	Vec2d a;
	Vec2d b;
	Vec2d ab;
	double cross_ab = 0.0;
	double theta_a = 0.0;
	double theta_b = 0.0;
};

struct SweepEvent {
	double theta = 0.0;
	int32_t seg_idx = 0;
	int8_t kind = 0; // +1 begin, -1 end
};

struct VisWedge {
	double theta_a = 0.0;
	double theta_b = 0.0;
	Vec2d a;
	Vec2d ab;
	double cross_ab = 0.0;
	double max_t = 0.0;
	int32_t seg_idx = -1;
};

// Welds endpoints within WELD_EPS to canonical coordinates so adjacent wall corners
// never leave microscopic floating-point cracks.
std::vector<Seg2d> weld_and_filter_segments(
		const Vec2d &origin, double max_radius, const std::vector<Seg2d> &raw_segments) {
	const double pad_r = max_radius * 1.05;
	const double min_x = origin.x - pad_r;
	const double max_x = origin.x + pad_r;
	const double min_y = origin.y - pad_r;
	const double max_y = origin.y + pad_r;

	std::vector<Vec2d> welded_pts;
	welded_pts.reserve(raw_segments.size() * 2);

	const bool use_hash = raw_segments.size() > 64;
	const double inv_cell = 1.0 / (WELD_EPS * 4.0);
	const double eps_sq = WELD_EPS * WELD_EPS;
	std::unordered_map<CellKey, std::vector<int32_t>, CellKeyHash> grid;

	auto weld_point = [&](const Vec2d &p) -> Vec2d {
		if (!use_hash) {
			for (const Vec2d &wp : welded_pts) {
				if (dist_sq2(wp, p) <= eps_sq) {
					return wp;
				}
			}
			welded_pts.push_back(p);
			return p;
		}
		const int64_t cx = static_cast<int64_t>(std::floor(p.x * inv_cell));
		const int64_t cy = static_cast<int64_t>(std::floor(p.y * inv_cell));
		for (int64_t dy = -1; dy <= 1; ++dy) {
			for (int64_t dx = -1; dx <= 1; ++dx) {
				auto it = grid.find({ cx + dx, cy + dy });
				if (it == grid.end()) {
					continue;
				}
				for (int32_t idx : it->second) {
					if (dist_sq2(welded_pts[static_cast<size_t>(idx)], p) <= eps_sq) {
						return welded_pts[static_cast<size_t>(idx)];
					}
				}
			}
		}
		const int32_t new_idx = static_cast<int32_t>(welded_pts.size());
		welded_pts.push_back(p);
		grid[{ cx, cy }].push_back(new_idx);
		return p;
	};

	std::vector<Seg2d> out;
	out.reserve(raw_segments.size() + 36);

	for (const Seg2d &s : raw_segments) {
		if (!is_finite2(s.a) || !is_finite2(s.b)) {
			continue;
		}
		if (std::abs(s.a.x) > MAX_COORD || std::abs(s.a.y) > MAX_COORD ||
				std::abs(s.b.x) > MAX_COORD || std::abs(s.b.y) > MAX_COORD) {
			continue;
		}
		const double s_min_x = std::min(s.a.x, s.b.x);
		const double s_max_x = std::max(s.a.x, s.b.x);
		const double s_min_y = std::min(s.a.y, s.b.y);
		const double s_max_y = std::max(s.a.y, s.b.y);
		if (s_max_x < min_x || s_min_x > max_x || s_max_y < min_y || s_min_y > max_y) {
			continue;
		}
		const Vec2d wa = weld_point(s.a);
		const Vec2d wb = weld_point(s.b);
		if (dist_sq2(wa, wb) <= 1e-12) {
			continue;
		}
		// Skip a 1D segment passing right through the observer's eye.
		if (point_segment_dist_sq(origin, wa, wb) <= 1e-14) {
			continue;
		}
		out.push_back({ wa, wb });
	}

	// Add a 32-gon boundary circle at max_radius so every sweep wedge has a finite occluder.
	constexpr int32_t RING_SIDES = 32;
	std::vector<Vec2d> ring(RING_SIDES);
	for (int32_t i = 0; i < RING_SIDES; ++i) {
		const double th = (static_cast<double>(i) / RING_SIDES) * TWO_PI;
		ring[static_cast<size_t>(i)] = {
			origin.x + std::cos(th) * max_radius,
			origin.y + std::sin(th) * max_radius,
		};
	}
	for (int32_t i = 0; i < RING_SIDES; ++i) {
		out.push_back({
				ring[static_cast<size_t>(i)],
				ring[static_cast<size_t>((i + 1) % RING_SIDES)],
		});
	}

	return out;
}

// Splits all segment pairs at interior crossings and T-junctions so no two segments cross
// inside any open angular wedge.
std::vector<Seg2d> split_intersections(const std::vector<Seg2d> &segs) {
	const size_t n = segs.size();
	std::vector<double> min_x(n), max_x(n), min_y(n), max_y(n);
	for (size_t i = 0; i < n; ++i) {
		min_x[i] = std::min(segs[i].a.x, segs[i].b.x) - WELD_EPS;
		max_x[i] = std::max(segs[i].a.x, segs[i].b.x) + WELD_EPS;
		min_y[i] = std::min(segs[i].a.y, segs[i].b.y) - WELD_EPS;
		max_y[i] = std::max(segs[i].a.y, segs[i].b.y) + WELD_EPS;
	}

	std::vector<std::vector<double>> splits(n);
	const double tjunc_sq = WELD_EPS * WELD_EPS;

	for (size_t i = 0; i < n; ++i) {
		for (size_t j = i + 1; j < n; ++j) {
			if (max_x[i] < min_x[j] || max_x[j] < min_x[i] || max_y[i] < min_y[j] ||
					max_y[j] < min_y[i]) {
				continue;
			}
			double t = 0.0;
			double u = 0.0;
			if (segment_intersects_segment_2d(
						segs[i].a, segs[i].b, segs[j].a, segs[j].b, &t, &u, 1e-9)) {
				if (t > SPLIT_EPS && t < 1.0 - SPLIT_EPS) {
					splits[i].push_back(t);
				}
				if (u > SPLIT_EPS && u < 1.0 - SPLIT_EPS) {
					splits[j].push_back(u);
				}
				continue;
			}
			// Check T-junctions where an endpoint nearly touches the interior of the other segment.
			double pu = 0.0;
			if (point_segment_dist_sq(segs[j].a, segs[i].a, segs[i].b, &pu) <= tjunc_sq &&
					pu > SPLIT_EPS && pu < 1.0 - SPLIT_EPS) {
				splits[i].push_back(pu);
			}
			if (point_segment_dist_sq(segs[j].b, segs[i].a, segs[i].b, &pu) <= tjunc_sq &&
					pu > SPLIT_EPS && pu < 1.0 - SPLIT_EPS) {
				splits[i].push_back(pu);
			}
			if (point_segment_dist_sq(segs[i].a, segs[j].a, segs[j].b, &pu) <= tjunc_sq &&
					pu > SPLIT_EPS && pu < 1.0 - SPLIT_EPS) {
				splits[j].push_back(pu);
			}
			if (point_segment_dist_sq(segs[i].b, segs[j].a, segs[j].b, &pu) <= tjunc_sq &&
					pu > SPLIT_EPS && pu < 1.0 - SPLIT_EPS) {
				splits[j].push_back(pu);
			}
		}
	}

	std::vector<Seg2d> out;
	out.reserve(n * 2);
	for (size_t i = 0; i < n; ++i) {
		auto &sp = splits[i];
		if (sp.empty()) {
			out.push_back(segs[i]);
			continue;
		}
		std::sort(sp.begin(), sp.end());
		const Vec2d a = segs[i].a;
		const Vec2d ab = sub2(segs[i].b, a);
		double prev = 0.0;
		for (double t : sp) {
			if (t - prev > SPLIT_EPS) {
				out.push_back({ add2(a, mul2(ab, prev)), add2(a, mul2(ab, t)) });
				prev = t;
			}
		}
		if (1.0 - prev > SPLIT_EPS) {
			out.push_back({ add2(a, mul2(ab, prev)), segs[i].b });
		}
	}
	return out;
}

Vec2d ray_hit_on_oriented_seg(const OrientedSeg &s, double theta) {
	const Vec2d dir{ std::cos(theta), std::sin(theta) };
	const double denom = cross2(dir, s.ab);
	if (std::abs(denom) <= 1e-14) {
		return s.a;
	}
	// Solve ray intersection and clamp u to [0, 1] so endpoints never overshoot.
	const double u = cross2(s.a, dir) / denom;
	const double cu = std::max(0.0, std::min(1.0, u));
	return add2(s.a, mul2(s.ab, cu));
}

std::vector<VisWedge> compute_visibility_wedges(
		const Vec2d &origin, double max_radius, const std::vector<Seg2d> &raw_segments) {
	std::vector<VisWedge> wedges;
	if (!is_finite2(origin) || !std::isfinite(max_radius) || max_radius <= 1e-6 ||
			max_radius > MAX_COORD) {
		return wedges;
	}
	if (std::abs(origin.x) > MAX_COORD || std::abs(origin.y) > MAX_COORD) {
		return wedges;
	}

	const std::vector<Seg2d> filtered = weld_and_filter_segments(origin, max_radius, raw_segments);
	const std::vector<Seg2d> non_crossing = split_intersections(filtered);

	std::vector<OrientedSeg> osegs;
	osegs.reserve(non_crossing.size() + 32);

	auto push_oriented = [&](const Vec2d &a, const Vec2d &b, double ta, double tb) {
		if (tb - ta <= ANGLE_EPS) {
			return;
		}
		const double cr = cross2(a, b);
		if (cr <= 1e-12) {
			return;
		}
		OrientedSeg os;
		os.a = a;
		os.b = b;
		os.ab = sub2(b, a);
		os.cross_ab = cr;
		os.theta_a = ta;
		os.theta_b = tb;
		osegs.push_back(os);
	};

	for (const Seg2d &s : non_crossing) {
		Vec2d a = sub2(s.a, origin);
		Vec2d b = sub2(s.b, origin);
		double cr = cross2(a, b);
		if (std::abs(cr) <= 1e-11) {
			continue;
		}
		if (cr < 0.0) {
			std::swap(a, b);
			cr = -cr;
		}
		// Check whether CCW segment crosses or touches the +X branch cut (y == 0, x > 0).
		if (a.y < -1e-13 && b.y > 1e-13) {
			const double t = -a.y / (b.y - a.y);
			const double x0 = a.x + t * (b.x - a.x);
			if (x0 > 0.0) {
				const Vec2d mid{ x0, 0.0 };
				push_oriented(a, mid, norm_angle(a), TWO_PI);
				push_oriented(mid, b, 0.0, norm_angle(b));
				continue;
			}
		}
		double ta = norm_angle(a);
		double tb = norm_angle(b);
		if (std::abs(a.y) <= 1e-13 && a.x > 0.0) {
			ta = 0.0;
		}
		if (std::abs(b.y) <= 1e-13 && b.x > 0.0) {
			tb = TWO_PI;
		}
		if (tb < ta && tb < 1e-6) {
			tb = TWO_PI;
		}
		push_oriented(a, b, ta, tb);
	}

	if (osegs.empty()) {
		return wedges;
	}

	std::vector<SweepEvent> events;
	events.reserve(osegs.size() * 2);
	for (int32_t i = 0; i < static_cast<int32_t>(osegs.size()); ++i) {
		events.push_back({ osegs[static_cast<size_t>(i)].theta_a, i, +1 });
		events.push_back({ osegs[static_cast<size_t>(i)].theta_b, i, -1 });
	}
	std::sort(events.begin(), events.end(), [](const SweepEvent &lhs, const SweepEvent &rhs) {
		if (lhs.theta != rhs.theta) {
			return lhs.theta < rhs.theta;
		}
		if (lhs.kind != rhs.kind) {
			// BEGIN before END so shared corners never drop the active set to empty.
			return lhs.kind > rhs.kind;
		}
		return lhs.seg_idx < rhs.seg_idx;
	});

	std::vector<int32_t> pos_in_active(osegs.size(), -1);
	std::vector<int32_t> active_list;
	active_list.reserve(64);

	auto add_active = [&](int32_t idx) {
		const size_t uidx = static_cast<size_t>(idx);
		if (pos_in_active[uidx] >= 0) {
			return;
		}
		pos_in_active[uidx] = static_cast<int32_t>(active_list.size());
		active_list.push_back(idx);
	};

	auto remove_active = [&](int32_t idx) {
		const size_t uidx = static_cast<size_t>(idx);
		const int32_t pos = pos_in_active[uidx];
		if (pos < 0) {
			return;
		}
		const int32_t last = active_list.back();
		active_list[static_cast<size_t>(pos)] = last;
		pos_in_active[static_cast<size_t>(last)] = pos;
		active_list.pop_back();
		pos_in_active[uidx] = -1;
	};

	wedges.reserve(osegs.size());
	size_t ei = 0;
	const size_t ne = events.size();

	while (ei < ne) {
		const double theta_k = events[ei].theta;
		while (ei < ne && events[ei].theta <= theta_k + ANGLE_EPS) {
			if (events[ei].kind > 0) {
				add_active(events[ei].seg_idx);
			} else {
				remove_active(events[ei].seg_idx);
			}
			++ei;
		}
		if (ei >= ne) {
			break;
		}
		if (active_list.empty()) {
			continue;
		}
		const double theta_next = events[ei].theta;
		if (theta_next - theta_k <= ANGLE_EPS) {
			continue;
		}
		const double theta_mid = 0.5 * (theta_k + theta_next);
		const Vec2d dir_mid{ std::cos(theta_mid), std::sin(theta_mid) };

		int32_t best_seg = -1;
		double best_t = std::numeric_limits<double>::infinity();
		for (int32_t s_idx : active_list) {
			const OrientedSeg &s = osegs[static_cast<size_t>(s_idx)];
			const double denom = cross2(dir_mid, s.ab);
			if (denom <= 1e-14) {
				continue;
			}
			const double t = s.cross_ab / denom;
			if (t > 0.0 && t < best_t) {
				best_t = t;
				best_seg = s_idx;
			}
		}
		if (best_seg < 0) {
			continue;
		}

		// Merge adjacent wedges that pick the exact same segment.
		if (!wedges.empty() && wedges.back().seg_idx == best_seg &&
				std::abs(wedges.back().theta_b - theta_k) <= ANGLE_EPS * 10.0) {
			wedges.back().theta_b = theta_next;
			wedges.back().max_t = std::max(wedges.back().max_t, best_t);
		} else {
			const OrientedSeg &s = osegs[static_cast<size_t>(best_seg)];
			VisWedge w;
			w.theta_a = theta_k;
			w.theta_b = theta_next;
			w.a = s.a;
			w.ab = s.ab;
			w.cross_ab = s.cross_ab;
			w.max_t = best_t;
			w.seg_idx = best_seg;
			wedges.push_back(w);
		}
	}

	return wedges;
}

// Clips a general polygon against a single half-plane: cross(edge_b - edge_a, p - edge_a) >= 0.
std::vector<Vec2d> clip_poly_halfplane(
		const std::vector<Vec2d> &poly, const Vec2d &ea, const Vec2d &eb) {
	std::vector<Vec2d> out;
	if (poly.empty()) {
		return out;
	}
	const Vec2d edge = sub2(eb, ea);
	auto inside = [&](const Vec2d &p) -> double {
		return cross2(edge, sub2(p, ea));
	};

	const size_t n = poly.size();
	Vec2d prev = poly[n - 1];
	double prev_d = inside(prev);
	for (size_t i = 0; i < n; ++i) {
		const Vec2d curr = poly[i];
		const double curr_d = inside(curr);
		const bool prev_in = prev_d >= -1e-9;
		const bool curr_in = curr_d >= -1e-9;
		if (curr_in) {
			if (!prev_in) {
				const double denom = prev_d - curr_d;
				if (std::abs(denom) > 1e-14) {
					const double t = prev_d / denom;
					out.push_back(add2(prev, mul2(sub2(curr, prev), t)));
				}
			}
			out.push_back(curr);
		} else if (prev_in) {
			const double denom = prev_d - curr_d;
			if (std::abs(denom) > 1e-14) {
				const double t = prev_d / denom;
				out.push_back(add2(prev, mul2(sub2(curr, prev), t)));
			}
		}
		prev = curr;
		prev_d = curr_d;
	}
	return out;
}

double poly_signed_area(const std::vector<Vec2d> &poly) {
	double a = 0.0;
	const size_t n = poly.size();
	for (size_t i = 0; i < n; ++i) {
		a += cross2(poly[i], poly[(i + 1) % n]);
	}
	return 0.5 * a;
}

// Clips a CCW polygon against the 32-gon approximation of disk(center, radius).
std::vector<Vec2d> clip_poly_radius_32(
		const std::vector<Vec2d> &poly, const Vec2d &center, double radius) {
	if (poly.size() < 3) {
		return {};
	}
	// Fast path: if every vertex lies inside the inscribed circle of the 32-gon, no clip needed.
	const double inner_r = radius * 0.9951847266721968; // cos(PI / 32)
	const double inner_r_sq = inner_r * inner_r;
	bool all_inside = true;
	for (const Vec2d &v : poly) {
		if (dist_sq2(v, center) > inner_r_sq) {
			all_inside = false;
			break;
		}
	}
	if (all_inside) {
		return poly;
	}
	std::vector<Vec2d> cur = poly;
	constexpr int32_t RING_SIDES = 32;
	Vec2d prev{ center.x + radius, center.y };
	for (int32_t i = 1; i <= RING_SIDES && cur.size() >= 3; ++i) {
		const double th = (static_cast<double>(i % RING_SIDES) / RING_SIDES) * TWO_PI;
		const Vec2d next{ center.x + std::cos(th) * radius, center.y + std::sin(th) * radius };
		// Skip half-plane clip when all current vertices are already strictly inside this edge.
		const Vec2d edge = sub2(next, prev);
		bool needs_clip = false;
		for (const Vec2d &v : cur) {
			if (cross2(edge, sub2(v, prev)) < -1e-9) {
				needs_clip = true;
				break;
			}
		}
		if (needs_clip) {
			cur = clip_poly_halfplane(cur, prev, next);
		}
		prev = next;
	}
	if (cur.size() < 3 || std::abs(poly_signed_area(cur)) <= 1e-6) {
		return {};
	}
	return cur;
}

struct ShadowQuad2d {
	Vec2d v[4];
	double min_x = 0.0;
	double max_x = 0.0;
	double min_y = 0.0;
	double max_y = 0.0;
};

// Subtracts CCW convex quad `cut` from CCW convex polygon `poly`, appending disjoint CCW
// convex remainder pieces into `out`.
void subtract_convex_quad(const std::vector<Vec2d> &poly, const ShadowQuad2d &cut,
		std::vector<std::vector<Vec2d>> &out) {
	if (poly.size() < 3) {
		return;
	}
	double p_min_x = poly[0].x, p_max_x = poly[0].x, p_min_y = poly[0].y, p_max_y = poly[0].y;
	for (const Vec2d &v : poly) {
		p_min_x = std::min(p_min_x, v.x);
		p_max_x = std::max(p_max_x, v.x);
		p_min_y = std::min(p_min_y, v.y);
		p_max_y = std::max(p_max_y, v.y);
	}
	if (p_max_x <= cut.min_x + 1e-7 || cut.max_x <= p_min_x + 1e-7 ||
			p_max_y <= cut.min_y + 1e-7 || cut.max_y <= p_min_y + 1e-7) {
		out.push_back(poly);
		return;
	}

	// Quick separating-axis check on cut's 4 edge normals before allocating overlap polygon.
	for (size_t i = 0; i < 4; ++i) {
		const Vec2d &ea = cut.v[i];
		const Vec2d edge = sub2(cut.v[(i + 1) & 3], ea);
		bool any_inside = false;
		for (const Vec2d &p : poly) {
			if (cross2(edge, sub2(p, ea)) > 1e-7) {
				any_inside = true;
				break;
			}
		}
		if (!any_inside) {
			out.push_back(poly);
			return;
		}
	}

	// Exact overlap check: clip poly inside all 4 edges of cut before splitting.
	std::vector<Vec2d> overlap = poly;
	for (size_t i = 0; i < 4 && overlap.size() >= 3; ++i) {
		overlap = clip_poly_halfplane(overlap, cut.v[i], cut.v[(i + 1) & 3]);
	}
	if (overlap.size() < 3 || std::abs(poly_signed_area(overlap)) <= 1e-6) {
		out.push_back(poly);
		return;
	}

	// Partition poly \ cut into disjoint convex pieces along each edge of cut.
	std::vector<Vec2d> rem = poly;
	for (size_t i = 0; i < 4 && rem.size() >= 3; ++i) {
		const Vec2d &ea = cut.v[i];
		const Vec2d &eb = cut.v[(i + 1) & 3];
		std::vector<Vec2d> outside = clip_poly_halfplane(rem, eb, ea);
		if (outside.size() >= 3 && std::abs(poly_signed_area(outside)) > 1e-6) {
			out.push_back(std::move(outside));
		}
		rem = clip_poly_halfplane(rem, ea, eb);
	}
}

inline double smoothstep_d(double edge0, double edge1, double x) {
	if (edge1 <= edge0) {
		return x >= edge1 ? 1.0 : 0.0;
	}
	double t = (x - edge0) / (edge1 - edge0);
	if (t < 0.0) {
		t = 0.0;
	} else if (t > 1.0) {
		t = 1.0;
	}
	return t * t * (3.0 - 2.0 * t);
}

inline double lobes_d(double th, double ph) {
	return 0.6 * std::sin(2.0 * th + ph) + 0.4 * std::sin(3.0 * th + ph * 1.7);
}

} // namespace

bool point_in_polygon_2d(
		const Vec2d &p, const std::vector<Vec2d> &poly, bool include_boundary, double eps) {
	const size_t n = poly.size();
	if (n < 3 || !is_finite2(p) || !std::isfinite(eps) || eps < 0.0) {
		return false;
	}
	const double eps_sq = eps * eps;
	bool inside = false;
	for (size_t i = 0, j = n - 1; i < n; j = i++) {
		const Vec2d &a = poly[j];
		const Vec2d &b = poly[i];
		if (!is_finite2(a) || !is_finite2(b)) {
			continue;
		}
		if (point_segment_dist_sq(p, a, b) <= eps_sq) {
			return include_boundary;
		}
		const bool cond = (a.y > p.y) != (b.y > p.y);
		if (cond) {
			const double x_int = a.x + (p.y - a.y) * (b.x - a.x) / (b.y - a.y);
			if (p.x < x_int) {
				inside = !inside;
			}
		}
	}
	return inside;
}

bool segment_intersects_segment_2d(const Vec2d &a, const Vec2d &b, const Vec2d &c, const Vec2d &d,
		double *out_t, double *out_u, double eps) {
	if (!is_finite2(a) || !is_finite2(b) || !is_finite2(c) || !is_finite2(d) ||
			!std::isfinite(eps)) {
		return false;
	}
	const Vec2d r = sub2(b, a);
	const Vec2d s = sub2(d, c);
	const double denom = cross2(r, s);
	if (std::abs(denom) <= 1e-14) {
		return false;
	}
	const Vec2d ca = sub2(c, a);
	const double t = cross2(ca, s) / denom;
	const double u = cross2(ca, r) / denom;
	if (t >= -eps && t <= 1.0 + eps && u >= -eps && u <= 1.0 + eps) {
		if (out_t) {
			*out_t = std::max(0.0, std::min(1.0, t));
		}
		if (out_u) {
			*out_u = std::max(0.0, std::min(1.0, u));
		}
		return true;
	}
	return false;
}

std::vector<Vec2d> compute_visibility_polygon_2d(
		const Vec2d &origin, double max_radius, const std::vector<Seg2d> &raw_segments) {
	const std::vector<VisWedge> wedges = compute_visibility_wedges(origin, max_radius, raw_segments);
	std::vector<Vec2d> poly;
	if (wedges.empty()) {
		return poly;
	}

	poly.reserve(wedges.size() * 2);
	auto push_pt = [&](const Vec2d &local_p) {
		const Vec2d wp = add2(origin, local_p);
		if (poly.empty() || dist_sq2(poly.back(), wp) > 1e-10) {
			poly.push_back(wp);
		}
	};

	for (const VisWedge &w : wedges) {
		OrientedSeg os;
		os.a = w.a;
		os.ab = w.ab;
		os.cross_ab = w.cross_ab;
		const Vec2d p0 = ray_hit_on_oriented_seg(os, w.theta_a);
		const Vec2d p1 = ray_hit_on_oriented_seg(os, w.theta_b);
		push_pt(p0);
		push_pt(p1);
	}

	if (poly.size() >= 2 && dist_sq2(poly.front(), poly.back()) <= 1e-10) {
		poly.pop_back();
	}
	return poly;
}

bool test_los_2d(const Vec2d &origin, const Vec2d &target, const std::vector<Seg2d> &segments) {
	if (!is_finite2(origin) || !is_finite2(target)) {
		return false;
	}
	if (dist_sq2(origin, target) <= 1e-12) {
		return true;
	}
	const double min_x = std::min(origin.x, target.x) - 1e-7;
	const double max_x = std::max(origin.x, target.x) + 1e-7;
	const double min_y = std::min(origin.y, target.y) - 1e-7;
	const double max_y = std::max(origin.y, target.y) + 1e-7;

	for (const Seg2d &s : segments) {
		if (!is_finite2(s.a) || !is_finite2(s.b)) {
			continue;
		}
		if (std::max(s.a.x, s.b.x) < min_x || std::min(s.a.x, s.b.x) > max_x ||
				std::max(s.a.y, s.b.y) < min_y || std::min(s.a.y, s.b.y) > max_y) {
			continue;
		}
		double t = 0.0;
		double u = 0.0;
		if (segment_intersects_segment_2d(origin, target, s.a, s.b, &t, &u, 1e-9)) {
			if (t > 1e-6 && t < 1.0 - 1e-6) {
				return false;
			}
		}
	}
	return true;
}

LosResult3d test_los_3d(const Vec3d &eye, const Vec3d &target,
		const std::vector<WallQuad3d> &walls, const std::vector<FloorSlab3d> &slabs) {
	LosResult3d best;
	if (!is_finite3(eye) || !is_finite3(target)) {
		best.visible = false;
		best.hit_t = 0.0;
		best.hit_point = is_finite3(eye) ? eye : Vec3d{};
		best.hit_kind = HIT_NONE;
		best.hit_id = -1;
		return best;
	}
	best.visible = true;
	best.hit_t = 1.0;
	best.hit_point = target;
	best.hit_kind = HIT_NONE;
	best.hit_id = -1;

	const Vec2d e2{ eye.x, eye.z };
	const Vec2d t2{ target.x, target.z };
	const double dy = target.y - eye.y;
	const double min_x = std::min(eye.x, target.x) - 1e-6;
	const double max_x = std::max(eye.x, target.x) + 1e-6;
	const double min_z = std::min(eye.z, target.z) - 1e-6;
	const double max_z = std::max(eye.z, target.z) + 1e-6;
	const double min_y = std::min(eye.y, target.y) - 1e-6;
	const double max_y = std::max(eye.y, target.y) + 1e-6;

	// 1. Vertical wall quads (solid walls, closed doors, parapets, window sills/headers).
	if (dist_sq2(e2, t2) > 1e-12) {
		for (const WallQuad3d &w : walls) {
			if (!std::isfinite(w.ax) || !std::isfinite(w.az) || !std::isfinite(w.bx) ||
					!std::isfinite(w.bz) || !std::isfinite(w.y_min) || !std::isfinite(w.y_max) ||
					w.y_max < w.y_min) {
				continue;
			}
			if (w.y_max < min_y || w.y_min > max_y) {
				continue;
			}
			if (std::max(w.ax, w.bx) < min_x || std::min(w.ax, w.bx) > max_x ||
					std::max(w.az, w.bz) < min_z || std::min(w.az, w.bz) > max_z) {
				continue;
			}
			double t = 0.0;
			double u = 0.0;
			if (!segment_intersects_segment_2d(
						e2, t2, { w.ax, w.az }, { w.bx, w.bz }, &t, &u, 1e-9)) {
				continue;
			}
			if (t <= 1e-6 || t >= best.hit_t) {
				continue;
			}
			const double hit_y = eye.y + t * dy;
			if (hit_y >= w.y_min - 1e-6 && hit_y <= w.y_max + 1e-6) {
				best.visible = false;
				best.hit_t = t;
				best.hit_point = { eye.x + t * (target.x - eye.x), hit_y,
					eye.z + t * (target.z - eye.z) };
				best.hit_kind = HIT_WALL;
				best.hit_id = w.id;
			}
		}
	}

	// 2. Horizontal floor slabs punched by slab_openings[].
	if (std::abs(dy) > 1e-9) {
		for (const FloorSlab3d &slab : slabs) {
			if (slab.outline.size() < 3 || !std::isfinite(slab.y_slab) ||
					!std::isfinite(slab.thickness) || slab.thickness < 0.0) {
				continue;
			}
			// Check both top face (y_slab) and underside (y_slab - thickness) so grazing rays
			// through the solid edge of a floor slab are caught.
			const double planes[2] = { slab.y_slab, slab.y_slab - slab.thickness };
			const int32_t plane_count = slab.thickness > 1e-6 ? 2 : 1;
			for (int32_t pi = 0; pi < plane_count; ++pi) {
				const double py = planes[pi];
				const double t = (py - eye.y) / dy;
				if (t <= 1e-6 || t >= best.hit_t) {
					continue;
				}
				const Vec2d hit_xz{
					eye.x + t * (target.x - eye.x),
					eye.z + t * (target.z - eye.z),
				};
				if (!point_in_polygon_2d(hit_xz, slab.outline, true, 1e-6)) {
					continue;
				}
				bool in_opening = false;
				for (const std::vector<Vec2d> &op : slab.openings) {
					// Strictly inside opening (not on solid lip): opening passes sight.
					if (point_in_polygon_2d(hit_xz, op, false, 1e-6)) {
						in_opening = true;
						break;
					}
				}
				if (!in_opening) {
					best.visible = false;
					best.hit_t = t;
					best.hit_point = { hit_xz.x, py, hit_xz.y };
					best.hit_kind = HIT_SLAB;
					best.hit_id = slab.id;
				}
			}
		}
	}

	return best;
}

std::vector<std::vector<Vec2d>> intersect_poly_with_star_2d(const std::vector<Vec2d> &subject,
		const Vec2d &star_origin, const std::vector<Vec2d> &star_poly) {
	std::vector<std::vector<Vec2d>> pieces;
	const size_t sn = star_poly.size();
	if (subject.size() < 3 || sn < 3 || !is_finite2(star_origin)) {
		return pieces;
	}
	for (const Vec2d &v : subject) {
		if (!is_finite2(v)) {
			return pieces;
		}
	}
	for (const Vec2d &v : star_poly) {
		if (!is_finite2(v)) {
			return pieces;
		}
	}
	// Ensure subject is CCW so half-plane clips preserve positive area cleanly.
	std::vector<Vec2d> subj = subject;
	if (poly_signed_area(subj) < 0.0) {
		std::reverse(subj.begin(), subj.end());
	}

	for (size_t i = 0; i < sn; ++i) {
		const Vec2d &p0 = star_poly[i];
		const Vec2d &p1 = star_poly[(i + 1) % sn];
		// Skip degenerate triangles in the visibility fan.
		const double area2 = cross2(sub2(p0, star_origin), sub2(p1, star_origin));
		if (area2 <= 1e-9) {
			continue;
		}
		// Clip subject against the 3 CCW edges of triangle (star_origin, p0, p1).
		std::vector<Vec2d> clipped = clip_poly_halfplane(subj, star_origin, p0);
		if (clipped.size() < 3) {
			continue;
		}
		clipped = clip_poly_halfplane(clipped, p0, p1);
		if (clipped.size() < 3) {
			continue;
		}
		clipped = clip_poly_halfplane(clipped, p1, star_origin);
		if (clipped.size() >= 3 && std::abs(poly_signed_area(clipped)) > 1e-6) {
			pieces.push_back(std::move(clipped));
		}
	}
	return pieces;
}

std::vector<std::vector<Vec2d>> project_opening_visibility_2d(const Vec3d &eye, double slab_y,
		double target_y, double max_radius, const std::vector<Vec2d> &upper_vis_poly,
		const std::vector<std::vector<Vec2d>> &openings,
		const std::vector<Seg2d> &lower_segments) {
	std::vector<std::vector<Vec2d>> out;
	if (!is_finite3(eye) || !std::isfinite(slab_y) || !std::isfinite(target_y) ||
			!std::isfinite(max_radius) || max_radius <= 1e-6) {
		return out;
	}
	if (eye.y <= slab_y + 1e-4 || target_y >= slab_y - 1e-4 || upper_vis_poly.size() < 3) {
		return out;
	}
	const Vec2d e2{ eye.x, eye.z };
	const double scale = (eye.y - target_y) / (eye.y - slab_y);

	// Precompute exact 3D umbra quads cast by lower-floor walls (height [target_y, slab_y]) onto
	// plane y = target_y from 3D `eye`. A lower-floor wall segment (a, b) oriented CCW around e2
	// shadows the exact convex quad (a, proj(a), proj(b), b) on y = target_y: walls located under
	// a solid upper balcony between e2 and an opening cast their entire shadow on the near side
	// of the projected opening (zero false occlusion), while walls inside or past the opening
	// block sight identically to exact 3D raycasting (`test_los_3d`).
	std::vector<ShadowQuad2d> wall_shadows;
	wall_shadows.reserve(lower_segments.size());
	for (const Seg2d &s : lower_segments) {
		if (!is_finite2(s.a) || !is_finite2(s.b)) {
			continue;
		}
		Vec2d a = s.a;
		Vec2d b = s.b;
		double cr = cross2(sub2(a, e2), sub2(b, e2));
		if (std::abs(cr) <= 1e-11) {
			continue;
		}
		if (cr < 0.0) {
			std::swap(a, b);
		}
		const Vec2d pa{ eye.x + (a.x - eye.x) * scale, eye.z + (a.y - eye.z) * scale };
		const Vec2d pb{ eye.x + (b.x - eye.x) * scale, eye.z + (b.y - eye.z) * scale };
		ShadowQuad2d sq;
		sq.v[0] = a;
		sq.v[1] = pa;
		sq.v[2] = pb;
		sq.v[3] = b;
		sq.min_x = std::min(std::min(a.x, b.x), std::min(pa.x, pb.x));
		sq.max_x = std::max(std::max(a.x, b.x), std::max(pa.x, pb.x));
		sq.min_y = std::min(std::min(a.y, b.y), std::min(pa.y, pb.y));
		sq.max_y = std::max(std::max(a.y, b.y), std::max(pa.y, pb.y));
		wall_shadows.push_back(sq);
	}

	std::vector<const ShadowQuad2d *> op_shadows;
	op_shadows.reserve(wall_shadows.size());

	for (const std::vector<Vec2d> &op : openings) {
		if (op.size() < 3) {
			continue;
		}
		// 1. Intersect opening polygon with upper-floor visibility polygon (closed upstairs door
		//    prevents seeing into the atrium opening at all).
		const std::vector<std::vector<Vec2d>> vis_op_pieces =
				intersect_poly_with_star_2d(op, e2, upper_vis_poly);
		if (vis_op_pieces.empty()) {
			continue;
		}
		// Pre-filter wall shadows against the projected AABB of this opening.
		double op_min_x = std::numeric_limits<double>::infinity();
		double op_max_x = -std::numeric_limits<double>::infinity();
		double op_min_y = std::numeric_limits<double>::infinity();
		double op_max_y = -std::numeric_limits<double>::infinity();
		for (const Vec2d &v : op) {
			const double px = eye.x + (v.x - eye.x) * scale;
			const double py = eye.z + (v.y - eye.z) * scale;
			op_min_x = std::min(op_min_x, px);
			op_max_x = std::max(op_max_x, px);
			op_min_y = std::min(op_min_y, py);
			op_max_y = std::max(op_max_y, py);
		}
		op_shadows.clear();
		for (const ShadowQuad2d &sq : wall_shadows) {
			if (sq.max_x <= op_min_x + 1e-7 || op_max_x <= sq.min_x + 1e-7 ||
					sq.max_y <= op_min_y + 1e-7 || op_max_y <= sq.min_y + 1e-7) {
				continue;
			}
			op_shadows.push_back(&sq);
		}

		for (const std::vector<Vec2d> &piece : vis_op_pieces) {
			// 2. Project each visible opening piece from eye down onto target_y and clip to
			//    vision max_radius.
			std::vector<Vec2d> projected;
			projected.reserve(piece.size());
			for (const Vec2d &v : piece) {
				projected.push_back({
					eye.x + (v.x - eye.x) * scale,
					eye.z + (v.y - eye.z) * scale,
				});
			}
			if (poly_signed_area(projected) < 0.0) {
				std::reverse(projected.begin(), projected.end());
			}
			std::vector<Vec2d> bounded = clip_poly_radius_32(projected, e2, max_radius);
			if (bounded.size() < 3) {
				continue;
			}
			// 3. Subtract exact 3D lower-floor wall umbra quads from the projected piece.
			std::vector<std::vector<Vec2d>> cur;
			cur.push_back(std::move(bounded));
			for (const ShadowQuad2d *sq : op_shadows) {
				if (cur.empty()) {
					break;
				}
				std::vector<std::vector<Vec2d>> next;
				next.reserve(cur.size());
				for (const std::vector<Vec2d> &p : cur) {
					subtract_convex_quad(p, *sq, next);
				}
				cur = std::move(next);
			}
			for (auto &cp : cur) {
				out.push_back(std::move(cp));
			}
		}
	}
	return out;
}

void raster_light_pools_rect(int32_t grid_w, int32_t grid_h, double origin_x, double origin_z,
		double texel_m, int32_t x0, int32_t z0, int32_t x1, int32_t z1,
		const std::vector<LightSource2d> &lights, const std::vector<Seg2d> &segments,
		const std::vector<uint8_t> &interior_mask, std::vector<uint8_t> &rgba_out,
		double wall_soft_m, double near_m,
		const std::vector<std::vector<Vec2d>> &outlines) {
	if (grid_w <= 0 || grid_h <= 0 || !std::isfinite(origin_x) || !std::isfinite(origin_z) ||
			!std::isfinite(texel_m) || texel_m <= 0.0) {
		return;
	}
	const uint64_t total_cells = static_cast<uint64_t>(grid_w) * static_cast<uint64_t>(grid_h);
	if (total_cells == 0 || total_cells > MAX_LIGHT_GRID_TEXELS) {
		return;
	}
	const size_t expected_rgba = static_cast<size_t>(total_cells) * 4;
	if (rgba_out.size() != expected_rgba) {
		rgba_out.assign(expected_rgba, 0);
	}
	const bool has_mask = interior_mask.size() == static_cast<size_t>(total_cells);

	x0 = std::max<int32_t>(0, std::min<int32_t>(grid_w, x0));
	x1 = std::max<int32_t>(0, std::min<int32_t>(grid_w, x1));
	z0 = std::max<int32_t>(0, std::min<int32_t>(grid_h, z0));
	z1 = std::max<int32_t>(0, std::min<int32_t>(grid_h, z1));
	if (x1 <= x0 || z1 <= z0) {
		return;
	}

	const double safe_soft_m =
			(std::isfinite(wall_soft_m) && wall_soft_m > 0.0) ? wall_soft_m : 0.0;
	const double safe_near_m = (std::isfinite(near_m) && near_m > 0.0) ? near_m : 0.0;

	const double rect_min_x = origin_x + x0 * texel_m;
	const double rect_max_x = origin_x + x1 * texel_m;
	const double rect_min_z = origin_z + z0 * texel_m;
	const double rect_max_z = origin_z + z1 * texel_m;

	constexpr int32_t BUCKETS = 256;
	struct PreparedLight {
		LightSource2d src;
		double reach = 0.0;
		double reach_sq = 0.0;
		std::vector<VisWedge> wedges;
		int32_t bucket_start[BUCKETS];
		int32_t bucket_end[BUCKETS];
	};

	struct PreparedOutline {
		const std::vector<Vec2d> *pts = nullptr;
		double min_x = 0.0;
		double max_x = 0.0;
		double min_y = 0.0;
		double max_y = 0.0;
	};
	std::vector<PreparedOutline> closed_outlines;
	closed_outlines.reserve(outlines.size());
	for (const std::vector<Vec2d> &poly : outlines) {
		if (poly.size() < 3) {
			continue;
		}
		bool ok = true;
		double ox0 = poly[0].x;
		double ox1 = poly[0].x;
		double oy0 = poly[0].y;
		double oy1 = poly[0].y;
		for (const Vec2d &v : poly) {
			if (!is_finite2(v) || std::abs(v.x) > MAX_COORD || std::abs(v.y) > MAX_COORD) {
				ok = false;
				break;
			}
			ox0 = std::min(ox0, v.x);
			ox1 = std::max(ox1, v.x);
			oy0 = std::min(oy0, v.y);
			oy1 = std::max(oy1, v.y);
		}
		if (ok) {
			closed_outlines.push_back({ &poly, ox0, ox1, oy0, oy1 });
		}
	}

	std::vector<PreparedLight> active_lights;
	active_lights.reserve(lights.size());
	const double near_sq = safe_near_m * safe_near_m;

	for (const LightSource2d &L : lights) {
		if (!std::isfinite(L.x) || !std::isfinite(L.z) || !std::isfinite(L.radius) ||
				!std::isfinite(L.strength) || !std::isfinite(L.r) || !std::isfinite(L.g) ||
				!std::isfinite(L.b) || !std::isfinite(L.breathe) || !std::isfinite(L.firm) ||
				!std::isfinite(L.phase)) {
			continue;
		}
		if (L.strength <= 0.0f) {
			continue;
		}
		const double radius = std::max(L.radius, 0.1);
		const double reach = radius * EDGE_REACH;
		if (L.x + reach < rect_min_x || L.x - reach > rect_max_x ||
				L.z + reach < rect_min_z || L.z - reach > rect_max_z) {
			continue;
		}
		// Filter segments: skip any segment closer than safe_near_m to the light center
		// (wall-mounted sconce rule), and keep only segments within reach.
		std::vector<Seg2d> local_segs;
		local_segs.reserve(segments.size() + closed_outlines.size() * 4);
		const Vec2d lpos{ L.x, L.z };
		for (const Seg2d &s : segments) {
			if (!is_finite2(s.a) || !is_finite2(s.b)) {
				continue;
			}
			if (std::max(s.a.x, s.b.x) < L.x - reach || std::min(s.a.x, s.b.x) > L.x + reach ||
					std::max(s.a.y, s.b.y) < L.z - reach || std::min(s.a.y, s.b.y) > L.z + reach) {
				continue;
			}
			if (safe_near_m > 0.0 && point_segment_dist_sq(lpos, s.a, s.b) < near_sq) {
				continue;
			}
			local_segs.push_back(s);
		}
		for (const PreparedOutline &po : closed_outlines) {
			if (po.max_x < L.x - reach || po.min_x > L.x + reach ||
					po.max_y < L.z - reach || po.min_y > L.z + reach) {
				continue;
			}
			// A closed outline that strictly contains the light does not stop it (e.g. a lamp
			// inside a building's hall or a torch set into a pillar).
			if (point_in_polygon_2d(lpos, *po.pts, false)) {
				continue;
			}
			const std::vector<Vec2d> &pts = *po.pts;
			const size_t n = pts.size();
			for (size_t k = 0; k < n; ++k) {
				const Vec2d &a = pts[k];
				const Vec2d &b = pts[(k + 1) % n];
				if (std::max(a.x, b.x) < L.x - reach || std::min(a.x, b.x) > L.x + reach ||
						std::max(a.y, b.y) < L.z - reach || std::min(a.y, b.y) > L.z + reach) {
					continue;
				}
				if (safe_near_m > 0.0 && point_segment_dist_sq(lpos, a, b) < near_sq) {
					continue;
				}
				local_segs.push_back({ a, b });
			}
		}

		PreparedLight pl;
		pl.src = L;
		pl.src.radius = radius;
		pl.src.strength = std::max(0.0f, std::min(1.0f, L.strength));
		pl.src.r = std::max(0.0f, L.r);
		pl.src.g = std::max(0.0f, L.g);
		pl.src.b = std::max(0.0f, L.b);
		pl.src.breathe = std::max(0.0f, std::min(0.5f, L.breathe));
		pl.src.firm = std::max(0.0f, std::min(1.0f, L.firm));
		pl.reach = reach;
		pl.reach_sq = reach * reach;
		pl.wedges = compute_visibility_wedges(lpos, reach, local_segs);
		if (pl.wedges.empty()) {
			continue;
		}

		// Build O(1) angle bucket table over the exact sorted visibility wedges.
		const int32_t nw = static_cast<int32_t>(pl.wedges.size());
		for (int32_t b = 0; b < BUCKETS; ++b) {
			const double b_lo = (static_cast<double>(b) / BUCKETS) * TWO_PI;
			const double b_hi = (static_cast<double>(b + 1) / BUCKETS) * TWO_PI;
			// Lower bound: first wedge with theta_b >= b_lo - ANGLE_EPS.
			int32_t l = 0;
			int32_t r = nw;
			while (l < r) {
				int32_t m = (l + r) / 2;
				if (pl.wedges[static_cast<size_t>(m)].theta_b < b_lo - ANGLE_EPS) {
					l = m + 1;
				} else {
					r = m;
				}
			}
			const int32_t lo_i = std::max(0, l - 1);
			// Upper bound: first wedge with theta_a > b_hi + ANGLE_EPS.
			l = lo_i;
			r = nw;
			while (l < r) {
				int32_t m = (l + r) / 2;
				if (pl.wedges[static_cast<size_t>(m)].theta_a <= b_hi + ANGLE_EPS) {
					l = m + 1;
				} else {
					r = m;
				}
			}
			const int32_t hi_i = std::min(nw, l + 1);
			pl.bucket_start[b] = lo_i;
			pl.bucket_end[b] = hi_i;
		}
		active_lights.push_back(std::move(pl));
	}

	const double inv_two_pi_buckets = BUCKETS / TWO_PI;

	for (int32_t j = z0; j < z1; ++j) {
		const double pz = origin_z + (j + 0.5) * texel_m;
		for (int32_t i = x0; i < x1; ++i) {
			const double px = origin_x + (i + 0.5) * texel_m;
			const size_t cell_idx = static_cast<size_t>(j) * static_cast<size_t>(grid_w) +
					static_cast<size_t>(i);
			const size_t at = cell_idx * 4;
			const double mask_v = has_mask ? (interior_mask[cell_idx] / 255.0) : 1.0;

			double keep = 1.0;
			double cr = 0.0;
			double cg = 0.0;
			double cb = 0.0;
			double wsum = 0.0;

			for (const PreparedLight &pl : active_lights) {
				if (pl.src.clip_to_interior && mask_v <= 0.0) {
					continue;
				}
				const double dx = px - pl.src.x;
				const double dz = pz - pl.src.z;
				const double d_sq = dx * dx + dz * dz;
				if (d_sq >= pl.reach_sq) {
					continue;
				}
				const double d = std::sqrt(d_sq);
				double th = std::atan2(dz, dx);
				if (th < 0.0) {
					th += TWO_PI;
				}
				if (th >= TWO_PI) {
					th = 0.0;
				}

				// Exact visibility boundary check via O(1) bucketed wedge lookup.
				// Evaluate ALL wedges within +/-ANGLE_EPS (including the 0/2pi seam) and take the
				// minimum distance so corner rays never pick a far background wedge over a near
				// wall, and fail closed (0.0) if no wedge matches.
				double edge_d = pl.reach;
				if (d > 1e-6) {
					int32_t b = static_cast<int32_t>(th * inv_two_pi_buckets);
					if (b < 0) {
						b = 0;
					} else if (b >= BUCKETS) {
						b = BUCKETS - 1;
					}
					const Vec2d dir{ dx / d, dz / d };
					double min_edge = std::numeric_limits<double>::infinity();
					auto test_wedge = [&](const VisWedge &w) {
						const double denom = cross2(dir, w.ab);
						if (denom > 1e-14) {
							const double t = w.cross_ab / denom;
							if (t > 0.0 && t < min_edge) {
								min_edge = t;
							}
						}
					};
					const int32_t wi_end = pl.bucket_end[b];
					for (int32_t wi = pl.bucket_start[b]; wi < wi_end; ++wi) {
						const VisWedge &w = pl.wedges[static_cast<size_t>(wi)];
						if (th >= w.theta_a - ANGLE_EPS && th <= w.theta_b + ANGLE_EPS) {
							test_wedge(w);
						}
					}
					if (th <= ANGLE_EPS && !pl.wedges.empty() &&
							pl.wedges.back().theta_b >= TWO_PI - ANGLE_EPS) {
						test_wedge(pl.wedges.back());
					} else if (th >= TWO_PI - ANGLE_EPS && !pl.wedges.empty() &&
							pl.wedges.front().theta_a <= ANGLE_EPS) {
						test_wedge(pl.wedges.front());
					}
					edge_d = std::isfinite(min_edge) ? min_edge : 0.0;
				}
				// Strictly zero light past the exact occluder edge: zero grazing corner leaks.
				if (d >= edge_d) {
					continue;
				}

				const double edge = std::max(0.1,
						1.0 + static_cast<double>(pl.src.breathe) *
										lobes_d(th, static_cast<double>(pl.src.phase)));
				const double u = std::max(0.0, std::min(1.0, 1.0 - d / (pl.src.radius * edge)));
				const double firm = static_cast<double>(pl.src.firm);
				double w = (1.0 - firm) * u + firm * smoothstep_d(0.0, 0.3, u);

				// Soft painterly feather only on the lit side approaching a real wall (not the
				// outer 32-gon vision boundary whose chord midpoint is cos(pi/32) ~ 0.9952 * reach).
				if (safe_soft_m > 0.0 && edge_d < pl.reach * 0.99) {
					const double wall_vis =
							1.0 - smoothstep_d(edge_d - safe_soft_m, edge_d, d);
					w *= wall_vis;
				}
				w *= static_cast<double>(pl.src.strength);
				if (pl.src.clip_to_interior) {
					w *= mask_v;
				}
				w = std::max(0.0, std::min(1.0, w));
				if (w <= 0.0) {
					continue;
				}

				keep *= (1.0 - w);
				const double ww = w * w;
				cr += static_cast<double>(pl.src.r) * ww;
				cg += static_cast<double>(pl.src.g) * ww;
				cb += static_cast<double>(pl.src.b) * ww;
				wsum += ww;
			}

			if (wsum <= 0.0) {
				rgba_out[at] = 0;
				rgba_out[at + 1] = 0;
				rgba_out[at + 2] = 0;
				rgba_out[at + 3] = 0;
			} else {
				const double vr = cr / wsum;
				const double vg = cg / wsum;
				const double vb = cb / wsum;
				const double m = std::max(std::max(vr, vg), std::max(vb, 1e-4));
				rgba_out[at] = to_u8((vr / m) * 255.0);
				rgba_out[at + 1] = to_u8((vg / m) * 255.0);
				rgba_out[at + 2] = to_u8((vb / m) * 255.0);
				rgba_out[at + 3] = to_u8((1.0 - keep) * 255.0);
			}
		}
	}
}

int64_t raster_polygons_bitset(int32_t grid_w, int32_t grid_h, double origin_x, double origin_z,
		double width_m, double height_m, const std::vector<std::vector<Vec2d>> &polygons,
		std::vector<uint8_t> &bitset_io) {
	if (grid_w <= 0 || grid_h <= 0 || !std::isfinite(origin_x) || !std::isfinite(origin_z) ||
			!std::isfinite(width_m) || !std::isfinite(height_m) || width_m <= 1e-6 ||
			height_m <= 1e-6) {
		return 0;
	}
	const uint64_t total_cells = static_cast<uint64_t>(grid_w) * static_cast<uint64_t>(grid_h);
	if (total_cells == 0 || total_cells > MAX_LIGHT_GRID_TEXELS) {
		return 0;
	}
	const size_t expected_bytes = static_cast<size_t>((total_cells + 7ULL) >> 3);
	if (bitset_io.size() != expected_bytes) {
		bitset_io.assign(expected_bytes, 0);
	}
	if (polygons.empty()) {
		return 0;
	}

	const double step_z = height_m / static_cast<double>(grid_h);
	const double inv_step_x = static_cast<double>(grid_w) / width_m;
	const double inv_step_z = static_cast<double>(grid_h) / height_m;

	std::vector<double> xs;
	xs.reserve(64);
	int64_t newly_set = 0;

	for (const std::vector<Vec2d> &poly : polygons) {
		const size_t n = poly.size();
		if (n < 3) {
			continue;
		}
		bool ok = true;
		double min_z = poly[0].y;
		double max_z = poly[0].y;
		for (const Vec2d &v : poly) {
			if (!is_finite2(v) || std::abs(v.x) > MAX_COORD || std::abs(v.y) > MAX_COORD) {
				ok = false;
				break;
			}
			min_z = std::min(min_z, v.y);
			max_z = std::max(max_z, v.y);
		}
		if (!ok || max_z <= origin_z || min_z >= origin_z + height_m) {
			continue;
		}

		const double z_lo_d = std::floor((min_z - origin_z) * inv_step_z - 0.5);
		const double z_hi_d = std::ceil((max_z - origin_z) * inv_step_z - 0.5);
		const int32_t iz0 = static_cast<int32_t>(
				std::max(0.0, std::min(static_cast<double>(grid_h - 1), z_lo_d)));
		const int32_t iz1 = static_cast<int32_t>(
				std::max(0.0, std::min(static_cast<double>(grid_h - 1), z_hi_d)));

		for (int32_t iz = iz0; iz <= iz1; ++iz) {
			const double pz = origin_z + (static_cast<double>(iz) + 0.5) * step_z;
			xs.clear();
			for (size_t i = 0, j = n - 1; i < n; j = i++) {
				const Vec2d &a = poly[j];
				const Vec2d &b = poly[i];
				if ((a.y > pz) != (b.y > pz)) {
					const double x_int = a.x + (pz - a.y) * (b.x - a.x) / (b.y - a.y);
					xs.push_back(x_int);
				}
			}
			if (xs.size() < 2) {
				continue;
			}
			std::sort(xs.begin(), xs.end());
			const size_t row_base = static_cast<size_t>(iz) * static_cast<size_t>(grid_w);
			for (size_t k = 0; k + 1 < xs.size(); k += 2) {
				const double u = (xs[k] - origin_x) * inv_step_x - 0.5;
				const double v = (xs[k + 1] - origin_x) * inv_step_x - 0.5;
				const double start_d = std::floor(u) + 1.0;
				const double end_d = std::ceil(v);
				if (end_d <= 0.0 || start_d >= static_cast<double>(grid_w)) {
					continue;
				}
				const int32_t ix0 = static_cast<int32_t>(
						std::max(0.0, std::min(static_cast<double>(grid_w), start_d)));
				const int32_t ix1 = static_cast<int32_t>(
						std::max(0.0, std::min(static_cast<double>(grid_w), end_d)));
				for (int32_t ix = ix0; ix < ix1; ++ix) {
					const size_t bit = row_base + static_cast<size_t>(ix);
					const uint8_t mask = static_cast<uint8_t>(1u << (bit & 7u));
					uint8_t &byte = bitset_io[bit >> 3];
					if ((byte & mask) == 0u) {
						byte |= mask;
						++newly_set;
					}
				}
			}
		}
	}
	return newly_set;
}

} // namespace ttvis
