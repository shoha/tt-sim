// Pure C++ implementation of ProcgenMannerFit (fit, stand_off, mean_colour).
// See manner_fit_core.h for the float32/double precision contract.
#include "manner_fit_core.h"

#include <cmath>
#include <limits>
#include <vector>

namespace ttmanner {

namespace {

inline Vec3f v_add(const Vec3f &a, const Vec3f &b) {
	return { a.x + b.x, a.y + b.y, a.z + b.z };
}

inline Vec3f v_sub(const Vec3f &a, const Vec3f &b) {
	return { a.x - b.x, a.y - b.y, a.z - b.z };
}

inline Vec3f v_neg(const Vec3f &a) {
	return { -a.x, -a.y, -a.z };
}

inline Vec3f v_mul(const Vec3f &a, float s) {
	return { a.x * s, a.y * s, a.z * s };
}

inline Vec3f v_div(const Vec3f &a, float s) {
	return { a.x / s, a.y / s, a.z / s };
}

inline bool v_eq(const Vec3f &a, const Vec3f &b) {
	return a.x == b.x && a.y == b.y && a.z == b.z;
}

inline float v_dot(const Vec3f &a, const Vec3f &b) {
	return a.x * b.x + a.y * b.y + a.z * b.z;
}

inline Vec3f v_cross(const Vec3f &a, const Vec3f &b) {
	return {
		a.y * b.z - a.z * b.y,
		a.z * b.x - a.x * b.z,
		a.x * b.y - a.y * b.x,
	};
}

inline float v_length_squared(const Vec3f &a) {
	return a.x * a.x + a.y * a.y + a.z * a.z;
}

inline float v_length(const Vec3f &a) {
	return std::sqrt(v_length_squared(a));
}

inline Vec3f v_normalized(const Vec3f &a) {
	float l = v_length_squared(a);
	if (l == 0.0f) {
		return { 0.0f, 0.0f, 0.0f };
	}
	l = std::sqrt(l);
	return { a.x / l, a.y / l, a.z / l };
}

inline Vec3f canonical(const Vec3f &d) {
	if ((double)d.x < -1e-6 ||
			(std::fabs((double)d.x) <= 1e-6 &&
					((double)d.y < -1e-6 || (std::fabs((double)d.y) <= 1e-6 && (double)d.z < 0.0)))) {
		return v_neg(d);
	}
	return d;
}

inline void add_axis(Vec3f *axes, int &axis_count, const Vec3f &d) {
	for (int i = 0; i < axis_count; ++i) {
		if (std::fabs((double)v_dot(axes[i], d)) > 0.999) {
			return;
		}
	}
	if (axis_count < 12) {
		axes[axis_count++] = d;
	}
}

inline double extent_of(const std::vector<Vec3f> &points, const Vec3f &axis) {
	double lo = std::numeric_limits<double>::infinity();
	double hi = -std::numeric_limits<double>::infinity();
	for (const Vec3f &p : points) {
		double t = (double)v_dot(p, axis);
		if (t <= lo) {
			lo = t;
		}
		if (t >= hi) {
			hi = t;
		}
	}
	return hi - lo;
}

inline FitResult make_frame(const std::vector<Vec3f> &points, const Vec3f &u, const Vec3f &v, const Vec3f &n) {
	double lo_x = std::numeric_limits<double>::infinity();
	double lo_y = std::numeric_limits<double>::infinity();
	double lo_z = std::numeric_limits<double>::infinity();
	double hi_x = -std::numeric_limits<double>::infinity();
	double hi_y = -std::numeric_limits<double>::infinity();
	double hi_z = -std::numeric_limits<double>::infinity();
	for (const Vec3f &p : points) {
		double tx = (double)v_dot(p, u);
		double ty = (double)v_dot(p, v);
		double tz = (double)v_dot(p, n);
		if (tx <= lo_x) {
			lo_x = tx;
		}
		if (tx >= hi_x) {
			hi_x = tx;
		}
		if (ty <= lo_y) {
			lo_y = ty;
		}
		if (ty >= hi_y) {
			hi_y = ty;
		}
		if (tz <= lo_z) {
			lo_z = tz;
		}
		if (tz >= hi_z) {
			hi_z = tz;
		}
	}
	Vec3f origin = v_add(v_add(v_mul(u, (float)lo_x), v_mul(v, (float)lo_y)), v_mul(n, (float)((lo_z + hi_z) * 0.5)));
	double u_len = hi_x - lo_x;
	double v_len = hi_y - lo_y;
	double thickness = hi_z - lo_z;
	// Match GDScript: origin + u * (hi_x - lo_x) * 0.5 + v * (hi_y - lo_y) * 0.5
	Vec3f centre = v_add(
			v_add(origin, v_mul(v_mul(u, (float)u_len), 0.5f)),
			v_mul(v_mul(v, (float)v_len), 0.5f));
	FitResult out;
	out.valid = true;
	out.origin = origin;
	out.u = u;
	out.v = v;
	out.n = n;
	out.u_len = u_len;
	out.v_len = v_len;
	out.thickness = thickness;
	out.centre = centre;
	return out;
}

inline double godot_snapped(double value, double step) {
	if (step != 0.0) {
		return std::floor(value / step + 0.5) * step;
	}
	return value;
}

} // namespace

FitResult fit_piece(
		const Vec3f *vertices,
		int32_t vertex_count,
		const Vec3f *normals,
		int32_t normal_count,
		const Range *ranges,
		int32_t range_count) {
	constexpr Vec3f V_UP{ 0.0f, 1.0f, 0.0f };
	constexpr Vec3f V_RIGHT{ 1.0f, 0.0f, 0.0f };
	constexpr Vec3f V_ZERO{ 0.0f, 0.0f, 0.0f };

	if (vertices == nullptr || vertex_count <= 0 || ranges == nullptr || range_count <= 0) {
		return FitResult{};
	}
	int32_t eff_normal_count = (normals != nullptr && normal_count > 0) ? normal_count : 0;

	int32_t total_points = 0;
	for (int32_t ri = 0; ri < range_count; ++ri) {
		int32_t from = ranges[ri].from < 0 ? 0 : ranges[ri].from;
		int32_t to = ranges[ri].to < vertex_count ? ranges[ri].to : vertex_count;
		if (to > from) {
			total_points += to - from;
		}
	}
	if (total_points <= 0) {
		return FitResult{};
	}

	std::vector<Vec3f> points;
	points.reserve((size_t)total_points);
	Vec3f axes[24];
	int axis_count = 0;
	Vec3f last = V_ZERO;
	bool has_last = false;

	for (int32_t ri = 0; ri < range_count; ++ri) {
		int32_t from = ranges[ri].from < 0 ? 0 : ranges[ri].from;
		int32_t to = ranges[ri].to < vertex_count ? ranges[ri].to : vertex_count;
		if (to <= from) {
			continue;
		}
		points.insert(points.end(), vertices + from, vertices + to);
		int32_t with_normal = to < eff_normal_count ? to : eff_normal_count;
		if (with_normal > from) {
			for (int32_t k = from; k < with_normal; ++k) {
				const Vec3f &raw = normals[k];
				if (has_last && v_eq(raw, last)) {
					continue;
				}
				has_last = true;
				last = raw;
				add_axis(axes, axis_count, canonical(v_normalized(raw)));
			}
		}
		int32_t after = with_normal > from ? with_normal : from;
		if (to > after) {
			if (!(has_last && v_eq(V_UP, last))) {
				has_last = true;
				last = V_UP;
				add_axis(axes, axis_count, canonical(V_UP));
			}
		}
	}

	int faces = axis_count;
	for (int i = 0; i < faces; ++i) {
		for (int j = i + 1; j < faces; ++j) {
			Vec3f e = v_cross(axes[i], axes[j]);
			if ((double)v_length(e) < 0.1) {
				continue;
			}
			e = canonical(v_normalized(e));
			bool known = false;
			for (int k = 0; k < axis_count; ++k) {
				if (std::fabs((double)v_dot(axes[k], e)) > 0.999) {
					known = true;
					break;
				}
			}
			if (!known && axis_count < 24) {
				axes[axis_count++] = e;
			}
		}
	}

	bool flat = true;
	for (int i = 0; i < axis_count; ++i) {
		if (std::fabs((double)v_dot(axes[i], axes[0])) < 0.999) {
			flat = false;
		}
	}
	if (flat) {
		Vec3f n0 = axes[0];
		Vec3f u = v_cross(n0, V_UP);
		u = (double)v_length(u) > 0.1 ? v_normalized(u) : V_RIGHT;
		Vec3f v = v_normalized(v_cross(u, n0));
		if ((double)v.y < 0.0 && std::fabs((double)v.y) > 0.1) {
			v = v_neg(v);
		}
		return make_frame(points, u, v, n0);
	}

	Vec3f u = V_ZERO;
	Vec3f v = V_ZERO;
	double best = -1.0;
	double extents[24];
	for (int i = 0; i < axis_count; ++i) {
		double ext = extent_of(points, axes[i]);
		extents[i] = ext;
		if (ext > best + 1e-6) {
			best = ext;
			u = axes[i];
		}
	}
	best = -1.0;
	for (int k = 0; k < axis_count; ++k) {
		if (std::fabs((double)v_dot(axes[k], u)) < 0.25) {
			double ext = extents[k];
			if (ext > best + 1e-6) {
				best = ext;
				v = axes[k];
			}
		}
	}
	if (v_eq(v, V_ZERO)) {
		v = v_cross(u, V_UP);
		v = (double)v_length(v) > 0.1 ? v_normalized(v) : V_RIGHT;
	}
	v = v_normalized(v_sub(v, v_mul(u, v_dot(u, v))));
	return make_frame(points, u, v, v_normalized(v_cross(u, v)));
}

StandOffResult stand_off(
		const Vec3f &centre,
		const Vec3f *vertices,
		int32_t vertex_count,
		const Range *ranges,
		int32_t range_count,
		const WallFace *faces,
		int32_t face_count,
		double half_thickness,
		double floor_level,
		double eave_level,
		double reach) {
	StandOffResult out;
	if (faces == nullptr || face_count <= 0 || vertices == nullptr || vertex_count <= 0 ||
			ranges == nullptr || range_count <= 0) {
		return out;
	}
	if ((double)centre.y < floor_level - reach || (double)centre.y > eave_level + reach) {
		return out;
	}
	int32_t best = -1;
	double best_gap = reach;
	for (int32_t si = 0; si < face_count; ++si) {
		const WallFace &f = faces[si];
		Vec3f rel = v_sub(centre, f.origin);
		double along = (double)v_dot(rel, f.along);
		if (along < -reach || along > f.length + reach) {
			continue;
		}
		double gap = std::fabs((double)v_dot(rel, f.out) - half_thickness);
		if (gap < best_gap) {
			best_gap = gap;
			best = si;
		}
	}
	if (best < 0) {
		return out;
	}
	const Vec3f &face_origin = faces[best].origin;
	const Vec3f &face_out = faces[best].out;
	double lo = std::numeric_limits<double>::infinity();
	double hi = -std::numeric_limits<double>::infinity();
	for (int32_t ri = 0; ri < range_count; ++ri) {
		int32_t from = ranges[ri].from < 0 ? 0 : ranges[ri].from;
		int32_t to = ranges[ri].to < vertex_count ? ranges[ri].to : vertex_count;
		if (to <= from) {
			continue;
		}
		for (int32_t k = from; k < to; ++k) {
			double d = (double)v_dot(v_sub(vertices[k], face_origin), face_out) - half_thickness;
			if (d <= lo) {
				lo = d;
			}
			if (d >= hi) {
				hi = d;
			}
		}
	}
	out.hit = true;
	out.side = best;
	out.proud = hi;
	out.back = lo;
	return out;
}

Color4f mean_colour(
		const Color4f *colors,
		int32_t color_count,
		const Range *ranges,
		int32_t range_count) {
	if (colors == nullptr || color_count <= 0 || ranges == nullptr || range_count <= 0) {
		return { 1.0f, 1.0f, 1.0f, 1.0f };
	}
	Vec3f sum{ 0.0f, 0.0f, 0.0f };
	int64_t count = 0;
	for (int32_t ri = 0; ri < range_count; ++ri) {
		int32_t from = ranges[ri].from < 0 ? 0 : ranges[ri].from;
		int32_t to = ranges[ri].to < color_count ? ranges[ri].to : color_count;
		if (to <= from) {
			continue;
		}
		for (int32_t k = from; k < to; ++k) {
			sum = v_add(sum, { colors[k].r, colors[k].g, colors[k].b });
		}
		count += (int64_t)(to - from);
	}
	if (count == 0) {
		return { 1.0f, 1.0f, 1.0f, 1.0f };
	}
	sum = v_div(sum, (float)count);
	return {
		(float)godot_snapped((double)sum.x, 0.0001),
		(float)godot_snapped((double)sum.y, 0.0001),
		(float)godot_snapped((double)sum.z, 0.0001),
		1.0f,
	};
}

} // namespace ttmanner
