#include "water_bodies_native.h"
#include "water_bodies_core.h"
#include "water_flow_core.h"
#include "water_hydrology_core.h"

#include <cmath>
#include <cstring>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/rect2.hpp>
#include <godot_cpp/variant/rect2i.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace godot {

namespace {

inline Rect2 cell_rect_to_world(const ttwater::CellRect &r, const Vector2 &origin, const Vector2 &step) {
	// Matches GDScript: Rect2(origin + Vector2(r.position) * step, Vector2(r.size) * step)
	// in exact float32 Vector2 arithmetic.
	const Vector2 pos = origin + Vector2(static_cast<float>(r.x0), static_cast<float>(r.z0)) * step;
	const Vector2 sz = Vector2(static_cast<float>(r.x1 - r.x0), static_cast<float>(r.z1 - r.z0)) * step;
	return Rect2(pos, sz);
}

Dictionary tile_cut_to_dict(const ttwater::TileCut &cut, const Vector2 &origin, const Vector2 &step) {
	PackedVector3Array faces;
	if (!cut.faces.empty()) {
		faces.resize(static_cast<int64_t>(cut.faces.size()));
		Vector3 *dst = faces.ptrw();
		for (size_t i = 0; i < cut.faces.size(); ++i) {
			dst[i] = Vector3(cut.faces[i].x, cut.faces[i].y, cut.faces[i].z);
		}
	}

	Array zones;
	zones.resize(static_cast<int64_t>(cut.zones.size()));
	for (size_t i = 0; i < cut.zones.size(); ++i) {
		const ttwater::ZoneSpec &z = cut.zones[i];
		Dictionary spec;
		spec["level"] = z.level;
		spec["rect"] = cell_rect_to_world(z.cells, origin, step);
		if (!z.steps.empty()) {
			Array steps;
			steps.resize(static_cast<int64_t>(z.steps.size()));
			for (size_t k = 0; k < z.steps.size(); ++k) {
				Dictionary step_dict;
				step_dict["level"] = z.steps[k].level;
				step_dict["rect"] = cell_rect_to_world(z.steps[k].cells, origin, step);
				steps[static_cast<int64_t>(k)] = step_dict;
			}
			spec["steps"] = steps;
		}
		zones[static_cast<int64_t>(i)] = spec;
	}

	Dictionary out;
	out["faces"] = faces;
	out["zones"] = zones;
	return out;
}

PackedByteArray u16_to_bytes(const std::vector<uint16_t> &v) {
	PackedByteArray out;
	if (v.empty()) {
		return out;
	}
	const size_t nbytes = v.size() * sizeof(uint16_t);
	out.resize(static_cast<int64_t>(nbytes));
	std::memcpy(out.ptrw(), v.data(), nbytes);
	return out;
}

PackedByteArray u8_to_bytes(const std::vector<uint8_t> &v) {
	PackedByteArray out;
	if (v.empty()) {
		return out;
	}
	out.resize(static_cast<int64_t>(v.size()));
	std::memcpy(out.ptrw(), v.data(), v.size());
	return out;
}

std::vector<ttwater::FlowObstacle> unpack_obstacles(const PackedFloat32Array &flat) {
	std::vector<ttwater::FlowObstacle> out;
	const int64_t n = flat.size() / 7;
	if (n <= 0) {
		return out;
	}
	const float *p = flat.ptr();
	out.reserve(static_cast<size_t>(n));
	for (int64_t k = 0; k < n; ++k) {
		const float *q = p + k * 7;
		if (!std::isfinite(q[1]) || !std::isfinite(q[2]) || !std::isfinite(q[3]) ||
				!std::isfinite(q[4]) || !std::isfinite(q[5]) || !std::isfinite(q[6])) {
			continue;
		}
		if (q[3] <= 0.0f || q[4] <= 0.0f) {
			continue;
		}
		ttwater::FlowObstacle obs;
		obs.kind = q[0] >= 0.5f ? ttwater::ObstacleKind::Obb : ttwater::ObstacleKind::Circle;
		obs.cx = q[1];
		obs.cz = q[2];
		obs.rx = q[3];
		obs.rz = q[4];
		obs.cos_yaw = q[5];
		obs.sin_yaw = q[6];
		out.push_back(obs);
	}
	return out;
}

} // namespace

