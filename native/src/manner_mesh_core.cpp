// Pure C++17 core geometry pipeline for PainterMannerMesh (see manner_mesh_core.h).
// Zero godot_cpp / gdextension_interface includes; compiled with -ffp-contract=off.
#include "manner_mesh_core.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <unordered_map>
#include <unordered_set>
#include <utility>

namespace ttmanner {

namespace {

constexpr double PI_D = 3.1415926535897932384626433833;
constexpr double TAU_D = 6.2831853071795864769252867666;
constexpr uint64_t PCG_DEFAULT_INC_64 = 1442695040888963407ULL;
constexpr int MAX_CUT_DEPTH = 16;
constexpr int32_t MAX_FRINGE_TEETH_PER_EDGE = 4096;
constexpr double MAX_COORD_M = 1e6;

inline bool is_finite_v3(const Vec3f &v) {
	return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z);
}

inline bool is_finite_opts(const FieldOpts &opts) {
	return std::isfinite(opts.amp) && is_finite_v3(opts.phase) && std::isfinite(opts.foot) &&
			std::isfinite(opts.eave) && std::isfinite(opts.hand) && is_finite_v3(opts.center) &&
			is_finite_v3(opts.axis) && std::isfinite(opts.half.x) && std::isfinite(opts.half.y) &&
			std::isfinite(opts.top) && is_finite_v3(opts.door_dir);
}

inline int32_t safe_grid_coord(double v) {
	if (!std::isfinite(v)) {
		return 0;
	}
	double scaled = v * 20.0;
	if (scaled < -20000000.0) {
		scaled = -20000000.0;
	} else if (scaled > 20000000.0) {
		scaled = 20000000.0;
	}
	return (int32_t)std::llround(scaled);
}

inline double g_min(double a, double b) {
	return a < b ? a : b;
}

inline double g_max(double a, double b) {
	return a > b ? a : b;
}

inline double g_clamp(double v, double lo, double hi) {
	return v < lo ? lo : (v > hi ? hi : v);
}

inline double g_lerp(double a, double b, double t) {
	return a + (b - a) * t;
}

inline bool g_is_equal_approx(double a, double b) {
	if (a == b) {
		return true;
	}
	double tol = 0.00001 * std::fabs(a);
	if (tol < 0.00001) {
		tol = 0.00001;
	}
	return std::fabs(a - b) < tol;
}

inline double g_smoothstep(double from, double to, double s) {
	if (g_is_equal_approx(from, to)) {
		if (from <= to) {
			return s <= from ? 0.0 : 1.0;
		}
		return s <= to ? 1.0 : 0.0;
	}
	double x = g_clamp((s - from) / (to - from), 0.0, 1.0);
	return x * x * (3.0 - 2.0 * x);
}

inline double g_fposmod(double x, double y) {
	double value = std::fmod(x, y);
	if ((value < 0.0 && y > 0.0) || (value > 0.0 && y < 0.0)) {
		value += y;
	}
	value += 0.0;
	return value;
}

inline Vec3f v3_add(const Vec3f &a, const Vec3f &b) {
	return { a.x + b.x, a.y + b.y, a.z + b.z };
}

inline Vec3f v3_sub(const Vec3f &a, const Vec3f &b) {
	return { a.x - b.x, a.y - b.y, a.z - b.z };
}

inline Vec3f v3_mul(const Vec3f &a, float s) {
	return { a.x * s, a.y * s, a.z * s };
}

inline float v3_dot(const Vec3f &a, const Vec3f &b) {
	return a.x * b.x + a.y * b.y + a.z * b.z;
}

inline Vec3f v3_cross(const Vec3f &a, const Vec3f &b) {
	return {
		a.y * b.z - a.z * b.y,
		a.z * b.x - a.x * b.z,
		a.x * b.y - a.y * b.x,
	};
}

inline float v3_len_sq(const Vec3f &a) {
	return a.x * a.x + a.y * a.y + a.z * a.z;
}

inline float v3_len(const Vec3f &a) {
	return std::sqrt(v3_len_sq(a));
}

inline Vec3f v3_norm(const Vec3f &a) {
	float l2 = v3_len_sq(a);
	if (l2 == 0.0f) {
		return { 0.0f, 0.0f, 0.0f };
	}
	float l = std::sqrt(l2);
	return { a.x / l, a.y / l, a.z / l };
}

inline float v3_dist_sq(const Vec3f &a, const Vec3f &b) {
	Vec3f d = v3_sub(b, a);
	return v3_len_sq(d);
}

inline Vec3f v3_lerp(const Vec3f &a, const Vec3f &b, float t) {
	return {
		a.x + (b.x - a.x) * t,
		a.y + (b.y - a.y) * t,
		a.z + (b.z - a.z) * t,
	};
}

inline bool v3_is_zero(const Vec3f &a) {
	return a.x == 0.0f && a.y == 0.0f && a.z == 0.0f;
}

inline Vec2f v2_add(const Vec2f &a, const Vec2f &b) {
	return { a.x + b.x, a.y + b.y };
}

inline Vec2f v2_sub(const Vec2f &a, const Vec2f &b) {
	return { a.x - b.x, a.y - b.y };
}

inline Vec2f v2_mul(const Vec2f &a, float s) {
	return { a.x * s, a.y * s };
}

inline float v2_dot(const Vec2f &a, const Vec2f &b) {
	return a.x * b.x + a.y * b.y;
}

inline float v2_len_sq(const Vec2f &a) {
	return a.x * a.x + a.y * a.y;
}

inline float v2_len(const Vec2f &a) {
	return std::sqrt(v2_len_sq(a));
}

inline float v2_dist_sq(const Vec2f &a, const Vec2f &b) {
	Vec2f d = v2_sub(b, a);
	return v2_len_sq(d);
}

inline Color4f c4_lerp(const Color4f &a, const Color4f &b, float t) {
	return {
		a.r + (b.r - a.r) * t,
		a.g + (b.g - a.g) * t,
		a.b + (b.b - a.b) * t,
		a.a + (b.a - a.a) * t,
	};
}

inline bool is_cut_code(int32_t code) {
	return code == CODE_ROOF || code == CODE_GABLE || code == CODE_RIDGE;
}

/// Exact port of Godot 4's RandomNumberGenerator (RandomPCG / pcg32).
struct GodotPcg {
	uint64_t state = 0;
	uint64_t inc = 0;

	void seed(uint64_t p_seed) {
		state = 0;
		inc = (PCG_DEFAULT_INC_64 << 1u) | 1u;
		next_u32();
		state += p_seed;
		next_u32();
	}

	uint32_t next_u32() {
		uint64_t oldstate = state;
		state = oldstate * 6364136223846793005ULL + (inc | 1u);
		uint32_t xorshifted = (uint32_t)(((oldstate >> 18u) ^ oldstate) >> 27u);
		uint32_t rot = (uint32_t)(oldstate >> 59u);
		return (xorshifted >> rot) | (xorshifted << ((0u - rot) & 31u));
	}

