// TerraDerive: the derived world of a terraforming document, evaluated on the CPU over dirty tiles
// (from spike terraform-s2-cpu; production since card terraform-p1-native, 2026-11-22;
// docs/systems/terraform.md). GDScript sends primitives (set, append dabs, remove); derive() loops
// over the stage table (terra_stage_table.h) over what changed and returns the stage timings and
// the tiles whose data changed. Each stage records which samples of each array it writes actually
// changed, so the next stage's work is that set grown by its declared halo, never a guess.
// GDScript never names the class: utils/terraform/terra_core.gd finds it through ClassDB, so every
// script parses where the library is absent.
#pragma once

#include <atomic>
#include <map>
#include <memory>
#include <set>
#include <thread>

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/rect2.hpp>
#include <godot_cpp/variant/rect2i.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include "terra_painted.h"
#include "terra_stages.h"
#include "terra_tile_hash.h"

namespace terra {
class Pool;
struct Pass;

/// A read-only view of every derived array and record, for C++ stages built on a TerraDerive (the
/// Painted stages): whole-map arrays of g.w * g.h samples, row-major (CT, PI and PW 4 bytes a sample).
struct DerivedView {
	const Grid &g;
	const std::vector<float> &H2, &WL, &SL, &DW, &DP, &DF, &HB, &CV;
	const std::vector<uint8_t> &PM, &FM, &WM, &PI, &PW, &CT;
	const Water &water;
	const std::vector<Wall> &walls;
};
} // namespace terra

namespace godot {

class TerraDerive : public RefCounted {
	GDCLASS(TerraDerive, RefCounted)

	terra::Grid g;
	std::vector<terra::Prim> prims;
	std::vector<terra::Rule> rules;
	std::vector<float> Hraw, SW, H0, H1, WL, LN, Hp, H2, SL, DW, DP, DF, HB, CV;
	std::vector<uint8_t> PM, FM, WM, PI, PW, CT, HM;
	terra::Water water;
	std::vector<terra::PathL> paths;
	std::vector<terra::Wall> walls;
	// The Painted stages (terra_painted.h): their plan, their document-grid arrays and the skirt's
	// vertex mirror.
	terra::PaintedPlan pplan;
	std::vector<float> SHB, SHS, SHG, SHT, RF;
	std::vector<uint8_t> SHD, WD, ZN, ZC;
	std::vector<float> sk_pos;
	std::vector<int32_t> sk_nrm;
	// Pending change per array: the edits' seeds on the inputs, and debug_set_sample's samples.
	terra::Dirty seeds[terra::A_COUNT];
	bool seed_rules = false;
	std::set<int> changed_ids;
	// The held paint coat's cache: kept while only append_dabs on that coat edits the document.
	terra::CoatCache coat_cache;
	// The held stroke's tail (card terraform-p3-held-path): while the only compose edits since the last
	// derive are appends to one sculpt stroke, its id and where its new dabs start in its data (-1:
	// none); any other edit breaks it. The derive then applies only those dabs over the stored compose
	// when the stroke is the last compose primitive: the same bits as the whole stack, since a stroke's
	// dabs add one by one in document order.
	int tail_id = -1;
	size_t tail_from = 0;
	bool tail_broken = false;
	// A held frame's derive (set_held): the rule fields, which no held reader needs, keep their region
	// here instead of running; the next derive without it runs them over it too (card terraform-p3-held).
	bool held = false;
	terra::Dirty deferred[terra::S_COUNT]; // per stage whose row says `defer`
	// The smooth stage's heights over the region's bounding rect (terra::smooth_passes, run once per
	// derive before its tiles copy from it; card terraform-p3-held-path): `smooth_f` is the rect held.
	terra::Rect smooth_f;
	std::vector<float> smooth_H;
	std::unique_ptr<terra::Pool> pool;
	int threads = 8;
	// A derive on a worker thread (a stroke's release); the caller must not touch this object
	// (edits, queries, tile reads) until take_result() returns the result.
	std::thread async_thread;
	std::atomic<bool> async_done{ false };
	bool async_running = false;
	Dictionary async_result;
	// The checked digests (card terraform-digests: TerraEditor.CHECKED, what a gesture side carries and
	// a peer compares), hashed off the caller's thread once per settled derive: an async derive hashes
	// them on its own thread before it reports done, and a derive on the caller's thread (not held)
	// starts `hash_thread` to hash them, which every later writer of the arrays cancels and joins.
	// `checked` answers for derive generation `checked_gen`; `gen` moves with every write to what it
	// hashes (derive, setup, seed_all, debug_set_sample). Counters for tests: digests() calls, hashes
	// on a worker, on the caller, and reads that waited for the hash thread.
	Dictionary checked;
	terra::TileHasher checked_tiles[3]; // 0: H2, 1: WL, 2: CT
	uint64_t gen = 0;
	uint64_t checked_gen = ~uint64_t(0);
	std::thread hash_thread;
	std::atomic<bool> hash_cancel{ false };
	std::atomic<bool> hash_done{ true };
	mutable std::atomic<int64_t> n_full{ 0 };
	std::atomic<int64_t> n_worker{ 0 }, n_caller{ 0 }, n_waited{ 0 };
	// True after release_intermediates() freed sculpting-only arrays in Play mode; lazily
	// re-allocated and re-seeded on the next derive/edit.
	bool intermediates_released = false;
	// True while per-sample array `a` still holds its initial setup()/ensure_intermediates() fill
	// (0 bytes, or NO_LEVEL for A_LN), letting the first full derive diff without snapshotting.
	bool fresh_init[terra::A_COUNT] = {};
	void ensure_intermediates();
	// derive() without starting the hash thread (the async derive hashes on its own thread).
	Dictionary derive_now();
	// The checked digests of the arrays as they are, three FNV chains on their own threads; false,
	// `out` unset, when join_hash() canceled it.
	bool hash_checked(Dictionary &out);
	void start_hash();
	// Cancels the hash thread and joins it (a writer is about to change what it reads).
	void join_hash();

