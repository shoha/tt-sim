// TTMapCodecNative: thin GDExtension bridge over pure C++17 map_codec_core (MapRowsCodec).
// Stateless and thread-safe; GDScript discovers it via ClassDB and strictly checks version().
#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/variant.hpp>

namespace godot {

class TTMapCodecNative : public RefCounted {
	GDCLASS(TTMapCodecNative, RefCounted)

protected:
	static void _bind_methods();

public:
	String version() const;

	PackedByteArray encode_asset_rows(const PackedFloat32Array &flat) const;

	/// Decodes the first `take` of `n` rows from `bytes[at .. at + body_size)`.
	/// Returns PackedFloat32Array on success, or null Variant if columns are malformed.
	Variant decode_asset_rows(
			const PackedByteArray &bytes,
			int64_t at,
			int64_t body_size,
			int64_t n,
			int64_t take,
			int64_t max_code) const;

	PackedByteArray encode_asset_offsets(const PackedFloat32Array &offsets, double step) const;

	/// Decodes `n` (dx, dz) offset pairs from `bytes[at .. at + body_size)`.
	/// Returns empty PackedFloat32Array on malformed columns or out-of-range values.
	PackedFloat32Array decode_asset_offsets(
			const PackedByteArray &bytes,
			int64_t at,
			int64_t body_size,
			int64_t n,
			double step,
			double max_abs) const;

	PackedFloat32Array snap_rows(const PackedFloat32Array &flat, double step) const;

	Dictionary canonicalize_surfaces(
			const PackedByteArray &planes, int64_t count, int64_t used) const;

	int64_t first_bad_height(const PackedFloat32Array &heights, double max_abs) const;

	Dictionary deinterleave_biomes(
			const PackedByteArray &rg, int64_t count, int64_t max_slot) const;

	PackedByteArray interleave_biomes(
			const PackedByteArray &slots, const PackedByteArray &density) const;

	int64_t first_bad_row(const PackedFloat32Array &flat, double max_component) const;
};

} // namespace godot