	static int clz32(uint32_t x) {
		int n = 0;
		if ((x & 0xFFFF0000u) == 0) {
			n += 16;
			x <<= 16;
		}
		if ((x & 0xFF000000u) == 0) {
			n += 8;
			x <<= 8;
		}
		if ((x & 0xF0000000u) == 0) {
			n += 4;
			x <<= 4;
		}
		if ((x & 0xC0000000u) == 0) {
			n += 2;
			x <<= 2;
		}
		if ((x & 0x80000000u) == 0) {
			n += 1;
		}
		return n;
	}

	float randf() {
		uint32_t proto = next_u32();
		if (proto == 0u) {
			return 0.0f;
		}
		int shift = -32 - clz32(proto);
		return std::ldexp((float)(next_u32() | 0x80000001u), shift);
	}

	float randf_range(float from, float to) {
		return randf() * (to - from) + from;
	}
};

inline double profile_arc(const Vec2f &q, const Vec3f *pts, int32_t offset, int32_t count) {
	double best_d2 = std::numeric_limits<double>::infinity();
	double best_s = 0.0;
	for (int32_t i = 0; i < count - 1; ++i) {
		const Vec3f &a3 = pts[offset + i];
		const Vec3f &b3 = pts[offset + i + 1];
		Vec2f a{ a3.x, a3.y };
		Vec2f b{ b3.x, b3.y };
		Vec2f ab = v2_sub(b, a);
		double len2 = (double)v2_len_sq(ab);
		double t = len2 > 1e-9 ? g_clamp((double)v2_dot(v2_sub(q, a), ab) / len2, 0.0, 1.0) : 0.0;
		Vec2f proj = v2_add(a, v2_mul(ab, (float)t));
		double d2 = (double)v2_dist_sq(q, proj);
		if (d2 < best_d2) {
			best_d2 = d2;
			best_s = g_lerp((double)a3.z, (double)b3.z, t);
		}
	}
	return best_s;
}

inline int32_t piece_code_from_table(const std::vector<float> &pieces, int32_t pid) {
	if (pid <= 0) {
		return CODE_NONE;
	}
	size_t off = (size_t)(pid - 1) * (size_t)FLOATS_PER_PIECE + 2u;
	if (off >= pieces.size()) {
		return CODE_NONE;
	}
	return (int32_t)std::floor((double)pieces[off] + 0.01);
}

inline void pack_record_into(std::vector<float> &pieces, const RecordSpec &r) {
	double code_int = std::floor((double)r.code_f + 0.01);
	double course_m = g_max((double)r.code_f - code_int, 0.0);
	double taper = std::floor((double)r.accent_f) / 16.0;
	double wrap_u = (r.frame_kind == FRAME_CYLINDRICAL || r.frame_kind == FRAME_CONICAL) ? 1.0 : 0.0;
	float ul = (float)(wrap_u > 0.5 ? -r.u_len : r.u_len);
	pieces.push_back(ul);
	pieces.push_back((float)r.v_len);
	pieces.push_back(r.code_f);
	pieces.push_back(r.accent_f);
	pieces.push_back((float)course_m);
	pieces.push_back((float)taper);
	pieces.push_back((float)r.frame_kind);
	pieces.push_back((float)wrap_u);
}

inline void pack_raw_into(
		std::vector<float> &pieces,
		float u_len,
		float v_len,
		float code,
		float accent) {
	pieces.push_back(u_len);
	pieces.push_back(v_len);
	pieces.push_back(code);
	pieces.push_back(accent);
	pieces.push_back(0.0f);
	pieces.push_back(0.0f);
	pieces.push_back(0.0f);
	pieces.push_back(0.0f);
}

struct GrowBuf {
	std::vector<Vec3f> pos;
	std::vector<Vec3f> nor;
	std::vector<Color4f> col;
	std::vector<Vec2f> uv;
	std::vector<Vec2f> uv2;
	std::vector<float> cus; // 4 per vertex
	std::vector<float> ledge; // 1 per vertex
	std::vector<float> pieces; // 8 per 1-based piece_id
	std::vector<int32_t> rec_idx; // -1 if none
	std::vector<int32_t> rec_to_pid; // size = record_count, 0 if unassigned
	std::vector<int32_t> fringe_pid_for_rec; // size = record_count, 0 if unassigned

	const RecordSpec *records = nullptr;
	int32_t record_count = 0;
	const Vec3f *profile_pts = nullptr;
	int32_t profile_pt_count = 0;
	const HoleRect *holes = nullptr;
	int32_t hole_count = 0;

	int32_t ensure_piece(int32_t ri) {
		int32_t pid = rec_to_pid[(size_t)ri];
		if (pid > 0) {
			return pid;
		}
		pack_record_into(pieces, records[ri]);
		pid = (int32_t)(pieces.size() / (size_t)FLOATS_PER_PIECE);
		rec_to_pid[(size_t)ri] = pid;
		return pid;
	}

	int32_t ensure_fringe_piece(int32_t ri) {
		int32_t pid = fringe_pid_for_rec[(size_t)ri];
		if (pid > 0) {
			return pid;
		}
		const RecordSpec &r = records[ri];
		float frac = (float)((double)r.accent_f - std::floor((double)r.accent_f));
		pack_raw_into(pieces, (float)r.u_len, (float)r.v_len, (float)CODE_FRINGE, frac);
		pid = (int32_t)(pieces.size() / (size_t)FLOATS_PER_PIECE);
		fringe_pid_for_rec[(size_t)ri] = pid;
		return pid;
	}

	int32_t add(
			const Vec3f &p,
			const Vec3f &n,
			const Color4f &c,
			int32_t ri,
			float width = 0.0f,
			const Vec2f &uv_in = { 0.0f, 0.0f }) {
		pos.push_back(p);
		nor.push_back(n);
		col.push_back(c);
		uv.push_back(uv_in);
		ledge.push_back(width);
		rec_idx.push_back(ri);
		if (ri < 0 || ri >= record_count) {
			uv2.push_back({ 0.0f, 0.0f });
			cus.push_back(0.0f);
			cus.push_back(0.0f);
			cus.push_back(0.0f);
			cus.push_back(0.0f);
		} else {
			const RecordSpec &r = records[ri];
			Vec2f fuv = frame_uv(p, r, profile_pts, profile_pt_count);
			uv2.push_back(fuv);
			int32_t pid = ensure_piece(ri);
			double wsd = wash_edge_sd(fuv, r, holes, hole_count);
			double cav = vertex_cavity(n, fuv, wsd, r);
			double floor_flag = (double)r.floor_num + (r.frame_kind >= FRAME_CONICAL ? 0.5 : 0.0);
			cus.push_back((float)pid);
			cus.push_back((float)cav);
			cus.push_back((float)wsd);
			cus.push_back((float)floor_flag);
		}
		return (int32_t)pos.size() - 1;
	}

