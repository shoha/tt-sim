// Pure C++17 binary delta-column codec for MapRowsCodec (utils/map/map_rows_codec.gd):
// encodes and decodes `scatter.bin` / `props.bin` ("TTRW") and `mass_anchors.bin` ("TTAN")
// byte-for-byte identically to GDScript, plus in-place ROW_STEP snapping.
//
// Zero godot_cpp / gdextension_interface includes so it compiles cleanly into standalone
// libttcore.a (native/core/build_and_test.sh) with -ffp-contract=off (zero arm64 FMA).
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <utility>
#include <vector>

namespace ttmapcodec {

constexpr int32_t ROW_STRIDE = 10;
constexpr int32_t COLUMNS = 11;
constexpr int32_t OFFSET_COLUMNS = 2;
constexpr int32_t MAX_WIDTH = 4;
constexpr int32_t VERSION = 1;
constexpr int32_t HEADER_BYTES = 9;
constexpr int32_t COLUMN_HEADER_BYTES = 5;

constexpr int64_t ROW_UNIT = 1024;
constexpr double ROW_STEP = 1.0 / 1024.0;
constexpr int64_t UNIT_SQ = ROW_UNIT * ROW_UNIT;
constexpr int64_t MAX_ROW_COMPONENT_INT = 100000;
constexpr int64_t MAX_CODE = MAX_ROW_COMPONENT_INT * ROW_UNIT;
constexpr int64_t MIN_ROTATION_SQ = 2;
/// Hard per-call allocation bound (matches MapDocumentIO.MAX_TOTAL_ROWS = 4,000,000) so hostile
/// `n = INT32_MAX` inputs can never request multi-gigabyte OOM allocations.
constexpr int32_t MAX_SAFE_ROWS = 4000000;

/// Encodes `row_count` flat rows (`row_count * 10` floats) into one asset's 11-column body,
/// byte-identical to MapRowsCodec._encode_asset().
void encode_asset_rows(
		const float *flat,
		int32_t row_count,
		std::vector<uint8_t> &out_body);

/// Decodes the first `take` of `n` rows from one asset's 11-column `body` (`body_size` bytes),
/// validating column headers/bounds and dropping out-of-range or degenerate-rotation rows
/// identically to MapRowsCodec._decode_asset(). Returns false if the column layout is malformed.
bool decode_asset_rows(
		const uint8_t *body,
		size_t body_size,
		int32_t n,
		int32_t take,
		int64_t max_code,
		std::vector<float> &out_flat);

/// Encodes `count` flat (dx, dz) offset pairs (`count * 2` floats) snapped to `step` into one
/// asset's 2-column body, byte-identical to MapRowsCodec.encode_offsets().
void encode_asset_offsets(
		const float *offsets,
		int32_t count,
		double step,
		std::vector<uint8_t> &out_body);

/// Decodes `n` flat (dx, dz) offset pairs from one asset's 2-column `body`, rejecting any
/// malformed column layout or offset beyond `max_abs` (matching MapRowsCodec._decode_offsets()).
bool decode_asset_offsets(
		const uint8_t *body,
		size_t body_size,
		int32_t n,
		double step,
		double max_abs,
		std::vector<float> &out_offsets);

/// Snaps `float_count` floats in place to `step` (matching MapDocumentIO.snap_rows).
void snap_rows_inplace(float *flat, int32_t float_count, double step = ROW_STEP);

struct AssetRows {
	std::string id;
	std::vector<float> flat;
};

/// Encodes a full "TTRW" entry (sorted by asset id) for standalone libttcore.a callers.
void encode_rows_entry(
		const std::vector<AssetRows> &assets,
		std::vector<uint8_t> &out_bytes);

/// Decodes a full "TTRW" entry up to `budget` total rows and `max_rows_per_asset` per asset.
/// Returns the number of dropped malformed rows (or -1 if the entry header is invalid).
int64_t decode_rows_entry(
		const uint8_t *bytes,
		size_t byte_count,
		int64_t budget,
		int64_t max_rows_per_asset,
		int64_t max_assets,
		int64_t max_id_length,
		std::vector<AssetRows> &out_assets);

} // namespace ttmapcodec
