// TTMannerNative: thin GDExtension bridge over pure C++ manner_fit_core (ProcgenMannerFit.fit,
// stand_off, batched fit_all, and PlantGeometry.flushed manner pass). Stateless and thread-safe.
#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/variant.hpp>

namespace godot {

class TTMannerNative : public RefCounted {
	GDCLASS(TTMannerNative, RefCounted)

protected:
	static void _bind_methods();

public:
	String version() const;

	/// Single-piece OBB frame fit matching ProcgenMannerFit.fit(surface, ranges).
	/// `ranges_flat` holds [from0, to0, from1, to1, ...].
	Dictionary fit_one(
			const PackedVector3Array &vertices,
			const PackedVector3Array &normals,
			const PackedInt32Array &ranges_flat) const;

	/// Batched ProcgenManner.fit_all(pieces, lay): fits OBB frame, mean color, outline/hinge
	/// edges, and wall stand-off for every trim piece in one C++ call, preserving exact key order.
	Array fit_batch(
			const Array &surfaces_verts,
			const Array &surfaces_norms,
			const Array &surfaces_cols,
			const PackedStringArray &surfaces_kinds,
			const PackedStringArray &piece_ids,
			const PackedInt32Array &piece_surface_idx,
			const PackedInt32Array &piece_range_offsets,
			const PackedInt32Array &ranges_flat,
			const PackedInt32Array &piece_has_hinge,
			const PackedVector3Array &piece_hinge_at,
			const PackedVector3Array &face_origins,
			const PackedVector3Array &face_alongs,
			const PackedVector3Array &face_outs,
			const PackedFloat64Array &face_lengths,
			bool has_layout,
			double half_thickness,
			double floor_level,
			double eave_level) const;

	/// Flushes floats and Vector3 components smaller than 1e-9 to exact 0.0 across nested Arrays
	/// and Dictionaries (matching PlantGeometry.flushed_value on geometry.manner).
	Array flush_array(const Array &items) const;

	/// Flushes Vector3 components smaller than 1e-9 to exact 0.0 in a PackedVector3Array.
	PackedVector3Array flush_vectors(const PackedVector3Array &points) const;

	/// Full PainterMannerMesh.build() pipeline in pure C++17 (manner_mesh_core): draw, LOD1,
	/// shadow vertices, packed piece_tex floats, and triangle counts.
	Dictionary build_mesh(
			const Array &arrays,
			const PackedInt32Array &tags,
			const PackedStringArray &table,
			const Dictionary &records,
			const Dictionary &opts) const;

	/// PainterMannerMesh.collider() in pure C++17: roof triangle cut + wander displacement.
	PackedVector3Array build_collider(
			const PackedVector3Array &faces,
			const Dictionary &opts) const;
};

} // namespace godot