	int32_t dup_uv2(int32_t k, const Vec2f &new_uv2) {
		pos.push_back(pos[(size_t)k]);
		nor.push_back(nor[(size_t)k]);
		col.push_back(col[(size_t)k]);
		uv.push_back(uv[(size_t)k]);
		uv2.push_back(new_uv2);
		ledge.push_back(ledge[(size_t)k]);
		size_t ck = (size_t)k * 4u;
		cus.push_back(cus[ck]);
		cus.push_back(cus[ck + 1u]);
		cus.push_back(cus[ck + 2u]);
		cus.push_back(cus[ck + 3u]);
		rec_idx.push_back(rec_idx[(size_t)k]);
		return (int32_t)pos.size() - 1;
	}

	int32_t code(int32_t k) const {
		return piece_code_from_table(pieces, (int32_t)cus[(size_t)k * 4u]);
	}

	int32_t mid(int32_t a, int32_t b, std::unordered_map<uint64_t, int32_t> &mids) {
		int32_t lo = a < b ? a : b;
		int32_t hi = a < b ? b : a;
		uint64_t key = ((uint64_t)(uint32_t)lo << 32) | (uint64_t)(uint32_t)hi;
		auto it = mids.find(key);
		if (it != mids.end()) {
			return it->second;
		}
		pos.push_back(v3_mul(v3_add(pos[(size_t)a], pos[(size_t)b]), 0.5f));
		nor.push_back(v3_norm(v3_add(nor[(size_t)a], nor[(size_t)b])));
		col.push_back(c4_lerp(col[(size_t)a], col[(size_t)b], 0.5f));
		uv.push_back(v2_mul(v2_add(uv[(size_t)a], uv[(size_t)b]), 0.5f));
		uv2.push_back(v2_mul(v2_add(uv2[(size_t)a], uv2[(size_t)b]), 0.5f));
		ledge.push_back((ledge[(size_t)a] + ledge[(size_t)b]) * 0.5f);
		size_t ca = (size_t)a * 4u;
		size_t cb = (size_t)b * 4u;
		cus.push_back(cus[ca]);
		cus.push_back((cus[ca + 1u] + cus[cb + 1u]) * 0.5f);
		cus.push_back((cus[ca + 2u] + cus[cb + 2u]) * 0.5f);
		cus.push_back(cus[ca + 3u]);
		rec_idx.push_back(rec_idx[(size_t)a]);
		int32_t ni = (int32_t)pos.size() - 1;
		mids.emplace(key, ni);
		return ni;
	}
};

struct WallT {
	int32_t v = 0;
	int32_t a = 0;
	int32_t b = 0;
	double s = 0.0;
};

inline uint64_t pack_i32_pair(int32_t x, int32_t y) {
	return ((uint64_t)(uint32_t)x << 32) | (uint64_t)(uint32_t)y;
}

static std::vector<int32_t> unwrap_cylindrical_seams(
		GrowBuf &m,
		const std::vector<int32_t> &index,
		std::vector<std::pair<int32_t, int32_t>> &seam_dups_out) {
	bool has_wrap = false;
	for (int32_t ri : m.rec_idx) {
		if (ri >= 0 && ri < m.record_count) {
			int32_t fk = m.records[ri].frame_kind;
			if (fk == FRAME_CYLINDRICAL || fk == FRAME_CONICAL) {
				has_wrap = true;
				break;
			}
		}
	}
	if (!has_wrap) {
		return index;
	}
	std::vector<int32_t> out = index;
	std::unordered_map<int32_t, int32_t> split_cache;
	std::unordered_map<int32_t, int32_t> dup_to_src;
	size_t tri_limit = out.size() >= 3 ? out.size() - 2 : 0;
	for (size_t t = 0; t < tri_limit; t += 3) {
		int32_t ids[3] = { out[t], out[t + 1], out[t + 2] };
		int32_t ri = m.rec_idx[(size_t)ids[0]];
		if (ri < 0 || ri >= m.record_count) {
			continue;
		}
		const RecordSpec &r = m.records[ri];
		if (r.frame_kind != FRAME_CYLINDRICAL && r.frame_kind != FRAME_CONICAL) {
			continue;
		}
		double u_len = (double)r.u_len;
		if (u_len <= 0.01) {
			continue;
		}
		if (r.frame_kind == FRAME_CONICAL) {
			const Vec3f &base = r.base;
			for (int j = 0; j < 3; ++j) {
				int32_t vi = ids[j];
				Vec2f dp{ m.pos[(size_t)vi].x - base.x, m.pos[(size_t)vi].z - base.z };
				if ((double)v2_len(dp) < 0.01) {
					double ua = (double)m.uv2[(size_t)ids[(j + 1) % 3]].x;
					double ub = (double)m.uv2[(size_t)ids[(j + 2) % 3]].x;
					if (std::fabs(ua - ub) > u_len * 0.5) {
						if (ua < ub) {
							ua += u_len;
						} else {
							ub += u_len;
						}
					}
					int32_t dup = m.dup_uv2(vi, { (float)((ua + ub) * 0.5), m.uv2[(size_t)vi].y });
					dup_to_src[dup] = vi;
					seam_dups_out.emplace_back(dup, vi);
					out[t + (size_t)j] = dup;
					ids[j] = dup;
				}
			}
		}
		double u0 = (double)m.uv2[(size_t)ids[0]].x;
		double u1 = (double)m.uv2[(size_t)ids[1]].x;
		double u2 = (double)m.uv2[(size_t)ids[2]].x;
		double umax = g_max(u0, g_max(u1, u2));
		double umin = g_min(u0, g_min(u1, u2));
		if (umax - umin > u_len * 0.5) {
			for (int j = 0; j < 3; ++j) {
				int32_t vi = ids[j];
				if ((double)m.uv2[(size_t)vi].x < u_len * 0.5) {
					auto it = split_cache.find(vi);
					if (it == split_cache.end()) {
						int32_t dup = m.dup_uv2(vi, { (float)((double)m.uv2[(size_t)vi].x + u_len), m.uv2[(size_t)vi].y });
						split_cache.emplace(vi, dup);
						auto dit = dup_to_src.find(vi);
						int32_t src_vi = (dit != dup_to_src.end()) ? dit->second : vi;
						dup_to_src[dup] = src_vi;
						seam_dups_out.emplace_back(dup, src_vi);
						out[t + (size_t)j] = dup;
					} else {
						out[t + (size_t)j] = it->second;
					}
				}
			}
		}
	}
	return out;
}

static std::vector<WallT> find_wall_ts(const GrowBuf &m, const std::vector<int32_t> &idx) {
	const std::vector<Vec3f> &pos = m.pos;
	std::unordered_map<uint64_t, std::vector<int32_t>> by_xz;
	std::vector<uint8_t> seen_vert(pos.size(), 0);
	std::unordered_set<uint64_t> seen_edge;
	std::vector<std::pair<int32_t, int32_t>> edges;

	size_t tri_limit = idx.size() >= 3 ? idx.size() - 2 : 0;
	for (size_t t = 0; t < tri_limit; t += 3) {
		if (m.code(idx[t]) != CODE_WALL) {
			continue;
		}
		for (int e = 0; e < 3; ++e) {
			int32_t a = idx[t + (size_t)e];
			int32_t b = idx[t + (size_t)((e + 1) % 3)];
			if (!seen_vert[(size_t)a]) {
				seen_vert[(size_t)a] = 1;
				int32_t kx = safe_grid_coord((double)pos[(size_t)a].x);
				int32_t kz = safe_grid_coord((double)pos[(size_t)a].z);
				by_xz[pack_i32_pair(kx, kz)].push_back(a);
			}
			Vec3f ab = v3_sub(pos[(size_t)b], pos[(size_t)a]);
			double aby = std::fabs((double)ab.y);
			double ab_len = (double)v3_len(ab);
			if (std::isfinite(ab_len) && ab_len <= MAX_COORD_M && aby > T_EDGE_M && aby > 0.85 * ab_len) {
				int32_t lo = a < b ? a : b;
				int32_t hi = a < b ? b : a;
				uint64_t ekey = pack_i32_pair(lo, hi);
				if (seen_edge.insert(ekey).second) {
					edges.emplace_back(lo, hi);
				}
			}
		}
	}

	std::vector<WallT> found_list;
	std::vector<uint8_t> found_vert(pos.size(), 0);
	for (const auto &edge : edges) {
		const Vec3f &pa = pos[(size_t)edge.first];
		const Vec3f &pb = pos[(size_t)edge.second];
		Vec3f ab = v3_sub(pb, pa);
		double len2 = (double)v3_len_sq(ab);
		if (!std::isfinite(len2) || len2 <= 0.0) {
			continue;
		}
		int32_t lo_x = safe_grid_coord(g_min((double)pa.x, (double)pb.x));
		int32_t lo_z = safe_grid_coord(g_min((double)pa.z, (double)pb.z));
		int32_t hi_x = safe_grid_coord(g_max((double)pa.x, (double)pb.x));
		int32_t hi_z = safe_grid_coord(g_max((double)pa.z, (double)pb.z));
		// Guard hostile giant-span edges from billions of cell probes.
		if ((int64_t)hi_x - (int64_t)lo_x > 256 || (int64_t)hi_z - (int64_t)lo_z > 256) {
			continue;
		}
		for (int32_t i = lo_x - 1; i <= hi_x + 1; ++i) {
			for (int32_t j = lo_z - 1; j <= hi_z + 1; ++j) {
				auto it = by_xz.find(pack_i32_pair(i, j));
				if (it == by_xz.end()) {
					continue;
				}
				for (int32_t k : it->second) {
					if (k == edge.first || k == edge.second || found_vert[(size_t)k]) {
						continue;
					}
					const Vec3f &p = pos[(size_t)k];
					double s = (double)v3_dot(v3_sub(p, pa), ab) / len2;
					if (s > 0.001 && s < 0.999) {
						Vec3f on_edge = v3_add(pa, v3_mul(ab, (float)s));
						if ((double)v3_dist_sq(p, on_edge) < 1e-6) {
							found_vert[(size_t)k] = 1;
							found_list.push_back({ k, edge.first, edge.second, s });
						}
					}
				}
			}
		}
	}
	return found_list;
}

static void close_ts(std::vector<Vec3f> &pos, const std::vector<WallT> &ts) {
	for (int pass = 0; pass < 2; ++pass) {
		for (const WallT &t : ts) {
			pos[(size_t)t.v] = v3_lerp(pos[(size_t)t.a], pos[(size_t)t.b], (float)t.s);
		}
	}
}

static void cut_triangle(
		GrowBuf &m,
		std::array<int32_t, 3> tri,
		std::unordered_map<uint64_t, int32_t> &mids,
		std::vector<int32_t> &out,
		double seg,
		const Vec3f &axis,
		bool space) {
	if (!std::isfinite(seg) || seg <= 0.0) {
		out.push_back(tri[0]);
		out.push_back(tri[1]);
		out.push_back(tri[2]);
		return;
	}
	bool horizontal = v3_is_zero(axis);
	struct CutFrame {
		std::array<int32_t, 3> t;
		int depth;
	};
	std::vector<CutFrame> stack;
	stack.reserve(32);
	stack.push_back({ tri, 0 });
	while (!stack.empty()) {
		CutFrame cur = stack.back();
		stack.pop_back();
		const std::array<int32_t, 3> &t = cur.t;
		int best = -1;
		double best_len = seg;
		if (cur.depth < MAX_CUT_DEPTH) {
			for (int e = 0; e < 3; ++e) {
				Vec3f d = v3_sub(m.pos[(size_t)t[(size_t)((e + 1) % 3)]], m.pos[(size_t)t[(size_t)e]]);
				double h = 0.0;
				if (space) {
					h = (double)v3_len(d);
				} else if (horizontal) {
					h = (double)v2_len({ d.x, d.z });
				} else {
					h = std::fabs((double)v3_dot(d, axis));
				}
				if (std::isfinite(h) && h > best_len) {
					best_len = h;
					best = e;
				}
			}
		}
		if (best < 0) {
			out.push_back(t[0]);
			out.push_back(t[1]);
			out.push_back(t[2]);
			continue;
		}
		int32_t a = t[(size_t)best];
		int32_t b = t[(size_t)((best + 1) % 3)];
		int32_t c = t[(size_t)((best + 2) % 3)];
		int32_t mi = m.mid(a, b, mids);
		stack.push_back({ { a, mi, c }, cur.depth + 1 });
		stack.push_back({ { mi, b, c }, cur.depth + 1 });
	}
}

static void add_fringe(
		GrowBuf &m,
		int32_t src_count,
		const std::vector<Color4f> &src_colors,
		const EdgeSeg *eave_edges,
		int32_t eave_edge_count,
		std::vector<int32_t> &out) {
	if (eave_edges == nullptr || eave_edge_count <= 0) {
		return;
	}
	std::vector<uint8_t> seen_rec((size_t)m.record_count, 0);
	for (int32_t k = 0; k < src_count; ++k) {
		int32_t ri = m.rec_idx[(size_t)k];
		if (ri < 0 || ri >= m.record_count || seen_rec[(size_t)ri]) {
			continue;
		}
		const RecordSpec &r = m.records[ri];
		if (!r.is_thatch_roof) {
			continue;
		}
		seen_rec[(size_t)ri] = 1;
		double tooth = (double)r.fringe_len > 0.05 ? (double)r.fringe_len : TOOTH_LEN_M;
		Color4f color = src_colors[(size_t)k];
		color.a = 0.0f;
		GodotPcg rng;
		rng.seed(r.fringe_seed);
		const Vec3f &n = r.n;
		const Vec3f &down = r.down;
		int32_t fringe_pid = m.ensure_fringe_piece(ri);
		int32_t e_start = r.eave_offset;
		int32_t e_end = r.eave_offset + r.eave_count;
		if (e_start < 0 || e_end > eave_edge_count) {
			continue;
		}
		for (int32_t ei = e_start; ei < e_end; ++ei) {
			const Vec3f &a = eave_edges[ei].a;
			const Vec3f &b = eave_edges[ei].b;
			if (!is_finite_v3(a) || !is_finite_v3(b)) {
				continue;
			}
			Vec3f ab = v3_sub(b, a);
			double ab_len = (double)v3_len(ab);
			if (!std::isfinite(ab_len)) {
				continue;
			}
			double raw_count = ab_len / TOOTH_M;
			int32_t count = raw_count >= (double)MAX_FRINGE_TEETH_PER_EDGE
					? MAX_FRINGE_TEETH_PER_EDGE
					: (int32_t)raw_count;
			if (count < 1) {
				count = 1;
			}
			Vec3f dir = v3_norm(ab);
			Vec3f n_off = v3_mul(n, 0.012f);
			for (int32_t i = 0; i < count; ++i) {
				float t0 = (float)((double)i / (double)count);
				float t1 = (float)((double)(i + 1) / (double)count);
				Vec3f p0 = v3_add(v3_lerp(a, b, t0), n_off);
				Vec3f p1 = v3_add(v3_lerp(a, b, t1), n_off);
				double reach = tooth * (double)rng.randf_range(0.55f, 1.45f);
				Vec3f side = v3_mul(dir, rng.randf_range(-0.06f, 0.06f));
				Vec3f tip = v3_add(v3_add(v3_mul(v3_add(p0, p1), 0.5f), v3_mul(down, (float)reach)), side);
				int32_t i0 = m.add(p0, n, color, ri);
				int32_t i1 = m.add(p1, n, color, ri);
				int32_t i2 = m.add(tip, n, color, ri);
				m.cus[(size_t)i0 * 4u] = (float)fringe_pid;
				m.cus[(size_t)i1 * 4u] = (float)fringe_pid;
				m.cus[(size_t)i2 * 4u] = (float)fringe_pid;
				out.push_back(i0);
				out.push_back(i2);
				out.push_back(i1);
				out.push_back(i0);
				out.push_back(i1);
				out.push_back(i2);
			}
		}
	}
}

static void apply_hand(GrowBuf &m, const FieldOpts &opts) {
	// Chimney centers (matching _chimney_centers).
	std::vector<Vec3f> chim_sums((size_t)m.record_count, { 0.0f, 0.0f, 0.0f });
	std::vector<uint8_t> chim_has((size_t)m.record_count, 0);
	for (size_t k = 0; k < m.pos.size(); ++k) {
		int32_t ri = m.rec_idx[k];
		if (ri < 0 || ri >= m.record_count || !m.records[ri].is_chimney) {
			continue;
		}
		Vec3f &s = chim_sums[(size_t)ri];
		s = v3_add(s, { m.pos[k].x, 1.0f, m.pos[k].z });
		chim_has[(size_t)ri] = 1;
	}
	std::vector<Vec3f> chim_centers((size_t)m.record_count, { 0.0f, 0.0f, 0.0f });
	for (int32_t ri = 0; ri < m.record_count; ++ri) {
		if (chim_has[(size_t)ri] && chim_sums[(size_t)ri].y != 0.0f) {
			const Vec3f &s = chim_sums[(size_t)ri];
			chim_centers[(size_t)ri] = { s.x / s.y, 0.0f, s.z / s.y };
		}
	}
	double chimney_scale = CHIMNEY_SCALE + CHIMNEY_VARY * (double)opts.phase.y / TAU_D;
	bool has_door_dir = !v3_is_zero(opts.door_dir);

	for (size_t k = 0; k < m.pos.size(); ++k) {
		int32_t ri = m.rec_idx[k];
		if (ri < 0 || ri >= m.record_count) {
			continue;
		}
		const RecordSpec &r = m.records[ri];
		int32_t c = m.code((int32_t)k);
		if (r.is_beam || r.is_frame_kind) {
			bool beam = r.is_beam != 0;
			const Vec3f &v = r.v;
			Vec3f d = v3_sub(m.pos[k], r.origin);
			double half = g_max((double)r.v_len * 0.5, 0.001);
			double across = (double)v3_dot(d, v) - half;
			double brush = brush_at(m.pos[k], opts.phase) * (beam ? 1.0 : FRAME_BRUSH);
			Vec3f shift = v3_mul(v3_mul(v, (float)g_clamp(across / half, -1.0, 1.0)), (float)brush);
			if (beam) {
				double length = g_max((double)r.u_len, 0.001);
				double s = (double)v3_dot(d, r.u);
				double bow = std::sin(PI_D * g_clamp(s / length, 0.0, 1.0)) *
						std::sin(s * 1.3 + (double)opts.phase.y + length);
				shift = v3_add(shift, v3_mul(v3_mul(v, (float)bow), (float)BEAM_BOW_M));
			}
			m.pos[k] = v3_add(m.pos[k], shift);
		} else if (r.is_chimney && chim_has[(size_t)ri]) {
			const Vec3f &cc = chim_centers[(size_t)ri];
			const Vec3f &p = m.pos[k];
			m.pos[k] = {
				(float)((double)cc.x + ((double)p.x - (double)cc.x) * chimney_scale),
				p.y,
				(float)((double)cc.z + ((double)p.z - (double)cc.z) * chimney_scale),
			};
		} else if (c == CODE_LEAF && has_door_dir) {
			double h = g_max((double)m.pos[k].y - opts.foot, 0.0);
			m.pos[k] = v3_add(m.pos[k], v3_mul(v3_mul(opts.door_dir, (float)h), (float)DOOR_LEAN));
		} else if (c == CODE_LEAF) {
			m.pos[k] = v3_add(m.pos[k], door_lean(m.pos[k], r.n, opts.foot, opts.phase));
		}
	}
}

static void sink_trim(GrowBuf &m, double eave) {
	for (size_t k = 0; k < m.pos.size(); ++k) {
		int32_t c = m.code((int32_t)k);
		if (c == CODE_NONE || c == CODE_WALL || c == CODE_FRINGE || is_cut_code(c)) {
			continue;
		}
		int32_t ri = m.rec_idx[k];
		if (ri < 0 || ri >= m.record_count || m.records[ri].is_chimney) {
			continue;
		}
		double y = (double)m.pos[k].y;
		double band = g_smoothstep(eave - TRIM_SINK_BAND_M, eave - 0.2, y) *
				(1.0 - g_smoothstep(eave + 0.6, eave + TRIM_SINK_BAND_M, y));
		m.pos[k].y = (float)(y - HAND_TRIM_SINK_M * band);
	}
}

} // namespace

