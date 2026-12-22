#include "water_bodies_native.h"
#include "water_bodies_core.h"

#include <cstring>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/rect2.hpp>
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
}

String TTWaterBodiesNative::version() const {
	return String("ttwater 1 cut bodies rgba16f_tiles");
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

} // namespace godot
