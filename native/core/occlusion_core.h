// Pure engine-agnostic C++17 contact-occlusion rasterizer & RGBAH packer for tt-sim (PERF-3B).
// ZERO godot-cpp or gdextension_interface includes — builds standalone into libttcore.a
// with -ffp-contract=off (0 arm64 FMA) and passes ASan + UBSan + libc++ extensive hardening.
#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace ttocc {

static constexpr int32_t CHANNELS = 4;
static constexpr int32_t POOL_CH = 0;
static constexpr int32_t CORE_CH = 1;
static constexpr int32_t FOOT_CH = 2;
static constexpr int32_t MARK_STRIDE = 12;
static constexpr int32_t MAX_DIRTY = 48;
static constexpr double FULL_SHARE = 0.3;
static constexpr double MIN_TEXEL_M = 0.25;
static constexpr int32_t MAX_SIDE = 2048;

struct RectI {
	int32_t x = 0;
	int32_t y = 0;
	int32_t w = 0;
	int32_t h = 0;

	bool has_area() const {
		return w > 0 && h > 0;
	}
	int32_t end_x() const {
		return x + w;
	}
	int32_t end_y() const {
		return y + h;
	}
	int64_t area() const {
		return has_area() ? static_cast<int64_t>(w) * static_cast<int64_t>(h) : 0;
	}
};

struct BakeInput {
	double origin_x = 0.0;
	double origin_z = 0.0;
	int32_t size_x = 0;
	int32_t size_z = 0;
	double texel_m = MIN_TEXEL_M;

	// Layout of `prev_marks` and `data` prior to this bake.
	double prev_origin_x = 0.0;
	double prev_origin_z = 0.0;
	int32_t prev_size_x = 0;
	int32_t prev_size_z = 0;
	double prev_texel_m = 0.0;

	// Previous canonical sorted marks (flat, MARK_STRIDE floats per mark); may be null/empty.
	const float *prev_marks = nullptr;
	int32_t prev_mark_count = 0;

	// New unsorted marks (flat, MARK_STRIDE floats per mark); may be null/empty.
	const float *new_marks = nullptr;
	int32_t new_mark_count = 0;

	// When true, converts the updated float32 field directly into packed RGBA16F (uint16_t[4])
	// whenever texels_written > 0 or `force_pack_rgbah` is true.
	bool pack_rgbah = true;
	bool force_pack_rgbah = false;
};

struct BakeOutput {
	// Number of texels rewritten (0 when sorted marks and layout are unchanged).
	int64_t texels_written = 0;
	bool whole = false;
	// Canonical sorted marks (flat, MARK_STRIDE floats per mark) for caching across updates.
	std::vector<float> sorted_marks;
	// Packed RGBA16F image bytes (size_x * size_z * 4 uint16_t) when requested and updated.
	std::vector<uint16_t> rgbah;
};

// Exact mirror of PainterOcclusion.soft / cover / far_of.
double soft(double reach, double step);
double cover(double d, double reach, double step);
double far_of(double reach_x, double reach_y, double step);

// Exact mirror of PainterOcclusion.joined: merges every pair of intersecting non-empty rects.
std::vector<RectI> join_rects(const std::vector<RectI> &rects);

// IEEE 754 binary32 -> binary16 (round-to-nearest-even; NaN -> 0, overflow clamped to +-65504).
uint16_t float_to_half(float value);
float half_to_float(uint16_t bits);

// Converts float32 RGBA data (count * 4 floats) to packed RGBA16F (count * 4 uint16_t).
void pack_rgbaf_to_rgbah(const float *src, int64_t texel_count, uint16_t *dst);

// Sorts marks, diffs against previous sorted marks (or bakes whole on layout change / large diff),
// rasterizes discs and rounded boxes into `data` (resized to size_x * size_z * CHANNELS when
// needed), and optionally packs directly to RGBA16F. Pure and thread-safe.
BakeOutput bake_occlusion(const BakeInput &in, std::vector<float> &data);

// Overload that operates directly on an existing caller-owned float32 buffer of exact length
// size_x * size_z * CHANNELS (zero extra copy for the GDExtension boundary).
BakeOutput bake_occlusion_inplace(const BakeInput &in, float *data, int64_t data_floats);

} // namespace ttocc