Vec3f wander(const Vec3f &p, double amp, const Vec3f &phase, double foot, double eave) {
	double w = g_clamp(((double)p.y - foot) / 3.0, 0.0, 2.0);
	double r = (eave > foot) ? g_smoothstep(eave - 0.3, eave + 1.0, (double)p.y) : 0.0;
	Vec3f lean{
		(float)std::sin((double)p.z * 0.3 + (double)p.x * 0.2 + (double)phase.x),
		0.0f,
		(float)std::sin((double)p.x * 0.3 - (double)p.z * 0.25 + (double)phase.y),
	};
	Vec3f bow{
		(float)std::sin((double)p.z * 1.4 + (double)p.x * 0.9 + (double)phase.y),
		0.0f,
		(float)std::sin((double)p.x * 1.3 + (double)p.z * 1.1 + (double)phase.z),
	};
	double wob = 0.6 * std::sin((double)p.x * 1.9 + (double)p.z * 1.3 + (double)phase.z) +
			0.4 * std::sin((double)p.z * 2.6 - (double)p.x * 1.1 + (double)phase.x);
	// Match GDScript: (lean * w + bow * 0.45 * r + Vector3.UP * wob * 0.35 * minf(w, 1.0)) * amp
	Vec3f t1 = v3_mul(lean, (float)w);
	Vec3f t2 = v3_mul(v3_mul(bow, 0.45f), (float)r);
	Vec3f t3{ 0.0f, (float)((float)((float)wob * 0.35f) * (float)g_min(w, 1.0)), 0.0f };
	return v3_mul(v3_add(v3_add(t1, t2), t3), (float)amp);
}

