#include "occlusion_core.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <limits>

namespace ttocc {

namespace {

constexpr double EPS_STEP = 1.0e-5;

inline bool approx_eq(double a, double b) {
	return std::abs(a - b) <= EPS_STEP * std::max(1.0, std::max(std::abs(a), std::abs(b)));
}

inline double smoothstep_d(double from, double to, double s) {
	if (from == to) {
		return s < from ? 0.0 : 1.0;
	}
	double t = (s - from) / (to - from);
	if (t < 0.0) {
		t = 0.0;
	} else if (t > 1.0) {
		t = 1.0;
	}
	return t * t * (3.0 - 2.0 * t);
}

inline int32_t floor_clamped(double v, int32_t lo, int32_t hi) {
	if (!std::isfinite(v)) {
		return v < 0.0 ? lo : hi;
	}
	const double f = std::floor(v);
	if (f <= static_cast<double>(lo)) {
		return lo;
	}
	if (f >= static_cast<double>(hi)) {
		return hi;
	}
	return static_cast<int32_t>(f);
}

inline RectI intersect_rect(const RectI &a, const RectI &b) {
	if (!a.has_area() || !b.has_area()) {
		return RectI{};
	}
	const int32_t x0 = std::max(a.x, b.x);
	const int32_t y0 = std::max(a.y, b.y);
	const int32_t x1 = std::min(a.end_x(), b.end_x());
	const int32_t y1 = std::min(a.end_y(), b.end_y());
	if (x1 <= x0 || y1 <= y0) {
		return RectI{};
	}
	return RectI{ x0, y0, x1 - x0, y1 - y0 };
}

inline bool rects_intersect(const RectI &a, const RectI &b) {
	// Matches Godot Rect2i.intersects(other, include_borders=false): strict overlap.
	if (!a.has_area() || !b.has_area()) {
		return false;
	}
	return a.x < b.end_x() && a.end_x() > b.x && a.y < b.end_y() && a.end_y() > b.y;
}

inline RectI merge_rect(const RectI &a, const RectI &b) {
	const int32_t x0 = std::min(a.x, b.x);
	const int32_t y0 = std::min(a.y, b.y);
	const int32_t x1 = std::max(a.end_x(), b.end_x());
	const int32_t y1 = std::max(a.end_y(), b.end_y());
	return RectI{ x0, y0, x1 - x0, y1 - y0 };
}

struct Mark {
	std::array<float, MARK_STRIDE> v{};
};

inline bool mark_finite(const float *p) {
	for (int32_t k = 0; k < MARK_STRIDE; ++k) {
		if (!std::isfinite(p[k])) {
			return false;
		}
	}
	return true;
}

inline bool mark_less(const Mark &a, const Mark &b) {
	for (int32_t k = 0; k < MARK_STRIDE; ++k) {
		if (a.v[k] != b.v[k]) {
			return a.v[k] < b.v[k];
		}
	}
	return false;
}

inline bool mark_eq(const Mark &a, const Mark &b) {
	for (int32_t k = 0; k < MARK_STRIDE; ++k) {
		if (a.v[k] != b.v[k]) {
			return false;
		}
	}
	return true;
}

inline int mark_cmp(const Mark &a, const Mark &b) {
	for (int32_t k = 0; k < MARK_STRIDE; ++k) {
		if (a.v[k] < b.v[k]) {
			return -1;
		}
		if (a.v[k] > b.v[k]) {
			return 1;
		}
	}
	return 0;
}

inline RectI texels_rect(
		double origin_x,
		double origin_z,
		int32_t size_x,
		int32_t size_z,
		double step,
		double x,
		double z,
		double ex,
		double ez) {
	if (size_x <= 0 || size_z <= 0 || !std::isfinite(ex) || !std::isfinite(ez) || ex < 0.0 || ez < 0.0) {
		return RectI{};
	}
	const double inv = 1.0 / step;
	const double fx0 = (x - ex - origin_x) * inv;
	const double fx1 = (x + ex - origin_x) * inv;
	const double fz0 = (z - ez - origin_z) * inv;
	const double fz1 = (z + ez - origin_z) * inv;
	if (fx1 < 0.0 || fx0 > static_cast<double>(size_x - 1) ||
			fz1 < 0.0 || fz0 > static_cast<double>(size_z - 1)) {
		return RectI{};
	}
	const int32_t i0 = floor_clamped(fx0, 0, size_x - 1);
	const int32_t i1 = floor_clamped(fx1, 0, size_x - 1);
	const int32_t j0 = floor_clamped(fz0, 0, size_z - 1);
	const int32_t j1 = floor_clamped(fz1, 0, size_z - 1);
	if (i1 < i0 || j1 < j0) {
		return RectI{};
	}
	return RectI{ i0, j0, i1 - i0 + 1, j1 - j0 + 1 };
}

inline RectI box_span_rect(
		double origin_x,
		double origin_z,
		int32_t size_x,
		int32_t size_z,
		double step,
		double x,
		double z,
		double yaw,
		double hx,
		double hz,
		double far_m) {
	if (!std::isfinite(far_m)) {
		return RectI{};
	}
	const double cs = std::abs(std::cos(yaw));
	const double sn = std::abs(std::sin(yaw));
	const double ex = cs * hx + sn * hz + far_m;
	const double ez = sn * hx + cs * hz + far_m;
	return texels_rect(origin_x, origin_z, size_x, size_z, step, x, z, ex, ez);
}

inline RectI mark_span(
		const Mark &m, double origin_x, double origin_z, int32_t size_x, int32_t size_z, double step) {
	if (m.v[0] < 0.5f) {
		const double r = static_cast<double>(m.v[7]);
		if (r < 0.0) {
			return RectI{};
		}
		const double reach = r + soft(r, step);
		return texels_rect(
				origin_x, origin_z, size_x, size_z, step, static_cast<double>(m.v[2]), static_cast<double>(m.v[3]), reach, reach);
	}
	const double f = far_of(static_cast<double>(m.v[7]), static_cast<double>(m.v[8]), step);
	return box_span_rect(
			origin_x,
			origin_z,
			size_x,
			size_z,
			step,
			static_cast<double>(m.v[2]),
			static_cast<double>(m.v[3]),
			static_cast<double>(m.v[4]),
			static_cast<double>(m.v[5]),
			static_cast<double>(m.v[6]),
			f);
}

inline void raster_disc(
		float *data,
		double origin_x,
		double origin_z,
		int32_t size_x,
		int32_t size_z,
		double step,
		const RectI &win,
		int32_t ch,
		double x,
		double z,
		double r,
		double weight) {
	if (ch < 0 || ch >= 2 || r < 0.0) {
		return;
	}
	const double band = soft(r, step);
	const double reach = r + band;
	const RectI span = intersect_rect(
			texels_rect(origin_x, origin_z, size_x, size_z, step, x, z, reach, reach), win);
	if (!span.has_area()) {
		return;
	}
	const double full = std::max(r - band, 0.0);
	const double full2 = full * full;
	const double reach2 = reach * reach;
	const double lo_edge = r - band;
	const int32_t i0 = span.x;
	const int32_t i1 = span.end_x() - 1;
	const int32_t j0 = span.y;
	const int32_t j1 = span.end_y() - 1;
	for (int32_t j = j0; j <= j1; ++j) {
		const double dz = origin_z + (static_cast<double>(j) + 0.5) * step - z;
		const double dz2 = dz * dz;
		const int64_t row = static_cast<int64_t>(j) * static_cast<int64_t>(size_x);
		for (int32_t i = i0; i <= i1; ++i) {
			const double dx = origin_x + (static_cast<double>(i) + 0.5) * step - x;
			const double d2 = dx * dx + dz2;
			if (d2 >= reach2) {
				continue;
			}
			const double cov = (d2 <= full2) ? 1.0 : (1.0 - smoothstep_d(lo_edge, reach, std::sqrt(d2)));
			const float v = static_cast<float>(cov * weight);
			const int64_t at = (row + static_cast<int64_t>(i)) * CHANNELS + ch;
			if (v > data[at]) {
				data[at] = v;
			}
		}
	}
}

inline void raster_box(
		float *data,
		double origin_x,
		double origin_z,
		int32_t size_x,
		int32_t size_z,
		double step,
		const RectI &win,
		double x,
		double z,
		double yaw,
		double hx,
		double hz,
		double reach_x,
		double reach_y,
		double corner,
		double foot_x,
		double foot_y) {
	if (hx < 0.0 || hz < 0.0) {
		return;
	}
	const double min_h = std::min(hx, hz);
	const double r = std::clamp(corner, 0.0, min_h);
	const double inner_x = hx - r;
	const double inner_z = hz - r;
	const double sx = soft(reach_x, step);
	const double sy = soft(reach_y, step);
	const double lo_x = reach_x - sx;
	const double lo_y = reach_y - sy;
	const double hi_x = reach_x < 0.0 ? -std::numeric_limits<double>::infinity() : (reach_x + sx);
	const double hi_y = reach_y < 0.0 ? -std::numeric_limits<double>::infinity() : (reach_y + sy);
	const double far_m = std::max(hi_x, hi_y);
	if (!std::isfinite(far_m)) {
		return;
	}
	const RectI span = intersect_rect(
			box_span_rect(origin_x, origin_z, size_x, size_z, step, x, z, yaw, hx, hz, far_m), win);
	if (!span.has_area()) {
		return;
	}
	const double cs = std::cos(yaw);
	const double sn = std::sin(yaw);
	const bool footed = foot_y > 0.0;
	const float fx_f = static_cast<float>(foot_x);
	const float fy_f = static_cast<float>(foot_y);
	const int32_t i0 = span.x;
	const int32_t i1 = span.end_x() - 1;
	const int32_t j0 = span.y;
	const int32_t j1 = span.end_y() - 1;
	for (int32_t j = j0; j <= j1; ++j) {
		const double dz = origin_z + (static_cast<double>(j) + 0.5) * step - z;
		const int64_t row = static_cast<int64_t>(j) * static_cast<int64_t>(size_x);
		for (int32_t i = i0; i <= i1; ++i) {
			const double dx = origin_x + (static_cast<double>(i) + 0.5) * step - x;
			const double lx = std::abs(dx * cs + dz * sn) - inner_x;
			const double lz = std::abs(-dx * sn + dz * cs) - inner_z;
			double d = std::min(std::max(lx, lz), 0.0) - r;
			if (lx > 0.0 || lz > 0.0) {
				const double ox = lx > 0.0 ? lx : 0.0;
				const double oz = lz > 0.0 ? lz : 0.0;
				d += std::sqrt(ox * ox + oz * oz);
			}
			if (d >= far_m) {
				continue;
			}
			const int64_t at = (row + static_cast<int64_t>(i)) * CHANNELS;
			bool wrote = false;
			if (d < hi_x) {
				const float v = static_cast<float>(d <= lo_x ? 1.0 : (1.0 - smoothstep_d(lo_x, hi_x, d)));
				if (v > data[at + POOL_CH]) {
					data[at + POOL_CH] = v;
					wrote = true;
				}
			}
			if (d < hi_y) {
				const float v = static_cast<float>(d <= lo_y ? 1.0 : (1.0 - smoothstep_d(lo_y, hi_y, d)));
				if (v > data[at + CORE_CH]) {
					data[at + CORE_CH] = v;
					wrote = true;
				}
			}
			if (wrote && footed) {
				data[at + FOOT_CH] = fx_f;
				data[at + FOOT_CH + 1] = fy_f;
			}
		}
	}
}

inline void raster_mark(
		float *data,
		double origin_x,
		double origin_z,
		int32_t size_x,
		int32_t size_z,
		double step,
		const RectI &win,
		const Mark &m) {
	if (m.v[0] < 0.5f) {
		if (m.v[1] < 0.0f || m.v[1] >= 2.0f) {
			return;
		}
		const double w = m.v[9] > 0.0f ? static_cast<double>(m.v[9]) : 1.0;
		raster_disc(
				data,
				origin_x,
				origin_z,
				size_x,
				size_z,
				step,
				win,
				static_cast<int32_t>(m.v[1]),
				static_cast<double>(m.v[2]),
				static_cast<double>(m.v[3]),
				static_cast<double>(m.v[7]),
				w);
	} else {
		raster_box(
				data,
				origin_x,
				origin_z,
				size_x,
				size_z,
				step,
				win,
				static_cast<double>(m.v[2]),
				static_cast<double>(m.v[3]),
				static_cast<double>(m.v[4]),
				static_cast<double>(m.v[5]),
				static_cast<double>(m.v[6]),
				static_cast<double>(m.v[7]),
				static_cast<double>(m.v[8]),
				static_cast<double>(m.v[9]),
				static_cast<double>(m.v[10]),
				static_cast<double>(m.v[11]));
	}
}

inline void wipe_rect(float *data, int32_t size_x, const RectI &rect) {
	const size_t row_bytes = static_cast<size_t>(rect.w) * CHANNELS * sizeof(float);
	for (int32_t j = rect.y; j < rect.end_y(); ++j) {
		const int64_t at = (static_cast<int64_t>(j) * static_cast<int64_t>(size_x) + rect.x) * CHANNELS;
		std::memset(data + at, 0, row_bytes);
	}
}

} // namespace

double soft(double reach, double step) {
	return std::max(0.45 * reach, 0.5 * step);
}

double cover(double d, double reach, double step) {
	const double band = soft(reach, step);
	return 1.0 - smoothstep_d(reach - band, reach + band, d);
}

double far_of(double reach_x, double reach_y, double step) {
	double far_m = -std::numeric_limits<double>::infinity();
	if (reach_x >= 0.0) {
		far_m = reach_x + soft(reach_x, step);
	}
	if (reach_y >= 0.0) {
		far_m = std::max(far_m, reach_y + soft(reach_y, step));
	}
	return far_m;
}

std::vector<RectI> join_rects(const std::vector<RectI> &rects) {
	std::vector<RectI> out;
	out.reserve(rects.size());
	for (const RectI &rect : rects) {
		if (!rect.has_area()) {
			continue;
		}
		RectI grown = rect;
		int64_t k = static_cast<int64_t>(out.size()) - 1;
		while (k >= 0) {
			if (rects_intersect(out[static_cast<size_t>(k)], grown)) {
				grown = merge_rect(grown, out[static_cast<size_t>(k)]);
				out.erase(out.begin() + k);
				k = static_cast<int64_t>(out.size());
			}
			--k;
		}
		out.push_back(grown);
	}
	return out;
}

uint16_t float_to_half(float value) {
	uint32_t bits = 0;
	std::memcpy(&bits, &value, sizeof(bits));
	const uint32_t sign = (bits >> 16) & 0x8000u;
	const uint32_t exp = (bits >> 23) & 0xFFu;
	const uint32_t mant = bits & 0x7FFFFFu;

	if (exp == 0xFFu) {
		if (mant != 0u) {
			return 0u; // NaN -> 0
		}
		return static_cast<uint16_t>(sign | 0x7BFFu); // clamp +-Inf to +-65504
	}

	const int32_t unbiased = static_cast<int32_t>(exp) - 127;
	const int32_t half_exp = unbiased + 15;

	if (half_exp >= 31) {
		return static_cast<uint16_t>(sign | 0x7BFFu); // clamp overflow to +-65504
	}
	if (half_exp <= 0) {
		if (half_exp < -10) {
			return static_cast<uint16_t>(sign);
		}
		const uint32_t full_mant = (exp == 0u ? 0u : 0x800000u) | mant;
		const uint32_t shift = static_cast<uint32_t>(14 - half_exp);
		const uint32_t half_mant = full_mant >> shift;
		const uint32_t rem = full_mant & ((1u << shift) - 1u);
		const uint32_t halfway = 1u << (shift - 1u);
		uint32_t rounded = half_mant;
		if (rem > halfway || (rem == halfway && (half_mant & 1u) != 0u)) {
			++rounded;
		}
		return static_cast<uint16_t>(sign | rounded);
	}

	uint32_t rounded = (static_cast<uint32_t>(half_exp) << 10) | (mant >> 13);
	const uint32_t rem = mant & 0x1FFFu;
	if (rem > 0x1000u || (rem == 0x1000u && (rounded & 1u) != 0u)) {
		++rounded;
		if ((rounded & 0x7C00u) >= 0x7C00u) {
			return static_cast<uint16_t>(sign | 0x7BFFu);
		}
	}
	return static_cast<uint16_t>(sign | rounded);
}

float half_to_float(uint16_t bits) {
	const uint32_t sign = static_cast<uint32_t>(bits & 0x8000u) << 16;
	const uint32_t exp = (bits >> 10) & 0x1Fu;
	const uint32_t mant = bits & 0x03FFu;
	uint32_t fbits = 0;
	if (exp == 0u) {
		if (mant == 0u) {
			fbits = sign;
		} else {
			int32_t e = -14;
			uint32_t m = mant;
			while ((m & 0x0400u) == 0u) {
				m <<= 1;
				--e;
			}
			m &= 0x03FFu;
			fbits = sign | (static_cast<uint32_t>(e + 127) << 23) | (m << 13);
		}
	} else if (exp == 31u) {
		fbits = sign | 0x7F800000u | (mant << 13);
	} else {
		fbits = sign | ((exp + 112u) << 23) | (mant << 13);
	}
	float out = 0.0f;
	std::memcpy(&out, &fbits, sizeof(out));
	return out;
}

void pack_rgbaf_to_rgbah(const float *src, int64_t texel_count, uint16_t *dst) {
	if (src == nullptr || dst == nullptr || texel_count <= 0) {
		return;
	}
	const int64_t total = texel_count * CHANNELS;
	for (int64_t i = 0; i < total; ++i) {
		uint32_t bits = 0;
		std::memcpy(&bits, &src[i], sizeof(bits));
		if ((bits & 0x7FFFFFFFu) == 0u) {
			dst[i] = static_cast<uint16_t>((bits >> 16) & 0x8000u);
		} else {
			dst[i] = float_to_half(src[i]);
		}
	}
}

BakeOutput bake_occlusion_inplace(const BakeInput &in, float *data, int64_t data_floats) {
	BakeOutput out;
	if (in.size_x <= 0 || in.size_z <= 0 || in.size_x > MAX_SIDE || in.size_z > MAX_SIDE) {
		return out;
	}
	if (!std::isfinite(in.origin_x) || !std::isfinite(in.origin_z) || !std::isfinite(in.texel_m)) {
		return out;
	}
	const int64_t texel_count = static_cast<int64_t>(in.size_x) * static_cast<int64_t>(in.size_z);
	const int64_t expected_floats = texel_count * CHANNELS;
	if (data == nullptr || data_floats < expected_floats) {
		return out;
	}

	const double eff_step = std::max(in.texel_m, MIN_TEXEL_M);

	// Load and sanitize new marks, then sort deterministically.
	std::vector<Mark> marks;
	if (in.new_marks != nullptr && in.new_mark_count > 0) {
		marks.reserve(static_cast<size_t>(in.new_mark_count));
		for (int32_t i = 0; i < in.new_mark_count; ++i) {
			const float *p = in.new_marks + static_cast<int64_t>(i) * MARK_STRIDE;
			if (!mark_finite(p)) {
				continue;
			}
			Mark m;
			std::memcpy(m.v.data(), p, MARK_STRIDE * sizeof(float));
			marks.push_back(m);
		}
		std::sort(marks.begin(), marks.end(), mark_less);
	}

	out.sorted_marks.resize(marks.size() * MARK_STRIDE);
	if (!marks.empty()) {
		for (size_t i = 0; i < marks.size(); ++i) {
			std::memcpy(out.sorted_marks.data() + i * MARK_STRIDE, marks[i].v.data(), MARK_STRIDE * sizeof(float));
		}
	}

	// Determine whether whole bake is needed or differential dirty rects suffice.
	bool whole = (in.prev_size_x != in.size_x ||
			in.prev_size_z != in.size_z ||
			!approx_eq(in.prev_origin_x, in.origin_x) ||
			!approx_eq(in.prev_origin_z, in.origin_z) ||
			!approx_eq(in.prev_texel_m, eff_step));

	std::vector<RectI> dirty;
	if (!whole) {
		std::vector<Mark> prev;
		if (in.prev_marks != nullptr && in.prev_mark_count > 0) {
			prev.reserve(static_cast<size_t>(in.prev_mark_count));
			for (int32_t i = 0; i < in.prev_mark_count; ++i) {
				const float *p = in.prev_marks + static_cast<int64_t>(i) * MARK_STRIDE;
				if (!mark_finite(p)) {
					continue;
				}
				Mark m;
				std::memcpy(m.v.data(), p, MARK_STRIDE * sizeof(float));
				prev.push_back(m);
			}
			// Guard against unsorted caller prev_marks.
			if (!std::is_sorted(prev.begin(), prev.end(), mark_less)) {
				std::sort(prev.begin(), prev.end(), mark_less);
			}
		}

		// Exact sorted equality check -> 0 texels rewritten.
		bool identical = (prev.size() == marks.size());
		if (identical) {
			for (size_t i = 0; i < marks.size(); ++i) {
				if (!mark_eq(prev[i], marks[i])) {
					identical = false;
					break;
				}
			}
		}
		if (identical) {
			if (in.pack_rgbah && in.force_pack_rgbah) {
				out.rgbah.resize(static_cast<size_t>(expected_floats));
				pack_rgbaf_to_rgbah(data, texel_count, out.rgbah.data());
			}
			return out;
		}

		// Sorted symmetric set difference (matching GDScript Dictionary before/after).
		std::vector<RectI> changed_rects;
		size_t ia = 0;
		size_t ib = 0;
		while (ia < prev.size() || ib < marks.size()) {
			if (ia < prev.size() && ib < marks.size()) {
				const int c = mark_cmp(prev[ia], marks[ib]);
				if (c == 0) {
					const Mark cur = prev[ia];
					while (ia < prev.size() && mark_eq(prev[ia], cur)) {
						++ia;
					}
					while (ib < marks.size() && mark_eq(marks[ib], cur)) {
						++ib;
					}
					continue;
				}
				if (c < 0) {
					const Mark cur = prev[ia];
					changed_rects.push_back(
							mark_span(cur, in.origin_x, in.origin_z, in.size_x, in.size_z, eff_step));
					while (ia < prev.size() && mark_eq(prev[ia], cur)) {
						++ia;
					}
				} else {
					const Mark cur = marks[ib];
					changed_rects.push_back(
							mark_span(cur, in.origin_x, in.origin_z, in.size_x, in.size_z, eff_step));
					while (ib < marks.size() && mark_eq(marks[ib], cur)) {
						++ib;
					}
				}
			} else if (ia < prev.size()) {
				const Mark cur = prev[ia];
				changed_rects.push_back(
						mark_span(cur, in.origin_x, in.origin_z, in.size_x, in.size_z, eff_step));
				while (ia < prev.size() && mark_eq(prev[ia], cur)) {
					++ia;
				}
			} else {
				const Mark cur = marks[ib];
				changed_rects.push_back(
						mark_span(cur, in.origin_x, in.origin_z, in.size_x, in.size_z, eff_step));
				while (ib < marks.size() && mark_eq(marks[ib], cur)) {
					++ib;
				}
			}
			if (static_cast<int32_t>(changed_rects.size()) > MAX_DIRTY) {
				whole = true;
				break;
			}
		}

		if (!whole) {
			dirty = join_rects(changed_rects);
			int64_t dirty_area = 0;
			for (const RectI &r : dirty) {
				dirty_area += r.area();
			}
			if (static_cast<double>(dirty_area) > FULL_SHARE * static_cast<double>(texel_count)) {
				whole = true;
			}
		}
	}

	const RectI full_win{ 0, 0, in.size_x, in.size_z };
	if (whole) {
		out.whole = true;
		std::memset(data, 0, static_cast<size_t>(expected_floats) * sizeof(float));
		for (const Mark &m : marks) {
			raster_mark(data, in.origin_x, in.origin_z, in.size_x, in.size_z, eff_step, full_win, m);
		}
		out.texels_written = texel_count;
	} else {
		int64_t written = 0;
		for (const RectI &rect : dirty) {
			if (!rect.has_area()) {
				continue;
			}
			wipe_rect(data, in.size_x, rect);
			const double lo_x = in.origin_x + static_cast<double>(rect.x) * eff_step;
			const double lo_z = in.origin_z + static_cast<double>(rect.y) * eff_step;
			const double hi_x = in.origin_x + static_cast<double>(rect.end_x()) * eff_step;
			const double hi_z = in.origin_z + static_cast<double>(rect.end_y()) * eff_step;
			for (const Mark &m : marks) {
				const double mx = static_cast<double>(m.v[2]);
				const double mz = static_cast<double>(m.v[3]);
				const double hx = std::max(0.0, static_cast<double>(m.v[5]));
				const double hz = std::max(0.0, static_cast<double>(m.v[6]));
				const double rmax = std::max(0.0, std::max(static_cast<double>(m.v[7]), static_cast<double>(m.v[8])));
				const double reach = hx + hz + 1.5 * rmax + eff_step;
				if (mx + reach < lo_x || mx - reach > hi_x || mz + reach < lo_z || mz - reach > hi_z) {
					continue;
				}
				raster_mark(data, in.origin_x, in.origin_z, in.size_x, in.size_z, eff_step, rect, m);
			}
			written += rect.area();
		}
		out.texels_written = written;
	}

	if (in.pack_rgbah && (out.texels_written > 0 || in.force_pack_rgbah)) {
		out.rgbah.resize(static_cast<size_t>(expected_floats));
		pack_rgbaf_to_rgbah(data, texel_count, out.rgbah.data());
	}
	return out;
}

BakeOutput bake_occlusion(const BakeInput &in, std::vector<float> &data) {
	if (in.size_x <= 0 || in.size_z <= 0 || in.size_x > MAX_SIDE || in.size_z > MAX_SIDE) {
		return BakeOutput{};
	}
	const int64_t expected_floats =
			static_cast<int64_t>(in.size_x) * static_cast<int64_t>(in.size_z) * CHANNELS;
	if (static_cast<int64_t>(data.size()) != expected_floats) {
		data.assign(static_cast<size_t>(expected_floats), 0.0f);
	}
	return bake_occlusion_inplace(in, data.data(), static_cast<int64_t>(data.size()));
}

} // namespace ttocc
