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

} // namespace ttopen