Vec3f hand_at(const Vec3f &p, const FieldOpts &opts) {
	const Vec3f &axis = opts.axis;
	Vec3f across{ -axis.z, 0.0f, axis.x };
	Vec3f d = v3_sub(p, opts.center);
	double ax = g_clamp((double)v3_dot(d, axis) / g_max((double)opts.half.x, 0.5), -1.0, 1.0);
	double az = g_clamp((double)v3_dot(d, across) / g_max((double)opts.half.y, 0.5), -1.0, 1.0);
	double hand_eave = opts.has_eave ? opts.eave : (opts.foot + 2.5);
	double hand_top = opts.has_top ? opts.top : (hand_eave + 2.0);
	double eave_span = g_max(hand_eave - opts.foot, 0.5);
	double top_span = g_max(hand_top - hand_eave, 0.5);
	double sag = (1.0 - ax * ax) *
			(HAND_EAVE_SAG_M * g_clamp(((double)p.y - opts.foot) / eave_span, 0.0, 1.0) +
					(HAND_SAG_M - HAND_EAVE_SAG_M) *
							g_clamp(((double)p.y - hand_eave) / top_span, 0.0, 1.0));
	double prof = std::sin(PI_D * g_clamp(((double)p.y - opts.foot) / eave_span, 0.0, 1.0));
	double swell = 0.6 +
			0.4 * std::sin((double)v3_dot(d, axis) * 1.3 + (double)v3_dot(d, across) * 1.1 +
						  (double)opts.phase.x);
	Vec3f bulge = v3_mul(
			v3_mul(v3_mul(v3_add(v3_mul(axis, (float)ax), v3_mul(across, (float)az)), (float)HAND_BULGE_M),
					(float)prof),
			(float)swell);
	Vec3f lean{
		(float)std::sin((double)p.x * 0.55 + (double)p.z * 0.35 + (double)opts.phase.z),
		0.0f,
		(float)std::sin((double)p.z * 0.55 - (double)p.x * 0.4 + (double)opts.phase.y),
	};
	lean = v3_mul(lean, (float)(HAND_LEAN_M * g_clamp(((double)p.y - opts.foot) / 3.0, 0.0, 2.0)));
	Vec3f down_sag{ 0.0f, -(float)sag, 0.0f };
	return v3_mul(v3_add(v3_add(down_sag, bulge), lean), (float)opts.hand);
}