void TTWaterBodiesNative::_bind_methods() {
	ClassDB::bind_method(D_METHOD("version"), &TTWaterBodiesNative::version);
	ClassDB::bind_method(
			D_METHOD("cut_tile", "h", "wl", "grid", "origin", "step", "tile", "tile_size"),
			&TTWaterBodiesNative::cut_tile,
			DEFVAL(32));
	ClassDB::bind_method(
			D_METHOD("cut_tiles", "h", "wl", "grid", "origin", "step", "tiles", "tile_size"),
			&TTWaterBodiesNative::cut_tiles,
			DEFVAL(32));
	ClassDB::bind_method(
			D_METHOD("pack_water_tiles", "args"),
			&TTWaterBodiesNative::pack_water_tiles);
	ClassDB::bind_method(
			D_METHOD("pack_arrival_tiles", "arr_data", "grid", "tiles", "base_t", "none_t", "tile_size", "pad"),
			&TTWaterBodiesNative::pack_arrival_tiles,
			DEFVAL(-1.0e9f),
			DEFVAL(64),
			DEFVAL(1));
	ClassDB::bind_method(
			D_METHOD("bake_water_flow", "args"),
			&TTWaterBodiesNative::bake_water_flow);
	ClassDB::bind_method(
			D_METHOD("wrap_water_flow_rgba8", "args"),
			&TTWaterBodiesNative::wrap_water_flow_rgba8);
	ClassDB::bind_method(
			D_METHOD("debris_sync", "handle", "args"),
			&TTWaterBodiesNative::debris_sync);
	ClassDB::bind_method(
			D_METHOD("debris_retone", "handle", "palette"),
			&TTWaterBodiesNative::debris_retone);
	ClassDB::bind_method(
			D_METHOD("debris_step", "handle", "dt"),
			&TTWaterBodiesNative::debris_step);
	ClassDB::bind_method(
			D_METHOD("debris_set_particle", "handle", "index", "pos", "vel"),
			&TTWaterBodiesNative::debris_set_particle);
	ClassDB::bind_method(
			D_METHOD("debris_particle_xz", "handle", "index"),
			&TTWaterBodiesNative::debris_particle_xz);
	ClassDB::bind_method(
			D_METHOD("debris_destroy", "handle"),
			&TTWaterBodiesNative::debris_destroy);
	ClassDB::bind_method(
			D_METHOD("solve_spring_basin", "args"),
			&TTWaterBodiesNative::solve_spring_basin);
}

String TTWaterBodiesNative::version() const {
	return String("ttwater 3 cut bodies rgba16f_tiles flow_sdf debris hydrology");
}

Dictionary TTWaterBodiesNative::cut_tile(
		const PackedFloat32Array &h,
		const PackedFloat32Array &wl,
		const Vector2i &grid,
		const Vector2 &origin,
		const Vector2 &step,
		const Vector2i &tile,
		int32_t tile_size) const {
	const int64_t needed = static_cast<int64_t>(grid.x) * static_cast<int64_t>(grid.y);
	if (grid.x < 2 || grid.y < 2 || needed <= 0 || h.size() < needed || wl.size() < needed) {
		Dictionary empty;
		empty["faces"] = PackedVector3Array();
		empty["zones"] = Array();
		return empty;
	}
	const ttwater::TileCut cut = ttwater::cut_tile(
			h.ptr(),
			wl.ptr(),
			grid.x,
			grid.y,
			static_cast<double>(origin.x),
			static_cast<double>(origin.y),
			static_cast<double>(step.x),
			static_cast<double>(step.y),
			tile.x,
			tile.y,
			tile_size);
	return tile_cut_to_dict(cut, origin, step);
}

