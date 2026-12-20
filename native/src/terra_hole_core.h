// Pure C++ terrain-hole mask helpers (zero godot_cpp includes).
// Deterministic polygon-to-mask rasterization and 1-bit packed storage shared between TerraDerive's
// S_HOLES stage, document-grid downsampling, and Jolt HeightMapShape3D NaN masking.
// Built under -ffp-contract=off so polygon boundary decisions are bit-identical across platforms.
#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <vector>

#include "terra_core.h"

namespace terra {

/// Compact 1-bit-per-sample hole mask operations.
struct HoleBitset {
	static inline int64_t bytes_needed(int64_t sample_count) {
		return sample_count <= 0 ? 0 : (sample_count + 7) / 8;
	}

	static inline bool get(const uint8_t *bits, int64_t idx) {
		return bits != nullptr && idx >= 0 && ((bits[idx >> 3] >> (idx & 7)) & 1u) != 0u;
	}

	static inline bool get_checked(const uint8_t *bits, int64_t byte_len, int64_t idx) {
		if (bits == nullptr || idx < 0) {
			return false;
		}
		int64_t byte_idx = idx >> 3;
		if (byte_idx >= byte_len) {
			return false;
		}
		return ((bits[byte_idx] >> (idx & 7)) & 1u) != 0u;
	}

	static inline void set(uint8_t *bits, int64_t idx, bool on) {
		if (bits == nullptr || idx < 0) {
			return;
		}
		if (on) {
			bits[idx >> 3] |= uint8_t(1u << (idx & 7));
		} else {
			bits[idx >> 3] &= uint8_t(~(1u << (idx & 7)));
		}
	}

	static inline int64_t pack(const uint8_t *unpacked, int64_t n, std::vector<uint8_t> &out) {
		if (unpacked == nullptr || n <= 0) {
			out.clear();
			return 0;
		}
		out.assign(size_t(bytes_needed(n)), 0);
		int64_t count = 0;
		for (int64_t i = 0; i < n; i++) {
			if (unpacked[i] != 0) {
				set(out.data(), i, true);
				count++;
			}
		}
		return count;
	}