Vec3f wander_at(const Vec3f &p, const FieldOpts &opts) {
	double w_eave = opts.has_eave ? opts.eave : 0.0;
	Vec3f out = wander(p, opts.amp, opts.phase, opts.foot, w_eave);
	if (opts.hand > 0.0) {
		out = v3_add(out, hand_at(p, opts));
	}
	return out;
}

double brush_at(const Vec3f &p, const Vec3f &phase) {
	double s = 0.6 * std::sin((double)p.x * 3.1 + (double)p.y * 2.3 + (double)p.z * 2.7 + (double)phase.x) +
			0.4 * std::sin((double)p.x * 7.3 - (double)p.y * 5.1 + (double)p.z * 4.4 + (double)phase.z);
	return BEAM_WIDEN_M + BEAM_WANDER_M * (0.5 + 0.5 * s);
}

Vec3f door_lean(const Vec3f &p, const Vec3f &n, double foot, const Vec3f &phase) {
	constexpr Vec3f V_UP{ 0.0f, 1.0f, 0.0f };
	Vec3f side = v3_cross(V_UP, n);
	side.y = 0.0f;
	if ((double)v3_len_sq(side) < 0.01) {
		return { 0.0f, 0.0f, 0.0f };
	}
	double sign_of = std::sin((double)phase.y * 3.0) >= 0.0 ? 1.0 : -1.0;
	double h = g_max((double)p.y - foot, 0.0);
	return v3_mul(v3_mul(v3_mul(v3_norm(side), (float)sign_of), (float)h), (float)DOOR_LEAN);
}

Vec2f frame_uv(
		const Vec3f &p,
		const RecordSpec &r,
		const Vec3f *profile_pts,
		int32_t profile_pt_count) {
	if (r.frame_kind == FRAME_CYLINDRICAL) {
		const Vec3f &c = r.axis_centre;
		double ang = g_fposmod(std::atan2((double)p.z - (double)c.z, (double)p.x - (double)c.x) - (double)r.angle0, TAU_D);
		return { (float)(ang / TAU_D * (double)r.u_len), (float)((double)p.y - (double)c.y) };
	}
	if (r.frame_kind == FRAME_CONICAL) {
		const Vec3f &base = r.base;
		const Vec3f &apex = r.apex;
		double ang = g_fposmod(std::atan2((double)p.z - (double)base.z, (double)p.x - (double)base.x) - (double)r.angle0, TAU_D);
		double rise = g_max((double)apex.y - (double)base.y, 1e-4);
		double t = g_clamp(((double)p.y - (double)base.y) / rise, 0.0, 1.0);
		return { (float)(ang / TAU_D * (double)r.u_len), (float)(t * (double)r.v_len) };
	}
	if (r.frame_kind == FRAME_PROFILE) {
		Vec3f d = v3_sub(p, r.origin);
		float u_val = v3_dot(d, r.u);
		if (profile_pts != nullptr && r.profile_count >= 2 && r.profile_offset >= 0 &&
				r.profile_offset + r.profile_count <= profile_pt_count) {
			Vec2f q{ v3_dot(d, r.profile_across), d.y };
			return { u_val, (float)profile_arc(q, profile_pts, r.profile_offset, r.profile_count) };
		}
		return { u_val, v3_dot(d, r.v) };
	}
	Vec3f d = v3_sub(p, r.origin);
	return { v3_dot(d, r.u), v3_dot(d, r.v) };
}