Dictionary TTWaterBodiesNative::cut_tiles(
		const PackedFloat32Array &h,
		const PackedFloat32Array &wl,
		const Vector2i &grid,
		const Vector2 &origin,
		const Vector2 &step,
		const Array &tiles,
		int32_t tile_size) const {
	Dictionary out;
	const int64_t needed = static_cast<int64_t>(grid.x) * static_cast<int64_t>(grid.y);
	const bool valid = grid.x >= 2 && grid.y >= 2 && needed > 0 && h.size() >= needed && wl.size() >= needed;
	const float *hp = valid ? h.ptr() : nullptr;
	const float *wlp = valid ? wl.ptr() : nullptr;
	const double ox = static_cast<double>(origin.x);
	const double oz = static_cast<double>(origin.y);
	const double sx = static_cast<double>(step.x);
	const double sz = static_cast<double>(step.y);

	for (int64_t k = 0; k < tiles.size(); ++k) {
		const Vector2i tile = tiles[k];
		if (!valid) {
			Dictionary empty;
			empty["faces"] = PackedVector3Array();
			empty["zones"] = Array();
			out[tile] = empty;
			continue;
		}
		const ttwater::TileCut cut = ttwater::cut_tile(
				hp, wlp, grid.x, grid.y, ox, oz, sx, sz, tile.x, tile.y, tile_size);
		out[tile] = tile_cut_to_dict(cut, origin, step);
	}
	return out;
}

Dictionary TTWaterBodiesNative::pack_water_tiles(const Dictionary &args) const {
	Dictionary out;
	const Vector2i size = args.get(String("size"), Vector2i(0, 0));
	const int64_t count = static_cast<int64_t>(size.x) * static_cast<int64_t>(size.y);
	if (size.x < 1 || size.y < 1 || count <= 0) {
		return out;
	}
	const PackedFloat32Array w_a = args.get(String("w"), PackedFloat32Array());
	const PackedFloat32Array ew_a = args.get(String("ew"), PackedFloat32Array());
	const PackedFloat32Array depth_a = args.get(String("depth"), PackedFloat32Array());
	const PackedFloat32Array ground_a = args.get(String("ground"), PackedFloat32Array());
	const PackedFloat32Array energy_a = args.get(String("energy"), PackedFloat32Array());
	const PackedFloat32Array shore_a = args.get(String("shore"), PackedFloat32Array());
	const PackedFloat32Array steep_a = args.get(String("steep"), PackedFloat32Array());
	const PackedFloat32Array flow_a = args.get(String("flow_u"), PackedFloat32Array());
	const PackedFloat32Array foot_a = args.get(String("foot"), PackedFloat32Array());
	if (w_a.size() < count || ew_a.size() < count || depth_a.size() < count ||
			ground_a.size() < count || energy_a.size() < count || shore_a.size() < count ||
			steep_a.size() < count || flow_a.size() < count || foot_a.size() < count) {
		return out;
	}

	ttwater::WaterFieldView view;
	view.w = w_a.ptr();
	view.ew = ew_a.ptr();
	view.depth = depth_a.ptr();
	view.ground = ground_a.ptr();
	view.energy = energy_a.ptr();
	view.shore = shore_a.ptr();
	view.steep = steep_a.ptr();
	view.flow_u = flow_a.ptr();
	view.foot = foot_a.ptr();
	view.nx = size.x;
	view.nz = size.y;
	view.depth_floor = static_cast<float>(static_cast<double>(args.get(String("depth_floor"), -0.3)));
	view.shore_far = static_cast<float>(static_cast<double>(args.get(String("shore_far"), 4.0)));
	view.no_flow_u = static_cast<float>(static_cast<double>(args.get(String("no_flow_u"), -1.0e6)));
	view.no_foot = static_cast<float>(static_cast<double>(args.get(String("no_foot"), 1.0e6)));

	const int32_t tile_size = static_cast<int32_t>(static_cast<int64_t>(args.get(String("tile_size"), ttwater::PACK_TILE)));
	const int32_t pad = static_cast<int32_t>(static_cast<int64_t>(args.get(String("pad"), ttwater::PACK_PAD)));
	const Array tiles = args.get(String("tiles"), Array());

	for (int64_t k = 0; k < tiles.size(); ++k) {
		const Vector2i tile = tiles[k];
		const ttwater::WaterTilePack packed = ttwater::pack_water_tile_rgba16f(view, tile.x, tile.y, tile_size, pad);
		Dictionary item;
		item["active"] = packed.active;
		if (packed.active) {
			item["u_base"] = static_cast<double>(packed.u_base);
			item["a"] = u16_to_bytes(packed.a);
			item["b"] = u16_to_bytes(packed.b);
		}
		out[tile] = item;
	}
	return out;
}

