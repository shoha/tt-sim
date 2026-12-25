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
	ClassDB::bind_method(
			D_METHOD("canonicalize_surfaces", "planes", "count", "used"),
			&TTMapCodecNative::canonicalize_surfaces);
	ClassDB::bind_method(
			D_METHOD("first_bad_height", "heights", "max_abs"),
			&TTMapCodecNative::first_bad_height);
	ClassDB::bind_method(
			D_METHOD("deinterleave_biomes", "rg", "count", "max_slot"),
			&TTMapCodecNative::deinterleave_biomes);
	ClassDB::bind_method(
			D_METHOD("interleave_biomes", "slots", "density"),
			&TTMapCodecNative::interleave_biomes);
	ClassDB::bind_method(
			D_METHOD("first_bad_row", "flat", "max_component"),
			&TTMapCodecNative::first_bad_row);
}

String TTMapCodecNative::version() const {
	return String("ttmapcodec 2 rows offsets snap grids");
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

Dictionary TTMapCodecNative::canonicalize_surfaces(
		const PackedByteArray &planes, int64_t count, int64_t used) const {
	Dictionary result;
	if (count < 0 || used < 0 || used > 256 || (planes.size() % 8) != 0 ||
			count != (planes.size() / 8)) {
		return result;
	}
	std::vector<uint8_t> out_vec;
	ttmapcodec::SurfaceCanonicalStats stats;
	const uint8_t *ptr = planes.size() > 0 ? planes.ptr() : nullptr;
	if (!ttmapcodec::canonicalize_surfaces(
				ptr, (size_t)planes.size(), count, (int32_t)used, out_vec, stats)) {
		return result;
	}
	if (stats.fixed == 0) {
		result["weights"] = planes;
	} else {
		PackedByteArray out;
		out.resize((int64_t)out_vec.size());
		if (!out_vec.empty()) {
			std::memcpy(out.ptrw(), out_vec.data(), out_vec.size());
		}
		result["weights"] = out;
	}
	result["dropped"] = stats.dropped;
	result["merged"] = stats.merged;
	result["over"] = stats.over;
	result["fixed"] = stats.fixed;
	return result;
}

int64_t TTMapCodecNative::first_bad_height(
		const PackedFloat32Array &heights, double max_abs) const {
	if (!std::isfinite(max_abs) || max_abs < 0.0) {
		return heights.is_empty() ? -1 : 0;
	}
	const float *ptr = heights.is_empty() ? nullptr : heights.ptr();
	return ttmapcodec::first_bad_height(ptr, (int64_t)heights.size(), (float)max_abs);
}

Dictionary TTMapCodecNative::deinterleave_biomes(
		const PackedByteArray &rg, int64_t count, int64_t max_slot) const {
	Dictionary result;
	if (count < 0 || max_slot < 0 || max_slot > 255 || (rg.size() % 2) != 0 ||
			count != (rg.size() / 2)) {
		return result;
	}
	std::vector<uint8_t> slots_vec;
	std::vector<uint8_t> density_vec;
	int64_t unknown = 0;
	const uint8_t *ptr = rg.size() > 0 ? rg.ptr() : nullptr;
	if (!ttmapcodec::deinterleave_biomes(
				ptr, (size_t)rg.size(), count, (int32_t)max_slot, slots_vec, density_vec, unknown)) {
		return result;
	}
	PackedByteArray slots;
	PackedByteArray density;
	slots.resize(count);
	density.resize(count);
	if (count > 0) {
		std::memcpy(slots.ptrw(), slots_vec.data(), (size_t)count);
		std::memcpy(density.ptrw(), density_vec.data(), (size_t)count);
	}
	result["slots"] = slots;
	result["density"] = density;
	result["unknown"] = unknown;
	return result;
}

PackedByteArray TTMapCodecNative::interleave_biomes(
		const PackedByteArray &slots, const PackedByteArray &density) const {
	PackedByteArray out;
	if (slots.size() != density.size() || slots.is_empty()) {
		return out;
	}
	std::vector<uint8_t> rg_vec;
	if (!ttmapcodec::interleave_biomes(
				slots.ptr(), density.ptr(), (int64_t)slots.size(), rg_vec)) {
		return out;
	}
	out.resize((int64_t)rg_vec.size());
	std::memcpy(out.ptrw(), rg_vec.data(), rg_vec.size());
	return out;
}

int64_t TTMapCodecNative::first_bad_row(
		const PackedFloat32Array &flat, double max_component) const {
	if (!std::isfinite(max_component) || max_component < 0.0) {
		return flat.is_empty() ? -1 : 0;
	}
	const float *ptr = flat.is_empty() ? nullptr : flat.ptr();
	return ttmapcodec::first_bad_row(ptr, (int64_t)flat.size(), (float)max_component);
}
