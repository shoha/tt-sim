#include "map_codec_native.h"

#include <cmath>
#include <cstring>
#include <vector>

#include <godot_cpp/core/class_db.hpp>

#include "map_codec_core.h"

using namespace godot;

void TTMapCodecNative::_bind_methods() {
	ClassDB::bind_method(D_METHOD("version"), &TTMapCodecNative::version);
	ClassDB::bind_method(D_METHOD("encode_asset_rows", "flat"), &TTMapCodecNative::encode_asset_rows);
	ClassDB::bind_method(
			D_METHOD("decode_asset_rows", "bytes", "at", "body_size", "n", "take", "max_code"),
			&TTMapCodecNative::decode_asset_rows);
	ClassDB::bind_method(
			D_METHOD("encode_asset_offsets", "offsets", "step"),
			&TTMapCodecNative::encode_asset_offsets);
	ClassDB::bind_method(
			D_METHOD("decode_asset_offsets", "bytes", "at", "body_size", "n", "step", "max_abs"),
			&TTMapCodecNative::decode_asset_offsets);
	ClassDB::bind_method(D_METHOD("snap_rows", "flat", "step"), &TTMapCodecNative::snap_rows);
}

String TTMapCodecNative::version() const {
	return String("ttmapcodec 1 rows offsets snap");
}

PackedByteArray TTMapCodecNative::encode_asset_rows(const PackedFloat32Array &flat) const {
	int32_t n = (int32_t)(flat.size() / ttmapcodec::ROW_STRIDE);
	std::vector<uint8_t> body;
	ttmapcodec::encode_asset_rows(flat.ptr(), n, body);
	PackedByteArray out;
	out.resize((int64_t)body.size());
	if (!body.empty()) {
		std::memcpy(out.ptrw(), body.data(), body.size());
	}
	return out;
}

Variant TTMapCodecNative::decode_asset_rows(
		const PackedByteArray &bytes,
		int64_t at,
		int64_t body_size,
		int64_t n,
		int64_t take,
		int64_t max_code) const {
	if (at < 0 || body_size < 0 || at > bytes.size() || body_size > bytes.size() - at ||
			n < 0 || take < 0 || take > n || n > ttmapcodec::MAX_SAFE_ROWS || max_code < 0) {
		return Variant();
	}
	std::vector<float> flat;
	const uint8_t *ptr = body_size > 0 ? (bytes.ptr() + at) : nullptr;
	if (!ttmapcodec::decode_asset_rows(
				ptr, (size_t)body_size, (int32_t)n, (int32_t)take, max_code, flat)) {
		return Variant();
	}
	PackedFloat32Array out;
	out.resize((int64_t)flat.size());
	if (!flat.empty()) {
		std::memcpy(out.ptrw(), flat.data(), flat.size() * sizeof(float));
	}
	return out;
}

PackedByteArray TTMapCodecNative::encode_asset_offsets(
		const PackedFloat32Array &offsets, double step) const {
	int32_t n = (int32_t)(offsets.size() / ttmapcodec::OFFSET_COLUMNS);
	std::vector<uint8_t> body;
	ttmapcodec::encode_asset_offsets(offsets.ptr(), n, step, body);
	PackedByteArray out;
	out.resize((int64_t)body.size());
	if (!body.empty()) {
		std::memcpy(out.ptrw(), body.data(), body.size());
	}
	return out;
}

PackedFloat32Array TTMapCodecNative::decode_asset_offsets(
		const PackedByteArray &bytes,
		int64_t at,
		int64_t body_size,
		int64_t n,
		double step,
		double max_abs) const {
	PackedFloat32Array out;
	if (at < 0 || body_size < 0 || at > bytes.size() || body_size > bytes.size() - at ||
			n < 0 || n > ttmapcodec::MAX_SAFE_ROWS || !std::isfinite(step) || step < 1e-9 ||
			!std::isfinite(max_abs) || max_abs < 0.0) {
		return out;
	}
	std::vector<float> offs;
	const uint8_t *ptr = body_size > 0 ? (bytes.ptr() + at) : nullptr;
	if (!ttmapcodec::decode_asset_offsets(
				ptr, (size_t)body_size, (int32_t)n, step, max_abs, offs)) {
		return out;
	}
	out.resize((int64_t)offs.size());
	if (!offs.empty()) {
		std::memcpy(out.ptrw(), offs.data(), offs.size() * sizeof(float));
	}
	return out;
}

PackedFloat32Array TTMapCodecNative::snap_rows(const PackedFloat32Array &flat, double step) const {
	PackedFloat32Array out = flat.duplicate();
	if (!out.is_empty()) {
		ttmapcodec::snap_rows_inplace(out.ptrw(), (int32_t)out.size(), step);
	}
	return out;
}