	int find(int id) const;
	terra::Rect influence(const terra::Prim &p) const;
	void seed(const terra::Prim &p, const terra::Rect &r);
	void seed_all();
	// The stage bodies: the three solves, the rect body of each rect stage, and the loop's rect run
	// (snapshot the stage's per-sample writes, run the body, diff each write per tile).
	void solve_water(terra::Pass &ps);
	void solve_paths(terra::Pass &ps);
	void solve_walls(terra::Pass &ps);
	void paint_items(terra::Pass &ps);
	void rect_body(int stage, const terra::Rect &r, const terra::Pass &ps);
	int run_rect(const terra::StageDef &s, const terra::Dirty &region, terra::Pass &ps);
	// The skirt: each dirty tile's boundary samples, diffed per sample of the loop.
	int run_edge(const terra::Dirty &region, terra::Pass &ps);
	terra::PaintedIn painted_in() const;
	/// The rules' field arrays (the rules and wet stages).
	terra::FieldInputs field_inputs() const;
	uint8_t *array_data(int a);
	const uint8_t *array_data_c(int a) const { return const_cast<TerraDerive *>(this)->array_data(a); }
	size_t array_bytes_size(int a) const;

protected:
	static void _bind_methods();

public:
	TerraDerive();
	~TerraDerive();

