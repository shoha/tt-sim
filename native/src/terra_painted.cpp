// The Painted stages' bodies (card terraform-p3-painted-native); the model is in terra_painted.h.
// Every expression is grouped as the GDScript it ports groups it: a GDScript float is a double, a
// packed float or a Vector component a float, so sums and quotients run in double and each stored
// value rounds to float, and Vector maths runs in float through godot-cpp's Vector2 and Vector3
// (copies of the engine's).
#include "terra_painted.h"

#include <cstring>

#include <godot_cpp/core/math.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include "terra_derive.h"
#include "terrain_fields.h"

namespace terra {

namespace {

inline void put_half(uint8_t *at, double v) {
	// PackedByteArray.encode_half: the double to float, then to half.
	const uint16_t hf = godot::Math::make_half_float(float(v));
	std::memcpy(at, &hf, 2);
}

inline uint8_t byte_of(double v) {
	// clampi(roundi(v * 255.0), 0, 255): round half away from zero (std::round is exact).
	const double r = std::round(v * 255.0);
	return uint8_t(r < 0.0 ? 0.0 : (r > 255.0 ? 255.0 : r));
}

// GroundShadeField._blur over `r`: the source row's [1 4 6 4 1] / 16 into a float row, then the
// rows' into dst (edges clamped). `src(x, z)` reads the source as a double.
template <typename Src>
void blur_rect(const PaintedPlan &p, Src src, const Rect &r, float *dst) {
	const int width = p.w, depth = p.h;
	const int x0 = r.x0, x1 = r.x1, xmax = width - 1, zmax = depth - 1;
	const int ta = std::max(r.y0 - 2, 0), tb = std::min(r.y1 + 2, depth);
	const int tw = x1 - x0;
	std::vector<float> temp(size_t(std::max(tw * (tb - ta), 0)));
	for (int z = ta; z < tb; z++) {
		const int t = (z - ta) * tw - x0;
		for (int x = x0; x < x1; x++) {
			const double a = src(std::max(x - 2, 0), z) + src(std::min(x + 2, xmax), z);
			const double b = src(std::max(x - 1, 0), z) + src(std::min(x + 1, xmax), z);
			temp[t + x] = float((a + 4.0 * b + 6.0 * src(x, z)) / 16.0);
		}
	}
	for (int z = r.y0; z < r.y1; z++) {
		const int r0 = (std::max(z - 2, 0) - ta) * tw - x0;
		const int r1 = (std::max(z - 1, 0) - ta) * tw - x0;
		const int r2 = (z - ta) * tw - x0;
		const int r3 = (std::min(z + 1, zmax) - ta) * tw - x0;
		const int r4 = (std::min(z + 2, zmax) - ta) * tw - x0;
		const int row = z * width;
		for (int x = x0; x < x1; x++) {
			const double a = double(temp[r0 + x]) + double(temp[r4 + x]);
			const double b = double(temp[r1 + x]) + double(temp[r3 + x]);
			dst[row + x] = float((a + 4.0 * b + 6.0 * double(temp[r2 + x])) / 16.0);
		}
	}
}

// PainterFieldBlur.box at radius 1 of a w x h plane (w, h >= 2): three taps a row, the edges outside
// the loop, then three rows.
std::vector<float> box3(const std::vector<float> &a, int w, int h) {
	std::vector<float> tmp(size_t(w) * h), out(size_t(w) * h);
	for (int y = 0; y < h; y++) {
		const int row = y * w;
		tmp[row] = float((double(a[row]) * 2.0 + double(a[row + 1])) / 3.0);
		for (int i = row + 1; i < row + w - 1; i++) {
			tmp[i] = float((double(a[i - 1]) + double(a[i]) + double(a[i + 1])) / 3.0);
		}
		tmp[row + w - 1] = float((double(a[row + w - 2]) + double(a[row + w - 1]) * 2.0) / 3.0);
	}
	for (int y = 0; y < h; y++) {
		const int above = std::max(y - 1, 0) * w, here = y * w, below = std::min(y + 1, h - 1) * w;
		for (int x = 0; x < w; x++) {
			out[here + x] = float((double(tmp[above + x]) + double(tmp[here + x]) + double(tmp[below + x])) / 3.0);
		}
	}
	return out;
}

} // namespace

void shade_blur_raw(const PaintedPlan &p, const PaintedIn &in, const Rect &r, float *blur1) {
	blur_rect(p, [&](int x, int z) { return double(in.h2(x, z)); }, r, blur1);
}

void shade_blur(const PaintedPlan &p, const float *src, const Rect &r, float *dst) {
	const int w = p.w;
	blur_rect(p, [&](int x, int z) { return double(src[z * w + x]); }, r, dst);
}

// GroundShadeField._gradient.
void shade_gradient(const PaintedPlan &p, const float *smooth, const Rect &r, float *grad) {
	const int width = p.w, xmax = p.w - 1, zmax = p.h - 1;
	const double sx = double(p.step_x), sz = double(p.step_z);
	for (int z = r.y0; z < r.y1; z++) {
		const int row = z * width;
		const int za = std::max(z - 1, 0), zb = std::min(z + 1, zmax);
		const int above = za * width, below = zb * width;
		const double inv_dz = 1.0 / ((zb - za) * sz);
		for (int x = r.x0; x < r.x1; x++) {
			const int xa = std::max(x - 1, 0), xb = std::min(x + 1, xmax);
			const double gx = (double(smooth[row + xb]) - double(smooth[row + xa])) / ((xb - xa) * sx);
			const double gz = (double(smooth[below + x]) - double(smooth[above + x])) * inv_dz;
			float *o = grad + int64_t(row + x) * 3;
			o[0] = float(gx);
			o[1] = float(gz);
			o[2] = float(1.0 / std::sqrt(1.0 + gx * gx + gz * gz));
		}
	}
}

// GroundShadeField._steepness, on the raw heights.
void shade_steep(const PaintedPlan &p, const PaintedIn &in, const Rect &r, float *steep) {
	const int xmax = p.w - 1, zmax = p.h - 1;
	const double sx = double(p.step_x), sz = double(p.step_z);
	for (int z = r.y0; z < r.y1; z++) {
		const int above = std::max(z - 1, 0), below = std::min(z + 1, zmax);
		for (int x = r.x0; x < r.x1; x++) {
			const double c = in.h2(x, z);
			const double dx = std::max(std::fabs(double(in.h2(std::min(x + 1, xmax), z)) - c),
					std::fabs(c - double(in.h2(std::max(x - 1, 0), z))));
			const double dz = std::max(std::fabs(double(in.h2(x, below)) - c), std::fabs(c - double(in.h2(x, above))));
			const double gx = dx / sx;
			const double gz = dz / sz;
			steep[z * p.w + x] = float(1.0 - 1.0 / std::sqrt(1.0 + gx * gx + gz * gz));
		}
	}
}

// GroundShadeField._pack.
void shade_pack(const PaintedPlan &p, const float *grad, const float *steep, const Rect &r, uint8_t *texels) {
	const int width = p.w, xmax = p.w - 1, zmax = p.h - 1;
	const double sx = double(p.step_x), sz = double(p.step_z);
	auto gx = [&](int i) { return double(grad[int64_t(i) * 3]); };
	auto gz = [&](int i) { return double(grad[int64_t(i) * 3 + 1]); };
	auto ny = [&](int i) { return double(grad[int64_t(i) * 3 + 2]); };
	auto s = [&](int i) { return double(steep[i]); };
	for (int z = r.y0; z < r.y1; z++) {
		const int row = z * width;
		const int za = std::max(z - 1, 0), zb = std::min(z + 1, zmax);
		const int above = za * width, below = zb * width;
		const double inv_dz = 1.0 / ((zb - za) * sz);
		for (int x = r.x0; x < r.x1; x++) {
			const int xa = std::max(x - 1, 0), xb = std::min(x + 1, xmax);
			const int i = row + x;
			double div = (gx(row + xa) * ny(row + xa) - gx(row + xb) * ny(row + xb)) / ((xb - xa) * sx);
			div += (gz(above + x) * ny(above + x) - gz(below + x) * ny(below + x)) * inv_dz;
			double soft = 4.0 * s(i);
			soft += 2.0 * (s(row + xa) + s(row + xb) + s(above + x) + s(below + x));
			soft += s(above + xa) + s(above + xb) + s(below + xa) + s(below + xb);
			uint8_t *o = texels + int64_t(i) * 8;
			put_half(o, gx(i));
			put_half(o + 2, gz(i));
			put_half(o + 4, div);
			put_half(o + 6, soft / 16.0);
		}
	}
}

// TerrainRules.sample_fields over `r` (ttscatter::rule_fields, the native port the game calls),
// reading H2 at stride 2.
void rule_fields_block(const PaintedPlan &p, const PaintedIn &in, const Rect &r, float *fields) {
	if (r.empty()) {
		return;
	}
	ttscatter::FieldsInput fi;
	fi.heights = in.H2;
	fi.columns = p.w;
	fi.rows = p.h;
	fi.pitch = int64_t(2) * in.pitch;
	fi.stride = 2;
	fi.step_x = double(p.step_x);
	fi.step_y = double(p.step_z);
	fi.r = p.rule_r;
	fi.start_cos = p.start_cos;
	fi.end_cos = p.end_cos;
	const int cw = r.x1 - r.x0;
	std::vector<float> curvature(size_t(r.area())), steep(size_t(r.area()));
	ttscatter::rule_fields(fi, godot::Rect2i(r.x0, r.y0, cw, r.y1 - r.y0), curvature.data(), steep.data());
	for (int z = r.y0; z < r.y1; z++) {
		for (int x = r.x0; x < r.x1; x++) {
			const size_t k = size_t(z - r.y0) * cw + (x - r.x0);
			float *o = fields + (int64_t(z) * p.w + x) * 2;
			o[0] = curvature[k];
			o[1] = steep[k];
		}
	}
}

// PainterZoneMaps.zone_region and char_region (has_biomes false, has_surfaces true: the bridge
// writes the surface weights whole) over `r`, from the samples of `r` grown by ZONE_BLUR.
void zone_rect(const PaintedPlan &p, const PaintedIn &in, const Rect &r, uint8_t *zone, uint8_t *char_map) {
	const Rect src = r.grow(1).clip(p.w, p.h);
	const int w = src.x1 - src.x0, hgt = src.y1 - src.y0;
	if (r.empty() || w < 2 || hgt < 2) {
		return;
	}
	const bool has_wet = in.wet && in.wet->size() == size_t(p.w) * p.h * 4;
	const int surface_count = int(p.channel.size());
	const int char_count = int(p.is_char.size());
	std::vector<float> planes[5];
	for (std::vector<float> &pl : planes) {
		pl.resize(size_t(w) * hgt);
	}
	size_t j = 0;
	for (int z = src.y0; z < src.y1; z++) {
		for (int x = src.x0; x < src.x1; x++) {
			const int64_t o = (int64_t(2 * z) * in.pitch + 2 * x) * 4;
			float v[4] = { p.base[0], p.base[1], p.base[2], p.base[3] };
			double c = 0.0;
			for (int e = 0; e < 4; e++) {
				const double wt = double(in.PW[o + e]) / 255.0;
				const int at = in.PI[o + e];
				if (wt > 0.0 && at < surface_count && p.channel[at] >= 0) {
					const int ch = p.channel[at];
					const double a = v[ch];
					v[ch] = float(a + (double(p.target[at]) - a) * wt);
				}
				if (wt > 0.0 && at < char_count && p.is_char[at] == 1) {
					c = std::max(c, wt);
				}
			}
			if (has_wet) {
				const size_t i = (size_t(z) * p.w + x) * 4;
				const double shore = double(std::max((*in.wet)[i], (*in.wet)[i + 1])) / 255.0;
				if (shore > double(v[3])) {
					v[3] = float(shore);
				}
			}
			for (int ch = 0; ch < 4; ch++) {
				planes[ch][j] = v[ch];
			}
			planes[4][j] = float(c);
			j++;
		}
	}
	// A channel no sample moved off the base blurs to the base (0 or 1, which the taps keep), so
	// blurring it gives the flat value the GDScript writes for it.
	for (int ch = 0; ch < (p.char_any ? 5 : 4); ch++) {
		const std::vector<float> blurred = box3(planes[ch], w, hgt);
		for (int z = r.y0; z < r.y1; z++) {
			const int row = (z - src.y0) * w - src.x0;
			for (int x = r.x0; x < r.x1; x++) {
				const uint8_t b = byte_of(double(blurred[row + x]));
				if (ch < 4) {
					zone[(int64_t(z) * p.w + x) * 4 + ch] = b;
				} else {
					char_map[int64_t(z) * p.w + x] = b;
				}
			}
		}
	}
}

int skirt_count(const PaintedPlan &p) {
	return p.w < 2 || p.h < 2 ? 0 : 2 * (p.w - 1) + 2 * (p.h - 1);
}

int skirt_index(const PaintedPlan &p, int a, int b) {
	const int lx = p.w - 1, lz = p.h - 1;
	if (b == 0 && a < lx) {
		return a;
	}
	if (a == lx && b < lz) {
		return lx + b;
	}
	if (b == lz && a >= 1) {
		return lx + lz + (lx - a);
	}
	if (a == 0 && b >= 1) {
		return 2 * lx + lz + (lz - b);
	}
	return -1;
}

// TerrainMeshBuilder.skirt_vertex, encode_normal and encode_tangent for every ring.
void skirt_sample(const PaintedPlan &p, const PaintedIn &in, int a, int b, float *pos, int stride3, int32_t *nrm,
		int stride2) {
	using godot::Vector2;
	using godot::Vector3;
	const int lx = p.w - 1, lz = p.h - 1;
	// MapDocument.sample_to_world: sample * sample_step() - extent_m() * 0.5, in float.
	const float wx = float(a) * p.step_x - p.ext_x * 0.5f;
	const float wz = float(b) * p.step_z - p.ext_z * 0.5f;
	const Vector3 inner(wx, in.h2(a, b), wz);
	const Vector3 out(a == 0 ? -1.0f : (a == lx ? 1.0f : 0.0f), 0.0f, b == 0 ? -1.0f : (b == lz ? 1.0f : 0.0f));
	const Vector3 along = out.normalized();
	const double edge_y = double(inner.y);
	const double fall = std::max(p.fall, 1e-4);
	for (int ring = 0; ring <= SKIRT_RINGS; ring++) {
		const double distance = p.ring_d[ring];
		Vector3 point = inner + out * float(distance);
		const double t = std::clamp(distance / fall, 0.0, 1.0);
		point.y = float(edge_y * (1.0 - t * t * (3.0 - 2.0 * t)));
		const double slope = -edge_y * 6.0 * t * (1.0 - t) / fall;
		const Vector3 n = Vector3(float(-double(along.x) * slope), 1.0f, float(-double(along.z) * slope)).normalized();
		float *o = pos + int64_t(ring) * stride3;
		o[0] = point.x;
		o[1] = point.y;
		o[2] = point.z;
		const Vector2 e = n.octahedron_encode() * 65535.0f;
		Vector2 tg = Vector3(n.z, -n.x, n.y).cross(n).normalized().octahedron_encode();
		tg = (tg * Vector2(1.0f, 0.5f) + Vector2(0.0f, 0.5f)) * 65535.0f;
		int32_t *q = nrm + int64_t(ring) * stride2;
		q[0] = int32_t(uint32_t(int64_t(e.x)) | (uint32_t(int64_t(e.y)) << 16));
		q[1] = int32_t(uint32_t(int64_t(tg.x)) | (uint32_t(int64_t(tg.y)) << 16));
	}
}

} // namespace terra