double wash_edge_sd(
		const Vec2f &fuv,
		const RecordSpec &r,
		const HoleRect *holes,
		int32_t hole_count) {
	double u_len = g_max((double)r.u_len, 0.001);
	double v_len = g_max((double)r.v_len, 0.001);
	double dy = g_min((double)fuv.y, v_len - (double)fuv.y);
	double sd = dy;
	if (r.frame_kind != FRAME_CYLINDRICAL && r.frame_kind != FRAME_CONICAL) {
		sd = g_min(sd, g_min((double)fuv.x, u_len - (double)fuv.x));
	}
	if (holes != nullptr && r.hole_count > 0 && r.hole_offset >= 0 &&
			r.hole_offset + r.hole_count <= hole_count) {
		for (int32_t i = 0; i < r.hole_count; ++i) {
			const HoleRect &h = holes[r.hole_offset + i];
			double dx_h = g_max((double)h.u0 - (double)fuv.x, (double)fuv.x - (double)h.u1);
			double dy_h = g_max((double)h.v0 - (double)fuv.y, (double)fuv.y - (double)h.v1);
			double dh = (double)v2_len({ (float)g_max(dx_h, 0.0), (float)g_max(dy_h, 0.0) });
			sd = g_min(sd, dh);
		}
	}
	return g_max(sd, 0.0);
}

double vertex_cavity(const Vec3f &n, const Vec2f &fuv, double wash_sd, const RecordSpec &r) {
	double cav = 0.0;
	const Vec3f &rn = r.has_n ? r.n : n;
	if ((double)v3_len_sq(rn) > 0.01) {
		double facing = (double)v3_dot(n, rn);
		if (facing < 0.5) {
			cav = g_max(cav, g_clamp((0.5 - facing) * 0.9, 0.0, 0.8));
		}
	}
	double v_len = g_max((double)r.v_len, 0.01);
	if (r.is_wall_or_gable) {
		cav = g_max(cav, (1.0 - g_clamp((double)fuv.y / 0.4, 0.0, 1.0)) * 0.65);
		cav = g_max(cav, (1.0 - g_clamp((v_len - (double)fuv.y) / 0.3, 0.0, 1.0)) * 0.5);
	}
	cav = g_max(cav, (1.0 - g_clamp(wash_sd / 0.14, 0.0, 1.0)) * 0.35);
	return g_clamp(cav, 0.0, 1.0);
}

bool build_manner_mesh(const MeshBuildInput &in, MeshBuildOutput &out) {
	if (in.vertices == nullptr || in.vertex_count <= 0 || in.normals == nullptr ||
			in.normal_count < in.vertex_count || !is_finite_opts(in.opts)) {
		return false;
	}
	int32_t vc = in.vertex_count;
	for (int32_t k = 0; k < vc; ++k) {
		if (!is_finite_v3(in.vertices[k]) || !is_finite_v3(in.normals[k])) {
			return false;
		}
	}
	int32_t rc = (in.records != nullptr && in.record_count > 0) ? in.record_count : 0;

	std::vector<Color4f> colors((size_t)vc, { 1.0f, 1.0f, 1.0f, 0.0f });
	if (in.colors != nullptr && in.color_count == vc) {
		colors.assign(in.colors, in.colors + vc);
	}

	std::vector<int32_t> index;
	if (in.indices != nullptr && in.index_count > 0) {
		index.reserve((size_t)in.index_count);
		for (int32_t i = 0; i < in.index_count; ++i) {
			int32_t idx = in.indices[i];
			if (idx < 0 || idx >= vc) {
				return false;
			}
			index.push_back(idx);
		}
	} else {
		index.resize((size_t)vc);
		for (int32_t k = 0; k < vc; ++k) {
			index[(size_t)k] = k;
		}
	}

	GrowBuf m;
	m.records = in.records;
	m.record_count = rc;
	m.profile_pts = in.profile_pts;
	m.profile_pt_count = in.profile_pt_count;
	m.holes = in.holes;
	m.hole_count = in.hole_count;
	m.rec_to_pid.assign((size_t)rc, 0);
	m.fringe_pid_for_rec.assign((size_t)rc, 0);
	m.pos.reserve((size_t)vc * 2u);
	m.nor.reserve((size_t)vc * 2u);
	m.col.reserve((size_t)vc * 2u);
	m.uv.reserve((size_t)vc * 2u);
	m.uv2.reserve((size_t)vc * 2u);
	m.cus.reserve((size_t)vc * 8u);
	m.ledge.reserve((size_t)vc * 2u);
	m.rec_idx.reserve((size_t)vc * 2u);

	for (int32_t k = 0; k < vc; ++k) {
		int32_t ri = (in.vert_record != nullptr && k < in.vert_record_count) ? in.vert_record[k] : -1;
		if (ri < -1 || ri >= rc) {
			ri = -1;
		}
		float ledge_w = (in.ledges != nullptr && k < in.ledge_count) ? in.ledges[k] : 0.0f;
		Vec2f uv_in = (in.uvs != nullptr && k < in.uv_count) ? in.uvs[k] : Vec2f{ 0.0f, 0.0f };
		m.add(in.vertices[k], in.normals[k], colors[(size_t)k], ri, ledge_w, uv_in);
	}

	std::vector<std::pair<int32_t, int32_t>> seam_dups;
	std::vector<int32_t> work_idx = unwrap_cylindrical_seams(m, index, seam_dups);
	int32_t pre_cut_verts = (int32_t)m.pos.size();

	// Stand-off lift.
	for (size_t k = 0; k < m.pos.size(); ++k) {
		int32_t ri = m.rec_idx[k];
		if (ri >= 0 && ri < rc) {
			m.pos[k] = v3_add(m.pos[k], m.records[ri].stand_off_lift);
		}
	}

	const bool cut = in.opts.cut;
	const bool hand_walls = cut && in.opts.hand > 0.0;
	std::vector<WallT> ts = find_wall_ts(m, index);

	std::vector<int32_t> cut_idx;
	cut_idx.reserve(work_idx.size() * 2u);
	std::unordered_map<uint64_t, int32_t> mids;
	size_t tri_limit = work_idx.size() >= 3 ? work_idx.size() - 2 : 0;
	for (size_t t = 0; t < tri_limit; t += 3) {
		std::array<int32_t, 3> tri = { work_idx[t], work_idx[t + 1], work_idx[t + 2] };
		int32_t c0 = m.code(tri[0]);
		int32_t ri0 = m.rec_idx[(size_t)tri[0]];
		if (cut && is_cut_code(c0)) {
			cut_triangle(m, tri, mids, cut_idx, SEG_M, { 0.0f, 0.0f, 0.0f }, false);
		} else if (hand_walls && c0 == CODE_WALL) {
			cut_triangle(m, tri, mids, cut_idx, WALL_SEG_M, { 0.0f, 0.0f, 0.0f }, true);
		} else if (cut && ri0 >= 0 && ri0 < rc && m.records[ri0].is_beam &&
				(double)v3_dot(m.nor[(size_t)tri[0]], m.records[ri0].n) > -0.5) {
			cut_triangle(m, tri, mids, cut_idx, BEAM_SEG_M, m.records[ri0].u, false);
		} else if (hand_walls) {
			cut_triangle(m, tri, mids, cut_idx, WALL_SEG_M, { 0.0f, 0.0f, 0.0f }, false);
		} else {
			cut_idx.push_back(tri[0]);
			cut_idx.push_back(tri[1]);
			cut_idx.push_back(tri[2]);
		}
	}

	if (in.opts.fringe) {
		add_fringe(m, vc, colors, in.eave_edges, in.eave_edge_count, cut_idx);
	}
	if (cut) {
		apply_hand(m, in.opts);
	}
	for (size_t k = 0; k < m.pos.size(); ++k) {
		m.pos[k] = v3_add(m.pos[k], wander_at(m.pos[k], in.opts));
	}
	if (hand_walls) {
		sink_trim(m, in.opts.has_eave ? in.opts.eave : 0.0);
	}
	if (!hand_walls) {
		close_ts(m.pos, ts);
		for (const auto &sd : seam_dups) {
			m.pos[(size_t)sd.first] = m.pos[(size_t)sd.second];
		}
	}

	// Shadow vertices: uncut source vertices wandered, inset on cut pieces, T-closed.
	out.shadow_pos.assign(in.vertices, in.vertices + vc);
	for (int32_t k = 0; k < vc; ++k) {
		out.shadow_pos[(size_t)k] = v3_add(out.shadow_pos[(size_t)k], wander_at(out.shadow_pos[(size_t)k], in.opts));
		if (cut && is_cut_code(m.code(k))) {
			out.shadow_pos[(size_t)k] = v3_sub(out.shadow_pos[(size_t)k], v3_mul(in.normals[k], (float)SHADOW_INSET_M));
		}
	}
	close_ts(out.shadow_pos, ts);

	out.tri_src = (int32_t)(index.size() / 3u);
	out.tri_draw = (int32_t)(cut_idx.size() / 3u);
	out.tri_shadow = out.tri_src;

	// Extract LOD1 (un-subdivided wandered manner mesh) whenever subdivision/fringe expanded tris.
	if (out.tri_draw > out.tri_src && pre_cut_verts > 0 && !work_idx.empty()) {
		size_t n_lod = (size_t)pre_cut_verts;
		out.has_lod = true;
		out.lod_pos.assign(m.pos.begin(), m.pos.begin() + (ptrdiff_t)n_lod);
		out.lod_nor.assign(m.nor.begin(), m.nor.begin() + (ptrdiff_t)n_lod);
		out.lod_col.assign(m.col.begin(), m.col.begin() + (ptrdiff_t)n_lod);
		out.lod_uv.assign(m.uv.begin(), m.uv.begin() + (ptrdiff_t)n_lod);
		out.lod_uv2.assign(m.uv2.begin(), m.uv2.begin() + (ptrdiff_t)n_lod);
		out.lod_cus.assign(m.cus.begin(), m.cus.begin() + (ptrdiff_t)(n_lod * 4u));
		out.lod_ledge.assign(m.ledge.begin(), m.ledge.begin() + (ptrdiff_t)n_lod);
		out.lod_index = std::move(work_idx);
		out.tri_lod = (int32_t)(out.lod_index.size() / 3u);
	} else {
		out.has_lod = false;
		out.tri_lod = out.tri_draw;
	}

	out.draw_pos = std::move(m.pos);
	out.draw_nor = std::move(m.nor);
	out.draw_col = std::move(m.col);
	out.draw_uv = std::move(m.uv);
	out.draw_uv2 = std::move(m.uv2);
	out.draw_cus = std::move(m.cus);
	out.draw_ledge = std::move(m.ledge);
	out.draw_index = std::move(cut_idx);
	out.pieces = std::move(m.pieces);
	return true;
}

