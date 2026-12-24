#include "fire_native.h"

#include <cstring>
#include <vector>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include "fire_core.h"

using namespace godot;

void TTFireNative::_bind_methods() {
	ClassDB::bind_method(D_METHOD("version"), &TTFireNative::version);
	ClassDB::bind_method(D_METHOD("capabilities"), &TTFireNative::capabilities);
	ClassDB::bind_method(
			D_METHOD("block_has_fire", "fire_mask", "samples_x", "samples_z", "bx", "bz",
					"block_size", "pad_samples", "ember_min"),
			&TTFireNative::block_has_fire);
	ClassDB::bind_method(
			D_METHOD("find_active_blocks", "fire_mask", "samples_x", "samples_z", "sample_rect",
					"block_size", "pad_samples", "ember_min"),
			&TTFireNative::find_active_blocks);
	ClassDB::bind_method(
			D_METHOD("plan_block", "fire_mask", "heights", "water_dressing", "samples_x",
					"samples_z", "extent_m", "step_m", "map_seed", "bx", "bz"),
			&TTFireNative::plan_block);
	ClassDB::bind_method(
			D_METHOD("splat_heat_batch", "heat_in", "pools_in", "grid_size", "half_m", "flames",
					"clip"),
			&TTFireNative::splat_heat_batch);
	ClassDB::bind_method(
			D_METHOD("pack_heat_bytes_rect", "heat", "pools", "grid_size", "dirty", "heat_full_m",
					"prev_bytes"),
			&TTFireNative::pack_heat_bytes_rect);
	ClassDB::bind_method(
			D_METHOD("pack_fire_state_rect", "fire_mask", "char_mask", "mask_size", "heat", "pools",
					"heat_size", "state_size", "extent_m", "dirty", "heat_full_m", "prev_bytes"),
			&TTFireNative::pack_fire_state_rect);
	ClassDB::bind_method(
			D_METHOD("compute_clusters", "flames", "cell_m"), &TTFireNative::compute_clusters);
	ClassDB::bind_method(
			D_METHOD("step_spread", "fire_in", "char_in", "fuel_in", "wet_mask", "grid_size",
					"map_seed", "tick_index", "dt", "wind", "rain_intensity"),
			&TTFireNative::step_spread);
}

String TTFireNative::version() const {
	return String("ttfire 1 sparse dirty_state clusters spread");
}

PackedStringArray TTFireNative::capabilities() const {
	PackedStringArray caps;
	caps.append(String("sparse_plan"));
	caps.append(String("dirty_state"));
	caps.append(String("clusters"));
	caps.append(String("spread_sim"));
	return caps;
}

bool TTFireNative::block_has_fire(
		const PackedByteArray &fire_mask,
		int64_t samples_x,
		int64_t samples_z,
		int64_t bx,
		int64_t bz,
		int64_t block_size,
		int64_t pad_samples,
		int64_t ember_min) const {
	if (samples_x <= 0 || samples_z <= 0 ||
			fire_mask.size() != samples_x * samples_z || ember_min < 0 || ember_min > 255) {
		return false;
	}
	return ttfire::block_has_fire(
			fire_mask.ptr(),
			static_cast<int32_t>(samples_x),
			static_cast<int32_t>(samples_z),
			static_cast<int32_t>(bx),
			static_cast<int32_t>(bz),
			static_cast<int32_t>(block_size),
			static_cast<int32_t>(pad_samples),
			static_cast<uint8_t>(ember_min));
}

PackedInt32Array TTFireNative::find_active_blocks(
		const PackedByteArray &fire_mask,
		int64_t samples_x,
		int64_t samples_z,
		const Rect2i &sample_rect,
		int64_t block_size,
		int64_t pad_samples,
		int64_t ember_min) const {
	PackedInt32Array out;
	if (samples_x <= 0 || samples_z <= 0 ||
			fire_mask.size() != samples_x * samples_z || ember_min < 0 || ember_min > 255) {
		return out;
	}
	std::vector<ttfire::BlockCoord> blocks;
	ttfire::RectI rect = {
		sample_rect.position.x, sample_rect.position.y, sample_rect.size.x, sample_rect.size.y
	};
	ttfire::find_active_blocks(
			fire_mask.ptr(),
			static_cast<int32_t>(samples_x),
			static_cast<int32_t>(samples_z),
			rect,
			static_cast<int32_t>(block_size),
			static_cast<int32_t>(pad_samples),
			static_cast<uint8_t>(ember_min),
			blocks);
	out.resize(static_cast<int64_t>(blocks.size() * 2));
	int32_t *dst = out.ptrw();
	for (size_t i = 0; i < blocks.size(); ++i) {
		dst[i * 2] = blocks[i].x;
		dst[i * 2 + 1] = blocks[i].y;
	}
	return out;
}

