#include "water_bodies_core.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <map>

namespace ttwater {

namespace {

struct Group {
	CellRect cells;
	double top = -std::numeric_limits<double>::infinity();
};

inline void group_cell(std::map<int32_t, Group> &groups, int32_t key, double top, int32_t cx, int32_t cz) {
	auto it = groups.find(key);
	if (it == groups.end()) {
		Group g;
		g.cells = { cx, cz, cx + 1, cz + 1 };
		g.top = top;
		groups.emplace(key, g);
	} else {
		Group &g = it->second;
		if (cx < g.cells.x0) {
			g.cells.x0 = cx;
		}
		if (cz < g.cells.z0) {
			g.cells.z0 = cz;
		}
		if (cx + 1 > g.cells.x1) {
			g.cells.x1 = cx + 1;
		}
		if (cz + 1 > g.cells.z1) {
			g.cells.z1 = cz + 1;
		}
		if (top > g.top) {
			g.top = top;
		}
	}
}

inline int32_t clamp_i32(int32_t v, int32_t lo, int32_t hi) {
	return v < lo ? lo : (v > hi ? hi : v);
}

inline bool clip_tile_cells(
		int32_t grid_w,
		int32_t grid_h,
		int32_t tile_x,
		int32_t tile_z,
		int32_t tile_size,
		int32_t &cx0,
		int32_t &cz0,
		int32_t &cx1,
		int32_t &cz1) {
	if (grid_w < 2 || grid_h < 2 || tile_size < 1) {
		return false;
	}
	const int32_t cells_w = grid_w - 1;
	const int32_t cells_h = grid_h - 1;
	const int64_t tx0 = static_cast<int64_t>(tile_x) * static_cast<int64_t>(tile_size);
	const int64_t tz0 = static_cast<int64_t>(tile_z) * static_cast<int64_t>(tile_size);
	const int64_t tx1 = tx0 + static_cast<int64_t>(tile_size);
	const int64_t tz1 = tz0 + static_cast<int64_t>(tile_size);
	if (tx1 <= 0 || tz1 <= 0 || tx0 >= cells_w || tz0 >= cells_h) {
		return false;
	}
	cx0 = static_cast<int32_t>(tx0 < 0 ? 0 : tx0);
	cz0 = static_cast<int32_t>(tz0 < 0 ? 0 : tz0);
	cx1 = static_cast<int32_t>(tx1 > cells_w ? cells_w : tx1);
	cz1 = static_cast<int32_t>(tz1 > cells_h ? cells_h : tz1);
	return cx1 > cx0 && cz1 > cz0;
}

} // namespace

bool tile_has_wet_sample(
		const float *h,
		const float *wl,
		int32_t grid_w,
		int32_t grid_h,
		int32_t tile_x,
		int32_t tile_z,
		int32_t tile_size) {
	if (h == nullptr || wl == nullptr) {
		return false;
	}
	int32_t cx0 = 0, cz0 = 0, cx1 = 0, cz1 = 0;
	if (!clip_tile_cells(grid_w, grid_h, tile_x, tile_z, tile_size, cx0, cz0, cx1, cz1)) {
		return false;
	}
	// A cell is wet only when all 4 of its corners satisfy wl > h; if no sample in the inclusive
	// corner range [cx0..cx1] x [cz0..cz1] has wl > h, zero cells in this tile can be wet.
	for (int32_t z = cz0; z <= cz1; ++z) {
		const int64_t row = static_cast<int64_t>(z) * static_cast<int64_t>(grid_w);
		for (int32_t x = cx0; x <= cx1; ++x) {
			const int64_t i = row + x;
			if (wl[i] > h[i]) {
				return true;
			}
		}
	}
	return false;
}

TileCut cut_tile(
		const float *h,
		const float *wl,
		int32_t grid_w,
		int32_t grid_h,
		double origin_x,
		double origin_z,
		double step_x,
		double step_z,
		int32_t tile_x,
		int32_t tile_z,
		int32_t tile_size) {
	TileCut out;
	if (h == nullptr || wl == nullptr) {
		return out;
	}
	int32_t cx0 = 0, cz0 = 0, cx1 = 0, cz1 = 0;
	if (!clip_tile_cells(grid_w, grid_h, tile_x, tile_z, tile_size, cx0, cz0, cx1, cz1)) {
		return out;
	}
	if (!tile_has_wet_sample(h, wl, grid_w, grid_h, tile_x, tile_z, tile_size)) {
		return out;
	}

	const int32_t w = cx1 - cx0;
	const int32_t d = cz1 - cz0;
	const size_t area = static_cast<size_t>(w) * static_cast<size_t>(d);
	std::vector<int32_t> keys(area, NO_KEY);
	std::vector<float> tops(area, 0.0f);
	std::vector<uint8_t> sloped(area, 0);

	for (int32_t z = cz0; z < cz1; ++z) {
		const int64_t r0 = static_cast<int64_t>(z) * static_cast<int64_t>(grid_w);
		const int64_t r1 = r0 + static_cast<int64_t>(grid_w);
		const double z0_w = origin_z + static_cast<double>(z) * step_z;
		const double z1_w = z0_w + step_z;
		const float z0_f = static_cast<float>(z0_w);
		const float z1_f = static_cast<float>(z1_w);
		const size_t local_row = static_cast<size_t>(z - cz0) * static_cast<size_t>(w);

		for (int32_t x = cx0; x < cx1; ++x) {
			const int64_t a = r0 + x;
			const int64_t c = r1 + x;
			const double la = static_cast<double>(wl[a]);
			const double lb = static_cast<double>(wl[a + 1]);
			const double lc = static_cast<double>(wl[c]);
			const double ld = static_cast<double>(wl[c + 1]);
			if (!(la > static_cast<double>(h[a]) && lb > static_cast<double>(h[a + 1]) &&
						lc > static_cast<double>(h[c]) && ld > static_cast<double>(h[c + 1]))) {
				continue;
			}
			const double x0_w = origin_x + static_cast<double>(x) * step_x;
			const double x1_w = x0_w + step_x;
			const float x0_f = static_cast<float>(x0_w);
			const float x1_f = static_cast<float>(x1_w);
			const Vec3f pa{ x0_f, static_cast<float>(la), z0_f };
			const Vec3f pb{ x1_f, static_cast<float>(lb), z0_f };
			const Vec3f pc{ x0_f, static_cast<float>(lc), z1_f };
			const Vec3f pd{ x1_f, static_cast<float>(ld), z1_f };
			out.faces.push_back(pa);
			out.faces.push_back(pb);
			out.faces.push_back(pc);
			out.faces.push_back(pb);
			out.faces.push_back(pd);
			out.faces.push_back(pc);

			const double top = std::max(std::max(la, lb), std::max(lc, ld));
			const double lo = std::min(std::min(la, lb), std::min(lc, ld));
			const double span = top - lo;
			const size_t i = local_row + static_cast<size_t>(x - cx0);
			keys[i] = static_cast<int32_t>(std::llround(top / LEVEL_STEP_M));
			tops[i] = static_cast<float>(top);
			sloped[i] = (span > SLOPE_EPS_M && span < SLOPE_MAX_M) ? 1 : 0;
		}
	}

	if (out.faces.empty()) {
		return out;
	}

	// Exact port of TerraWaterBodies._zones_of:
	// 1) 4-connected sloped runs with >= 2 distinct level keys form stepped ramp zones;
	//    single-key sloped runs fall back into the flat zones.
	std::vector<int32_t> ramp(area, -1);
	std::vector<std::map<int32_t, Group>> ramps;
	std::vector<int32_t> run;
	const int32_t area_i = static_cast<int32_t>(area);

	for (int32_t i = 0; i < area_i; ++i) {
		if (sloped[i] == 0 || ramp[i] != -1) {
			continue;
		}
		const int32_t ramp_id = static_cast<int32_t>(ramps.size());
		run.clear();
		run.push_back(i);
		ramp[i] = ramp_id;
		size_t head = 0;
		std::map<int32_t, Group> levels;

		while (head < run.size()) {
			const int32_t j = run[head++];
			const int32_t lx = j % w;
			const int32_t lz = j / w;
			group_cell(levels, keys[j], static_cast<double>(tops[j]), cx0 + lx, cz0 + lz);
			const int32_t nbs[4] = {
				j - w,
				j + w,
				lx > 0 ? j - 1 : -1,
				lx < w - 1 ? j + 1 : -1,
			};
			for (int32_t nb : nbs) {
				if (nb >= 0 && nb < area_i && sloped[nb] == 1 && ramp[nb] == -1) {
					ramp[nb] = ramp_id;
					run.push_back(nb);
				}
			}
		}

		if (levels.size() < 2) {
			for (int32_t j : run) {
				ramp[j] = -2;
			}
		}
		ramps.push_back(std::move(levels));
	}

	// 2) Flat cells (every wet cell not belonging to a multi-key ramp).
	std::map<int32_t, Group> flat;
	for (int32_t i = 0; i < area_i; ++i) {
		if (keys[i] != NO_KEY && ramp[i] < 0) {
			group_cell(flat, keys[i], static_cast<double>(tops[i]), cx0 + (i % w), cz0 + (i / w));
		}
	}

	// 3) Emit sorted flat zones first, then multi-key ramps in discovery order with sorted steps.
	for (const auto &kv : flat) {
		ZoneSpec spec;
		spec.level = kv.second.top;
		spec.cells = kv.second.cells;
		out.zones.push_back(std::move(spec));
	}

	for (const auto &levels : ramps) {
		if (levels.size() < 2) {
			continue;
		}
		ZoneSpec spec;
		bool first = true;
		double top = -std::numeric_limits<double>::infinity();
		CellRect bound{};
		spec.steps.reserve(levels.size());
		for (const auto &kv : levels) {
			const Group &g = kv.second;
			spec.steps.push_back({ g.top, g.cells });
			if (first) {
				bound = g.cells;
				first = false;
			} else {
				if (g.cells.x0 < bound.x0) {
					bound.x0 = g.cells.x0;
				}
				if (g.cells.z0 < bound.z0) {
					bound.z0 = g.cells.z0;
				}
				if (g.cells.x1 > bound.x1) {
					bound.x1 = g.cells.x1;
				}
				if (g.cells.z1 > bound.z1) {
					bound.z1 = g.cells.z1;
				}
			}
			if (g.top > top) {
				top = g.top;
			}
		}
		spec.level = top;
		spec.cells = bound;
		out.zones.push_back(std::move(spec));
	}

	return out;
}

uint16_t float_to_half(float value) {
	if (std::isnan(value)) {
		return 0u;
	}
	// Clamp to finite binary16 max so no Inf/NaN ever lands in GPU RGBA16F layers.
	constexpr float HALF_MAX = 65504.0f;
	if (value > HALF_MAX) {
		value = HALF_MAX;
	} else if (value < -HALF_MAX) {
		value = -HALF_MAX;
	}
	uint32_t bits = 0;
	std::memcpy(&bits, &value, sizeof(bits));
	const uint32_t sign = (bits >> 16) & 0x8000u;
	const int32_t exp = static_cast<int32_t>((bits >> 23) & 0xFFu) - 127;
	uint32_t mant = bits & 0x007FFFFFu;

	if (exp < -24) {
		return static_cast<uint16_t>(sign);
	}
	if (exp < -14) {
		// Subnormal binary16.
		mant |= 0x00800000u;
		const uint32_t shift = static_cast<uint32_t>(-14 - exp);
		const uint32_t half_mant = mant >> (shift + 13);
		const uint32_t rem_mask = (1u << (shift + 13)) - 1u;
		const uint32_t rem = mant & rem_mask;
		const uint32_t halfway = 1u << (shift + 12);
		uint32_t rounded = half_mant;
		if (rem > halfway || (rem == halfway && (half_mant & 1u) != 0u)) {
			rounded += 1u;
		}
		return static_cast<uint16_t>(sign | rounded);
	}
	if (exp > 15) {
		return static_cast<uint16_t>(sign | 0x7BFFu);
	}
	uint32_t half_exp = static_cast<uint32_t>(exp + 15);
	uint32_t half_mant = mant >> 13;
	const uint32_t rem = mant & 0x1FFFu;
	if (rem > 0x1000u || (rem == 0x1000u && (half_mant & 1u) != 0u)) {
		half_mant += 1u;
		if (half_mant == 0x0400u) {
			half_mant = 0u;
			half_exp += 1u;
			if (half_exp >= 31u) {
				return static_cast<uint16_t>(sign | 0x7BFFu);
			}
		}
	}
	return static_cast<uint16_t>(sign | (half_exp << 10) | half_mant);
}

float half_to_float(uint16_t bits) {
	const uint32_t sign = static_cast<uint32_t>(bits & 0x8000u) << 16;
	const uint32_t exp = (bits >> 10) & 0x1Fu;
	uint32_t mant = bits & 0x03FFu;
	uint32_t fbits = 0;

	if (exp == 0u) {
		if (mant == 0u) {
			fbits = sign;
		} else {
			// Subnormal -> normalize.
			int32_t e = -14;
			while ((mant & 0x0400u) == 0u) {
				mant <<= 1;
				--e;
			}
			mant &= 0x03FFu;
			fbits = sign | (static_cast<uint32_t>(e + 127) << 23) | (mant << 13);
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

WaterTilePack pack_water_tile_rgba16f(
		const WaterFieldView &view,
		int32_t tile_x,
		int32_t tile_z,
		int32_t tile_size,
		int32_t pad) {
	WaterTilePack out;
	if (view.nx < 1 || view.nz < 1 || tile_size < 1 || pad < 0 ||
			view.w == nullptr || view.ew == nullptr || view.depth == nullptr ||
			view.ground == nullptr || view.energy == nullptr || view.shore == nullptr ||
			view.steep == nullptr || view.flow_u == nullptr || view.foot == nullptr) {
		return out;
	}

	const int32_t layer = tile_size + 2 * pad;
	const int32_t gx_origin = tile_x * tile_size - pad;
	const int32_t gz_origin = tile_z * tile_size - pad;
	const float dry_sentinel = -std::numeric_limits<float>::infinity();
	const float shore_dry_thresh = -view.shore_far + 1.0e-3f;
	const double flow_thresh = static_cast<double>(view.no_flow_u) * 0.5;
	const double foot_thresh = static_cast<double>(view.no_foot) * 0.5;

	bool active = false;
	bool has_fall_u = false;
	double fall_u_min = std::numeric_limits<double>::infinity();
	double fall_u_max = -std::numeric_limits<double>::infinity();
	bool has_any_u = false;
	double any_u_min = std::numeric_limits<double>::infinity();
	double any_u_max = -std::numeric_limits<double>::infinity();

	for (int32_t lz = 0; lz < layer; ++lz) {
		const int32_t gz = clamp_i32(gz_origin + lz, 0, view.nz - 1);
		const int64_t row = static_cast<int64_t>(gz) * static_cast<int64_t>(view.nx);
		for (int32_t lx = 0; lx < layer; ++lx) {
			const int32_t gx = clamp_i32(gx_origin + lx, 0, view.nx - 1);
			const int64_t idx = row + gx;
			const bool has_w = view.w[idx] != dry_sentinel;
			const double u = static_cast<double>(view.flow_u[idx]);
			const double ft = static_cast<double>(view.foot[idx]);
			const bool valid_u = u > flow_thresh;
			const bool valid_ft = ft < foot_thresh;

			if (has_w || view.depth[idx] > view.depth_floor ||
					view.shore[idx] > shore_dry_thresh || view.energy[idx] > 0.0f ||
					view.steep[idx] > 0.0f || valid_u || valid_ft) {
				active = true;
			}
			if (valid_u) {
				has_any_u = true;
				if (u < any_u_min) {
					any_u_min = u;
				}
				if (u > any_u_max) {
					any_u_max = u;
				}
				if (valid_ft || view.steep[idx] > 0.01f) {
					has_fall_u = true;
					if (u < fall_u_min) {
						fall_u_min = u;
					}
					if (u > fall_u_max) {
						fall_u_max = u;
					}
				}
			}
		}
	}

	if (!active) {
		return out;
	}

	double u_base_d = 0.0;
	if (has_fall_u) {
		u_base_d = std::floor(0.5 * (fall_u_min + fall_u_max));
	} else if (has_any_u) {
		u_base_d = std::floor(0.5 * (any_u_min + any_u_max));
	}

	out.active = true;
	out.u_base = static_cast<float>(u_base_d);
	const size_t total = static_cast<size_t>(layer) * static_cast<size_t>(layer) * 4u;
	out.a.resize(total);
	out.b.resize(total);

	const uint16_t h_zero = 0u;
	const uint16_t h_one = float_to_half(1.0f);
	const double depth_floor_d = static_cast<double>(view.depth_floor);

	size_t dst = 0;
	for (int32_t lz = 0; lz < layer; ++lz) {
		const int32_t gz = clamp_i32(gz_origin + lz, 0, view.nz - 1);
		const int64_t row = static_cast<int64_t>(gz) * static_cast<int64_t>(view.nx);
		for (int32_t lx = 0; lx < layer; ++lx) {
			const int32_t gx = clamp_i32(gx_origin + lx, 0, view.nx - 1);
			const int64_t idx = row + gx;
			double d = static_cast<double>(view.depth[idx]);
			if (view.w[idx] != dry_sentinel) {
				d = static_cast<double>(view.ew[idx]) - static_cast<double>(view.ground[idx]);
			}
			if (d < depth_floor_d) {
				d = depth_floor_d;
			}
			out.a[dst + 0] = float_to_half(static_cast<float>(d));
			out.a[dst + 1] = float_to_half(view.energy[idx]);
			out.a[dst + 2] = float_to_half(view.shore[idx]);
			out.a[dst + 3] = float_to_half(view.steep[idx]);

			const double u = static_cast<double>(view.flow_u[idx]);
			if (u > flow_thresh) {
				out.b[dst + 0] = float_to_half(static_cast<float>(u - u_base_d));
				out.b[dst + 1] = h_one;
			} else {
				out.b[dst + 0] = h_zero;
				out.b[dst + 1] = h_zero;
			}

			const double ft = static_cast<double>(view.foot[idx]);
			if (ft < foot_thresh) {
				out.b[dst + 2] = float_to_half(static_cast<float>(ft));
				out.b[dst + 3] = h_one;
			} else {
				out.b[dst + 2] = h_zero;
				out.b[dst + 3] = h_zero;
			}
			dst += 4;
		}
	}

	return out;
}

std::vector<uint16_t> pack_arrival_tile_rgba16f(
		const float *arr_data,
		int32_t nx,
		int32_t nz,
		int32_t tile_x,
		int32_t tile_z,
		double base_t,
		float none_t,
		int32_t tile_size,
		int32_t pad) {
	std::vector<uint16_t> out;
	if (arr_data == nullptr || nx < 1 || nz < 1 || tile_size < 1 || pad < 0) {
		return out;
	}
	const int32_t layer = tile_size + 2 * pad;
	const int32_t gx_origin = tile_x * tile_size - pad;
	const int32_t gz_origin = tile_z * tile_size - pad;
	const double none_thresh = static_cast<double>(none_t) * 0.5;
	const uint16_t h_zero = 0u;
	const uint16_t h_none_g = float_to_half(-1024.0f);

	out.resize(static_cast<size_t>(layer) * static_cast<size_t>(layer) * 4u);
	size_t dst = 0;
	for (int32_t lz = 0; lz < layer; ++lz) {
		const int32_t gz = clamp_i32(gz_origin + lz, 0, nz - 1);
		const int64_t row = static_cast<int64_t>(gz) * static_cast<int64_t>(nx);
		for (int32_t lx = 0; lx < layer; ++lx) {
			const int32_t gx = clamp_i32(gx_origin + lx, 0, nx - 1);
			const int64_t idx = (row + gx) * 2;
			const float rise = arr_data[idx];
			const float start = arr_data[idx + 1];
			if (static_cast<double>(start) <= none_thresh) {
				out[dst + 0] = h_zero;
				out[dst + 1] = h_none_g;
				out[dst + 2] = h_zero;
				out[dst + 3] = h_zero;
			} else {
				const double rel = static_cast<double>(start) - base_t;
				const double fl = std::floor(rel);
				const double fr = rel - fl;
				out[dst + 0] = float_to_half(rise);
				out[dst + 1] = float_to_half(static_cast<float>(fl));
				out[dst + 2] = float_to_half(static_cast<float>(fr));
				out[dst + 3] = h_zero;
			}
			dst += 4;
		}
	}
	return out;
}

} // namespace ttwater
