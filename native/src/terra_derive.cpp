// TerraDerive: setup, primitives and their seeds, rules, queries and digests (from spike
// terraform-s2-cpu). The stage loop is in terra_derive_stages.cpp. See terra_derive.h and
// docs/systems/terraform.md.
#include "terra_derive.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <initializer_list>
#include <limits>
#include <unordered_map>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/variant_internal.hpp>
#include <godot_cpp/variant/vector4.hpp>

#include "terra_hole_core.h"
#include "terra_kinds.h"
#include "terra_open_core.h"
#include "terra_pool.h"
#include "terra_sha256.h"
#include "terra_stages.h"

namespace terra {

/// One derive's state: where each array changed (inputs: the pending edits' seeds), each stage's
/// own seeds from its solve, the primitives grouped by stage (in document order, with their kinds
/// and influence rects; the water stage's split into rivers and ponds), and the solves' flags.
struct Pass {
	bool full = false;
	Dirty changed[A_COUNT];
	Dirty own[S_COUNT];
	Dirty hit; // the current solve's per-sample reads' change
	std::vector<const Prim *> stage_p[S_COUNT];
	std::vector<const KindDef *> stage_k[S_COUNT];
	std::vector<Rect> stage_r[S_COUNT];
	// Pre-parsed KIND_LEVEL primitives (parallel to stage_p[S_COMPOSE], null for other kinds).
	std::vector<std::unique_ptr<ttopen::PreparedLevel>> compose_levels;
	std::vector<const Prim *> river_p, pond_p;
	// The paint stage's items in document order (paint_items): a coat (paint_l null) or a path's
	// surface (paint_l its solved line), with their influence rects.
	std::vector<const Prim *> paint_p;
	std::vector<const PathL *> paint_l;
	std::vector<Rect> paint_r;
	CoatCache *cache = nullptr; // the held coat's, when it serves this derive (paint_items)
	// The held stroke's new dabs, its kind and their influence, when compose applies only them.
	const Prim *tail = nullptr;
	const KindDef *tail_k = nullptr;
	Rect tail_r;
	bool falls_changed = false, walls_changed = false;
	int solved = 0;
};

/// Copies the samples of r (`bytes` each) of a whole-map array into out, row by row.
static void snap_bytes(const uint8_t *a, int bytes, const Grid &g, const Rect &r, std::vector<uint8_t> &out) {
	size_t rw = size_t(r.x1 - r.x0) * bytes;
	out.resize(size_t(r.area()) * bytes);
	for (int j = r.y0; j < r.y1; j++) {
		std::memcpy(&out[size_t(j - r.y0) * rw], &a[(int64_t(j) * g.w + r.x0) * bytes], rw);
	}
}

static inline uint32_t load_u32_unaliased(const uint8_t *p) {
	uint32_t v;
	std::memcpy(&v, p, sizeof(v));
	return v;
}

/// The bounding rect of the samples of r where a differs, bit for bit, from the snapshot.
static Rect diff_bytes(const uint8_t *a, int bytes, const Grid &g, const Rect &r, const std::vector<uint8_t> &old) {
	const size_t rw = size_t(r.x1 - r.x0) * size_t(bytes);
	Rect c{ 1 << 30, 1 << 30, -(1 << 30), -(1 << 30) };
	for (int j = r.y0; j < r.y1; j++) {
		const uint8_t *row_base = &a[int64_t(j) * g.w * bytes];
		const uint8_t *row = row_base + int64_t(r.x0) * bytes;
		const uint8_t *orow = &old[size_t(j - r.y0) * rw];
		if (std::memcmp(row, orow, rw) == 0) {
			continue;
		}
		int i_lo = r.x0;
		int i_hi = r.x1 - 1;
		if (bytes == 4) {
			const int n = r.x1 - r.x0;
			int k = 0;
			while (k < n && load_u32_unaliased(row + size_t(k) * 4) == load_u32_unaliased(orow + size_t(k) * 4)) {
				k++;
			}
			int e = n - 1;
			while (e > k && load_u32_unaliased(row + size_t(e) * 4) == load_u32_unaliased(orow + size_t(e) * 4)) {
				e--;
			}
			i_lo = r.x0 + k;
			i_hi = r.x0 + e;
		} else if (bytes == 1) {
			const int n = r.x1 - r.x0;
			int k = 0;
			while (k < n && row[k] == orow[k]) {
				k++;
			}
			int e = n - 1;
			while (e > k && row[e] == orow[e]) {
				e--;
			}
			i_lo = r.x0 + k;
			i_hi = r.x0 + e;
		} else {
			const int n = r.x1 - r.x0;
			int k = 0;
			while (k < n && std::memcmp(row + size_t(k) * bytes, orow + size_t(k) * bytes, size_t(bytes)) == 0) {
				k++;
			}
			int e = n - 1;
			while (e > k && std::memcmp(row + size_t(e) * bytes, orow + size_t(e) * bytes, size_t(bytes)) == 0) {
				e--;
			}
			i_lo = r.x0 + k;
			i_hi = r.x0 + e;
		}
		c.x0 = std::min(c.x0, i_lo);
		c.y0 = std::min(c.y0, j);
		c.x1 = std::max(c.x1, i_hi + 1);
		c.y1 = std::max(c.y1, j + 1);
	}
	return c.empty() ? Rect{} : c;
}

/// The bounding rect of the samples of r where a differs, bit for bit, from a constant fill
/// (0 bytes, or `fill_f32` when `use_f32` is true, e.g. NO_LEVEL for A_LN).
static Rect diff_const_bytes(const uint8_t *a, int bytes, const Grid &g, const Rect &r, bool use_f32, float fill_f32) {
	uint32_t fill_u32 = 0;
	if (use_f32) {
		std::memcpy(&fill_u32, &fill_f32, 4);
	}
	Rect c{ 1 << 30, 1 << 30, -(1 << 30), -(1 << 30) };
	const int n = r.x1 - r.x0;
	for (int j = r.y0; j < r.y1; j++) {
		const uint8_t *row = &a[(int64_t(j) * g.w + r.x0) * bytes];
		int k = 0;
		int e = n - 1;
		if (bytes == 4) {
			while (k < n && load_u32_unaliased(row + size_t(k) * 4) == fill_u32) {
				k++;
			}
			if (k == n) {
				continue;
			}
			while (e > k && load_u32_unaliased(row + size_t(e) * 4) == fill_u32) {
				e--;
			}
		} else if (bytes == 1) {
			while (k < n && row[k] == 0) {
				k++;
			}
			if (k == n) {
				continue;
			}
			while (e > k && row[e] == 0) {
				e--;
			}
		} else {
			// 8 or 12 bytes (all-zero fill): check 4-byte words per sample without strict-aliasing UB.
			const int wps = bytes / 4;
			auto is_zero = [&](int idx) {
				const uint8_t *p = row + size_t(idx) * size_t(bytes);
				for (int q = 0; q < wps; q++) {
					if (load_u32_unaliased(p + size_t(q) * 4) != 0) {
						return false;
					}
				}
				return true;
			};
			while (k < n && is_zero(k)) {
				k++;
			}
			if (k == n) {
				continue;
			}
			while (e > k && is_zero(e)) {
				e--;
			}
		}
		c.x0 = std::min(c.x0, r.x0 + k);
		c.y0 = std::min(c.y0, j);
		c.x1 = std::max(c.x1, r.x0 + e + 1);
		c.y1 = std::max(c.y1, j + 1);
	}
	return c.empty() ? Rect{} : c;
}

static constexpr int KIND_HILL_ID = 1;
static constexpr int KIND_RIDGE_ID = 2;
static constexpr int KIND_LEVEL_ID = 17;

/// Bit-exact Stage 1 compose over rect `r`, dispatching KIND_LEVEL / KIND_HILL / KIND_RIDGE to
/// pure C++17 accelerated kernels in native/core/terra_open_core.{h,cpp} and all other kinds to
/// their registered kernel. Preserves KIND_ERODE backward halo semantics identically to stamp_rect.
static void compose_stamp_rect_fast(const Pass &ps, const Grid &g, const Rect &r, const StampOut &out) {
	if (r.empty()) {
		return;
	}
	const auto &prims = ps.stage_p[S_COMPOSE];
	const auto &kinds = ps.stage_k[S_COMPOSE];
	const auto &bounds = ps.stage_r[S_COMPOSE];
	const auto &levels = ps.compose_levels;

	auto apply_one = [&](size_t k, const Rect &b, const StampOut &target) {
		const int kid = kinds[k]->id;
		if (kid == KIND_LEVEL_ID && k < levels.size() && levels[k] != nullptr) {
			ttopen::compose_level_rect(*levels[k], g, b, target.H, target.pitch, target.x0, target.y0);
		} else if (kid == KIND_HILL_ID) {
			ttopen::compose_hill_rect(*prims[k], g, b, target.H, target.pitch, target.x0, target.y0);
		} else if (kid == KIND_RIDGE_ID) {
			ttopen::compose_ridge_rect(*prims[k], g, b, target.H, target.pitch, target.x0, target.y0);
		} else {
			kinds[k]->apply(*prims[k], g, b, target);
		}
	};

	bool has_erode = false;
	for (size_t k = 0; k < prims.size(); k++) {
		if (kinds[k]->id == KIND_ERODE && !bounds[k].inter(r).empty()) {
			has_erode = true;
			break;
		}
	}
	if (!has_erode) {
		for (int j = r.y0; j < r.y1; j++) {
			const int64_t o = out.idx(r.x0, j, g.w);
			const size_t n = size_t(r.x1 - r.x0);
			if (out.H) {
				std::memset(out.H + o, 0, n * sizeof(float));
			}
			if (out.SW) {
				std::memset(out.SW + o, 0, n * sizeof(float));
			}
		}
		for (size_t k = 0; k < prims.size(); k++) {
			const Rect b = bounds[k].inter(r);
			if (!b.empty()) {
				apply_one(k, b, out);
			}
		}
		return;
	}

	std::vector<Rect> need(prims.size());
	Rect active = r;
	for (int k = int(prims.size()) - 1; k >= 0; k--) {
		const size_t ku = size_t(k);
		need[ku] = bounds[ku].inter(active);
		if (kinds[ku]->id == KIND_ERODE && !need[ku].empty()) {
			active = active.unite(need[ku].grow(ERODE_HALO).clip(g.w, g.h));
		}
	}
	const Rect work_r = active;
	const bool use_local = (work_r.x0 < r.x0 || work_r.y0 < r.y0 || work_r.x1 > r.x1 || work_r.y1 > r.y1);
	if (!use_local) {
		for (int j = r.y0; j < r.y1; j++) {
			const int64_t o = out.idx(r.x0, j, g.w);
			const size_t n = size_t(r.x1 - r.x0);
			if (out.H) {
				std::memset(out.H + o, 0, n * sizeof(float));
			}
			if (out.SW) {
				std::memset(out.SW + o, 0, n * sizeof(float));
			}
		}
		for (size_t k = 0; k < prims.size(); k++) {
			if (!need[k].empty()) {
				apply_one(k, need[k], out);
			}
		}
		return;
	}

	const int lw = work_r.x1 - work_r.x0;
	const int lh = work_r.y1 - work_r.y0;
	const size_t ln = size_t(lw) * size_t(lh);
	std::vector<float> loc_h(out.H ? ln : 0, 0.0f);
	std::vector<float> loc_sw(out.SW ? ln : 0, 0.0f);
	StampOut loc;
	loc.H = out.H ? loc_h.data() : nullptr;
	loc.SW = out.SW ? loc_sw.data() : nullptr;
	loc.pitch = lw;
	loc.rows = lh;
	loc.x0 = work_r.x0;
	loc.y0 = work_r.y0;
	for (size_t k = 0; k < prims.size(); k++) {
		if (!need[k].empty()) {
			apply_one(k, need[k], loc);
		}
	}
	const size_t row_bytes = size_t(r.x1 - r.x0) * sizeof(float);
	for (int j = r.y0; j < r.y1; j++) {
		if (out.H) {
			std::memcpy(out.H + out.idx(r.x0, j, g.w), loc.H + loc.idx(r.x0, j, g.w), row_bytes);
		}
		if (out.SW) {
			std::memcpy(out.SW + out.idx(r.x0, j, g.w), loc.SW + loc.idx(r.x0, j, g.w), row_bytes);
		}
	}
}

static uint64_t fnv(const void *data, size_t n, uint64_t h = FNV_OFFSET) {
	return fnv1a_bytes(data, n, h);
}

static int checked_slot(int a) {
	if (a == A_H2) {
		return 0;
	}
	if (a == A_WL) {
		return 1;
	}
	if (a == A_CT) {
		return 2;
	}
	return -1;
}

static void put_s64(std::vector<uint8_t> &b, int64_t v) {
	const size_t at = b.size();
	b.resize(at + 8);
	std::memcpy(&b[at], &v, 8);
}

static void put_f64(std::vector<uint8_t> &b, double v) {
	const size_t at = b.size();
	b.resize(at + 8);
	std::memcpy(&b[at], &v, 8);
}

static void put_f32(std::vector<uint8_t> &b, float v) {
	const size_t at = b.size();
	b.resize(at + 4);
	std::memcpy(&b[at], &v, 4);
}

// TerraCache.water_digest of water_records(), byte for byte (little-endian): per river its id, its
// receivers' ids (-1 none) and fall count (s64), its half width (f64), then its levels, its line
// (x, z per point) and its chute levels, each an s64 count and the float32 values; per pond its id
// (s64) and level (f64). The first 8 bytes of the SHA-256 of that, as an s64; no water hashes no
// bytes.
static int64_t water_digest(const Water &water) {
	std::vector<uint8_t> b;
	for (const River &r : water.rivers) {
		put_s64(b, int64_t(r.id));
		put_s64(b, r.recv_river >= 0 ? int64_t(water.rivers[r.recv_river].id) : -1);
		put_s64(b, r.recv_pond >= 0 ? int64_t(water.ponds[r.recv_pond].id) : -1);
		put_s64(b, int64_t(r.falls.size()));
		put_f64(b, double(r.hw));
		put_s64(b, int64_t(r.level.size()));
		for (float v : r.level) {
			put_f32(b, v);
		}
		put_s64(b, int64_t(r.l.n()) * 2);
		for (int k = 0; k < r.l.n(); k++) {
			put_f32(b, float(r.l.x[k]));
			put_f32(b, float(r.l.z[k]));
		}
		put_s64(b, int64_t(r.chute.size()));
		for (float v : r.chute) {
			put_f32(b, v);
		}
	}
	for (const Pond &p : water.ponds) {
		put_s64(b, int64_t(p.id));
		put_f64(b, double(p.level));
	}
	uint8_t sum[32];
	sha256(b.data(), b.size(), sum);
	int64_t out = 0;
	std::memcpy(&out, sum, 8);
	return out;
}

} // namespace terra

using namespace terra;

