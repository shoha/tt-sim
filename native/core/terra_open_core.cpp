// Pure engine-agnostic C++17 core for tt-sim's PERF-3A fast map open & ground zone maps.
// ZERO godot-cpp includes. Compiled with -ffp-contract=off (0 arm64 FMA).
#include "terra_open_core.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <limits>
#include <thread>
#include <vector>

#include <FastNoiseLite.h>

namespace ttopen {

namespace {

static constexpr int32_t MAX_THREADS = 8;
static constexpr int64_t THREAD_MIN_SAMPLES = 262144; // 512 x 512
static constexpr int32_t MIN_ROWS_PER_BAND = 16;

inline double gmax(double a, double b) {
	return a > b ? a : b;
}

inline double gmin(double a, double b) {
	return a < b ? a : b;
}

inline double gclamp(double v, double lo, double hi) {
	return v < lo ? lo : (v > hi ? hi : v);
}

inline double glerp(double a, double b, double t) {
	return a + (b - a) * t;
}

inline bool is_equal_approx(double a, double b) {
	if (a == b) {
		return true;
	}
	double tolerance = 0.00001 * std::fabs(a);
	if (tolerance < 0.00001) {
		tolerance = 0.00001;
	}
	return std::fabs(a - b) < tolerance;
}

inline double smoothstep(double from, double to, double s) {
	if (is_equal_approx(from, to)) {
		if (from <= to) {
			return s <= from ? 0.0 : 1.0;
		}
		return s <= to ? 1.0 : 0.0;
	}
	const double x = gclamp((s - from) / (to - from), 0.0, 1.0);
	return x * x * (3.0 - 2.0 * x);
}

inline uint8_t byte_of(double v) {
	// clampi(roundi(v * 255.0), 0, 255); round half away from zero (std::round).
	if (!std::isfinite(v)) {
		return 0;
	}
	const double r = std::round(v * 255.0);
	return uint8_t(r < 0.0 ? 0.0 : (r > 255.0 ? 255.0 : r));
}

inline int32_t roundi_clamped_255(double v) {
	if (!std::isfinite(v)) {
		return 0;
	}
	const double r = std::round(v);
	return int32_t(r < 0.0 ? 0.0 : (r > 255.0 ? 255.0 : r));
}

inline float v2_dist(Vec2f a, Vec2f b) {
	const float dx = a.x - b.x;
	const float dy = a.y - b.y;
	return std::sqrt(dx * dx + dy * dy);
}

inline Vec2f v2_norm(Vec2f v) {
	float l = v.x * v.x + v.y * v.y;
	if (l != 0.0f) {
		l = std::sqrt(l);
		return Vec2f{ v.x / l, v.y / l };
	}
	return Vec2f{ 0.0f, 0.0f };
}

inline float v2_dot(Vec2f a, Vec2f b) {
	return a.x * b.x + a.y * b.y;
}

// Godot Geometry2D::get_closest_point_to_segment in float (real_t).
inline Vec2f closest_point_to_segment(Vec2f pt, Vec2f a, Vec2f b) {
	const Vec2f p{ pt.x - a.x, pt.y - a.y };
	const Vec2f n{ b.x - a.x, b.y - a.y };
	const float l2 = n.x * n.x + n.y * n.y;
	if (l2 < 1e-20f) {
		return a;
	}
	const float d = (n.x * p.x + n.y * p.y) / l2;
	if (d <= 0.0f) {
		return a;
	}
	if (d >= 1.0f) {
		return b;
	}
	return Vec2f{ a.x + n.x * d, a.y + n.y * d };
}

struct NearestResult {
	float dist = std::numeric_limits<float>::infinity();
	int32_t seg = 0;
};

// StartingLandform.nearest_on (distance and segment index, exact float comparison).
inline NearestResult nearest_on(const Vec2f *pts, int32_t count, Vec2f p) {
	NearestResult best;
	if (pts == nullptr || count <= 0) {
		return best;
	}
	if (count == 1) {
		best.dist = v2_dist(p, pts[0]);
		best.seg = 0;
		return best;
	}
	for (int32_t k = 0; k < count - 1; k++) {
		const Vec2f q = closest_point_to_segment(p, pts[k], pts[k + 1]);
		const float d = v2_dist(p, q);
		if (d < best.dist) {
			best.dist = d;
			best.seg = k;
		}
	}
	return best;
}

inline void setup_simplex_smooth(
		fastnoiselite::FastNoiseLite &noise, int32_t seed, float frequency, int32_t octaves) {
	noise.SetNoiseType(fastnoiselite::FastNoiseLite::NoiseType_OpenSimplex2S);
	noise.SetSeed(seed);
	noise.SetFrequency(frequency);
	noise.SetFractalType(fastnoiselite::FastNoiseLite::FractalType_FBm);
	noise.SetFractalOctaves(octaves);
	noise.SetFractalLacunarity(2.0f);
	noise.SetFractalGain(0.5f);
	noise.SetFractalWeightedStrength(0.0f);
	noise.SetFractalPingPongStrength(2.0f);
}

inline int32_t choose_thread_count(int32_t rows, int32_t cols, bool allow_threads) {
	if (!allow_threads || rows < MIN_ROWS_PER_BAND * 2 || cols <= 0) {
		return 1;
	}
	const int64_t area = int64_t(rows) * int64_t(cols);
	if (area < THREAD_MIN_SAMPLES) {
		return 1;
	}
	unsigned hw = std::thread::hardware_concurrency();
	int32_t n = hw > 0 ? int32_t(hw) : 4;
	n = std::min(n, MAX_THREADS);
	n = std::min(n, rows / MIN_ROWS_PER_BAND);
	return std::max<int32_t>(n, 1);
}

inline bool mul_size_ok(size_t a, size_t b, size_t &out) {
	if (a != 0 && b > std::numeric_limits<size_t>::max() / a) {
		return false;
	}
	out = a * b;
	return true;
}

inline bool grid_bytes_ok(int32_t sx, int32_t sz, size_t bps, size_t &n_out, size_t &bytes_out) {
	if (sx <= 0 || sz <= 0 || bps == 0) {
		return false;
	}
	if (!mul_size_ok(size_t(sx), size_t(sz), n_out)) {
		return false;
	}
	return mul_size_ok(n_out, bps, bytes_out);
}

inline bool rect_in_grid(const RectI &r, int32_t sx, int32_t sz) {
	return sx > 0 && sz > 0 && r.has_area() && r.x >= 0 && r.y >= 0 &&
			r.end_x64() <= int64_t(sx) && r.end_y64() <= int64_t(sz);
}

template <typename Fn>
void run_row_bands(int32_t y0, int32_t y1, int32_t cols, bool allow_threads, Fn &&fn) {
	const int64_t rows64 = int64_t(y1) - int64_t(y0);
	if (rows64 <= 0 || rows64 > std::numeric_limits<int32_t>::max()) {
		return;
	}
	const int32_t rows = int32_t(rows64);
	const int32_t threads = choose_thread_count(rows, cols, allow_threads);
	if (threads <= 1) {
		fn(y0, y1);
		return;
	}
	std::vector<std::thread> workers;
	workers.reserve(size_t(threads - 1));
	for (int32_t b = 1; b < threads; b++) {
		const int32_t a = int32_t(int64_t(y0) + (rows64 * int64_t(b)) / int64_t(threads));
		const int32_t c = int32_t(int64_t(y0) + (rows64 * int64_t(b + 1)) / int64_t(threads));
		workers.emplace_back([&, a, c]() { fn(a, c); });
	}
	fn(y0, int32_t(int64_t(y0) + rows64 / int64_t(threads)));
	for (std::thread &t : workers) {
		t.join();
	}
}

inline RectI source_rect(RectI out, int32_t sx, int32_t sz) {
	if (sx <= 0 || sz <= 0 || !out.has_area()) {
		return RectI{};
	}
	const int64_t x0 = std::max<int64_t>(int64_t(out.x) - int64_t(ZONE_BLUR), 0);
	const int64_t y0 = std::max<int64_t>(int64_t(out.y) - int64_t(ZONE_BLUR), 0);
	const int64_t x1 = std::min<int64_t>(out.end_x64() + int64_t(ZONE_BLUR), int64_t(sx));
	const int64_t y1 = std::min<int64_t>(out.end_y64() + int64_t(ZONE_BLUR), int64_t(sz));
	if (x1 <= x0 || y1 <= y0) {
		return RectI{};
	}
	return RectI{ int32_t(x0), int32_t(y0), int32_t(x1 - x0), int32_t(y1 - y0) };
}

// FieldBlur.box at radius 1 (3-tap fast path for w, h >= 2; generic clamp fallback for 1-wide strips).
void box_blur_r1(const float *a, int32_t w, int32_t h, std::vector<float> &tmp, std::vector<float> &out) {
	const size_t m = size_t(w) * size_t(h);
	tmp.resize(m);
	out.resize(m);
	if (w >= 2 && h >= 2) {
		for (int32_t y = 0; y < h; y++) {
			const size_t row = size_t(y) * size_t(w);
			tmp[row] = float((double(a[row]) * 2.0 + double(a[row + 1])) / 3.0);
			for (size_t i = row + 1; i < row + size_t(w) - 1; i++) {
				tmp[i] = float((double(a[i - 1]) + double(a[i]) + double(a[i + 1])) / 3.0);
			}
			tmp[row + size_t(w) - 1] =
					float((double(a[row + size_t(w) - 2]) + double(a[row + size_t(w) - 1]) * 2.0) / 3.0);
		}
		for (int32_t y = 0; y < h; y++) {
			const size_t above = size_t(std::max<int32_t>(y - 1, 0)) * size_t(w);
			const size_t here = size_t(y) * size_t(w);
			const size_t below = size_t(std::min<int32_t>(y + 1, h - 1)) * size_t(w);
			for (int32_t x = 0; x < w; x++) {
				out[here + size_t(x)] = float(
						(double(tmp[above + size_t(x)]) + double(tmp[here + size_t(x)]) +
								double(tmp[below + size_t(x)])) /
						3.0);
			}
		}
		return;
	}
	// FieldBlur.box_generic(a, w, h, 1) for w == 1 or h == 1.
	for (int32_t y = 0; y < h; y++) {
		double acc = 0.0;
		for (int32_t x = -1; x <= 1; x++) {
			const int32_t cx = std::clamp<int32_t>(x, 0, w - 1);
			acc += double(a[size_t(y) * size_t(w) + size_t(cx)]);
		}
		for (int32_t x = 0; x < w; x++) {
			tmp[size_t(y) * size_t(w) + size_t(x)] = float(acc / 3.0);
			const int32_t add_x = std::min<int32_t>(x + 2, w - 1);
			const int32_t sub_x = std::max<int32_t>(x - 1, 0);
			acc += double(a[size_t(y) * size_t(w) + size_t(add_x)]) -
					double(a[size_t(y) * size_t(w) + size_t(sub_x)]);
		}
	}
	for (int32_t x = 0; x < w; x++) {
		double acc = 0.0;
		for (int32_t y = -1; y <= 1; y++) {
			const int32_t cy = std::clamp<int32_t>(y, 0, h - 1);
			acc += double(tmp[size_t(cy) * size_t(w) + size_t(x)]);
		}
		for (int32_t y = 0; y < h; y++) {
			out[size_t(y) * size_t(w) + size_t(x)] = float(acc / 3.0);
			const int32_t add_y = std::min<int32_t>(y + 2, h - 1);
			const int32_t sub_y = std::max<int32_t>(y - 1, 0);
			acc += double(tmp[size_t(add_y) * size_t(w) + size_t(x)]) -
					double(tmp[size_t(sub_y) * size_t(w) + size_t(x)]);
		}
	}
}

// SurfaceEntries._sort: stable insertion sort descending by weight (at most 4 entries).
inline void sort_surface_entries(int32_t *indices, int32_t *weights, int32_t n) {
	for (int32_t e = 1; e < n; e++) {
		const int32_t w = weights[e];
		const int32_t idx = indices[e];
		int32_t k = e - 1;
		while (k >= 0 && weights[k] < w) {
			weights[k + 1] = weights[k];
			indices[k + 1] = indices[k];
			k--;
		}
		weights[k + 1] = w;
		indices[k + 1] = idx;
	}
}

// Exact mirror of MapDocument.surface_weight_in + set_surface_weight_in (when value > current).
// Returns true iff sample was raised (value > prior weight of `slot`).
inline bool raise_surface_weight(
		uint8_t *planes, size_t sample, int32_t slot, int32_t value, size_t count) {
	const size_t at = sample * 4;
	const size_t w_at = count * 4 + at;
	int32_t cur = 0;
	for (int e = 0; e < 4; e++) {
		const int32_t w = int32_t(planes[w_at + size_t(e)]);
		if (w != 0 && int32_t(planes[at + size_t(e)]) == slot) {
			cur = w;
			break;
		}
	}
	if (value <= cur) {
		return false;
	}
	const int32_t target = std::clamp<int32_t>(value, 0, 255);
	int32_t indices[4];
	int32_t weights[4];
	int32_t n = 0;
	for (int e = 0; e < 4; e++) {
		const int32_t w = int32_t(planes[w_at + size_t(e)]);
		if (w > 0) {
			indices[n] = int32_t(planes[at + size_t(e)]);
			weights[n] = w;
			n++;
		}
	}
	sort_surface_entries(indices, weights, n);
	int32_t mine = -1;
	for (int32_t e = 0; e < n; e++) {
		if (indices[e] == slot) {
			mine = e;
			break;
		}
	}
	if (mine >= 0) {
		for (int32_t e = mine; e < n - 1; e++) {
			indices[e] = indices[e + 1];
			weights[e] = weights[e + 1];
		}
		n--;
	} else if (target > 0 && n >= 4) {
		n = 3;
	}
	int32_t others = 0;
	for (int32_t e = 0; e < n; e++) {
		others += weights[e];
	}
	if (others + target > 255 && others > 0) {
		const int32_t room = 255 - target;
		for (int32_t e = 0; e < n; e++) {
			weights[e] = (weights[e] * room) / others;
		}
	}
	if (target > 0) {
		indices[n] = slot;
		weights[n] = target;
		n++;
	}
	int32_t kept_idx[4];
	int32_t kept_w[4];
	int32_t kn = 0;
	for (int32_t e = 0; e < n; e++) {
		if (weights[e] > 0) {
			kept_idx[kn] = indices[e];
			kept_w[kn] = std::min<int32_t>(weights[e], 255);
			kn++;
		}
	}
	sort_surface_entries(kept_idx, kept_w, kn);
	for (int e = 0; e < 4; e++) {
		planes[at + size_t(e)] = e < kn ? uint8_t(kept_idx[e]) : 0;
		planes[w_at + size_t(e)] = e < kn ? uint8_t(kept_w[e]) : 0;
	}
	return true;
}

inline double cover_value(double edge, double noise_value) {
	double value = glerp(COVER_CENTER_DENSITY, COVER_EDGE_DENSITY, edge);
	value += noise_value * COVER_NOISE_AMPLITUDE;
	value = gclamp(value, 0.0, 1.0);
	return value >= COVER_MIN_DENSITY ? value : 0.0;
}

void zone_region_band(const ZoneInputs &in, const RectI &full_out, const RectI &full_src,
		const RectI &band_out, uint8_t *out_bytes) {
	const RectI src = source_rect(band_out, in.sx, in.sz);
	const int32_t w = src.w;
	const int32_t h = src.h;
	const size_t m = size_t(w) * size_t(h);
	if (!band_out.has_area() || m == 0) {
		return;
	}
	const size_t weights_n = in.local_weights ? (size_t(full_src.w) * size_t(full_src.h))
											  : (size_t(in.sx) * size_t(in.sz));
	std::vector<float> planes[4];
	for (int c = 0; c < 4; c++) {
		planes[c].resize(m);
	}
	uint8_t touched[4] = { 0, 0, 0, 0 };
	size_t j = 0;
	for (int32_t z = src.y; z < src.end_y(); z++) {
		const size_t row_off = size_t(z) * size_t(in.sx);
		for (int32_t x = src.x; x < src.end_x(); x++) {
			const size_t i = row_off + size_t(x);
			float v[4] = { in.base[0], in.base[1], in.base[2], in.base[3] };
			if (in.has_biomes) {
				const int32_t slot = int32_t(in.slots[i]);
				if (slot > 0 && slot <= in.biome_count) {
					const int32_t ch = in.biome_channel[slot - 1];
					if (ch >= 0 && ch < 4) {
						const double pull = gclamp((double(in.density[i]) / 255.0) * BIOME_PULL, 0.0, 1.0);
						const double cur = double(v[ch]);
						const double tgt = double(in.biome_target[slot - 1]);
						v[ch] = float(cur + (tgt - cur) * pull);
						touched[ch] = 1;
					}
				}
			}
			if (in.has_surfaces) {
				const size_t q = in.local_weights
						? (size_t(z - full_src.y) * size_t(full_src.w) + size_t(x - full_src.x))
						: i;
				const size_t i_base = q * 4;
				const size_t w_base = weights_n * 4 + i_base;
				for (int e = 0; e < 4; e++) {
					const double wt = double(in.weights[w_base + size_t(e)]) / 255.0;
					if (wt > 0.0) {
						const int32_t at = int32_t(in.weights[i_base + size_t(e)]);
						if (at < in.surface_count && in.surface_channel[at] >= 0 && in.surface_channel[at] < 4) {
							const int32_t ch = in.surface_channel[at];
							const double cur = double(v[ch]);
							const double tgt = double(in.surface_target[at]);
							v[ch] = float(cur + (tgt - cur) * wt);
							touched[ch] = 1;
						}
					}
				}
			}
			if (in.has_wet) {
				const uint8_t r0 = in.wet[i * 4];
				const uint8_t r1 = in.wet[i * 4 + 1];
				const double shore = double(r0 > r1 ? r0 : r1) / 255.0;
				if (shore > double(v[3])) {
					v[3] = float(shore);
					touched[3] = 1;
				}
			}
			planes[0][j] = v[0];
			planes[1][j] = v[1];
			planes[2][j] = v[2];
			planes[3][j] = v[3];
			j++;
		}
	}
	std::vector<float> tmp, blurred;
	const size_t out_row_offset = size_t(band_out.y - full_out.y) * size_t(full_out.w) * 4;
	for (int c = 0; c < 4; c++) {
		if (!touched[c]) {
			const uint8_t flat = byte_of(double(in.base[c]));
			const size_t n_pix = size_t(band_out.w) * size_t(band_out.h);
			for (size_t k = 0; k < n_pix; k++) {
				out_bytes[out_row_offset + k * 4 + size_t(c)] = flat;
			}
			continue;
		}
		box_blur_r1(planes[c].data(), w, h, tmp, blurred);
		size_t k = out_row_offset + size_t(c);
		for (int32_t z = band_out.y; z < band_out.end_y(); z++) {
			const size_t row = size_t(z - src.y) * size_t(w);
			for (int32_t x = band_out.x; x < band_out.end_x(); x++) {
				out_bytes[k] = byte_of(double(blurred[row + size_t(x - src.x)]));
				k += 4;
			}
		}
	}
}

void char_region_band(const ZoneInputs &in, const RectI &full_out, const RectI &full_src,
		const RectI &band_out, uint8_t *out_bytes) {
	const RectI src = source_rect(band_out, in.sx, in.sz);
	const int32_t w = src.w;
	const int32_t h = src.h;
	const size_t m = size_t(w) * size_t(h);
	if (!band_out.has_area() || m == 0) {
		return;
	}
	const size_t weights_n = in.local_weights ? (size_t(full_src.w) * size_t(full_src.h))
											  : (size_t(in.sx) * size_t(in.sz));
	std::vector<float> plane(m, 0.0f);
	bool any = false;
	if (in.has_surfaces && in.surface_char_count > 0) {
		size_t j = 0;
		for (int32_t z = src.y; z < src.end_y(); z++) {
			const size_t row_off = size_t(z) * size_t(in.sx);
			for (int32_t x = src.x; x < src.end_x(); x++) {
				const size_t q = in.local_weights
						? (size_t(z - full_src.y) * size_t(full_src.w) + size_t(x - full_src.x))
						: (row_off + size_t(x));
				const size_t i_base = q * 4;
				const size_t w_base = weights_n * 4 + i_base;
				double v = 0.0;
				for (int e = 0; e < 4; e++) {
					const double wt = double(in.weights[w_base + size_t(e)]) / 255.0;
					const int32_t at = int32_t(in.weights[i_base + size_t(e)]);
					if (wt > 0.0 && at < in.surface_char_count && in.surface_char[at] == 1) {
						v = gmax(v, wt);
					}
				}
				if (v > 0.0) {
					plane[j] = float(v);
					any = true;
				}
				j++;
			}
		}
	}
	const size_t out_row_offset = size_t(band_out.y - full_out.y) * size_t(full_out.w);
	if (!any) {
		std::memset(out_bytes + out_row_offset, 0, size_t(band_out.w) * size_t(band_out.h));
		return;
	}
	std::vector<float> tmp, blurred;
	box_blur_r1(plane.data(), w, h, tmp, blurred);
	size_t k = out_row_offset;
	for (int32_t z = band_out.y; z < band_out.end_y(); z++) {
		const size_t row = size_t(z - src.y) * size_t(w);
		for (int32_t x = band_out.x; x < band_out.end_x(); x++) {
			out_bytes[k++] = byte_of(double(blurred[row + size_t(x - src.x)]));
		}
	}
}

void biome_region_band(const ZoneInputs &in, const RectI &full_out, const RectI &band_out, uint8_t *out_bytes) {
	const RectI src = source_rect(band_out, in.sx, in.sz);
	const int32_t w = src.w;
	const int32_t h = src.h;
	const size_t m = size_t(w) * size_t(h);
	if (!band_out.has_area() || m == 0) {
		return;
	}
	std::vector<float> planes[3];
	for (int c = 0; c < 3; c++) {
		planes[c].assign(m, 0.0f);
	}
	uint8_t touched[3] = { 0, 0, 0 };
	size_t j = 0;
	for (int32_t z = src.y; z < src.end_y(); z++) {
		const size_t row_off = size_t(z) * size_t(in.sx);
		for (int32_t x = src.x; x < src.end_x(); x++) {
			const size_t i = row_off + size_t(x);
			const int32_t slot = int32_t(in.slots[i]);
			int32_t own = -1;
			if (slot > 0 && slot <= in.biome_targets_count) {
				own = in.biome_targets[slot - 1];
			}
			if (own >= 0 && own < 3 && own != in.dominant) {
				planes[own][j] = float(gclamp((double(in.density[i]) / 255.0) * BIOME_PULL, 0.0, 1.0));
				touched[own] = 1;
			} else if (in.dominant >= 0 && in.dominant < 3 && (own == in.dominant || slot == 0)) {
				planes[in.dominant][j] = 1.0f;
				touched[in.dominant] = 1;
			}
			j++;
		}
	}
	const size_t out_row_offset = size_t(band_out.y - full_out.y) * size_t(full_out.w) * 4;
	std::memset(out_bytes + out_row_offset, 0, size_t(band_out.w) * size_t(band_out.h) * 4);
	std::vector<float> tmp, blurred;
	for (int c = 0; c < 3; c++) {
		if (!touched[c]) {
			continue;
		}
		box_blur_r1(planes[c].data(), w, h, tmp, blurred);
		size_t k = out_row_offset + size_t(c);
		for (int32_t z = band_out.y; z < band_out.end_y(); z++) {
			const size_t row = size_t(z - src.y) * size_t(w);
			for (int32_t x = band_out.x; x < band_out.end_x(); x++) {
				out_bytes[k] = byte_of(double(blurred[row + size_t(x - src.x)]));
				k += 4;
			}
		}
	}
}

bool validate_zone_grid(const ZoneInputs &in, const RectI &out, RectI &full_src) {
	if (!rect_in_grid(out, in.sx, in.sz)) {
		return false;
	}
	size_t n = 0;
	size_t n4 = 0;
	if (!grid_bytes_ok(in.sx, in.sz, 4, n, n4)) {
		return false;
	}
	size_t out_n = 0;
	size_t out_bytes = 0;
	if (!grid_bytes_ok(out.w, out.h, 4, out_n, out_bytes)) {
		return false;
	}
	full_src = source_rect(out, in.sx, in.sz);
	if (!full_src.has_area()) {
		return false;
	}
	if (in.has_biomes) {
		if (in.slots == nullptr || in.density == nullptr || in.slots_size < n || in.density_size < n) {
			return false;
		}
		if (in.biome_count < 0 || (in.biome_count > 0 && (in.biome_channel == nullptr || in.biome_target == nullptr))) {
			return false;
		}
	}
	if (in.has_surfaces) {
		size_t wn = 0;
		size_t wbytes = 0;
		const bool ok_w = in.local_weights ? grid_bytes_ok(full_src.w, full_src.h, 8, wn, wbytes)
										   : grid_bytes_ok(in.sx, in.sz, 8, wn, wbytes);
		if (!ok_w || in.weights == nullptr || in.weights_size < wbytes) {
			return false;
		}
		if (in.surface_count < 0 ||
				(in.surface_count > 0 && (in.surface_channel == nullptr || in.surface_target == nullptr))) {
			return false;
		}
	}
	if (in.has_wet) {
		if (in.wet == nullptr || in.wet_size < n4) {
			return false;
		}
	}
	return true;
}

} // namespace

bool zone_region(const ZoneInputs &in, const RectI &out, uint8_t *out_bytes, bool allow_threads) {
	if (out_bytes == nullptr) {
		return false;
	}
	RectI full_src;
	if (!validate_zone_grid(in, out, full_src)) {
		return false;
	}
	run_row_bands(out.y, out.end_y(), out.w, allow_threads, [&](int32_t ya, int32_t yb) {
		const RectI band{ out.x, ya, out.w, yb - ya };
		zone_region_band(in, out, full_src, band, out_bytes);
	});
	return true;
}

bool char_region(const ZoneInputs &in, const RectI &out, uint8_t *out_bytes, bool allow_threads) {
	if (out_bytes == nullptr || !rect_in_grid(out, in.sx, in.sz)) {
		return false;
	}
	size_t n = 0;
	size_t n1 = 0;
	if (!grid_bytes_ok(in.sx, in.sz, 1, n, n1)) {
		return false;
	}
	const RectI full_src = source_rect(out, in.sx, in.sz);
	if (!full_src.has_area()) {
		return false;
	}
	if (in.has_surfaces) {
		size_t wn = 0;
		size_t wbytes = 0;
		const bool ok_w = in.local_weights ? grid_bytes_ok(full_src.w, full_src.h, 8, wn, wbytes)
										   : grid_bytes_ok(in.sx, in.sz, 8, wn, wbytes);
		if (!ok_w || in.weights == nullptr || in.weights_size < wbytes) {
			return false;
		}
		if (in.surface_char_count < 0 || (in.surface_char_count > 0 && in.surface_char == nullptr)) {
			return false;
		}
	}
	run_row_bands(out.y, out.end_y(), out.w, allow_threads, [&](int32_t ya, int32_t yb) {
		const RectI band{ out.x, ya, out.w, yb - ya };
		char_region_band(in, out, full_src, band, out_bytes);
	});
	return true;
}

bool biome_region(const ZoneInputs &in, const RectI &out, uint8_t *out_bytes, bool allow_threads) {
	if (out_bytes == nullptr || !rect_in_grid(out, in.sx, in.sz)) {
		return false;
	}
	size_t n = 0;
	size_t n4 = 0;
	if (!grid_bytes_ok(in.sx, in.sz, 4, n, n4)) {
		return false;
	}
	if (in.slots == nullptr || in.density == nullptr || in.slots_size < n || in.density_size < n) {
		return false;
	}
	if (in.biome_targets_count < 0 || (in.biome_targets_count > 0 && in.biome_targets == nullptr)) {
		return false;
	}
	run_row_bands(out.y, out.end_y(), out.w, allow_threads, [&](int32_t ya, int32_t yb) {
		const RectI band{ out.x, ya, out.w, yb - ya };
		biome_region_band(in, out, band, out_bytes);
	});
	return true;
}

bool slice_grid_rect(const uint8_t *whole, size_t whole_size, int32_t sx, int32_t sz, int32_t bytes_per_sample,
		const RectI &src, uint8_t *out_bytes) {
	if (whole == nullptr || out_bytes == nullptr || bytes_per_sample <= 0 || !rect_in_grid(src, sx, sz)) {
		return false;
	}
	const size_t bps = size_t(bytes_per_sample);
	size_t n = 0;
	size_t need = 0;
	if (!grid_bytes_ok(sx, sz, bps, n, need) || whole_size < need) {
		return false;
	}
	const size_t row_bytes = size_t(src.w) * bps;
	for (int32_t z = 0; z < src.h; z++) {
		const size_t src_off = (size_t(src.y + z) * size_t(sx) + size_t(src.x)) * bps;
		std::memcpy(out_bytes + size_t(z) * row_bytes, whole + src_off, row_bytes);
	}
	return true;
}

bool slice_surface_weights_rect(
		const uint8_t *whole, size_t whole_size, int32_t sx, int32_t sz, const RectI &src, uint8_t *out_bytes) {
	if (whole == nullptr || out_bytes == nullptr || !rect_in_grid(src, sx, sz)) {
		return false;
	}
	size_t n = 0;
	size_t total_bytes = 0;
	if (!grid_bytes_ok(sx, sz, 8, n, total_bytes) || whole_size < total_bytes) {
		return false;
	}
	const size_t plane_bytes = n * 4;
	const size_t out_plane_bytes = size_t(src.w) * size_t(src.h) * 4;
	const size_t row_bytes = size_t(src.w) * 4;
	for (int32_t z = 0; z < src.h; z++) {
		const size_t src_off = (size_t(src.y + z) * size_t(sx) + size_t(src.x)) * 4;
		const size_t dst_off = size_t(z) * row_bytes;
		std::memcpy(out_bytes + dst_off, whole + src_off, row_bytes);
		std::memcpy(out_bytes + out_plane_bytes + dst_off, whole + plane_bytes + src_off, row_bytes);
	}
	return true;
}

bool paint_starting_cover(
		const StartingCoverParams &p, uint8_t *out_slots, uint8_t *out_density, bool allow_threads) {
	if (out_slots == nullptr || out_density == nullptr || p.glade_line_count < 0 || p.clearing_count < 0) {
		return false;
	}
	size_t n = 0;
	size_t n1 = 0;
	if (!grid_bytes_ok(p.sx, p.sz, 1, n, n1)) {
		return false;
	}
	if (!std::isfinite(p.step_x) || !std::isfinite(p.step_z) || !std::isfinite(p.half_x) || !std::isfinite(p.half_z) ||
			!std::isfinite(p.center_x) || !std::isfinite(p.center_z) || !std::isfinite(p.noise_frequency) ||
			!std::isfinite(p.feather)) {
		return false;
	}
	if (p.glade_line_count > 0 && p.glade_line == nullptr) {
		return false;
	}
	if (p.glade_line_count >= 2) {
		if (!std::isfinite(p.glade_half_width) || !std::isfinite(p.glade_rise) || !std::isfinite(p.glade_near_x) ||
				!std::isfinite(p.glade_near_z) || !std::isfinite(p.glade_near_open) ||
				!std::isfinite(p.glade_near_cap) || !std::isfinite(p.glade_near_edge)) {
			return false;
		}
		for (int32_t k = 0; k < p.glade_line_count; k++) {
			if (!std::isfinite(p.glade_line[k].x) || !std::isfinite(p.glade_line[k].y)) {
				return false;
			}
		}
	}
	if (p.clearing_count > 0) {
		if (p.clearings == nullptr) {
			return false;
		}
		for (int32_t c = 0; c < p.clearing_count; c++) {
			if (!std::isfinite(p.clearings[c].x) || !std::isfinite(p.clearings[c].z) ||
					!std::isfinite(p.clearings[c].radius)) {
				return false;
			}
		}
	}
	if (p.has_wood) {
		if (!std::isfinite(p.wood_density) || !std::isfinite(p.wood_side_x) || !std::isfinite(p.wood_side_z) ||
				!std::isfinite(p.wood_lean)) {
			return false;
		}
	}
	fastnoiselite::FastNoiseLite noise;
	setup_simplex_smooth(noise, p.noise_seed, p.noise_frequency, 3);

	const bool use_line = p.glade_line_count >= 2;
	const bool has_near = (p.glade_near_x != 0.0f || p.glade_near_z != 0.0f);
	const bool has_wood_side = p.has_wood && (p.wood_side_x != 0.0f || p.wood_side_z != 0.0f);
	const double feather_reach = p.feather * (1.0 + EDGE_FEATHER_WOBBLE);
	const double inv_half_x = gmax(double(p.half_x), 0.001);
	const double inv_half_z = gmax(double(p.half_z), 0.001);
	const double wood_min_half = gmax(gmin(double(p.half_x), double(p.half_z)), 1e-3);
	const double rise_clamped = gmax(p.glade_rise, 0.001);

	run_row_bands(0, p.sz, p.sx, allow_threads, [&](int32_t ya, int32_t yb) {
		for (int32_t z = ya; z < yb; z++) {
			const float wz = float(z) * p.step_z - p.half_z;
			const size_t row = size_t(z) * size_t(p.sx);
			for (int32_t x = 0; x < p.sx; x++) {
				const float wx = float(x) * p.step_x - p.half_x;
				const Vec2f world{ wx, wz };
				const double noise_value = double(noise.GetNoise(wx, wz));
				double value = 0.0;
				if (use_line) {
					const NearestResult near_at = nearest_on(p.glade_line, p.glade_line_count, world);
					double facing = 0.0;
					if (has_near && double(near_at.dist) > 1e-3) {
						const int32_t k = near_at.seg;
						const Vec2f q = closest_point_to_segment(world, p.glade_line[k], p.glade_line[k + 1]);
						const Vec2f dir = v2_norm(Vec2f{ wx - q.x, wz - q.y });
						const float dot = v2_dot(dir, Vec2f{ p.glade_near_x, p.glade_near_z });
						facing = smoothstep(0.0, GLADE_NEAR_FULL_DOT, double(dot));
					}
					const double open = p.glade_half_width + p.glade_near_open * facing;
					const double edge = smoothstep(open, open + rise_clamped, double(near_at.dist));
					const double edge_max = glerp(1.0, p.glade_near_edge, facing);
					value = cover_value(edge * edge_max, noise_value);
					if (double(near_at.dist) > p.glade_half_width && double(near_at.dist) <= open) {
						value = gmin(value, glerp(1.0, p.glade_near_cap, facing));
						value = value >= COVER_MIN_DENSITY ? value : 0.0;
					}
				} else {
					const float dx = wx - p.center_x;
					const float dz = wz - p.center_z;
					const double u = std::fabs(double(dx)) / inv_half_x;
					const double v = std::fabs(double(dz)) / inv_half_z;
					const double reach = std::pow(std::pow(u, 4.0) + std::pow(v, 4.0), 0.25);
					value = cover_value(smoothstep(COVER_GLADE_RADIUS, COVER_EDGE_RADIUS, reach), noise_value);
				}
				if (p.clearing_count > 0) {
					for (int32_t c = 0; c < p.clearing_count; c++) {
						const double radius = gmax(p.clearings[c].radius, 1e-3);
						const float d = v2_dist(world, Vec2f{ p.clearings[c].x, p.clearings[c].z });
						const double reach = double(d) / radius + noise_value * CLEARING_WARP;
						const double open = glerp(
								COVER_CENTER_DENSITY * CLEARING_OPEN_SHARE, 1.0, smoothstep(CLEARING_INNER, 1.0, reach));
						value = gmin(value, open);
					}
					value = value >= COVER_MIN_DENSITY ? value : 0.0;
				}
				if (p.has_wood) {
					double keep = p.wood_density;
					if (has_wood_side) {
						const float dot = v2_dot(world, Vec2f{ p.wood_side_x, p.wood_side_z });
						const double toward = double(dot) / wood_min_half;
						const double gather = smoothstep(-WOOD_LEAN_SPAN, WOOD_LEAN_SPAN, toward);
						keep *= glerp(1.0 - p.wood_lean, 1.0, gather);
					}
					const double floor_val = gmin(value, COVER_CENTER_DENSITY);
					const double out = glerp(floor_val, value, gclamp(keep, 0.0, 1.0));
					value = out >= COVER_MIN_DENSITY ? out : 0.0;
				}
				const double inside =
						gmin(double(p.half_x) - std::fabs(double(wx)), double(p.half_z) - std::fabs(double(wz)));
				if (inside < feather_reach) {
					const float at_x = wx * 0.5f + EDGE_WOBBLE_OFFSET_X;
					const float at_z = wz * 0.5f + EDGE_WOBBLE_OFFSET_Z;
					const double wobble = double(noise.GetNoise(at_x, at_z));
					const double keep = smoothstep(0.0, p.feather * (1.0 + EDGE_FEATHER_WOBBLE * wobble), inside);
					value *= keep;
					value = value >= COVER_MIN_DENSITY ? value : 0.0;
				}
				const int32_t byte_val = roundi_clamped_255(value * 255.0);
				const size_t idx = row + size_t(x);
				out_density[idx] = uint8_t(byte_val);
				out_slots[idx] = byte_val > 0 ? 1 : 0;
			}
		}
	});
	return true;
}

bool paint_sparse(const PaintSparseParams &p, const uint8_t *biome_density, size_t density_size,
		uint8_t *surface_weights, size_t weights_size, bool allow_threads) {
	if (biome_density == nullptr || surface_weights == nullptr || p.slot < 0 || p.slot >= 256) {
		return false;
	}
	size_t count = 0;
	size_t need_weights = 0;
	if (!grid_bytes_ok(p.sx, p.sz, 8, count, need_weights)) {
		return false;
	}
	if (density_size < count || weights_size < need_weights) {
		return false;
	}
	if (!std::isfinite(p.step_x) || !std::isfinite(p.step_z) || !std::isfinite(p.half_x) || !std::isfinite(p.half_z) ||
			!std::isfinite(p.sparse_frequency) || !std::isfinite(p.cover_frequency) ||
			!std::isfinite(p.feather_width)) {
		return false;
	}
	fastnoiselite::FastNoiseLite sparse_noise;
	setup_simplex_smooth(sparse_noise, p.sparse_seed, p.sparse_frequency, 2);
	fastnoiselite::FastNoiseLite cover_noise;
	setup_simplex_smooth(cover_noise, p.cover_seed, p.cover_frequency, 3);

	const double band = p.feather_width * (1.0 + EDGE_FEATHER_WOBBLE);
	const double thresh_lo = SPARSE_THRESHOLD - SPARSE_SOFT;
	const double thresh_hi = SPARSE_THRESHOLD + SPARSE_SOFT;

	run_row_bands(0, p.sz, p.sx, allow_threads, [&](int32_t ya, int32_t yb) {
		for (int32_t z = ya; z < yb; z++) {
			const float pz = float(z) * p.step_z - p.half_z;
			const double edge_z = double(p.half_z) - std::fabs(double(pz));
			const size_t row = size_t(z) * size_t(p.sx);
			for (int32_t x = 0; x < p.sx; x++) {
				const size_t i = row + size_t(x);
				const float px = float(x) * p.step_x - p.half_x;
				const double thin = 1.0 - smoothstep(SPARSE_FULL, SPARSE_NONE, double(biome_density[i]) / 255.0);
				const double score = thin + SPARSE_NOISE * double(sparse_noise.GetNoise(px, pz));
				double t = smoothstep(thresh_lo, thresh_hi, score);
				const double inside = gmin(double(p.half_x) - std::fabs(double(px)), edge_z);
				if (inside < band) {
					const float at_x = px * 0.5f + EDGE_WOBBLE_OFFSET_X;
					const float at_z = pz * 0.5f + EDGE_WOBBLE_OFFSET_Z;
					const double wobble = double(cover_noise.GetNoise(at_x, at_z));
					const double keep = smoothstep(0.0, p.feather_width * (1.0 + EDGE_FEATHER_WOBBLE * wobble), inside);
					t = gmax(t, 1.0 - smoothstep(EDGE_GREEN_FULL, EDGE_GREEN_NONE, keep));
				}
				const int32_t val = roundi_clamped_255(255.0 * t);
				if (val > 0) {
					raise_surface_weight(surface_weights, i, p.slot, val, count);
				}
			}
		}
	});
	return true;
}

bool paint_open(const PaintOpenParams &p, uint8_t *surface_weights, size_t weights_size, bool allow_threads) {
	if (surface_weights == nullptr || p.slot < 0 || p.slot >= 256 || !std::isfinite(p.radius) || !(p.radius > 0.0)) {
		return false;
	}
	if (!std::isfinite(p.step_x) || !std::isfinite(p.step_z) || !std::isfinite(p.half_x) || !std::isfinite(p.half_z) ||
			!std::isfinite(p.noise_frequency)) {
		return false;
	}
	if (p.is_disc) {
		if (!std::isfinite(p.at_x) || !std::isfinite(p.at_z)) {
			return false;
		}
	} else {
		if (p.line == nullptr || p.line_count <= 0) {
			return false;
		}
		for (int32_t k = 0; k < p.line_count; k++) {
			if (!std::isfinite(p.line[k].x) || !std::isfinite(p.line[k].y)) {
				return false;
			}
		}
	}
	size_t count = 0;
	size_t need_weights = 0;
	if (!grid_bytes_ok(p.sx, p.sz, 8, count, need_weights) || weights_size < need_weights) {
		return false;
	}
	const int32_t x0 = std::max<int32_t>(p.x0, 0);
	const int32_t x1 = std::min<int32_t>(p.x1, p.sx);
	const int32_t z0 = std::max<int32_t>(p.z0, 0);
	const int32_t z1 = std::min<int32_t>(p.z1, p.sz);
	if (x0 >= x1 || z0 >= z1) {
		return true;
	}
	// StartingLandform.warp_noise uses Godot FastNoiseLite defaults: OpenSimplex2S, FBM, 5 octaves.
	fastnoiselite::FastNoiseLite noise;
	setup_simplex_smooth(noise, p.noise_seed, p.noise_frequency, 5);

	const double warp_r = OPEN_WARP * p.radius;
	const double fall_r = p.radius * (1.0 - OPEN_CORE_SHARE);
	const Vec2f at_pt{ p.at_x, p.at_z };

	run_row_bands(z0, z1, x1 - x0, allow_threads, [&](int32_t ya, int32_t yb) {
		for (int32_t z = ya; z < yb; z++) {
			const float pz = float(z) * p.step_z - p.half_z;
			const size_t row = size_t(z) * size_t(p.sx);
			for (int32_t x = x0; x < x1; x++) {
				const float px = float(x) * p.step_x - p.half_x;
				const Vec2f pt{ px, pz };
				const float center_d = p.is_disc ? v2_dist(pt, at_pt) : nearest_on(p.line, p.line_count, pt).dist;
				const double gap = double(center_d) - p.radius;
				const double inside = -gap + double(noise.GetNoise(px, pz)) * warp_r;
				if (inside <= 0.0) {
					continue;
				}
				const double t = smoothstep(0.0, fall_r, inside);
				const int32_t val = roundi_clamped_255(255.0 * t);
				if (val > 0) {
					raise_surface_weight(surface_weights, row + size_t(x), p.slot, val, count);
				}
			}
		}
	});
	return true;
}

int64_t paint_line(const PaintLineParams &p, uint8_t *surface_weights, size_t weights_size, bool allow_threads) {
	if (surface_weights == nullptr || p.slot < 0 || p.slot >= 256 || p.points == nullptr || p.point_count < 2) {
		return -1;
	}
	size_t count = 0;
	size_t need_weights = 0;
	if (!grid_bytes_ok(p.sx, p.sz, 8, count, need_weights) || weights_size < need_weights) {
		return -1;
	}
	if (!std::isfinite(p.step_x) || !std::isfinite(p.step_z) || !(p.step_x > 0.0f) || !(p.step_z > 0.0f) ||
			!std::isfinite(p.half_x) || !std::isfinite(p.half_z) || !std::isfinite(p.box_pos_x) ||
			!std::isfinite(p.box_pos_y) || !std::isfinite(p.box_end_x) || !std::isfinite(p.box_end_y) ||
			!std::isfinite(p.half_width) || !std::isfinite(p.soft)) {
		return -1;
	}
	for (int32_t k = 0; k < p.point_count; k++) {
		if (!std::isfinite(p.points[k].x) || !std::isfinite(p.points[k].y)) {
			return -1;
		}
	}
	const double step_x = double(p.step_x);
	const double step_z = double(p.step_z);
	const double lo_x = std::floor((double(p.box_pos_x) + double(p.half_x)) / step_x) - 1.0;
	const double hi_x = std::ceil((double(p.box_end_x) + double(p.half_x)) / step_x) + 2.0;
	const double lo_z = std::floor((double(p.box_pos_y) + double(p.half_z)) / step_z) - 1.0;
	const double hi_z = std::ceil((double(p.box_end_y) + double(p.half_z)) / step_z) + 2.0;
	const int32_t x0 = int32_t(gclamp(lo_x, 0.0, double(p.sx)));
	const int32_t x1 = int32_t(gclamp(hi_x, 0.0, double(p.sx)));
	const int32_t z0 = int32_t(gclamp(lo_z, 0.0, double(p.sz)));
	const int32_t z1 = int32_t(gclamp(hi_z, 0.0, double(p.sz)));
	if (x0 >= x1 || z0 >= z1) {
		return 0;
	}
	const double soft_denom = gmax(p.soft, 1e-3);
	std::atomic<int64_t> painted{ 0 };

	run_row_bands(z0, z1, x1 - x0, allow_threads, [&](int32_t ya, int32_t yb) {
		int64_t local_painted = 0;
		for (int32_t z = ya; z < yb; z++) {
			const float pz = float(z) * p.step_z - p.half_z;
			if (pz < p.box_pos_y || pz >= p.box_end_y) {
				continue;
			}
			const size_t row = size_t(z) * size_t(p.sx);
			for (int32_t x = x0; x < x1; x++) {
				const float px = float(x) * p.step_x - p.half_x;
				if (px < p.box_pos_x || px >= p.box_end_x) {
					continue;
				}
				const double d = double(nearest_on(p.points, p.point_count, Vec2f{ px, pz }).dist) - p.half_width;
				if (d >= p.soft) {
					continue;
				}
				const double t = d > 0.0 ? gclamp(1.0 - d / soft_denom, 0.0, 1.0) : 1.0;
				const int32_t val = roundi_clamped_255(255.0 * t * t * (3.0 - 2.0 * t));
				if (raise_surface_weight(surface_weights, row + size_t(x), p.slot, val, count)) {
					local_painted++;
				}
			}
		}
		painted.fetch_add(local_painted, std::memory_order_relaxed);
	});
	return painted.load(std::memory_order_relaxed);
}

// ============================================================================
// Bit-exact pure C++17 TerraDerive compose, rules & water-level kernels
// ============================================================================

namespace {

static constexpr int LEVEL_STRIDE = 8;
static constexpr double LEVEL_FLATTEN_RATE = 4.0;
static constexpr double LEVEL_TIER_MIN_FACE_M = 0.3;
static constexpr double LEVEL_TIER_LIP_M = 0.25;
static constexpr double LEVEL_TIER_LIP_WIDTH_M = 0.5;
static constexpr double LEVEL_TIER_LIP_SHARE = 0.3;
static constexpr double LEVEL_TIER_SOFTEN_M = 0.5;
static constexpr double LEVEL_TAN_FACE = 3.4874144438409087;

static constexpr double POW2_NEG[64] = {
	1.0, 0.5, 0.25, 0.125, 0.0625, 0.03125, 0.015625, 0.0078125,
	0x1p-8, 0x1p-9, 0x1p-10, 0x1p-11, 0x1p-12, 0x1p-13, 0x1p-14, 0x1p-15,
	0x1p-16, 0x1p-17, 0x1p-18, 0x1p-19, 0x1p-20, 0x1p-21, 0x1p-22, 0x1p-23,
	0x1p-24, 0x1p-25, 0x1p-26, 0x1p-27, 0x1p-28, 0x1p-29, 0x1p-30, 0x1p-31,
	0x1p-32, 0x1p-33, 0x1p-34, 0x1p-35, 0x1p-36, 0x1p-37, 0x1p-38, 0x1p-39,
	0x1p-40, 0x1p-41, 0x1p-42, 0x1p-43, 0x1p-44, 0x1p-45, 0x1p-46, 0x1p-47,
	0x1p-48, 0x1p-49, 0x1p-50, 0x1p-51, 0x1p-52, 0x1p-53, 0x1p-54, 0x1p-55,
	0x1p-56, 0x1p-57, 0x1p-58, 0x1p-59, 0x1p-60, 0x1p-61, 0x1p-62, 0x1p-63,
};

// Estrin degree-8 zero-division exp(x) for finite x in [-40, 0].
// Max relative error vs terra::det_exp: < 3e-10. Zero FMA under -ffp-contract=off.
inline double fast_exp8_neg(double x) {
	const double ku = std::floor(x * (1.0 / terra::DET_LN2) + 0.5);
	const int ki = std::clamp(int(-ku), 0, 63);
	const double r = (x - ku * terra::DET_LN2_HI) - ku * terra::DET_LN2_LO;
	const double r2 = r * r;
	const double r4 = r2 * r2;
	const double q0 = 1.0 + r;
	const double q1 = 0.5 + (1.0 / 6.0) * r;
	const double q2 = (1.0 / 24.0) + (1.0 / 120.0) * r;
	const double q3 = (1.0 / 720.0) + (1.0 / 5040.0) * r;
	const double s0 = q0 + q1 * r2;
	const double s1 = q2 + q3 * r2;
	const double p = s0 + (s1 + (1.0 / 40320.0) * r4) * r4;
	return p * POW2_NEG[ki];
}

// 8-wide batch Estrin degree-8 zero-division exp(x) for finite x[u] in [-40, 0].
inline void fast_exp8_neg_batch8(const double x[8], double ef[8]) {
	double r[8], r2[8], r4[8], p[8];
	int ki[8];
	for (int u = 0; u < 8; u++) {
		const double ku = std::floor(x[u] * (1.0 / terra::DET_LN2) + 0.5);
		ki[u] = std::clamp(int(-ku), 0, 63);
		r[u] = (x[u] - ku * terra::DET_LN2_HI) - ku * terra::DET_LN2_LO;
		r2[u] = r[u] * r[u];
		r4[u] = r2[u] * r2[u];
	}
	for (int u = 0; u < 8; u++) {
		const double q0 = 1.0 + r[u];
		const double q1 = 0.5 + (1.0 / 6.0) * r[u];
		const double q2 = (1.0 / 24.0) + (1.0 / 120.0) * r[u];
		const double q3 = (1.0 / 720.0) + (1.0 / 5040.0) * r[u];
		const double s0 = q0 + q1 * r2[u];
		const double s1 = q2 + q3 * r2[u];
		p[u] = s0 + (s1 + (1.0 / 40320.0) * r4[u]) * r4[u];
	}
	for (int u = 0; u < 8; u++) {
		ef[u] = p[u] * POW2_NEG[ki[u]];
	}
}

// Degree-11 atanh log(b) for b in (0, 1]; max error vs terra::det_log < 3e-11.
inline double fast_log_unit(double b) {
	int e = 0;
	double m = std::frexp(b, &e);
	if (m < terra::DET_SQRT_HALF) {
		m *= 2.0;
		e -= 1;
	}
	const double s = (m - 1.0) / (m + 1.0);
	const double s2 = s * s;
	double p = (1.0 / 9.0) + s2 * (1.0 / 11.0);
	p = (1.0 / 7.0) + s2 * p;
	p = (1.0 / 5.0) + s2 * p;
	p = (1.0 / 3.0) + s2 * p;
	p = 1.0 + s2 * p;
	const double lm = 2.0 * s * p;
	return (double(e) * terra::DET_LN2_HI + lm) + double(e) * terra::DET_LN2_LO;
}

inline double level_seg_d2_exact(
		double ax, double az, double sx, double sz, double l2, const terra::Grid &g, int i, int j) {
	const double px = g.wx(i) - ax;
	const double pz = g.wz(j) - az;
	const double t = l2 > 0.0 ? std::clamp((px * sx + pz * sz) / l2, 0.0, 1.0) : 0.0;
	const double dx = px - sx * t;
	const double dz = pz - sz * t;
	return dx * dx + dz * dz;
}

inline int clamp_sample_floor(double f, int lo, int hi) {
	if (!std::isfinite(f)) {
		return lo;
	}
	return int(std::clamp(std::floor(f), double(lo), double(hi)));
}

inline int clamp_sample_ceil(double f, int lo, int hi) {
	if (!std::isfinite(f)) {
		return hi;
	}
	return int(std::clamp(std::ceil(f), double(lo), double(hi)));
}

inline double level_face_width(double rise) {
	return std::max(LEVEL_TIER_MIN_FACE_M, std::abs(rise) / LEVEL_TAN_FACE);
}

inline double level_tier_g2(double x, double rise, double lip, double face, double w) {
	if (x <= 0.0) {
		return 0.0;
	}
	const double slope = (rise - lip) / face;
	if (x < face) {
		return slope * x * x * x / 6.0;
	}
	const double g1_face = slope * face * face * 0.5;
	const double g2_face = slope * face * face * face / 6.0;
	if (x < face + w) {
		const double d = x - face;
		const double q = 1.0 - d / w;
		return g2_face + g1_face * d + rise * d * d * 0.5 -
				lip * w / 3.0 * (d - w * (1.0 - q * q * q * q) * 0.25);
	}
	const double e = x - face - w;
	const double g1_top = g1_face + rise * w - lip * w / 3.0;
	const double g2_top = g2_face + g1_face * w + rise * w * w * 0.5 - lip * w * w * 0.25;
	return g2_top + g1_top * e + rise * e * e * 0.5;
}

inline double level_soft_offset(double x, double rise, double lip, double face) {
	const double b = LEVEL_TIER_SOFTEN_M, w = LEVEL_TIER_LIP_WIDTH_M;
	if (x + b <= 0.0) {
		return 0.0;
	}
	if (x - b >= face + w) {
		return rise;
	}
	const double g = level_tier_g2(x + b, rise, lip, face, w) - 2.0 * level_tier_g2(x, rise, lip, face, w) +
			level_tier_g2(x - b, rise, lip, face, w);
	return std::clamp(g / (b * b), 0.0, rise);
}

inline double level_tier_goal(double start, double target, double inset) {
	if (inset <= 0.0 || start == target) {
		return start;
	}
	const double rise = std::abs(target - start);
	const double lip = std::min(LEVEL_TIER_LIP_M, rise * LEVEL_TIER_LIP_SHARE);
	const double face = level_face_width(rise - lip);
	const double span = face + LEVEL_TIER_LIP_WIDTH_M + 2.0 * LEVEL_TIER_SOFTEN_M;
	if (inset >= span) {
		return target;
	}
	if (target > start) {
		return start + level_soft_offset(inset - LEVEL_TIER_SOFTEN_M, rise, lip, face);
	}
	return start - (rise - level_soft_offset(span - LEVEL_TIER_SOFTEN_M - inset, rise, lip, face));
}

// Applies one flatten dab over rect `sub` into `H_lo` (and `H_hi` when dual != nullptr).
// When `dual == nullptr`, every sample is Ziv-guarded bit-exact with terra_kind_level.cpp.
// When `dual != nullptr`, `[H_lo, H_hi]` is maintained as a conservative interval enclosure of H_true.
void apply_flatten_dab_rect(const LevelFlattenDab &d, const terra::Grid &g, const terra::Rect &sub, float *H_lo,
		float *H_hi, int pitch, int bx0, int by0) {
	const terra::Rect b = g.rect_world(d.x0, d.z0, d.x1, d.z1).inter(sub);
	if (b.empty()) {
		return;
	}
	const double rad2 = d.rad2;
	const double inv_rad2 = d.inv_rad2;
	const double k_scale = d.k_scale;
	const double target = d.target;
	const float target_f = d.target_f;
	const bool dual = (H_hi != nullptr);
	const bool can_skip_eq = (target_f != 0.0f);

	auto scalar_exact = [&](int i, int j) {
		const double d2 = level_seg_d2_exact(d.ax, d.az, d.sx, d.sz, d.l2, g, i, j);
		const double t2 = d2 / rad2;
		if (t2 >= 1.0) {
			return;
		}
		const double w = (1.0 - t2) * (1.0 - t2);
		const double ae = 1.0 - terra::det_exp(-LEVEL_FLATTEN_RATE * w * d.sec);
		const int64_t o = int64_t(j - by0) * pitch + (i - bx0);
		const double h0 = double(H_lo[o]);
		if (!dual) {
			H_lo[o] = float(h0 + (target - h0) * ae);
		} else {
			const double h1 = double(H_hi[o]);
			const double eps = 1e-14 * (std::abs(h0) + std::abs(h1) + std::abs(target)) + 1e-30;
			H_lo[o] = float(h0 + (target - h0) * ae - eps);
			H_hi[o] = float(h1 + (target - h1) * ae + eps);
		}
	};

	if (!d.valid_fast || !(g.sx > 0.0) || !(g.sz > 0.0) || !std::isfinite(g.sx) || !std::isfinite(g.sz)) {
		for (int j = b.y0; j < b.y1; j++) {
			for (int i = b.x0; i < b.x1; i++) {
				scalar_exact(i, j);
			}
		}
		return;
	}

	const double wx_first = g.wx(b.x0) - d.ax;
	const double wx_last = g.wx(b.x1 - 1) - d.ax;
	const double rad2_in = rad2 * (1.0 - 1e-9);
	for (int j = b.y0; j < b.y1; j++) {
		const double wz = g.wz(j);
		const double pz = wz - d.az;
		const double pz_sz = pz * d.sz;
		const double dot_first = wx_first * d.sx + pz_sz;
		const double dot_last = wx_last * d.sx + pz_sz;
		int const_t = -1;
		if (d.l2 == 0.0 || (dot_first <= -1e-9 * d.l2 && dot_last <= -1e-9 * d.l2)) {
			const_t = 0;
		} else if (dot_first >= d.l2 * (1.0 + 1e-9) && dot_last >= d.l2 * (1.0 + 1e-9)) {
			const_t = 1;
		}

		if (const_t < 0) {
			float *row_lo = H_lo + int64_t(j - by0) * pitch;
			float *row_hi = dual ? (H_hi + int64_t(j - by0) * pitch) : nullptr;
			for (int i = b.x0; i < b.x1; i++) {
				const int lx = i - bx0;
				if (can_skip_eq && row_lo[lx] == target_f && (!dual || row_hi[lx] == target_f)) {
					continue;
				}
				const double d2 = level_seg_d2_exact(d.ax, d.az, d.sx, d.sz, d.l2, g, i, j);
				if (d2 >= rad2) {
					continue;
				}
				const double t2f = d2 * inv_rad2;
				if (t2f <= 0.9999999999) {
					const double q = 1.0 - t2f;
					const double ef = fast_exp8_neg(k_scale * (q * q));
					const double a = 1.0 - ef;
					const double h0 = double(row_lo[lx]);
					const double d0 = target - h0;
					if (!dual) {
						const double y0 = h0 + d0 * a;
						const double e0 = std::abs(d0) * 1e-9 + 1e-13 * (std::abs(h0) + std::abs(d0 * a)) + 1e-30;
						const float flo = float(y0 - e0);
						const float fhi = float(y0 + e0);
						if (flo == fhi && flo != 0.0f) {
							row_lo[lx] = flo;
							continue;
						}
					} else {
						const double h1 = double(row_hi[lx]);
						const double d1 = target - h1;
						const double margin = (std::abs(d0) + std::abs(d1)) * 1e-9 +
								1e-13 * (std::abs(h0) + std::abs(h1) + std::abs(target)) + 1e-30;
						row_lo[lx] = float((h0 + d0 * a) - margin);
						row_hi[lx] = float((h1 + d1 * a) + margin);
						continue;
					}
				}
				scalar_exact(i, j);
			}
			continue;
		}

		const double cx = const_t == 0 ? d.ax : d.bx;
		const double dz = const_t == 0 ? (wz - d.az) : ((wz - d.az) - d.sz);
		const double dz2 = dz * dz;
		if (dz2 >= rad2) {
			continue;
		}
		const double rem = std::sqrt(rad2 - dz2);
		const int i0 = clamp_sample_floor(g.fx(cx - rem), b.x0, b.x1);
		const int i1 = std::min(b.x1, clamp_sample_ceil(g.fx(cx + rem), b.x0, b.x1) + 1);
		int in0 = i1, in1 = i0;
		if (dz2 < rad2_in) {
			const double rem_in = std::sqrt(rad2_in - dz2);
			in0 = clamp_sample_ceil(g.fx(cx - rem_in), i0, i1);
			in1 = std::min(i1, clamp_sample_floor(g.fx(cx + rem_in), i0, i1) + 1);
		}
		for (int i = i0; i < std::min(in0, i1); i++) {
			scalar_exact(i, j);
		}
		float *row_lo = H_lo + int64_t(j - by0) * pitch;
		float *row_hi = dual ? (H_hi + int64_t(j - by0) * pitch) : nullptr;
		int i = std::max(i0, in0);
		for (; i + 8 <= in1; i += 8) {
			const int lx = i - bx0;
			if (can_skip_eq) {
				bool all_eq = true;
				for (int u = 0; u < 8; u++) {
					if (row_lo[lx + u] != target_f || (dual && row_hi[lx + u] != target_f)) {
						all_eq = false;
						break;
					}
				}
				if (all_eq) {
					continue;
				}
			}
			double x[8], ef[8];
			for (int u = 0; u < 8; u++) {
				const double dx = const_t == 0 ? (g.wx(i + u) - d.ax) : ((g.wx(i + u) - d.ax) - d.sx);
				const double t2f = std::min((dx * dx + dz2) * inv_rad2, 1.0);
				const double q = 1.0 - t2f;
				x[u] = k_scale * (q * q);
			}
			fast_exp8_neg_batch8(x, ef);
			if (!dual) {
				float flo[8], fhi[8];
				int ok = 1;
				for (int u = 0; u < 8; u++) {
					const double a = 1.0 - ef[u];
					const double h0 = double(row_lo[lx + u]);
					const double d0 = target - h0;
					const double y0 = h0 + d0 * a;
					const double e0 = std::abs(d0) * 1e-9 + 1e-13 * (std::abs(h0) + std::abs(d0 * a)) + 1e-30;
					flo[u] = float(y0 - e0);
					fhi[u] = float(y0 + e0);
					ok &= (flo[u] == fhi[u]) & (flo[u] != 0.0f);
				}
				if (ok) {
					for (int u = 0; u < 8; u++) {
						row_lo[lx + u] = flo[u];
					}
				} else {
					for (int u = 0; u < 8; u++) {
						if (flo[u] == fhi[u] && flo[u] != 0.0f) {
							row_lo[lx + u] = flo[u];
						} else {
							scalar_exact(i + u, j);
						}
					}
				}
			} else {
				for (int u = 0; u < 8; u++) {
					const double a = 1.0 - ef[u];
					const double h0 = double(row_lo[lx + u]);
					const double h1 = double(row_hi[lx + u]);
					const double d0 = target - h0;
					const double d1 = target - h1;
					const double margin = (std::abs(d0) + std::abs(d1)) * 1e-9 +
							1e-13 * (std::abs(h0) + std::abs(h1) + std::abs(target)) + 1e-30;
					row_lo[lx + u] = float((h0 + d0 * a) - margin);
					row_hi[lx + u] = float((h1 + d1 * a) + margin);
				}
			}
		}
		for (; i < i1; i++) {
			scalar_exact(i, j);
		}
	}
}

void apply_flatten_run_subtile(const LevelFlattenDab *all_dabs, size_t run_start, size_t run_count,
		const terra::Grid &g, const terra::Rect &sub, float *H, int pitch, int ox0, int oy0,
		std::vector<size_t> &hits, std::vector<float> &h_lo, std::vector<float> &h_hi) {
	if (sub.empty()) {
		return;
	}
	double sx0, sz0, sx1, sz1;
	terra::rect_world_box(g, sub, sx0, sz0, sx1, sz1);
	hits.clear();
	bool all_suffix_safe = true;
	for (size_t q = 0; q < run_count; q++) {
		const LevelFlattenDab &d = all_dabs[run_start + q];
		if (!std::isfinite(d.x0) || !std::isfinite(d.z0) || !std::isfinite(d.x1) || !std::isfinite(d.z1)) {
			continue;
		}
		if (d.x1 < sx0 - g.sx || d.x0 > sx1 + g.sx || d.z1 < sz0 - g.sz || d.z0 > sz1 + g.sz) {
			continue;
		}
		hits.push_back(run_start + q);
		if (!d.valid_fast) {
			all_suffix_safe = false;
		}
	}
	if (hits.empty()) {
		return;
	}
	// Try backward suffix interval proof when enough overlapping dabs hit this sub-tile.
	size_t k_start = 0;
	if (all_suffix_safe && hits.size() >= 24) {
		const double corners_x[2] = { sx0, sx1 };
		const double corners_z[2] = { sz0, sz1 };
		double min_exp = 0.0;
		for (size_t idx = hits.size(); idx > 0; idx--) {
			const LevelFlattenDab &d = all_dabs[hits[idx - 1]];
			double max_d2 = 0.0;
			for (double cx : corners_x) {
				for (double cz : corners_z) {
					const double px = cx - d.ax;
					const double pz = cz - d.az;
					const double t = d.l2 > 0.0 ? std::clamp((px * d.sx + pz * d.sz) / d.l2, 0.0, 1.0) : 0.0;
					const double dx = px - d.sx * t;
					const double dz = pz - d.sz * t;
					max_d2 = std::max(max_d2, dx * dx + dz * dz);
				}
			}
			if (max_d2 < d.rad2) {
				const double w_min = 1.0 - max_d2 / d.rad2;
				min_exp += LEVEL_FLATTEN_RATE * (w_min * w_min) * d.sec;
			}
			if (min_exp >= 26.0) {
				k_start = idx - 1;
				break;
			}
		}
	}

	if (k_start >= 16) {
		const int sw = sub.x1 - sub.x0;
		const int sh = sub.y1 - sub.y0;
		float lo_v = 1e30f, hi_v = -1e30f;
		bool init_finite = true;
		for (int j = sub.y0; j < sub.y1; j++) {
			const float *row = H + int64_t(j - oy0) * pitch + (sub.x0 - ox0);
			for (int i = 0; i < sw; i++) {
				const float v = row[i];
				if (!std::isfinite(v) || std::abs(v) > 1e6f) {
					init_finite = false;
					break;
				}
				lo_v = std::min(lo_v, v);
				hi_v = std::max(hi_v, v);
			}
			if (!init_finite) {
				break;
			}
		}
		if (init_finite) {
			for (size_t idx = 0; idx < k_start; idx++) {
				const float tf = all_dabs[hits[idx]].target_f;
				lo_v = std::min(lo_v, tf);
				hi_v = std::max(hi_v, tf);
			}
			const size_t sn = size_t(sw) * size_t(sh);
			h_lo.assign(sn, lo_v);
			h_hi.assign(sn, hi_v);
			for (size_t idx = k_start; idx < hits.size(); idx++) {
				apply_flatten_dab_rect(all_dabs[hits[idx]], g, sub, h_lo.data(), h_hi.data(), sw, sub.x0, sub.y0);
			}
			for (int j = sub.y0; j < sub.y1; j++) {
				float *dst_row = H + int64_t(j - oy0) * pitch + (sub.x0 - ox0);
				const size_t local_row = size_t(j - sub.y0) * size_t(sw);
				for (int lx = 0; lx < sw; lx++) {
					const size_t q = local_row + size_t(lx);
					const float vlo = h_lo[q];
					const float vhi = h_hi[q];
					if (std::memcmp(&vlo, &vhi, 4) == 0 && vlo != 0.0f && std::isfinite(vlo)) {
						dst_row[lx] = vlo;
					} else {
						const int gi = sub.x0 + lx;
						float h = dst_row[lx];
						for (size_t hidx : hits) {
							const LevelFlattenDab &d = all_dabs[hidx];
							const double d2 = level_seg_d2_exact(d.ax, d.az, d.sx, d.sz, d.l2, g, gi, j);
							const double t2 = d2 / d.rad2;
							if (t2 >= 1.0) {
								continue;
							}
							const double w = (1.0 - t2) * (1.0 - t2);
							const double ae = 1.0 - terra::det_exp(-LEVEL_FLATTEN_RATE * w * d.sec);
							h = float(double(h) + (d.target - double(h)) * ae);
						}
						dst_row[lx] = h;
					}
				}
			}
			return;
		}
	}

	for (size_t hidx : hits) {
		apply_flatten_dab_rect(all_dabs[hidx], g, sub, H, nullptr, pitch, ox0, oy0);
	}
}

void apply_tier_run_rect(const LevelTierDab *all_dabs, const LevelRun &run, const terra::Grid &g,
		const terra::Rect &r, float *H, int pitch, int ox0, int oy0, std::vector<size_t> &hits,
		std::vector<double> &inset) {
	double rx0, rz0, rx1, rz1;
	terra::rect_world_box(g, r, rx0, rz0, rx1, rz1);
	if (run.x1 < rx0 - g.sx || run.x0 > rx1 + g.sx || run.z1 < rz0 - g.sz || run.z0 > rz1 + g.sz) {
		return;
	}
	hits.clear();
	terra::Rect box;
	for (size_t q = 0; q < run.count; q++) {
		const LevelTierDab &d = all_dabs[run.start + q];
		if (d.x1 < rx0 - g.sx || d.x0 > rx1 + g.sx || d.z1 < rz0 - g.sz || d.z0 > rz1 + g.sz) {
			continue;
		}
		const terra::Rect b = g.rect_world(d.x0, d.z0, d.x1, d.z1).inter(r);
		if (!b.empty()) {
			hits.push_back(run.start + q);
			box = box.unite(b);
		}
	}
	if (box.empty()) {
		return;
	}
	const int bw = box.x1 - box.x0;
	inset.assign(size_t(box.area()), 0.0);
	for (size_t hidx : hits) {
		const LevelTierDab &d = all_dabs[hidx];
		const terra::Rect b = g.rect_world(d.x0, d.z0, d.x1, d.z1).inter(box);
		if (b.empty()) {
			continue;
		}
		const double reach_m = d.reach_m;
		const double reach2 = d.reach2;
		for (int j = b.y0; j < b.y1; j++) {
			const double pz = g.wz(j) - d.az;
			const double pz_sz = pz * d.sz;
			double *irow = inset.data() + size_t(j - box.y0) * size_t(bw);
			for (int i = b.x0; i < b.x1; i++) {
				const double px = g.wx(i) - d.ax;
				const double t = d.l2 > 0.0 ? std::clamp((px * d.sx + pz_sz) / d.l2, 0.0, 1.0) : 0.0;
				const double dx = px - d.sx * t;
				const double dz = pz - d.sz * t;
				const double d2 = dx * dx + dz * dz;
				if (d2 >= reach2) {
					continue;
				}
				const double cand = reach_m - std::sqrt(d2);
				const int lx = i - box.x0;
				if (cand > irow[lx]) {
					irow[lx] = cand;
				}
			}
		}
	}
	const double target = run.tier_target;
	const bool up = run.tier_up;
	for (int j = box.y0; j < box.y1; j++) {
		const double *irow = inset.data() + size_t(j - box.y0) * size_t(bw);
		float *hrow = H + int64_t(j - oy0) * pitch + (box.x0 - ox0);
		for (int lx = 0; lx < bw; lx++) {
			const double in = irow[lx];
			const double start = double(hrow[lx]);
			if (in <= 0.0 || (up && start >= target) || (!up && start <= target)) {
				continue;
			}
			hrow[lx] = float(level_tier_goal(start, target, in));
		}
	}
}

// Ziv-guarded bit-exact update: h = float(h + hgt * det_pow(1.0 - t2, prof)) for prof >= 0.0.
inline float ziv_add_pow(float cur, double hgt, double t2, double prof) {
	const double b = 1.0 - t2;
	if (prof == 0.0) {
		return float(double(cur) + hgt);
	}
	double p_fast = 0.0;
	double rel_err = 0.0;
	bool can_fast = true;
	if (prof == 2.0) {
		p_fast = b * b;
		rel_err = 1e-12;
	} else if (prof == 1.0) {
		p_fast = b;
		rel_err = 1e-12;
	} else if (b > 0.0 && b < 1.0) {
		const double ln_b = fast_log_unit(b);
		const double arg = prof * ln_b;
		if (arg >= -36.0 && arg <= 0.0) {
			p_fast = fast_exp8_neg(arg);
			rel_err = 1e-8;
		} else {
			can_fast = false;
		}
	} else {
		can_fast = false;
	}
	if (can_fast) {
		const double hd = double(cur);
		const double delta = hgt * p_fast;
		const double y = hd + delta;
		const double err = std::abs(hgt) * rel_err * std::max(1.0, p_fast) +
				1e-13 * (std::abs(hd) + std::abs(delta)) + 1e-30;
		const float flo = float(y - err);
		const float fhi = float(y + err);
		if (flo == fhi && flo != 0.0f) {
			return flo;
		}
	}
	return float(double(cur) + hgt * terra::det_pow(b, prof));
}

inline double hill_stamp_neg_profile(double t2, double prof) {
	const double t = std::sqrt(std::max(0.0, t2));
	if (prof > -1.5) {
		if (t <= 0.55) {
			return 1.0;
		}
		if (t < 0.85) {
			return 1.0 - 0.88 * terra::smoothstep(0.55, 0.85, t);
		}
		const double q = (t - 0.85) / 0.15;
		return 0.12 * (1.0 - q) * (1.0 - q);
	}
	constexpr double RIM_T = 0.72;
	constexpr double RIM_H = 0.32;
	if (t < RIM_T) {
		const double u = t / RIM_T;
		return -1.0 + (1.0 + RIM_H) * terra::smoothstep(0.0, 1.0, u * u);
	}
	const double v = (t - RIM_T) / (1.0 - RIM_T);
	return RIM_H * (1.0 - terra::smoothstep(0.0, 1.0, v));
}

inline double ridge_stamp_neg_profile(double t2, double prof) {
	const double t = std::sqrt(std::max(0.0, t2));
	if (prof > -1.5) {
		return (1.0 - t) * (1.0 - t2);
	}
	if (t <= 0.30) {
		return 1.0;
	}
	if (t < 0.78) {
		return 1.0 - 0.90 * terra::smoothstep(0.30, 0.78, t);
	}
	const double q = (t - 0.78) / 0.22;
	return 0.10 * (1.0 - q) * (1.0 - q);
}

inline double rules_value_noise(double x, double z, uint64_t salt) {
	const double fx = std::floor(x), fz = std::floor(z);
	const uint64_t ix = uint64_t(int64_t(fx)), iz = uint64_t(int64_t(fz));
	auto h = [&](uint64_t a, uint64_t b) {
		return terra::hash01(int64_t((a * 0x8DA6B343ull) ^ (b * 0xD8163841ull) ^ salt));
	};
	const double tx = x - fx, tz = z - fz;
	const double sx = tx * tx * (3.0 - 2.0 * tx), sz = tz * tz * (3.0 - 2.0 * tz);
	const double a = h(ix, iz) + (h(ix + 1, iz) - h(ix, iz)) * sx;
	const double b = h(ix, iz + 1) + (h(ix + 1, iz + 1) - h(ix, iz + 1)) * sx;
	return a + (b - a) * sz;
}

inline double rules_bank_wander(double x, double z) {
	const double n = rules_value_noise(x / terra::WANDER_BROAD_M, z / terra::WANDER_BROAD_M, 0x5EA5104Eull) * 0.72 +
			rules_value_noise(x / terra::WANDER_FINE_M + 17.3, z / terra::WANDER_FINE_M - 4.1, 0xB0A7F00Dull) * 0.28;
	return terra::smoothstep(0.3, 0.7, n);
}

} // namespace

void prepare_level(const terra::Prim &p, PreparedLevel &out) {
	out.flatten.clear();
	out.tier.clear();
	out.runs.clear();
	const size_t n = p.d.size() - p.d.size() % LEVEL_STRIDE;
	size_t k = 0;
	while (k < n) {
		if (p.d[k + 7] == 0.0f) {
			LevelRun run;
			run.is_tier = false;
			run.start = out.flatten.size();
			while (k < n && p.d[k + 7] == 0.0f) {
				LevelFlattenDab d;
				d.ax = double(p.d[k]);
				d.az = double(p.d[k + 1]);
				d.bx = double(p.d[k + 2]);
				d.bz = double(p.d[k + 3]);
				d.rad = double(p.d[k + 4]);
				d.target_f = p.d[k + 5];
				d.target = double(d.target_f);
				d.sec = double(p.d[k + 6]);
				d.sx = d.bx - d.ax;
				d.sz = d.bz - d.az;
				d.l2 = d.sx * d.sx + d.sz * d.sz;
				d.rad2 = d.rad * d.rad;
				d.inv_rad2 = (d.rad > 0.0 && std::isfinite(d.rad2) && d.rad2 > 0.0) ? (1.0 / d.rad2) : 0.0;
				d.k_scale = -LEVEL_FLATTEN_RATE * d.sec;
				d.x0 = std::min(d.ax, d.bx) - d.rad;
				d.z0 = std::min(d.az, d.bz) - d.rad;
				d.x1 = std::max(d.ax, d.bx) + d.rad;
				d.z1 = std::max(d.az, d.bz) + d.rad;
				d.valid_fast = std::isfinite(d.ax) && std::isfinite(d.az) && std::isfinite(d.bx) &&
						std::isfinite(d.bz) && std::isfinite(d.rad) && std::isfinite(d.target) &&
						std::isfinite(d.sec) && (d.rad > 0.0) && (d.rad2 > 0.0) && std::isfinite(d.rad2) &&
						(d.sec >= 0.0) && (d.k_scale >= -36.0) && (std::abs(d.target) <= 1e6);
				if (std::isfinite(d.x0) && std::isfinite(d.z0) && std::isfinite(d.x1) && std::isfinite(d.z1)) {
					run.x0 = std::min(run.x0, d.x0);
					run.z0 = std::min(run.z0, d.z0);
					run.x1 = std::max(run.x1, d.x1);
					run.z1 = std::max(run.z1, d.z1);
				}
				out.flatten.push_back(d);
				k += LEVEL_STRIDE;
			}
			run.count = out.flatten.size() - run.start;
			out.runs.push_back(run);
			continue;
		}
		const float edge0 = p.d[k + 7];
		const float target0 = p.d[k + 5];
		LevelRun run;
		run.is_tier = true;
		run.tier_up = (edge0 == 1.0f);
		run.tier_target = double(target0);
		run.start = out.tier.size();
		// do-while guarantees progress even when edge0 or target0 is NaN (NaN == NaN is false).
		do {
			LevelTierDab d;
			d.ax = double(p.d[k]);
			d.az = double(p.d[k + 1]);
			d.bx = double(p.d[k + 2]);
			d.bz = double(p.d[k + 3]);
			d.reach_m = double(p.d[k + 4]) + LEVEL_TIER_SOFTEN_M;
			d.reach2 = d.reach_m * d.reach_m;
			d.sx = d.bx - d.ax;
			d.sz = d.bz - d.az;
			d.l2 = d.sx * d.sx + d.sz * d.sz;
			d.x0 = std::min(d.ax, d.bx) - d.reach_m;
			d.z0 = std::min(d.az, d.bz) - d.reach_m;
			d.x1 = std::max(d.ax, d.bx) + d.reach_m;
			d.z1 = std::max(d.az, d.bz) + d.reach_m;
			if (std::isfinite(d.x0) && std::isfinite(d.z0) && std::isfinite(d.x1) && std::isfinite(d.z1)) {
				run.x0 = std::min(run.x0, d.x0);
				run.z0 = std::min(run.z0, d.z0);
				run.x1 = std::max(run.x1, d.x1);
				run.z1 = std::max(run.z1, d.z1);
			}
			out.tier.push_back(d);
			k += LEVEL_STRIDE;
		} while (k < n && p.d[k + 7] == edge0 && p.d[k + 5] == target0);
		run.count = out.tier.size() - run.start;
		out.runs.push_back(run);
	}
}

void compose_level_rect(
		const PreparedLevel &pl, const terra::Grid &g, const terra::Rect &r, float *H, int pitch, int ox0, int oy0) {
	if (H == nullptr || r.empty() || pl.runs.empty()) {
		return;
	}
	const int eff_pitch = pitch > 0 ? pitch : g.w;
	const int eff_x0 = pitch > 0 ? ox0 : 0;
	const int eff_y0 = pitch > 0 ? oy0 : 0;
	double rx0, rz0, rx1, rz1;
	terra::rect_world_box(g, r, rx0, rz0, rx1, rz1);

	thread_local std::vector<size_t> tl_hits;
	thread_local std::vector<float> tl_hlo, tl_hhi;
	thread_local std::vector<double> tl_inset;

	for (const LevelRun &run : pl.runs) {
		if (run.count == 0) {
			continue;
		}
		if (run.x1 < rx0 - g.sx || run.x0 > rx1 + g.sx || run.z1 < rz0 - g.sz || run.z0 > rz1 + g.sz) {
			continue;
		}
		if (run.is_tier) {
			apply_tier_run_rect(pl.tier.data(), run, g, r, H, eff_pitch, eff_x0, eff_y0, tl_hits, tl_inset);
		} else {
			// Subdivide tile into 32x32 sub-tiles so backward suffix interval proof captures
			// interior and flank valley tiles tightly without boundary spillover.
			constexpr int SUB = 32;
			for (int sy0 = r.y0; sy0 < r.y1; sy0 += SUB) {
				const int sy1 = std::min(r.y1, sy0 + SUB);
				for (int sx0 = r.x0; sx0 < r.x1; sx0 += SUB) {
					const int sx1 = std::min(r.x1, sx0 + SUB);
					apply_flatten_run_subtile(pl.flatten.data(), run.start, run.count, g,
							terra::Rect{ sx0, sy0, sx1, sy1 }, H, eff_pitch, eff_x0, eff_y0, tl_hits, tl_hlo,
							tl_hhi);
				}
			}
		}
	}
}

void compose_hill_rect(
		const terra::Prim &p, const terra::Grid &g, const terra::Rect &r, float *H, int pitch, int ox0, int oy0) {
	if (H == nullptr || r.empty() || p.d.size() < 5 || !(g.sx > 0.0) || !(g.sz > 0.0) || !std::isfinite(g.sx) ||
			!std::isfinite(g.sz)) {
		return;
	}
	const double cx = double(p.d[0]), cz = double(p.d[1]), hgt = double(p.d[2]), rad = double(p.d[3]),
				 prof = double(p.d[4]);
	if (!std::isfinite(cx) || !std::isfinite(cz) || !std::isfinite(hgt) || !std::isfinite(rad) ||
			!std::isfinite(prof) || !(rad > 0.0)) {
		return;
	}
	const terra::Rect b = g.rect_world(cx - rad, cz - rad, cx + rad, cz + rad).inter(r);
	if (b.empty()) {
		return;
	}
	const int eff_pitch = pitch > 0 ? pitch : g.w;
	const int eff_x0 = pitch > 0 ? ox0 : 0;
	const int eff_y0 = pitch > 0 ? oy0 : 0;
	const double rad2 = rad * rad;
	for (int j = b.y0; j < b.y1; j++) {
		const double dz = g.wz(j) - cz;
		const double dz2 = dz * dz;
		if (dz2 >= rad2) {
			continue;
		}
		const double rem = std::sqrt(rad2 - dz2);
		const int i0 = clamp_sample_floor(g.fx(cx - rem), b.x0, b.x1);
		const int i1 = std::min(b.x1, clamp_sample_ceil(g.fx(cx + rem), b.x0, b.x1) + 1);
		float *row = H + int64_t(j - eff_y0) * eff_pitch;
		for (int i = i0; i < i1; i++) {
			const double dx = g.wx(i) - cx;
			const double t2 = (dx * dx + dz2) / rad2;
			if (t2 >= 1.0) {
				continue;
			}
			const int lx = i - eff_x0;
			if (prof >= 0.0) {
				row[lx] = ziv_add_pow(row[lx], hgt, t2, prof);
			} else {
				row[lx] = float(double(row[lx]) + hgt * hill_stamp_neg_profile(t2, prof));
			}
		}
	}
}

void compose_ridge_rect(
		const terra::Prim &p, const terra::Grid &g, const terra::Rect &r, float *H, int pitch, int ox0, int oy0) {
	if (H == nullptr || r.empty() || p.d.size() < 7 || !(g.sx > 0.0) || !(g.sz > 0.0) || !std::isfinite(g.sx) ||
			!std::isfinite(g.sz)) {
		return;
	}
	const double hgt = double(p.d[0]), wid = double(p.d[1]), prof = double(p.d[2]);
	if (!std::isfinite(hgt) || !std::isfinite(wid) || !std::isfinite(prof) || !(wid > 0.0)) {
		return;
	}
	terra::Line l;
	for (size_t k = 3; k + 1 < p.d.size(); k += 2) {
		if (!std::isfinite(p.d[k]) || !std::isfinite(p.d[k + 1])) {
			continue;
		}
		l.x.push_back(double(p.d[k]));
		l.z.push_back(double(p.d[k + 1]));
	}
	if (l.n() < 2) {
		return;
	}
	double bx0, bz0, bx1, bz1;
	terra::rect_world_box(g, r, bx0, bz0, bx1, bz1);
	std::vector<int> segs;
	terra::segments_near(l, wid, bx0, bz0, bx1, bz1, segs);
	if (segs.empty()) {
		return;
	}
	struct Seg {
		double ax, az, dx, dz, len2;
	};
	std::vector<Seg> sdata;
	sdata.reserve(segs.size());
	for (int k : segs) {
		const double ax = l.x[k], az = l.z[k];
		const double dx = l.x[k + 1] - ax, dz = l.z[k + 1] - az;
		sdata.push_back(Seg{ ax, az, dx, dz, dx * dx + dz * dz });
	}
	const int eff_pitch = pitch > 0 ? pitch : g.w;
	const int eff_x0 = pitch > 0 ? ox0 : 0;
	const int eff_y0 = pitch > 0 ? oy0 : 0;
	const double wid2 = wid * wid;
	for (int j = r.y0; j < r.y1; j++) {
		const double wz = g.wz(j);
		float *row = H + int64_t(j - eff_y0) * eff_pitch;
		for (int i = r.x0; i < r.x1; i++) {
			const double wx = g.wx(i);
			double best = 1e30;
			for (const Seg &s : sdata) {
				const double t =
						s.len2 > 0.0 ? std::clamp(((wx - s.ax) * s.dx + (wz - s.az) * s.dz) / s.len2, 0.0, 1.0) : 0.0;
				const double qx = s.ax + s.dx * t - wx;
				const double qz = s.az + s.dz * t - wz;
				best = std::min(best, qx * qx + qz * qz);
			}
			const double t2 = best / wid2;
			if (t2 >= 1.0) {
				continue;
			}
			const int lx = i - eff_x0;
			if (prof >= 0.0) {
				row[lx] = ziv_add_pow(row[lx], hgt, t2, prof);
			} else {
				row[lx] = float(double(row[lx]) + hgt * ridge_stamp_neg_profile(t2, prof));
			}
		}
	}
}

void rules_rect_fast(const std::vector<terra::Rule> &rules, const terra::Grid &g, const terra::Rect &r,
		const terra::FieldInputs &in, uint8_t *CT) {
	constexpr int NC = 32;
	const float cap_w_f = float(double(terra::DIST_CAP_WATER) * g.step_min());
	const float cap_p_f = float(double(terra::DIST_CAP_PATH) * g.step_min());
	const float cap_f_f = float(double(terra::DIST_CAP_FOOT) * g.step_min());
	const double cap_wet = terra::det_exp(-double(cap_w_f) / 1.2);
	const uint8_t cap_wet_u8 = terra::unit_u8(cap_wet);
	const int nrules = int(rules.size());

	// Precompute which rules can ever have weight > 0 on a plain dry/unpainted/no-path/no-wall sample
	// (depth == 0, DW == cap_w, DP == cap_p, DF == cap_f, PW == 0, PM == 0, LN <= NO_LEVEL).
	// Matches terra::rule_weight's float32 (t.lo - t.soft) and (t.hi + t.soft) edge rounding exactly.
	auto term_lo_zero = [](const terra::Term &t, double val) -> bool {
		if (t.lo <= -1e8f) {
			return false;
		}
		if (t.soft > 0.0f) {
			const float e0 = t.lo - t.soft;
			const float e1 = t.lo + t.soft;
			return e1 > e0 ? (val <= double(e0)) : (val < double(e0));
		}
		return val < double(t.lo);
	};
	auto term_hi_zero = [](const terra::Term &t, double val) -> bool {
		if (t.hi >= 1e8f) {
			return false;
		}
		if (t.soft > 0.0f) {
			const float e0 = t.hi - t.soft;
			const float e1 = t.hi + t.soft;
			return e1 > e0 ? (val >= double(e1)) : (val > double(e1));
		}
		return val > double(t.hi);
	};
	std::vector<int> plain_rules;
	plain_rules.reserve(size_t(nrules));
	for (int ri = nrules - 1; ri >= 0; ri--) {
		bool possible = true;
		for (const terra::Term &t : rules[ri].terms) {
			auto term_zero_at = [&](double val) {
				return term_lo_zero(t, val) || term_hi_zero(t, val);
			};
			switch (t.field) {
				case terra::F_DEPTH:
				case terra::F_PAINT:
				case terra::F_PATHCOV:
					if (term_zero_at(0.0)) {
						possible = false;
					}
					break;
				case terra::F_DWATER:
					if (term_zero_at(double(cap_w_f))) {
						possible = false;
					}
					break;
				case terra::F_DPATH:
					if (term_zero_at(double(cap_p_f))) {
						possible = false;
					}
					break;
				case terra::F_DFOOT:
					if (term_zero_at(double(cap_f_f))) {
						possible = false;
					}
					break;
				case terra::F_WET:
					if (term_zero_at(cap_wet)) {
						possible = false;
					}
					break;
				case terra::F_RISE:
					if (term_zero_at(terra::NO_RISE)) {
						possible = false;
					}
					break;
				case terra::F_BANK:
					if (term_hi_zero(t, double(cap_w_f) - terra::BANK_WANDER_M) || term_lo_zero(t, double(cap_w_f))) {
						possible = false;
					}
					break;
				default:
					break;
			}
			if (!possible) {
				break;
			}
		}
		if (possible) {
			plain_rules.push_back(ri);
		}
	}

	double f[terra::F_COUNT];
	float last_dw = cap_w_f;
	double last_wet = cap_wet;

	for (int j = r.y0; j < r.y1; j++) {
		const double wz = g.wz(j);
		const int64_t row_o = int64_t(j) * g.w;
		for (int i = r.x0; i < r.x1; i++) {
			const int64_t o = row_o + i;
			const float h2_f = in.H2[o];
			const float dw_f = in.DW[o];
			const float wl_f = in.WL[o];
			const float dp_f = in.DP[o];
			const float df_f = in.DF[o];
			const uint8_t pw0 = in.PW[o * 4];
			const uint8_t pm0 = in.PM[o];
			const float ln_f = in.LN[o];
			const bool is_plain = (wl_f <= h2_f) && (dw_f == cap_w_f) && (dp_f == cap_p_f) && (df_f == cap_f_f) &&
					(pw0 == 0) && (pm0 == 0) && (ln_f <= terra::NO_LEVEL);
			const double depth = is_plain ? 0.0 : std::max(0.0, double(wl_f) - double(h2_f));
			double wet;
			uint8_t wet_u8;
			if (is_plain) {
				wet = cap_wet;
				wet_u8 = cap_wet_u8;
			} else if (depth > 0.0) {
				wet = 1.0;
				wet_u8 = 255;
			} else if (dw_f == cap_w_f) {
				wet = cap_wet;
				wet_u8 = cap_wet_u8;
			} else {
				if (dw_f != last_dw) {
					last_dw = dw_f;
					last_wet = terra::det_exp(-double(dw_f) / 1.2);
				}
				wet = last_wet;
				wet_u8 = terra::unit_u8(wet);
			}
			f[terra::F_DEPTH] = depth;
			f[terra::F_SLOPE] = in.SL[o];
			f[terra::F_DWATER] = dw_f;
			f[terra::F_DPATH] = dp_f;
			f[terra::F_DFOOT] = df_f;
			f[terra::F_WET] = wet;
			f[terra::F_PAINT] = pw0 / 255.0;
			f[terra::F_HEIGHT] = h2_f;
			f[terra::F_PATHCOV] = pm0 / 255.0;
			f[terra::F_CURV] = in.CV[o];
			f[terra::F_RISE] = ln_f > terra::NO_LEVEL ? double(h2_f) - ln_f : terra::NO_RISE;
			bool bank_ready = false;

			double acc[NC] = {};
			int max_c = 0;
			double rem = 1.0;
			auto eval_rule = [&](int ri) {
				const terra::Rule &rule = rules[ri];
				double w = 1.0;
				for (const terra::Term &t : rule.terms) {
					double val;
					if (t.field == terra::F_BANK) {
						if (!bank_ready) {
							const double dwd = double(dw_f);
							if (term_hi_zero(t, dwd - terra::BANK_WANDER_M) || term_lo_zero(t, dwd)) {
								w = 0.0;
								break;
							}
							f[terra::F_BANK] = dwd - terra::BANK_WANDER_M * rules_bank_wander(g.wx(i), wz);
							bank_ready = true;
						}
						val = f[terra::F_BANK];
					} else {
						val = f[t.field];
					}
					if (t.lo > -1e8f) {
						w *= t.soft > 0.0f ? terra::smoothstep(t.lo - t.soft, t.lo + t.soft, val) :
											 (val >= t.lo ? 1.0 : 0.0);
						if (w <= 0.0) {
							break;
						}
					}
					if (t.hi < 1e8f) {
						w *= 1.0 -
								(t.soft > 0.0f ? terra::smoothstep(t.hi - t.soft, t.hi + t.soft, val) :
												 (val > t.hi ? 1.0 : 0.0));
						if (w <= 0.0) {
							break;
						}
					}
				}
				if (w <= 0.0) {
					return;
				}
				const int cls = std::clamp(rule.cls < 0 ? int(in.PI[o * 4]) : rule.cls, 0, NC - 1);
				acc[cls] += w * rem;
				if (cls > max_c) {
					max_c = cls;
				}
				rem *= 1.0 - w;
			};
			if (is_plain) {
				for (int ri : plain_rules) {
					if (rem <= 0.0) {
						break;
					}
					eval_rule(ri);
				}
			} else {
				for (int ri = nrules - 1; ri >= 0 && rem > 0.0; ri--) {
					eval_rule(ri);
				}
			}
			int a = 0, b = 0;
			double ca = acc[0], cb = 0.0;
			for (int c = 1; c <= max_c; c++) {
				if (acc[c] > ca) {
					b = a;
					cb = ca;
					a = c;
					ca = acc[c];
				} else if (acc[c] > cb) {
					b = c;
					cb = acc[c];
				}
			}
			const double blend = (ca + cb) > 0.0 && cb > 0.0 ? cb / (ca + cb) : 0.0;
			uint8_t *out = CT + o * 4;
			out[0] = uint8_t(a);
			out[1] = uint8_t(cb > 0.0 ? b : a);
			out[2] = terra::unit_u8(blend);
			out[3] = wet_u8;
		}
	}
}

void derived_water_levels_wet(const terra::Grid &g, const float *H2, const float *WL, int doc_w, int doc_h,
		float *out_levels, uint8_t *out_wet) {
	if (H2 == nullptr || WL == nullptr || out_levels == nullptr || out_wet == nullptr || doc_w <= 0 || doc_h <= 0 ||
			g.w <= 0 || g.h <= 0) {
		return;
	}
	const float dry = -std::numeric_limits<float>::infinity();
	const int max_a = std::min(doc_w, (g.w + 1) / 2);
	const int max_b = std::min(doc_h, (g.h + 1) / 2);
	for (int b = 0; b < doc_h; b++) {
		float *lrow = out_levels + int64_t(b) * doc_w;
		uint8_t *wrow = out_wet + int64_t(b) * doc_w;
		if (b >= max_b) {
			for (int a = 0; a < doc_w; a++) {
				lrow[a] = dry;
				wrow[a] = 0;
			}
			continue;
		}
		const int64_t drow = int64_t(2 * b) * g.w;
		for (int a = 0; a < max_a; a++) {
			const int64_t o = drow + 2 * a;
			const float h = H2[o];
			const float wl = WL[o];
			if (wl > h) {
				lrow[a] = wl;
				wrow[a] = 1;
			} else {
				lrow[a] = dry;
				wrow[a] = 0;
			}
		}
		for (int a = max_a; a < doc_w; a++) {
			lrow[a] = dry;
			wrow[a] = 0;
		}
	}
}

} // namespace ttopen