Dictionary TTWaterBodiesNative::pack_arrival_tiles(
		const PackedFloat32Array &arr_data,
		const Vector2i &grid,
		const Array &tiles,
		double base_t,
		float none_t,
		int32_t tile_size,
		int32_t pad) const {
	Dictionary out;
	const int64_t needed = static_cast<int64_t>(grid.x) * static_cast<int64_t>(grid.y) * 2;
	if (grid.x < 1 || grid.y < 1 || needed <= 0 || arr_data.size() < needed) {
		return out;
	}
	const float *ptr = arr_data.ptr();
	for (int64_t k = 0; k < tiles.size(); ++k) {
		const Vector2i tile = tiles[k];
		const std::vector<uint16_t> rgba = ttwater::pack_arrival_tile_rgba16f(
				ptr, grid.x, grid.y, tile.x, tile.y, base_t, none_t, tile_size, pad);
		out[tile] = u16_to_bytes(rgba);
	}
	return out;
}

PackedByteArray TTWaterBodiesNative::bake_water_flow(const Dictionary &args) const {
	const Vector2i size = args.get(String("size"), Vector2i(0, 0));
	if (size.x < 1 || size.y < 1 || size.x > 4096 || size.y > 4096) {
		return PackedByteArray();
	}
	const int64_t count = static_cast<int64_t>(size.x) * static_cast<int64_t>(size.y);
	const Vector2 origin = args.get(String("origin"), Vector2(0.0f, 0.0f));
	const Vector2 step = args.get(String("step"), Vector2(0.25f, 0.25f));
	if (step.x <= 0.0f || step.y <= 0.0f) {
		return PackedByteArray();
	}

	ttwater::WaterFlowBakeInput in;
	in.nx = size.x;
	in.nz = size.y;
	in.origin_x = origin.x;
	in.origin_z = origin.y;
	in.step_x = step.x;
	in.step_z = step.y;
	in.smoothing_m = static_cast<float>(static_cast<double>(args.get(String("smoothing_m"), ttwater::FLOW_DEFAULT_SMOOTHING_M)));
	in.bank_fade_passes = static_cast<int32_t>(static_cast<int64_t>(args.get(String("bank_fade_passes"), 1)));
	in.edge_inset = static_cast<int32_t>(static_cast<int64_t>(args.get(String("edge_inset"), ttwater::FLOW_DEFAULT_EDGE_INSET)));
	in.rgba8 = static_cast<bool>(args.get(String("rgba8"), true));

	const PackedByteArray wet_mask = args.get(String("wet_mask"), PackedByteArray());
	const PackedFloat32Array doc_heights = args.get(String("doc_heights"), PackedFloat32Array());
	const PackedFloat32Array doc_levels = args.get(String("doc_levels"), PackedFloat32Array());
	const PackedByteArray doc_sheets = args.get(String("doc_sheets"), PackedByteArray());
	const PackedByteArray pond_mask = args.get(String("pond_mask"), PackedByteArray());
	const PackedFloat32Array pond_levels = args.get(String("pond_levels"), PackedFloat32Array());
	if (wet_mask.size() >= count) {
		in.wet_mask = wet_mask.ptr();
	} else {
		const Vector2i doc_size = args.get(String("doc_size"), Vector2i(0, 0));
		const int64_t doc_count = static_cast<int64_t>(doc_size.x) * static_cast<int64_t>(doc_size.y);
		if (doc_size.x >= 2 && doc_size.y >= 2 && doc_heights.size() >= doc_count) {
			const Vector2 doc_origin = args.get(String("doc_origin"), Vector2(0.0f, 0.0f));
			const Vector2 doc_step = args.get(String("doc_step"), Vector2(0.25f, 0.25f));
			in.doc_heights = doc_heights.ptr();
			in.doc_levels = doc_levels.size() >= doc_count ? doc_levels.ptr() : nullptr;
			in.doc_sheets = doc_sheets.size() >= doc_count ? doc_sheets.ptr() : nullptr;
			in.pond_mask = pond_mask.size() >= doc_count ? pond_mask.ptr() : nullptr;
			in.pond_levels = pond_levels.size() >= 256 ? pond_levels.ptr() : nullptr;
			in.doc_nx = doc_size.x;
			in.doc_nz = doc_size.y;
			in.doc_origin_x = doc_origin.x;
			in.doc_origin_z = doc_origin.y;
			in.doc_step_x = doc_step.x;
			in.doc_step_z = doc_step.y;
			in.dry_sentinel = static_cast<float>(static_cast<double>(args.get(String("dry_sentinel"), -1.0e9)));
		}
	}

	const Array rivers_arr = args.get(String("rivers"), Array());
	std::vector<std::vector<float>> river_pts_storage;
	std::vector<PackedFloat32Array> river_hw_storage;
	std::vector<ttwater::RiverCourse> courses;
	river_pts_storage.reserve(static_cast<size_t>(rivers_arr.size()));
	river_hw_storage.reserve(static_cast<size_t>(rivers_arr.size()));
	courses.reserve(static_cast<size_t>(rivers_arr.size()));
	for (int64_t r = 0; r < rivers_arr.size(); ++r) {
		const Dictionary rd = rivers_arr[r];
		const PackedVector2Array pts = rd.get(String("points"), PackedVector2Array());
		const PackedFloat32Array hw = rd.get(String("half_widths"), PackedFloat32Array());
		const int64_t npts = std::min(pts.size(), hw.size());
		if (npts < 2) {
			continue;
		}
		std::vector<float> flat_pts(static_cast<size_t>(npts) * 2u);
		const Vector2 *pp = pts.ptr();
		for (int64_t k = 0; k < npts; ++k) {
			flat_pts[static_cast<size_t>(k) * 2u] = pp[k].x;
			flat_pts[static_cast<size_t>(k) * 2u + 1u] = pp[k].y;
		}
		river_pts_storage.push_back(std::move(flat_pts));
		river_hw_storage.push_back(hw);
		ttwater::RiverCourse rc;
		rc.points_xz = river_pts_storage.back().data();
		rc.half_widths = river_hw_storage.back().ptr();
		rc.point_count = static_cast<int32_t>(npts);
		rc.speed = static_cast<float>(static_cast<double>(rd.get(String("speed"), 1.0)));
		rc.bank_m = static_cast<float>(static_cast<double>(rd.get(String("bank_m"), ttwater::FLOW_DEFAULT_BANK_M)));
		rc.level_m = static_cast<float>(static_cast<double>(rd.get(String("level_m"), -1.0e9)));
		rc.fed_pond_id = static_cast<uint8_t>(static_cast<int64_t>(rd.get(String("fed_pond_id"), 0)) & 0xFF);
		rc.flush_start = static_cast<bool>(rd.get(String("flush_start"), false));
		rc.flush_end = static_cast<bool>(rd.get(String("flush_end"), false));
		courses.push_back(rc);
	}
	in.rivers = courses.empty() ? nullptr : courses.data();
	in.river_count = static_cast<int32_t>(courses.size());

	const PackedFloat32Array obs_flat = args.get(String("obstacles"), PackedFloat32Array());
	const std::vector<ttwater::FlowObstacle> obstacles = unpack_obstacles(obs_flat);
	in.obstacles = obstacles.empty() ? nullptr : obstacles.data();
	in.obstacle_count = static_cast<int32_t>(obstacles.size());

	const ttwater::WaterFlowOutput res = ttwater::bake_water_flow(in);
	return u8_to_bytes(res.pixels);
}

