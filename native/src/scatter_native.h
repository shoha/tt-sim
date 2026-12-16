// TTScatterNative: the GDExtension face of the native scatter generator. One call per job
// (generate): the job's inputs come packed once (utils/scatter/scatter_native.gd) and the rows go back
// in the form ScatterGenerator.generate_species_cells returns them. Stateless: every call builds
// its own context, so any number of WorkerThreadPool tasks may call one instance at once.
#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/rect2i.hpp>
#include <godot_cpp/variant/variant.hpp>
#include <godot_cpp/variant/vector2.hpp>

namespace godot {

class TTScatterNative : public RefCounted {
	GDCLASS(TTScatterNative, RefCounted)

protected:
	static void _bind_methods();

public:
	/// A build stamp, to tell which library a run loaded.
	String version() const;
	/// 2 * value + 1: the toolchain smoke test's call.
	int64_t ping(int64_t value) const;
	/// One job (ScatterNative.pack's Dictionary): {"rows": asset id -> PackedFloat32Array,
	/// "anchors": Vector2 -> Vector2, "usec": int}, or {"error": reason} when it cannot run here.
	Dictionary generate(const Dictionary &job) const;
	/// The pattern noise's get_noise_2d at each (x, z) pair of `xz`, set up as
	/// ScatterGenerator._noise sets up its FastNoiseLite: the parity check's call.
	PackedFloat32Array noise_2d(int64_t seed, double frequency, int64_t octaves, const PackedFloat64Array &xz) const;
	/// The window's grids the library computes from a job's "source" (ScatterNative.pack), as
	/// whole-grid arrays keyed as ScatterNative.grids_for keys them, or {"error"}: the grid
	/// parity check's call.
	Dictionary grids(const Dictionary &source) const;
	/// TerrainRules.sample_fields (terrain_fields.h): {"rect": the rect clipped to the grid,
	/// "curvature", "steep": PackedFloat32Array row-major over it}, both empty when the clipped
	/// rect has no area or `heights` is short. `radius`, `start_cos`, `end_cos` are
	/// TerrainRules.radius_samples, cliff_start_cos and cliff_end_cos.
	Dictionary rule_fields(const PackedFloat32Array &heights, int64_t columns, int64_t rows, const Vector2 &step,
			const Rect2i &rect, int64_t radius, double start_cos, double end_cos) const;
	/// A settled chunk node's data from its saved rows (scatter_chunk.cpp; ScatterRows.chunk):
	/// {"keys": PackedInt64Array of every row, "order": PackedInt32Array of `indices` (null: every
	/// row) in instance order under `seed`, "buffer": the MultiMesh buffer in that order,
	/// "custom": whether it carries custom data (`anchors`, ScatterMass's table)}, or {"error"}.
	Dictionary chunk(const PackedFloat32Array &rows, const Variant &indices, int64_t seed, const Dictionary &anchors) const;
	/// WaterField's hot passes and RiverProfile.field's raster (water_field.h): each takes the arrays
	/// and constants by name in one Dictionary and returns the arrays it changed.
	Dictionary water_spill(const Dictionary &args) const;
	Dictionary water_derive(const Dictionary &args) const;
	Dictionary water_shore(const Dictionary &args) const;
	Dictionary water_raster(const Dictionary &args) const;
	Dictionary water_foot_seams(const Dictionary &args) const;
	Dictionary water_mesh(const Dictionary &args) const;
	Array water_mesh_tiles(const Dictionary &args) const;
	Dictionary water_textures(const Dictionary &args) const;
};

} // namespace godot
