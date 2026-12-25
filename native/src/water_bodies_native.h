#pragma once

// Thin GDExtension wrapper around pure C++17 ttwater:: core (water_bodies_core.h/.cpp).
// Discovered by GDScript via ClassDB (utils/terraform/water_bodies_native.gd) so scripts still
// parse where the native library is absent and the start-up script graph never grows.

#include <mutex>
#include <unordered_map>

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/rect2i.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/variant.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector2i.hpp>

#include "water_flow_core.h"

namespace godot {

class TTWaterBodiesNative : public RefCounted {
	GDCLASS(TTWaterBodiesNative, RefCounted)

private:
	mutable std::mutex debris_mutex;
	mutable int32_t next_debris_id = 1;
	mutable std::unordered_map<int32_t, ttwater::DebrisSim> debris_sims;

protected:
	static void _bind_methods();

public:
	String version() const;
	Dictionary cut_tile(
			const PackedFloat32Array &h,
			const PackedFloat32Array &wl,
			const Vector2i &grid,
			const Vector2 &origin,
			const Vector2 &step,
			const Vector2i &tile,
			int32_t tile_size = 32) const;
	Dictionary cut_tiles(
			const PackedFloat32Array &h,
			const PackedFloat32Array &wl,
			const Vector2i &grid,
			const Vector2 &origin,
			const Vector2 &step,
			const Array &tiles,
			int32_t tile_size = 32) const;
	Dictionary pack_water_tiles(const Dictionary &args) const;
	Dictionary pack_arrival_tiles(
			const PackedFloat32Array &arr_data,
			const Vector2i &grid,
			const Array &tiles,
			double base_t,
			float none_t = -1.0e9f,
			int32_t tile_size = 64,
			int32_t pad = 1) const;
	PackedByteArray bake_water_flow(const Dictionary &args) const;
	PackedByteArray wrap_water_flow_rgba8(const Dictionary &args) const;
	Dictionary debris_sync(int32_t handle, const Dictionary &args) const;
	PackedFloat32Array debris_retone(int32_t handle, const PackedColorArray &palette) const;
	PackedFloat32Array debris_step(int32_t handle, float dt) const;
	void debris_set_particle(int32_t handle, int32_t index, const Vector2 &pos, const Vector2 &vel) const;
	Vector2 debris_particle_xz(int32_t handle, int32_t index) const;
	void debris_destroy(int32_t handle) const;
	Dictionary solve_spring_basin(const Dictionary &args) const;
	Dictionary bake_occlusion(const Dictionary &args, const Variant &data_target) const;
	Dictionary merge_water_tile_arrays(const Array &member_arrays) const;
	bool blit_rect_f32(
			const Variant &dst,
			const Vector2i &dst_size,
			const PackedFloat32Array &src,
			const Vector2i &src_size,
			const Rect2i &dst_rect,
			const Vector2i &src_pos,
			int32_t stride = 1) const;
	PackedFloat32Array crop_rect_f32(
			const PackedFloat32Array &src,
			const Vector2i &src_size,
			const Rect2i &rect) const;
	PackedByteArray crop_rect_u8(
			const PackedByteArray &src,
			const Vector2i &src_size,
			const Rect2i &rect) const;
	bool copy_field_rect(
			const Variant &src,
			const Variant &dst,
			const Vector2i &grid,
			const Rect2i &rect,
			int32_t stride = 1) const;
	PackedByteArray downsample_flow_rg8(
			const PackedByteArray &rg_flow,
			const Vector2i &src_size,
			const Vector2i &dst_size) const;
	PackedFloat32Array downsample_shore_sdf(
			const PackedFloat32Array &shore,
			const Vector2i &src_size,
			const Vector2i &dst_size) const;
	bool water_shore_inplace(const Dictionary &args, const Variant &shore_target) const;
};

} // namespace godot