PackedByteArray TTWaterBodiesNative::wrap_water_flow_rgba8(const Dictionary &args) const {
	const Vector2i size = args.get(String("size"), Vector2i(0, 0));
	if (size.x < 1 || size.y < 1 || size.x > 4096 || size.y > 4096) {
		return PackedByteArray();
	}
	const int64_t count = static_cast<int64_t>(size.x) * static_cast<int64_t>(size.y);
	const PackedByteArray rg_flow = args.get(String("rg_flow"), PackedByteArray());
	if (rg_flow.size() < count * 2) {
		return PackedByteArray();
	}
	const Vector2 origin = args.get(String("origin"), Vector2(0.0f, 0.0f));
	const Vector2 step = args.get(String("step"), Vector2(0.25f, 0.25f));
	if (step.x <= 0.0f || step.y <= 0.0f) {
		return PackedByteArray();
	}

	ttwater::WaterFlowWrapInput in;
	in.nx = size.x;
	in.nz = size.y;
	in.origin_x = origin.x;
	in.origin_z = origin.y;
	in.step_x = step.x;
	in.step_z = step.y;
	in.rg_flow = rg_flow.ptr();
	in.edge_inset = static_cast<int32_t>(static_cast<int64_t>(args.get(String("edge_inset"), 0)));

	const PackedFloat32Array shore_sdf = args.get(String("shore_sdf"), PackedFloat32Array());
	const PackedByteArray wet_mask = args.get(String("wet_mask"), PackedByteArray());
	if (shore_sdf.size() >= count) {
		in.shore_sdf = shore_sdf.ptr();
	} else if (wet_mask.size() >= count) {
		in.wet_mask = wet_mask.ptr();
	}

	const PackedFloat32Array obs_flat = args.get(String("obstacles"), PackedFloat32Array());
	const std::vector<ttwater::FlowObstacle> obstacles = unpack_obstacles(obs_flat);
	in.obstacles = obstacles.empty() ? nullptr : obstacles.data();
	in.obstacle_count = static_cast<int32_t>(obstacles.size());

	const ttwater::WaterFlowOutput res = ttwater::wrap_water_flow_rgba8(in);
	return u8_to_bytes(res.pixels);
}