	/// "terra 21 digests": TerraCore.NATIVE_VERSION must equal it (a stale library fails its
	/// tests).
	String version() const;
	/// The snapped line and its falls for pen points `pts` (xz pairs) of half width `hw` over this
	/// derive's ground (H0): {"line": PackedFloat32Array xz, "falls": [{bx, bz, fx, fz, foot, top,
	/// k}]}. Empty when nothing snaps. For the unit tests.
	Dictionary snap_preview(const PackedFloat32Array &pts, double hw) const;
	/// The carve's level line `x` meters past a fall's lip (the stage's fall_level: the soft lip,
	/// WaterCarve.fall_shape's bank); for the tolerance test against the GDScript.
	double fall_level(double x, double top, double bottom, double depth) const;
	/// Allocates a w x h sample grid over a map of `extent` meters, centered on the origin (sample
	/// (0, 0) at -extent / 2), and forgets the document. TerraCore passes 2 (n - 1) + 1 per axis of
	/// the map document's n samples and the document's extent_m().
	void setup(int64_t w, int64_t h, const Vector2 &extent);
	/// Worker threads beside the caller (0: every stage runs on the caller); the bits never depend
	/// on it.
	void set_threads(int64_t n);
	/// Adds or replaces a primitive (document order is insertion order). False, and nothing
	/// changed, when `type` is not a registered kind (kinds()).
	bool set_prim(int64_t id, int64_t type, const PackedFloat32Array &data);
	/// Appends floats (whole dabs) to a primitive; only the new dabs' bounds are dirtied.
	void append_dabs(int64_t id, const PackedFloat32Array &data);
	void remove_prim(int64_t id);
	void clear_prims();
	/// The ground table: rows of [class, term_count, (field, lo, hi, soft) * term_count, wet], `wet`
	/// (optional, 0 when absent) the wet dressing channel the row's class paints (1 bed, 2 shore).
	void set_rules(const Array &rows);
	/// Re-derives what the pending edits dirtied; {"usec": {stage: us}, "tiles_height", ...,
	/// "h2_rect": the Rect2i (derive samples) bounding every H2 sample that changed}. Not held, it
	/// then starts the checked digests' hash on a thread of its own (checked_digests()).
	Dictionary derive();
	/// Every stage over the whole map (a first load without a cache).
	Dictionary derive_full();
	/// derive() on a worker thread (a stroke's release); poll take_result() each frame. Not held,
	/// the same thread then hashes the checked digests (its result's "checked_usec").
	void derive_async();
	bool is_busy() const;
	/// The async derive's result once it has finished (joined), else an empty Dictionary.
	Dictionary take_result();
	/// Folds the run `ids` (consecutive compose primitives in document order: strokes, levels,
	/// terraces) into sculpt rasters (kind 9): one per 128-sample tile the run's influence meets and
	/// changed, each the floats of a sculpt primitive. Put in the run's place (one splice), they derive
	/// as the run did. Reads the primitives as set (pending edits included), writes nothing; tiles run
	/// on the pool. Empty when an async derive runs or `ids` is not such a run
	/// (terra_consolidate.cpp).
	Array consolidate(const PackedInt32Array &ids) const;
	/// A tile's collision heights: the derived ground in meters over every `stride`-th sample of
	/// [128 tx, 128 tx + 129) per axis (shared edges, clipped at the map), row-major;
	/// {"w", "d", "heights", "min", "max", "step": Vector2 meters between the heights per axis}.
	Dictionary tile_collision(int64_t tile, int64_t stride) const;

