#pragma once

// Thin GDExtension wrapper around pure C++ ttvis:: core (visibility_core.h/.cpp).
// GDScript discovers this class via ClassDB (utils/visibility/visibility_native.gd) so scripts
// still parse cleanly where the native library is absent and the boot script graph never grows.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/rect2i.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector2i.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace godot {

class TTVisibilityNative : public RefCounted {
	GDCLASS(TTVisibilityNative, RefCounted)

protected:
	static void _bind_methods();

public:
	String version() const;
	PackedVector2Array visibility_polygon_2d(
			const Vector2 &origin, float max_radius, const PackedVector2Array &segments) const;
	bool test_los_2d(const Vector2 &origin, const Vector2 &target,
			const PackedVector2Array &segments) const;
	bool point_in_polygon_2d(const Vector2 &point, const PackedVector2Array &polygon,
			bool include_boundary = true) const;
	Dictionary test_los_3d(const Vector3 &eye, const Vector3 &target,
			const PackedFloat32Array &wall_quads, const Array &slabs) const;
	Array project_opening_visibility_2d(const Vector3 &eye, float slab_y, float target_y,
			float max_radius, const PackedVector2Array &upper_vis_poly, const Array &openings,
			const PackedVector2Array &lower_segments) const;
	PackedByteArray raster_light_pools_rect(const Vector2i &grid_size, const Vector2 &origin,
			float texel_m, const Rect2i &dirty_rect, const Array &lights,
			const PackedVector2Array &segments, const PackedByteArray &interior_mask,
			const PackedByteArray &rgba_in, float wall_soft_m = 0.2f,
			float near_m = 0.2f, const Array &outlines = Array()) const;
	PackedByteArray raster_polygons_bitset(const Vector2i &grid_size, const Vector2 &origin,
			const Vector2 &extent, const Array &polygons,
			const PackedByteArray &bitset_in) const;
};

} // namespace godot