static PackedFloat32Array vec_f32_to_packed(const std::vector<float> &v) {
	PackedFloat32Array out;
	if (v.empty()) {
		return out;
	}
	out.resize(static_cast<int64_t>(v.size()));
	std::memcpy(out.ptrw(), v.data(), v.size() * sizeof(float));
	return out;
}

static std::vector<float> unpack_palette(const PackedColorArray &palette) {
	std::vector<float> out(static_cast<size_t>(palette.size()) * 4u);
	const Color *cp = palette.ptr();
	for (int64_t i = 0; i < palette.size(); ++i) {
		out[static_cast<size_t>(i) * 4u + 0] = cp[i].r;
		out[static_cast<size_t>(i) * 4u + 1] = cp[i].g;
		out[static_cast<size_t>(i) * 4u + 2] = cp[i].b;
		out[static_cast<size_t>(i) * 4u + 3] = 1.0f;
	}
	return out;
}

Dictionary TTWaterBodiesNative::debris_sync(int32_t handle, const Dictionary &args) const {
	Dictionary out;
	const int32_t target_count = static_cast<int32_t>(static_cast<int64_t>(args.get(String("count"), 0)));
	const Vector2i size = args.get(String("size"), Vector2i(0, 0));
	const Vector2 origin = args.get(String("origin"), Vector2(0.0f, 0.0f));
	const Vector2 step = args.get(String("step"), Vector2(0.25f, 0.25f));
	const PackedFloat32Array w_a = args.get(String("w"), PackedFloat32Array());
	const PackedFloat32Array ew_a = args.get(String("ew"), PackedFloat32Array());
	const PackedFloat32Array shore_a = args.get(String("shore"), PackedFloat32Array());
	const PackedByteArray flow_a = args.get(String("flow_bytes"), PackedByteArray());
	const Vector2i flow_size = args.get(String("flow_size"), Vector2i(0, 0));
	const int32_t flow_stride = static_cast<int32_t>(static_cast<int64_t>(args.get(String("flow_stride"), 2)));
	const PackedVector2Array spawns_a = args.get(String("spawns"), PackedVector2Array());
	const PackedColorArray palette_a = args.get(String("palette"), PackedColorArray());
	const bool is_winter = static_cast<bool>(args.get(String("is_winter"), false));

	const int64_t ncells = static_cast<int64_t>(size.x) * static_cast<int64_t>(size.y);
	if (target_count <= 0 || size.x < 3 || size.y < 3 || w_a.size() < ncells ||
			ew_a.size() < ncells || shore_a.size() < ncells || spawns_a.is_empty()) {
		out["handle"] = handle;
		out["buf"] = PackedFloat32Array();
		return out;
	}

	std::vector<float> spawns_flat(static_cast<size_t>(spawns_a.size()) * 2u);
	const Vector2 *sp = spawns_a.ptr();
	for (int64_t i = 0; i < spawns_a.size(); ++i) {
		spawns_flat[static_cast<size_t>(i) * 2u] = sp[i].x;
		spawns_flat[static_cast<size_t>(i) * 2u + 1u] = sp[i].y;
	}
	const std::vector<float> pal_flat = unpack_palette(palette_a);

	const int64_t needed_flow = static_cast<int64_t>(flow_size.x) * static_cast<int64_t>(flow_size.y) * flow_stride;
	const uint8_t *fl_ptr = (flow_size.x >= 2 && flow_size.y >= 2 && flow_a.size() >= needed_flow)
			? flow_a.ptr()
			: nullptr;

	std::lock_guard<std::mutex> lock(debris_mutex);
	int32_t id = handle;
	if (id <= 0 || debris_sims.find(id) == debris_sims.end()) {
		id = next_debris_id++;
	}
	ttwater::DebrisSim &sim = debris_sims[id];
	sim.sync(
			target_count,
			size.x,
			size.y,
			origin.x,
			origin.y,
			step.x,
			step.y,
			w_a.ptr(),
			ew_a.ptr(),
			shore_a.ptr(),
			fl_ptr,
			flow_size.x,
			flow_size.y,
			flow_stride,
			spawns_flat.data(),
			static_cast<int32_t>(spawns_a.size()),
			pal_flat.empty() ? nullptr : pal_flat.data(),
			static_cast<int32_t>(palette_a.size()),
			is_winter);
	out["handle"] = id;
	out["buf"] = vec_f32_to_packed(sim.buf);
	return out;
}