PackedFloat32Array TTFireNative::plan_block(
		const PackedByteArray &fire_mask,
		const PackedFloat32Array &heights,
		const PackedByteArray &water_dressing,
		int64_t samples_x,
		int64_t samples_z,
		const Vector2 &extent_m,
		const Vector2 &step_m,
		int64_t map_seed,
		int64_t bx,
		int64_t bz) const {
	PackedFloat32Array out;
	if (samples_x < 2 || samples_z < 2) {
		return out;
	}
	int64_t count = samples_x * samples_z;
	if (fire_mask.size() != count || heights.size() != count) {
		return out;
	}
	ttfire::DocView doc;
	doc.samples_x = static_cast<int32_t>(samples_x);
	doc.samples_z = static_cast<int32_t>(samples_z);
	doc.extent_x = static_cast<double>(extent_m.x);
	doc.extent_z = static_cast<double>(extent_m.y);
	doc.step_x = static_cast<double>(step_m.x);
	doc.step_z = static_cast<double>(step_m.y);
	doc.map_seed = map_seed;
	doc.fire_mask = fire_mask.ptr();
	doc.fire_mask_len = static_cast<size_t>(fire_mask.size());
	doc.heights = heights.ptr();
	doc.heights_len = static_cast<size_t>(heights.size());
	if (water_dressing.size() == count * 4) {
		doc.water_dressing = water_dressing.ptr();
		doc.water_dressing_len = static_cast<size_t>(water_dressing.size());
	}
	std::vector<float> plan;
	ttfire::plan_block(doc, static_cast<int32_t>(bx), static_cast<int32_t>(bz), plan);
	if (plan.empty()) {
		return out;
	}
	out.resize(static_cast<int64_t>(plan.size()));
	std::memcpy(out.ptrw(), plan.data(), plan.size() * sizeof(float));
	return out;
}

Dictionary TTFireNative::splat_heat_batch(
		const PackedFloat32Array &heat_in,
		const PackedFloat32Array &pools_in,
		const Vector2i &grid_size,
		const Vector2 &half_m,
		const PackedFloat32Array &flames,
		const Rect2i &clip) const {
	Dictionary out;
	int64_t n = static_cast<int64_t>(grid_size.x) * static_cast<int64_t>(grid_size.y);
	if (grid_size.x <= 0 || grid_size.y <= 0 || heat_in.size() != n) {
		out["heat"] = heat_in;
		out["pools"] = pools_in;
		return out;
	}
	PackedFloat32Array heat = heat_in.duplicate();
	PackedFloat32Array pools = pools_in.size() == n ? pools_in.duplicate() : PackedFloat32Array();
	ttfire::RectI c = { clip.position.x, clip.position.y, clip.size.x, clip.size.y };
	int32_t count = static_cast<int32_t>(flames.size() / ttfire::STRIDE);
	if (count > 0) {
		ttfire::splat_heat(
				heat.ptrw(),
				pools.size() == n ? pools.ptrw() : nullptr,
				grid_size.x,
				grid_size.y,
				static_cast<double>(half_m.x),
				static_cast<double>(half_m.y),
				flames.ptr(),
				count,
				c);
	}
	out["heat"] = heat;
	out["pools"] = pools;
	return out;
}

PackedByteArray TTFireNative::pack_heat_bytes_rect(
		const PackedFloat32Array &heat,
		const PackedFloat32Array &pools,
		const Vector2i &grid_size,
		const Rect2i &dirty,
		double heat_full_m,
		const PackedByteArray &prev_bytes) const {
	int64_t n = static_cast<int64_t>(grid_size.x) * static_cast<int64_t>(grid_size.y);
	PackedByteArray out;
	if (grid_size.x <= 0 || grid_size.y <= 0 || heat.size() != n) {
		return out;
	}
	if (prev_bytes.size() == n * 2) {
		out = prev_bytes.duplicate();
	} else {
		out.resize(n * 2);
		std::memset(out.ptrw(), 0, static_cast<size_t>(n * 2));
	}
	ttfire::RectI d = { dirty.position.x, dirty.position.y, dirty.size.x, dirty.size.y };
	ttfire::pack_heat_bytes_rect(
			heat.ptr(),
			pools.size() == n ? pools.ptr() : nullptr,
			grid_size.x,
			grid_size.y,
			d,
			heat_full_m,
			out.ptrw());
	return out;
}

