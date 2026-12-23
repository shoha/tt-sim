// Pure C++17 binary delta-column codec for MapRowsCodec (see map_codec_core.h).
// Zero godot_cpp / gdextension_interface includes; compiled with -ffp-contract=off.
#include "map_codec_core.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <unordered_set>

namespace ttmapcodec {

namespace {

constexpr double SAFE_QUANT_LIMIT = 4e15;
constexpr double MIN_STEP = 1e-9;

inline int64_t floori_d(double v) {
	if (!std::isfinite(v)) {
		return 0;
	}
	if (v < -SAFE_QUANT_LIMIT) {
		v = -SAFE_QUANT_LIMIT;
	} else if (v > SAFE_QUANT_LIMIT) {
		v = SAFE_QUANT_LIMIT;
	}
	return (int64_t)std::floor(v);
}

inline int64_t zigzag(int64_t value) {
	return value >= 0 ? (value * 2LL) : (-value * 2LL - 1LL);
}

inline int64_t arith_shr1(int64_t x) {
	return x >= 0 ? (x >> 1) : -(((-x) + 1LL) >> 1);
}

inline int64_t unzigzag(int64_t code) {
	return (code & 1LL) == 0 ? arith_shr1(code) : -arith_shr1(code + 1LL);
}

inline int64_t w_prediction(int64_t sum) {
	int64_t rest = UNIT_SQ - sum;
	return rest > 0 ? (int64_t)(std::sqrt((double)rest) + 0.5) : 0LL;
}

inline void write_u16_le(uint8_t *dst, uint16_t v) {
	dst[0] = (uint8_t)(v & 0xFFu);
	dst[1] = (uint8_t)((v >> 8) & 0xFFu);
}

inline void write_u32_le(uint8_t *dst, uint32_t v) {
	dst[0] = (uint8_t)(v & 0xFFu);
	dst[1] = (uint8_t)((v >> 8) & 0xFFu);
	dst[2] = (uint8_t)((v >> 16) & 0xFFu);
	dst[3] = (uint8_t)((v >> 24) & 0xFFu);
}

inline void write_s32_le(uint8_t *dst, int32_t v) {
	write_u32_le(dst, (uint32_t)v);
}

inline uint16_t read_u16_le(const uint8_t *src) {
	return (uint16_t)((uint16_t)src[0] | ((uint16_t)src[1] << 8));
}

inline uint32_t read_u32_le(const uint8_t *src) {
	return (uint32_t)src[0] | ((uint32_t)src[1] << 8) |
			((uint32_t)src[2] << 16) | ((uint32_t)src[3] << 24);
}

inline int32_t read_s32_le(const uint8_t *src) {
	return (int32_t)read_u32_le(src);
}

inline void append_u16_le(std::vector<uint8_t> &out, uint16_t v) {
	size_t at = out.size();
	out.resize(at + 2u);
	write_u16_le(out.data() + at, v);
}

inline void append_u32_le(std::vector<uint8_t> &out, uint32_t v) {
	size_t at = out.size();
	out.resize(at + 4u);
	write_u32_le(out.data() + at, v);
}

inline void append_column(
		const int64_t *values,
		int32_t n,
		int32_t base,
		std::vector<uint8_t> &out) {
	int64_t top = 0;
	for (int32_t r = 0; r < n; ++r) {
		if (values[r] > top) {
			top = values[r];
		}
	}
	int32_t width = 0;
	while (width < MAX_WIDTH && (top >> (8 * width)) > 0) {
		++width;
	}
	size_t at = out.size();
	out.resize(at + (size_t)COLUMN_HEADER_BYTES + (size_t)width * (size_t)n);
	uint8_t *dst = out.data() + at;
	dst[0] = (uint8_t)width;
	write_s32_le(dst + 1, base);
	uint8_t *p = dst + COLUMN_HEADER_BYTES;
	for (int32_t plane = 0; plane < width; ++plane) {
		int shift = 8 * plane;
		for (int32_t r = 0; r < n; ++r) {
			p[r] = (uint8_t)((values[r] >> shift) & 0xFFLL);
		}
		p += n;
	}
}

struct ColView {
	const uint8_t *p0 = nullptr;
	const uint8_t *p1 = nullptr;
	const uint8_t *p2 = nullptr;
	const uint8_t *p3 = nullptr;
	int64_t base = 0;
	uint8_t width = 0;

