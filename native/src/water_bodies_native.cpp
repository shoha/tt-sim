#include "water_bodies_native.h"
#include "occlusion_core.h"
#include "water_bodies_core.h"
#include "water_flow_core.h"
#include "water_hydrology_core.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/rect2.hpp>
#include <godot_cpp/variant/rect2i.hpp>
#include <godot_cpp/variant/variant_internal.hpp>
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
	ClassDB::bind_method(
			D_METHOD("bake_occlusion", "args", "data_target"),
			&TTWaterBodiesNative::bake_occlusion);
	ClassDB::bind_method(
			D_METHOD("merge_water_tile_arrays", "member_arrays"),
			&TTWaterBodiesNative::merge_water_tile_arrays);
	ClassDB::bind_method(
			D_METHOD("blit_rect_f32", "dst", "dst_size", "src", "src_size", "dst_rect", "src_pos", "stride"),
			&TTWaterBodiesNative::blit_rect_f32,
			DEFVAL(1));
	ClassDB::bind_method(
			D_METHOD("crop_rect_f32", "src", "src_size", "rect"),
			&TTWaterBodiesNative::crop_rect_f32);
	ClassDB::bind_method(
			D_METHOD("crop_rect_u8", "src", "src_size", "rect"),
			&TTWaterBodiesNative::crop_rect_u8);
	ClassDB::bind_method(
			D_METHOD("copy_field_rect", "src", "dst", "grid", "rect", "stride"),
			&TTWaterBodiesNative::copy_field_rect,
			DEFVAL(1));
	ClassDB::bind_method(
			D_METHOD("downsample_flow_rg8", "rg_flow", "src_size", "dst_size"),
			&TTWaterBodiesNative::downsample_flow_rg8);
	ClassDB::bind_method(
			D_METHOD("downsample_shore_sdf", "shore", "src_size", "dst_size"),
			&TTWaterBodiesNative::downsample_shore_sdf);
	ClassDB::bind_method(
			D_METHOD("water_shore_inplace", "args", "shore_target"),
			&TTWaterBodiesNative::water_shore_inplace);
}