PackedByteArray TTFireNative::pack_fire_state_rect(
		const PackedByteArray &fire_mask,
		const PackedByteArray &char_mask,
		const Vector2i &mask_size,
		const PackedFloat32Array &heat,
		const PackedFloat32Array &pools,
		const Vector2i &heat_size,
		const Vector2i &state_size,
		const Vector2 &extent_m,
		const Rect2i &dirty,
		double heat_full_m,
		const PackedByteArray &prev_bytes) const {
	PackedByteArray out;
	if (state_size.x <= 0 || state_size.y <= 0) {
		return out;
	}
	int64_t state_n = static_cast<int64_t>(state_size.x) * static_cast<int64_t>(state_size.y);
	if (prev_bytes.size() == state_n * 2) {
		out = prev_bytes.duplicate();
	} else {
		out.resize(state_n * 2);
		std::memset(out.ptrw(), 0, static_cast<size_t>(state_n * 2));
	}
	int64_t mask_n = static_cast<int64_t>(mask_size.x) * static_cast<int64_t>(mask_size.y);
	int64_t heat_n = static_cast<int64_t>(heat_size.x) * static_cast<int64_t>(heat_size.y);
	ttfire::RectI d = { dirty.position.x, dirty.position.y, dirty.size.x, dirty.size.y };
	ttfire::pack_fire_state_rect(
			fire_mask.size() == mask_n && mask_n > 0 ? fire_mask.ptr() : nullptr,
			char_mask.size() == mask_n && mask_n > 0 ? char_mask.ptr() : nullptr,
			mask_size.x,
			mask_size.y,
			heat.size() == heat_n && heat_n > 0 ? heat.ptr() : nullptr,
			pools.size() == heat_n && heat_n > 0 ? pools.ptr() : nullptr,
			heat_size.x,
			heat_size.y,
			state_size.x,
			state_size.y,
			static_cast<double>(extent_m.x),
			static_cast<double>(extent_m.y),
			d,
			heat_full_m,
			out.ptrw());
	return out;
}

Dictionary TTFireNative::compute_clusters(const PackedFloat32Array &flames, double cell_m) const {
	Dictionary out;
	Array burning;
	Dictionary spots;
	ttfire::ClusterResult res;
	int32_t count = static_cast<int32_t>(flames.size() / ttfire::STRIDE);
	if (count > 0 && cell_m > 1e-6) {
		ttfire::compute_clusters(flames.ptr(), count, cell_m, res);
	}
	for (const ttfire::ClusterRecord &r : res.burning) {
		Dictionary d;
		d["cell"] = Vector2i(r.cell_x, r.cell_z);
		d["size"] = r.size;
		d["blaze"] = r.blaze;
		d["at"] = Vector3(r.at_x, r.at_y, r.at_z);
		d["top"] = static_cast<double>(r.top);
		d["peak"] = Vector3(r.peak_x, r.peak_y, r.peak_z);
		d["peak_top"] = static_cast<double>(r.peak_top);
		burning.append(d);
	}
	for (const ttfire::ClusterSpots &s : res.spots) {
		PackedVector3Array pts;
		size_t n = s.xyz.size() / 3;
		pts.resize(static_cast<int64_t>(n));
		for (size_t i = 0; i < n; ++i) {
			pts.set(static_cast<int64_t>(i),
					Vector3(s.xyz[i * 3], s.xyz[i * 3 + 1], s.xyz[i * 3 + 2]));
		}
		spots[Vector2i(s.cell_x, s.cell_z)] = pts;
	}
	out["burning"] = burning;
	out["spots"] = spots;
	return out;
}

Dictionary TTFireNative::step_spread(
		const PackedByteArray &fire_in,
		const PackedByteArray &char_in,
		const PackedByteArray &fuel_in,
		const PackedByteArray &wet_mask,
		const Vector2i &grid_size,
		int64_t map_seed,
		int64_t tick_index,
		double dt,
		const Vector2 &wind,
		double rain_intensity) const {
	Dictionary out;
	int64_t n = static_cast<int64_t>(grid_size.x) * static_cast<int64_t>(grid_size.y);
	if (grid_size.x <= 0 || grid_size.y <= 0 ||
			fire_in.size() != n || char_in.size() != n || fuel_in.size() != n) {
		out["fire"] = fire_in;
		out["char_progress"] = char_in;
		out["fuel"] = fuel_in;
		out["changed_rect"] = Rect2i();
		out["active_cells"] = 0;
		return out;
	}
	PackedByteArray fire = fire_in.duplicate();
	PackedByteArray ch = char_in.duplicate();
	PackedByteArray fuel = fuel_in.duplicate();
	std::vector<uint8_t> scratch;
	ttfire::SpreadParams p;
	p.width = grid_size.x;
	p.height = grid_size.y;
	p.map_seed = map_seed;
	p.tick_index = tick_index;
	p.dt = static_cast<float>(dt);
	p.wind_x = wind.x;
	p.wind_z = wind.y;
	p.rain_intensity = static_cast<float>(rain_intensity);
	ttfire::SpreadResult res = ttfire::step_spread(
			p,
			fire.ptrw(),
			ch.ptrw(),
			fuel.ptrw(),
			wet_mask.size() == n ? wet_mask.ptr() : nullptr,
			scratch);
	out["fire"] = fire;
	out["char_progress"] = ch;
	out["fuel"] = fuel;
	out["changed_rect"] = Rect2i(
			res.changed_rect.x, res.changed_rect.y, res.changed_rect.w, res.changed_rect.h);
	out["active_cells"] = static_cast<int64_t>(res.active_cells);
	return out;
}