PackedFloat32Array TTWaterBodiesNative::debris_retone(int32_t handle, const PackedColorArray &palette) const {
	std::lock_guard<std::mutex> lock(debris_mutex);
	auto it = debris_sims.find(handle);
	if (it == debris_sims.end()) {
		return PackedFloat32Array();
	}
	const std::vector<float> pal_flat = unpack_palette(palette);
	it->second.retone(pal_flat.empty() ? nullptr : pal_flat.data(), static_cast<int32_t>(palette.size()));
	return vec_f32_to_packed(it->second.buf);
}

PackedFloat32Array TTWaterBodiesNative::debris_step(int32_t handle, float dt) const {
	std::lock_guard<std::mutex> lock(debris_mutex);
	auto it = debris_sims.find(handle);
	if (it == debris_sims.end()) {
		return PackedFloat32Array();
	}
	it->second.step(dt);
	return vec_f32_to_packed(it->second.buf);
}

void TTWaterBodiesNative::debris_set_particle(
		int32_t handle, int32_t index, const Vector2 &pos, const Vector2 &vel) const {
	std::lock_guard<std::mutex> lock(debris_mutex);
	auto it = debris_sims.find(handle);
	if (it == debris_sims.end()) {
		return;
	}
	it->second.set_particle(index, pos.x, pos.y, vel.x, vel.y);
}

Vector2 TTWaterBodiesNative::debris_particle_xz(int32_t handle, int32_t index) const {
	std::lock_guard<std::mutex> lock(debris_mutex);
	auto it = debris_sims.find(handle);
	if (it == debris_sims.end()) {
		return Vector2();
	}
	float x = 0.0f;
	float z = 0.0f;
	it->second.get_particle_xz(index, x, z);
	return Vector2(x, z);
}

