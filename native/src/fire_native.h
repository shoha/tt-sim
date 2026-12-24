// TTFireNative: thin GDExtension bridge over pure C++17 native/core/fire_core.{h,cpp}.
// Stateless and thread-safe; GDScript discovers it via ClassDB and strictly checks version().
#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/rect2i.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector2i.hpp>

namespace godot {

class TTFireNative : public RefCounted {
	GDCLASS(TTFireNative, RefCounted)

protected:
	static void _bind_methods();

public:
	String version() const;
	PackedStringArray capabilities() const;

	bool block_has_fire(
			const PackedByteArray &fire_mask,
			int64_t samples_x,
			int64_t samples_z,
			int64_t bx,
			int64_t bz,
			int64_t block_size,
			int64_t pad_samples,
			int64_t ember_min) const;

	PackedInt32Array find_active_blocks(
			const PackedByteArray &fire_mask,
			int64_t samples_x,
			int64_t samples_z,
			const Rect2i &sample_rect,
			int64_t block_size,
			int64_t pad_samples,
			int64_t ember_min) const;

	PackedFloat32Array plan_block(
			const PackedByteArray &fire_mask,
			const PackedFloat32Array &heights,
			const PackedByteArray &water_dressing,
			int64_t samples_x,
			int64_t samples_z,
			const Vector2 &extent_m,
			const Vector2 &step_m,
			int64_t map_seed,
			int64_t bx,
			int64_t bz) const;

	Dictionary splat_heat_batch(
			const PackedFloat32Array &heat_in,
			const PackedFloat32Array &pools_in,
			const Vector2i &grid_size,
			const Vector2 &half_m,
			const PackedFloat32Array &flames,
			const Rect2i &clip) const;

	PackedByteArray pack_heat_bytes_rect(
			const PackedFloat32Array &heat,
			const PackedFloat32Array &pools,
			const Vector2i &grid_size,
			const Rect2i &dirty,
			double heat_full_m,
			const PackedByteArray &prev_bytes) const;

	PackedByteArray pack_fire_state_rect(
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
			const PackedByteArray &prev_bytes) const;

	Dictionary compute_clusters(const PackedFloat32Array &flames, double cell_m) const;

	Dictionary step_spread(
			const PackedByteArray &fire_in,
			const PackedByteArray &char_in,
			const PackedByteArray &fuel_in,
			const PackedByteArray &wet_mask,
			const Vector2i &grid_size,
			int64_t map_seed,
			int64_t tick_index,
			double dt,
			const Vector2 &wind,
			double rain_intensity) const;
};

} // namespace godot