namespace godot {

using Clock = std::chrono::steady_clock;

static int64_t us_since(Clock::time_point t) {
	return std::chrono::duration_cast<std::chrono::microseconds>(Clock::now() - t).count();
}

TerraDerive::TerraDerive() {}

TerraDerive::~TerraDerive() {
	if (async_thread.joinable()) {
		async_thread.join();
	}
	join_hash();
}

void TerraDerive::derive_async() {
	if (async_running) {
		return;
	}
	join_hash();
	async_running = true;
	async_done.store(false);
	const bool hash = !held;
	async_thread = std::thread([this, hash] {
		async_result = derive_now();
		if (hash) {
			// The checked digests as this derive settles (card terraform-digests): the readers on the
			// main thread (a gesture's press and landing, a peer's check) then hash nothing.
			Clock::time_point t = Clock::now();
			Dictionary d;
			if (hash_checked(d)) {
				checked = d;
				checked_gen = gen;
				n_worker++;
			}
			async_result["checked_usec"] = us_since(t);
		}
		async_done.store(true);
	});
}

bool TerraDerive::hash_checked(Dictionary &out) {
	uint64_t h[3] = { 0, 0, 0 };
	bool ok[3] = { false, false, false };
	const uint8_t *data[3] = {
		H2.empty() ? nullptr : reinterpret_cast<const uint8_t *>(H2.data()),
		WL.empty() ? nullptr : reinterpret_cast<const uint8_t *>(WL.data()),
		CT.empty() ? nullptr : CT.data(),
	};
	const int bpp[3] = { 4, 4, 4 };
	auto run = [&](int k) {
		ok[k] = checked_tiles[k].update(data[k], bpp[k], g, hash_cancel, h[k]);
	};
	// Only spawn threads when many tiles are dirty (initial full derive); incremental local edits
	// hash a few tiles inline in < 0.2 ms without thread-spawn overhead.
	const int dirty_total =
			checked_tiles[0].dirty_count() + checked_tiles[1].dirty_count() + checked_tiles[2].dirty_count();
	if (dirty_total > 64) {
		std::thread wl(run, 1), ct(run, 2);
		run(0);
		wl.join();
		ct.join();
	} else {
		run(0);
		run(1);
		run(2);
	}
	if (!ok[0] || !ok[1] || !ok[2]) {
		return false;
	}
	Dictionary d;
	d["H2"] = int64_t(h[0]);
	d["WL"] = int64_t(h[1]);
	d["CT"] = int64_t(h[2]);
	PackedFloat32Array f = falls();
	d["falls"] = int64_t(fnv(f.ptr(), size_t(f.size()) * 4));
	uint64_t wh = 1469598103934665603ull;
	for (const Wall &w : walls) {
		wh = fnv(w.pad.data(), w.pad.size() * 4, wh);
		wh = fnv(w.solid.data(), w.solid.size(), wh);
	}
	d["walls"] = int64_t(wh);
	d["water"] = water_digest(water);
	out = d;
	return true;
}

void TerraDerive::start_hash() {
	join_hash();
	const uint64_t at = gen;
	hash_done.store(false);
	hash_thread = std::thread([this, at] {
		Dictionary d;
		if (hash_checked(d)) {
			checked = d;
			checked_gen = at;
			n_worker++;
		}
		hash_done.store(true);
	});
}

void TerraDerive::join_hash() {
	if (!hash_thread.joinable()) {
		return;
	}
	hash_cancel.store(true);
	hash_thread.join();
	hash_cancel.store(false);
}

Dictionary TerraDerive::checked_digests() {
	if (is_busy()) {
		return Dictionary();
	}
	if (hash_thread.joinable()) {
		if (!hash_done.load()) {
			n_waited++;
		}
		hash_thread.join();
	}
	if (checked_gen != gen) {
		if (intermediates_released) {
			return checked.duplicate();
		}
		// The arrays moved without a settle (a held frame's derive): hashed here, once.
		Dictionary d;
		hash_checked(d);
		checked = d;
		checked_gen = gen;
		n_caller++;
	}
	return checked.duplicate();
}

Dictionary TerraDerive::hash_stats() const {
	Dictionary out;
	out["full"] = n_full.load();
	out["worker"] = n_worker.load();
	out["caller"] = n_caller.load();
	out["waited"] = n_waited.load();
	return out;
}

bool TerraDerive::is_busy() const {
	return async_running && !async_done.load();
}

Dictionary TerraDerive::take_result() {
	if (!async_running || !async_done.load()) {
		return Dictionary();
	}
	async_thread.join();
	async_running = false;
	Dictionary out = async_result;
	async_result = Dictionary();
	return out;
}

Dictionary TerraDerive::tile_collision(int64_t tile, int64_t stride) const {
	if (tile < 0 || tile >= g.ntiles() || H2.empty()) {
		return Dictionary();
	}
	int ix = int(tile % g.tx), iy = int(tile / g.tx);
	int i0 = ix * TILE, j0 = iy * TILE, st = int(std::max<int64_t>(stride, 1));
	int nw = (std::min(TILE + 1, g.w - i0) - 1) / st + 1, nd = (std::min(TILE + 1, g.h - j0) - 1) / st + 1;
	PackedFloat32Array hts;
	hts.resize(int64_t(nw) * nd);
	float *dst = hts.ptrw();
	float lo = 1e30f, hi = -1e30f;
	for (int j = 0; j < nd; j++) {
		for (int i = 0; i < nw; i++) {
			int64_t idx = int64_t(j0 + j * st) * g.w + i0 + i * st;
			if (!HM.empty() && HM[idx] != 0) {
				dst[j * nw + i] = std::numeric_limits<float>::quiet_NaN();
				continue;
			}
			float v = H2[idx];
			dst[j * nw + i] = v;
			lo = std::min(lo, v);
			hi = std::max(hi, v);
		}
	}
	if (lo > hi) {
		lo = 0.0f;
		hi = 0.0f;
	}
	Dictionary out;
	out["w"] = nw;
	out["d"] = nd;
	out["heights"] = hts;
	out["min"] = lo;
	out["max"] = hi;
	out["step"] = Vector2(real_t(g.sx * st), real_t(g.sz * st));
	return out;
}

String TerraDerive::version() const {
	return "terra 56 erode stamp";
}

Dictionary TerraDerive::snap_preview(const PackedFloat32Array &pts, double hw) const {
	Dictionary out;
	Array falls;
	River r;
	r.hw = hw;
	r.raw.assign(pts.ptr(), pts.ptr() + pts.size());
	PackedFloat32Array line;
	if (!H0.empty() && pts.size() >= 4) {
		snap_line(r, g, H0.data());
		for (const SnapRec &s : r.snaps) {
			Dictionary d;
			d["bx"] = s.bx;
			d["bz"] = s.bz;
			d["fx"] = s.fx;
			d["fz"] = s.fz;
			d["foot"] = s.foot;
			d["top"] = s.top;
			d["k"] = s.k;
			falls.push_back(d);
		}
		for (int k = 0; k < r.l.n(); k++) {
			line.push_back(float(r.l.x[k]));
			line.push_back(float(r.l.z[k]));
		}
	}
	out["line"] = line;
	out["falls"] = falls;
	return out;
}

double TerraDerive::fall_level(double x, double top, double bottom, double depth) const {
	return ::fall_level(x, top, bottom, depth);
}

Dictionary TerraDerive::grid() const {
	Dictionary out;
	out["w"] = g.w;
	out["h"] = g.h;
	out["step"] = Vector2(real_t(g.sx), real_t(g.sz));
	out["origin"] = Vector2(real_t(g.ox), real_t(g.oz));
	return out;
}

terra::DerivedView TerraDerive::derived() const {
	return terra::DerivedView{ g, H2, WL, SL, DW, DP, DF, HB, CV, PM, FM, WM, PI, PW, CT, water, walls };
}

void TerraDerive::set_threads(int64_t n) {
	threads = int(std::clamp<int64_t>(n, 0, 32));
	pool.reset(new Pool(threads));
}

void TerraDerive::setup(int64_t w, int64_t h, const Vector2 &extent) {
	// Lift 4096 clamp to MAX_GRID_SIDE (8193, odd parity) so 512 m @ 0.25 m (doc 2049 -> derive 4097)
	// and larger maps preserve 2 * (n - 1) + 1 document correspondence without silent truncation.
	w = std::clamp<int64_t>(w, 2, terra::MAX_GRID_SIDE);
	h = std::clamp<int64_t>(h, 2, terra::MAX_GRID_SIDE);
	join_hash();
	gen++;
	intermediates_released = false;
	g.init(int(w), int(h), double(extent.x), double(extent.y));
	size_t n = size_t(g.w) * size_t(g.h);
	for (std::vector<float> *a : { &Hraw, &SW, &H0, &H1, &WL, &Hp, &H2, &SL, &DW, &DP, &DF, &HB, &CV }) {
		a->assign(n, 0.0f);
	}
	LN.assign(n, terra::NO_LEVEL);
	for (std::vector<uint8_t> *a : { &PM, &FM, &WM, &HM }) {
		a->assign(n, 0);
	}
	for (std::vector<uint8_t> *a : { &PI, &PW, &CT }) {
		a->assign(n * 4, 0);
	}
	for (int a = 0; a < A_COUNT; a++) {
		fresh_init[a] = (ARRAYS[a].kind == K_SAMPLES);
	}
	prims.clear();
	tail_broken = true;
	water = Water();
	paths.clear();
	walls.clear();
	// The Painted stages wait for a plan on the new grid.
	pplan = PaintedPlan();
	for (std::vector<float> *a : { &SHB, &SHS, &SHG, &SHT, &RF, &sk_pos }) {
		a->clear();
	}
	for (std::vector<uint8_t> *a : { &SHD, &WD, &ZN, &ZC }) {
		a->clear();
	}
	for (Dirty &d : deferred) {
		d.clear();
	}
	sk_nrm.clear();
	for (Dirty &d : seeds) {
		d.init(g);
	}
	for (int c = 0; c < 3; c++) {
		checked_tiles[c].reset(g.ntiles());
	}
	changed_ids.clear();
	coat_cache.clear();
	if (!pool) {
		pool.reset(new Pool(threads));
	}
}

int TerraDerive::find(int id) const {
	for (int i = 0; i < int(prims.size()); i++) {
		if (prims[i].id == id) {
			return i;
		}
	}
	return -1;
}

Rect TerraDerive::influence(const Prim &p) const {
	const KindDef *k = kind_def(p.type);
	double x0 = 0, z0 = 0, x1 = 0, z1 = 0;
	if (!k || p.d.empty()) {
		return Rect{};
	}
	if (!k->bounds(p, x0, z0, x1, z1)) {
		return g.all();
	}
	return g.rect_world(x0, z0, x1, z1);
}

// An edit seeds its kind's stage input; a line or water body's solve also re-solves it by id.
void TerraDerive::seed(const Prim &p, const Rect &r) {
	const KindDef *k = kind_def(p.type);
	if (!k) {
		return;
	}
	seeds[k->input()].add(r, g);
	if (k->shape() != KIND_STAMP) {
		changed_ids.insert(p.id);
	}
}

bool TerraDerive::set_prim(int64_t id, int64_t type, const PackedFloat32Array &data) {
	if (type < 0 || type > 0xFFFF || !kind_def(int(type))) {
		return false;
	}
	// Any set (a new item, a release's replace, an undo's restore) can change what lies under the held coat.
	coat_cache.clear();
	tail_broken = true;
	Prim np;
	np.id = int(id);
	np.type = int(type);
	np.d.assign(data.ptr(), data.ptr() + data.size());
	int i = find(int(id));
	if (i >= 0) {
		Prim old = prims[i];
		// A river replaced by a river of its kind and header seeds no rect (card water-data-model, from
		// the probe water-live-data): the water solve marks from its first changed point (solve_water).
		const size_t head = old.type == KIND_RIVER_DRAWN ? 3 : 2;
		if (is_river_kind(old.type) && old.type == np.type && old.d.size() >= head &&
				np.d.size() >= head && std::equal(old.d.begin(), old.d.begin() + head, np.d.begin())) {
			prims[i] = np;
			changed_ids.insert(np.id);
			return true;
		}
		// A dabbed pond replaced by one of its depth that shares its first dabs (a held pond's frame: its
		// last capsule rewritten; an undo's truncate) seeds only the dabs past that prefix, the old ones
		// that went and the new ones, as an append seeds its new dabs (W2c).
		if (old.type == KIND_POND_CAPS && np.type == KIND_POND_CAPS && old.d.size() > 5 && np.d.size() > 5 &&
				old.d[0] == np.d[0]) {
			const size_t na = (old.d.size() - 1) / 5, nb = (np.d.size() - 1) / 5;
			size_t c = 0;
			while (c < std::min(na, nb) &&
					std::equal(old.d.begin() + 1 + c * 5, old.d.begin() + 6 + c * 5, np.d.begin() + 1 + c * 5)) {
				c++;
			}
			if (c > 0) {
				for (const Prim *whole : { &old, &np }) {
					const size_t nd = (whole->d.size() - 1) / 5;
					if (nd <= c) {
						continue;
					}
					Prim part;
					part.id = whole->id;
					part.type = whole->type;
					part.d.assign(whole->d.begin(), whole->d.begin() + 1);
					part.d.insert(part.d.end(), whole->d.begin() + 1 + c * 5, whole->d.begin() + 1 + nd * 5);
					seed(part, influence(part));
				}
				prims[i] = np;
				changed_ids.insert(np.id);
				return true;
			}
		}
		seed(old, influence(old));
		prims[i] = np;
	} else {
		prims.push_back(np);
	}
	seed(np, influence(np));
	return true;
}

void TerraDerive::append_dabs(int64_t id, const PackedFloat32Array &data) {
	int i = find(int(id));
	if (i < 0) {
		return;
	}
	// The held coat keeps its cache (only its new dabs are applied); an append to anything else (a
	// sculpt stroke moves the ground a path's surface follows) drops it, and a new coat starts one.
	if (prims[i].type == KIND_PAINT) {
		if (coat_cache.id != int(id)) {
			coat_cache.clear();
			coat_cache.id = int(id);
		}
	} else {
		coat_cache.clear();
	}
	// The held tail: appends to one stroke keep it (its new dabs start where the first one began);
	// an append to any other compose primitive breaks it.
	if (prims[i].type == KIND_STROKE && (tail_id < 0 || tail_id == int(id))) {
		if (tail_id < 0) {
			tail_id = int(id);
			tail_from = prims[i].d.size();
		}
	} else if (kind_def(prims[i].type) && kind_def(prims[i].type)->stage == S_COMPOSE) {
		tail_broken = true;
	}
	Prim part;
	part.id = int(id);
	part.type = prims[i].type;
	// The new dabs behind the primitive's header (a paint coat's surface), so its kind reads them.
	const KindDef *k = kind_def(part.type);
	size_t header = k ? std::min(size_t(std::max(k->header, 0)), prims[i].d.size()) : 0;
	part.d.assign(prims[i].d.begin(), prims[i].d.begin() + header);
	part.d.insert(part.d.end(), data.ptr(), data.ptr() + data.size());
	prims[i].d.insert(prims[i].d.end(), data.ptr(), data.ptr() + data.size());
	seed(part, influence(part));
}

void TerraDerive::remove_prim(int64_t id) {
	int i = find(int(id));
	if (i < 0) {
		return;
	}
	coat_cache.clear();
	tail_broken = true;
	seed(prims[i], influence(prims[i]));
	prims.erase(prims.begin() + i);
}

void TerraDerive::clear_prims() {
	while (!prims.empty()) {
		remove_prim(prims.back().id);
	}
}

void TerraDerive::set_rules(const Array &rows) {
	rules.clear();
	for (int64_t r = 0; r < rows.size(); r++) {
		PackedFloat32Array row = rows[r];
		if (row.size() < 2) {
			continue;
		}
		Rule rule;
		rule.cls = int(row[0]);
		int n = int(row[1]);
		for (int k = 0; k < n && 2 + 4 * k + 3 < row.size(); k++) {
			Term t;
			t.field = std::clamp(int(row[2 + 4 * k]), 0, int(F_COUNT) - 1);
			t.lo = row[2 + 4 * k + 1];
			t.hi = row[2 + 4 * k + 2];
			t.soft = row[2 + 4 * k + 3];
			rule.terms.push_back(t);
		}
		if (2 + 4 * n < row.size()) {
			rule.wet = std::clamp(int(row[2 + 4 * n]), 0, int(WET_SHORE));
		}
		rules.push_back(rule);
	}
	seed_rules = true;
}

void TerraDerive::seed_all() {
	join_hash();
	gen++;
	coat_cache.clear();
	for (int a = 0; a < A_COUNT; a++) {
		if (ARRAYS[a].kind == K_INPUT) {
			seeds[a].add(g.all(), g);
		}
	}
	seed_rules = true;
	for (const Prim &p : prims) {
		changed_ids.insert(p.id);
	}
	water = Water();
	paths.clear();
	walls.clear();
}

Dictionary TerraDerive::derive_full() {
	tail_broken = true;
	seed_all();
	return derive();
}

// Stage 2, the water solve: rebuilds the bodies, re-solves each body whose read points the change
// in H0 hits (or that an edit, a new shape or its receiver moved), keeps the others' levels, and
// marks where the levels record changed (a moved level range: its arc bbox grown by the carve's
// reach), on top of the edits' own seeds.
void TerraDerive::solve_water(Pass &ps) {
	const Dirty &hit = ps.hit;
	Dirty &moved = ps.changed[A_LEVELS];
	const bool full = ps.full;
	Water old = std::move(water);
	water = Water();
	water_geometry(water, ps.river_p, ps.pond_p, g, &old);
	water_topology(water, g, H0.data());
	std::unordered_map<int, int> old_pond, old_river;
	for (int i = 0; i < int(old.ponds.size()); i++) {
		old_pond[old.ponds[i].id] = i;
	}
	for (int i = 0; i < int(old.rivers.size()); i++) {
		old_river[old.rivers[i].id] = i;
	}
	bool &falls_changed = ps.falls_changed;
	falls_changed = old.rivers.size() != water.rivers.size();
	int &solved = ps.solved;
	std::vector<char> pond_moved(water.ponds.size(), 0), river_moved(water.rivers.size(), 0);
	for (int i = 0; i < int(water.ponds.size()); i++) {
		Pond &p = water.ponds[i];
		auto it = old_pond.find(p.id);
		bool need = full || it == old_pond.end() || changed_ids.count(p.id) || hit.hits(p.sample_rect);
		if (need) {
			solve_pond(p, g, H0.data());
			solved++;
		} else {
			// Its rim's level kept, and as the level the last derive's rivers beside it left it (the
			// carved rim below finds it again unless they moved).
			p.level0 = old.ponds[it->second].level0;
			p.level = old.ponds[it->second].level;
		}
		if (it == old_pond.end() || std::memcmp(&p.level, &old.ponds[it->second].level, sizeof(float)) != 0) {
			pond_moved[i] = 1;
			moved.add(p.rect, g);
		}
	}
	auto recv_key = [](const Water &w, const River &r) {
		if (r.recv_pond >= 0) {
			return -1 - w.ponds[r.recv_pond].id;
		}
		return r.recv_river >= 0 ? w.rivers[r.recv_river].id : -(1 << 30);
	};
	// One river's solve (or its kept levels) and the marks of what moved; `redo` holds the rivers whose
	// receiver the carved rims below moved, solved again whatever the rest says.
	std::vector<char> redo(water.rivers.size(), 0);
	auto visit = [&](int ri, bool second) {
		River &r = water.rivers[ri];
		auto it = old_river.find(r.id);
		const River *o = it == old_river.end() ? nullptr : &old.rivers[it->second];
		bool same_shape = o && o->l.n() == r.l.n() && o->l.x == r.l.x && o->l.z == r.l.z;
		bool recv_moved = (r.recv_pond >= 0 && pond_moved[r.recv_pond]) ||
				(r.recv_river >= 0 && river_moved[r.recv_river]);
		bool need = full || !o || changed_ids.count(r.id) || !same_shape || recv_key(water, r) != recv_key(old, *o) ||
				recv_moved || reads_hit(hit, g, r.rx, r.rz);
		if (second) {
			need = redo[ri] != 0;
			if (!need) {
				return;
			}
		}
		if (need) {
			double recv = NAN;
			if (r.recv_pond >= 0) {
				recv = water.ponds[r.recv_pond].level;
			} else if (r.recv_river >= 0) {
				recv = river_level_at(water.rivers[r.recv_river], r.l.x.back(), r.l.z.back());
			}
			solve_river(r, g, H0.data(), recv);
			solved++;
		} else {
			r.level = o->level;
			r.chute = o->chute;
			r.fill = o->fill;
			r.falls = o->falls;
			r.profile = o->profile;
			r.fw = o->fw;
			r.phw = o->phw;
			r.pdepth = o->pdepth;
			r.pool = o->pool;
			r.tip_held = o->tip_held;
		}
		if (!o) {
			river_moved[ri] = 1;
			moved.add(r.rect, g);
			falls_changed = true;
			return;
		}
		// A river whose drawn course changed from drawn point j0 on (its flip, width and depth the same)
		// marks only its course from there, the old and the new, grown by the carve's reach and backed up
		// by the chute shoulder's arc; its levels are compared over the unchanged prefix below. A flip
		// (or a new width or depth) marks the whole river, old and new (set_prim seeded neither).
		int common = r.l.n();
		if (!same_shape) {
			// Card river-snap2: a snapped line (snap_line) leaves the drawn one by meters (the run down the
			// cliff, the pool, the lower river's join), so its change is not local to the drawn change: the
			// extend case kept a dry patch of the first stroke's pool that a fresh derive fills.
			bool local = o->flipped == r.flipped && o->hw == r.hw && o->depth == r.depth && o->drawn.n() >= 2 &&
					r.drawn.n() >= 2 && o->snaps.empty() && r.snaps.empty();
			river_moved[ri] = 1;
			falls_changed = true;
			if (!local) {
				moved.add(r.rect, g);
				moved.add(o->rect, g);
				return;
			}
			int m = std::min(o->drawn.n(), r.drawn.n());
			int j0 = 0;
			while (j0 < m && o->drawn.x[j0] == r.drawn.x[j0] && o->drawn.z[j0] == r.drawn.z[j0]) {
				j0++;
			}
			int jb = std::max(0, j0 - int(std::ceil(CHUTE_SHOULDER_M / RIVER_DS)) - 2);
			double reach = r.hw + STAGES[S_CARVE].reach_m;
			for (const Line *ln : { &o->drawn, static_cast<const Line *>(&r.drawn) }) {
				double x0 = 1e30, z0 = 1e30, x1 = -1e30, z1 = -1e30;
				for (int j = jb; j < ln->n(); j++) {
					x0 = std::min(x0, ln->x[j]);
					x1 = std::max(x1, ln->x[j]);
					z0 = std::min(z0, ln->z[j]);
					z1 = std::max(z1, ln->z[j]);
				}
				if (x0 <= x1) {
					moved.add(g.rect_world(x0 - reach, z0 - reach, x1 + reach, z1 + reach), g);
				}
			}
			common = jb;
		}
		// A moved level moves the receivers too; a moved chute line (card terraform-p2-chutes: it runs
		// past the step that made it) only recarves its own reach of the bed. Compared by DRAWN index
		// (the same points either way round), over the unchanged course.
		int k0 = -1, k1 = -1;
		bool level_moved = false;
		for (int j = 0; j < common; j++) {
			int k = r.flipped ? r.l.n() - 1 - j : j, q = o->flipped ? o->l.n() - 1 - j : j;
			bool lv = std::memcmp(&r.level[k], &o->level[q], sizeof(float)) != 0;
			bool ch = q >= int(o->chute.size()) || k >= int(r.chute.size()) ||
					std::memcmp(&r.chute[k], &o->chute[q], sizeof(float)) != 0;
			// A filled gap's ground (GAP_M) recarves its own reach of the banks, as a chute line does.
			const float fr = k < int(r.fill.size()) ? r.fill[k] : NO_GAP_FILL;
			const float fo = q < int(o->fill.size()) ? o->fill[q] : NO_GAP_FILL;
			ch = ch || std::memcmp(&fr, &fo, sizeof(float)) != 0;
			if (lv || ch) {
				k0 = (k0 < 0 || k < k0) ? k : k0;
				k1 = std::max(k1, k);
				level_moved = level_moved || lv;
			}
		}
		if (k0 >= 0) {
			river_moved[ri] = level_moved ? 1 : river_moved[ri];
			double x0 = 1e30, z0 = 1e30, x1 = -1e30, z1 = -1e30;
			// The bank's chute shoulder reaches CHUTE_SHOULDER_M of arc above the line it follows.
			int kb = std::max(0, k0 - 1);
			while (kb > 0 && r.l.s[k0] - r.l.s[kb] <= CHUTE_SHOULDER_M) {
				kb--;
			}
			for (int k = kb; k <= std::min(r.l.n() - 1, k1 + 1); k++) {
				x0 = std::min(x0, r.l.x[k]);
				x1 = std::max(x1, r.l.x[k]);
				z0 = std::min(z0, r.l.z[k]);
				z1 = std::max(z1, r.l.z[k]);
			}
			double reach = r.hw + STAGES[S_CARVE].reach_m;
			moved.add(g.rect_world(x0 - reach, z0 - reach, x1 + reach, z1 + reach), g);
		}
		if (r.falls.size() != o->falls.size() || !std::equal(r.falls.begin(), r.falls.end(), o->falls.begin())) {
			falls_changed = true;
		}
	};
	for (int ri : water.order) {
		visit(ri, false);
	}
	// GAP-P2 (card terraform-p3-water): each pond's level as its rim holds it once the rivers beside it
	// are carved, found every derive (a few hundred rim points against the rivers near it), so a kept
	// pond and a solved one agree. Where it moved from the level the rivers above were solved with, the
	// rivers that flow into it (and theirs, in order) are solved again; a river so moved is not fed back
	// into another pond's rim (one round: that takes a pond beside a river that flows into a pond).
	bool again = false;
	std::vector<char> rim_moved(water.ponds.size(), 0);
	for (int i = 0; i < int(water.ponds.size()); i++) {
		Pond &p = water.ponds[i];
		float carved = pond_carved_level(water, i, g, H0.data());
		auto it = old_pond.find(p.id);
		if (std::memcmp(&carved, &p.level, sizeof(float)) != 0) {
			p.level = carved;
			rim_moved[i] = 1;
			again = true;
		}
		if (it == old_pond.end() || std::memcmp(&p.level, &old.ponds[it->second].level, sizeof(float)) != 0) {
			moved.add(p.rect, g);
		}
	}
	if (!again) {
		return;
	}
	std::vector<char> redone(water.rivers.size(), 0);
	for (int ri : water.order) {
		const River &r = water.rivers[ri];
		redo[ri] = (r.recv_pond >= 0 && rim_moved[r.recv_pond]) || (r.recv_river >= 0 && redone[r.recv_river]);
		if (!redo[ri]) {
			continue;
		}
		std::vector<float> before = r.level;
		visit(ri, true);
		redone[ri] = before != water.rivers[ri].level ? 1 : 0;
	}
}

/// Adds to `into` the world bbox, grown by `reach` meters, of the points of `l` where the
/// per-point values a and b differ (and one point either side); false when none differ.
static bool line_change(const Grid &g, const Line &l, const std::vector<float> &a, const std::vector<float> &b,
		double reach, Dirty &into) {
	int k0 = -1, k1 = -1;
	for (int k = 0; k < l.n(); k++) {
		if (std::memcmp(&a[k], &b[k], sizeof(float)) != 0) {
			k0 = k0 < 0 ? k : k0;
			k1 = k;
		}
	}
	if (k0 < 0) {
		return false;
	}
	double x0 = 1e30, z0 = 1e30, x1 = -1e30, z1 = -1e30;
	for (int k = std::max(0, k0 - 1); k <= std::min(l.n() - 1, k1 + 1); k++) {
		x0 = std::min(x0, l.x[k]);
		x1 = std::max(x1, l.x[k]);
		z0 = std::min(z0, l.z[k]);
		z1 = std::max(z1, l.z[k]);
	}
	into.add(g.rect_world(x0 - reach, z0 - reach, x1 + reach, z1 + reach), g);
	return true;
}

// Stage 3b's line solve: rebuilds the paths, re-grades each one whose read points the change in
// H1 or WL hits (or that an edit or a new shape touched), and seeds the stage's own region where a
// profile moved (its arc bbox grown by the half width and the stage's reach).
void TerraDerive::solve_paths(Pass &ps) {
	const Dirty &hit = ps.hit;
	Dirty &own = ps.own[S_PATHS];
	const double reach = STAGES[S_PATHS].reach_m;
	std::vector<PathL> old_paths = std::move(paths);
	paths.clear();
	for (const Prim *pp : ps.stage_p[S_PATHS]) {
		const Prim &p = *pp;
		if (p.d.size() >= 6) {
			PathL pl;
			path_geometry(pl, p, g);
			if (pl.l.n() >= 2) {
				paths.push_back(pl);
			}
		}
	}
	for (PathL &p : paths) {
		const PathL *o = nullptr;
		for (const PathL &q : old_paths) {
			if (q.id == p.id) {
				o = &q;
			}
		}
		bool same = o && o->l.x == p.l.x && o->l.z == p.l.z && o->hw == p.hw;
		if (ps.full || !same || changed_ids.count(p.id) || reads_hit(hit, g, p.rx, p.rz)) {
			solve_path(p, g, H1.data());
		} else {
			p.prof = o->prof;
		}
		if (same) {
			line_change(g, p.l, p.prof, o->prof, p.hw + reach, own);
		}
	}
}

// The paint stage's items: the coats and the solved paths with a surface, merged in document order
// (both lists point into `prims`, which is in document order).
void TerraDerive::paint_items(Pass &ps) {
	const std::vector<const Prim *> &coats = ps.stage_p[S_PAINT];
	const std::vector<Rect> &coat_r = ps.stage_r[S_PAINT];
	std::vector<const Prim *> path_p;
	std::vector<const PathL *> path_l;
	for (const Prim *pp : ps.stage_p[S_PATHS]) {
		for (const PathL &l : paths) {
			if (l.id == pp->id && pp->d.size() >= 2) {
				path_p.push_back(pp);
				path_l.push_back(&l);
				break;
			}
		}
	}
	size_t a = 0, b = 0;
	while (a < coats.size() || b < path_p.size()) {
		if (b >= path_p.size() || (a < coats.size() && coats[a] < path_p[b])) {
			ps.paint_p.push_back(coats[a]);
			ps.paint_l.push_back(nullptr);
			ps.paint_r.push_back(coat_r[a]);
			a++;
		} else {
			ps.paint_p.push_back(path_p[b]);
			ps.paint_l.push_back(path_l[b]);
			ps.paint_r.push_back(path_l[b]->rect);
			b++;
		}
	}
	// The held coat's cache serves this derive when its coat is still a paint item; its blocks are
	// rebuilt when the coat's place among the items moved (an edit would have dropped them already;
	// this is the backstop) or on a whole-map derive.
	if (coat_cache.id >= 0) {
		int c = -1;
		for (size_t k = 0; k < ps.paint_p.size(); k++) {
			if (!ps.paint_l[k] && ps.paint_p[k]->id == coat_cache.id) {
				c = int(k);
				break;
			}
		}
		if (c < 0) {
			coat_cache.clear();
			return;
		}
		if (c != coat_cache.index || int(coat_cache.blocks.size()) != g.ntiles() || ps.full) {
			int id = coat_cache.id;
			coat_cache.clear();
			coat_cache.id = id;
			coat_cache.index = c;
			coat_cache.blocks.resize(g.ntiles());
		}
		ps.cache = &coat_cache;
	}
}

// Stage 4's line solve: rebuilds the walls, re-solves each pad whose read points the change in Hp
// or WL hits (or that an edit or a new shape touched), and seeds the stage's own region where a
// pad or its solid runs moved (grown by the thickness and the stage's reach).
void TerraDerive::solve_walls(Pass &ps) {
	const Dirty &hit = ps.hit;
	Dirty &own = ps.own[S_FOOTPRINTS];
	const double reach = STAGES[S_FOOTPRINTS].reach_m;
	const bool full = ps.full;
	std::vector<Wall> old_walls = std::move(walls);
	walls.clear();
	for (const Prim *pp : ps.stage_p[S_FOOTPRINTS]) {
		const Prim &p = *pp;
		if (p.d.size() >= 6) {
			Wall wl;
			wall_geometry(wl, p, g);
			if (wl.l.n() >= 2) {
				walls.push_back(wl);
			}
		}
	}
	bool &walls_changed = ps.walls_changed;
	walls_changed = old_walls.size() != walls.size();
	for (Wall &w : walls) {
		const Wall *o = nullptr;
		for (const Wall &q : old_walls) {
			if (q.id == w.id) {
				o = &q;
			}
		}
		bool same = o && o->l.x == w.l.x && o->l.z == w.l.z && o->thick == w.thick && o->height == w.height;
		if (full || !same || changed_ids.count(w.id) || reads_hit(hit, g, w.rx, w.rz)) {
			solve_wall(w, g, Hp.data(), WL.data());
		} else {
			w.pad = o->pad;
			w.solid = o->solid;
		}
		if (!same) {
			walls_changed = true;
			continue;
		}
		std::vector<float> sa(w.solid.begin(), w.solid.end()), sb(o->solid.begin(), o->solid.end());
		bool moved = line_change(g, w.l, w.pad, o->pad, w.thick + reach, own);
		moved = line_change(g, w.l, sa, sb, w.thick + reach, own) || moved;
		walls_changed = walls_changed || moved;
	}
}
uint8_t *TerraDerive::array_data(int a) {
	switch (a) {
		case A_HRAW:
			return reinterpret_cast<uint8_t *>(Hraw.data());
		case A_SW:
			return reinterpret_cast<uint8_t *>(SW.data());
		case A_H0:
			return reinterpret_cast<uint8_t *>(H0.data());
		case A_H1:
			return reinterpret_cast<uint8_t *>(H1.data());
		case A_WL:
			return reinterpret_cast<uint8_t *>(WL.data());
		case A_LN:
			return reinterpret_cast<uint8_t *>(LN.data());
		case A_HP:
			return reinterpret_cast<uint8_t *>(Hp.data());
		case A_PM:
			return PM.data();
		case A_H2:
			return reinterpret_cast<uint8_t *>(H2.data());
		case A_FM:
			return FM.data();
		case A_WM:
			return WM.data();
		case A_SL:
			return reinterpret_cast<uint8_t *>(SL.data());
		case A_DW:
			return reinterpret_cast<uint8_t *>(DW.data());
		case A_DP:
			return reinterpret_cast<uint8_t *>(DP.data());
		case A_DF:
			return reinterpret_cast<uint8_t *>(DF.data());
		case A_HB:
			return reinterpret_cast<uint8_t *>(HB.data());
		case A_CV:
			return reinterpret_cast<uint8_t *>(CV.data());
		case A_PI:
			return PI.data();
		case A_PW:
			return PW.data();
		case A_CT:
			return CT.data();
		case A_HM:
			return HM.data();
		case A_SHB:
			return reinterpret_cast<uint8_t *>(SHB.data());
		case A_SHS:
			return reinterpret_cast<uint8_t *>(SHS.data());
		case A_SHG:
			return reinterpret_cast<uint8_t *>(SHG.data());
		case A_SHT:
			return reinterpret_cast<uint8_t *>(SHT.data());
		case A_SHD:
			return SHD.data();
		case A_RF:
			return reinterpret_cast<uint8_t *>(RF.data());
		case A_WD:
			return WD.data();
		case A_ZN:
			return ZN.data();
		case A_ZC:
			return ZC.data();
		default:
			return nullptr;
	}
}

void TerraDerive::rect_body(int stage, const Rect &r, const Pass &ps) {
	switch (stage) {
		case S_COMPOSE: {
			StampOut out;
			out.H = Hraw.data();
			out.SW = SW.data();
			if (ps.tail) {
				// The held tail: only the new dabs, over the composed heights they add to.
				const Rect b = ps.tail_r.inter(r);
				if (!b.empty()) {
					ps.tail_k->apply(*ps.tail, g, b, out);
				}
			} else {
				compose_stamp_rect_fast(ps, g, r, out);
			}
			break;
		}
		case S_SMOOTH: {
			// From the passes run_rect ran once over the region (smooth_f holds r).
			const int fw = smooth_f.x1 - smooth_f.x0;
			for (int j = r.y0; j < r.y1; j++) {
				std::memcpy(H0.data() + int64_t(j) * g.w + r.x0,
						&smooth_H[size_t(j - smooth_f.y0) * fw + (r.x0 - smooth_f.x0)], size_t(r.x1 - r.x0) * sizeof(float));
			}
			break;
		}
		case S_CARVE:
			carve_rect(water, g, r, H0.data(), H1.data(), WL.data(), LN.data());
			break;
		case S_PATHS:
			path_rect(paths, g, r, H1.data(), WL.data(), Hp.data(), PM.data());
			break;
		case S_FOOTPRINTS:
			pad_rect(walls, g, r, Hp.data(), WL.data(), H2.data(), FM.data(), WM.data());
			break;
		case S_SLOPE:
			slope_rect(g, r, H2.data(), SL.data());
			break;
		case S_DISTANCES:
			edt_rect(g, r, WM.data(), DIST_CAP_WATER, DW.data());
			edt_rect(g, r, PM.data(), DIST_CAP_PATH, DP.data());
			edt_rect(g, r, FM.data(), DIST_CAP_FOOT, DF.data());
			break;
		case S_LOOK:
			look_rect(g, r, H2.data(), HB.data(), CV.data());
			break;
		case S_PAINT:
			paint_rect(ps.paint_p, ps.paint_l, ps.paint_r, g, r, PI.data(), PW.data(), ps.cache);
			break;
		case S_RULES:
			ttopen::rules_rect_fast(rules, g, r, field_inputs(), CT.data());
			break;
		case S_HOLES: {
			StampOut out;
			out.HM = HM.data();
			stamp_rect(ps.stage_p[S_HOLES], ps.stage_k[S_HOLES], ps.stage_r[S_HOLES], g, r, out);
			break;
		}
		default: {
			// The Painted stages, over the document samples of the derive rect.
			const Rect d = doc_rect(r).clip(pplan.w, pplan.h);
			const PaintedIn pin = painted_in();
			switch (stage) {
				case S_SHADE_BLUR:
					shade_blur_raw(pplan, pin, d, SHB.data());
					break;
				case S_SHADE_SMOOTH:
					shade_blur(pplan, SHB.data(), d, SHS.data());
					break;
				case S_SHADE_GRADIENT:
					shade_gradient(pplan, SHS.data(), d, SHG.data());
					break;
				case S_SHADE_STEEP:
					shade_steep(pplan, pin, d, SHT.data());
					break;
				case S_SHADE_PACK:
					shade_pack(pplan, SHG.data(), SHT.data(), d, SHD.data());
					break;
				case S_RULE_FIELDS:
					rule_fields_block(pplan, pin, d, RF.data());
					break;
				case S_WET:
					wet_rect(pplan, rules, g, field_inputs(), d, WD.data());
					break;
				case S_ZONE:
					if (pplan.zone) {
						zone_rect(pplan, pin, d, ZN.data(), ZC.data());
					}
					break;
				default:
					break;
			}
			break;
		}
	}
}

PaintedIn TerraDerive::painted_in() const {
	PaintedIn in;
	in.H2 = H2.data();
	in.PI = PI.data();
	in.PW = PW.data();
	in.pitch = g.w;
	in.WD = WD.size() == size_t(pplan.w) * pplan.h * 4 && !WD.empty() ? WD.data() : nullptr;
	return in;
}

FieldInputs TerraDerive::field_inputs() const {
	return FieldInputs{ H2.data(), WL.data(), SL.data(), DW.data(), DP.data(), DF.data(), PW.data(), PM.data(),
		PI.data(), CV.data(), LN.data() };
}

int TerraDerive::run_rect(const StageDef &s, const Dirty &region, Pass &ps) {
	std::vector<int> outs;
	for (int a = 0; a < A_COUNT; a++) {
		if ((s.writes & bit(a)) && (ARRAYS[a].kind == K_SAMPLES || ARRAYS[a].kind == K_DOC)) {
			outs.push_back(a);
			ps.changed[a].init(g);
		}
	}
	// A document-grid array is snapshot and diffed over the document samples of the rect, on the
	// document grid; its change goes back in derive samples.
	Grid dg;
	dg.w = pplan.w;
	dg.h = pplan.h;
	std::vector<int> tiles = region.tiles();
	if (s.id == S_SMOOTH && !tiles.empty()) {
		// The smooth passes once, over the bounding rect of the region's rects, row-parallel; each
		// tile's body copies its rect (the same bits as passes of its own; terra::smooth_passes).
		Rect b;
		for (int t : tiles) {
			b = b.unite(region.t[t]);
		}
		const ParFor par = [this](int n, const std::function<void(int)> &fn) { pool->run(n, fn); };
		smooth_passes(g, b, Hraw.data(), SW.data(), par, smooth_f, smooth_H);
	}
	std::vector<bool> use_const_diff(outs.size(), false);
	for (size_t q = 0; q < outs.size(); q++) {
		use_const_diff[q] = ps.full && fresh_init[outs[q]];
	}
	pool->run(int(tiles.size()), [&](int k) {
		int t = tiles[k];
		const Rect &r = region.t[t];
		const Rect d = doc_rect(r).clip(pplan.w, pplan.h);
		thread_local std::vector<std::vector<uint8_t>> tl_old;
		if (tl_old.size() < outs.size()) {
			tl_old.resize(outs.size());
		}
		for (size_t q = 0; q < outs.size(); q++) {
			if (use_const_diff[q]) {
				continue;
			}
			const bool doc = ARRAYS[outs[q]].kind == K_DOC;
			if (!doc || !d.empty()) {
				snap_bytes(array_data(outs[q]), ARRAYS[outs[q]].bytes, doc ? dg : g, doc ? d : r, tl_old[q]);
			}
		}
		rect_body(s.id, r, ps);
		for (size_t q = 0; q < outs.size(); q++) {
			const int a = outs[q];
			const bool is_ln = (a == A_LN);
			if (ARRAYS[a].kind != K_DOC) {
				ps.changed[a].t[t] = use_const_diff[q] ?
						diff_const_bytes(array_data(a), ARRAYS[a].bytes, g, r, is_ln, terra::NO_LEVEL) :
						diff_bytes(array_data(a), ARRAYS[a].bytes, g, r, tl_old[q]);
			} else if (!d.empty()) {
				const Rect dr = use_const_diff[q] ?
						diff_const_bytes(array_data(a), ARRAYS[a].bytes, dg, d, false, 0.0f) :
						diff_bytes(array_data(a), ARRAYS[a].bytes, dg, d, tl_old[q]);
				ps.changed[a].t[t] = derive_rect(dr);
			}
		}
	});
	if (!tiles.empty()) {
		for (int a : outs) {
			fresh_init[a] = false;
		}
	}
	// Mark changed tiles in the incremental checked-digest hashers after the parallel loop finishes.
	for (int a : outs) {
		const int slot = checked_slot(a);
		if (slot < 0) {
			continue;
		}
		for (int t : tiles) {
			if (!ps.changed[a].t[t].empty()) {
				checked_tiles[slot].mark_tile(t);
			}
		}
	}
	return int(tiles.size());
}

int TerraDerive::run_edge(const Dirty &region, Pass &ps) {
	ps.changed[A_SK].init(g);
	const int count = skirt_count(pplan);
	const PaintedIn pin = painted_in();
	std::vector<int> tiles = region.tiles();
	int ran = 0;
	for (int t : tiles) {
		const Rect d = doc_rect(region.t[t]).clip(pplan.w, pplan.h);
		ran += (d.x0 == 0 || d.y0 == 0 || d.x1 == pplan.w || d.y1 == pplan.h) ? 1 : 0;
	}
	pool->run(int(tiles.size()), [&](int k) {
		const int t = tiles[k];
		const Rect d = doc_rect(region.t[t]).clip(pplan.w, pplan.h);
		float pos[(SKIRT_RINGS + 1) * 3];
		int32_t nrm[(SKIRT_RINGS + 1) * 2];
		Rect c{ 1 << 30, 1 << 30, -(1 << 30), -(1 << 30) };
		auto visit = [&](int a, int b) {
			const int i = skirt_index(pplan, a, b);
			if (i < 0) {
				return;
			}
			skirt_sample(pplan, pin, a, b, pos, 3, nrm, 2);
			bool moved = false;
			for (int ring = 0; ring <= SKIRT_RINGS; ring++) {
				float *op = &sk_pos[(int64_t(ring) * count + i) * 3];
				int32_t *on = &sk_nrm[(int64_t(ring) * count + i) * 2];
				if (std::memcmp(op, pos + ring * 3, 12) != 0 || std::memcmp(on, nrm + ring * 2, 8) != 0) {
					std::memcpy(op, pos + ring * 3, 12);
					std::memcpy(on, nrm + ring * 2, 8);
					moved = true;
				}
			}
			if (moved) {
				// The sentinel is empty, so the first unite takes the sample's rect.
				c = c.unite(Rect{ 2 * a, 2 * b, 2 * a + 1, 2 * b + 1 });
			}
		};
		// Only the boundary rows and columns of the rect: the rest is not on the loop.
		for (int b = d.y0; b < d.y1; b++) {
			if (b == 0 || b == pplan.h - 1) {
				for (int a = d.x0; a < d.x1; a++) {
					visit(a, b);
				}
			} else {
				if (d.x0 == 0) {
					visit(0, b);
				}
				if (d.x1 == pplan.w) {
					visit(pplan.w - 1, b);
				}
			}
		}
		ps.changed[A_SK].t[t] = c.x0 > c.x1 ? Rect{} : c;
	});
	return ran;
}

Dictionary TerraDerive::derive() {
	Dictionary out = derive_now();
	if (!held) {
		start_hash();
	}
	return out;
}

size_t TerraDerive::array_bytes_size(int a) const {
	switch (a) {
		case A_HRAW:
			return Hraw.size() * sizeof(float);
		case A_SW:
			return SW.size() * sizeof(float);
		case A_H0:
			return H0.size() * sizeof(float);
		case A_H1:
			return H1.size() * sizeof(float);
		case A_WL:
			return WL.size() * sizeof(float);
		case A_LN:
			return LN.size() * sizeof(float);
		case A_HP:
			return Hp.size() * sizeof(float);
		case A_PM:
			return PM.size();
		case A_H2:
			return H2.size() * sizeof(float);
		case A_FM:
			return FM.size();
		case A_WM:
			return WM.size();
		case A_SL:
			return SL.size() * sizeof(float);
		case A_DW:
			return DW.size() * sizeof(float);
		case A_DP:
			return DP.size() * sizeof(float);
		case A_DF:
			return DF.size() * sizeof(float);
		case A_HB:
			return HB.size() * sizeof(float);
		case A_CV:
			return CV.size() * sizeof(float);
		case A_PI:
			return PI.size();
		case A_PW:
			return PW.size();
		case A_CT:
			return CT.size();
		case A_HM:
			return HM.size();
		case A_SHB:
			return SHB.size() * sizeof(float);
		case A_SHS:
			return SHS.size() * sizeof(float);
		case A_SHG:
			return SHG.size() * sizeof(float);
		case A_SHT:
			return SHT.size() * sizeof(float);
		case A_SHD:
			return SHD.size();
		case A_RF:
			return RF.size() * sizeof(float);
		case A_WD:
			return WD.size();
		case A_ZN:
			return ZN.size();
		case A_ZC:
			return ZC.size();
		default:
			return 0;
	}
}

void TerraDerive::ensure_intermediates() {
	if (!intermediates_released || g.w <= 0 || g.h <= 0) {
		return;
	}
	join_hash();
	const size_t n = size_t(g.w) * size_t(g.h);
	for (std::vector<float> *a : { &Hraw, &SW, &H0, &H1, &Hp, &SL, &DW, &DP, &DF, &HB, &CV }) {
		a->assign(n, 0.0f);
	}
	LN.assign(n, terra::NO_LEVEL);
	for (std::vector<uint8_t> *a : { &PM, &FM }) {
		a->assign(n, 0);
	}
	for (std::vector<uint8_t> *a : { &PI, &PW, &CT }) {
		a->assign(n * 4, 0);
	}
	for (int a : { int(A_HRAW), int(A_SW), int(A_H0), int(A_H1), int(A_LN), int(A_HP), int(A_SL), int(A_DW),
				 int(A_DP), int(A_DF), int(A_HB), int(A_CV), int(A_PM), int(A_FM), int(A_PI), int(A_PW), int(A_CT) }) {
		fresh_init[a] = true;
	}
	if (pplan.on && pplan.w > 0 && pplan.h > 0) {
		const size_t dn = size_t(pplan.w) * size_t(pplan.h);
		for (std::vector<float> *a : { &SHB, &SHS, &SHT }) {
			a->assign(dn, 0.0f);
		}
		SHG.assign(dn * 3, 0.0f);
		RF.assign(dn * 2, 0.0f);
		WD.assign(dn * 4, 0);
		SHD.assign(dn * 8, 0);
		ZN.assign(dn * 4, 0);
		ZC.assign(dn, 0);
		for (int a : { int(A_SHB), int(A_SHS), int(A_SHG), int(A_SHT), int(A_SHD), int(A_RF), int(A_WD), int(A_ZN),
					 int(A_ZC) }) {
			fresh_init[a] = true;
		}
	}
	intermediates_released = false;
	tail_broken = true;
	for (int c = 0; c < 3; c++) {
		checked_tiles[c].reset(g.ntiles());
	}
	seed_all();
	if (pplan.on) {
		seeds[A_PAINTED_PLAN].add(g.all(), g);
	}
}

int64_t TerraDerive::release_intermediates() {
	if (async_running || intermediates_released || g.w <= 0 || g.h <= 0) {
		return 0;
	}
	// Finish any pending checked-digest hash before freeing CT so checked_digests() stays valid.
	if (hash_thread.joinable()) {
		hash_thread.join();
	}
	if (checked_gen != gen && !H2.empty() && !WL.empty() && !CT.empty()) {
		Dictionary d;
		if (hash_checked(d)) {
			checked = d;
			checked_gen = gen;
		}
	}
	const int64_t before = memory_bytes();
	auto drop_f = [](std::vector<float> &v) { std::vector<float>().swap(v); };
	auto drop_u8 = [](std::vector<uint8_t> &v) { std::vector<uint8_t>().swap(v); };
	for (std::vector<float> *a :
			{ &Hraw, &SW, &H0, &H1, &LN, &Hp, &SL, &DW, &DP, &DF, &HB, &CV, &SHB, &SHS, &SHG, &SHT, &RF, &smooth_H }) {
		drop_f(*a);
	}
	for (std::vector<uint8_t> *a : { &PM, &FM, &PI, &PW, &CT, &SHD, &WD, &ZN, &ZC }) {
		drop_u8(*a);
	}
	coat_cache.clear();
	coat_cache.blocks.shrink_to_fit();
	intermediates_released = true;
	return std::max<int64_t>(0, before - memory_bytes());
}

bool TerraDerive::has_intermediates() const {
	return !intermediates_released;
}

bool TerraDerive::restore_intermediates() {
	if (async_running) {
		return false;
	}
	if (!intermediates_released) {
		return true;
	}
	ensure_intermediates();
	derive();
	return true;
}

Dictionary TerraDerive::derive_now() {
	// The hash thread reads what this writes (a no-op on the async derive's thread: derive_async
	// joined it).
	join_hash();
	const bool restored = intermediates_released;
	if (restored) {
		ensure_intermediates();
	}
	gen++;
	Clock::time_point t_all = Clock::now();
	Pass ps;
	ps.full = seed_rules && seeds[A_COMPOSE_PRIMS].samples() == int64_t(g.w) * g.h;
	if (seed_rules) {
		seeds[A_RULE_TABLE].add(g.all(), g);
	}
	for (int a = 0; a < A_COUNT; a++) {
		ps.changed[a].init(g);
		if (ARRAYS[a].kind == K_INPUT) {
			ps.changed[a] = seeds[a];
		}
	}
	for (Dirty &d : ps.own) {
		d.init(g);
	}
	for (const Prim &p : prims) {
		const KindDef *k = kind_def(p.type);
		if (!k) {
			continue;
		}
		ps.stage_p[k->stage].push_back(&p);
		ps.stage_k[k->stage].push_back(k);
		ps.stage_r[k->stage].push_back(k->shape() == KIND_STAMP ? influence(p) : Rect{});
		if (k->stage == S_COMPOSE) {
			if (k->id == KIND_LEVEL_ID) {
				auto pl = std::make_unique<ttopen::PreparedLevel>();
				ttopen::prepare_level(p, *pl);
				ps.compose_levels.push_back(std::move(pl));
			} else {
				ps.compose_levels.push_back(nullptr);
			}
		}
		if (is_river_kind(p.type)) {
			ps.river_p.push_back(&p);
		} else if (is_pond_kind(p.type)) {
			ps.pond_p.push_back(&p);
		}
	}
	Dirty all;
	all.init(g);
	all.add(g.all(), g);
	// Propagate dirty compose rects through any kind 23 (erode) primitive's stencil halo so edits
	// to earlier compose primitives beside a TILE=128 seam dirty every affected eroded sample.
	if (!ps.full) {
		const auto &ck = ps.stage_k[S_COMPOSE];
		const auto &cr = ps.stage_r[S_COMPOSE];
		for (size_t k = 0; k < ck.size(); k++) {
			if (ck[k]->id != KIND_ERODE) {
				continue;
			}
			const Rect er = cr[k];
			if (er.empty()) {
				continue;
			}
			const Rect er_in = er.grow(ERODE_HALO).clip(g.w, g.h);
			if (!ps.changed[A_COMPOSE_PRIMS].hits(er_in)) {
				continue;
			}
			Dirty extra;
			extra.init(g);
			for (const Rect &dr : ps.changed[A_COMPOSE_PRIMS].t) {
				if (dr.empty()) {
					continue;
				}
				const Rect hit = dr.inter(er_in);
				if (!hit.empty()) {
					extra.add(hit.grow(ERODE_HALO).inter(er), g);
				}
			}
			ps.changed[A_COMPOSE_PRIMS].merge(extra, g);
		}
	}
	Dictionary usec, work;
	// The held tail (tail_id): the stroke's new dabs alone, when it is the last compose primitive.
	Prim tail;
	const std::vector<const Prim *> &composed = ps.stage_p[S_COMPOSE];
	if (!ps.full && !tail_broken && tail_id >= 0 && !composed.empty() && composed.back()->id == tail_id &&
			composed.back()->type == KIND_STROKE && tail_from <= composed.back()->d.size()) {
		tail.id = tail_id;
		tail.type = KIND_STROKE;
		tail.d.assign(composed.back()->d.begin() + tail_from, composed.back()->d.end());
		ps.tail = &tail;
		ps.tail_k = ps.stage_k[S_COMPOSE].back();
		ps.tail_r = influence(tail);
	}
	work["compose_tail"] = ps.tail ? int(tail.d.size() / 5) : -1;
	tail_id = -1;
	tail_broken = false;
	for (const StageDef &s : STAGES) {
		Clock::time_point t0 = Clock::now();
		if (s.id >= S_PAINTED_FIRST && !pplan.on) {
			// No plan yet: the Painted stages wait (set_painted_plan re-runs them whole).
			work[s.name] = 0;
			usec[s.name] = 0;
			continue;
		}
		if (s.shape == SHAPE_EDGE) {
			work[s.name] = run_edge(ps.full ? all : stage_region(s, ps.changed, ps.own[s.id], g), ps);
			usec[s.name] = us_since(t0);
			continue;
		}
		if (s.shape != SHAPE_RECT) {
			ps.hit = stage_read_change(s, ps.changed, g);
		}
		switch (s.id) {
			case S_WATER:
				// The record changed where the edits touched a body, and where the solve moves a level.
				ps.changed[A_LEVELS] = ps.changed[A_WATER_PRIMS];
				solve_water(ps);
				work["water_solved"] = ps.solved;
				break;
			case S_PATHS:
				solve_paths(ps);
				break;
			case S_FOOTPRINTS:
				solve_walls(ps);
				break;
			case S_PAINT:
				paint_items(ps);
				break;
			default:
				break;
		}
		if (s.defer) {
			// A held frame defers the stage (set_held: the rule fields, the wet dressing); the next derive
			// runs what waited too. Never defer on a lazy restore from release_intermediates(), or freshly
			// re-allocated arrays (e.g. RF) would stay zeroed across a held live edit and save.
			Dirty &waiting = deferred[s.id];
			if (waiting.t.size() != size_t(g.ntiles())) {
				waiting.init(g);
			}
			Dirty region = ps.full ? all : stage_region(s, ps.changed, ps.own[s.id], g);
			region.merge(waiting, g);
			if (held && !restored) {
				waiting = region;
				work[s.name] = 0;
			} else {
				waiting.clear();
				work[s.name] = run_rect(s, region, ps);
			}
		} else if (s.shape != SHAPE_GRAPH) {
			work[s.name] = run_rect(s, ps.full ? all : stage_region(s, ps.changed, ps.own[s.id], g), ps);
		}
		// A sample set from outside the chain (debug_set_sample) counts as changed by its writer.
		for (int a = 0; a < A_COUNT; a++) {
			if ((s.writes & bit(a)) && ARRAYS[a].kind == K_SAMPLES) {
				ps.changed[a].merge(seeds[a], g);
			}
		}
		usec[s.name] = us_since(t0);
	}

	auto tiles_of = [&](Dirty d) {
		Dirty grown = d.dilate(1, g);
		std::vector<int> t = grown.tiles();
		PackedInt32Array out;
		for (int v : t) {
			out.push_back(v);
		}
		return out;
	};
	auto changed_in = [&](std::initializer_list<int> arrays) {
		Dirty d;
		d.init(g);
		for (int a : arrays) {
			d.merge(ps.changed[a], g);
		}
		return d;
	};
	const Dirty &chg5 = ps.changed[A_H2];
	Dirty hz = changed_in({ A_H2, A_H1, A_WL });
	Dictionary out;
	out["tiles_height"] = tiles_of(hz);
	out["tiles_control"] = tiles_of(ps.changed[A_CT]);
	out["tiles_fields"] = tiles_of(changed_in({ A_SL, A_DW, A_DP, A_DF }));
	out["tiles_look"] = tiles_of(changed_in({ A_HB, A_CV }));
	// Collision tiles hold samples [128 t, 128 t + 129): a changed ground sample is in its own tile,
	// and in the tile before it on an axis where it is that tile's shared last row or column.
	{
		std::vector<char> mark(g.ntiles(), 0);
		Dirty col_chg = changed_in({ A_H2, A_HM });
		for (int t = 0; t < g.ntiles(); t++) {
			const Rect &c = col_chg.t[t];
			if (c.empty()) {
				continue;
			}
			int ix = t % g.tx, iy = t / g.tx;
			bool left = ix > 0 && c.x0 == ix * TILE, up = iy > 0 && c.y0 == iy * TILE;
			mark[t] = 1;
			mark[t - (left ? 1 : 0)] = 1;
			mark[t - (up ? g.tx : 0)] = 1;
			mark[t - (left ? 1 : 0) - (up ? g.tx : 0)] = 1;
		}
		PackedInt32Array tc;
		for (int t = 0; t < g.ntiles(); t++) {
			if (mark[t]) {
				tc.push_back(t);
			}
		}
		out["tiles_collision"] = tc;
	}
	out["falls_changed"] = ps.falls_changed || ps.full;
	out["walls_changed"] = ps.walls_changed || ps.full;
	out["changed_samples"] = hz.samples();
	{
		// The bridge's changed region (TerraSession.take_changed): every tile's changed H2 sub-rect.
		Rect u;
		for (const Rect &c : chg5.t) {
			u = u.unite(c);
		}
		out["h2_rect"] = u.empty() ? Rect2i() : Rect2i(u.x0, u.y0, u.x1 - u.x0, u.y1 - u.y0);
		Rect hu;
		for (const Rect &c : ps.changed[A_HM].t) {
			hu = hu.unite(c);
		}
		out["hole_rect"] = hu.empty() ? Rect2i() : Rect2i(hu.x0, hu.y0, hu.x1 - hu.x0, hu.y1 - hu.y0);
		// The displaced grid's heights layer (tile_bytes kind 4) also carries the carve's level, the
		// ground before it (card river-walls), and the 1-bit hole mask in .a: its changed region adds
		// LN's, H0's, H1's and HM's.
		Rect gu = u;
		for (int a : { int(A_LN), int(A_H0), int(A_H1), int(A_HM) }) {
			for (const Rect &c : ps.changed[a].t) {
				gu = gu.unite(c);
			}
		}
		out["grid_rect"] = gu.empty() ? Rect2i() : Rect2i(gu.x0, gu.y0, gu.x1 - gu.x0, gu.y1 - gu.y0);
		// The bridge's paint region: every tile's changed PI or PW sub-rect.
		Rect pu;
		for (int a : { int(A_PI), int(A_PW) }) {
			for (const Rect &c : ps.changed[a].t) {
				pu = pu.unite(c);
			}
		}
		out["paint_rect"] = pu.empty() ? Rect2i() : Rect2i(pu.x0, pu.y0, pu.x1 - pu.x0, pu.y1 - pu.y0);
		// The water layer's changed region (derive samples): the tiles WaterGrid re-uploads. tile_bytes
		// kind 7 reads WL, LN and H2, so a change to any of them moves the layer: a pond's carve wets
		// cells inside its old reach without moving WL (the control zone already stood at the level
		// there, dry over higher ground), and only H2 says so.
		Rect wu;
		for (int a : { int(A_WL), int(A_LN), int(A_H2) }) {
			for (const Rect &c : ps.changed[a].t) {
				wu = wu.unite(c);
			}
		}
		out["wl_rect"] = wu.empty() ? Rect2i() : Rect2i(wu.x0, wu.y0, wu.x1 - wu.x0, wu.y1 - wu.y0);
		// The Painted outputs' changed rects, in DOCUMENT samples (what their consumers update).
		Dictionary painted;
		for (int a : { int(A_SHD), int(A_RF), int(A_WD), int(A_ZN), int(A_ZC), int(A_SK) }) {
			Rect u;
			for (const Rect &c : ps.changed[a].t) {
				u = u.unite(c);
			}
			const Rect d = doc_rect(u);
			painted[ARRAYS[a].name] = d.empty() ? Rect2i() : Rect2i(d.x0, d.y0, d.x1 - d.x0, d.y1 - d.y0);
		}
		out["painted"] = painted;
	}
	usec["total"] = us_since(t_all);
	out["usec"] = usec;
	out["work"] = work;

	for (Dirty &d : seeds) {
		d.clear();
	}
	seed_rules = false;
	changed_ids.clear();
	return out;
}

int64_t TerraDerive::tiles_x() const {
	return g.tx;
}

int64_t TerraDerive::tiles_y() const {
	return g.ty;
}

// The least the water's carve lowers a sample (m) for kind 4 to name its level: a bank the carve
// barely touched is no carved wall.
static constexpr float CARVE_MARK_M = 0.02f;

PackedByteArray TerraDerive::tile_bytes(int64_t tile, int64_t kind) const {
	constexpr int L = TILE + 2;
	PackedByteArray out;
	if (tile < 0 || tile >= g.ntiles()) {
		return out;
	}
	if (kind == 5 || kind == 6 || kind == 8 || kind == 9 || kind == 10) {
		// Document-grid tile layers, (TILE / 2 + 2) squared with a one-sample apron:
		// 5 = RF (RGF, 8B), 6 = WD (RGBA8, 4B), 8 = SHD (RGBA16F, 8B), 9 = ZN (RGBA8, 4B), 10 = ZC (R8, 1B).
		constexpr int D = TILE / 2 + 2;
		int arr_id = A_RF;
		if (kind == 6) {
			arr_id = A_WD;
		} else if (kind == 8) {
			arr_id = A_SHD;
		} else if (kind == 9) {
			arr_id = A_ZN;
		} else if (kind == 10) {
			arr_id = A_ZC;
		}
		const int bytes = int(ARRAYS[arr_id].bytes);
		out.resize(D * D * bytes);
		std::memset(out.ptrw(), 0, size_t(out.size()));
		const size_t want_bytes = size_t(pplan.w) * size_t(pplan.h) * size_t(bytes);
		const uint8_t *src = array_data_c(arr_id);
		const bool disabled = !pplan.on || src == nullptr || array_bytes_size(arr_id) < want_bytes ||
				((kind == 9 || kind == 10) && !pplan.zone) || (kind == 10 && !pplan.char_any);
		if (disabled) {
			return out;
		}
		uint8_t *w = out.ptrw();
		const int ox = int(tile % g.tx) * (TILE / 2) - 1, oy = int(tile / g.tx) * (TILE / 2) - 1;
		const bool fast_x = (ox >= 0 && ox + D <= pplan.w);
		const bool fast_inner_x = (!fast_x && ox + 1 >= 0 && ox + D - 1 <= pplan.w);
		const size_t row_bytes = size_t(D) * size_t(bytes);
		const size_t inner_bytes = size_t(D - 2) * size_t(bytes);
		for (int ly = 0; ly < D; ly++) {
			const int y = std::clamp(oy + ly, 0, pplan.h - 1);
			const uint8_t *srow = src + int64_t(y) * pplan.w * bytes;
			uint8_t *drow = w + size_t(ly) * row_bytes;
			if (fast_x) {
				std::memcpy(drow, srow + int64_t(ox) * bytes, row_bytes);
			} else if (fast_inner_x) {
				const int x0 = std::clamp(ox, 0, pplan.w - 1);
				const int x1 = std::clamp(ox + D - 1, 0, pplan.w - 1);
				std::memcpy(drow, srow + int64_t(x0) * bytes, size_t(bytes));
				std::memcpy(drow + size_t(bytes), srow + int64_t(ox + 1) * bytes, inner_bytes);
				std::memcpy(drow + size_t(D - 1) * size_t(bytes), srow + int64_t(x1) * bytes, size_t(bytes));
			} else {
				for (int lx = 0; lx < D; lx++) {
					const int x = std::clamp(ox + lx, 0, pplan.w - 1);
					std::memcpy(drow + size_t(lx) * size_t(bytes), srow + int64_t(x) * bytes, size_t(bytes));
				}
			}
		}
		return out;
	}
	int bpp = kind == 4 ? 16 : (kind == 0 || kind == 3 || kind == 7 ? 8 : 4);
	out.resize(L * L * bpp);
	if (H2.empty()) {
		std::memset(out.ptrw(), 0, size_t(out.size()));
		return out;
	}
	uint8_t *w = out.ptrw();
	int ox = int(tile % g.tx) * TILE - 1, oy = int(tile / g.tx) * TILE - 1;
	for (int ly = 0; ly < L; ly++) {
		int y = std::clamp(oy + ly, 0, g.h - 1);
		for (int lx = 0; lx < L; lx++) {
			int x = std::clamp(ox + lx, 0, g.w - 1);
			int64_t o = int64_t(y) * g.w + x;
			uint8_t *p = w + (ly * L + lx) * bpp;
			if (kind == 0) {
				const float wl_v = WL.empty() ? 0.0f : WL[o];
				std::memcpy(p, &H2[o], 4);
				std::memcpy(p + 4, &wl_v, 4);
			} else if (kind == 1) {
				if (CT.empty()) {
					std::memset(p, 0, 4);
				} else {
					std::memcpy(p, &CT[o * 4], 4);
				}
			} else if (kind == 4) {
				// The displaced grid's heights, and what the painted ground's gorge walls read (card
				// river-walls): the level of the water that carved the sample (its bank's LN, only
				// where the carve lowered the ground) and the ground before the carve, so a wall
				// knows its height over the water and how deep the river cut there.
				const bool reach = !LN.empty() && LN[o] > NO_LEVEL * 0.5f;
				const bool cut = !H0.empty() && !H1.empty() && H1[o] < H0[o] - CARVE_MARK_M;
				const float hole_v = !HM.empty() && HM[o] != 0 ? 1.0f : 0.0f;
				const float v[4] = { H2[o], reach && cut ? LN[o] : NO_LEVEL, H0.empty() ? H2[o] : H0[o], hole_v };
				std::memcpy(p, v, 16);
			} else if (kind == 7) {
				// The water layer (WaterGrid): the level a vertex stands at, its depth.
				const float wl_v = WL.empty() ? 0.0f : WL[o];
				const float depth = std::max(wl_v - H2[o], 0.0f);
				const bool reach = !LN.empty() && LN[o] > NO_LEVEL * 0.5f;
				const float level = reach ? LN[o] : (depth > 0.0f ? wl_v : H2[o]);
				std::memcpy(p, &level, 4);
				std::memcpy(p + 4, &depth, 4);
			} else if (kind == 3) {
				const float hb_v = HB.empty() ? 0.0f : HB[o];
				const float cv_v = CV.empty() ? 0.0f : CV[o];
				std::memcpy(p, &hb_v, 4);
				std::memcpy(p + 4, &cv_v, 4);
			} else {
				p[0] = DW.empty() ? 0 : unit_u8(DW[o] / 6.0);
				p[1] = DP.empty() ? 0 : unit_u8(DP[o] / 3.0);
				p[2] = DF.empty() ? 0 : unit_u8(DF[o] / 3.0);
				p[3] = SL.empty() ? 0 : unit_u8(SL[o] / 90.0);
			}
		}
	}
	return out;
}

bool TerraDerive::tile_has_water(int64_t tile) const {
	if (tile < 0 || tile >= g.ntiles() || WM.empty()) {
		return false;
	}
	Rect r = g.tile_rect(int(tile)).grow(1).clip(g.w, g.h);
	for (int j = r.y0; j < r.y1; j++) {
		for (int i = r.x0; i < r.x1; i++) {
			if (WM[int64_t(j) * g.w + i]) {
				return true;
			}
		}
	}
	return false;
}

double TerraDerive::height_at(double x, double z) const {
	return g.w > 1 && !H2.empty() ? g.bilinear(H2.data(), x, z) : 0.0;
}

double TerraDerive::water_at(double x, double z) const {
	return g.w > 1 && !WL.empty() ? g.bilinear(WL.data(), x, z) : 0.0;
}

bool TerraDerive::hole_at(double x, double z) const {
	if (!std::isfinite(x) || !std::isfinite(z) || g.w < 2 || g.h < 2 ||
			HM.size() < size_t(int64_t(g.w) * g.h)) {
		return false;
	}
	double fx = g.fx(x);
	double fz = g.fz(z);
	if (!std::isfinite(fx) || !std::isfinite(fz)) {
		return false;
	}
	int i = int(std::llround(std::clamp(fx, 0.0, double(g.w - 1))));
	int j = int(std::llround(std::clamp(fz, 0.0, double(g.h - 1))));
	return HM[int64_t(j) * g.w + i] != 0;
}

Dictionary TerraDerive::raycast(const Vector3 &from, const Vector3 &dir, double max_dist) const {
	Dictionary out;
	out["hit"] = false;
	Vector3 d = dir.normalized();
	double step = 0.1, prev = 0.0;
	bool prev_above = from.y > height_at(from.x, from.z);
	for (double t = 0.0; t <= max_dist; t += step) {
		Vector3 p = from + d * t;
		const double hp = height_at(p.x, p.z);
		const bool above = p.y > hp;
		if (!above && (t == 0.0 || prev_above) && !hole_at(p.x, p.z)) {
			double a = prev, b = t;
			for (int k = 0; k < 16; k++) {
				double m = (a + b) * 0.5;
				Vector3 q = from + d * m;
				if (q.y <= height_at(q.x, q.z)) {
					b = m;
				} else {
					a = m;
				}
			}
			Vector3 hit = from + d * b;
			if (!hole_at(hit.x, hit.z)) {
				out["hit"] = true;
				out["pos"] = Vector3(hit.x, height_at(hit.x, hit.z), hit.z);
				return out;
			}
		}
		prev_above = above;
		prev = t;
	}
	return out;
}

PackedFloat32Array TerraDerive::falls() const {
	PackedFloat32Array out;
	for (const River &r : water.rivers) {
		for (const Fall &f : r.falls) {
			for (double v : { f.x, f.z, f.tx, f.tz, f.top, f.bottom, f.width }) {
				out.push_back(float(v));
			}
		}
	}
	return out;
}

Array TerraDerive::walls_out() const {
	Array out;
	for (const Wall &w : walls) {
		Dictionary d;
		d["id"] = w.id;
		d["height"] = w.height;
		d["thick"] = w.thick;
		PackedFloat32Array pts;
		for (int k = 0; k < w.l.n(); k++) {
			pts.push_back(float(w.l.x[k]));
			pts.push_back(float(w.l.z[k]));
			pts.push_back(k < int(w.pad.size()) ? w.pad[k] : 0.0f);
			pts.push_back(k < int(w.solid.size()) ? float(w.solid[k]) : 1.0f);
		}
		d["pts"] = pts;
		out.push_back(d);
	}
	return out;
}

static PackedStringArray array_names(uint64_t mask) {
	PackedStringArray out;
	for (int a = 0; a < A_COUNT; a++) {
		if (mask & bit(a)) {
			out.push_back(ARRAYS[a].name);
		}
	}
	return out;
}

static int array_id(const String &name) {
	for (int a = 0; a < A_COUNT; a++) {
		if (name == ARRAYS[a].name) {
			return a;
		}
	}
	return -1;
}

Array TerraDerive::stages() const {
	static const char *SHAPES[] = { "rect", "graph", "line_rect", "edge" };
	Array out;
	for (const StageDef &s : STAGES) {
		Dictionary d;
		d["name"] = s.name;
		d["shape"] = SHAPES[s.shape];
		d["reads"] = array_names(s.reads);
		d["writes"] = array_names(s.writes);
		d["halo"] = s.halo;
		d["reach_m"] = s.reach_m;
		d["snap"] = s.snap;
		out.push_back(d);
	}
	return out;
}

Array TerraDerive::arrays() const {
	static const char *KINDS[] = { "input", "samples", "record", "doc" };
	Array out;
	for (const ArrayDef &a : ARRAYS) {
		Dictionary d;
		d["name"] = a.name;
		d["kind"] = KINDS[a.kind];
		d["bytes"] = a.bytes;
		out.push_back(d);
	}
	return out;
}

static Dictionary kind_dict(const KindDef &k) {
	static const char *SHAPES[] = { "stamp", "line", "water" };
	Dictionary d;
	d["id"] = k.id;
	d["name"] = k.name;
	d["stage"] = STAGES[k.stage].name;
	d["shape"] = SHAPES[k.shape()];
	d["header"] = k.header;
	d["stride"] = k.stride;
	return d;
}

Array TerraDerive::kinds() const {
	Array out;
	for (const KindDef &k : kind_defs()) {
		out.push_back(kind_dict(k));
	}
	return out;
}

int64_t TerraDerive::kind_conflicts() const {
	return terra::kind_conflicts();
}

Rect2 TerraDerive::kind_bounds(int64_t kind, const PackedFloat32Array &data) const {
	const KindDef *k = kind < 0 || kind > 0xFFFF ? nullptr : kind_def(int(kind));
	Prim p;
	p.type = int(kind);
	p.d.assign(data.ptr(), data.ptr() + data.size());
	double x0 = 0, z0 = 0, x1 = 0, z1 = 0;
	if (!k || p.d.empty() || !k->bounds(p, x0, z0, x1, z1)) {
		return Rect2();
	}
	return Rect2(real_t(x0), real_t(z0), real_t(x1 - x0), real_t(z1 - z0));
}

Array TerraDerive::debug_kinds_in_order(const PackedInt32Array &order) const {
	const std::vector<KindDef> &all = kind_defs();
	std::vector<KindDef> t;
	for (int64_t q = 0; q < order.size(); q++) {
		if (order[q] >= 0 && order[q] < int(all.size())) {
			insert_kind(t, all[order[q]]);
		}
	}
	Array out;
	for (const KindDef &k : t) {
		out.push_back(kind_dict(k));
	}
	return out;
}

PackedByteArray TerraDerive::array_bytes(const String &name) {
	PackedByteArray out;
	int a = array_id(name);
	if (a >= 0 && ARRAYS[a].kind == K_DOC) {
		return painted_bytes(name, Rect2i());
	}
	if (a < 0 || ARRAYS[a].kind != K_SAMPLES || g.w <= 0) {
		return out;
	}
	const int64_t n = int64_t(g.w) * g.h * ARRAYS[a].bytes;
	if (array_bytes_size(a) < size_t(n)) {
		return out;
	}
	out.resize(n);
	std::memcpy(out.ptrw(), array_data(a), size_t(n));
	return out;
}

void TerraDerive::debug_set_sample(const String &name, int64_t i, int64_t j, double value, bool dirty_all) {
	int a = array_id(name);
	if (a < 0 || ARRAYS[a].kind != K_SAMPLES || a == A_CT || i < 0 || j < 0 || i >= g.w || j >= g.h) {
		return;
	}
	if (intermediates_released) {
		restore_intermediates();
	}
	join_hash();
	gen++;
	fresh_init[a] = false;
	coat_cache.clear();
	tail_broken = true;
	int64_t o = j * g.w + i;
	if (a == A_PI || a == A_PW) {
		// Four entries a sample: the first (the strongest), which the rules read.
		array_data(a)[o * 4] = uint8_t(std::clamp(value, 0.0, 255.0));
	} else if (ARRAYS[a].bytes == 4) {
		reinterpret_cast<float *>(array_data(a))[o] = float(value);
	} else {
		array_data(a)[o] = uint8_t(std::clamp(value, 0.0, 255.0));
	}
	const int slot = checked_slot(a);
	if (slot >= 0) {
		checked_tiles[slot].mark_sample(g, int(i), int(j));
	}
	seeds[a].add(dirty_all ? g.all() : Rect{ int(i), int(j), int(i) + 1, int(j) + 1 }, g);
}

// One FNV-1a chain per array, so the arrays hash in parallel on the pool (one job each) with the
// same values as one after another; the derived record's load check (card terraform-p1-cache)
// hashes every array once per load, which serially cost about as much as the derive at 320 ft.
Dictionary TerraDerive::digests() {
	if (intermediates_released && !is_busy()) {
		restore_intermediates();
	}
	struct Job {
		const char *name;
		const void *data;
		size_t bytes;
	};
	std::vector<Job> jobs;
	auto add = [&](const char *name, const auto &v) {
		jobs.push_back(Job{ name, v.data(), v.size() * sizeof(v[0]) });
	};
	add("Hraw", Hraw);
	add("SW", SW);
	add("H0", H0);
	add("H1", H1);
	add("WL", WL);
	add("LN", LN);
	add("Hp", Hp);
	add("H2", H2);
	add("SL", SL);
	add("DW", DW);
	add("DP", DP);
	add("DF", DF);
	add("PW", PW);
	add("HB", HB);
	add("CV", CV);
	add("PM", PM);
	add("FM", FM);
	add("WM", WM);
	add("PI", PI);
	add("CT", CT);
	add("HM", HM);
	// The Painted stages' arrays (empty, so the empty hash, before a plan).
	add("SHB", SHB);
	add("SHS", SHS);
	add("SHG", SHG);
	add("SHT", SHT);
	add("SHD", SHD);
	add("RF", RF);
	add("WD", WD);
	add("ZN", ZN);
	add("ZC", ZC);
	add("SKP", sk_pos);
	add("SKN", sk_nrm);
	n_full++;
	std::vector<uint64_t> h(jobs.size());
	auto hash = [&](int k) { h[k] = fnv(jobs[k].data, jobs[k].bytes); };
	// An async derive owns the pool (and is writing the arrays): hash on the caller alone then.
	if (pool && !is_busy()) {
		pool->run(int(jobs.size()), hash);
	} else {
		for (int k = 0; k < int(jobs.size()); k++) {
			hash(k);
		}
	}
	Dictionary out;
	for (size_t k = 0; k < jobs.size(); k++) {
		out[jobs[k].name] = int64_t(h[k]);
	}
	PackedFloat32Array f = falls();
	out["falls"] = int64_t(fnv(f.ptr(), size_t(f.size()) * 4));
	uint64_t wh = 1469598103934665603ull;
	for (const Wall &w : walls) {
		wh = fnv(w.pad.data(), w.pad.size() * 4, wh);
		wh = fnv(w.solid.data(), w.solid.size(), wh);
	}
	out["walls"] = int64_t(wh);
	return out;
}

int64_t TerraDerive::memory_bytes() const {
	int64_t n = 0;
	for (const std::vector<float> *a : { &Hraw, &SW, &H0, &H1, &WL, &LN, &Hp, &H2, &SL, &DW, &DP, &DF, &HB, &CV }) {
		n += int64_t(a->capacity()) * 4;
	}
	for (const std::vector<uint8_t> *a : { &PM, &FM, &WM, &PI, &PW, &CT, &HM, &SHD, &WD, &ZN, &ZC }) {
		n += int64_t(a->capacity());
	}
	for (const std::vector<float> *a : { &SHB, &SHS, &SHG, &SHT, &RF, &sk_pos }) {
		n += int64_t(a->capacity()) * 4;
	}
	n += int64_t(sk_nrm.capacity()) * 4;
	for (const Prim &p : prims) {
		n += int64_t(p.d.capacity()) * 4 + int64_t(sizeof(Prim));
	}
	return n + coat_cache.memory_bytes();
}

Dictionary TerraDerive::water_records() const {
	Dictionary out;
	Array rivers;
	for (const River &r : water.rivers) {
		Dictionary d;
		d["id"] = r.id;
		PackedFloat32Array lv;
		for (float v : r.level) {
			// A profile river's level is continuous; the bridge's bodies (gameplay's water, one per run
			// of equal levels) read it floored to PROFILE_BODY_M, so a river is a few bodies, not one per
			// point. The carve, WL and the painted field read the continuous line ("chute").
			lv.push_back(r.profile ? float(std::floor(v / PROFILE_BODY_M) * PROFILE_BODY_M) : v);
		}
		d["level"] = lv;
		d["profile"] = r.profile;
		if (r.profile) {
			PackedFloat32Array fw, widths, pool;
			for (size_t k = 0; k < r.fw.size(); k++) {
				fw.push_back(r.fw[k]);
				widths.push_back(r.phw[k]);
				pool.push_back(r.pool[k]);
			}
			d["fall_weight"] = fw;
			d["widths"] = widths;
			d["pool"] = pool;
			// Spike river-sketch: the river's own fall records (falls()' 7 floats each) and their weights.
			PackedFloat32Array own, weights;
			for (const Fall &f : r.falls) {
				for (double v : { f.x, f.z, f.tx, f.tz, f.top, f.bottom, f.width }) {
					own.push_back(float(v));
				}
				weights.push_back(float(f.weight));
			}
			d["own_falls"] = own;
			d["fall_w"] = weights;
			// Card river-gap: how far the ground past the tip holds the level (River::tip_held); the
			// painted field's drape pours the round end over a face only by the rest.
			d["tip_held"] = r.tip_held;
		}
		d["falls"] = int64_t(r.falls.size());
		// The downstream line the levels belong to, and the half width.
		PackedFloat32Array pts;
		for (int k = 0; k < r.l.n(); k++) {
			pts.push_back(float(r.l.x[k]));
			pts.push_back(float(r.l.z[k]));
		}
		d["pts"] = pts;
		d["hw"] = r.hw;
		d["depth"] = r.depth;
		// True when the line runs against the drawn order (a generator's course drawn uphill only).
		d["flipped"] = r.flipped;
		// Per point of the line: the ground top a filled gap raises it to (GAP_M), or NAN; empty when
		// the course crosses no filled gap.
		PackedFloat32Array gap_fill;
		for (float v : r.fill) {
			gap_fill.push_back(v > NO_GAP_FILL ? v : NAN);
		}
		d["gap_fill"] = gap_fill;
		// The carve's level line per point (River::chute): the level, eased down each chute's ramp.
		PackedFloat32Array chute;
		for (float v : r.chute) {
			chute.push_back(v);
		}
		d["chute"] = chute;
		d["recv_river"] = r.recv_river >= 0 ? water.rivers[r.recv_river].id : -1;
		d["recv_pond"] = r.recv_pond >= 0 ? water.ponds[r.recv_pond].id : -1;
		rivers.push_back(d);
	}
	out["rivers"] = rivers;
	Array ponds;
	for (const Pond &p : water.ponds) {
		Dictionary d;
		d["id"] = p.id;
		d["level"] = p.level;
		// A dabbed pond (kind 19) has no outline: Classic's bodies conversion refuses it.
		d["dabbed"] = !p.caps.empty();
		ponds.push_back(d);
	}
	out["ponds"] = ponds;
	return out;
}

Vector2 TerraDerive::dab_pond_us() const {
	double build = 0.0, raster = 0.0;
	for (const Pond &p : water.ponds) {
		if (!p.caps.empty()) {
			build += p.build_us;
			raster += p.raster_us;
		}
	}
	return Vector2(real_t(build), real_t(raster));
}

PackedFloat32Array TerraDerive::river_course(int64_t kind, const PackedFloat32Array &data) const {
	Prim p;
	p.id = 0;
	p.type = int(kind);
	p.d.assign(data.ptr(), data.ptr() + data.size());
	Line l = terra::river_course(p);
	PackedFloat32Array out;
	for (int k = 0; k < l.n(); k++) {
		out.push_back(float(l.x[k]));
		out.push_back(float(l.z[k]));
	}
	return out;
}

static bool open_grid_dims_valid(int64_t sx, int64_t sz) {
	return sx > 0 && sz > 0 && sx <= terra::MAX_GRID_SIDE && sz <= terra::MAX_GRID_SIDE;
}

static bool open_rect_valid(int64_t sx, int64_t sz, const Rect2i &r) {
	if (!open_grid_dims_valid(sx, sz)) {
		return false;
	}
	if (r.size.x <= 0 || r.size.y <= 0 || r.position.x < 0 || r.position.y < 0) {
		return false;
	}
	const int64_t ex = int64_t(r.position.x) + int64_t(r.size.x);
	const int64_t ey = int64_t(r.position.y) + int64_t(r.size.y);
	return ex <= sx && ey <= sz;
}

PackedStringArray TerraDerive::open_core_capabilities() const {
	PackedStringArray caps;
	caps.push_back("ground_zones");
	caps.push_back("starting_cover");
	caps.push_back("paint_sparse");
	caps.push_back("paint_open");
	caps.push_back("paint_line");
	return caps;
}

PackedByteArray TerraDerive::open_zone_region(const Dictionary &plan, const Rect2i &out,
		const PackedByteArray &slots, const PackedByteArray &density, const PackedByteArray &weights,
		const PackedByteArray &wet, bool local_weights, bool allow_threads) const {
	PackedByteArray result;
	const int64_t sx = int64_t(plan.get("sx", 0));
	const int64_t sz = int64_t(plan.get("sz", 0));
	if (!open_rect_valid(sx, sz, out)) {
		return result;
	}
	const PackedInt32Array biome_channel = plan.get("biome_channel", PackedInt32Array());
	const PackedFloat32Array biome_target = plan.get("biome_target", PackedFloat32Array());
	const PackedInt32Array surface_channel = plan.get("surface_channel", PackedInt32Array());
	const PackedFloat32Array surface_target = plan.get("surface_target", PackedFloat32Array());
	const Vector4 base = plan.get("base", Vector4());

	ttopen::ZoneInputs in;
	in.sx = int32_t(sx);
	in.sz = int32_t(sz);
	in.base[0] = float(base.x);
	in.base[1] = float(base.y);
	in.base[2] = float(base.z);
	in.base[3] = float(base.w);
	in.biome_count = int32_t(std::min<int64_t>(biome_channel.size(), biome_target.size()));
	in.biome_channel = in.biome_count > 0 ? biome_channel.ptr() : nullptr;
	in.biome_target = in.biome_count > 0 ? biome_target.ptr() : nullptr;
	in.surface_count = int32_t(std::min<int64_t>(surface_channel.size(), surface_target.size()));
	in.surface_channel = in.surface_count > 0 ? surface_channel.ptr() : nullptr;
	in.surface_target = in.surface_count > 0 ? surface_target.ptr() : nullptr;
	in.has_biomes = bool(plan.get("has_biomes", false));
	in.has_surfaces = bool(plan.get("has_surfaces", false));
	in.has_wet = bool(plan.get("has_wet", false));
	in.local_weights = local_weights;
	in.slots = slots.size() > 0 ? slots.ptr() : nullptr;
	in.slots_size = size_t(slots.size());
	in.density = density.size() > 0 ? density.ptr() : nullptr;
	in.density_size = size_t(density.size());
	in.weights = weights.size() > 0 ? weights.ptr() : nullptr;
	in.weights_size = size_t(weights.size());
	in.wet = wet.size() > 0 ? wet.ptr() : nullptr;
	in.wet_size = size_t(wet.size());

	const ttopen::RectI r{ int32_t(out.position.x), int32_t(out.position.y), int32_t(out.size.x), int32_t(out.size.y) };
	result.resize(int64_t(out.size.x) * int64_t(out.size.y) * 4);
	if (!ttopen::zone_region(in, r, result.ptrw(), allow_threads)) {
		return PackedByteArray();
	}
	return result;
}

PackedByteArray TerraDerive::open_char_region(const Dictionary &plan, const Rect2i &out,
		const PackedByteArray &weights, bool local_weights, bool allow_threads) const {
	PackedByteArray result;
	const int64_t sx = int64_t(plan.get("sx", 0));
	const int64_t sz = int64_t(plan.get("sz", 0));
	if (!open_rect_valid(sx, sz, out)) {
		return result;
	}
	const PackedByteArray surface_char = plan.get("surface_char", PackedByteArray());
	ttopen::ZoneInputs in;
	in.sx = int32_t(sx);
	in.sz = int32_t(sz);
	in.surface_char_count = int32_t(surface_char.size());
	in.surface_char = in.surface_char_count > 0 ? surface_char.ptr() : nullptr;
	in.has_surfaces = bool(plan.get("has_surfaces", false));
	in.local_weights = local_weights;
	in.weights = weights.size() > 0 ? weights.ptr() : nullptr;
	in.weights_size = size_t(weights.size());

	const ttopen::RectI r{ int32_t(out.position.x), int32_t(out.position.y), int32_t(out.size.x), int32_t(out.size.y) };
	result.resize(int64_t(out.size.x) * int64_t(out.size.y));
	if (!ttopen::char_region(in, r, result.ptrw(), allow_threads)) {
		return PackedByteArray();
	}
	return result;
}

PackedByteArray TerraDerive::open_biome_region(const Dictionary &plan, const Rect2i &out,
		const PackedByteArray &slots, const PackedByteArray &density, bool allow_threads) const {
	PackedByteArray result;
	const int64_t sx = int64_t(plan.get("sx", 0));
	const int64_t sz = int64_t(plan.get("sz", 0));
	if (!open_rect_valid(sx, sz, out)) {
		return result;
	}
	const PackedInt32Array biome_targets = plan.get("biome_targets", PackedInt32Array());
	ttopen::ZoneInputs in;
	in.sx = int32_t(sx);
	in.sz = int32_t(sz);
	in.biome_targets_count = int32_t(biome_targets.size());
	in.biome_targets = in.biome_targets_count > 0 ? biome_targets.ptr() : nullptr;
	in.dominant = int32_t(int64_t(plan.get("dominant", -1)));
	in.slots = slots.size() > 0 ? slots.ptr() : nullptr;
	in.slots_size = size_t(slots.size());
	in.density = density.size() > 0 ? density.ptr() : nullptr;
	in.density_size = size_t(density.size());

	const ttopen::RectI r{ int32_t(out.position.x), int32_t(out.position.y), int32_t(out.size.x), int32_t(out.size.y) };
	result.resize(int64_t(out.size.x) * int64_t(out.size.y) * 4);
	if (!ttopen::biome_region(in, r, result.ptrw(), allow_threads)) {
		return PackedByteArray();
	}
	return result;
}

Dictionary TerraDerive::open_slice_zone_inputs(int64_t sx, int64_t sz, const Rect2i &src,
		const PackedByteArray &slots, const PackedByteArray &density, const PackedByteArray &weights,
		const PackedByteArray &wet) const {
	Dictionary out;
	if (!open_rect_valid(sx, sz, src)) {
		return out;
	}
	const ttopen::RectI r{ int32_t(src.position.x), int32_t(src.position.y), int32_t(src.size.x), int32_t(src.size.y) };
	const int64_t m = int64_t(src.size.x) * int64_t(src.size.y);
	const int64_t n = sx * sz;
	PackedByteArray s_slots, s_density, s_weights, s_wet;
	if (slots.size() == n) {
		s_slots.resize(m);
		if (!ttopen::slice_grid_rect(slots.ptr(), size_t(slots.size()), int32_t(sx), int32_t(sz), 1, r, s_slots.ptrw())) {
			return Dictionary();
		}
	}
	if (density.size() == n) {
		s_density.resize(m);
		if (!ttopen::slice_grid_rect(
					density.ptr(), size_t(density.size()), int32_t(sx), int32_t(sz), 1, r, s_density.ptrw())) {
			return Dictionary();
		}
	}
	if (weights.size() == n * 8) {
		s_weights.resize(m * 8);
		if (!ttopen::slice_surface_weights_rect(
					weights.ptr(), size_t(weights.size()), int32_t(sx), int32_t(sz), r, s_weights.ptrw())) {
			return Dictionary();
		}
	}
	if (wet.size() == n * 4) {
		s_wet.resize(m * 4);
		if (!ttopen::slice_grid_rect(wet.ptr(), size_t(wet.size()), int32_t(sx), int32_t(sz), 4, r, s_wet.ptrw())) {
			return Dictionary();
		}
	}
	out["slots"] = s_slots;
	out["density"] = s_density;
	out["weights"] = s_weights;
	out["wet"] = s_wet;
	return out;
}

Dictionary TerraDerive::open_paint_starting_cover(const Dictionary &params) const {
	Dictionary out;
	const int64_t sx64 = int64_t(params.get("sx", 0));
	const int64_t sz64 = int64_t(params.get("sz", 0));
	if (!open_grid_dims_valid(sx64, sz64)) {
		return out;
	}
	const int32_t sx = int32_t(sx64);
	const int32_t sz = int32_t(sz64);
	const Vector2 step = params.get("step", Vector2());
	const Vector2 half = params.get("half", Vector2());
	const Vector2 center = params.get("center", Vector2());
	const PackedVector2Array glade_line = params.get("glade_line", PackedVector2Array());
	const Vector2 glade_near = params.get("glade_near", Vector2());
	const Array clearings_arr = params.get("clearings", Array());
	const Vector2 wood_side = params.get("wood_side", Vector2());

	std::vector<ttopen::Vec2f> line_pts;
	line_pts.reserve(size_t(glade_line.size()));
	for (int64_t i = 0; i < glade_line.size(); i++) {
		const Vector2 pt = glade_line[i];
		line_pts.push_back(ttopen::Vec2f{ float(pt.x), float(pt.y) });
	}
	std::vector<ttopen::ClearingSpec> clearings;
	clearings.reserve(size_t(clearings_arr.size()));
	for (int64_t i = 0; i < clearings_arr.size(); i++) {
		const Dictionary c = clearings_arr[i];
		const Vector2 at = c.get("at", Vector2());
		clearings.push_back(ttopen::ClearingSpec{ float(at.x), float(at.y), double(c.get("radius", 0.0)) });
	}

	ttopen::StartingCoverParams p;
	p.sx = sx;
	p.sz = sz;
	p.step_x = float(step.x);
	p.step_z = float(step.y);
	p.half_x = float(half.x);
	p.half_z = float(half.y);
	p.center_x = float(center.x);
	p.center_z = float(center.y);
	p.noise_seed = int32_t(int64_t(params.get("noise_seed", 0)));
	p.noise_frequency = float(double(params.get("noise_frequency", 1.0 / 12.0)));
	p.feather = double(params.get("feather", 0.0));
	p.glade_line = line_pts.empty() ? nullptr : line_pts.data();
	p.glade_line_count = int32_t(line_pts.size());
	p.glade_half_width = double(params.get("glade_half_width", 0.0));
	p.glade_rise = double(params.get("glade_rise", 0.0));
	p.glade_near_x = float(glade_near.x);
	p.glade_near_z = float(glade_near.y);
	p.glade_near_open = double(params.get("glade_near_open", 0.0));
	p.glade_near_cap = double(params.get("glade_near_cap", 1.0));
	p.glade_near_edge = double(params.get("glade_near_edge", 1.0));
	p.clearings = clearings.empty() ? nullptr : clearings.data();
	p.clearing_count = int32_t(clearings.size());
	p.has_wood = bool(params.get("has_wood", false));
	p.wood_density = double(params.get("wood_density", 1.0));
	p.wood_side_x = float(wood_side.x);
	p.wood_side_z = float(wood_side.y);
	p.wood_lean = double(params.get("wood_lean", 0.0));

	const int64_t count = int64_t(sx) * int64_t(sz);
	PackedByteArray slots, density;
	slots.resize(count);
	density.resize(count);
	if (!ttopen::paint_starting_cover(p, slots.ptrw(), density.ptrw(), bool(params.get("allow_threads", true)))) {
		return out;
	}
	out["slots"] = slots;
	out["density"] = density;
	return out;
}

bool TerraDerive::open_paint_sparse(
		const Dictionary &params, const PackedByteArray &biome_density, const Variant &surface_weights) const {
	if (surface_weights.get_type() != Variant::PACKED_BYTE_ARRAY) {
		return false;
	}
	Variant *v = const_cast<Variant *>(&surface_weights);
	PackedByteArray *arr = VariantInternal::get_byte_array(v);
	if (arr == nullptr || arr->is_empty()) {
		return false;
	}
	const int64_t sx64 = int64_t(params.get("sx", 0));
	const int64_t sz64 = int64_t(params.get("sz", 0));
	if (!open_grid_dims_valid(sx64, sz64)) {
		return false;
	}
	const Vector2 step = params.get("step", Vector2());
	const Vector2 half = params.get("half", Vector2());
	ttopen::PaintSparseParams p;
	p.sx = int32_t(sx64);
	p.sz = int32_t(sz64);
	p.step_x = float(step.x);
	p.step_z = float(step.y);
	p.half_x = float(half.x);
	p.half_z = float(half.y);
	p.sparse_seed = int32_t(int64_t(params.get("sparse_seed", 0)));
	p.sparse_frequency = float(double(params.get("sparse_frequency", 1.0 / 14.0)));
	p.cover_seed = int32_t(int64_t(params.get("cover_seed", 0)));
	p.cover_frequency = float(double(params.get("cover_frequency", 1.0 / 12.0)));
	p.feather_width = double(params.get("feather_width", 0.0));
	p.slot = int32_t(int64_t(params.get("slot", -1)));
	return ttopen::paint_sparse(p, biome_density.size() > 0 ? biome_density.ptr() : nullptr,
			size_t(biome_density.size()), arr->ptrw(), size_t(arr->size()), bool(params.get("allow_threads", true)));
}

bool TerraDerive::open_paint_open(const Dictionary &params, const Variant &surface_weights) const {
	if (surface_weights.get_type() != Variant::PACKED_BYTE_ARRAY) {
		return false;
	}
	Variant *v = const_cast<Variant *>(&surface_weights);
	PackedByteArray *arr = VariantInternal::get_byte_array(v);
	if (arr == nullptr || arr->is_empty()) {
		return false;
	}
	const int64_t sx64 = int64_t(params.get("sx", 0));
	const int64_t sz64 = int64_t(params.get("sz", 0));
	if (!open_grid_dims_valid(sx64, sz64)) {
		return false;
	}
	const Vector2 step = params.get("step", Vector2());
	const Vector2 half = params.get("half", Vector2());
	const Vector2 at = params.get("at", Vector2());
	const PackedVector2Array line = params.get("line", PackedVector2Array());
	std::vector<ttopen::Vec2f> line_pts;
	line_pts.reserve(size_t(line.size()));
	for (int64_t i = 0; i < line.size(); i++) {
		const Vector2 pt = line[i];
		line_pts.push_back(ttopen::Vec2f{ float(pt.x), float(pt.y) });
	}
	ttopen::PaintOpenParams p;
	p.sx = int32_t(sx64);
	p.sz = int32_t(sz64);
	p.step_x = float(step.x);
	p.step_z = float(step.y);
	p.half_x = float(half.x);
	p.half_z = float(half.y);
	p.x0 = int32_t(int64_t(params.get("x0", 0)));
	p.x1 = int32_t(int64_t(params.get("x1", 0)));
	p.z0 = int32_t(int64_t(params.get("z0", 0)));
	p.z1 = int32_t(int64_t(params.get("z1", 0)));
	p.is_disc = bool(params.get("is_disc", true));
	p.at_x = float(at.x);
	p.at_z = float(at.y);
	p.line = line_pts.empty() ? nullptr : line_pts.data();
	p.line_count = int32_t(line_pts.size());
	p.radius = double(params.get("radius", 0.0));
	p.noise_seed = int32_t(int64_t(params.get("noise_seed", 0)));
	p.noise_frequency = float(double(params.get("noise_frequency", 1.0)));
	p.slot = int32_t(int64_t(params.get("slot", -1)));
	return ttopen::paint_open(p, arr->ptrw(), size_t(arr->size()), bool(params.get("allow_threads", true)));
}

int64_t TerraDerive::open_paint_line(const Dictionary &params, const Variant &surface_weights) const {
	if (surface_weights.get_type() != Variant::PACKED_BYTE_ARRAY) {
		return -1;
	}
	Variant *v = const_cast<Variant *>(&surface_weights);
	PackedByteArray *arr = VariantInternal::get_byte_array(v);
	if (arr == nullptr || arr->is_empty()) {
		return -1;
	}
	const int64_t sx64 = int64_t(params.get("sx", 0));
	const int64_t sz64 = int64_t(params.get("sz", 0));
	if (!open_grid_dims_valid(sx64, sz64)) {
		return -1;
	}
	const Vector2 step = params.get("step", Vector2());
	const Vector2 half = params.get("half", Vector2());
	const Rect2 box = params.get("box", Rect2());
	const PackedVector2Array points = params.get("points", PackedVector2Array());
	std::vector<ttopen::Vec2f> pts;
	pts.reserve(size_t(points.size()));
	for (int64_t i = 0; i < points.size(); i++) {
		const Vector2 pt = points[i];
		pts.push_back(ttopen::Vec2f{ float(pt.x), float(pt.y) });
	}
	ttopen::PaintLineParams p;
	p.sx = int32_t(sx64);
	p.sz = int32_t(sz64);
	p.step_x = float(step.x);
	p.step_z = float(step.y);
	p.half_x = float(half.x);
	p.half_z = float(half.y);
	p.box_pos_x = float(box.position.x);
	p.box_pos_y = float(box.position.y);
	p.box_end_x = float(box.position.x + box.size.x);
	p.box_end_y = float(box.position.y + box.size.y);
	p.points = pts.empty() ? nullptr : pts.data();
	p.point_count = int32_t(pts.size());
	p.half_width = double(params.get("half_width", 0.0));
	p.soft = double(params.get("soft", 0.0));
	p.slot = int32_t(int64_t(params.get("slot", -1)));
	return ttopen::paint_line(p, arr->ptrw(), size_t(arr->size()), bool(params.get("allow_threads", true)));
}

Dictionary TerraDerive::doc_water_levels_wet() const {
	Dictionary out;
	if (g.w < 2 || g.h < 2 || H2.empty() || WL.empty()) {
		return out;
	}
	const int dw = (g.w + 1) / 2;
	const int dh = (g.h + 1) / 2;
	const int64_t n = int64_t(dw) * int64_t(dh);
	PackedFloat32Array levels;
	PackedByteArray wet;
	levels.resize(n);
	wet.resize(n);
	ttopen::derived_water_levels_wet(g, H2.data(), WL.data(), dw, dh, levels.ptrw(), wet.ptrw());
	out["levels"] = levels;
	out["wet"] = wet;
	return out;
}

void TerraDerive::_bind_methods() {
	ClassDB::bind_method(D_METHOD("river_course", "kind", "data"), &TerraDerive::river_course);
	ClassDB::bind_method(D_METHOD("snap_preview", "pts", "hw"), &TerraDerive::snap_preview);
	ClassDB::bind_method(D_METHOD("dab_pond_us"), &TerraDerive::dab_pond_us);
	ClassDB::bind_method(D_METHOD("version"), &TerraDerive::version);
	ClassDB::bind_method(D_METHOD("fall_level", "x", "top", "bottom", "depth"), &TerraDerive::fall_level);
	ClassDB::bind_method(D_METHOD("setup", "w", "h", "extent"), &TerraDerive::setup);
	ClassDB::bind_method(D_METHOD("set_threads", "n"), &TerraDerive::set_threads);
	ClassDB::bind_method(D_METHOD("set_prim", "id", "type", "data"), &TerraDerive::set_prim);
	ClassDB::bind_method(D_METHOD("append_dabs", "id", "data"), &TerraDerive::append_dabs);
	ClassDB::bind_method(D_METHOD("remove_prim", "id"), &TerraDerive::remove_prim);
	ClassDB::bind_method(D_METHOD("clear_prims"), &TerraDerive::clear_prims);
	ClassDB::bind_method(D_METHOD("set_rules", "rows"), &TerraDerive::set_rules);
	ClassDB::bind_method(D_METHOD("derive"), &TerraDerive::derive);
	ClassDB::bind_method(D_METHOD("derive_full"), &TerraDerive::derive_full);
	ClassDB::bind_method(D_METHOD("derive_async"), &TerraDerive::derive_async);
	ClassDB::bind_method(D_METHOD("is_busy"), &TerraDerive::is_busy);
	ClassDB::bind_method(D_METHOD("take_result"), &TerraDerive::take_result);
	ClassDB::bind_method(D_METHOD("consolidate", "ids"), &TerraDerive::consolidate);
	ClassDB::bind_method(D_METHOD("tile_collision", "tile", "stride"), &TerraDerive::tile_collision);
	ClassDB::bind_method(D_METHOD("tiles_x"), &TerraDerive::tiles_x);
	ClassDB::bind_method(D_METHOD("tiles_y"), &TerraDerive::tiles_y);
	ClassDB::bind_method(D_METHOD("tile_bytes", "tile", "kind"), &TerraDerive::tile_bytes);
	ClassDB::bind_method(D_METHOD("tile_has_water", "tile"), &TerraDerive::tile_has_water);
	ClassDB::bind_method(D_METHOD("height_at", "x", "z"), &TerraDerive::height_at);
	ClassDB::bind_method(D_METHOD("water_at", "x", "z"), &TerraDerive::water_at);
	ClassDB::bind_method(D_METHOD("hole_at", "x", "z"), &TerraDerive::hole_at);
	ClassDB::bind_method(D_METHOD("raycast", "from", "dir", "max_dist"), &TerraDerive::raycast);
	ClassDB::bind_method(D_METHOD("falls"), &TerraDerive::falls);
	ClassDB::bind_method(D_METHOD("walls"), &TerraDerive::walls_out);
	ClassDB::bind_method(D_METHOD("digests"), &TerraDerive::digests);
	ClassDB::bind_method(D_METHOD("checked_digests"), &TerraDerive::checked_digests);
	ClassDB::bind_method(D_METHOD("hash_stats"), &TerraDerive::hash_stats);
	ClassDB::bind_method(D_METHOD("memory_bytes"), &TerraDerive::memory_bytes);
	ClassDB::bind_method(D_METHOD("release_intermediates"), &TerraDerive::release_intermediates);
	ClassDB::bind_method(D_METHOD("has_intermediates"), &TerraDerive::has_intermediates);
	ClassDB::bind_method(D_METHOD("restore_intermediates"), &TerraDerive::restore_intermediates);
	ClassDB::bind_method(D_METHOD("water_records"), &TerraDerive::water_records);
	ClassDB::bind_method(D_METHOD("grid"), &TerraDerive::grid);
	ClassDB::bind_method(D_METHOD("stages"), &TerraDerive::stages);
	ClassDB::bind_method(D_METHOD("arrays"), &TerraDerive::arrays);
	ClassDB::bind_method(D_METHOD("array_bytes", "name"), &TerraDerive::array_bytes);
	ClassDB::bind_method(D_METHOD("kinds"), &TerraDerive::kinds);
	ClassDB::bind_method(D_METHOD("kind_conflicts"), &TerraDerive::kind_conflicts);
	ClassDB::bind_method(D_METHOD("kind_bounds", "kind", "data"), &TerraDerive::kind_bounds);
	ClassDB::bind_method(D_METHOD("debug_kinds_in_order", "order"), &TerraDerive::debug_kinds_in_order);
	ClassDB::bind_method(D_METHOD("doc_heights"), &TerraDerive::doc_heights);
	ClassDB::bind_method(D_METHOD("doc_holes"), &TerraDerive::doc_holes);
	ClassDB::bind_method(D_METHOD("doc_hole_bits"), &TerraDerive::doc_hole_bits);
	ClassDB::bind_method(D_METHOD("doc_heights_diff", "heights", "doc_w", "rect"), &TerraDerive::doc_heights_diff);
	ClassDB::bind_method(D_METHOD("doc_surfaces", "rect"), &TerraDerive::doc_surfaces);
	ClassDB::bind_method(D_METHOD("write_doc", "name", "rect", "target"), &TerraDerive::write_doc);
	ClassDB::bind_method(D_METHOD("doc_moved", "rect", "columns", "heights", "snapped", "eps"), &TerraDerive::doc_moved);
	ClassDB::bind_method(D_METHOD("doc_water"), &TerraDerive::doc_water);
	ClassDB::bind_method(D_METHOD("doc_water_levels_wet"), &TerraDerive::doc_water_levels_wet);
	ClassDB::bind_method(D_METHOD("water_fill", "rect", "rivers", "c"), &TerraDerive::water_fill);
	ClassDB::bind_method(D_METHOD("set_held", "on"), &TerraDerive::set_held);
	ClassDB::bind_method(D_METHOD("set_painted_plan", "plan"), &TerraDerive::set_painted_plan);
	ClassDB::bind_method(D_METHOD("painted_bytes", "name", "rect"), &TerraDerive::painted_bytes);
	ClassDB::bind_method(D_METHOD("painted_fields", "rect"), &TerraDerive::painted_fields);
	ClassDB::bind_method(D_METHOD("painted_skirt"), &TerraDerive::painted_skirt);
	ClassDB::bind_method(D_METHOD("tile_range", "tile", "stride"), &TerraDerive::tile_range);
	ClassDB::bind_method(D_METHOD("open_core_capabilities"), &TerraDerive::open_core_capabilities);
	ClassDB::bind_method(
			D_METHOD("open_zone_region", "plan", "out", "slots", "density", "weights", "wet", "local_weights",
					"allow_threads"),
			&TerraDerive::open_zone_region);
	ClassDB::bind_method(D_METHOD("open_char_region", "plan", "out", "weights", "local_weights", "allow_threads"),
			&TerraDerive::open_char_region);
	ClassDB::bind_method(D_METHOD("open_biome_region", "plan", "out", "slots", "density", "allow_threads"),
			&TerraDerive::open_biome_region);
	ClassDB::bind_method(
			D_METHOD("open_slice_zone_inputs", "sx", "sz", "src", "slots", "density", "weights", "wet"),
			&TerraDerive::open_slice_zone_inputs);
	ClassDB::bind_method(D_METHOD("open_paint_starting_cover", "params"), &TerraDerive::open_paint_starting_cover);
	ClassDB::bind_method(D_METHOD("open_paint_sparse", "params", "biome_density", "surface_weights"),
			&TerraDerive::open_paint_sparse);
	ClassDB::bind_method(D_METHOD("open_paint_open", "params", "surface_weights"), &TerraDerive::open_paint_open);
	ClassDB::bind_method(D_METHOD("open_paint_line", "params", "surface_weights"), &TerraDerive::open_paint_line);
	ClassDB::bind_method(
			D_METHOD("debug_set_sample", "name", "i", "j", "value", "dirty_all"), &TerraDerive::debug_set_sample);
}

} // namespace godot