void TTWaterBodiesNative::debris_destroy(int32_t handle) const {
	std::lock_guard<std::mutex> lock(debris_mutex);
	debris_sims.erase(handle);
}

Dictionary TTWaterBodiesNative::solve_spring_basin(const Dictionary &args) const {
	Dictionary out;
	out["valid"] = false;
	out["has_basin"] = false;
	out["spills_over"] = false;
	out["seed_ground_y"] = 0.0;
	out["saddle_y"] = 0.0;
	out["surface_y"] = 0.0;
	out["saddle_cell"] = Vector2i(-1, -1);
	out["flooded_count"] = 0;
	out["bounds"] = Rect2i();
	out["flooded_mask"] = PackedByteArray();
	out["spill_path"] = PackedVector2Array();
	out["spill_path_y"] = PackedFloat32Array();

	const Vector2i size = args.get(String("size"), Vector2i(0, 0));
	const int64_t count = static_cast<int64_t>(size.x) * static_cast<int64_t>(size.y);
	const PackedFloat32Array heights = args.get(String("heights"), PackedFloat32Array());
	if (size.x < 2 || size.y < 2 || count <= 0 || heights.size() < count) {
		return out;
	}

	const Vector2 origin = args.get(String("origin"), Vector2(0.0f, 0.0f));
	const Vector2 step = args.get(String("step"), Vector2(0.25f, 0.25f));
	const Vector2i seed = args.get(String("seed"), Vector2i(-1, -1));

	ttwater::HydrologyParams params;
	params.heights = heights.ptr();
	params.nx = size.x;
	params.nz = size.y;
	params.origin_x = origin.x;
	params.origin_z = origin.y;
	params.step_x = step.x;
	params.step_z = step.y;
	params.seed_x = seed.x;
	params.seed_z = seed.y;
	params.max_depth_m = static_cast<float>(static_cast<double>(args.get(String("max_depth_m"), 0.0)));
	params.max_area_cells = static_cast<int32_t>(static_cast<int64_t>(args.get(String("max_area_cells"), 0)));
	params.min_depth_m = static_cast<float>(
			static_cast<double>(args.get(String("min_depth_m"), static_cast<double>(ttwater::HYDROLOGY_MIN_DEPTH_DEFAULT))));
	params.max_spill_steps = static_cast<int32_t>(
			static_cast<int64_t>(args.get(String("max_spill_steps"), ttwater::HYDROLOGY_DEFAULT_MAX_SPILL_STEPS)));

	const ttwater::HydrologyResult res = ttwater::solve_spring_basin(params);
	out["valid"] = res.valid;
	if (!res.valid) {
		return out;
	}
	out["has_basin"] = res.has_basin;
	out["spills_over"] = res.spills_over;
	out["seed_ground_y"] = static_cast<double>(res.seed_ground_y);
	out["saddle_y"] = static_cast<double>(res.saddle_y);
	out["surface_y"] = static_cast<double>(res.surface_y);
	out["saddle_cell"] = Vector2i(res.saddle_x, res.saddle_z);
	out["flooded_count"] = res.flooded_count;
	if (res.flooded_count > 0 && res.bounds_x1 >= res.bounds_x0 && res.bounds_z1 >= res.bounds_z0) {
		out["bounds"] = Rect2i(
				res.bounds_x0,
				res.bounds_z0,
				res.bounds_x1 - res.bounds_x0 + 1,
				res.bounds_z1 - res.bounds_z0 + 1);
	}
	out["flooded_mask"] = u8_to_bytes(res.flooded_mask);

	const size_t npts = res.spill_path_xz.size() / 2u;
	PackedVector2Array path;
	if (npts > 0) {
		path.resize(static_cast<int64_t>(npts));
		Vector2 *dst = path.ptrw();
		for (size_t i = 0; i < npts; ++i) {
			dst[i] = Vector2(res.spill_path_xz[i * 2u], res.spill_path_xz[i * 2u + 1u]);
		}
	}
	out["spill_path"] = path;
	out["spill_path_y"] = vec_f32_to_packed(res.spill_path_y);
	return out;
}

} // namespace godot
