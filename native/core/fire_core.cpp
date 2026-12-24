#include "fire_core.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <unordered_map>

namespace ttfire {

namespace {

inline double clamp_d(double v, double lo, double hi) {
	return v < lo ? lo : (v > hi ? hi : v);
}

inline float clamp_f(float v, float lo, float hi) {
	return v < lo ? lo : (v > hi ? hi : v);
}

inline int32_t clamp_i(int32_t v, int32_t lo, int32_t hi) {
	return v < lo ? lo : (v > hi ? hi : v);
}

inline double lerp_d(double a, double b, double t) {
	return a + (b - a) * t;
}

inline double lerpf_compat(double a, double b, double t) {
	return a + (b - a) * t;
}

inline double smoothstep_d(double edge0, double edge1, double x) {
	double t = clamp_d((x - edge0) / (edge1 - edge0), 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}

inline int64_t lattice_key(int32_t ix, int32_t iz) {
	// Unsigned multiply avoids signed overflow UB while matching GDScript's 64-bit two's complement.
	uint64_t a = static_cast<uint64_t>(static_cast<int64_t>(ix)) * 73856093ULL;
	uint64_t b = static_cast<uint64_t>(static_cast<int64_t>(iz)) * 19349663ULL;
	return static_cast<int64_t>(a ^ b);
}

inline double f32_d(double v) {
	return static_cast<double>(static_cast<float>(v));
}

inline double value_noise(int64_t map_seed, double qx, double qz) {
	float qxf = static_cast<float>(qx);
	float qzf = static_cast<float>(qz);
	int32_t cx = static_cast<int32_t>(std::floor(qxf));
	int32_t cz = static_cast<int32_t>(std::floor(qzf));
	float fx = qxf - static_cast<float>(cx);
	float fz = qzf - static_cast<float>(cz);
	fx = fx * fx * (3.0f - 2.0f * fx);
	fz = fz * fz * (3.0f - 2.0f * fz);
	double a = sample_noise(map_seed, lattice_key(cx, cz));
	double b = sample_noise(map_seed, lattice_key(cx + 1, cz));
	double d = sample_noise(map_seed, lattice_key(cx, cz + 1));
	double e = sample_noise(map_seed, lattice_key(cx + 1, cz + 1));
	return lerpf_compat(lerpf_compat(a, b, static_cast<double>(fx)), lerpf_compat(d, e, static_cast<double>(fx)), static_cast<double>(fz));
}

inline double bilinear_mask(
		const uint8_t *mask, int32_t cols, int32_t rows, double at_x, double at_z) {
	if (cols < 2 || rows < 2 || mask == nullptr) {
		return 0.0;
	}
	double fx = clamp_d(at_x, 0.0, static_cast<double>(cols - 1));
	double fz = clamp_d(at_z, 0.0, static_cast<double>(rows - 1));
	int32_t x0 = std::min(static_cast<int32_t>(std::floor(fx)), cols - 2);
	int32_t z0 = std::min(static_cast<int32_t>(std::floor(fz)), rows - 2);
	double tx = fx - static_cast<double>(x0);
	double tz = fz - static_cast<double>(z0);
	int64_t i = static_cast<int64_t>(z0) * cols + x0;
	double top = lerpf_compat(static_cast<double>(mask[i]), static_cast<double>(mask[i + 1]), tx);
	double bottom =
			lerpf_compat(static_cast<double>(mask[i + cols]), static_cast<double>(mask[i + cols + 1]), tx);
	return lerpf_compat(top, bottom, tz);
}

inline double triangle_height(
		const float *grid, int32_t cols, int32_t rows, double at_x, double at_z) {
	if (cols < 2 || rows < 2 || grid == nullptr) {
		return 0.0;
	}
	double fx = clamp_d(at_x, 0.0, static_cast<double>(cols - 1));
	double fz = clamp_d(at_z, 0.0, static_cast<double>(rows - 1));
	int32_t x0 = std::min(static_cast<int32_t>(std::floor(fx)), cols - 2);
	int32_t z0 = std::min(static_cast<int32_t>(std::floor(fz)), rows - 2);
	double tx = fx - static_cast<double>(x0);
	double tz = fz - static_cast<double>(z0);
	int64_t i = static_cast<int64_t>(z0) * cols + x0;
	if (tx + tz <= 1.0) {
		double h00 = static_cast<double>(grid[i]);
		double h10 = static_cast<double>(grid[i + 1]);
		double h01 = static_cast<double>(grid[i + cols]);
		return h00 + (h10 - h00) * tx + (h01 - h00) * tz;
	}
	double h11 = static_cast<double>(grid[i + cols + 1]);
	double h01 = static_cast<double>(grid[i + cols]);
	double h10 = static_cast<double>(grid[i + 1]);
	return h11 + (h01 - h11) * (1.0 - tx) + (h10 - h11) * (1.0 - tz);
}

struct Vec3d {
	double x = 0.0;
	double y = 0.0;
	double z = 0.0;
};

inline Vec3d normalize3(double x, double y, double z) {
	double len = std::sqrt(x * x + y * y + z * z);
	if (len <= 1e-12) {
		return { 0.0, 1.0, 0.0 };
	}
	double inv = 1.0 / len;
	return { x * inv, y * inv, z * inv };
}

inline Vec3d vertex_normal(
		const float *grid,
		int32_t cols,
		int32_t rows,
		int32_t x,
		int32_t z,
		double step_x,
		double step_z) {
	int32_t x0 = std::max(x - 1, 0);
	int32_t x1 = std::min(x + 1, cols - 1);
	int32_t z0 = std::max(z - 1, 0);
	int32_t z1 = std::min(z + 1, rows - 1);
	int64_t row = static_cast<int64_t>(z) * cols;
	double sx = static_cast<double>(grid[row + x1] - grid[row + x0]) /
			(static_cast<double>(x1 - x0) * step_x);
	double sz = static_cast<double>(grid[static_cast<int64_t>(z1) * cols + x] -
						grid[static_cast<int64_t>(z0) * cols + x]) /
			(static_cast<double>(z1 - z0) * step_z);
	return normalize3(-sx, 1.0, -sz);
}

inline double triangle_normal_y(
		const float *grid,
		int32_t cols,
		int32_t rows,
		double at_x,
		double at_z,
		double step_x,
		double step_z) {
	if (cols < 2 || rows < 2 || grid == nullptr) {
		return 1.0;
	}
	double fx = clamp_d(at_x, 0.0, static_cast<double>(cols - 1));
	double fz = clamp_d(at_z, 0.0, static_cast<double>(rows - 1));
	int32_t x0 = std::min(static_cast<int32_t>(std::floor(fx)), cols - 2);
	int32_t z0 = std::min(static_cast<int32_t>(std::floor(fz)), rows - 2);
	double tx = fx - static_cast<double>(x0);
	double tz = fz - static_cast<double>(z0);
	Vec3d n10 = vertex_normal(grid, cols, rows, x0 + 1, z0, step_x, step_z);
	Vec3d n01 = vertex_normal(grid, cols, rows, x0, z0 + 1, step_x, step_z);
	double nx = 0.0, ny = 0.0, nz = 0.0;
	if (tx + tz <= 1.0) {
		Vec3d n00 = vertex_normal(grid, cols, rows, x0, z0, step_x, step_z);
		double w00 = 1.0 - tx - tz;
		nx = n00.x * w00 + n10.x * tx + n01.x * tz;
		ny = n00.y * w00 + n10.y * tx + n01.y * tz;
		nz = n00.z * w00 + n10.z * tx + n01.z * tz;
	} else {
		Vec3d n11 = vertex_normal(grid, cols, rows, x0 + 1, z0 + 1, step_x, step_z);
		double w11 = tx + tz - 1.0;
		double w01 = 1.0 - tx;
		double w10 = 1.0 - tz;
		nx = n11.x * w11 + n01.x * w01 + n10.x * w10;
		ny = n11.y * w11 + n01.y * w01 + n10.y * w10;
		nz = n11.z * w11 + n01.z * w01 + n10.z * w10;
	}
	return normalize3(nx, ny, nz).y;
}

inline double base_height(double t) {
	double heat = t * 255.0;
	if (heat >= static_cast<double>(BLAZE_MIN)) {
		return BLAZE_HEIGHT_M;
	}
	if (heat < static_cast<double>(FLAME_MIN)) {
		return 0.0;
	}
	return lerpf_compat(
			f32_d(FLAME_HEIGHT_MIN),
			f32_d(FLAME_HEIGHT_MAX),
			(heat - static_cast<double>(FLAME_MIN)) /
					static_cast<double>(BLAZE_MIN - FLAME_MIN));
}

inline double flame_strength(double heat) {
	return (heat - static_cast<double>(FLAME_MIN)) /
			static_cast<double>(BLAZE_MIN - FLAME_MIN);
}

inline double flame_gap(double heat) {
	return lerpf_compat(f32_d(FLAME_GAP_MIN), f32_d(FLAME_GAP_MAX), flame_strength(heat));
}

struct LatticeWindow {
	int32_t origin_x = 0;
	int32_t origin_z = 0;
	int32_t width = 0;
	int32_t rows = 0;
	std::vector<float> px;
	std::vector<float> pz;
	std::vector<float> heat;
	std::vector<float> clump;

	inline int32_t index(int32_t ix, int32_t iz) const {
		return (iz - origin_z) * width + (ix - origin_x);
	}

	inline bool blaze(int32_t i) const {
		return heat[i] >= static_cast<float>(BLAZE_MIN) &&
				clump[i] >= static_cast<float>(BLAZE_GAP);
	}

	bool big(int32_t i) const {
		if (!blaze(i)) {
			return false;
		}
		int32_t z = i / width;
		int32_t x = i % width;
		for (int32_t dz = -1; dz <= 1; ++dz) {
			int32_t nz = z + dz;
			if (nz < 0 || nz >= rows) {
				continue;
			}
			for (int32_t dx = -1; dx <= 1; ++dx) {
				if (dx == 0 && dz == 0) {
					continue;
				}
				int32_t nx = x + dx;
				if (nx < 0 || nx >= width) {
					continue;
				}
				int32_t j = nz * width + nx;
				if (blaze(j) && (clump[j] > clump[i] || (clump[j] == clump[i] && j < i))) {
					return false;
				}
			}
		}
		return true;
	}

	bool beside_big(int32_t i) const {
		int32_t z = i / width;
		int32_t x = i % width;
		for (int32_t dz = -1; dz <= 1; ++dz) {
			int32_t nz = z + dz;
			if (nz < 0 || nz >= rows) {
				continue;
			}
			for (int32_t dx = -1; dx <= 1; ++dx) {
				if (dx == 0 && dz == 0) {
					continue;
				}
				int32_t nx = x + dx;
				if (nx < 0 || nx >= width) {
					continue;
				}
				if (big(nz * width + nx)) {
					return true;
				}
			}
		}
		return false;
	}
};

struct FlameEntry {
	float v[STRIDE];
};

inline bool row_has_fire(const uint8_t *row, int32_t x0, int32_t x1, uint8_t ember_min) {
	int32_t x = x0;
	// Fast 8-byte SWAR scan skips zero runs (99%+ of empty terrain on sparse campfire maps).
	while (x + 8 <= x1) {
		uint64_t word = 0;
		std::memcpy(&word, row + x, sizeof(uint64_t));
		if (word != 0ULL) {
			for (int32_t k = 0; k < 8; ++k) {
				if (row[x + k] >= ember_min) {
					return true;
				}
			}
		}
		x += 8;
	}
	for (; x < x1; ++x) {
		if (row[x] >= ember_min) {
			return true;
		}
	}
	return false;
}

inline int64_t cell_pack(int32_t cx, int32_t cz) {
	uint64_t hi = static_cast<uint64_t>(static_cast<uint32_t>(cz)) << 32;
	uint64_t lo = static_cast<uint64_t>(static_cast<uint32_t>(cx));
	return static_cast<int64_t>(hi | lo);
}

inline bool cell_row_order(int32_t ax, int32_t az, int32_t bx, int32_t bz) {
	return az < bz || (az == bz && ax < bx);
}

inline uint8_t clamp_u8_int(int32_t v) {
	return static_cast<uint8_t>(v < 0 ? 0 : (v > 255 ? 255 : v));
}

} // namespace

double sample_noise(int64_t map_seed, int64_t index) {
	uint64_t u_index = static_cast<uint64_t>(index);
	uint64_t u_seed = static_cast<uint64_t>(map_seed);
	uint32_t h = static_cast<uint32_t>((u_index * 0x9E3779B1ULL + u_seed * 0x85EBCA77ULL) & 0xFFFFFFFFULL);
	h ^= h >> 16;
	h = static_cast<uint32_t>((static_cast<uint64_t>(h) * 0x7FEB352DULL) & 0xFFFFFFFFULL);
	h ^= h >> 15;
	h = static_cast<uint32_t>((static_cast<uint64_t>(h) * 0x1B873593ULL) & 0xFFFFFFFFULL);
	h ^= h >> 16;
	return static_cast<double>(h) / 4294967296.0;
}

float plan_seed(int64_t map_seed, int32_t ix, int32_t iz) {
	int64_t row = static_cast<int64_t>(sample_noise(map_seed + 2, iz) * 2147483648.0);
	return static_cast<float>(sample_noise(row, ix) * 0.999);
}

double clump_at(int64_t map_seed, double px_d, double pz_d) {
	float px = static_cast<float>(px_d);
	float pz = static_cast<float>(pz_d);
	float wqx = px / static_cast<float>(CLUMP_WARP_CELL);
	float wqz = pz / static_cast<float>(CLUMP_WARP_CELL);
	float wx = static_cast<float>(value_noise(map_seed + 9, static_cast<double>(wqx), static_cast<double>(wqz)) - 0.5);
	float wz = static_cast<float>(value_noise(map_seed + 10, static_cast<double>(wqx + 5.3f), static_cast<double>(wqz + 1.7f)) - 0.5);
	float sx = px + wx * static_cast<float>(CLUMP_WARP_AMP);
	float sz = pz + wz * static_cast<float>(CLUMP_WARP_AMP);
	float ta_x = static_cast<float>(CLUMP_TURN_A_X);
	float ta_y = static_cast<float>(CLUMP_TURN_A_Y);
	float tb_x = static_cast<float>(CLUMP_TURN_B_X);
	float tb_y = static_cast<float>(CLUMP_TURN_B_Y);
	float qx = (sx * ta_x - sz * ta_y) / static_cast<float>(CLUMP_CELL_M);
	float qz = (sx * ta_y + sz * ta_x) / static_cast<float>(CLUMP_CELL_M);
	float fx = (qx * tb_x - qz * tb_y) * 2.3f;
	float fz = (qx * tb_y + qz * tb_x) * 2.3f;
	double v = 0.7 * value_noise(map_seed + 7, static_cast<double>(qx), static_cast<double>(qz)) +
			0.3 * value_noise(map_seed + 8, static_cast<double>(fx), static_cast<double>(fz));
	return smoothstep_d(0.22, 0.78, v);
}

int32_t block_pad_samples(double step_x, double step_z) {
	if (!std::isfinite(step_x) || !std::isfinite(step_z)) {
		return 0;
	}
	double min_step = std::max(std::min(step_x, step_z), 1e-4);
	double reach_m = PLACE_WARP_AMP + (static_cast<double>(WINDOW_MARGIN) + 1.0 + JITTER) * FLAME_SPACING_M;
	double padded = std::ceil(reach_m / min_step) + 2.0;
	return static_cast<int32_t>(clamp_d(padded, 0.0, 1000000.0));
}

bool block_has_fire(
		const uint8_t *fire_mask,
		int32_t samples_x,
		int32_t samples_z,
		int32_t bx,
		int32_t bz,
		int32_t block_size,
		int32_t pad_samples,
		uint8_t ember_min) {
	if (fire_mask == nullptr || samples_x <= 0 || samples_z <= 0 || block_size <= 0 ||
			bx < 0 || bz < 0) {
		return false;
	}
	int64_t pad = std::max<int64_t>(static_cast<int64_t>(pad_samples), 0);
	int64_t sx64 = static_cast<int64_t>(samples_x);
	int64_t sz64 = static_cast<int64_t>(samples_z);
	int64_t bs64 = static_cast<int64_t>(block_size);
	int64_t rx0 = static_cast<int64_t>(bx) * bs64;
	int64_t rz0 = static_cast<int64_t>(bz) * bs64;
	if (rx0 >= sx64 || rz0 >= sz64) {
		return false;
	}
	int64_t rx1 = std::min(rx0 + bs64, sx64);
	int64_t rz1 = std::min(rz0 + bs64, sz64);
	int32_t x0 = static_cast<int32_t>(std::max<int64_t>(rx0 - pad, 0));
	int32_t z0 = static_cast<int32_t>(std::max<int64_t>(rz0 - pad, 0));
	int32_t x1 = static_cast<int32_t>(std::min(rx1 + pad, sx64));
	int32_t z1 = static_cast<int32_t>(std::min(rz1 + pad, sz64));
	for (int32_t z = z0; z < z1; ++z) {
		const uint8_t *row = fire_mask + static_cast<size_t>(z) * static_cast<size_t>(samples_x);
		if (row_has_fire(row, x0, x1, ember_min)) {
			return true;
		}
	}
	return false;
}

void find_active_blocks(
		const uint8_t *fire_mask,
		int32_t samples_x,
		int32_t samples_z,
		const RectI &sample_rect,
		int32_t block_size,
		int32_t pad_samples,
		uint8_t ember_min,
		std::vector<BlockCoord> &out_blocks) {
	out_blocks.clear();
	if (fire_mask == nullptr || samples_x <= 0 || samples_z <= 0 || block_size <= 0 ||
			!sample_rect.has_area()) {
		return;
	}
	int64_t pad = std::max<int64_t>(static_cast<int64_t>(pad_samples), 0);
	int64_t sx64 = static_cast<int64_t>(samples_x);
	int64_t sz64 = static_cast<int64_t>(samples_z);
	int64_t bs64 = static_cast<int64_t>(block_size);
	int64_t ix0 = std::max<int64_t>(static_cast<int64_t>(sample_rect.x), 0);
	int64_t iz0 = std::max<int64_t>(static_cast<int64_t>(sample_rect.y), 0);
	int64_t ix1 = std::min(sample_rect.end_x64(), sx64);
	int64_t iz1 = std::min(sample_rect.end_y64(), sz64);
	if (ix1 <= ix0 || iz1 <= iz0) {
		return;
	}
	int32_t b_cols = static_cast<int32_t>((sx64 + bs64 - 1) / bs64);
	int32_t b_rows = static_cast<int32_t>((sz64 + bs64 - 1) / bs64);
	int32_t bx0 = static_cast<int32_t>(ix0 / bs64);
	int32_t bz0 = static_cast<int32_t>(iz0 / bs64);
	int32_t bx1 = static_cast<int32_t>((ix1 - 1) / bs64);
	int32_t bz1 = static_cast<int32_t>((iz1 - 1) / bs64);

	// Mark raw blocks that contain at least one burning sample in ONE single fast linear sweep.
	int32_t scan_x0 = static_cast<int32_t>(std::max<int64_t>(static_cast<int64_t>(bx0) * bs64 - pad, 0));
	int32_t scan_z0 = static_cast<int32_t>(std::max<int64_t>(static_cast<int64_t>(bz0) * bs64 - pad, 0));
	int32_t scan_x1 = static_cast<int32_t>(std::min(static_cast<int64_t>(bx1 + 1) * bs64 + pad, sx64));
	int32_t scan_z1 = static_cast<int32_t>(std::min(static_cast<int64_t>(bz1 + 1) * bs64 + pad, sz64));

	std::vector<uint8_t> raw_hot(static_cast<size_t>(b_cols) * static_cast<size_t>(b_rows), 0);
	bool any_hot = false;
	for (int32_t z = scan_z0; z < scan_z1; ++z) {
		const uint8_t *row = fire_mask + static_cast<size_t>(z) * static_cast<size_t>(samples_x);
		int32_t rbz = z / block_size;
		int32_t x = scan_x0;
		while (x + 8 <= scan_x1) {
			uint64_t word = 0;
			std::memcpy(&word, row + x, sizeof(uint64_t));
			if (word != 0ULL) {
				for (int32_t k = 0; k < 8; ++k) {
					if (row[x + k] >= ember_min) {
						raw_hot[static_cast<size_t>(rbz) * b_cols + ((x + k) / block_size)] = 1;
						any_hot = true;
					}
				}
			}
			x += 8;
		}
		for (; x < scan_x1; ++x) {
			if (row[x] >= ember_min) {
				raw_hot[static_cast<size_t>(rbz) * b_cols + (x / block_size)] = 1;
				any_hot = true;
			}
		}
	}
	if (!any_hot) {
		return;
	}

	// Dilate hot blocks by pad_blocks so any block whose padded window touches a hot sample is included.
	int64_t pad_blocks = (pad + bs64 - 1) / bs64;
	int32_t pad_clamped = static_cast<int32_t>(std::min<int64_t>(pad, std::max(sx64, sz64)));
	for (int32_t bz = bz0; bz <= bz1; ++bz) {
		int32_t hz0 = static_cast<int32_t>(std::max<int64_t>(static_cast<int64_t>(bz) - pad_blocks, 0));
		int32_t hz1 = static_cast<int32_t>(std::min<int64_t>(static_cast<int64_t>(bz) + pad_blocks, b_rows - 1));
		for (int32_t bx = bx0; bx <= bx1; ++bx) {
			int32_t hx0 = static_cast<int32_t>(std::max<int64_t>(static_cast<int64_t>(bx) - pad_blocks, 0));
			int32_t hx1 = static_cast<int32_t>(std::min<int64_t>(static_cast<int64_t>(bx) + pad_blocks, b_cols - 1));
			bool near_hot = false;
			for (int32_t hz = hz0; hz <= hz1 && !near_hot; ++hz) {
				for (int32_t hx = hx0; hx <= hx1; ++hx) {
					if (raw_hot[static_cast<size_t>(hz) * b_cols + hx]) {
						near_hot = true;
						break;
					}
				}
			}
			if (near_hot && block_has_fire(fire_mask, samples_x, samples_z, bx, bz, block_size, pad_clamped, ember_min)) {
				out_blocks.push_back({ bx, bz });
			}
		}
	}
}

void plan_block(const DocView &doc, int32_t bx, int32_t bz, std::vector<float> &out_plan) {
	out_plan.clear();
	if (bx < 0 || bz < 0 || doc.samples_x < 2 || doc.samples_z < 2 ||
			doc.fire_mask == nullptr || doc.heights == nullptr ||
			!std::isfinite(doc.step_x) || !std::isfinite(doc.step_z) ||
			!std::isfinite(doc.extent_x) || !std::isfinite(doc.extent_z) ||
			doc.step_x <= 1e-6 || doc.step_z <= 1e-6 ||
			doc.extent_x <= 1e-6 || doc.extent_z <= 1e-6) {
		return;
	}
	size_t sample_count = static_cast<size_t>(doc.samples_x) * static_cast<size_t>(doc.samples_z);
	if (doc.fire_mask_len != sample_count || doc.heights_len != sample_count) {
		return;
	}
	int64_t rx0 = static_cast<int64_t>(bx) * static_cast<int64_t>(BLOCK_SAMPLES);
	int64_t rz0 = static_cast<int64_t>(bz) * static_cast<int64_t>(BLOCK_SAMPLES);
	if (rx0 >= static_cast<int64_t>(doc.samples_x) || rz0 >= static_cast<int64_t>(doc.samples_z)) {
		return;
	}
	int64_t rx1 = std::min<int64_t>(rx0 + BLOCK_SAMPLES, doc.samples_x);
	int64_t rz1 = std::min<int64_t>(rz0 + BLOCK_SAMPLES, doc.samples_z);
	if (rx1 <= rx0 || rz1 <= rz0) {
		return;
	}

	// Exact empty-block early-out: if every sample in the padded footprint is < EMBER_MIN,
	// every bilinear read in LatticeWindow is strictly < EMBER_MIN, so zero flames can stand.
	int32_t pad = block_pad_samples(doc.step_x, doc.step_z);
	if (!block_has_fire(
				doc.fire_mask,
				doc.samples_x,
				doc.samples_z,
				bx,
				bz,
				BLOCK_SAMPLES,
				pad,
				static_cast<uint8_t>(EMBER_MIN))) {
		return;
	}

	double half_x = doc.extent_x * 0.5;
	double half_z = doc.extent_z * 0.5;
	double low_x = -half_x + static_cast<double>(rx0) * doc.step_x;
	double low_z = -half_z + static_cast<double>(rz0) * doc.step_z;
	double high_x = -half_x + static_cast<double>(rx1) * doc.step_x;
	double high_z = -half_z + static_cast<double>(rz1) * doc.step_z;
	if (!std::isfinite(low_x) || !std::isfinite(low_z) || !std::isfinite(high_x) || !std::isfinite(high_z) ||
			std::abs(low_x) > 1e8 || std::abs(low_z) > 1e8 || std::abs(high_x) > 1e8 || std::abs(high_z) > 1e8) {
		return;
	}

	int32_t first_x = static_cast<int32_t>(std::ceil(low_x / FLAME_SPACING_M));
	int32_t first_z = static_cast<int32_t>(std::ceil(low_z / FLAME_SPACING_M));
	int32_t end_x = static_cast<int32_t>(std::ceil(high_x / FLAME_SPACING_M));
	int32_t end_z = static_cast<int32_t>(std::ceil(high_z / FLAME_SPACING_M));
	if (end_x <= first_x || end_z <= first_z) {
		return;
	}

	LatticeWindow win;
	win.origin_x = first_x - WINDOW_MARGIN;
	win.origin_z = first_z - WINDOW_MARGIN;
	int32_t last_x = end_x + WINDOW_MARGIN;
	int32_t last_z = end_z + WINDOW_MARGIN;
	win.width = last_x - win.origin_x;
	win.rows = last_z - win.origin_z;
	size_t wsize = static_cast<size_t>(win.width) * static_cast<size_t>(win.rows);
	win.px.resize(wsize);
	win.pz.resize(wsize);
	win.heat.resize(wsize);
	win.clump.resize(wsize);

	float spread_f = static_cast<float>(2.0 * JITTER * FLAME_SPACING_M);
	float spacing_f = static_cast<float>(FLAME_SPACING_M);
	float half_xf = static_cast<float>(half_x);
	float half_zf = static_cast<float>(half_z);
	float step_xf = static_cast<float>(doc.step_x);
	float step_zf = static_cast<float>(doc.step_z);
	bool any_burning_in_block = false;
	for (int32_t iz = win.origin_z; iz < last_z; ++iz) {
		for (int32_t ix = win.origin_x; ix < last_x; ++ix) {
			int32_t idx = win.index(ix, iz);
			int64_t key = lattice_key(ix, iz);
			float jx = static_cast<float>(sample_noise(doc.map_seed, key) - 0.5);
			float jz = static_cast<float>(sample_noise(doc.map_seed + 1, key) - 0.5);
			float px = static_cast<float>(ix) * spacing_f + jx * spread_f;
			float pz = static_cast<float>(iz) * spacing_f + jz * spread_f;
			win.px[idx] = px;
			win.pz[idx] = pz;
			win.clump[idx] = static_cast<float>(clump_at(doc.map_seed, static_cast<double>(px), static_cast<double>(pz)));
			if (std::abs(px) > half_xf || std::abs(pz) > half_zf) {
				win.heat[idx] = 0.0f;
				continue;
			}
			float wqx = px / static_cast<float>(PLACE_WARP_CELL);
			float wqz = pz / static_cast<float>(PLACE_WARP_CELL);
			float wand_x = static_cast<float>(value_noise(doc.map_seed + 12, static_cast<double>(wqx), static_cast<double>(wqz)) - 0.5);
			float wand_z = static_cast<float>(value_noise(doc.map_seed + 13, static_cast<double>(wqx + 2.9f), static_cast<double>(wqz + 7.1f)) - 0.5);
			float read_x = px + wand_x * 2.0f * static_cast<float>(PLACE_WARP_AMP);
			float read_z = pz + wand_z * 2.0f * static_cast<float>(PLACE_WARP_AMP);
			double h = bilinear_mask(
					doc.fire_mask,
					doc.samples_x,
					doc.samples_z,
					static_cast<double>((read_x + half_xf) / step_xf),
					static_cast<double>((read_z + half_zf) / step_zf));
			win.heat[idx] = static_cast<float>(h);
			if (h >= static_cast<double>(EMBER_MIN) &&
					ix >= first_x && ix < end_x && iz >= first_z && iz < end_z) {
				any_burning_in_block = true;
			}
		}
	}
	if (!any_burning_in_block) {
		return;
	}

	// scores
	std::vector<float> score(wsize, -1.0f);
	for (size_t i = 0; i < wsize; ++i) {
		double h = static_cast<double>(win.heat[i]);
		if (h >= static_cast<double>(FLAME_MIN) && h < static_cast<double>(BLAZE_MIN)) {
			if (static_cast<double>(win.clump[i]) >= flame_gap(h)) {
				score[i] = static_cast<float>(static_cast<double>(win.clump[i]) + HEAT_SCORE * h / 255.0);
			}
		}
	}

	// centers
	std::vector<uint8_t> center(wsize, 0);
	const int32_t rc = CENTER_REACH;
	const int32_t rc_sq = rc * rc + 1;
	for (int32_t z = rc; z < win.rows - rc; ++z) {
		for (int32_t x = rc; x < win.width - rc; ++x) {
			int32_t i = z * win.width + x;
			if (score[i] < 0.0f) {
				continue;
			}
			bool top = true;
			for (int32_t dz = -rc; dz <= rc && top; ++dz) {
				for (int32_t dx = -rc; dx <= rc; ++dx) {
					if ((dx == 0 && dz == 0) || dx * dx + dz * dz > rc_sq) {
						continue;
					}
					int32_t j = i + dz * win.width + dx;
					if (score[j] > score[i] || (score[j] == score[i] && j < i)) {
						top = false;
						break;
					}
				}
			}
			center[i] = top ? 1 : 0;
		}
	}

	// covers
	std::vector<uint8_t> covered(wsize, 1);
	const int32_t rv = COVER_REACH;
	const int32_t rv_sq = rv * rv + 1;
	for (int32_t z = rv; z < win.rows - rv; ++z) {
		for (int32_t x = rv; x < win.width - rv; ++x) {
			int32_t i = z * win.width + x;
			bool near_c = false;
			for (int32_t dz = -rv; dz <= rv && !near_c; ++dz) {
				for (int32_t dx = -rv; dx <= rv; ++dx) {
					if (dx * dx + dz * dz <= rv_sq && center[i + dz * win.width + dx]) {
						near_c = true;
						break;
					}
				}
			}
			covered[i] = near_c ? 1 : 0;
		}
	}

	auto tops_uncovered = [&](int32_t i) -> bool {
		for (int32_t dz = -1; dz <= 1; ++dz) {
			for (int32_t dx = -1; dx <= 1; ++dx) {
				if (dx == 0 && dz == 0) {
					continue;
				}
				int32_t j = i + dz * win.width + dx;
				if (score[j] < 0.0f || covered[j]) {
					continue;
				}
				if (score[j] > score[i] || (score[j] == score[i] && j < i)) {
					return false;
				}
			}
		}
		return true;
	};

	auto burning_near = [&](int32_t i) -> int32_t {
		int32_t cnt = 0;
		const int32_t sr = SPARK_REACH;
		const int32_t sr_sq = sr * sr + 1;
		for (int32_t dz = -sr; dz <= sr; ++dz) {
			for (int32_t dx = -sr; dx <= sr; ++dx) {
				if (dx * dx + dz * dz <= sr_sq) {
					if (win.heat[i + dz * win.width + dx] >= static_cast<float>(EMBER_MIN)) {
						++cnt;
					}
				}
			}
		}
		return cnt;
	};

	auto make_own = [&](int64_t key, int32_t i, FlameEntry &entry) -> bool {
		double h = static_cast<double>(win.heat[i]);
		double pick = sample_noise(doc.map_seed + 3, key);
		double t = h / 255.0;
		double c = static_cast<double>(win.clump[i]);
		if (h < static_cast<double>(FLAME_MIN)) {
			if (pick * static_cast<double>(SPARK_EVERY) >= 1.0) {
				return false;
			}
			entry.v[0] = win.px[i];
			entry.v[1] = 0.0f;
			entry.v[2] = win.pz[i];
			entry.v[3] = static_cast<float>(t);
			entry.v[4] = 0.0f;
			entry.v[5] = static_cast<float>(SPARK_SIZE_M);
			entry.v[6] = static_cast<float>(SPARK_SIZE_M);
			entry.v[7] = KIND_SPARK;
			return true;
		}
		double sz = pick;
		double width_share = lerpf_compat(f32_d(WIDTH_SHARE_MIN), f32_d(WIDTH_SHARE_MAX), sample_noise(doc.map_seed + 4, key));
		double own = (sample_noise(doc.map_seed + 5, key) - 0.5) * 2.0 * SCALE_JITTER;
		double clump_scale = 1.0;
		if (win.big(i)) {
			clump_scale = lerpf_compat(f32_d(BIG_SCALE_MIN), f32_d(BIG_SCALE_MAX), c);
			width_share = lerpf_compat(BLAZE_WIDTH_FROM, f32_d(WIDTH_SHARE_MAX), sz);
		} else if (win.blaze(i)) {
			if (win.beside_big(i)) {
				clump_scale = lerpf_compat(f32_d(LICK_SCALE_MIN), f32_d(LICK_SCALE_MAX), sz);
			} else {
				double place = (c - BLAZE_GAP) / (1.0 - BLAZE_GAP) + own;
				clump_scale = lerpf_compat(f32_d(CLUMP_SCALE_MIN), f32_d(CLUMP_SCALE_MAX), clamp_d(place, 0.0, 1.0));
				width_share = lerpf_compat(BLAZE_WIDTH_FROM, f32_d(WIDTH_SHARE_MAX), sz);
			}
		} else {
			return false;
		}
		float h_f = static_cast<float>(base_height(t) * clump_scale);
		float w_f = static_cast<float>(static_cast<double>(h_f) * width_share);
		if (h >= static_cast<double>(BLAZE_MIN)) {
			h_f = static_cast<float>(static_cast<double>(h_f) * SIM_BLAZE_SCALE);
			w_f = static_cast<float>(static_cast<double>(h_f) * SIM_BLAZE_SHARE);
		}
		entry.v[0] = win.px[i];
		entry.v[1] = 0.0f;
		entry.v[2] = win.pz[i];
		entry.v[3] = static_cast<float>(t);
		entry.v[4] = 0.0f;
		entry.v[5] = h_f;
		entry.v[6] = w_f;
		entry.v[7] = KIND_FLAME;
		return true;
	};

	auto make_fire = [&](int64_t key, int32_t i, FlameEntry &entry) -> bool {
		float sum_x = 0.0f;
		float sum_z = 0.0f;
		double weight = 0.0;
		int32_t burning = 0;
		int32_t total = 0;
		for (int32_t dz = -rc; dz <= rc; ++dz) {
			for (int32_t dx = -rc; dx <= rc; ++dx) {
				if (dx * dx + dz * dz > rc_sq) {
					continue;
				}
				++total;
				int32_t j = i + dz * win.width + dx;
				if (score[j] < 0.0f) {
					continue;
				}
				++burning;
				float sj_f = score[j];
				sum_x += win.px[j] * sj_f;
				sum_z += win.pz[j] * sj_f;
				weight += static_cast<double>(sj_f);
			}
		}
		double cover = static_cast<double>(burning) / static_cast<double>(total);
		float own_x = win.px[i];
		float own_z = win.pz[i];
		float wf = static_cast<float>(weight);
		float at_x = weight > 0.0 ? (sum_x / wf) : own_x;
		float at_z = weight > 0.0 ? (sum_z / wf) : own_z;
		at_x = at_x + (own_x - at_x) * 0.5f;
		at_z = at_z + (own_z - at_z) * 0.5f;
		double own = sample_noise(doc.map_seed + 5, key);
		double shape = sample_noise(doc.map_seed + 4, key);
		double h = static_cast<double>(win.heat[i]);
		double gap = flame_gap(h);
		double place = clamp_d((static_cast<double>(win.clump[i]) - gap) / (1.0 - gap), 0.0, 1.0);
		double sz = 0.55 * place + 0.45 * cover;
		double height = lerpf_compat(f32_d(FIRE_HEIGHT_MIN), f32_d(FIRE_HEIGHT_MAX), sz);
		height *= lerpf_compat(f32_d(BAND_SCALE_MIN), f32_d(BAND_SCALE_MAX), flame_strength(h));
		height *= lerpf_compat(f32_d(OWN_SCALE_MIN), f32_d(OWN_SCALE_MAX), own);
		double width = height * lerpf_compat(f32_d(FIRE_WIDTH_MIN), f32_d(FIRE_WIDTH_MAX), shape);
		entry.v[0] = at_x;
		entry.v[1] = 0.0f;
		entry.v[2] = at_z;
		entry.v[3] = static_cast<float>(h / 255.0);
		entry.v[4] = 0.0f;
		entry.v[5] = static_cast<float>(height);
		entry.v[6] = static_cast<float>(width);
		entry.v[7] = KIND_FLAME;
		return true;
	};

	auto make_single = [&](int64_t key, int32_t i, FlameEntry &entry) -> bool {
		double own = sample_noise(doc.map_seed + 5, key);
		double t = static_cast<double>(win.heat[i]) / 255.0;
		double height = base_height(std::min(t, static_cast<double>(BLAZE_MIN - 1) / 255.0));
		height *= lerpf_compat(f32_d(SINGLE_SCALE_MIN), f32_d(SINGLE_SCALE_MAX), own);
		double share = lerpf_compat(f32_d(SINGLE_WIDTH_MIN), f32_d(SINGLE_WIDTH_MAX), sample_noise(doc.map_seed + 4, key));
		entry.v[0] = win.px[i];
		entry.v[1] = 0.0f;
		entry.v[2] = win.pz[i];
		entry.v[3] = static_cast<float>(t);
		entry.v[4] = 0.0f;
		entry.v[5] = static_cast<float>(height);
		entry.v[6] = static_cast<float>(height * share);
		entry.v[7] = KIND_FLAME;
		return true;
	};

	bool has_water = doc.water_dressing != nullptr && doc.water_dressing_len == sample_count * 4;
	auto stands = [&](double px, double pz) -> bool {
		double at_x = (px + half_x) / doc.step_x;
		double at_z = (pz + half_z) / doc.step_z;
		if (at_x < 0.0 || at_z < 0.0 ||
				at_x > static_cast<double>(doc.samples_x - 1) ||
				at_z > static_cast<double>(doc.samples_z - 1)) {
			return false;
		}
		if (has_water) {
			int32_t nx = clamp_i(static_cast<int32_t>(std::lround(at_x)), 0, doc.samples_x - 1);
			int32_t nz = clamp_i(static_cast<int32_t>(std::lround(at_z)), 0, doc.samples_z - 1);
			size_t wi = (static_cast<size_t>(nz) * static_cast<size_t>(doc.samples_x) + static_cast<size_t>(nx)) * 4;
			if (doc.water_dressing[wi + 3] >= static_cast<uint8_t>(WET_LINE_MIN)) {
				return false;
			}
		}
		double ny = triangle_normal_y(
				doc.heights, doc.samples_x, doc.samples_z, at_x, at_z, doc.step_x, doc.step_z);
		return ny >= STEEP_NORMAL_Y;
	};

	std::vector<FlameEntry> entries;
	for (int32_t iz = first_z; iz < end_z; ++iz) {
		for (int32_t ix = first_x; ix < end_x; ++ix) {
			int32_t i = win.index(ix, iz);
			double h = static_cast<double>(win.heat[i]);
			if (h < static_cast<double>(EMBER_MIN)) {
				continue;
			}
			int64_t key = lattice_key(ix, iz);
			FlameEntry entry;
			bool ok = false;
			if (h >= static_cast<double>(BLAZE_MIN)) {
				ok = make_own(key, i, entry);
			} else if (h < static_cast<double>(FLAME_MIN)) {
				if (burning_near(i) >= SPARK_FIRE_MIN) {
					ok = make_own(key, i, entry);
				}
			} else if (center[i]) {
				ok = make_fire(key, i, entry);
			} else if (score[i] >= 0.0f && !covered[i] && tops_uncovered(i)) {
				ok = make_single(key, i, entry);
			}
			if (!ok || !stands(static_cast<double>(entry.v[0]), static_cast<double>(entry.v[2]))) {
				continue;
			}
			double at_x = (static_cast<double>(entry.v[0]) + half_x) / doc.step_x;
			double at_z = (static_cast<double>(entry.v[2]) + half_z) / doc.step_z;
			entry.v[1] = static_cast<float>(
					triangle_height(doc.heights, doc.samples_x, doc.samples_z, at_x, at_z));
			entry.v[4] = plan_seed(doc.map_seed, ix, iz);
			entries.push_back(entry);
		}
	}

	std::stable_sort(entries.begin(), entries.end(), [](const FlameEntry &a, const FlameEntry &b) {
		return a.v[4] < b.v[4];
	});

	out_plan.reserve(entries.size() * STRIDE);
	for (const FlameEntry &e : entries) {
		for (int32_t k = 0; k < STRIDE; ++k) {
			out_plan.push_back(e.v[k]);
		}
	}
}

static void splat_kernel(
		float *raster,
		int32_t grid_w,
		double at_x,
		double at_z,
		double r,
		double amount,
		const RectI &clip) {
	if (!std::isfinite(at_x) || !std::isfinite(at_z) || !std::isfinite(r) || r <= 1e-6 ||
			!std::isfinite(amount) || !clip.has_area()) {
		return;
	}
	double lo_x = std::max(std::ceil(at_x - r), static_cast<double>(clip.x));
	double hi_x = std::min(std::floor(at_x + r), static_cast<double>(clip.end_x64() - 1));
	double lo_z = std::max(std::ceil(at_z - r), static_cast<double>(clip.y));
	double hi_z = std::min(std::floor(at_z + r), static_cast<double>(clip.end_y64() - 1));
	if (hi_x < lo_x || hi_z < lo_z) {
		return;
	}
	int32_t x0 = static_cast<int32_t>(lo_x);
	int32_t x1 = static_cast<int32_t>(hi_x);
	int32_t z0 = static_cast<int32_t>(lo_z);
	int32_t z1 = static_cast<int32_t>(hi_z);
	double inv = 1.0 / (r * r);
	for (int32_t z = z0; z <= z1; ++z) {
		double dz = static_cast<double>(z) - at_z;
		double dz2 = dz * dz;
		float *row = raster + static_cast<size_t>(z) * static_cast<size_t>(grid_w);
		for (int32_t x = x0; x <= x1; ++x) {
			double dx = static_cast<double>(x) - at_x;
			double d = 1.0 - (dx * dx + dz2) * inv;
			if (d > 0.0) {
				row[x] += static_cast<float>(amount * d * d);
			}
		}
	}
}

void splat_heat(
		float *heat,
		float *pools,
		int32_t grid_w,
		int32_t grid_h,
		double half_x,
		double half_z,
		const float *plan,
		int32_t flame_count,
		const RectI &clip) {
	if (heat == nullptr || plan == nullptr || flame_count <= 0 || grid_w <= 0 || grid_h <= 0 ||
			!clip.has_area() || !std::isfinite(half_x) || !std::isfinite(half_z)) {
		return;
	}
	int64_t cx0 = std::max<int64_t>(static_cast<int64_t>(clip.x), 0);
	int64_t cy0 = std::max<int64_t>(static_cast<int64_t>(clip.y), 0);
	int64_t cx1 = std::min<int64_t>(clip.end_x64(), static_cast<int64_t>(grid_w));
	int64_t cy1 = std::min<int64_t>(clip.end_y64(), static_cast<int64_t>(grid_h));
	if (cx1 <= cx0 || cy1 <= cy0) {
		return;
	}
	RectI c = {
		static_cast<int32_t>(cx0),
		static_cast<int32_t>(cy0),
		static_cast<int32_t>(cx1 - cx0),
		static_cast<int32_t>(cy1 - cy0)
	};
	for (int32_t k = 0; k < flame_count; ++k) {
		const float *f = plan + static_cast<size_t>(k) * STRIDE;
		if (f[7] == KIND_SPARK) {
			continue;
		}
		if (!std::isfinite(f[0]) || !std::isfinite(f[2]) || !std::isfinite(f[5]) || !std::isfinite(f[6])) {
			continue;
		}
		double at_x = (static_cast<double>(f[0]) + half_x) / HEAT_STEP_M;
		double at_z = (static_cast<double>(f[2]) + half_z) / HEAT_STEP_M;
		double width = std::max(static_cast<double>(f[6]), 0.0);
		double rh = (HEAT_REACH_BASE + HEAT_REACH_WIDTH * width) / HEAT_STEP_M;
		splat_kernel(heat, grid_w, at_x, at_z, rh, static_cast<double>(f[5]), c);
		if (pools != nullptr) {
			double rp = (POOL_REACH_BASE + POOL_REACH_WIDTH * width) / HEAT_STEP_M;
			splat_kernel(pools, grid_w, at_x, at_z, rp, 1.0, c);
		}
	}
}

void pack_heat_bytes_rect(
		const float *heat,
		const float *pools,
		int32_t grid_w,
		int32_t grid_h,
		const RectI &dirty,
		double heat_full_m,
		uint8_t *out_rg8) {
	if (heat == nullptr || out_rg8 == nullptr || grid_w <= 0 || grid_h <= 0 ||
			!dirty.has_area() || !std::isfinite(heat_full_m) || heat_full_m <= 1e-9) {
		return;
	}
	int64_t x0_64 = std::max<int64_t>(static_cast<int64_t>(dirty.x), 0);
	int64_t z0_64 = std::max<int64_t>(static_cast<int64_t>(dirty.y), 0);
	int64_t x1_64 = std::min<int64_t>(dirty.end_x64(), static_cast<int64_t>(grid_w));
	int64_t z1_64 = std::min<int64_t>(dirty.end_y64(), static_cast<int64_t>(grid_h));
	if (x1_64 <= x0_64 || z1_64 <= z0_64) {
		return;
	}
	int32_t x0 = static_cast<int32_t>(x0_64);
	int32_t z0 = static_cast<int32_t>(z0_64);
	int32_t x1 = static_cast<int32_t>(x1_64);
	int32_t z1 = static_cast<int32_t>(z1_64);
	double scale = 255.0 / heat_full_m;
	for (int32_t z = z0; z < z1; ++z) {
		size_t row = static_cast<size_t>(z) * static_cast<size_t>(grid_w);
		for (int32_t x = x0; x < x1; ++x) {
			size_t idx = row + static_cast<size_t>(x);
			double hv = std::isfinite(heat[idx]) ? clamp_d(static_cast<double>(heat[idx]) * scale, 0.0, 255.0) : 0.0;
			out_rg8[idx * 2] = clamp_u8_int(static_cast<int32_t>(std::lround(hv)));
			if (pools != nullptr) {
				double pv = std::isfinite(pools[idx]) ? clamp_d(static_cast<double>(pools[idx]) * 255.0, 0.0, 255.0) : 0.0;
				out_rg8[idx * 2 + 1] = clamp_u8_int(static_cast<int32_t>(std::lround(pv)));
			} else {
				out_rg8[idx * 2 + 1] = 0;
			}
		}
	}
}

static double sample_float_bilinear(
		const float *grid, int32_t w, int32_t h, double fx, double fz) {
	if (grid == nullptr || w < 2 || h < 2) {
		return 0.0;
	}
	fx = clamp_d(fx, 0.0, static_cast<double>(w - 1));
	fz = clamp_d(fz, 0.0, static_cast<double>(h - 1));
	int32_t x0 = std::min(static_cast<int32_t>(std::floor(fx)), w - 2);
	int32_t z0 = std::min(static_cast<int32_t>(std::floor(fz)), h - 2);
	double tx = fx - static_cast<double>(x0);
	double tz = fz - static_cast<double>(z0);
	size_t i = static_cast<size_t>(z0) * static_cast<size_t>(w) + static_cast<size_t>(x0);
	double top = lerp_d(static_cast<double>(grid[i]), static_cast<double>(grid[i + 1]), tx);
	double bot = lerp_d(static_cast<double>(grid[i + w]), static_cast<double>(grid[i + w + 1]), tx);
	return lerp_d(top, bot, tz);
}

void pack_fire_state_rect(
		const uint8_t *fire_mask,
		const uint8_t *char_mask,
		int32_t mask_w,
		int32_t mask_h,
		const float *heat,
		const float *pools,
		int32_t heat_w,
		int32_t heat_h,
		int32_t state_w,
		int32_t state_h,
		double extent_x,
		double extent_z,
		const RectI &dirty,
		double heat_full_m,
		uint8_t *out_rg8) {
	if (out_rg8 == nullptr || state_w <= 0 || state_h <= 0 || !dirty.has_area() ||
			!std::isfinite(extent_x) || !std::isfinite(extent_z) ||
			extent_x <= 1e-6 || extent_z <= 1e-6) {
		return;
	}
	int64_t x0_64 = std::max<int64_t>(static_cast<int64_t>(dirty.x), 0);
	int64_t z0_64 = std::max<int64_t>(static_cast<int64_t>(dirty.y), 0);
	int64_t x1_64 = std::min<int64_t>(dirty.end_x64(), static_cast<int64_t>(state_w));
	int64_t z1_64 = std::min<int64_t>(dirty.end_y64(), static_cast<int64_t>(state_h));
	if (x1_64 <= x0_64 || z1_64 <= z0_64) {
		return;
	}
	int32_t x0 = static_cast<int32_t>(x0_64);
	int32_t z0 = static_cast<int32_t>(z0_64);
	int32_t x1 = static_cast<int32_t>(x1_64);
	int32_t z1 = static_cast<int32_t>(z1_64);
	double inv_sw = 1.0 / static_cast<double>(state_w);
	double inv_sh = 1.0 / static_cast<double>(state_h);
	double inv_full = (std::isfinite(heat_full_m) && heat_full_m > 1e-9) ? (1.0 / heat_full_m) : 0.0;
	double step_m_x = mask_w > 1 ? extent_x / static_cast<double>(mask_w - 1) : 1.0;
	double step_m_z = mask_h > 1 ? extent_z / static_cast<double>(mask_h - 1) : 1.0;
	double ring_sx = 1.6 / std::max(step_m_x, 0.05);
	double ring_sz = 1.6 / std::max(step_m_z, 0.05);

	for (int32_t z = z0; z < z1; ++z) {
		double vz = (static_cast<double>(z) + 0.5) * inv_sh;
		double mz = vz * static_cast<double>(std::max(mask_h - 1, 0));
		double hz = vz * static_cast<double>(std::max(heat_h - 1, 0));
		size_t row = static_cast<size_t>(z) * static_cast<size_t>(state_w);
		for (int32_t x = x0; x < x1; ++x) {
			double vx = (static_cast<double>(x) + 0.5) * inv_sw;
			double mx = vx * static_cast<double>(std::max(mask_w - 1, 0));
			double hx = vx * static_cast<double>(std::max(heat_w - 1, 0));

			double mask_val = fire_mask != nullptr ? bilinear_mask(fire_mask, mask_w, mask_h, mx, mz) : 0.0;
			double mask_n = mask_val / 255.0;
			double char_ext = char_mask != nullptr ? bilinear_mask(char_mask, mask_w, mask_h, mx, mz) / 255.0 : 0.0;

			// Early out for unburnt cold texels (avoid pool/ring work on 99% of sparse maps).
			double pool_v = pools != nullptr ? clamp_d(sample_float_bilinear(pools, heat_w, heat_h, hx, hz), 0.0, 1.0) : 0.0;
			double heat_v = heat != nullptr ? clamp_d(sample_float_bilinear(heat, heat_w, heat_h, hx, hz) * inv_full, 0.0, 1.0) : 0.0;
			if (mask_n <= 0.002 && char_ext <= 0.002 && pool_v <= 0.002 && heat_v <= 0.002) {
				// Check narrow 1.6 m scorch fringe around active fire_mask.
				double near_m = 0.0;
				if (fire_mask != nullptr) {
					near_m = std::max(
							std::max(
									bilinear_mask(fire_mask, mask_w, mask_h, mx + ring_sx, mz),
									bilinear_mask(fire_mask, mask_w, mask_h, mx - ring_sx, mz)),
							std::max(
									bilinear_mask(fire_mask, mask_w, mask_h, mx, mz + ring_sz),
									bilinear_mask(fire_mask, mask_w, mask_h, mx, mz - ring_sz))) /
							255.0;
				}
				size_t o = (row + static_cast<size_t>(x)) * 2;
				if (near_m <= 0.05) {
					out_rg8[o] = 0;
					out_rg8[o + 1] = 0;
				} else {
					// Dried / scorched straw band (G in 1..64) outside the active char.
					double dry = clamp_d((near_m - 0.05) / 0.55, 0.0, 1.0);
					out_rg8[o] = 0;
					out_rg8[o + 1] = clamp_u8_int(static_cast<int32_t>(std::lround(dry * 62.0)));
				}
				continue;
			}

			// R = active fire intensity (blends foot pool warmth + bed heat + ember mask).
			double ember_t = clamp_d((mask_val - static_cast<double>(EMBER_MIN) * 0.65) /
							(255.0 - static_cast<double>(EMBER_MIN) * 0.65),
					0.0,
					1.0);
			double fire_i = clamp_d(std::max(pool_v * 0.92 + heat_v * 0.25, ember_t * 0.55), 0.0, 1.0);

			// G = char_progress:
			//   0..0.25 (0..64):    dried / scorched straw perimeter
			//   0.25..0.63 (64..160): active glowing coal crust under embers/flames
			//   0.63..0.86 (160..220): ash-flecked char (deep blaze / cooling bed)
			//   0.86..1.00 (220..255): blackened deadwood char (persistent / burnt-out)
			double derived_char = 0.0;
			if (mask_n > 0.01 || pool_v > 0.02 || heat_v > 0.02) {
				double burn_s = clamp_d(std::max(mask_n, std::max(pool_v * 0.85, heat_v * 0.75)), 0.0, 1.0);
				if (burn_s < 0.16) {
					derived_char = (burn_s / 0.16) * 0.25;
				} else {
					derived_char = 0.25 + clamp_d((burn_s - 0.16) / 0.84, 0.0, 1.0) * 0.55;
				}
			}
			double char_p = clamp_d(std::max(derived_char, char_ext), 0.0, 1.0);
			size_t o = (row + static_cast<size_t>(x)) * 2;
			out_rg8[o] = clamp_u8_int(static_cast<int32_t>(std::lround(fire_i * 255.0)));
			out_rg8[o + 1] = clamp_u8_int(static_cast<int32_t>(std::lround(char_p * 255.0)));
		}
	}
}

void compute_clusters(
		const float *flames,
		int32_t flame_count,
		double cell_m,
		ClusterResult &out_result) {
	out_result.burning.clear();
	out_result.spots.clear();
	if (flames == nullptr || flame_count <= 0 || !std::isfinite(cell_m) || cell_m <= 1e-6) {
		return;
	}

	struct CellSums {
		int32_t cx = 0;
		int32_t cz = 0;
		double f[CLUSTER_FIELDS] = {};
	};

	std::unordered_map<int64_t, CellSums> cells;
	cells.reserve(static_cast<size_t>(std::min(flame_count, 4096)));
	const double blaze_from = (static_cast<double>(BLAZE_MIN) - 0.01) / 255.0;

	for (int32_t k = 0; k < flame_count; ++k) {
		const float *fl = flames + static_cast<size_t>(k) * STRIDE;
		if (fl[7] != KIND_FLAME) {
			continue;
		}
		if (!std::isfinite(fl[0]) || !std::isfinite(fl[1]) || !std::isfinite(fl[2]) ||
				!std::isfinite(fl[3]) || !std::isfinite(fl[5])) {
			continue;
		}
		double x = static_cast<double>(fl[0]);
		double y = static_cast<double>(fl[1]);
		double z = static_cast<double>(fl[2]);
		double intensity = static_cast<double>(fl[3]);
		double height = static_cast<double>(fl[5]);
		double gx = x / cell_m;
		double gz = z / cell_m;
		if (!std::isfinite(gx) || !std::isfinite(gz) ||
				std::abs(gx) > 1e8 || std::abs(gz) > 1e8) {
			continue;
		}
		int32_t cx = static_cast<int32_t>(std::floor(gx));
		int32_t cz = static_cast<int32_t>(std::floor(gz));
		int64_t pk = cell_pack(cx, cz);
		CellSums &s = cells[pk];
		s.cx = cx;
		s.cz = cz;
		double sz = height * height;
		s.f[0] += sz;
		s.f[1] += x * sz;
		s.f[2] += y * sz;
		s.f[3] += z * sz;
		if (height > s.f[4]) {
			s.f[4] = height;
		}
		if (intensity >= blaze_from) {
			s.f[5] += sz;
			s.f[6] += x * sz;
			s.f[7] += y * sz;
			s.f[8] += z * sz;
			if (height > s.f[9]) {
				s.f[9] = height;
				s.f[10] = x;
				s.f[11] = y;
				s.f[12] = z;
			}
		}
	}

	if (cells.empty()) {
		return;
	}

	// Deterministic 3x3 score for each burning cell.
	std::unordered_map<int64_t, double> scores;
	scores.reserve(cells.size());
	for (const auto &kv : cells) {
		if (kv.second.f[0] <= 0.0) {
			continue;
		}
		double total = 0.0;
		for (int32_t dz = -1; dz <= 1; ++dz) {
			for (int32_t dx = -1; dx <= 1; ++dx) {
				auto it = cells.find(cell_pack(kv.second.cx + dx, kv.second.cz + dz));
				if (it != cells.end()) {
					total += it->second.f[0];
				}
			}
		}
		scores[kv.first] = total;
	}

	// Find local maxima (clusters) & steepest-ascent parents simultaneously.
	std::unordered_map<int64_t, int64_t> up;
	up.reserve(scores.size());

	for (const auto &kv : scores) {
		const CellSums &own_cell = cells[kv.first];
		int32_t cx = own_cell.cx;
		int32_t cz = own_cell.cz;
		double own = kv.second;
		bool is_top = true;
		int64_t best_k = kv.first;
		int32_t best_x = cx;
		int32_t best_z = cz;
		double best_s = own;

		for (int32_t dz = -1; dz <= 1; ++dz) {
			for (int32_t dx = -1; dx <= 1; ++dx) {
				if (dx == 0 && dz == 0) {
					continue;
				}
				int32_t ox = cx + dx;
				int32_t oz = cz + dz;
				int64_t ok = cell_pack(ox, oz);
				auto it = scores.find(ok);
				if (it == scores.end()) {
					continue;
				}
				double os = it->second;
				if (os > own || (os == own && cell_row_order(ox, oz, cx, cz))) {
					is_top = false;
				}
				if (os > best_s || (os == best_s && cell_row_order(ox, oz, best_x, best_z))) {
					best_s = os;
					best_x = ox;
					best_z = oz;
					best_k = ok;
				}
			}
		}
		up[kv.first] = best_k;

		if (is_top) {
			ClusterRecord rec;
			rec.cell_x = cx;
			rec.cell_z = cz;
			double sz = 0.0;
			double bl = 0.0;
			float ax = 0.0f, ay = 0.0f, az = 0.0f;
			double top = 0.0;
			double px = 0.0, py = 0.0, pz = 0.0;
			double peak_top = 0.0;
			for (int32_t dz = -1; dz <= 1; ++dz) {
				for (int32_t dx = -1; dx <= 1; ++dx) {
					auto it = cells.find(cell_pack(cx + dx, cz + dz));
					if (it == cells.end()) {
						continue;
					}
					const CellSums &cs = it->second;
					sz += cs.f[0];
					bl += cs.f[5];
					ax += static_cast<float>(cs.f[1]);
					ay += static_cast<float>(cs.f[2]);
					az += static_cast<float>(cs.f[3]);
					if (cs.f[4] > top) {
						top = cs.f[4];
					}
					if (cs.f[9] > peak_top) {
						peak_top = cs.f[9];
						px = cs.f[10];
						py = cs.f[11];
						pz = cs.f[12];
					}
				}
			}
			float denom = static_cast<float>(std::max(sz, 1e-6));
			ax /= denom;
			ay /= denom;
			az /= denom;
			if (peak_top <= 0.0) {
				px = static_cast<double>(ax);
				py = static_cast<double>(ay);
				pz = static_cast<double>(az);
				peak_top = top;
			}
			rec.size = sz;
			rec.blaze = bl;
			rec.at_x = ax;
			rec.at_y = ay;
			rec.at_z = az;
			rec.top = static_cast<float>(top);
			rec.peak_x = static_cast<float>(px);
			rec.peak_y = static_cast<float>(py);
			rec.peak_z = static_cast<float>(pz);
			rec.peak_top = static_cast<float>(peak_top);
			out_result.burning.push_back(rec);
		}
	}

	std::sort(
			out_result.burning.begin(),
			out_result.burning.end(),
			[](const ClusterRecord &a, const ClusterRecord &b) {
				if (a.size != b.size) {
					return a.size > b.size;
				}
				return cell_row_order(a.cell_x, a.cell_z, b.cell_x, b.cell_z);
			});

	// Collect steepest-ascent spots per cluster (in deterministic row order of cells).
	std::vector<int64_t> ordered_cells;
	ordered_cells.reserve(scores.size());
	for (const auto &kv : scores) {
		ordered_cells.push_back(kv.first);
	}
	std::sort(ordered_cells.begin(), ordered_cells.end(), [&](int64_t a, int64_t b) {
		const CellSums &ca = cells[a];
		const CellSums &cb = cells[b];
		return cell_row_order(ca.cx, ca.cz, cb.cx, cb.cz);
	});

	std::unordered_map<int64_t, size_t> spot_idx;
	out_result.spots.resize(out_result.burning.size());
	for (size_t i = 0; i < out_result.burning.size(); ++i) {
		out_result.spots[i].cell_x = out_result.burning[i].cell_x;
		out_result.spots[i].cell_z = out_result.burning[i].cell_z;
		spot_idx[cell_pack(out_result.burning[i].cell_x, out_result.burning[i].cell_z)] = i;
	}

	for (int64_t ck : ordered_cells) {
		int64_t top_k = up[ck];
		int32_t guard = 0;
		while (up[top_k] != top_k && guard < 1024) {
			top_k = up[top_k];
			++guard;
		}
		up[ck] = top_k;
		auto sit = spot_idx.find(top_k);
		if (sit != spot_idx.end()) {
			const CellSums &cs = cells[ck];
			double inv = 1.0 / std::max(cs.f[0], 1e-6);
			auto &xyz = out_result.spots[sit->second].xyz;
			xyz.push_back(static_cast<float>(cs.f[1] * inv));
			xyz.push_back(static_cast<float>(cs.f[2] * inv));
			xyz.push_back(static_cast<float>(cs.f[3] * inv));
		}
	}
}

SpreadResult step_spread(
		const SpreadParams &params,
		uint8_t *fire,
		uint8_t *char_progress,
		uint8_t *fuel,
		const uint8_t *wet_mask,
		std::vector<uint8_t> &scratch) {
	SpreadResult res;
	const int32_t w = params.width;
	const int32_t h = params.height;
	if (w <= 0 || h <= 0 || fire == nullptr || char_progress == nullptr || fuel == nullptr) {
		return res;
	}
	const size_t n = static_cast<size_t>(w) * static_cast<size_t>(h);
	if (scratch.size() < n) {
		scratch.resize(n);
	}
	std::memcpy(scratch.data(), fire, n);

	const float dt = clamp_f(params.dt, 0.01f, 1.0f);
	const float rain = clamp_f(params.rain_intensity, 0.0f, 1.0f);
	const float wind_len = std::sqrt(params.wind_x * params.wind_x + params.wind_z * params.wind_z);
	const float wind_dx = wind_len > 1e-4f ? (params.wind_x / wind_len) : 0.0f;
	const float wind_dz = wind_len > 1e-4f ? (params.wind_z / wind_len) : 0.0f;
	const float wind_str = clamp_f(wind_len, 0.0f, 2.0f);

	static constexpr int32_t DX[8] = { -1, 0, 1, -1, 1, -1, 0, 1 };
	static constexpr int32_t DZ[8] = { -1, -1, -1, 0, 0, 1, 1, 1 };
	static constexpr float INV_D[8] = {
		0.70710678f, 1.0f, 0.70710678f, 1.0f, 1.0f, 0.70710678f, 1.0f, 0.70710678f
	};

	int32_t min_x = w;
	int32_t min_z = h;
	int32_t max_x = -1;
	int32_t max_z = -1;
	int32_t active = 0;

	const float rain_spread_mul = 1.0f - 0.85f * rain;
	const float rain_douse = rain * 58.0f * dt;

	for (int32_t z = 0; z < h; ++z) {
		size_t row = static_cast<size_t>(z) * static_cast<size_t>(w);
		for (int32_t x = 0; x < w; ++x) {
			size_t idx = row + static_cast<size_t>(x);
			uint8_t old_fire = scratch[idx];
			uint8_t old_char = char_progress[idx];
			uint8_t old_fuel = fuel[idx];
			bool is_wet = wet_mask != nullptr && wet_mask[idx] >= static_cast<uint8_t>(WET_LINE_MIN);

			if (is_wet) {
				if (old_fire != 0) {
					fire[idx] = 0;
					min_x = std::min(min_x, x);
					min_z = std::min(min_z, z);
					max_x = std::max(max_x, x);
					max_z = std::max(max_z, z);
				}
				continue;
			}

			int32_t new_fire = static_cast<int32_t>(old_fire);
			int32_t new_char = static_cast<int32_t>(old_char);
			int32_t new_fuel = static_cast<int32_t>(old_fuel);

			if (old_fire >= static_cast<uint8_t>(EMBER_MIN)) {
				// Active cell: consume fuel, build char through dried -> coal -> ash -> blackened.
				int32_t burn_rate = std::max(1, static_cast<int32_t>(std::lround(
						(static_cast<float>(old_fire) / 255.0f) * 14.0f * dt)));
				new_fuel = std::max(0, new_fuel - burn_rate);
				int32_t char_step = std::max(1, static_cast<int32_t>(std::lround(
						(static_cast<float>(old_fire) / 255.0f) * 26.0f * dt)));
				new_char = std::min(255, new_char + char_step);

				if (new_fuel > 48 && rain < 0.35f) {
					// Rich fuel intensifies flames toward blaze peak.
					int32_t grow = static_cast<int32_t>(std::lround(
							(18.0f + 10.0f * wind_str) * (1.0f - rain) * dt));
					new_fire = std::min(255, new_fire + grow);
				} else if (new_fuel <= 48) {
					// Exhausted fuel decays smoothly Blaze -> Flames -> Embers -> 0.
					int32_t decay = std::max(2, static_cast<int32_t>(std::lround(36.0f * dt)));
					new_fire = std::max(0, new_fire - decay);
				}
				if (rain > 0.01f) {
					new_fire = std::max(0, new_fire - static_cast<int32_t>(std::lround(rain_douse)));
				}
				if (new_fire < EMBER_MIN) {
					new_fire = 0;
					new_char = std::max(new_char, 210);
				}
			} else if (old_fuel > 0 && rain_spread_mul > 0.05f) {
				// Unlit combustible cell: check burning neighbors with wind bias.
				float heat_in = 0.0f;
				for (int32_t k = 0; k < 8; ++k) {
					int32_t nx = x + DX[k];
					int32_t nz = z + DZ[k];
					if (nx < 0 || nx >= w || nz < 0 || nz >= h) {
						continue;
					}
					uint8_t nf = scratch[static_cast<size_t>(nz) * static_cast<size_t>(w) + static_cast<size_t>(nx)];
					if (nf < static_cast<uint8_t>(FLAME_MIN)) {
						continue;
					}
					// Vector from burning neighbor (nx, nz) to this cell (x, z) is (-DX[k], -DZ[k]).
					float to_x = static_cast<float>(-DX[k]) * INV_D[k];
					float to_z = static_cast<float>(-DZ[k]) * INV_D[k];
					float align = to_x * wind_dx + to_z * wind_dz;
					float bias = align >= 0.0f
							? (1.0f + 1.4f * align * wind_str)
							: std::max(0.35f, 1.0f + 0.55f * align * wind_str);
					float strength = static_cast<float>(nf) / 255.0f;
					heat_in += strength * INV_D[k] * bias;
				}
				if (heat_in > 0.25f) {
					// Pre-dry ahead of approaching fire front without regressing already-charred cells.
					int32_t dry_target = std::min(64, static_cast<int32_t>(std::lround(heat_in * 24.0f)));
					new_char = std::max(new_char, dry_target);
					float prob = clamp_f(heat_in * 0.22f * rain_spread_mul * (static_cast<float>(old_fuel) / 255.0f) * (dt / 0.25f), 0.0f, 0.95f);
					int64_t tick_seed = static_cast<int64_t>(
							static_cast<uint64_t>(params.map_seed) ^
							(static_cast<uint64_t>(params.tick_index) * 2654435761ULL));
					double roll = sample_noise(tick_seed, lattice_key(x, z));
					if (roll < static_cast<double>(prob)) {
						new_fire = FLAME_MIN + static_cast<int32_t>(roll * 31.0);
						new_char = std::max(new_char, 68);
					}
				}
			} else if (old_fire > 0) {
				new_fire = 0;
			}

			uint8_t uf = clamp_u8_int(new_fire);
			uint8_t uc = clamp_u8_int(new_char);
			uint8_t ufuel = clamp_u8_int(new_fuel);
			if (uf >= static_cast<uint8_t>(EMBER_MIN)) {
				++active;
			}
			if (uf != old_fire || uc != old_char || ufuel != old_fuel) {
				fire[idx] = uf;
				char_progress[idx] = uc;
				fuel[idx] = ufuel;
				min_x = std::min(min_x, x);
				min_z = std::min(min_z, z);
				max_x = std::max(max_x, x);
				max_z = std::max(max_z, z);
			}
		}
	}

	res.active_cells = active;
	if (max_x >= min_x && max_z >= min_z) {
		res.changed_rect = { min_x, min_z, max_x - min_x + 1, max_z - min_z + 1 };
	}
	return res;
}

} // namespace ttfire