	static inline void unpack(
			const uint8_t *bits, int64_t byte_len, int64_t n, std::vector<uint8_t> &out) {
		if (n <= 0) {
			out.clear();
			return;
		}
		out.assign(size_t(n), 0);
		if (bits == nullptr || byte_len <= 0) {
			return;
		}
		for (int64_t i = 0; i < n; i++) {
			out[size_t(i)] = get_checked(bits, byte_len, i) ? 1 : 0;
		}
	}
};

/// World bounding box of a closed polygon given as `count` (x, z) float pairs, grown by `margin_m`.
inline bool hole_polygon_bounds(
		const float *pts, int count, double margin_m, double &x0, double &z0, double &x1, double &z1) {
	if (pts == nullptr || count < 3 || !std::isfinite(margin_m) || margin_m < 0.0) {
		return false;
	}
	double first_x = double(pts[0]);
	double first_z = double(pts[1]);
	if (!std::isfinite(first_x) || !std::isfinite(first_z)) {
		return false;
	}
	x0 = x1 = first_x;
	z0 = z1 = first_z;
	for (int k = 1; k < count; k++) {
		double px = double(pts[2 * k]);
		double pz = double(pts[2 * k + 1]);
		if (!std::isfinite(px) || !std::isfinite(pz)) {
			return false;
		}
		x0 = std::min(x0, px);
		z0 = std::min(z0, pz);
		x1 = std::max(x1, px);
		z1 = std::max(z1, pz);
	}
	x0 -= margin_m;
	z0 -= margin_m;
	x1 += margin_m;
	z1 += margin_m;
	return std::isfinite(x0) && std::isfinite(z0) && std::isfinite(x1) && std::isfinite(z1);
}

/// Deterministic point-in-polygon (even-odd ray cast + exact segment boundary inclusion).
inline bool point_in_polygon(double x, double z, const float *pts, int count) {
	if (pts == nullptr || count < 3 || !std::isfinite(x) || !std::isfinite(z)) {
		return false;
	}
	bool inside = false;
	double ax = double(pts[2 * (count - 1)]);
	double az = double(pts[2 * (count - 1) + 1]);
	if (!std::isfinite(ax) || !std::isfinite(az)) {
		return false;
	}
	for (int k = 0; k < count; k++) {
		double bx = double(pts[2 * k]);
		double bz = double(pts[2 * k + 1]);
		if (!std::isfinite(bx) || !std::isfinite(bz)) {
			return false;
		}
		// Check on-edge inclusion within 1e-6 m so rim samples are deterministic across platforms.
		double dx = bx - ax;
		double dz = bz - az;
		double len2 = dx * dx + dz * dz;
		if (len2 > 1e-12) {
			double t = std::clamp(((x - ax) * dx + (z - az) * dz) / len2, 0.0, 1.0);
			double ex = ax + dx * t - x;
			double ez = az + dz * t - z;
			if (ex * ex + ez * ez <= 1e-12) {
				return true;
			}
		}
		bool cond = (az > z) != (bz > z);
		if (cond) {
			double x_cross = ax + (z - az) * (bx - ax) / (bz - az);
			if (x < x_cross) {
				inside = !inside;
			}
		}
		ax = bx;
		az = bz;
	}
	return inside;
}

/// Stamps one hole polygon onto unpacked derive-grid mask `HM` (1 = hole, 0 = solid) over `r`.
inline void stamp_hole_polygon(
		const float *pts, int count, bool erase, const Grid &g, const Rect &r, uint8_t *HM) {
	if (HM == nullptr || pts == nullptr || count < 3 || r.empty() || g.w < 2 || g.h < 2 || g.sx <= 0.0 ||
			g.sz <= 0.0) {
		return;
	}
	double px0 = 0.0, pz0 = 0.0, px1 = 0.0, pz1 = 0.0;
	if (!hole_polygon_bounds(pts, count, 0.0, px0, pz0, px1, pz1)) {
		return;
	}
	// Reject polygons wholly outside the grid and clamp bounds before Grid::rect_world to prevent
	// signed 32-bit int overflow UB on huge finite vertex coordinates.
	const double gx0 = g.wx(0), gx1 = g.wx(g.w - 1);
	const double gz0 = g.wz(0), gz1 = g.wz(g.h - 1);
	if (px1 < gx0 || px0 > gx1 || pz1 < gz0 || pz0 > gz1) {
		return;
	}
	px0 = std::max(px0, gx0);
	px1 = std::min(px1, gx1);
	pz0 = std::max(pz0, gz0);
	pz1 = std::min(pz1, gz1);
	Rect b = g.rect_world(px0, pz0, px1, pz1).inter(r).clip(g.w, g.h);
	if (b.empty()) {
		return;
	}
	const uint8_t val = erase ? 0 : 1;
	for (int j = b.y0; j < b.y1; j++) {
		double wz = g.wz(j);
		uint8_t *row = HM + int64_t(j) * g.w;
		for (int i = b.x0; i < b.x1; i++) {
			if (point_in_polygon(g.wx(i), wz, pts, count)) {
				row[i] = val;
			}
		}
	}
}

/// Downsamples derive-grid `HM` (even samples (2a, 2b)) into packed 1-bit-per-doc-sample `out_bits`.
/// Returns the number of hole samples on the document grid (0 means no holes).
inline int64_t doc_downsample_hole_bits(
		const uint8_t *HM, int gw, int gh, std::vector<uint8_t> &out_bits) {
	if (HM == nullptr || gw < 2 || gh < 2) {
		out_bits.clear();
		return 0;
	}
	const int dw = (gw - 1) / 2 + 1;
	const int dh = (gh - 1) / 2 + 1;
	const int64_t n = int64_t(dw) * dh;
	out_bits.assign(size_t(HoleBitset::bytes_needed(n)), 0);
	int64_t holes = 0;
	for (int b = 0; b < dh; b++) {
		const int gj = 2 * b;
		if (gj >= gh) {
			break;
		}
		const uint8_t *row = HM + int64_t(gj) * gw;
		for (int a = 0; a < dw; a++) {
			const int gi = 2 * a;
			if (gi >= gw) {
				break;
			}
			if (row[gi] != 0) {
				HoleBitset::set(out_bits.data(), int64_t(b) * dw + a, true);
				holes++;
			}
		}
	}
	return holes;
}

/// Copies `heights[0..n)` to `out[0..n)`, replacing samples set in `hole_bits[0..byte_len)` with
/// quiet NaN for Jolt HeightMapShape3D hole masking.
inline void apply_nan_holes(
		const float *heights, const uint8_t *hole_bits, int64_t byte_len, int64_t n, float *out) {
	if (heights == nullptr || out == nullptr || n <= 0) {
		return;
	}
	const float qnan = std::numeric_limits<float>::quiet_NaN();
	for (int64_t i = 0; i < n; i++) {
		out[i] = HoleBitset::get_checked(hole_bits, byte_len, i) ? qnan : heights[i];
	}
}

} // namespace terra