	/// The grid: {"w", "h", "step": Vector2, "origin": Vector2 (sample 0's world x, z)}.
	Dictionary grid() const;
	int64_t tiles_x() const;
	int64_t tiles_y() const;
	/// One tile layer, (TILE + 2) squared with a one-sample apron: kind 0 RGF heights (ground,
	/// water), 1 RGBA8 control, 2 RGBA8 fields (water, path, foot distances, slope), 3 RGF look
	/// (band-limited height, convexity), 4 RGBAF ground (the displaced grid's: H2, the water's carve
	/// level LN where the water cut the sample (H1 under H0) and a reach holds one, else NO_LEVEL, the
	/// ground before the carve H0, and the 1-bit hole mask in .a; card river-walls: the painted
	/// ground's gorge walls).
	/// Document-grid layers are (TILE / 2 + 2) squared with a one-sample apron over document samples
	/// [TILE / 2 * tx - 1, TILE / 2 * tx + TILE / 2 + 1) per axis, clamped at the map (zero before a
	/// Painted plan): kind 5 rule fields RF (RGF curvature, steep), kind 6 wet dressing WD (RGBA8),
	/// kind 8 shade texels SHD (RGBA16F, 8 bytes/sample), kind 9 zone map ZN (RGBA8, 4 bytes/sample),
	/// kind 10 char map ZC (R8, 1 byte/sample).
	/// Kind 7 is the water layer on the derive grid (RGF: the level, LN where a reach holds one, else
	/// WL above the ground, else the ground; and the depth WL - H2, 0 where dry), what WaterGrid draws.
	PackedByteArray tile_bytes(int64_t tile, int64_t kind) const;
	bool tile_has_water(int64_t tile) const;
	double height_at(double x, double z) const;
	double water_at(double x, double z) const;
	bool hole_at(double x, double z) const;
	/// The first ground hit along a ray: {"hit": bool, "pos": Vector3}.
	Dictionary raycast(const Vector3 &from, const Vector3 &dir, double max_dist) const;
	/// Fall records, 7 floats each: x, z, tx, tz, top, bottom, width.
	PackedFloat32Array falls() const;
	/// Per wall {"id", "height", "thick", "pts": [x, z, pad, solid] * n}.
	Array walls_out() const;
	/// The water bodies as solved: {"rivers": [{"id", "level" (per point of "pts", downstream),
	/// "pts", "hw", "depth", "chute" (the carve's level line per point), "falls" (count),
	/// "recv_river", "recv_pond" (ids, -1 none)}], "ponds": [{"id", "level"}]}.
	Dictionary water_records() const;
	/// FNV-1a digests of every derived array and record list, for update-equals-build and the
	/// golden fixture and the derived record's load check (TerraCache). Restores intermediates
	/// first if release_intermediates() was called. The arrays hash in parallel on the pool, one
	/// FNV chain each, unless an async derive holds it.
	Dictionary digests();
	/// The checked digests of the settled derive: {"H2", "WL", "CT" (incremental per-tile FNV-1a),
	/// "falls", "walls" (as digests()), "water" (TerraCache.water_digest of water_records(), the
	/// first 8 bytes of its SHA-256)}, hashed on the derive's own thread as it settled, so this
	/// read hashes nothing; a copy. When the arrays moved since (a held frame's derive,
	/// debug_set_sample) only dirty tiles are re-hashed here, on the caller. Empty while an async
	/// derive runs.
	Dictionary checked_digests();
	/// Tests: {"full": digests() calls, "worker": checked hashes on the derive's thread or the hash
	/// thread, "caller": checked hashes on the caller (checked_digests() after a held derive), "waited":
	/// checked_digests() reads that waited for the hash thread to finish}.
	Dictionary hash_stats() const;
	int64_t memory_bytes() const;
	/// Playing-mode RAM diet: frees sculpting-only and already-uploaded GPU intermediate arrays
	/// while keeping H2, WL, HM, WM, primitives, records, skirt, and cached checked_digests.
	/// Returns bytes reclaimed; subsequent derive() calls lazily re-allocate and re-seed all stages.
	int64_t release_intermediates();
	/// True while sculpting/intermediate arrays are resident (false after release_intermediates()).
	bool has_intermediates() const;
	/// Lazily re-allocates and re-derives all intermediate arrays if released; true when resident.
	bool restore_intermediates();
	/// The stage table in run order: per stage {"name", "shape" ("rect", "graph", "line_rect"),
	/// "reads", "writes" (array names), "halo" (samples; -1 for a graph stage's exact read points),
	/// "reach_m" (meters a solved line's change reaches past its half width)}.
	Array stages() const;
	/// Every array the stages name: {"name", "kind" ("input", "samples", "record"), "bytes" a sample}.
	Array arrays() const;
	/// The kind registry (terra_kinds.h), sorted by id: per kind {"id", "name", "stage" (a stage's
	/// name), "shape" ("stamp", "line", "water"), "header", "stride"}.
	Array kinds() const;
	/// Ids registered twice when the library loaded (0 in a sound build).
	int64_t kind_conflicts() const;
	/// The world box (x, z) a primitive of `kind` with `data` can change, reaches included; an
	/// empty Rect2 for the whole map, an unknown kind or no data.
	Rect2 kind_bounds(int64_t kind, const PackedFloat32Array &data) const;
	/// Tests only: the table the registry's insert builds from its own kinds taken in `order`
	/// (indices into kinds()), as kinds() gives it; equal to kinds() for every order.
	Array debug_kinds_in_order(const PackedInt32Array &order) const;
	/// A per-sample array's whole-map bytes, row-major (empty for an input, a record or a bad name).
	PackedByteArray array_bytes(const String &name);
	/// Tests only (halo honesty): sets one sample of a per-sample array outside the chain and marks
	/// it changed for the next derive() (or the whole array, with dirty_all), as if its writer had.
	void debug_set_sample(const String &name, int64_t i, int64_t j, double value, bool dirty_all);