String TTWaterBodiesNative::version() const {
	return String("ttwater 4 cut bodies rgba16f_tiles flow_sdf debris hydrology occlusion tile_merge");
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

Dictionary TTWaterBodiesNative::bake_occlusion(const Dictionary &args, const Variant &data_target) const {
	Dictionary out;
	out["texels"] = int64_t(0);
	out["whole"] = false;
	out["sorted_marks"] = PackedFloat32Array();
	out["rgbah"] = PackedByteArray();

	if (data_target.get_type() != Variant::PACKED_FLOAT32_ARRAY) {
		return out;
	}
	const Vector2i size = args.get(String("size"), Vector2i(0, 0));
	if (size.x <= 0 || size.y <= 0 || size.x > ttocc::MAX_SIDE || size.y > ttocc::MAX_SIDE) {
		return out;
	}
	const int64_t expected_floats =
			static_cast<int64_t>(size.x) * static_cast<int64_t>(size.y) * ttocc::CHANNELS;

	Variant *dv = const_cast<Variant *>(&data_target);
	PackedFloat32Array *data_arr = VariantInternal::get_float32_array(dv);
	if (data_arr == nullptr) {
		return out;
	}
	const bool resized = data_arr->size() != expected_floats;
	if (resized) {
		data_arr->resize(expected_floats);
		if (expected_floats > 0) {
			std::memset(data_arr->ptrw(), 0, static_cast<size_t>(expected_floats) * sizeof(float));
		}
	}

	const Vector2 origin = args.get(String("origin"), Vector2(0.0f, 0.0f));
	const Vector2 prev_origin = args.get(String("prev_origin"), Vector2(0.0f, 0.0f));
	const Vector2i prev_size = args.get(String("prev_size"), Vector2i(0, 0));
	const PackedFloat32Array prev_marks = args.get(String("prev_marks"), PackedFloat32Array());
	const PackedFloat32Array new_marks = args.get(String("new_marks"), PackedFloat32Array());

	ttocc::BakeInput in;
	in.origin_x = static_cast<double>(origin.x);
	in.origin_z = static_cast<double>(origin.y);
	in.size_x = size.x;
	in.size_z = size.y;
	in.texel_m = static_cast<double>(args.get(String("texel_m"), ttocc::MIN_TEXEL_M));
	in.prev_origin_x = static_cast<double>(prev_origin.x);
	in.prev_origin_z = static_cast<double>(prev_origin.y);
	in.prev_size_x = resized ? 0 : prev_size.x;
	in.prev_size_z = resized ? 0 : prev_size.y;
	in.prev_texel_m = static_cast<double>(args.get(String("prev_texel_m"), 0.0));
	in.prev_marks = prev_marks.size() >= ttocc::MARK_STRIDE ? prev_marks.ptr() : nullptr;
	in.prev_mark_count = static_cast<int32_t>(prev_marks.size() / ttocc::MARK_STRIDE);
	in.new_marks = new_marks.size() >= ttocc::MARK_STRIDE ? new_marks.ptr() : nullptr;
	in.new_mark_count = static_cast<int32_t>(new_marks.size() / ttocc::MARK_STRIDE);
	in.pack_rgbah = static_cast<bool>(args.get(String("pack_rgbah"), true));
	in.force_pack_rgbah = static_cast<bool>(args.get(String("force_pack_rgbah"), false));

	const ttocc::BakeOutput res = ttocc::bake_occlusion_inplace(in, data_arr->ptrw(), data_arr->size());
	out["texels"] = res.texels_written;
	out["whole"] = res.whole;
	out["sorted_marks"] = vec_f32_to_packed(res.sorted_marks);
	out["rgbah"] = u16_to_bytes(res.rgbah);
	return out;
}

Dictionary TTWaterBodiesNative::merge_water_tile_arrays(const Array &member_arrays) const {
	// Godot 4 Mesh::ArrayType indices (kept header-free for native/build_profile.json).
	constexpr int64_t kArrayVertex = 0;
	constexpr int64_t kArrayNormal = 1;
	constexpr int64_t kArrayTexUv = 4;
	constexpr int64_t kArrayCustom0 = 6;
	constexpr int64_t kArrayCustom1 = 7;
	constexpr int64_t kArrayCustom2 = 8;
	constexpr int64_t kArrayIndex = 12;
	constexpr int64_t kArrayMax = 13;

	Dictionary out;
	const int64_t mcount = member_arrays.size();
	if (mcount <= 0) {
		return out;
	}

	struct MemberView {
		PackedVector3Array v;
		PackedVector3Array n;
		PackedVector2Array uv;
		PackedFloat32Array c0;
		PackedFloat32Array c1;
		PackedFloat32Array c2;
		PackedInt32Array idx;
	};
	std::vector<MemberView> views;
	views.reserve(static_cast<size_t>(mcount));

	int64_t total_verts = 0;
	int64_t total_indices = 0;
	for (int64_t k = 0; k < mcount; ++k) {
		const Array arr = member_arrays[k];
		if (arr.size() <= kArrayIndex) {
			continue;
		}
		MemberView mv;
		mv.v = arr[kArrayVertex];
		mv.idx = arr[kArrayIndex];
		const int64_t vn = mv.v.size();
		const int64_t in_n = mv.idx.size();
		if (vn <= 0 || in_n <= 0) {
			continue;
		}
		mv.n = arr[kArrayNormal];
		mv.uv = arr[kArrayTexUv];
		mv.c0 = arr[kArrayCustom0];
		mv.c1 = arr[kArrayCustom1];
		mv.c2 = arr[kArrayCustom2];
		if (mv.n.size() != vn || mv.uv.size() != vn ||
				mv.c0.size() != vn * 4 || mv.c1.size() != vn * 4 || mv.c2.size() != vn * 4) {
			continue;
		}
		total_verts += vn;
		total_indices += in_n;
		views.push_back(std::move(mv));
	}
	if (total_verts <= 0 || total_indices <= 0) {
		return out;
	}

	PackedVector3Array verts;
	PackedVector3Array norms;
	PackedVector2Array uvs;
	PackedFloat32Array c0;
	PackedFloat32Array c1;
	PackedFloat32Array c2;
	PackedInt32Array indices;
	verts.resize(total_verts);
	norms.resize(total_verts);
	uvs.resize(total_verts);
	c0.resize(total_verts * 4);
	c1.resize(total_verts * 4);
	c2.resize(total_verts * 4);
	indices.resize(total_indices);

	Vector3 *vp = verts.ptrw();
	Vector3 *np = norms.ptrw();
	Vector2 *up = uvs.ptrw();
	float *c0p = c0.ptrw();
	float *c1p = c1.ptrw();
	float *c2p = c2.ptrw();
	int32_t *ip = indices.ptrw();

	int64_t voff = 0;
	int64_t ioff = 0;
	for (const MemberView &mv : views) {
		const int64_t vn = mv.v.size();
		const int64_t in_n = mv.idx.size();
		std::memcpy(vp + voff, mv.v.ptr(), static_cast<size_t>(vn) * sizeof(Vector3));
		std::memcpy(np + voff, mv.n.ptr(), static_cast<size_t>(vn) * sizeof(Vector3));
		std::memcpy(up + voff, mv.uv.ptr(), static_cast<size_t>(vn) * sizeof(Vector2));
		std::memcpy(c0p + voff * 4, mv.c0.ptr(), static_cast<size_t>(vn * 4) * sizeof(float));
		std::memcpy(c1p + voff * 4, mv.c1.ptr(), static_cast<size_t>(vn * 4) * sizeof(float));
		std::memcpy(c2p + voff * 4, mv.c2.ptr(), static_cast<size_t>(vn * 4) * sizeof(float));
		const int32_t base = static_cast<int32_t>(voff);
		const int32_t *src_i = mv.idx.ptr();
		int32_t *dst_i = ip + ioff;
		for (int64_t j = 0; j < in_n; ++j) {
			dst_i[j] = src_i[j] + base;
		}
		voff += vn;
		ioff += in_n;
	}

	Array out_arrays;
	out_arrays.resize(kArrayMax);
	out_arrays[kArrayVertex] = verts;
	out_arrays[kArrayNormal] = norms;
	out_arrays[kArrayTexUv] = uvs;
	out_arrays[kArrayCustom0] = c0;
	out_arrays[kArrayCustom1] = c1;
	out_arrays[kArrayCustom2] = c2;
	out_arrays[kArrayIndex] = indices;

	out["arrays"] = out_arrays;
	out["vertices"] = total_verts;
	out["triangles"] = total_indices / 3;
	return out;
}

bool TTWaterBodiesNative::blit_rect_f32(
		const Variant &dst,
		const Vector2i &dst_size,
		const PackedFloat32Array &src,
		const Vector2i &src_size,
		const Rect2i &dst_rect,
		const Vector2i &src_pos,
		int32_t stride) const {
	if (dst.get_type() != Variant::PACKED_FLOAT32_ARRAY || stride < 1 ||
			dst_size.x <= 0 || dst_size.y <= 0 || src_size.x <= 0 || src_size.y <= 0 ||
			!dst_rect.has_area()) {
		return false;
	}
	if (dst_rect.position.x < 0 || dst_rect.position.y < 0 ||
			dst_rect.position.x + dst_rect.size.x > dst_size.x ||
			dst_rect.position.y + dst_rect.size.y > dst_size.y ||
			src_pos.x < 0 || src_pos.y < 0 ||
			src_pos.x + dst_rect.size.x > src_size.x ||
			src_pos.y + dst_rect.size.y > src_size.y) {
		return false;
	}
	const int64_t dst_need = static_cast<int64_t>(dst_size.x) * static_cast<int64_t>(dst_size.y) * stride;
	const int64_t src_need = static_cast<int64_t>(src_size.x) * static_cast<int64_t>(src_size.y) * stride;
	Variant *dv = const_cast<Variant *>(&dst);
	PackedFloat32Array *dst_arr = VariantInternal::get_float32_array(dv);
	if (dst_arr == nullptr || dst_arr->size() < dst_need || src.size() < src_need) {
		return false;
	}
	float *dp = dst_arr->ptrw();
	const float *sp = src.ptr();
	const size_t row_bytes = static_cast<size_t>(dst_rect.size.x) * static_cast<size_t>(stride) * sizeof(float);
	for (int32_t z = 0; z < dst_rect.size.y; ++z) {
		const int64_t doff = (static_cast<int64_t>(dst_rect.position.y + z) * dst_size.x + dst_rect.position.x) * stride;
		const int64_t soff = (static_cast<int64_t>(src_pos.y + z) * src_size.x + src_pos.x) * stride;
		std::memcpy(dp + doff, sp + soff, row_bytes);
	}
	return true;
}

PackedFloat32Array TTWaterBodiesNative::crop_rect_f32(
		const PackedFloat32Array &src,
		const Vector2i &src_size,
		const Rect2i &rect) const {
	PackedFloat32Array out;
	if (src_size.x <= 0 || src_size.y <= 0 || !rect.has_area()) {
		return out;
	}
	const Rect2i clipped = rect.intersection(Rect2i(0, 0, src_size.x, src_size.y));
	if (!clipped.has_area()) {
		return out;
	}
	const int64_t src_need = static_cast<int64_t>(src_size.x) * static_cast<int64_t>(src_size.y);
	if (src.size() < src_need) {
		return out;
	}
	out.resize(static_cast<int64_t>(clipped.size.x) * static_cast<int64_t>(clipped.size.y));
	const float *sp = src.ptr();
	float *dp = out.ptrw();
	const size_t row_bytes = static_cast<size_t>(clipped.size.x) * sizeof(float);
	for (int32_t z = 0; z < clipped.size.y; ++z) {
		const int64_t soff = static_cast<int64_t>(clipped.position.y + z) * src_size.x + clipped.position.x;
		const int64_t doff = static_cast<int64_t>(z) * clipped.size.x;
		std::memcpy(dp + doff, sp + soff, row_bytes);
	}
	return out;
}

PackedByteArray TTWaterBodiesNative::crop_rect_u8(
		const PackedByteArray &src,
		const Vector2i &src_size,
		const Rect2i &rect) const {
	PackedByteArray out;
	if (src_size.x <= 0 || src_size.y <= 0 || !rect.has_area()) {
		return out;
	}
	const Rect2i clipped = rect.intersection(Rect2i(0, 0, src_size.x, src_size.y));
	if (!clipped.has_area()) {
		return out;
	}
	const int64_t src_need = static_cast<int64_t>(src_size.x) * static_cast<int64_t>(src_size.y);
	if (src.size() < src_need) {
		return out;
	}
	out.resize(static_cast<int64_t>(clipped.size.x) * static_cast<int64_t>(clipped.size.y));
	const uint8_t *sp = src.ptr();
	uint8_t *dp = out.ptrw();
	const size_t row_bytes = static_cast<size_t>(clipped.size.x);
	for (int32_t z = 0; z < clipped.size.y; ++z) {
		const int64_t soff = static_cast<int64_t>(clipped.position.y + z) * src_size.x + clipped.position.x;
		const int64_t doff = static_cast<int64_t>(z) * clipped.size.x;
		std::memcpy(dp + doff, sp + soff, row_bytes);
	}
	return out;
}

bool TTWaterBodiesNative::copy_field_rect(
		const Variant &src,
		const Variant &dst,
		const Vector2i &grid,
		const Rect2i &rect,
		int32_t stride) const {
	if (src.get_type() != dst.get_type() || stride < 1 || grid.x <= 0 || grid.y <= 0) {
		return false;
	}
	const Rect2i clipped = rect.intersection(Rect2i(0, 0, grid.x, grid.y));
	if (!clipped.has_area()) {
		return true;
	}
	const int64_t needed = static_cast<int64_t>(grid.x) * static_cast<int64_t>(grid.y) * stride;
	Variant *sv = const_cast<Variant *>(&src);
	Variant *dv = const_cast<Variant *>(&dst);

	auto copy_rows = [&](const uint8_t *sp, uint8_t *dp, size_t elem_bytes) {
		if (sp == dp) {
			return;
		}
		const size_t sample_bytes = static_cast<size_t>(stride) * elem_bytes;
		const size_t row_bytes = static_cast<size_t>(clipped.size.x) * sample_bytes;
		for (int32_t z = 0; z < clipped.size.y; ++z) {
			const int64_t off = (static_cast<int64_t>(clipped.position.y + z) * grid.x + clipped.position.x);
			const size_t byte_off = static_cast<size_t>(off) * sample_bytes;
			std::memmove(dp + byte_off, sp + byte_off, row_bytes);
		}
	};

	if (src.get_type() == Variant::PACKED_FLOAT32_ARRAY) {
		const PackedFloat32Array *sa = VariantInternal::get_float32_array(sv);
		PackedFloat32Array *da = VariantInternal::get_float32_array(dv);
		if (sa == nullptr || da == nullptr || sa->size() < needed || da->size() < needed) {
			return false;
		}
		if (sa->ptr() == da->ptr()) {
			return true;
		}
		copy_rows(reinterpret_cast<const uint8_t *>(sa->ptr()), reinterpret_cast<uint8_t *>(da->ptrw()), sizeof(float));
		return true;
	}
	if (src.get_type() == Variant::PACKED_INT32_ARRAY) {
		const PackedInt32Array *sa = VariantInternal::get_int32_array(sv);
		PackedInt32Array *da = VariantInternal::get_int32_array(dv);
		if (sa == nullptr || da == nullptr || sa->size() < needed || da->size() < needed) {
			return false;
		}
		if (sa->ptr() == da->ptr()) {
			return true;
		}
		copy_rows(reinterpret_cast<const uint8_t *>(sa->ptr()), reinterpret_cast<uint8_t *>(da->ptrw()), sizeof(int32_t));
		return true;
	}
	if (src.get_type() == Variant::PACKED_BYTE_ARRAY) {
		const PackedByteArray *sa = VariantInternal::get_byte_array(sv);
		PackedByteArray *da = VariantInternal::get_byte_array(dv);
		if (sa == nullptr || da == nullptr || sa->size() < needed || da->size() < needed) {
			return false;
		}
		if (sa->ptr() == da->ptr()) {
			return true;
		}
		copy_rows(sa->ptr(), da->ptrw(), sizeof(uint8_t));
		return true;
	}
	return false;
}

PackedByteArray TTWaterBodiesNative::downsample_flow_rg8(
		const PackedByteArray &rg_flow,
		const Vector2i &src_size,
		const Vector2i &dst_size) const {
	PackedByteArray out;
	if (src_size.x <= 0 || src_size.y <= 0 || dst_size.x <= 0 || dst_size.y <= 0 ||
			dst_size.x > 4096 || dst_size.y > 4096) {
		return out;
	}
	const int64_t src_need = static_cast<int64_t>(src_size.x) * static_cast<int64_t>(src_size.y) * 2;
	if (rg_flow.size() < src_need) {
		return out;
	}
	if (src_size == dst_size) {
		return rg_flow;
	}
	const int64_t dst_count = static_cast<int64_t>(dst_size.x) * static_cast<int64_t>(dst_size.y);
	out.resize(dst_count * 2);
	const uint8_t *sp = rg_flow.ptr();
	uint8_t *dp = out.ptrw();

	const double scale_x = static_cast<double>(src_size.x) / static_cast<double>(dst_size.x);
	const double scale_z = static_cast<double>(src_size.y) / static_cast<double>(dst_size.y);
	std::vector<int32_t> x0_lut(static_cast<size_t>(dst_size.x));
	std::vector<int32_t> x1_lut(static_cast<size_t>(dst_size.x));
	for (int32_t i = 0; i < dst_size.x; ++i) {
		const int32_t x0 = std::clamp(static_cast<int32_t>(std::floor(i * scale_x)), 0, src_size.x - 1);
		x0_lut[static_cast<size_t>(i)] = x0;
		x1_lut[static_cast<size_t>(i)] = std::clamp(static_cast<int32_t>(std::ceil((i + 1) * scale_x)), x0 + 1, src_size.x);
	}
	for (int32_t j = 0; j < dst_size.y; ++j) {
		const int32_t z0 = std::clamp(static_cast<int32_t>(std::floor(j * scale_z)), 0, src_size.y - 1);
		const int32_t z1 = std::clamp(static_cast<int32_t>(std::ceil((j + 1) * scale_z)), z0 + 1, src_size.y);
		const int64_t drow = static_cast<int64_t>(j) * dst_size.x;
		for (int32_t i = 0; i < dst_size.x; ++i) {
			const int32_t x0 = x0_lut[static_cast<size_t>(i)];
			const int32_t x1 = x1_lut[static_cast<size_t>(i)];
			int64_t sum_r = 0;
			int64_t sum_g = 0;
			int64_t moving = 0;
			for (int32_t sz = z0; sz < z1; ++sz) {
				const uint8_t *rp = sp + (static_cast<int64_t>(sz) * src_size.x + x0) * 2;
				for (int32_t n = x1 - x0; n > 0; --n, rp += 2) {
					if (rp[0] != 128 || rp[1] != 128) {
						sum_r += static_cast<int64_t>(rp[0]);
						sum_g += static_cast<int64_t>(rp[1]);
						++moving;
					}
				}
			}
			const int64_t dk = (drow + i) * 2;
			if (moving > 0) {
				dp[dk] = static_cast<uint8_t>((sum_r + (moving >> 1)) / moving);
				dp[dk + 1] = static_cast<uint8_t>((sum_g + (moving >> 1)) / moving);
			} else {
				dp[dk] = 128;
				dp[dk + 1] = 128;
			}
		}
	}
	return out;
}

PackedFloat32Array TTWaterBodiesNative::downsample_shore_sdf(
		const PackedFloat32Array &shore,
		const Vector2i &src_size,
		const Vector2i &dst_size) const {
	PackedFloat32Array out;
	if (src_size.x <= 0 || src_size.y <= 0 || dst_size.x <= 0 || dst_size.y <= 0 ||
			dst_size.x > 4096 || dst_size.y > 4096) {
		return out;
	}
	const int64_t src_need = static_cast<int64_t>(src_size.x) * static_cast<int64_t>(src_size.y);
	if (shore.size() < src_need) {
		return out;
	}
	if (src_size == dst_size) {
		return shore;
	}
	const int64_t dst_count = static_cast<int64_t>(dst_size.x) * static_cast<int64_t>(dst_size.y);
	out.resize(dst_count);
	const float *sp = shore.ptr();
	float *dp = out.ptrw();

	const double scale_x = static_cast<double>(src_size.x) / static_cast<double>(dst_size.x);
	const double scale_z = static_cast<double>(src_size.y) / static_cast<double>(dst_size.y);
	std::vector<int32_t> x0_lut(static_cast<size_t>(dst_size.x));
	std::vector<int32_t> x1_lut(static_cast<size_t>(dst_size.x));
	for (int32_t i = 0; i < dst_size.x; ++i) {
		const int32_t x0 = std::clamp(static_cast<int32_t>(std::floor(i * scale_x)), 0, src_size.x - 1);
		x0_lut[static_cast<size_t>(i)] = x0;
		x1_lut[static_cast<size_t>(i)] = std::clamp(static_cast<int32_t>(std::ceil((i + 1) * scale_x)), x0 + 1, src_size.x);
	}
	for (int32_t j = 0; j < dst_size.y; ++j) {
		const int32_t z0 = std::clamp(static_cast<int32_t>(std::floor(j * scale_z)), 0, src_size.y - 1);
		const int32_t z1 = std::clamp(static_cast<int32_t>(std::ceil((j + 1) * scale_z)), z0 + 1, src_size.y);
		const int64_t drow = static_cast<int64_t>(j) * dst_size.x;
		for (int32_t i = 0; i < dst_size.x; ++i) {
			const int32_t x0 = x0_lut[static_cast<size_t>(i)];
			const int32_t x1 = x1_lut[static_cast<size_t>(i)];
			float best = -std::numeric_limits<float>::infinity();
			for (int32_t sz = z0; sz < z1; ++sz) {
				const float *rp = sp + static_cast<int64_t>(sz) * src_size.x + x0;
				for (int32_t n = x1 - x0; n > 0; --n, ++rp) {
					if (*rp > best) {
						best = *rp;
					}
				}
			}
			dp[drow + i] = best;
		}
	}
	return out;
}

namespace {

constexpr float kShoreDry = -INFINITY;
constexpr double kShoreFarSq = 1e20;

void shore_envelope(
		const std::vector<double> &f,
		int n,
		double scale,
		std::vector<double> &out,
		std::vector<int32_t> &arg,
		std::vector<int32_t> &v,
		std::vector<double> &z) {
	int k = -1;
	for (int q = 0; q < n; ++q) {
		if (f[static_cast<size_t>(q)] >= kShoreFarSq * 0.5) {
			continue;
		}
		const double fq = f[static_cast<size_t>(q)] / scale + static_cast<double>(q * q);
		if (k < 0) {
			k = 0;
			v[0] = q;
			z[0] = -INFINITY;
			z[1] = INFINITY;
			continue;
		}
		double s = (fq - (f[static_cast<size_t>(v[static_cast<size_t>(k)])] / scale + static_cast<double>(v[static_cast<size_t>(k)] * v[static_cast<size_t>(k)]))) /
				(2.0 * static_cast<double>(q - v[static_cast<size_t>(k)]));
		while (s <= z[static_cast<size_t>(k)]) {
			--k;
			s = (fq - (f[static_cast<size_t>(v[static_cast<size_t>(k)])] / scale + static_cast<double>(v[static_cast<size_t>(k)] * v[static_cast<size_t>(k)]))) /
					(2.0 * static_cast<double>(q - v[static_cast<size_t>(k)]));
		}
		++k;
		v[static_cast<size_t>(k)] = q;
		z[static_cast<size_t>(k)] = s;
		z[static_cast<size_t>(k + 1)] = INFINITY;
	}
	if (k < 0) {
		for (int q = 0; q < n; ++q) {
			out[static_cast<size_t>(q)] = kShoreFarSq;
			arg[static_cast<size_t>(q)] = -1;
		}
		return;
	}
	int j = 0;
	for (int q = 0; q < n; ++q) {
		while (z[static_cast<size_t>(j + 1)] < static_cast<double>(q)) {
			++j;
		}
		const int d = q - v[static_cast<size_t>(j)];
		out[static_cast<size_t>(q)] = static_cast<double>(d * d) * scale + f[static_cast<size_t>(v[static_cast<size_t>(j)])];
		arg[static_cast<size_t>(q)] = v[static_cast<size_t>(j)];
	}
}

std::vector<int32_t> shore_nearest_feature(
		const std::vector<uint8_t> &feature, int width, int height, double sx, double sz) {
	const int64_t count = static_cast<int64_t>(width) * height;
	std::vector<int32_t> nearest(static_cast<size_t>(count), -1);
	const int longest = width > height ? width : height;
	std::vector<double> row_distance(static_cast<size_t>(count));
	std::vector<int32_t> row_column(static_cast<size_t>(count));
	std::vector<double> f(static_cast<size_t>(longest));
	std::vector<double> out(static_cast<size_t>(longest));
	std::vector<double> zz(static_cast<size_t>(longest + 1));
	std::vector<int32_t> arg(static_cast<size_t>(longest));
	std::vector<int32_t> vv(static_cast<size_t>(longest));
	for (int z = 0; z < height; ++z) {
		const int64_t row = static_cast<int64_t>(z) * width;
		for (int x = 0; x < width; ++x) {
			f[static_cast<size_t>(x)] = feature[static_cast<size_t>(row + x)] != 0 ? 0.0 : kShoreFarSq;
		}
		shore_envelope(f, width, sx, out, arg, vv, zz);
		for (int x = 0; x < width; ++x) {
			row_distance[static_cast<size_t>(row + x)] = out[static_cast<size_t>(x)];
			row_column[static_cast<size_t>(row + x)] = arg[static_cast<size_t>(x)];
		}
	}
	for (int x = 0; x < width; ++x) {
		for (int z = 0; z < height; ++z) {
			f[static_cast<size_t>(z)] = row_distance[static_cast<size_t>(static_cast<int64_t>(z) * width + x)];
		}
		shore_envelope(f, height, sz, out, arg, vv, zz);
		for (int z = 0; z < height; ++z) {
			const int64_t i = static_cast<int64_t>(z) * width + x;
			const double d = out[static_cast<size_t>(z)];
			if (d >= kShoreFarSq * 0.5) {
				continue;
			}
			const int from_row = arg[static_cast<size_t>(z)];
			nearest[static_cast<size_t>(i)] = static_cast<int32_t>(
					static_cast<int64_t>(from_row) * width +
					row_column[static_cast<size_t>(static_cast<int64_t>(from_row) * width + x)]);
		}
	}
	return nearest;
}

void shore_contour_segment(float *seg, uint8_t *ok, int64_t slot, const Vector2 p[3], const float v[3]) {
	Vector2 pts[3];
	int count = 0;
	for (int k = 0; k < 3; ++k) {
		const int j = (k + 1) % 3;
		const double va = static_cast<double>(v[k]);
		const double vb = static_cast<double>(v[j]);
		if ((va > 0.0) != (vb > 0.0)) {
			pts[count < 3 ? count : 2] = p[k].lerp(p[j], static_cast<float>(va / (va - vb)));
			++count;
		}
	}
	if (count != 2) {
		return;
	}
	ok[slot] = 1;
	seg[slot * 4] = pts[0].x;
	seg[slot * 4 + 1] = pts[0].y;
	seg[slot * 4 + 2] = pts[1].x;
	seg[slot * 4 + 3] = pts[1].y;
}

double shore_contour_distance(
		const Vector2 &q, const std::vector<float> &seg, const std::vector<uint8_t> &ok, int edge, int ww) {
	const int start = edge >> 1;
	const int other = (edge & 1) == 0 ? start - ww : start - 1;
	double best = INFINITY;
	const int cells[2] = { start, other };
	for (int c : cells) {
		if (c < 0) {
			continue;
		}
		for (int t = 0; t < 2; ++t) {
			const int64_t slot = static_cast<int64_t>(c) * 2 + t;
			if (ok[static_cast<size_t>(slot)] == 0) {
				continue;
			}
			const Vector2 a(seg[static_cast<size_t>(slot * 4)], seg[static_cast<size_t>(slot * 4 + 1)]);
			const Vector2 b(seg[static_cast<size_t>(slot * 4 + 2)], seg[static_cast<size_t>(slot * 4 + 3)]);
			const Vector2 ab = b - a;
			const double l2 = static_cast<double>(ab.length_squared());
			double d = static_cast<double>(q.distance_to(a));
			if (l2 > 1e-12) {
				double u = static_cast<double>((q - a).dot(ab)) / l2;
				u = u < 0.0 ? 0.0 : (u > 1.0 ? 1.0 : u);
				d = static_cast<double>(q.distance_to(a + ab * static_cast<float>(u)));
			}
			if (d < best) {
				best = d;
			}
		}
	}
	return best;
}

} // namespace

bool TTWaterBodiesNative::water_shore_inplace(const Dictionary &args, const Variant &shore_target) const {
	if (shore_target.get_type() != Variant::PACKED_FLOAT32_ARRAY) {
		return false;
	}
	const Vector2i size = args.get(String("size"), Vector2i(0, 0));
	const Rect2i outer = args.get(String("outer"), Rect2i());
	if (size.x <= 0 || size.y <= 0 || !outer.has_area()) {
		return false;
	}
	const int width = size.x;
	const int height = size.y;
	const int64_t total = static_cast<int64_t>(width) * height;
	const PackedFloat32Array w_a = args.get(String("w"), PackedFloat32Array());
	const PackedFloat32Array depth_a = args.get(String("depth"), PackedFloat32Array());
	const PackedFloat32Array ew_a = args.get(String("ew"), PackedFloat32Array());
	const PackedFloat32Array ground_a = args.get(String("ground"), PackedFloat32Array());
	Variant *sv = const_cast<Variant *>(&shore_target);
	PackedFloat32Array *shore_arr = VariantInternal::get_float32_array(sv);
	if (shore_arr == nullptr || shore_arr->size() < total || w_a.size() < total ||
			depth_a.size() < total || ew_a.size() < total || ground_a.size() < total) {
		return false;
	}
	const Vector2 origin = args.get(String("origin"), Vector2(0.0f, 0.0f));
	const Vector2 step = args.get(String("step"), Vector2(0.25f, 0.25f));
	if (!std::isfinite(origin.x) || !std::isfinite(origin.y) ||
			!std::isfinite(step.x) || !std::isfinite(step.y) ||
			step.x <= 0.0f || step.y <= 0.0f) {
		return false;
	}
	const int margin = std::max(0, static_cast<int>(static_cast<int64_t>(args.get(String("margin"), 18))));
	const double shore_far = static_cast<double>(args.get(String("shore_far"), 4.0));
	const double exact_m = static_cast<double>(args.get(String("exact_m"), 0.75));
	if (!std::isfinite(shore_far) || !std::isfinite(exact_m)) {
		return false;
	}

	const float *w = w_a.ptr();
	const float *depth = depth_a.ptr();
	const float *ew = ew_a.ptr();
	const float *ground = ground_a.ptr();
	float *shore = shore_arr->ptrw();

	const Rect2i grid(0, 0, width, height);
	const Rect2i clipped_outer = outer.intersection(grid);
	const Rect2i win = clipped_outer.grow(margin).intersection(grid);
	if (!win.has_area()) {
		return true;
	}
	const int ww = win.size.x;
	const int wh = win.size.y;
	const int64_t count = static_cast<int64_t>(ww) * wh;
	std::vector<Vector2> seeds(static_cast<size_t>(count));
	std::vector<uint8_t> has(static_cast<size_t>(count), 0);
	std::vector<float> best(static_cast<size_t>(count), INFINITY);
	std::vector<int32_t> sedge(static_cast<size_t>(count), 0);
	std::vector<float> ed(static_cast<size_t>(count));

	for (int z = win.position.y; z < win.position.y + wh; ++z) {
		const int64_t lrow = static_cast<int64_t>(z - win.position.y) * ww - win.position.x;
		for (int x = win.position.x; x < win.position.x + ww; ++x) {
			const int64_t i = static_cast<int64_t>(z) * width + x;
			ed[static_cast<size_t>(lrow + x)] =
					(w[i] == kShoreDry) ? depth[i] : static_cast<float>(static_cast<double>(ew[i]) - static_cast<double>(ground[i]));
		}
	}
	for (int z = win.position.y; z < win.position.y + wh; ++z) {
		for (int x = win.position.x; x < win.position.x + ww; ++x) {
			const int64_t li = static_cast<int64_t>(z - win.position.y) * ww + x - win.position.x;
			const double da = static_cast<double>(ed[static_cast<size_t>(li)]);
			if (da == -INFINITY) {
				continue;
			}
			for (int k = 0; k < 2; ++k) {
				const int dx = 1 - k;
				const int dz = k;
				const int xx = x + dx;
				const int zz = z + dz;
				if (xx >= win.position.x + ww || zz >= win.position.y + wh) {
					continue;
				}
				const int64_t lj = li + dx + static_cast<int64_t>(dz) * ww;
				const double db = static_cast<double>(ed[static_cast<size_t>(lj)]);
				if (db == -INFINITY || (da > 0.0) == (db > 0.0)) {
					continue;
				}
				const double t = da / (da - db);
				const Vector2 p = origin +
						Vector2(static_cast<float>(static_cast<double>(x) + static_cast<double>(dx) * t),
								static_cast<float>(static_cast<double>(z) + static_cast<double>(dz) * t)) *
								step;
				double dd = static_cast<double>((origin + Vector2(static_cast<float>(x), static_cast<float>(z)) * step).distance_to(p));
				if (dd < static_cast<double>(best[static_cast<size_t>(li)])) {
					best[static_cast<size_t>(li)] = static_cast<float>(dd);
					seeds[static_cast<size_t>(li)] = p;
					sedge[static_cast<size_t>(li)] = static_cast<int32_t>(li * 2 + k);
					has[static_cast<size_t>(li)] = 1;
				}
				dd = static_cast<double>((origin + Vector2(static_cast<float>(xx), static_cast<float>(zz)) * step).distance_to(p));
				if (dd < static_cast<double>(best[static_cast<size_t>(lj)])) {
					best[static_cast<size_t>(lj)] = static_cast<float>(dd);
					seeds[static_cast<size_t>(lj)] = p;
					sedge[static_cast<size_t>(lj)] = static_cast<int32_t>(li * 2 + k);
					has[static_cast<size_t>(lj)] = 1;
				}
			}
		}
	}

	const std::vector<int32_t> near_ = shore_nearest_feature(
			has, ww, wh, static_cast<double>(step.x) * static_cast<double>(step.x),
			static_cast<double>(step.y) * static_cast<double>(step.y));
	std::vector<float> seg(static_cast<size_t>(count) * 8u, 0.0f);
	std::vector<uint8_t> ok(static_cast<size_t>(count) * 2u, 0);
	for (int z = 0; z < wh - 1; ++z) {
		for (int x = 0; x < ww - 1; ++x) {
			const int64_t c = static_cast<int64_t>(z) * ww + x;
			if (has[static_cast<size_t>(c)] == 0 && has[static_cast<size_t>(c + 1)] == 0 &&
					has[static_cast<size_t>(c + ww)] == 0 && has[static_cast<size_t>(c + ww + 1)] == 0) {
				continue;
			}
			const float v00 = ed[static_cast<size_t>(c)];
			const float v10 = ed[static_cast<size_t>(c + 1)];
			const float v01 = ed[static_cast<size_t>(c + ww)];
			const float v11 = ed[static_cast<size_t>(c + ww + 1)];
			const Vector2 p00 = origin + Vector2(static_cast<float>(win.position.x + x), static_cast<float>(win.position.y + z)) * step;
			const Vector2 p10 = p00 + Vector2(step.x, 0.0f);
			const Vector2 p01 = p00 + Vector2(0.0f, step.y);
			const Vector2 p11 = p00 + step;
			if (v00 != -INFINITY && v10 != -INFINITY && v01 != -INFINITY) {
				const Vector2 p[3] = { p00, p10, p01 };
				const float v[3] = { v00, v10, v01 };
				shore_contour_segment(seg.data(), ok.data(), c * 2, p, v);
			}
			if (v10 != -INFINITY && v11 != -INFINITY && v01 != -INFINITY) {
				const Vector2 p[3] = { p10, p11, p01 };
				const float v[3] = { v10, v11, v01 };
				shore_contour_segment(seg.data(), ok.data(), c * 2 + 1, p, v);
			}
		}
	}

	for (int z = clipped_outer.position.y; z < clipped_outer.position.y + clipped_outer.size.y; ++z) {
		for (int x = clipped_outer.position.x; x < clipped_outer.position.x + clipped_outer.size.x; ++x) {
			const int64_t i = static_cast<int64_t>(z) * width + x;
			const int64_t li = static_cast<int64_t>(z - win.position.y) * ww + x - win.position.x;
			const Vector2 q = origin + Vector2(static_cast<float>(x), static_cast<float>(z)) * step;
			double dd = shore_far;
			if (has[static_cast<size_t>(li)] != 0) {
				const double d0 = static_cast<double>(q.distance_to(seeds[static_cast<size_t>(li)]));
				if (d0 < dd) {
					dd = d0;
				}
			}
			const int32_t nn = near_[static_cast<size_t>(li)];
			if (nn >= 0 && nn != li) {
				const double d1 = static_cast<double>(q.distance_to(seeds[static_cast<size_t>(nn)]));
				if (d1 < dd) {
					dd = d1;
				}
			}
			if (dd < exact_m + 0.12) {
				if (has[static_cast<size_t>(li)] != 0) {
					const double d2 = shore_contour_distance(q, seg, ok, sedge[static_cast<size_t>(li)], ww);
					if (d2 < dd) {
						dd = d2;
					}
				}
				if (nn >= 0 && nn != li) {
					const double d3 = shore_contour_distance(q, seg, ok, sedge[static_cast<size_t>(nn)], ww);
					if (d3 < dd) {
						dd = d3;
					}
				}
			}
			shore[i] = static_cast<float>(ed[static_cast<size_t>(li)] > 0.0f ? dd : -dd);
		}
	}
	return true;
}

} // namespace godot
