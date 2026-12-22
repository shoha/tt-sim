#include "water_flow_core.h"

#include <algorithm>
#include <cmath>
#include <limits>

namespace ttwater {

namespace {

constexpr double EDT_INF = 1.0e20;
constexpr float PI_F = 3.14159265358979323846f;

inline float clampf_val(float v, float lo, float hi) {
	return v < lo ? lo : (v > hi ? hi : v);
}

inline int32_t clampi_val(int32_t v, int32_t lo, int32_t hi) {
	return v < lo ? lo : (v > hi ? hi : v);
}

// Safely converts floating-point grid index range [fmin, fmax] to clamped inclusive integer bounds
// [out_lo, out_hi] within [0, max_exclusive - 1]. Returns false when non-finite or completely off
// the grid, eliminating UBSan float-cast-overflow on extreme OOB obstacles or river coordinates.
inline bool clamp_grid_range(
		float fmin, float fmax, int32_t max_exclusive, int32_t &out_lo, int32_t &out_hi) {
	if (!std::isfinite(fmin) || !std::isfinite(fmax) || max_exclusive <= 0) {
		return false;
	}
	const float hi_limit = static_cast<float>(max_exclusive - 1);
	if (fmax < 0.0f || fmin > hi_limit) {
		return false;
	}
	const float lo_c = clampf_val(std::floor(fmin), 0.0f, hi_limit);
	const float hi_c = clampf_val(std::ceil(fmax), 0.0f, hi_limit);
	out_lo = static_cast<int32_t>(lo_c);
	out_hi = static_cast<int32_t>(hi_c);
	return out_lo <= out_hi;
}

// Half-open [out_lo, out_hi) version clamped to [min_bound, max_bound] for river segment AABBs.
inline bool clamp_grid_half_open(
		float fmin, float fmax, int32_t min_bound, int32_t max_bound, int32_t &out_lo, int32_t &out_hi) {
	if (!std::isfinite(fmin) || !std::isfinite(fmax) || min_bound >= max_bound) {
		return false;
	}
	const float lo_limit = static_cast<float>(min_bound);
	const float hi_limit = static_cast<float>(max_bound);
	if (fmax + 1.0f <= lo_limit || fmin >= hi_limit) {
		return false;
	}
	out_lo = static_cast<int32_t>(clampf_val(std::floor(fmin), lo_limit, hi_limit));
	out_hi = static_cast<int32_t>(clampf_val(std::ceil(fmax) + 1.0f, lo_limit, hi_limit));
	return out_lo < out_hi;
}

inline float smoothstep_val(float edge0, float edge1, float x) {
	if (edge1 <= edge0) {
		return x >= edge1 ? 1.0f : 0.0f;
	}
	const float t = clampf_val((x - edge0) / (edge1 - edge0), 0.0f, 1.0f);
	return t * t * (3.0f - 2.0f * t);
}

inline uint8_t pack_u8(float normalized) {
	const float clamped = clampf_val(normalized, 0.0f, 1.0f);
	const int32_t rounded = static_cast<int32_t>(clamped * 255.0f + 0.5f);
	return static_cast<uint8_t>(clampi_val(rounded, 0, 255));
}

inline float obstacle_effective_radius(const FlowObstacle &obs) {
	if (obs.kind == ObstacleKind::Circle) {
		return std::max(obs.rx, 0.1f);
	}
	return std::max(0.5f * (obs.rx + obs.rz), 0.1f);
}

inline float obstacle_circumradius(const FlowObstacle &obs) {
	if (obs.kind == ObstacleKind::Circle) {
		return std::max(obs.rx, 0.1f);
	}
	return std::sqrt(obs.rx * obs.rx + obs.rz * obs.rz);
}

// 1D Felzenszwalb-Huttenlocher exact squared distance transform along `n` samples spaced by `step`.
// Writes min_q (src[q] + ((i - q) * step)^2) into dst[0..n-1].
void edt_1d(
		const double *src,
		double *dst,
		int32_t n,
		double step,
		std::vector<int32_t> &v,
		std::vector<double> &z) {
	if (n <= 0) {
		return;
	}
	const double step2 = step * step;
	v.resize(static_cast<size_t>(n));
	z.resize(static_cast<size_t>(n) + 1);

	int32_t k = 0;
	v[0] = 0;
	z[0] = -EDT_INF;
	z[1] = EDT_INF;

	for (int32_t q = 1; q < n; ++q) {
		const double fq = src[q];
		if (fq >= EDT_INF * 0.5) {
			continue;
		}
		if (k == 0 && src[v[0]] >= EDT_INF * 0.5) {
			v[0] = q;
			z[0] = -EDT_INF;
			z[1] = EDT_INF;
			continue;
		}
		double s = 0.0;
		while (true) {
			const int32_t vk = v[static_cast<size_t>(k)];
			const double fvk = src[vk];
			const double qd = static_cast<double>(q);
			const double vkd = static_cast<double>(vk);
			const double num = (fq + qd * qd * step2) - (fvk + vkd * vkd * step2);
			const double den = 2.0 * step2 * (qd - vkd);
			s = num / den;
			if (s <= z[static_cast<size_t>(k)]) {
				--k;
				if (k < 0) {
					k = 0;
					v[0] = q;
					z[0] = -EDT_INF;
					z[1] = EDT_INF;
					break;
				}
			} else {
				++k;
				v[static_cast<size_t>(k)] = q;
				z[static_cast<size_t>(k)] = s;
				z[static_cast<size_t>(k) + 1] = EDT_INF;
				break;
			}
		}
	}

	if (src[v[0]] >= EDT_INF * 0.5) {
		for (int32_t i = 0; i < n; ++i) {
			dst[i] = EDT_INF;
		}
		return;
	}

	k = 0;
	for (int32_t i = 0; i < n; ++i) {
		const double id = static_cast<double>(i);
		while (z[static_cast<size_t>(k) + 1] < id) {
			++k;
		}
		const int32_t vk = v[static_cast<size_t>(k)];
		const double diff = (id - static_cast<double>(vk)) * step;
		dst[i] = diff * diff + src[vk];
	}
}

// Separable box mean with replicated borders over active rows [row_z0, row_z1] (inclusive),
// matching WaterFlowBaker._box_mean(). Rows outside [row_z0, row_z1] are guaranteed zero and
// skipped. Uses direct 3-tap vectorizable passes when rx == 1 / rz == 1 and branchless interior
// running sums for larger radii.
void box_mean_in_place(
		std::vector<float> &values,
		std::vector<float> &scratch,
		std::vector<double> &col_sum,
		int32_t nx,
		int32_t nz,
		int32_t rx,
		int32_t rz,
		int32_t active_z0,
		int32_t active_z1) {
	if (nx <= 0 || nz <= 0) {
		return;
	}
	const size_t count = static_cast<size_t>(nx) * static_cast<size_t>(nz);
	if (values.size() < count) {
		return;
	}
	const int32_t z0 = clampi_val(active_z0 - rz, 0, nz - 1);
	const int32_t z1 = clampi_val(active_z1 + rz, 0, nz - 1);
	if (z0 > z1) {
		return;
	}
	scratch.resize(count);

	const float *src_x = values.data();
	float *dst_x = scratch.data();
	// Expand horizontal pass range by rz above and below so vertical pass sees valid boundary rows.
	const int32_t hz0 = clampi_val(z0 - rz, 0, nz - 1);
	const int32_t hz1 = clampi_val(z1 + rz, 0, nz - 1);
	if (rx == 1 && nx >= 3) {
		const float inv3 = 1.0f / 3.0f;
		for (int32_t j = hz0; j <= hz1; ++j) {
			const float *s = src_x + static_cast<size_t>(j) * static_cast<size_t>(nx);
			float *d = dst_x + static_cast<size_t>(j) * static_cast<size_t>(nx);
			d[0] = (s[0] + s[0] + s[1]) * inv3;
			for (int32_t i = 1; i < nx - 1; ++i) {
				d[i] = (s[i - 1] + s[i] + s[i + 1]) * inv3;
			}
			d[nx - 1] = (s[nx - 2] + s[nx - 1] + s[nx - 1]) * inv3;
		}
	} else if (rx > 0) {
		const double inv_w = 1.0 / static_cast<double>(2 * rx + 1);
		for (int32_t j = hz0; j <= hz1; ++j) {
			const float *s = src_x + static_cast<size_t>(j) * static_cast<size_t>(nx);
			float *d = dst_x + static_cast<size_t>(j) * static_cast<size_t>(nx);
			double sum = 0.0;
			for (int32_t k = -rx; k <= rx; ++k) {
				sum += static_cast<double>(s[clampi_val(k, 0, nx - 1)]);
			}
			const int32_t mid_lo = std::min(rx, nx);
			const int32_t mid_hi = std::max(mid_lo, nx - rx - 1);
			for (int32_t i = 0; i < mid_lo; ++i) {
				d[i] = static_cast<float>(sum * inv_w);
				sum += static_cast<double>(s[std::min(i + rx + 1, nx - 1)]) - static_cast<double>(s[0]);
			}
			for (int32_t i = mid_lo; i < mid_hi; ++i) {
				d[i] = static_cast<float>(sum * inv_w);
				sum += static_cast<double>(s[i + rx + 1]) - static_cast<double>(s[i - rx]);
			}
			for (int32_t i = mid_hi; i < nx; ++i) {
				d[i] = static_cast<float>(sum * inv_w);
				sum += static_cast<double>(s[nx - 1]) - static_cast<double>(s[std::max(i - rx, 0)]);
			}
		}
	} else {
		for (int32_t j = hz0; j <= hz1; ++j) {
			const size_t off = static_cast<size_t>(j) * static_cast<size_t>(nx);
			std::copy(src_x + off, src_x + off + static_cast<size_t>(nx), dst_x + off);
		}
	}

	if (rz <= 0) {
		for (int32_t j = z0; j <= z1; ++j) {
			const size_t off = static_cast<size_t>(j) * static_cast<size_t>(nx);
			std::copy(dst_x + off, dst_x + off + static_cast<size_t>(nx), values.data() + off);
		}
		return;
	}

	float *dst_y = values.data();
	if (rz == 1 && nz >= 3) {
		const float inv3 = 1.0f / 3.0f;
		for (int32_t j = z0; j <= z1; ++j) {
			const float *r0 = dst_x + static_cast<size_t>(std::max(j - 1, 0)) * static_cast<size_t>(nx);
			const float *r1 = dst_x + static_cast<size_t>(j) * static_cast<size_t>(nx);
			const float *r2 = dst_x + static_cast<size_t>(std::min(j + 1, nz - 1)) * static_cast<size_t>(nx);
			float *out_row = dst_y + static_cast<size_t>(j) * static_cast<size_t>(nx);
			for (int32_t i = 0; i < nx; ++i) {
				out_row[i] = (r0[i] + r1[i] + r2[i]) * inv3;
			}
		}
		return;
	}

	const double inv_h = 1.0 / static_cast<double>(2 * rz + 1);
	col_sum.assign(static_cast<size_t>(nx), 0.0);
	for (int32_t d = -rz; d <= rz; ++d) {
		const float *row_ptr = dst_x + static_cast<size_t>(clampi_val(z0 + d, 0, nz - 1)) * static_cast<size_t>(nx);
		for (int32_t i = 0; i < nx; ++i) {
			col_sum[static_cast<size_t>(i)] += static_cast<double>(row_ptr[i]);
		}
	}
	for (int32_t j = z0; j <= z1; ++j) {
		float *out_row = dst_y + static_cast<size_t>(j) * static_cast<size_t>(nx);
		const float *add_row = dst_x + static_cast<size_t>(std::min(j + rz + 1, nz - 1)) * static_cast<size_t>(nx);
		const float *sub_row = dst_x + static_cast<size_t>(std::max(j - rz, 0)) * static_cast<size_t>(nx);
		for (int32_t i = 0; i < nx; ++i) {
			const double s = col_sum[static_cast<size_t>(i)];
			out_row[i] = static_cast<float>(s * inv_h);
			col_sum[static_cast<size_t>(i)] = s + static_cast<double>(add_row[i]) - static_cast<double>(sub_row[i]);
		}
	}
}

inline float bilinear_ground(
		const float *heights,
		int32_t doc_nx,
		int32_t doc_nz,
		float doc_origin_x,
		float doc_origin_z,
		float doc_step_x,
		float doc_step_z,
		float x,
		float z) {
	const float last_x = static_cast<float>(doc_nx - 1);
	const float last_z = static_cast<float>(doc_nz - 1);
	const float sx = clampf_val((x - doc_origin_x) / doc_step_x, 0.0f, last_x);
	const float sz = clampf_val((z - doc_origin_z) / doc_step_z, 0.0f, last_z);
	const int32_t x0 = std::min(static_cast<int32_t>(sx), doc_nx - 2);
	const int32_t z0 = std::min(static_cast<int32_t>(sz), doc_nz - 2);
	const float fx = sx - static_cast<float>(x0);
	const float fz = sz - static_cast<float>(z0);
	const float h00 = heights[z0 * doc_nx + x0];
	const float h10 = heights[z0 * doc_nx + x0 + 1];
	const float h01 = heights[(z0 + 1) * doc_nx + x0];
	const float h11 = heights[(z0 + 1) * doc_nx + x0 + 1];
	const float top = h00 + (h10 - h00) * fx;
	const float bot = h01 + (h11 - h01) * fx;
	return top + (bot - top) * fz;
}

inline void sample_velocity_bilinear(
		const float *vx,
		const float *vz,
		const float *fade,
		int32_t nx,
		int32_t nz,
		float origin_x,
		float origin_z,
		float inv_step_x,
		float inv_step_z,
		float x,
		float z,
		float &out_vx,
		float &out_vz,
		float &out_fade) {
	const float gx = clampf_val((x - origin_x) * inv_step_x, 0.0f, static_cast<float>(nx - 1));
	const float gz = clampf_val((z - origin_z) * inv_step_z, 0.0f, static_cast<float>(nz - 1));
	const int32_t x0 = std::min(static_cast<int32_t>(gx), std::max(nx - 2, 0));
	const int32_t z0 = std::min(static_cast<int32_t>(gz), std::max(nz - 2, 0));
	const int32_t x1 = std::min(x0 + 1, nx - 1);
	const int32_t z1 = std::min(z0 + 1, nz - 1);
	const float fx = gx - static_cast<float>(x0);
	const float fz = gz - static_cast<float>(z0);
	const float w00 = (1.0f - fx) * (1.0f - fz);
	const float w10 = fx * (1.0f - fz);
	const float w01 = (1.0f - fx) * fz;
	const float w11 = fx * fz;
	const int32_t k00 = z0 * nx + x0;
	const int32_t k10 = z0 * nx + x1;
	const int32_t k01 = z1 * nx + x0;
	const int32_t k11 = z1 * nx + x1;
	out_vx = vx[k00] * w00 + vx[k10] * w10 + vx[k01] * w01 + vx[k11] * w11;
	out_vz = vz[k00] * w00 + vz[k10] * w10 + vz[k01] * w01 + vz[k11] * w11;
	if (fade != nullptr) {
		out_fade = fade[k00] * w00 + fade[k10] * w10 + fade[k01] * w01 + fade[k11] * w11;
	} else {
		out_fade = 1.0f;
	}
}

inline void obstacle_normal(const FlowObstacle &obs, float x, float z, float &nx_out, float &nz_out) {
	if (obs.kind == ObstacleKind::Circle) {
		const float dx = x - obs.cx;
		const float dz = z - obs.cz;
		const float len = std::sqrt(dx * dx + dz * dz);
		if (len > 1.0e-5f) {
			nx_out = dx / len;
			nz_out = dz / len;
		} else {
			nx_out = 1.0f;
			nz_out = 0.0f;
		}
		return;
	}
	constexpr float eps = 0.02f;
	const float gx = signed_dist_obstacle(obs, x + eps, z) - signed_dist_obstacle(obs, x - eps, z);
	const float gz = signed_dist_obstacle(obs, x, z + eps) - signed_dist_obstacle(obs, x, z - eps);
	const float len = std::sqrt(gx * gx + gz * gz);
	if (len > 1.0e-5f) {
		nx_out = gx / len;
		nz_out = gz / len;
	} else {
		nx_out = obs.cos_yaw;
		nz_out = obs.sin_yaw;
	}
}

void encode_pixels(
		const std::vector<float> &vx,
		const std::vector<float> &vz,
		const std::vector<float> &fade,
		const std::vector<float> &bow,
		const std::vector<float> &wake,
		int32_t nx,
		int32_t nz,
		int32_t edge_inset,
		bool rgba8,
		std::vector<uint8_t> &pixels) {
	const size_t count = static_cast<size_t>(nx) * static_cast<size_t>(nz);
	const size_t stride = rgba8 ? 4u : 2u;
	pixels.assign(count * stride, 0);
	const int32_t max_inset = (std::min(nx, nz) - 1) >> 1;
	const int32_t inset = clampi_val(edge_inset, 0, std::max(max_inset, 0));
	const bool has_bow = bow.size() >= count;
	const bool has_wake = wake.size() >= count;

	for (int32_t j = 0; j < nz; ++j) {
		const int32_t sj = clampi_val(j, inset, nz - 1 - inset);
		for (int32_t i = 0; i < nx; ++i) {
			const int32_t si = clampi_val(i, inset, nx - 1 - inset);
			const size_t dst_idx = (static_cast<size_t>(j) * static_cast<size_t>(nx) + static_cast<size_t>(i)) * stride;
			const size_t src = static_cast<size_t>(sj) * static_cast<size_t>(nx) + static_cast<size_t>(si);
			const float fd = fade[src];
			if (fd <= 0.0f) {
				pixels[dst_idx] = FLOW_STILL_BYTE;
				pixels[dst_idx + 1] = FLOW_STILL_BYTE;
				if (rgba8) {
					pixels[dst_idx + 2] = 0;
					pixels[dst_idx + 3] = 0;
				}
				continue;
			}
			float fx = vx[src];
			float fy = -vz[src];
			const float len = std::sqrt(fx * fx + fy * fy);
			if (len > 1.0f) {
				fx /= len;
				fy /= len;
			}
			fx *= fd;
			fy *= fd;
			pixels[dst_idx] = pack_u8(fx * 0.5f + 0.5f);
			pixels[dst_idx + 1] = pack_u8(fy * 0.5f + 0.5f);
			if (rgba8) {
				pixels[dst_idx + 2] = has_bow ? pack_u8(bow[src]) : 0;
				pixels[dst_idx + 3] = has_wake ? pack_u8(wake[src]) : 0;
			}
		}
	}
}

} // namespace

float signed_dist_obstacle(const FlowObstacle &obs, float x, float z) {
	const float dx = x - obs.cx;
	const float dz = z - obs.cz;
	if (obs.kind == ObstacleKind::Circle) {
		return std::sqrt(dx * dx + dz * dz) - obs.rx;
	}
	// Exact signed distance to oriented 2D box (OBB).
	const float lx = std::fabs(dx * obs.cos_yaw + dz * obs.sin_yaw) - obs.rx;
	const float lz = std::fabs(-dx * obs.sin_yaw + dz * obs.cos_yaw) - obs.rz;
	const float ox = lx > 0.0f ? lx : 0.0f;
	const float oz = lz > 0.0f ? lz : 0.0f;
	const float outside = std::sqrt(ox * ox + oz * oz);
	const float inside = std::min(std::max(lx, lz), 0.0f);
	return outside + inside;
}

std::vector<float> exact_edt_2d(
		const uint8_t *feature,
		int32_t nx,
		int32_t nz,
		float step_x,
		float step_z,
		float max_dist) {
	std::vector<float> out;
	if (nx <= 0 || nz <= 0 || feature == nullptr) {
		return out;
	}
	const size_t count = static_cast<size_t>(nx) * static_cast<size_t>(nz);
	out.assign(count, max_dist);

	std::vector<double> tmp(count, EDT_INF);
	std::vector<double> row_in(static_cast<size_t>(nx), EDT_INF);
	std::vector<double> row_out(static_cast<size_t>(nx), EDT_INF);
	std::vector<int32_t> v;
	std::vector<double> z;

	// Pass 1: exact 1D squared EDT along each row (X).
	for (int32_t j = 0; j < nz; ++j) {
		const size_t row_off = static_cast<size_t>(j) * static_cast<size_t>(nx);
		for (int32_t i = 0; i < nx; ++i) {
			row_in[static_cast<size_t>(i)] = feature[row_off + static_cast<size_t>(i)] ? 0.0 : EDT_INF;
		}
		edt_1d(row_in.data(), row_out.data(), nx, static_cast<double>(step_x), v, z);
		for (int32_t i = 0; i < nx; ++i) {
			tmp[row_off + static_cast<size_t>(i)] = row_out[static_cast<size_t>(i)];
		}
	}

	// Pass 2: exact 1D squared EDT along each column (Z).
	std::vector<double> col_in(static_cast<size_t>(nz), EDT_INF);
	std::vector<double> col_out(static_cast<size_t>(nz), EDT_INF);
	for (int32_t i = 0; i < nx; ++i) {
		for (int32_t j = 0; j < nz; ++j) {
			col_in[static_cast<size_t>(j)] = tmp[static_cast<size_t>(j) * static_cast<size_t>(nx) + static_cast<size_t>(i)];
		}
		edt_1d(col_in.data(), col_out.data(), nz, static_cast<double>(step_z), v, z);
		for (int32_t j = 0; j < nz; ++j) {
			const double d2 = col_out[static_cast<size_t>(j)];
			const float d = d2 >= EDT_INF * 0.5 ? max_dist : std::min(static_cast<float>(std::sqrt(d2)), max_dist);
			out[static_cast<size_t>(j) * static_cast<size_t>(nx) + static_cast<size_t>(i)] = d;
		}
	}
	return out;
}

std::vector<float> compute_bank_obstacle_sdf(
		const uint8_t *wet_mask,
		int32_t nx,
		int32_t nz,
		float origin_x,
		float origin_z,
		float step_x,
		float step_z,
		const FlowObstacle *obstacles,
		int32_t obstacle_count) {
	const size_t count = static_cast<size_t>(nx) * static_cast<size_t>(nz);
	if (nx <= 0 || nz <= 0) {
		return {};
	}
	std::vector<uint8_t> dry_mask(count, 0);
	if (wet_mask != nullptr) {
		for (size_t k = 0; k < count; ++k) {
			dry_mask[k] = wet_mask[k] == 0 ? 1 : 0;
		}
	}
	std::vector<float> sdf = exact_edt_2d(dry_mask.data(), nx, nz, step_x, step_z, 1.0e4f);
	if (wet_mask != nullptr) {
		for (size_t k = 0; k < count; ++k) {
			if (wet_mask[k] == 0) {
				sdf[k] = -sdf[k];
			}
		}
	}
	if (obstacles == nullptr || obstacle_count <= 0) {
		return sdf;
	}
	const float inv_sx = step_x > 1.0e-6f ? 1.0f / step_x : 0.0f;
	const float inv_sz = step_z > 1.0e-6f ? 1.0f / step_z : 0.0f;
	for (int32_t m = 0; m < obstacle_count; ++m) {
		const FlowObstacle &obs = obstacles[m];
		if (!std::isfinite(obs.cx) || !std::isfinite(obs.cz) || !std::isfinite(obs.rx) || !std::isfinite(obs.rz)) {
			continue;
		}
		const float r_max = obstacle_circumradius(obs);
		const float reach = r_max + std::max(r_max * 2.0f, 3.0f);
		int32_t x0 = 0;
		int32_t x1 = -1;
		int32_t z0 = 0;
		int32_t z1 = -1;
		if (!clamp_grid_range((obs.cx - reach - origin_x) * inv_sx, (obs.cx + reach - origin_x) * inv_sx, nx, x0, x1)
				|| !clamp_grid_range((obs.cz - reach - origin_z) * inv_sz, (obs.cz + reach - origin_z) * inv_sz, nz, z0, z1)) {
			continue;
		}
		for (int32_t j = z0; j <= z1; ++j) {
			const float wz = origin_z + static_cast<float>(j) * step_z;
			const size_t row = static_cast<size_t>(j) * static_cast<size_t>(nx);
			for (int32_t i = x0; i <= x1; ++i) {
				const float wx = origin_x + static_cast<float>(i) * step_x;
				const float sd = signed_dist_obstacle(obs, wx, wz);
				if (sd < sdf[row + static_cast<size_t>(i)]) {
					sdf[row + static_cast<size_t>(i)] = sd;
				}
			}
		}
	}
	return sdf;
}

void apply_bridson_obstacle_wrap(
		float *vx,
		float *vz,
		const float *fade,
		int32_t nx,
		int32_t nz,
		float origin_x,
		float origin_z,
		float step_x,
		float step_z,
		const FlowObstacle *obstacles,
		int32_t obstacle_count,
		std::vector<float> &bow_out,
		std::vector<float> &wake_out) {
	const size_t count = static_cast<size_t>(nx) * static_cast<size_t>(nz);
	bow_out.assign(count, 0.0f);
	wake_out.assign(count, 0.0f);
	if (vx == nullptr || vz == nullptr || nx < 3 || nz < 3 || obstacles == nullptr || obstacle_count <= 0) {
		return;
	}

	const float inv_sx = 1.0f / std::max(step_x, 1.0e-6f);
	const float inv_sz = 1.0f / std::max(step_z, 1.0e-6f);

	// Track tight union dirty bounds over all active obstacle perturbation regions so taking the
	// 2D curl touches only cells affected by obstacles.
	int32_t dirty_x0 = nx;
	int32_t dirty_x1 = -1;
	int32_t dirty_z0 = nz;
	int32_t dirty_z1 = -1;

	// Scalar stream-function perturbation fields:
	//   phi_wrap_num / phi_wrap_wt combine overlapping obstacle boundary constraints smoothly;
	//   phi_wake accumulates the divergence-free lee-eddy dipole behind each obstacle.
	std::vector<float> phi_wrap_num;
	std::vector<float> phi_wrap_wt;
	std::vector<float> phi_wake;

	constexpr float RING_COS[8] = {1.0f, 0.70710678f, 0.0f, -0.70710678f, -1.0f, -0.70710678f, 0.0f, 0.70710678f};
	constexpr float RING_SIN[8] = {0.0f, 0.70710678f, 1.0f, 0.70710678f, 0.0f, -0.70710678f, -1.0f, -0.70710678f};

	for (int32_t m = 0; m < obstacle_count; ++m) {
		const FlowObstacle &obs = obstacles[m];
		if (!std::isfinite(obs.cx) || !std::isfinite(obs.cz) || !std::isfinite(obs.rx) || !std::isfinite(obs.rz)
				|| !std::isfinite(obs.cos_yaw) || !std::isfinite(obs.sin_yaw) || obs.rx <= 0.0f || obs.rz <= 0.0f) {
			continue;
		}
		const float r_eff = clampf_val(obstacle_effective_radius(obs), 0.25f, 4.0f);
		const float r_max = obstacle_circumradius(obs);
		const float w_wrap = clampf_val(r_eff * 1.45f, 0.75f, 3.0f);

		// Reject obstacles completely outside the grid before sampling ambient velocity.
		const float max_reach = r_max + std::max(w_wrap, 8.5f) + 2.0f * std::max(step_x, step_z);
		int32_t pre_x0 = 0;
		int32_t pre_x1 = -1;
		int32_t pre_z0 = 0;
		int32_t pre_z1 = -1;
		if (!clamp_grid_range((obs.cx - max_reach - origin_x) * inv_sx, (obs.cx + max_reach - origin_x) * inv_sx, nx, pre_x0, pre_x1)
				|| !clamp_grid_range((obs.cz - max_reach - origin_z) * inv_sz, (obs.cz + max_reach - origin_z) * inv_sz, nz, pre_z0, pre_z1)) {
			continue;
		}

		// Sample ambient river velocity on a ring around the obstacle perimeter (plus center).
		float sum_u = 0.0f;
		float sum_w = 0.0f;
		float sum_wt = 0.0f;
		const float ring_r = r_max + 0.55f * w_wrap;
		for (int32_t s = 0; s < 9; ++s) {
			const float px = s == 8 ? obs.cx : (obs.cx + RING_COS[s] * ring_r);
			const float pz = s == 8 ? obs.cz : (obs.cz + RING_SIN[s] * ring_r);
			float svx = 0.0f;
			float svz = 0.0f;
			float sf = 0.0f;
			sample_velocity_bilinear(vx, vz, fade, nx, nz, origin_x, origin_z, inv_sx, inv_sz, px, pz, svx, svz, sf);
			const float wt = (s == 8 ? 0.5f : 1.0f) * sf;
			sum_u += svx * wt;
			sum_w += svz * wt;
			sum_wt += wt;
		}
		if (sum_wt <= 1.0e-4f) {
			continue;
		}
		const float uk = sum_u / sum_wt;
		const float wk = sum_w / sum_wt;
		const float speed_k = std::sqrt(uk * uk + wk * wk);
		if (speed_k < 0.02f) {
			continue;
		}

		// Lazily allocate scalar stream-function buffers only when at least one obstacle sits in
		// flowing water.
		if (phi_wrap_num.empty()) {
			phi_wrap_num.assign(count, 0.0f);
			phi_wrap_wt.assign(count, 0.0f);
			phi_wake.assign(count, 0.0f);
		}

		const float tx = uk / speed_k;
		const float tz = wk / speed_k;
		const float perp_x = -tz;
		const float perp_z = tx;

		const float bow_reach = clampf_val(r_eff * 0.95f, 0.45f, 1.35f);
		const float wake_len = clampf_val(r_eff * (3.2f + 2.5f * speed_k), 1.6f, 8.5f);
		const float speed_bow_k = smoothstep_val(0.05f, 0.45f, speed_k);
		const float speed_wake_k = smoothstep_val(0.08f, 0.45f, speed_k);

		// Tight world AABB covering wrap zone + bow + downstream V-wake.
		const float base_pad = r_max + std::max(w_wrap, bow_reach) + 2.0f * std::max(step_x, step_z);
		const float wake_lateral = r_max + 0.65f * wake_len + 2.0f * std::max(step_x, step_z);
		float min_x = obs.cx - base_pad;
		float max_x = obs.cx + base_pad;
		float min_z = obs.cz - base_pad;
		float max_z = obs.cz + base_pad;
		// Extend AABB to cover downstream wake box corners.
		const float tip_x = obs.cx + tx * wake_len;
		const float tip_z = obs.cz + tz * wake_len;
		min_x = std::min(min_x, std::min(obs.cx, tip_x) - wake_lateral);
		max_x = std::max(max_x, std::max(obs.cx, tip_x) + wake_lateral);
		min_z = std::min(min_z, std::min(obs.cz, tip_z) - wake_lateral);
		max_z = std::max(max_z, std::max(obs.cz, tip_z) + wake_lateral);

		int32_t x0 = 0;
		int32_t x1 = -1;
		int32_t z0 = 0;
		int32_t z1 = -1;
		if (!clamp_grid_range((min_x - origin_x) * inv_sx, (max_x - origin_x) * inv_sx, nx, x0, x1)
				|| !clamp_grid_range((min_z - origin_z) * inv_sz, (max_z - origin_z) * inv_sz, nz, z0, z1)) {
			continue;
		}
		dirty_x0 = std::min(dirty_x0, x0);
		dirty_x1 = std::max(dirty_x1, x1);
		dirty_z0 = std::min(dirty_z0, z0);
		dirty_z1 = std::max(dirty_z1, z1);

		const float inv_w_wrap = 1.0f / w_wrap;
		const float inv_wake_len = 1.0f / wake_len;
		const float wake_sigma = std::max(r_eff, 0.35f);
		const float inv_wake_sigma = 1.0f / wake_sigma;
		const float wake_dipole_amp = 0.42f * speed_k * wake_sigma;
		const float cell_diag = std::sqrt(step_x * step_x + step_z * step_z);

		for (int32_t j = z0; j <= z1; ++j) {
			const float wz = origin_z + static_cast<float>(j) * step_z;
			const float dz = wz - obs.cz;
			const size_t row = static_cast<size_t>(j) * static_cast<size_t>(nx);
			for (int32_t i = x0; i <= x1; ++i) {
				const float wx = origin_x + static_cast<float>(i) * step_x;
				const float dx = wx - obs.cx;
				const float d = signed_dist_obstacle(obs, wx, wz);
				const size_t idx = row + static_cast<size_t>(i);
				const float wet_f = fade != nullptr ? fade[idx] : 1.0f;

				// 1. Bridson stream-function perturbation inside the wrap zone (d < w_wrap):
				//    alpha(t) = t * (2 - t) gives alpha(0) = 0 (zero normal penetration),
				//    alpha(1) = 1, alpha'(1) = 0 (C1 smooth return to ambient flow), and
				//    alpha'(0) = 2 / w_wrap > 0 (tangential slip + flank acceleration).
				if (d < w_wrap) {
					const float t = clampf_val(d * inv_w_wrap, 0.0f, 1.0f);
					const float alpha = t * (2.0f - t);
					const float one_minus_alpha = 1.0f - alpha;
					// Local free stream function relative to obstacle center:
					//   psi_free = uk * (z - cz) - wk * (x - cx), so curl(psi_free) = (uk, wk).
					const float psi_free = uk * dz - wk * dx;
					phi_wrap_num[idx] -= one_minus_alpha * psi_free;
					phi_wrap_wt[idx] += one_minus_alpha;
				}

				const float along = dx * tx + dz * tz;
				const float across_signed = dx * perp_x + dz * perp_z;

				// 2. Divergence-free counter-rotating lee-wake dipole behind the obstacle.
				//    In flow-aligned coordinates, d(across_signed)/d(perp) = +1 and
				//    curl(across_signed) = +t_hat, so negative dipole decelerates centerline lee.
				if (along > 0.0f && along < wake_len && d > 0.0f) {
					const float s = along * inv_wake_len;
					const float q = across_signed * inv_wake_sigma;
					if (std::fabs(q) < 4.0f) {
						const float sin_pi_s = std::sin(PI_F * s);
						const float ramp_d = smoothstep_val(0.0f, 0.55f * r_eff, d);
						const float dipole = -wake_dipole_amp * (q * std::exp(-0.5f * q * q))
								* (sin_pi_s * sin_pi_s) * ramp_d;
						phi_wake[idx] += dipole;
					}
				}

				// 3. Analytical bow-wave & collar proximity (channel B).
				if (wet_f > 0.0f && d >= -0.35f * cell_diag && d < bow_reach) {
					float nx_o = 0.0f;
					float nz_o = 0.0f;
					obstacle_normal(obs, wx, wz, nx_o, nz_o);
					const float up_dot = -(tx * nx_o + tz * nz_o);
					const float upstream = clampf_val(up_dot, 0.0f, 1.0f);
					const float collar = 1.0f - smoothstep_val(0.0f, bow_reach, std::max(d, 0.0f));
					const float bow_k = collar * (0.28f + 0.72f * upstream * upstream) * speed_bow_k * wet_f;
					if (bow_k > bow_out[idx]) {
						bow_out[idx] = bow_k;
					}
				}

				// 4. Downstream V-wake & shear mask (channel A).
				if (wet_f > 0.0f && along > 0.0f && along < wake_len && d > -0.25f * cell_diag) {
					const float s = along * inv_wake_len;
					const float abs_across = std::fabs(across_signed);
					const float arm_center = r_eff * (0.78f + 0.42f * (along * inv_wake_sigma));
					const float arm_width = std::max(0.32f, 0.45f * r_eff + 0.16f * along);
					const float arm = 1.0f - smoothstep_val(0.0f, arm_width, std::fabs(abs_across - arm_center));
					const float core = (1.0f - smoothstep_val(0.0f, arm_center * 0.95f, abs_across))
							* (1.0f - smoothstep_val(0.0f, 0.55f, s)) * 0.55f;
					const float env = smoothstep_val(0.0f, 0.12f, s) * (1.0f - smoothstep_val(0.35f, 1.0f, s));
					const float wake_k = std::max(arm, core) * env * speed_wake_k * wet_f;
					if (wake_k > wake_out[idx]) {
						wake_out[idx] = wake_k;
					}
				}
			}
		}
	}

	if (phi_wrap_num.empty() || dirty_x0 > dirty_x1 || dirty_z0 > dirty_z1) {
		return;
	}

	// Combine into one unified scalar stream-function perturbation field phi = phi_wrap + phi_wake.
	// Overlapping obstacle wrap weights > 1 normalize so overlapping piers stay smoothly bounded.
	const int32_t phi_x0 = std::max(dirty_x0 - 1, 0);
	const int32_t phi_x1 = std::min(dirty_x1 + 1, nx - 1);
	const int32_t phi_z0 = std::max(dirty_z0 - 1, 0);
	const int32_t phi_z1 = std::min(dirty_z1 + 1, nz - 1);

	for (int32_t j = phi_z0; j <= phi_z1; ++j) {
		const size_t row = static_cast<size_t>(j) * static_cast<size_t>(nx);
		for (int32_t i = phi_x0; i <= phi_x1; ++i) {
			const size_t idx = row + static_cast<size_t>(i);
			float p_wrap = phi_wrap_num[idx];
			const float wt = phi_wrap_wt[idx];
			if (wt > 1.0f) {
				p_wrap /= wt;
			}
			phi_wrap_num[idx] = p_wrap + phi_wake[idx];
		}
	}

	// Discrete central-difference 2D curl v_pert = (d_z phi, -d_x phi).
	// By equality of mixed central differences, div_h(v_pert) == 0 identically everywhere.
	const float inv_2dx = 0.5f * inv_sx;
	const float inv_2dz = 0.5f * inv_sz;
	const int32_t curl_x0 = std::max(dirty_x0, 1);
	const int32_t curl_x1 = std::min(dirty_x1, nx - 2);
	const int32_t curl_z0 = std::max(dirty_z0, 1);
	const int32_t curl_z1 = std::min(dirty_z1, nz - 2);

	for (int32_t j = curl_z0; j <= curl_z1; ++j) {
		const size_t row = static_cast<size_t>(j) * static_cast<size_t>(nx);
		const size_t row_m = static_cast<size_t>(j - 1) * static_cast<size_t>(nx);
		const size_t row_p = static_cast<size_t>(j + 1) * static_cast<size_t>(nx);
		for (int32_t i = curl_x0; i <= curl_x1; ++i) {
			const size_t ui = static_cast<size_t>(i);
			const float dvx = (phi_wrap_num[row_p + ui] - phi_wrap_num[row_m + ui]) * inv_2dz;
			const float dvz = -(phi_wrap_num[row + ui + 1] - phi_wrap_num[row + ui - 1]) * inv_2dx;
			vx[row + ui] += dvx;
			vz[row + ui] += dvz;
		}
	}
}

WaterFlowOutput bake_water_flow(const WaterFlowBakeInput &in) {
	WaterFlowOutput out;
	if (in.nx <= 0 || in.nz <= 0) {
		return out;
	}
	const int32_t nx = in.nx;
	const int32_t nz = in.nz;
	const size_t count = static_cast<size_t>(nx) * static_cast<size_t>(nz);
	out.nx = nx;
	out.nz = nz;
	out.vx.assign(count, 0.0f);
	out.vz.assign(count, 0.0f);

	// 1. Evaluate wet mask (1.0 wet, 0.0 dry) and track active row range [wet_z0, wet_z1].
	//    When doc_levels is omitted but doc_heights is provided, derive document water levels
	//    natively from river courses + pond_mask (exact match to WaterGeometry.levels()).
	std::vector<float> derived_levels;
	const float *levels_ptr = in.doc_levels;
	if (in.wet_mask == nullptr && levels_ptr == nullptr && in.doc_heights != nullptr
			&& in.doc_nx >= 2 && in.doc_nz >= 2) {
		const int32_t dnx = in.doc_nx;
		const int32_t dnz = in.doc_nz;
		const size_t dcount = static_cast<size_t>(dnx) * static_cast<size_t>(dnz);
		derived_levels.assign(dcount, in.dry_sentinel);
		const float inv_dsx = 1.0f / std::max(in.doc_step_x, 1.0e-6f);
		const float inv_dsz = 1.0f / std::max(in.doc_step_z, 1.0e-6f);
		const bool has_pm = in.pond_mask != nullptr;

		if (in.rivers != nullptr && in.river_count > 0) {
			std::vector<float> r_d2;
			std::vector<float> r_hw;
			for (int32_t r = 0; r < in.river_count; ++r) {
				const RiverCourse &rc = in.rivers[r];
				if (rc.points_xz == nullptr || rc.half_widths == nullptr || rc.point_count < 2) {
					continue;
				}
				if (rc.level_m <= in.dry_sentinel * 0.5f) {
					continue;
				}
				float widest = 0.0f;
				float min_x = rc.points_xz[0];
				float max_x = rc.points_xz[0];
				float min_z = rc.points_xz[1];
				float max_z = rc.points_xz[1];
				for (int32_t p = 0; p < rc.point_count; ++p) {
					const float px = rc.points_xz[p * 2];
					const float pz = rc.points_xz[p * 2 + 1];
					min_x = std::min(min_x, px);
					max_x = std::max(max_x, px);
					min_z = std::min(min_z, pz);
					max_z = std::max(max_z, pz);
					widest = std::max(widest, rc.half_widths[p]);
				}
				const float reach = widest + rc.bank_m;
				int32_t rx0 = 0;
				int32_t rx1 = 0;
				int32_t rz0 = 0;
				int32_t rz1 = 0;
				if (!clamp_grid_half_open((min_x - reach - in.doc_origin_x) * inv_dsx, (max_x + reach - in.doc_origin_x) * inv_dsx, 0, dnx, rx0, rx1)
						|| !clamp_grid_half_open((min_z - reach - in.doc_origin_z) * inv_dsz, (max_z + reach - in.doc_origin_z) * inv_dsz, 0, dnz, rz0, rz1)) {
					continue;
				}
				const int32_t rw = rx1 - rx0;
				const int32_t rh = rz1 - rz0;
				const bool cut_start = rc.flush_start;
				const bool cut_end = rc.flush_end;
				const float start_x = rc.points_xz[0];
				const float start_z = rc.points_xz[1];
				const float end_x = rc.points_xz[(rc.point_count - 1) * 2];
				const float end_z = rc.points_xz[(rc.point_count - 1) * 2 + 1];
				float start_dx = rc.points_xz[2] - start_x;
				float start_dz = rc.points_xz[3] - start_z;
				const float start_len = std::sqrt(start_dx * start_dx + start_dz * start_dz);
				if (start_len > 1.0e-6f) {
					start_dx /= start_len;
					start_dz /= start_len;
				}
				float end_dx = end_x - rc.points_xz[(rc.point_count - 2) * 2];
				float end_dz = end_z - rc.points_xz[(rc.point_count - 2) * 2 + 1];
				const float end_len = std::sqrt(end_dx * end_dx + end_dz * end_dz);
				if (end_len > 1.0e-6f) {
					end_dx /= end_len;
					end_dz /= end_len;
				}
				const float cut_sq = 4.0f * reach * reach;
				const size_t rcount = static_cast<size_t>(rw) * static_cast<size_t>(rh);
				r_d2.assign(rcount, std::numeric_limits<float>::infinity());
				r_hw.assign(rcount, 0.0f);
				for (int32_t s = 0; s < rc.point_count - 1; ++s) {
					const float ax = rc.points_xz[s * 2];
					const float az = rc.points_xz[s * 2 + 1];
					const float bx = rc.points_xz[(s + 1) * 2];
					const float bz = rc.points_xz[(s + 1) * 2 + 1];
					const float seg_x = bx - ax;
					const float seg_z = bz - az;
					const float len_sq = seg_x * seg_x + seg_z * seg_z;
					if (len_sq <= 1.0e-12f) {
						continue;
					}
					const float inv_len_sq = 1.0f / len_sq;
					const float w0 = rc.half_widths[s];
					const float w1 = rc.half_widths[s + 1];
					const float seg_reach = std::max(w0, w1) + rc.bank_m;
					int32_t sx0 = 0;
					int32_t sx1 = 0;
					int32_t sz0 = 0;
					int32_t sz1 = 0;
					if (!clamp_grid_half_open((std::min(ax, bx) - seg_reach - in.doc_origin_x) * inv_dsx, (std::max(ax, bx) + seg_reach - in.doc_origin_x) * inv_dsx, rx0, rx1, sx0, sx1)
							|| !clamp_grid_half_open((std::min(az, bz) - seg_reach - in.doc_origin_z) * inv_dsz, (std::max(az, bz) + seg_reach - in.doc_origin_z) * inv_dsz, rz0, rz1, sz0, sz1)) {
						continue;
					}
					for (int32_t j = sz0; j < sz1; ++j) {
						const float pz = in.doc_origin_z + static_cast<float>(j) * in.doc_step_z;
						const float rel_z = pz - az;
						const size_t row = static_cast<size_t>(j - rz0) * static_cast<size_t>(rw);
						for (int32_t i = sx0; i < sx1; ++i) {
							const float px = in.doc_origin_x + static_cast<float>(i) * in.doc_step_x;
							if (cut_end) {
								const float ex = px - end_x;
								const float ez = pz - end_z;
								if (ex * end_dx + ez * end_dz > 0.0f && ex * ex + ez * ez < cut_sq) {
									continue;
								}
							}
							if (cut_start) {
								const float stx = px - start_x;
								const float stz = pz - start_z;
								if (stx * start_dx + stz * start_dz < 0.0f && stx * stx + stz * stz < cut_sq) {
									continue;
								}
							}
							const float rel_x = px - ax;
							const float t = clampf_val((rel_x * seg_x + rel_z * seg_z) * inv_len_sq, 0.0f, 1.0f);
							const float dx = rel_x - seg_x * t;
							const float dz = rel_z - seg_z * t;
							const float d_sq = dx * dx + dz * dz;
							const size_t k = row + static_cast<size_t>(i - rx0);
							if (d_sq < r_d2[k]) {
								r_d2[k] = d_sq;
								r_hw[k] = w0 + (w1 - w0) * t;
							}
						}
					}
				}
				for (int32_t j = 0; j < rh; ++j) {
					const size_t dst_row = static_cast<size_t>(rz0 + j) * static_cast<size_t>(dnx) + static_cast<size_t>(rx0);
					const size_t src_row = static_cast<size_t>(j) * static_cast<size_t>(rw);
					for (int32_t i = 0; i < rw; ++i) {
						const size_t k = src_row + static_cast<size_t>(i);
						const float lim = r_hw[k] + rc.bank_m;
						if (r_d2[k] > lim * lim) {
							continue;
						}
						const size_t at = dst_row + static_cast<size_t>(i);
						if (has_pm && rc.fed_pond_id != 0 && in.pond_mask[at] == rc.fed_pond_id) {
							continue;
						}
						if (rc.level_m > derived_levels[at]) {
							derived_levels[at] = rc.level_m;
						}
					}
				}
			}
		}
		if (has_pm && in.pond_levels != nullptr) {
			for (size_t k = 0; k < dcount; ++k) {
				const uint8_t pid = in.pond_mask[k];
				if (pid != 0 && in.pond_levels[pid] > derived_levels[k]) {
					derived_levels[k] = in.pond_levels[pid];
				}
			}
		}
		levels_ptr = derived_levels.data();
	}

	std::vector<float> fade(count, 0.0f);
	bool any_wet = false;
	int32_t wet_z0 = nz;
	int32_t wet_z1 = -1;
	if (in.wet_mask != nullptr) {
		for (int32_t j = 0; j < nz; ++j) {
			const size_t row = static_cast<size_t>(j) * static_cast<size_t>(nx);
			bool row_wet = false;
			for (int32_t i = 0; i < nx; ++i) {
				if (in.wet_mask[row + static_cast<size_t>(i)] != 0) {
					fade[row + static_cast<size_t>(i)] = 1.0f;
					row_wet = true;
				}
			}
			if (row_wet) {
				any_wet = true;
				if (j < wet_z0) {
					wet_z0 = j;
				}
				wet_z1 = j;
			}
		}
	} else if (in.doc_heights != nullptr && levels_ptr != nullptr && in.doc_nx >= 2 && in.doc_nz >= 2) {
		const size_t doc_count = static_cast<size_t>(in.doc_nx) * static_cast<size_t>(in.doc_nz);
		bool any_level = false;
		for (size_t k = 0; k < doc_count; ++k) {
			if (levels_ptr[k] > in.dry_sentinel * 0.5f) {
				any_level = true;
				break;
			}
		}
		if (any_level) {
			const float inv_doc_sx = 1.0f / std::max(in.doc_step_x, 1.0e-6f);
			const float inv_doc_sz = 1.0f / std::max(in.doc_step_z, 1.0e-6f);
			for (int32_t j = 0; j < nz; ++j) {
				const float wz = in.origin_z + static_cast<float>(j) * in.step_z;
				const int32_t sz = clampi_val(
						static_cast<int32_t>(std::lround(static_cast<double>((wz - in.doc_origin_z) * inv_doc_sz))),
						0,
						in.doc_nz - 1);
				const size_t row = static_cast<size_t>(j) * static_cast<size_t>(nx);
				bool row_wet = false;
				for (int32_t i = 0; i < nx; ++i) {
					const float wx = in.origin_x + static_cast<float>(i) * in.step_x;
					const int32_t sx = clampi_val(
							static_cast<int32_t>(std::lround(static_cast<double>((wx - in.doc_origin_x) * inv_doc_sx))),
							0,
							in.doc_nx - 1);
					const int32_t at = sz * in.doc_nx + sx;
					const float level = levels_ptr[at];
					bool wet = false;
					if (level > in.dry_sentinel * 0.5f) {
						const float g = bilinear_ground(
								in.doc_heights,
								in.doc_nx,
								in.doc_nz,
								in.doc_origin_x,
								in.doc_origin_z,
								in.doc_step_x,
								in.doc_step_z,
								wx,
								wz);
						wet = g < level;
					}
					if (!wet && in.doc_sheets != nullptr && in.doc_sheets[at] != 0) {
						wet = true;
					}
					if (wet) {
						fade[row + static_cast<size_t>(i)] = 1.0f;
						row_wet = true;
					}
				}
				if (row_wet) {
					any_wet = true;
					if (j < wet_z0) {
						wet_z0 = j;
					}
					wet_z1 = j;
				}
			}
		}
	}

	if (!any_wet) {
		out.bow.assign(count, 0.0f);
		out.wake.assign(count, 0.0f);
		encode_pixels(out.vx, out.vz, fade, out.bow, out.wake, nx, nz, in.edge_inset, in.rgba8, out.pixels);
		return out;
	}

	// 2. Bank fade: `bank_fade_passes` rounds of 3x3 box blur with replicated borders.
	std::vector<float> scratch;
	std::vector<double> col_sum;
	const int32_t passes = std::max(in.bank_fade_passes, 0);
	int32_t fade_z0 = wet_z0;
	int32_t fade_z1 = wet_z1;
	for (int32_t p = 0; p < passes; ++p) {
		box_mean_in_place(fade, scratch, col_sum, nx, nz, 1, 1, fade_z0, fade_z1);
		fade_z0 = std::max(fade_z0 - 1, 0);
		fade_z1 = std::min(fade_z1 + 1, nz - 1);
	}

	// 3. River IDW tangent field (exact port of WaterFlowBaker._river_field + WaterGeometry.nearest_field).
	std::vector<float> weight_sum(count, 0.0f);
	int32_t flow_z0 = nz;
	int32_t flow_z1 = -1;
	if (in.rivers != nullptr && in.river_count > 0) {
		const float inv_sx = 1.0f / std::max(in.step_x, 1.0e-6f);
		const float inv_sz = 1.0f / std::max(in.step_z, 1.0e-6f);
		std::vector<float> dist_sq_buf;
		std::vector<float> hw_buf;
		std::vector<float> tx_buf;
		std::vector<float> tz_buf;

		for (int32_t r = 0; r < in.river_count; ++r) {
			const RiverCourse &rc = in.rivers[r];
			if (rc.points_xz == nullptr || rc.half_widths == nullptr || rc.point_count < 2) {
				continue;
			}
			float widest = 0.0f;
			float min_x = rc.points_xz[0];
			float max_x = rc.points_xz[0];
			float min_z = rc.points_xz[1];
			float max_z = rc.points_xz[1];
			for (int32_t p = 0; p < rc.point_count; ++p) {
				const float px = rc.points_xz[p * 2];
				const float pz = rc.points_xz[p * 2 + 1];
				min_x = std::min(min_x, px);
				max_x = std::max(max_x, px);
				min_z = std::min(min_z, pz);
				max_z = std::max(max_z, pz);
				widest = std::max(widest, rc.half_widths[p]);
			}
			const float reach = widest + rc.bank_m;
			int32_t rx0 = 0;
			int32_t rx1 = 0;
			int32_t rz0 = 0;
			int32_t rz1 = 0;
			if (!clamp_grid_half_open((min_x - reach - in.origin_x) * inv_sx, (max_x + reach - in.origin_x) * inv_sx, 0, nx, rx0, rx1)
					|| !clamp_grid_half_open((min_z - reach - in.origin_z) * inv_sz, (max_z + reach - in.origin_z) * inv_sz, 0, nz, rz0, rz1)) {
				continue;
			}
			const int32_t rw = rx1 - rx0;
			const int32_t rh = rz1 - rz0;
			flow_z0 = std::min(flow_z0, rz0);
			flow_z1 = std::max(flow_z1, rz1 - 1);
			const size_t rcount = static_cast<size_t>(rw) * static_cast<size_t>(rh);
			dist_sq_buf.assign(rcount, std::numeric_limits<float>::infinity());
			hw_buf.assign(rcount, 0.0f);
			tx_buf.assign(rcount, 0.0f);
			tz_buf.assign(rcount, 0.0f);

			for (int32_t s = 0; s < rc.point_count - 1; ++s) {
				const float ax = rc.points_xz[s * 2];
				const float az = rc.points_xz[s * 2 + 1];
				const float bx = rc.points_xz[(s + 1) * 2];
				const float bz = rc.points_xz[(s + 1) * 2 + 1];
				const float seg_x = bx - ax;
				const float seg_z = bz - az;
				const float len_sq = seg_x * seg_x + seg_z * seg_z;
				if (len_sq <= 1.0e-12f) {
					continue;
				}
				const float inv_len = 1.0f / std::sqrt(len_sq);
				const float seg_tx = seg_x * inv_len;
				const float seg_tz = seg_z * inv_len;
				const float inv_len_sq = 1.0f / len_sq;
				const float w0 = rc.half_widths[s];
				const float w1 = rc.half_widths[s + 1];
				const float seg_reach = std::max(w0, w1) + rc.bank_m;

				int32_t sx0 = 0;
				int32_t sx1 = 0;
				int32_t sz0 = 0;
				int32_t sz1 = 0;
				if (!clamp_grid_half_open((std::min(ax, bx) - seg_reach - in.origin_x) * inv_sx, (std::max(ax, bx) + seg_reach - in.origin_x) * inv_sx, rx0, rx1, sx0, sx1)
						|| !clamp_grid_half_open((std::min(az, bz) - seg_reach - in.origin_z) * inv_sz, (std::max(az, bz) + seg_reach - in.origin_z) * inv_sz, rz0, rz1, sz0, sz1)) {
					continue;
				}

				for (int32_t j = sz0; j < sz1; ++j) {
					const float pz = in.origin_z + static_cast<float>(j) * in.step_z;
					const float rel_z = pz - az;
					const size_t row = static_cast<size_t>(j - rz0) * static_cast<size_t>(rw);
					for (int32_t i = sx0; i < sx1; ++i) {
						const float px = in.origin_x + static_cast<float>(i) * in.step_x;
						const float rel_x = px - ax;
						const float t = clampf_val((rel_x * seg_x + rel_z * seg_z) * inv_len_sq, 0.0f, 1.0f);
						const float dx = rel_x - seg_x * t;
						const float dz = rel_z - seg_z * t;
						const float d_sq = dx * dx + dz * dz;
						const size_t k = row + static_cast<size_t>(i - rx0);
						if (d_sq < dist_sq_buf[k]) {
							dist_sq_buf[k] = d_sq;
							hw_buf[k] = w0 + (w1 - w0) * t;
							tx_buf[k] = seg_tx;
							tz_buf[k] = seg_tz;
						}
					}
				}
			}

			for (int32_t j = 0; j < rh; ++j) {
				const size_t dst_row = static_cast<size_t>(rz0 + j) * static_cast<size_t>(nx) + static_cast<size_t>(rx0);
				const size_t src_row = static_cast<size_t>(j) * static_cast<size_t>(rw);
				for (int32_t i = 0; i < rw; ++i) {
					const size_t k = src_row + static_cast<size_t>(i);
					const float d_sq = dist_sq_buf[k];
					const float max_d = hw_buf[k] + rc.bank_m;
					if (d_sq > max_d * max_d) {
						continue;
					}
					const float d = std::sqrt(d_sq);
					const float denom = d + FLOW_IDW_EPS;
					const float w = 1.0f / (denom * denom);
					const size_t dst = dst_row + static_cast<size_t>(i);
					weight_sum[dst] += w;
					out.vx[dst] += w * tx_buf[k] * rc.speed;
					out.vz[dst] += w * tz_buf[k] * rc.speed;
				}
			}
		}

		if (flow_z0 <= flow_z1) {
			const size_t k0 = static_cast<size_t>(flow_z0) * static_cast<size_t>(nx);
			const size_t k1 = static_cast<size_t>(flow_z1 + 1) * static_cast<size_t>(nx);
			for (size_t k = k0; k < k1; ++k) {
				if (weight_sum[k] > 0.0f) {
					const float inv_w = 1.0f / weight_sum[k];
					out.vx[k] *= inv_w;
					out.vz[k] *= inv_w;
				}
			}
		}
	}

	// 4. Smooth velocity field over smoothing_m.
	if (nx > 1 && in.smoothing_m > 0.0f && flow_z0 <= flow_z1) {
		const int32_t rad_x = static_cast<int32_t>(std::lround(static_cast<double>(in.smoothing_m / in.step_x)));
		const int32_t rad_z = static_cast<int32_t>(std::lround(static_cast<double>(in.smoothing_m / in.step_z)));
		if (rad_x > 0 || rad_z > 0) {
			box_mean_in_place(out.vx, scratch, col_sum, nx, nz, rad_x, rad_z, flow_z0, flow_z1);
			box_mean_in_place(out.vz, scratch, col_sum, nx, nz, rad_x, rad_z, flow_z0, flow_z1);
		}
	}

	// 5. Bridson curl-free SDF obstacle wrapping + bow/wake extraction.
	if (in.obstacles != nullptr && in.obstacle_count > 0) {
		apply_bridson_obstacle_wrap(
				out.vx.data(),
				out.vz.data(),
				fade.data(),
				nx,
				nz,
				in.origin_x,
				in.origin_z,
				in.step_x,
				in.step_z,
				in.obstacles,
				in.obstacle_count,
				out.bow,
				out.wake);
	} else {
		out.bow.assign(count, 0.0f);
		out.wake.assign(count, 0.0f);
	}

	// 6. Encode packed RG8 or RGBA8 pixels.
	encode_pixels(out.vx, out.vz, fade, out.bow, out.wake, nx, nz, in.edge_inset, in.rgba8, out.pixels);
	return out;
}

WaterFlowOutput wrap_water_flow_rgba8(const WaterFlowWrapInput &in) {
	WaterFlowOutput out;
	if (in.nx <= 0 || in.nz <= 0 || in.rg_flow == nullptr) {
		return out;
	}
	const int32_t nx = in.nx;
	const int32_t nz = in.nz;
	const size_t count = static_cast<size_t>(nx) * static_cast<size_t>(nz);
	out.nx = nx;
	out.nz = nz;
	out.vx.assign(count, 0.0f);
	out.vz.assign(count, 0.0f);
	std::vector<float> fade(count, 1.0f);

	for (size_t k = 0; k < count; ++k) {
		const uint8_t rb = in.rg_flow[k * 2];
		const uint8_t gb = in.rg_flow[k * 2 + 1];
		const float fx = (static_cast<float>(rb) / 255.0f) * 2.0f - 1.0f;
		const float fy = (static_cast<float>(gb) / 255.0f) * 2.0f - 1.0f;
		// Preserve exact STILL byte (128 -> 0.0) without half-LSB drift.
		out.vx[k] = rb == FLOW_STILL_BYTE ? 0.0f : fx;
		out.vz[k] = gb == FLOW_STILL_BYTE ? 0.0f : -fy;
		if (in.shore_sdf != nullptr) {
			fade[k] = in.shore_sdf[k] > 0.0f ? 1.0f : 0.0f;
		} else if (in.wet_mask != nullptr) {
			fade[k] = in.wet_mask[k] != 0 ? 1.0f : 0.0f;
		} else {
			fade[k] = (rb != FLOW_STILL_BYTE || gb != FLOW_STILL_BYTE) ? 1.0f : 0.0f;
		}
	}

	if (in.obstacles != nullptr && in.obstacle_count > 0) {
		apply_bridson_obstacle_wrap(
				out.vx.data(),
				out.vz.data(),
				fade.data(),
				nx,
				nz,
				in.origin_x,
				in.origin_z,
				in.step_x,
				in.step_z,
				in.obstacles,
				in.obstacle_count,
				out.bow,
				out.wake);
	} else {
		out.bow.assign(count, 0.0f);
		out.wake.assign(count, 0.0f);
	}

	encode_pixels(out.vx, out.vz, fade, out.bow, out.wake, nx, nz, in.edge_inset, true, out.pixels);
	return out;
}

namespace {

inline uint32_t xorshift32(uint32_t &s) {
	uint32_t x = s ? s : 0x5731D3B5u;
	x ^= x << 13;
	x ^= x >> 17;
	x ^= x << 5;
	s = x;
	return x;
}

inline float rand_range(uint32_t &s, float lo, float hi) {
	const float u = static_cast<float>(xorshift32(s) & 0x00FFFFFFu) / 16777216.0f;
	return lo + (hi - lo) * u;
}

} // namespace

void DebrisSim::sync(
		int32_t target_count,
		int32_t field_nx,
		int32_t field_nz,
		float field_origin_x,
		float field_origin_z,
		float field_step_x,
		float field_step_z,
		const float *field_w,
		const float *field_ew,
		const float *field_shore,
		const uint8_t *in_flow,
		int32_t in_flow_w,
		int32_t in_flow_h,
		int32_t in_flow_stride,
		const float *in_spawns_xz,
		int32_t spawn_count,
		const float *palette_rgba,
		int32_t palette_count,
		bool is_winter) {
	count = 0;
	if (target_count <= 0 || field_nx < 3 || field_nz < 3 || field_w == nullptr || field_ew == nullptr
			|| field_shore == nullptr || in_spawns_xz == nullptr || spawn_count <= 0) {
		buf.clear();
		return;
	}
	// Downsample field copies to <= 512 per axis so 512 m maps stay under ~3 MB instead of 50 MB
	// while maps <= 512 samples keep exact 1:1 resolution.
	constexpr int32_t MAX_DEBRIS_GRID = 512;
	const int32_t stride = std::max(1, (std::max(field_nx, field_nz) + MAX_DEBRIS_GRID - 1) / MAX_DEBRIS_GRID);
	nx = (field_nx + stride - 1) / stride;
	nz = (field_nz + stride - 1) / stride;
	if (nx < 3 || nz < 3) {
		buf.clear();
		return;
	}
	origin_x = field_origin_x;
	origin_z = field_origin_z;
	const float base_sx = field_step_x > 1.0e-5f ? field_step_x : 0.25f;
	const float base_sz = field_step_z > 1.0e-5f ? field_step_z : 0.25f;
	step_x = base_sx * static_cast<float>(stride);
	step_z = base_sz * static_cast<float>(stride);
	const size_t ncells = static_cast<size_t>(nx) * static_cast<size_t>(nz);
	if (stride == 1) {
		w.assign(field_w, field_w + ncells);
		ew.assign(field_ew, field_ew + ncells);
		shore.assign(field_shore, field_shore + ncells);
	} else {
		w.resize(ncells);
		ew.resize(ncells);
		shore.resize(ncells);
		for (int32_t j = 0; j < nz; ++j) {
			const int32_t src_z = std::min(j * stride, field_nz - 1);
			const size_t src_row = static_cast<size_t>(src_z) * static_cast<size_t>(field_nx);
			const size_t dst_row = static_cast<size_t>(j) * static_cast<size_t>(nx);
			for (int32_t i = 0; i < nx; ++i) {
				const int32_t src_x = std::min(i * stride, field_nx - 1);
				const size_t sidx = src_row + static_cast<size_t>(src_x);
				const size_t didx = dst_row + static_cast<size_t>(i);
				w[didx] = field_w[sidx];
				ew[didx] = field_ew[sidx];
				shore[didx] = field_shore[sidx];
			}
		}
	}

	flow_w = in_flow_w;
	flow_h = in_flow_h;
	flow_stride = (in_flow_stride == 4) ? 4 : 2;
	if (in_flow != nullptr && flow_w >= 2 && flow_h >= 2) {
		const size_t fbytes = static_cast<size_t>(flow_w) * static_cast<size_t>(flow_h) * static_cast<size_t>(flow_stride);
		flow_bytes.assign(in_flow, in_flow + fbytes);
	} else {
		flow_bytes.clear();
	}

	spawns_xz.assign(in_spawns_xz, in_spawns_xz + static_cast<size_t>(spawn_count) * 2u);

	count = target_count;
	const size_t uc = static_cast<size_t>(count);
	px.resize(uc);
	pz.resize(uc);
	vx.assign(uc, 0.0f);
	vz.assign(uc, 0.0f);
	yaw.resize(uc);
	spin.resize(uc);
	scale.resize(uc);
	age.resize(uc);
	life.resize(uc);
	buf.assign(uc * static_cast<size_t>(BUF_STRIDE), 0.0f);

	rng_state = 0x5731D3B5u;
	phase = 0.0f;
	const float inv_sx = 1.0f / step_x;
	const float inv_sz = 1.0f / step_z;
	for (int32_t i = 0; i < count; ++i) {
		const int32_t si = static_cast<int32_t>(xorshift32(rng_state) % static_cast<uint32_t>(spawn_count));
		const float x = spawns_xz[static_cast<size_t>(si) * 2u];
		const float z = spawns_xz[static_cast<size_t>(si) * 2u + 1u];
		px[static_cast<size_t>(i)] = x;
		pz[static_cast<size_t>(i)] = z;
		yaw[static_cast<size_t>(i)] = rand_range(rng_state, 0.0f, 2.0f * PI_F);
		spin[static_cast<size_t>(i)] = rand_range(rng_state, -0.9f, 0.9f) * (is_winter ? 0.35f : 1.0f);
		scale[static_cast<size_t>(i)] = rand_range(rng_state, 0.75f, 1.35f) * (is_winter ? 1.25f : 1.0f);
		const float lf = rand_range(rng_state, 9.0f, 18.0f);
		life[static_cast<size_t>(i)] = lf;
		age[static_cast<size_t>(i)] = rand_range(rng_state, 0.8f, lf - 1.0f);

		const int32_t gx = clampi_val(static_cast<int32_t>((x - origin_x) * inv_sx + 0.5f), 0, nx - 1);
		const int32_t gz = clampi_val(static_cast<int32_t>((z - origin_z) * inv_sz + 0.5f), 0, nz - 1);
		const float y = ew[static_cast<size_t>(gz) * static_cast<size_t>(nx) + static_cast<size_t>(gx)] + FLOAT_LIFT_M;
		const float sc = scale[static_cast<size_t>(i)];
		const float cy = std::cos(yaw[static_cast<size_t>(i)]) * sc;
		const float sy = std::sin(yaw[static_cast<size_t>(i)]) * sc;
		const size_t boff = static_cast<size_t>(i) * static_cast<size_t>(BUF_STRIDE);
		buf[boff + 0] = cy;
		buf[boff + 2] = sy;
		buf[boff + 3] = x;
		buf[boff + 5] = sc;
		buf[boff + 7] = y;
		buf[boff + 8] = -sy;
		buf[boff + 10] = cy;
		buf[boff + 11] = z;
	}
	retone(palette_rgba, palette_count);
}

void DebrisSim::retone(const float *palette_rgba, int32_t palette_count) {
	if (count <= 0 || palette_rgba == nullptr || palette_count <= 0) {
		return;
	}
	for (int32_t i = 0; i < count; ++i) {
		const size_t ci = static_cast<size_t>(i % palette_count) * 4u;
		const size_t boff = static_cast<size_t>(i) * static_cast<size_t>(BUF_STRIDE);
		buf[boff + 12] = palette_rgba[ci + 0];
		buf[boff + 13] = palette_rgba[ci + 1];
		buf[boff + 14] = palette_rgba[ci + 2];
		buf[boff + 15] = palette_rgba[ci + 3];
	}
}

void DebrisSim::step(float dt) {
	if (count <= 0 || nx < 3 || nz < 3 || dt <= 0.0f) {
		return;
	}
	const float sdt = std::min(dt, 0.1f);
	phase += sdt;

	const float inv_sx = 1.0f / step_x;
	const float inv_sz = 1.0f / step_z;
	const float max_x = origin_x + static_cast<float>(nx - 1) * step_x;
	const float max_z = origin_z + static_cast<float>(nz - 1) * step_z;
	const int32_t n_spawns = static_cast<int32_t>(spawns_xz.size() / 2u);
	const bool has_flow = !flow_bytes.empty() && flow_w >= 2 && flow_h >= 2;
	const float inv_ext_x = has_flow ? (static_cast<float>(flow_w) / std::max(max_x - origin_x, 1.0e-4f)) : 0.0f;
	const float inv_ext_z = has_flow ? (static_cast<float>(flow_h) / std::max(max_z - origin_z, 1.0e-4f)) : 0.0f;
	const float blend = std::min(sdt * 4.5f, 1.0f);
	const float inv_255 = 1.0f / 255.0f;

	const float *w_ptr = w.data();
	const float *ew_ptr = ew.data();
	const float *sh_ptr = shore.data();
	const uint8_t *fl_ptr = flow_bytes.data();
	float *buf_ptr = buf.data();

	for (int32_t i = 0; i < count; ++i) {
		const size_t ui = static_cast<size_t>(i);
		float a = age[ui] + sdt;
		float x = px[ui];
		float z = pz[ui];
		float cvx = vx[ui];
		float cvz = vz[ui];

		if (a >= life[ui] || x < origin_x || x > max_x || z < origin_z || z > max_z) {
			if (n_spawns > 0) {
				const int32_t si = static_cast<int32_t>(xorshift32(rng_state) % static_cast<uint32_t>(n_spawns));
				x = spawns_xz[static_cast<size_t>(si) * 2u];
				z = spawns_xz[static_cast<size_t>(si) * 2u + 1u];
				a = 0.0f;
				cvx = 0.0f;
				cvz = 0.0f;
			}
		}

		float tvx = CALM_DRIFT_M_S * std::cos(phase * 0.45f + static_cast<float>(i) * 1.13f);
		float tvz = CALM_DRIFT_M_S * std::sin(phase * 0.37f + static_cast<float>(i) * 0.89f);
		if (has_flow) {
			const float fx_f = clampf_val((x - origin_x) * inv_ext_x - 0.5f, 0.0f, static_cast<float>(flow_w - 1));
			const float fz_f = clampf_val((z - origin_z) * inv_ext_z - 0.5f, 0.0f, static_cast<float>(flow_h - 1));
			const int32_t fi0 = std::min(static_cast<int32_t>(fx_f), flow_w - 2);
			const int32_t fj0 = std::min(static_cast<int32_t>(fz_f), flow_h - 2);
			const float tx = fx_f - static_cast<float>(fi0);
			const float tz = fz_f - static_cast<float>(fj0);
			const size_t k00 = static_cast<size_t>(fj0 * flow_w + fi0) * static_cast<size_t>(flow_stride);
			const size_t k10 = k00 + static_cast<size_t>(flow_stride);
			const size_t k01 = k00 + static_cast<size_t>(flow_w * flow_stride);
			const size_t k11 = k01 + static_cast<size_t>(flow_stride);
			const float r0 = static_cast<float>(fl_ptr[k00]) + (static_cast<float>(fl_ptr[k10]) - static_cast<float>(fl_ptr[k00])) * tx;
			const float r1 = static_cast<float>(fl_ptr[k01]) + (static_cast<float>(fl_ptr[k11]) - static_cast<float>(fl_ptr[k01])) * tx;
			const float g0 = static_cast<float>(fl_ptr[k00 + 1]) + (static_cast<float>(fl_ptr[k10 + 1]) - static_cast<float>(fl_ptr[k00 + 1])) * tx;
			const float g1 = static_cast<float>(fl_ptr[k01 + 1]) + (static_cast<float>(fl_ptr[k11 + 1]) - static_cast<float>(fl_ptr[k01 + 1])) * tx;
			const float fx_v = (r0 + (r1 - r0) * tz) * inv_255 * 2.0f - 1.0f;
			const float fz_v = -((g0 + (g1 - g0) * tz) * inv_255 * 2.0f - 1.0f);
			if (fx_v * fx_v + fz_v * fz_v > 0.0004f) {
				tvx = fx_v * FLOW_SPEED_SCALE;
				tvz = fz_v * FLOW_SPEED_SCALE;
			}
		}

		cvx += (tvx - cvx) * blend;
		cvz += (tvz - cvz) * blend;
		x += cvx * sdt;
		z += cvz * sdt;

		int32_t gx = clampi_val(static_cast<int32_t>((x - origin_x) * inv_sx + 0.5f), 1, nx - 2);
		int32_t gz = clampi_val(static_cast<int32_t>((z - origin_z) * inv_sz + 0.5f), 1, nz - 2);
		size_t gidx = static_cast<size_t>(gz) * static_cast<size_t>(nx) + static_cast<size_t>(gx);
		const float sh = sh_ptr[gidx];
		if (w_ptr[gidx] <= dry_sentinel || sh <= 0.0f) {
			if (n_spawns > 0) {
				const int32_t si = static_cast<int32_t>(xorshift32(rng_state) % static_cast<uint32_t>(n_spawns));
				x = spawns_xz[static_cast<size_t>(si) * 2u];
				z = spawns_xz[static_cast<size_t>(si) * 2u + 1u];
				a = 0.0f;
				cvx = 0.0f;
				cvz = 0.0f;
				gx = clampi_val(static_cast<int32_t>((x - origin_x) * inv_sx + 0.5f), 1, nx - 2);
				gz = clampi_val(static_cast<int32_t>((z - origin_z) * inv_sz + 0.5f), 1, nz - 2);
				gidx = static_cast<size_t>(gz) * static_cast<size_t>(nx) + static_cast<size_t>(gx);
			}
		} else if (sh < BANK_BOUNCE_M) {
			const float dsh_x = sh_ptr[gidx + 1] - sh_ptr[gidx - 1];
			const float dsh_z = sh_ptr[gidx + static_cast<size_t>(nx)] - sh_ptr[gidx - static_cast<size_t>(nx)];
			const float glen = std::sqrt(dsh_x * dsh_x + dsh_z * dsh_z);
			if (glen > 1.0e-4f) {
				const float in_x = dsh_x / glen;
				const float in_z = dsh_z / glen;
				const float push = (BANK_BOUNCE_M - sh) * 0.65f;
				x += in_x * push;
				z += in_z * push;
				const float vn = cvx * in_x + cvz * in_z;
				if (vn < 0.0f) {
					cvx -= 1.6f * vn * in_x;
					cvz -= 1.6f * vn * in_z;
				}
				gx = clampi_val(static_cast<int32_t>((x - origin_x) * inv_sx + 0.5f), 1, nx - 2);
				gz = clampi_val(static_cast<int32_t>((z - origin_z) * inv_sz + 0.5f), 1, nz - 2);
				gidx = static_cast<size_t>(gz) * static_cast<size_t>(nx) + static_cast<size_t>(gx);
			}
		}

		const float y = ew_ptr[gidx] + FLOAT_LIFT_M;
		const float cur_yaw = yaw[ui] + spin[ui] * sdt;
		const float lf = life[ui];
		const float env = std::min(std::min(a / 0.6f, (lf - a) / 0.8f), 1.0f);
		const float sc = scale[ui] * std::max(env, 0.0f);
		const float cy = std::cos(cur_yaw) * sc;
		const float sy = std::sin(cur_yaw) * sc;

		px[ui] = x;
		pz[ui] = z;
		vx[ui] = cvx;
		vz[ui] = cvz;
		yaw[ui] = cur_yaw;
		age[ui] = a;

		float *b = buf_ptr + ui * static_cast<size_t>(BUF_STRIDE);
		b[0] = cy;
		b[1] = 0.0f;
		b[2] = sy;
		b[3] = x;
		b[4] = 0.0f;
		b[5] = sc;
		b[6] = 0.0f;
		b[7] = y;
		b[8] = -sy;
		b[9] = 0.0f;
		b[10] = cy;
		b[11] = z;
	}
}

void DebrisSim::set_particle(int32_t index, float x, float z, float vx_val, float vz_val) {
	if (index < 0 || index >= count) {
		return;
	}
	const size_t ui = static_cast<size_t>(index);
	px[ui] = x;
	pz[ui] = z;
	vx[ui] = vx_val;
	vz[ui] = vz_val;
	age[ui] = 1.0f;
	life[ui] = 20.0f;
}

void DebrisSim::get_particle_xz(int32_t index, float &out_x, float &out_z) const {
	if (index < 0 || index >= count) {
		out_x = 0.0f;
		out_z = 0.0f;
		return;
	}
	out_x = px[static_cast<size_t>(index)];
	out_z = pz[static_cast<size_t>(index)];
}

} // namespace ttwater