	/// The bridge (terra_bridge.cpp): H2 at the map document's samples (derive sample (2a, 2b) is
	/// document sample (a, b)), the whole array, row-major (empty before a derive).
	PackedFloat32Array doc_heights() const;
	/// Document-grid hole mask (1 byte per doc sample, 0 solid / 1 hole; empty before setup).
	PackedByteArray doc_holes() const;
	/// Compact 1-bit-per-document-sample hole bitset ((dw * dh + 7) / 8 bytes; empty when no holes).
	PackedByteArray doc_hole_bits() const;
	/// H2 at the document's samples over document rect `rect` (clipped), compared bit for bit with
	/// `heights` (the document's, `doc_w` samples a row): {"rect": the tight Rect2i of samples that
	/// differ (empty when equal), "values": H2 over that rect, row-major}; plus "error" when the
	/// heights are not this grid's.
	Dictionary doc_heights_diff(const PackedFloat32Array &heights, int64_t doc_w, const Rect2i &rect) const;
	/// The paint planes at the document's samples over document rect `rect` (clipped; an empty
	/// rect for the whole map) in SurfaceStroke.read_block's form: the rect's index rows (4 bytes a
	/// sample), then its weight rows. Over the whole map that is MapDocument.surface_weights.
	PackedByteArray doc_surfaces(const Rect2i &rect) const;
	/// Writes a document-grid array into `target` IN PLACE over document rect `rect` (clipped; an
	/// empty rect for the whole map) and returns the tight Rect2i of the samples whose bits differed
	/// (empty when none did, or when `target` is not the whole array): "H2" the ground at the
	/// document's samples into a PackedFloat32Array (MapDocument.heights; "WL" the water level the
	/// same way, the painted water's diff), or a Painted array ("SHD",
	/// "RF", ...) into a PackedByteArray of its texture's bytes. GDScript shares a packed array by
	/// reference, so the caller's array (and every holder of it) sees the write, as with its own
	/// indexed writes; nothing is written where the bits are equal.
	Rect2i write_doc(const String &name, const Rect2i &rect, const Variant &target) const;
	/// The held snap's filter (HeightEditor.external_derived; card terraform-p3-held-path): over
	/// document rect `rect` (clipped to `columns` wide rows of `heights`; empty: all), the tight Rect2i of the
	/// samples where `heights` and `snapped` (two PackedFloat32Arrays of one grid) differ by more than
	/// `eps` meters (a negative `eps`: whose bits differ), and `snapped` takes `heights` over that rect
	/// IN PLACE (as write_doc). Empty when none did. Reads nothing of the derive, so any thread.
	Rect2i doc_moved(const Rect2i &rect, int64_t columns, const Variant &heights, const Variant &snapped, double eps) const;
	/// The water level WL at the document's samples (as doc_heights() for H2), the whole array.
	PackedFloat32Array doc_water() const;
	/// Document-grid water levels (-inf where dry) and wet mask (0/1) directly from H2 and WL:
	/// {"levels": PackedFloat32Array, "wet": PackedByteArray}, empty before setup/derive.
	Dictionary doc_water_levels_wet() const;
	/// The water field's inputs from the derive (terra_water_field.cpp; card terraform-p3-water):
	/// over document rect `rect` (clipped), each sample's surface (WL where it stands over the ground,
	/// a river's own line where the river holds the sample, WaterGeometry.DRY elsewhere), owner, flow
	/// coordinate, lateral, foot and stroke white, and the flow map, from TerraWaterField's rivers
	/// (their arc tables and course rasters) and `c` (constants; "h" and "wl", the document-grid
	/// ground and level snapshots it reads; the field's whole arrays it updates: "base", "flow_u",
	/// "lateral", "foot_raw", "energy", "owner", "flow"). Returns those arrays, updated (copies).
	/// Reads nothing of the derive itself, so it runs on any thread.
	Dictionary water_fill(const Rect2i &rect, const Array &rivers, const Dictionary &c) const;
	/// A held frame's derive (TerraSession.apply_held): while `on`, derive() defers the stages whose
	/// row says `defer` (the rule fields and the wet dressing: no held reader needs them; the displaced
	/// grid's field layers and the ground's dressing follow at the release) to the next derive without
	/// it. True while a deferred region waits.
	bool set_held(bool on);
	/// The river course (x, z pairs: the derive's drawn line, kind 18's conditioned by the windowed
	/// smoother, then Chaikin and the 0.25 m resample; before any flip) of a river primitive of `kind`
	/// with `data`. Pure: reads no document or ground.
	PackedFloat32Array river_course(int64_t kind, const PackedFloat32Array &data) const;
	/// The dabbed ponds' rim build and kept-raster update of the last derive, summed, in microseconds
	/// (x: build, y: raster): the profile of a held pond stroke's water solve.
	Vector2 dab_pond_us() const;