void build_manner_collider(
		const Vec3f *faces,
		int32_t face_vertex_count,
		const FieldOpts &opts,
		std::vector<Vec3f> &out_faces) {
	out_faces.clear();
	if (faces == nullptr || face_vertex_count < 3 || !is_finite_opts(opts)) {
		return;
	}
	double foot = opts.foot;
	double eave = opts.has_eave ? opts.eave : 0.0;
	double above = foot + (eave - foot) * COLLIDER_CUT_ABOVE;
	out_faces.reserve((size_t)face_vertex_count * 2u);

	struct ColFrame {
		std::array<Vec3f, 3> tri;
		int depth;
	};
	std::vector<ColFrame> stack;
	stack.reserve(32);
	for (int32_t t = 0; t < face_vertex_count - 2; t += 3) {
		if (!is_finite_v3(faces[t]) || !is_finite_v3(faces[t + 1]) || !is_finite_v3(faces[t + 2])) {
			continue;
		}
		std::array<Vec3f, 3> tri = { faces[t], faces[t + 1], faces[t + 2] };
		double low = g_min((double)tri[0].y, g_min((double)tri[1].y, (double)tri[2].y));
		if (eave <= foot || low < above) {
			out_faces.push_back(tri[0]);
			out_faces.push_back(tri[1]);
			out_faces.push_back(tri[2]);
			continue;
		}
		stack.clear();
		stack.push_back({ tri, 0 });
		while (!stack.empty()) {
			ColFrame cur = stack.back();
			stack.pop_back();
			const std::array<Vec3f, 3> &s = cur.tri;
			int best = -1;
			double best_len = SEG_M;
			if (cur.depth < MAX_CUT_DEPTH) {
				for (int e = 0; e < 3; ++e) {
					Vec3f d = v3_sub(s[(size_t)((e + 1) % 3)], s[(size_t)e]);
					double h = (double)v2_len({ d.x, d.z });
					if (std::isfinite(h) && h > best_len) {
						best_len = h;
						best = e;
					}
				}
			}
			if (best < 0) {
				out_faces.push_back(s[0]);
				out_faces.push_back(s[1]);
				out_faces.push_back(s[2]);
				continue;
			}
			const Vec3f &a = s[(size_t)best];
			const Vec3f &b = s[(size_t)((best + 1) % 3)];
			const Vec3f &c = s[(size_t)((best + 2) % 3)];
			Vec3f mid = v3_mul(v3_add(a, b), 0.5f);
			stack.push_back({ { a, mid, c }, cur.depth + 1 });
			stack.push_back({ { mid, b, c }, cur.depth + 1 });
		}
	}
	for (Vec3f &p : out_faces) {
		p = v3_add(p, wander_at(p, opts));
	}
}

} // namespace ttmanner
