// Incremental per-tile FNV-1a digest for 2D row-major sample arrays on a terra::Grid.
// Pure C++17 (no godot-cpp includes, integer-only / zero FMA).
#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <vector>

#include "terra_core.h"

namespace terra {

inline constexpr uint64_t FNV_OFFSET = 1469598103934665603ull;
inline constexpr uint64_t FNV_PRIME = 1099511628211ull;

inline uint64_t fnv1a_bytes(const void *data, size_t n, uint64_t h = FNV_OFFSET) {
	const uint8_t *p = static_cast<const uint8_t *>(data);
	for (size_t i = 0; i < n; i++) {
		h ^= p[i];
		h *= FNV_PRIME;
	}
	return h;
}

/// Bijective SplitMix64 finalizer keyed by tile index so per-tile hashes can combine with XOR in
/// O(1) while remaining order-sensitive across tiles and 100% deterministic across platforms.
inline uint64_t mix_tile_hash(int tile, uint64_t h) {
	uint64_t z = h ^ (uint64_t(tile + 1) * 0x9E3779B97F4A7C15ull);
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
	z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
	return z ^ (z >> 31);
}

/// Per-tile FNV-1a hash of tile `t` of row-major array `a` (`bytes` per sample) on `g`.
inline uint64_t fnv1a_tile(const uint8_t *a, int bytes, const Grid &g, int t) {
	const Rect r = g.tile_rect(t);
	if (r.empty()) {
		return FNV_OFFSET;
	}
	const size_t rw = size_t(r.x1 - r.x0) * size_t(bytes);
	uint64_t h = FNV_OFFSET;
	for (int j = r.y0; j < r.y1; j++) {
		h = fnv1a_bytes(&a[(int64_t(j) * g.w + r.x0) * bytes], rw, h);
	}
	return h;
}

/// Incremental per-tile FNV-1a digest state for one sample array: holds one mixed uint64_t per
/// TILE x TILE tile and updates only tiles in `dirty_list` in O(dirty_tiles), maintaining
/// `combined = XOR_t mixed[t]` continuously. Cancel-safe: each hashed tile commits and pops
/// immediately so an interrupted update leaves the remaining dirty tiles queued.
struct TileHasher {
	std::vector<uint64_t> mixed;
	std::vector<uint8_t> dirty;
	std::vector<int> dirty_list;
	uint64_t combined = FNV_OFFSET;

	void reset(int ntiles) {
		const size_t n = ntiles > 0 ? static_cast<size_t>(ntiles) : 0;
		mixed.resize(n);
		dirty.assign(n, 1);
		dirty_list.resize(n);
		uint64_t acc = FNV_OFFSET;
		for (size_t t = 0; t < n; t++) {
			const uint64_t m = mix_tile_hash(int(t), FNV_OFFSET);
			mixed[t] = m;
			acc ^= m;
			dirty_list[t] = int(t);
		}
		combined = acc;
	}

	void mark_tile(int t) {
		if (t >= 0 && static_cast<size_t>(t) < dirty.size() && !dirty[static_cast<size_t>(t)]) {
			dirty[static_cast<size_t>(t)] = 1;
			dirty_list.push_back(t);
		}
	}

	void mark_sample(const Grid &g, int i, int j) {
		if (g.tx <= 0 || i < 0 || j < 0 || i >= g.w || j >= g.h) {
			return;
		}
		mark_tile((j / TILE) * g.tx + (i / TILE));
	}

	int dirty_count() const {
		return int(dirty_list.size());
	}

	/// Updates all dirty tiles (checking `cancel` between tiles) and writes the combined digest to
	/// `out`. Returns false if canceled before completion.
	bool update(const uint8_t *a, int bytes, const Grid &g, const std::atomic<bool> &cancel, uint64_t &out) {
		if (int(mixed.size()) != g.ntiles()) {
			reset(g.ntiles());
		}
		while (!dirty_list.empty()) {
			if (cancel.load(std::memory_order_relaxed)) {
				return false;
			}
			const int t = dirty_list.back();
			const size_t idx = static_cast<size_t>(t);
			const uint64_t h = (a != nullptr && bytes > 0) ? fnv1a_tile(a, bytes, g, t) : FNV_OFFSET;
			const uint64_t m = mix_tile_hash(t, h);
			combined ^= mixed[idx] ^ m;
			mixed[idx] = m;
			dirty[idx] = 0;
			dirty_list.pop_back();
		}
		out = combined;
		return true;
	}

	/// Full non-incremental reference digest of array `a` on `g` (identical bits to update()).
	static uint64_t full(const uint8_t *a, int bytes, const Grid &g) {
		const int nt = g.ntiles();
		uint64_t acc = FNV_OFFSET;
		if (nt <= 0) {
			return acc;
		}
		for (int t = 0; t < nt; t++) {
			const uint64_t h = (a != nullptr && bytes > 0) ? fnv1a_tile(a, bytes, g, t) : FNV_OFFSET;
			acc ^= mix_tile_hash(t, h);
		}
		return acc;
	}
};

} // namespace terra