	/// The Painted stages (terra_painted.h; card terraform-p3-painted-native): sets their whole-map
	/// inputs (TerraCore.painted_plan: "step", "extent", "rule_r", "start_cos", "end_cos", "zone",
	/// "base", "channel", "target", "char", "skirt_fall", "skirt_rings") and turns them on; the
	/// next derive() runs them over the whole map. A rule radius over RULE_R_MAX or a plan of
	/// another grid than this derive's document grid is refused (false, nothing changed).
	bool set_painted_plan(const Dictionary &plan);
	/// A document-grid array ("SHD" shade texels, "RF" rule fields, "WD" wet dressing, "ZN" zone, "ZC" char, or an
	/// intermediate) over document rect `rect` (clipped; an empty rect for the whole map), row-major:
	/// the texture's bytes for that rect. Empty for another name or before a plan.
	PackedByteArray painted_bytes(const String &name, const Rect2i &rect) const;
	/// The rule fields over document rect `rect` (an empty rect for the whole map) in
	/// TerrainRules.sample_fields' form: {"rect" (the clipped rect), "curvature", "steep"}.
	Dictionary painted_fields(const Rect2i &rect) const;
	/// The skirt's vertex mirror in TerrainMeshBuilder.skirt_vertex_mirror's form: {"count",
	/// "positions", "normals"}.
	Dictionary painted_skirt() const;
	/// A tile's height range over every `stride`-th sample of [128 tx, 128 tx + 129) per axis (the
	/// samples tile_collision reads), without building its heights: Vector2(min, max).
	Vector2 tile_range(int64_t tile, int64_t stride) const;

	/// Stateless PERF-3A open-core helpers (native/core/terra_open_core.{h,cpp}): read nothing of
	/// this derive instance so any thread may call them on a shared stateless TerraDerive probe.
	PackedStringArray open_core_capabilities() const;
	PackedByteArray open_zone_region(const Dictionary &plan, const Rect2i &out, const PackedByteArray &slots,
			const PackedByteArray &density, const PackedByteArray &weights, const PackedByteArray &wet,
			bool local_weights, bool allow_threads) const;
	PackedByteArray open_char_region(const Dictionary &plan, const Rect2i &out, const PackedByteArray &weights,
			bool local_weights, bool allow_threads) const;
	PackedByteArray open_biome_region(const Dictionary &plan, const Rect2i &out, const PackedByteArray &slots,
			const PackedByteArray &density, bool allow_threads) const;
	Dictionary open_slice_zone_inputs(int64_t sx, int64_t sz, const Rect2i &src, const PackedByteArray &slots,
			const PackedByteArray &density, const PackedByteArray &weights, const PackedByteArray &wet) const;
	Dictionary open_paint_starting_cover(const Dictionary &params) const;
	bool open_paint_sparse(
			const Dictionary &params, const PackedByteArray &biome_density, const Variant &surface_weights) const;
	bool open_paint_open(const Dictionary &params, const Variant &surface_weights) const;
	int64_t open_paint_line(const Dictionary &params, const Variant &surface_weights) const;

	/// C++ only: every derived array and record, for stages built on this derive.
	terra::DerivedView derived() const;
};

} // namespace godot