// ---------------------------------------------------------------- TerraDerive's Painted API

namespace godot {

using namespace terra;

bool TerraDerive::set_painted_plan(const Dictionary &plan) {
	PaintedPlan p;
	p.on = true;
	p.w = (g.w - 1) / 2 + 1;
	p.h = (g.h - 1) / 2 + 1;
	const Vector2 step = plan.get("step", Vector2());
	const Vector2 ext = plan.get("extent", Vector2());
	p.step_x = float(step.x);
	p.step_z = float(step.y);
	p.ext_x = float(ext.x);
	p.ext_z = float(ext.y);
	p.rule_r = int(plan.get("rule_r", 6));
	if (g.w < 3 || g.h < 3 || p.rule_r < 1 || p.rule_r > RULE_R_MAX || !(step.x > 0.0f) || !(step.y > 0.0f)) {
		return false;
	}
	p.start_cos = double(plan.get("start_cos", 0.0));
	p.end_cos = double(plan.get("end_cos", 1.0));
	p.zone = bool(plan.get("zone", false));
	const PackedFloat32Array base = plan.get("base", PackedFloat32Array());
	for (int k = 0; k < 4 && k < base.size(); k++) {
		p.base[k] = base[k];
	}
	const PackedInt32Array channel = plan.get("channel", PackedInt32Array());
	const PackedFloat32Array target = plan.get("target", PackedFloat32Array());
	const PackedByteArray is_char = plan.get("char", PackedByteArray());
	for (int64_t k = 0; k < channel.size(); k++) {
		p.channel.push_back(int(channel[k]));
		p.target.push_back(k < target.size() ? target[k] : 0.0f);
	}
	for (int64_t k = 0; k < is_char.size(); k++) {
		p.is_char.push_back(is_char[k]);
		p.char_any = p.char_any || is_char[k] == 1;
	}
	p.fall = double(plan.get("skirt_fall", 1.0));
	const PackedFloat64Array rings = plan.get("skirt_rings", PackedFloat64Array());
	for (int k = 0; k <= SKIRT_RINGS; k++) {
		p.ring_d[k] = k < rings.size() ? rings[k] : 0.0;
	}
	pplan = p;
	// Kept when the grid is the same, so the next derive's diff is the real change; the maps a plan
	// leaves out are zero.
	const size_t n = size_t(p.w) * p.h;
	for (std::vector<float> *a : { &SHB, &SHS, &SHT }) {
		a->resize(n, 0.0f);
	}
	SHG.resize(n * 3, 0.0f);
	RF.resize(n * 2, 0.0f);
	SHD.resize(n * 8, 0);
	ZN.resize(n * 4, 0);
	ZC.resize(n, 0);
	if (!p.zone) {
		std::fill(ZN.begin(), ZN.end(), 0);
	}
	if (!p.zone || !p.char_any) {
		std::fill(ZC.begin(), ZC.end(), 0);
	}
	const size_t loop = size_t(skirt_count(p)) * (SKIRT_RINGS + 1);
	sk_pos.resize(loop * 3, 0.0f);
	sk_nrm.resize(loop * 2, 0);
	seeds[A_PAINTED_PLAN].add(g.all(), g);
	return true;
}

void TerraDerive::set_wet(const PackedByteArray &bytes) {
	const int dw = (g.w - 1) / 2 + 1, dh = (g.h - 1) / 2 + 1;
	const size_t n = size_t(dw) * dh * 4;
	std::vector<uint8_t> next;
	if (size_t(bytes.size()) == n) {
		next.assign(bytes.ptr(), bytes.ptr() + n);
	}
	Rect c;
	if (next.size() != wet.size()) {
		c = Rect{ 0, 0, dw, dh };
	} else if (!next.empty()) {
		c = Rect{ 1 << 30, 1 << 30, -(1 << 30), -(1 << 30) };
		for (int b = 0; b < dh; b++) {
			for (int a = 0; a < dw; a++) {
				const size_t i = (size_t(b) * dw + a) * 4;
				if (std::memcmp(&wet[i], &next[i], 4) != 0) {
					c = c.unite(Rect{ a, b, a + 1, b + 1 });
				}
			}
		}
	}
	wet.swap(next);
	if (!c.empty()) {
		// An input's change is the samples it reaches: the zone texels within its blur.
		seeds[A_WET].add(derive_rect(c).grow(2 * ZONE_BLUR_R), g);
	}
}

PackedByteArray TerraDerive::painted_bytes(const String &name, const Rect2i &rect) const {
	PackedByteArray out;
	int a = -1;
	for (int k = 0; k < A_COUNT; k++) {
		if (ARRAYS[k].kind == K_DOC && name == ARRAYS[k].name) {
			a = k;
		}
	}
	if (a < 0 || !pplan.on) {
		return out;
	}
	Rect r{ 0, 0, pplan.w, pplan.h };
	if (rect.size.x > 0 && rect.size.y > 0) {
		r = Rect{ rect.position.x, rect.position.y, rect.position.x + rect.size.x, rect.position.y + rect.size.y }.clip(
				pplan.w, pplan.h);
	}
	if (r.empty()) {
		return out;
	}
	const int bytes = ARRAYS[a].bytes;
	const size_t rw = size_t(r.x1 - r.x0) * bytes;
	out.resize(int64_t(r.area()) * bytes);
	const uint8_t *src = array_data_c(a);
	uint8_t *o = out.ptrw();
	for (int b = r.y0; b < r.y1; b++) {
		std::memcpy(o + size_t(b - r.y0) * rw, src + (int64_t(b) * pplan.w + r.x0) * bytes, rw);
	}
	return out;
}

Dictionary TerraDerive::painted_fields(const Rect2i &rect) const {
	Dictionary out;
	const Rect2i grid(0, 0, pplan.w, pplan.h);
	const Rect2i clipped = rect.has_area() ? rect.intersection(grid) : grid;
	PackedFloat32Array curvature, steep;
	if (pplan.on && clipped.has_area()) {
		const PackedByteArray both = painted_bytes("RF", clipped);
		const float *f = reinterpret_cast<const float *>(both.ptr());
		const int64_t n = both.size() / 8;
		curvature.resize(n);
		steep.resize(n);
		for (int64_t k = 0; k < n; k++) {
			curvature.set(k, f[k * 2]);
			steep.set(k, f[k * 2 + 1]);
		}
	}
	out["rect"] = clipped;
	out["curvature"] = curvature;
	out["steep"] = steep;
	return out;
}

Dictionary TerraDerive::painted_skirt() const {
	Dictionary out;
	PackedFloat32Array positions;
	PackedInt32Array normals;
	positions.resize(int64_t(sk_pos.size()));
	normals.resize(int64_t(sk_nrm.size()));
	if (!sk_pos.empty()) {
		std::memcpy(positions.ptrw(), sk_pos.data(), sk_pos.size() * 4);
		std::memcpy(normals.ptrw(), sk_nrm.data(), sk_nrm.size() * 4);
	}
	out["count"] = pplan.on ? skirt_count(pplan) : 0;
	out["positions"] = positions;
	out["normals"] = normals;
	return out;
}

Vector2 TerraDerive::tile_range(int64_t tile, int64_t stride) const {
	if (tile < 0 || tile >= g.ntiles() || H2.empty()) {
		return Vector2();
	}
	const int i0 = int(tile % g.tx) * TILE, j0 = int(tile / g.tx) * TILE, st = int(std::max<int64_t>(stride, 1));
	const int nw = (std::min(TILE + 1, g.w - i0) - 1) / st + 1, nd = (std::min(TILE + 1, g.h - j0) - 1) / st + 1;
	float lo = 1e30f, hi = -1e30f;
	for (int j = 0; j < nd; j++) {
		const float *row = H2.data() + int64_t(j0 + j * st) * g.w + i0;
		for (int i = 0; i < nw; i++) {
			lo = std::min(lo, row[i * st]);
			hi = std::max(hi, row[i * st]);
		}
	}
	return Vector2(lo, hi);
}

} // namespace godot
