#pragma once

// Thin GDExtension wrapper around pure C++17 ttwater:: core (water_bodies_core.h/.cpp).
// Discovered by GDScript via ClassDB (utils/terraform/water_bodies_native.gd) so scripts still
// parse where the native library is absent and the start-up script graph never grows.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector2i.hpp>

namespace godot {

class TTWaterBodiesNative : public RefCounted {
	GDCLASS(TTWaterBodiesNative, RefCounted)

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
};

} // namespace godot
