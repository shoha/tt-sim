#pragma once

// Thin GDExtension wrapper around pure C++17 tttrees:: core (tree_tables_core.h/.cpp).
// Discovered by GDScript via ClassDB (painter/trees/tree_tables_native.gd) so scripts still
// parse where the native library is absent and the start-up script graph never grows.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/string.hpp>

namespace godot {

class TTTreeTablesNative : public RefCounted {
	GDCLASS(TTTreeTablesNative, RefCounted)

protected:
	static void _bind_methods();

public:
	String version() const;
	Dictionary build_tables(const Dictionary &args) const;
	Dictionary build_tables_from_trees(
			const Dictionary &trees,
			int32_t lines,
			int32_t map_w,
			float near_m,
			const Dictionary &species_map,
			const PackedByteArray &species_has_variants,
			const PackedInt32Array &role_table,
			int32_t variant_count) const;
};

} // namespace godot