	inline int64_t read(int32_t r) const {
		switch (width) {
			case 0:
				return base;
			case 1:
				return (int64_t)p0[r] + base;
			case 2:
				return (int64_t)((uint32_t)p0[r] | ((uint32_t)p1[r] << 8)) + base;
			case 3:
				return (int64_t)((uint32_t)p0[r] | ((uint32_t)p1[r] << 8) |
							   ((uint32_t)p2[r] << 16)) +
						base;
			default:
				return (int64_t)((uint32_t)p0[r] | ((uint32_t)p1[r] << 8) |
							   ((uint32_t)p2[r] << 16) | ((uint32_t)p3[r] << 24)) +
						base;
		}
	}
};

static bool parse_columns(
		const uint8_t *body,
		size_t body_size,
		int32_t n,
		int32_t col_count,
		ColView *cols) {
	if (n < 0 || col_count <= 0) {
		return false;
	}
	if (body == nullptr && body_size > 0) {
		return false;
	}
	size_t cursor = 0;
	for (int32_t c = 0; c < col_count; ++c) {
		if (body_size - cursor < (size_t)COLUMN_HEADER_BYTES) {
			return false;
		}
		uint8_t width = body[cursor];
		int32_t base = read_s32_le(body + cursor + 1);
		cursor += (size_t)COLUMN_HEADER_BYTES;
		if (width > (uint8_t)MAX_WIDTH) {
			return false;
		}
		size_t plane_bytes = (size_t)width * (size_t)n;
		if (body_size - cursor < plane_bytes) {
			return false;
		}
		cols[c].width = width;
		cols[c].base = (int64_t)base;
		const uint8_t *p = body + cursor;
		cols[c].p0 = width >= 1 ? p : nullptr;
		cols[c].p1 = width >= 2 ? p + (size_t)n : nullptr;
		cols[c].p2 = width >= 3 ? p + (size_t)n * 2u : nullptr;
		cols[c].p3 = width >= 4 ? p + (size_t)n * 3u : nullptr;
		cursor += plane_bytes;
	}
	return cursor == body_size;
}

} // namespace

void encode_asset_rows(
		const float *flat,
		int32_t row_count,
		std::vector<uint8_t> &out_body) {
	out_body.clear();
	if (row_count < 0 || row_count > MAX_SAFE_ROWS) {
		return;
	}
	if (row_count == 0) {
		out_body.reserve((size_t)COLUMNS * (size_t)COLUMN_HEADER_BYTES);
		for (int32_t c = 0; c < COLUMNS; ++c) {
			append_column(nullptr, 0, 0, out_body);
		}
		return;
	}
	if (flat == nullptr) {
		return;
	}

	const int32_t n = row_count;
	const double unit = (double)ROW_UNIT;

	std::vector<int64_t> col_buf((size_t)COLUMNS * (size_t)n);
	int64_t *cols[COLUMNS];
	for (int32_t c = 0; c < COLUMNS; ++c) {
		cols[c] = col_buf.data() + (size_t)c * (size_t)n;
	}
	std::vector<int64_t> scales((size_t)n);

	int64_t px = 0;
	int64_t py = 0;
	int64_t pz = 0;
	int64_t min_scale = (int64_t)1LL << 60;

	for (int32_t r = 0; r < n; ++r) {
		const float *row = flat + (size_t)r * (size_t)ROW_STRIDE;
		int64_t kx = floori_d((double)row[0] * unit + 0.5);
		int64_t ky = floori_d((double)row[1] * unit + 0.5);
		int64_t kz = floori_d((double)row[2] * unit + 0.5);
		int64_t qx = floori_d((double)row[3] * unit + 0.5);
		int64_t qy = floori_d((double)row[4] * unit + 0.5);
		int64_t qz = floori_d((double)row[5] * unit + 0.5);
		int64_t qw = floori_d((double)row[6] * unit + 0.5);
		int64_t sx = floori_d((double)row[7] * unit + 0.5);
		int64_t sy = floori_d((double)row[8] * unit + 0.5);
		int64_t sz = floori_d((double)row[9] * unit + 0.5);

		cols[0][r] = zigzag(kx - px);
		cols[1][r] = zigzag(ky - py);
		cols[2][r] = zigzag(kz - pz);
		px = kx;
		py = ky;
		pz = kz;

		cols[3][r] = zigzag(qx);
		cols[4][r] = zigzag(qy);
		cols[5][r] = zigzag(qz);
		int64_t abs_qw = qw >= 0 ? qw : -qw;
		cols[6][r] = zigzag(abs_qw - w_prediction(qx * qx + qy * qy + qz * qz));
		cols[7][r] = qw < 0 ? 1LL : 0LL;

		scales[(size_t)r] = sx;
		if (sx < min_scale) {
			min_scale = sx;
		}
		cols[9][r] = zigzag(sy - sx);
		cols[10][r] = zigzag(sz - sx);
	}

	int64_t base = min_scale;
	if (base < (int64_t)std::numeric_limits<int32_t>::min()) {
		base = (int64_t)std::numeric_limits<int32_t>::min();
	} else if (base > (int64_t)std::numeric_limits<int32_t>::max()) {
		base = (int64_t)std::numeric_limits<int32_t>::max();
	}
	for (int32_t r = 0; r < n; ++r) {
		cols[8][r] = scales[(size_t)r] - base;
	}

	out_body.reserve((size_t)COLUMNS * (size_t)COLUMN_HEADER_BYTES + (size_t)n * 16u);
	for (int32_t c = 0; c < COLUMNS; ++c) {
		append_column(cols[c], n, c == 8 ? (int32_t)base : 0, out_body);
	}
}

bool decode_asset_rows(
		const uint8_t *body,
		size_t body_size,
		int32_t n,
		int32_t take,
		int64_t max_code,
		std::vector<float> &out_flat) {
	out_flat.clear();
	if (n < 0 || take < 0 || take > n || n > MAX_SAFE_ROWS || max_code < 0) {
		return false;
	}
	ColView cols[COLUMNS];
	if (!parse_columns(body, body_size, n, COLUMNS, cols)) {
		return false;
	}
	if (take == 0) {
		return true;
	}

	out_flat.resize((size_t)take * (size_t)ROW_STRIDE);
	float *dst = out_flat.data();
	int32_t kept = 0;
	int64_t kx = 0;
	int64_t ky = 0;
	int64_t kz = 0;

	for (int32_t r = 0; r < take; ++r) {
		kx += unzigzag(cols[0].read(r));
		ky += unzigzag(cols[1].read(r));
		kz += unzigzag(cols[2].read(r));
		int64_t qx = unzigzag(cols[3].read(r));
		int64_t qy = unzigzag(cols[4].read(r));
		int64_t qz = unzigzag(cols[5].read(r));
		int64_t sx = cols[8].read(r);
		int64_t sy = sx + unzigzag(cols[9].read(r));
		int64_t sz = sx + unzigzag(cols[10].read(r));

		if (std::llabs(kx) > max_code || std::llabs(ky) > max_code || std::llabs(kz) > max_code ||
				std::llabs(qx) > max_code || std::llabs(qy) > max_code || std::llabs(qz) > max_code ||
				std::llabs(sx) > max_code || std::llabs(sy) > max_code || std::llabs(sz) > max_code) {
			continue;
		}
		int64_t sq = qx * qx + qy * qy + qz * qz;
		int64_t qw = w_prediction(sq) + unzigzag(cols[6].read(r));
		if (qw > max_code || qw < 0 || sq + qw * qw < MIN_ROTATION_SQ) {
			continue;
		}
		if (cols[7].read(r) != 0) {
			qw = -qw;
		}
		float *o = dst + (size_t)kept * (size_t)ROW_STRIDE;
		o[0] = (float)((double)kx * ROW_STEP);
		o[1] = (float)((double)ky * ROW_STEP);
		o[2] = (float)((double)kz * ROW_STEP);
		o[3] = (float)((double)qx * ROW_STEP);
		o[4] = (float)((double)qy * ROW_STEP);
		o[5] = (float)((double)qz * ROW_STEP);
		o[6] = (float)((double)qw * ROW_STEP);
		o[7] = (float)((double)sx * ROW_STEP);
		o[8] = (float)((double)sy * ROW_STEP);
		o[9] = (float)((double)sz * ROW_STEP);
		++kept;
	}
	out_flat.resize((size_t)kept * (size_t)ROW_STRIDE);
	return true;
}

void encode_asset_offsets(
		const float *offsets,
		int32_t count,
		double step,
		std::vector<uint8_t> &out_body) {
	out_body.clear();
	if (count < 0 || count > MAX_SAFE_ROWS || !std::isfinite(step) || step < MIN_STEP) {
		return;
	}
	if (count == 0) {
		out_body.reserve((size_t)OFFSET_COLUMNS * (size_t)COLUMN_HEADER_BYTES);
		for (int32_t c = 0; c < OFFSET_COLUMNS; ++c) {
			append_column(nullptr, 0, 0, out_body);
		}
		return;
	}
	if (offsets == nullptr) {
		return;
	}
	const double unit = 1.0 / step;
	std::vector<int64_t> col((size_t)count);
	out_body.reserve((size_t)OFFSET_COLUMNS * ((size_t)COLUMN_HEADER_BYTES + (size_t)count * 2u));
	for (int32_t c = 0; c < OFFSET_COLUMNS; ++c) {
		for (int32_t r = 0; r < count; ++r) {
			double v = (double)offsets[(size_t)r * (size_t)OFFSET_COLUMNS + (size_t)c];
			col[(size_t)r] = zigzag(floori_d(v * unit + 0.5));
		}
		append_column(col.data(), count, 0, out_body);
	}
}

bool decode_asset_offsets(
		const uint8_t *body,
		size_t body_size,
		int32_t n,
		double step,
		double max_abs,
		std::vector<float> &out_offsets) {
	out_offsets.clear();
	if (n < 0 || n > MAX_SAFE_ROWS || !std::isfinite(step) || step < MIN_STEP ||
			!std::isfinite(max_abs) || max_abs < 0.0) {
		return false;
	}
	double limit_d = max_abs / step;
	if (!std::isfinite(limit_d) || limit_d > (double)std::numeric_limits<int32_t>::max()) {
		return false;
	}
	ColView cols[OFFSET_COLUMNS];
	if (!parse_columns(body, body_size, n, OFFSET_COLUMNS, cols)) {
		return false;
	}
	if (n == 0) {
		return true;
	}
	int64_t limit = (int64_t)limit_d;
	out_offsets.resize((size_t)n * (size_t)OFFSET_COLUMNS);
	float *dst = out_offsets.data();
	for (int32_t r = 0; r < n; ++r) {
		for (int32_t c = 0; c < OFFSET_COLUMNS; ++c) {
			int64_t k = unzigzag(cols[c].read(r));
			if (std::llabs(k) > limit) {
				out_offsets.clear();
				return false;
			}
			dst[(size_t)r * (size_t)OFFSET_COLUMNS + (size_t)c] = (float)((double)k * step);
		}
	}
	return true;
}

void snap_rows_inplace(float *flat, int32_t float_count, double step) {
	if (flat == nullptr || float_count <= 0 || !std::isfinite(step) || step < MIN_STEP) {
		return;
	}
	for (int32_t i = 0; i < float_count; ++i) {
		if (!std::isfinite(flat[i])) {
			continue;
		}
		double q = (double)flat[i] / step + 0.5;
		if (!std::isfinite(q) || std::fabs(q) > SAFE_QUANT_LIMIT) {
			continue;
		}
		flat[i] = (float)(std::floor(q) * step);
	}
}

void encode_rows_entry(
		const std::vector<AssetRows> &assets,
		std::vector<uint8_t> &out_bytes) {
	out_bytes.clear();
	std::vector<size_t> order(assets.size());
	for (size_t i = 0; i < assets.size(); ++i) {
		order[i] = i;
	}
	std::sort(order.begin(), order.end(), [&](size_t a, size_t b) {
		return assets[a].id < assets[b].id;
	});

	out_bytes.reserve((size_t)HEADER_BYTES + assets.size() * 64u);
	out_bytes.push_back('T');
	out_bytes.push_back('T');
	out_bytes.push_back('R');
	out_bytes.push_back('W');
	out_bytes.push_back((uint8_t)VERSION);
	append_u32_le(out_bytes, (uint32_t)order.size());

	std::vector<uint8_t> body;
	for (size_t idx : order) {
		const AssetRows &a = assets[idx];
		int32_t n = (int32_t)(a.flat.size() / (size_t)ROW_STRIDE);
		encode_asset_rows(a.flat.data(), n, body);
		append_u16_le(out_bytes, (uint16_t)a.id.size());
		out_bytes.insert(out_bytes.end(), a.id.begin(), a.id.end());
		append_u32_le(out_bytes, (uint32_t)n);
		append_u32_le(out_bytes, (uint32_t)body.size());
		out_bytes.insert(out_bytes.end(), body.begin(), body.end());
	}
}

int64_t decode_rows_entry(
		const uint8_t *bytes,
		size_t byte_count,
		int64_t budget,
		int64_t max_rows_per_asset,
		int64_t max_assets,
		int64_t max_id_length,
		std::vector<AssetRows> &out_assets) {
	out_assets.clear();
	if (bytes == nullptr || byte_count < (size_t)HEADER_BYTES) {
		return -1;
	}
	if (bytes[0] != 'T' || bytes[1] != 'T' || bytes[2] != 'R' || bytes[3] != 'W') {
		return -1;
	}
	if (bytes[4] != (uint8_t)VERSION) {
		return -1;
	}
	int64_t count = (int64_t)read_u32_le(bytes + 5);
	if (count > max_assets) {
		count = max_assets;
	}

	size_t at = (size_t)HEADER_BYTES;
	int64_t remaining = budget;
	int64_t dropped = 0;
	std::unordered_set<std::string> seen;

	for (int64_t a = 0; a < count; ++a) {
		if (byte_count - at < 2u) {
			return dropped;
		}
		uint16_t id_len = read_u16_le(bytes + at);
		at += 2u;
		if (id_len < 1u || (int64_t)id_len > max_id_length ||
				byte_count - at < (size_t)id_len + 8u) {
			return dropped;
		}
		std::string asset_id(reinterpret_cast<const char *>(bytes + at), (size_t)id_len);
		at += (size_t)id_len;
		int64_t n = (int64_t)read_u32_le(bytes + at);
		size_t body_size = (size_t)read_u32_le(bytes + at + 4u);
		at += 8u;
		if (body_size > byte_count - at || n < 1 || n > max_rows_per_asset) {
			return dropped;
		}
		size_t body_at = at;
		at += body_size;
		int64_t take = n < remaining ? n : remaining;
		if (take < 1) {
			continue;
		}
		std::vector<float> flat;
		if (!decode_asset_rows(bytes + body_at, body_size, (int32_t)n, (int32_t)take, MAX_CODE, flat)) {
			continue;
		}
		int64_t kept = (int64_t)(flat.size() / (size_t)ROW_STRIDE);
		dropped += take - kept;
		remaining -= take;
		if (kept > 0 && seen.insert(asset_id).second) {
			out_assets.push_back({ std::move(asset_id), std::move(flat) });
		}
	}
	return dropped;
}

} // namespace ttmapcodec
