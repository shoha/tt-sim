// The bridge's native half (card terraform-p2-bridge; docs/systems/terraform.md "The bridge"): the
// derived ground H2 read at the map document's samples, which are every second derive sample
// (i = 2a, j = 2b). TerraBridge (utils/terraform/terra_bridge.gd) writes the result into
// MapDocument.heights, so today's chunks, collision, skirt and scatter build from the derive.
// doc_heights_diff only reads the document; write_doc (card terraform-p3-held) writes a document
// array in place through the Variant's own packed array, as GDScript's indexed writes do.
#include <cmath>
#include <cstring>

#include <godot_cpp/variant/variant_internal.hpp>

#include "terra_derive.h"

namespace godot {

using namespace terra;

/// The document's sample count per axis for the derive's grid (2 (n - 1) + 1 derive samples).
static int doc_samples(int derive_samples) {
	return (derive_samples - 1) / 2 + 1;
}

PackedFloat32Array TerraDerive::doc_heights() const {
	const int dw = doc_samples(g.w), dh = doc_samples(g.h);
	PackedFloat32Array out;
	if (H2.empty()) {
		return out;
	}
	out.resize(int64_t(dw) * dh);
	float *o = out.ptrw();
	for (int b = 0; b < dh; b++) {
		const float *row = H2.data() + int64_t(2 * b) * g.w;
		for (int a = 0; a < dw; a++) {
			o[int64_t(b) * dw + a] = row[2 * a];
		}
	}
	return out;
}

Dictionary TerraDerive::doc_heights_diff(const PackedFloat32Array &heights, int64_t doc_w, const Rect2i &rect) const {
	const int dw = doc_samples(g.w), dh = doc_samples(g.h);
	Dictionary out;
	out["rect"] = Rect2i();
	out["values"] = PackedFloat32Array();
	if (H2.empty() || doc_w != dw || heights.size() != int64_t(dw) * dh) {
		out["error"] = "the heights are not this derive's document grid";
		return out;
	}
	const int a0 = std::max(rect.position.x, 0), b0 = std::max(rect.position.y, 0);
	const int a1 = std::min(rect.position.x + rect.size.x, dw), b1 = std::min(rect.position.y + rect.size.y, dh);
	const float *doc = heights.ptr();
	// The tight rect of samples whose bits differ (memcmp: -0 and +0 differ, as the stages' diff).
	int x0 = a1, y0 = b1, x1 = a0, y1 = b0;
	for (int b = b0; b < b1; b++) {
		const float *row = H2.data() + int64_t(2 * b) * g.w;
		const float *drow = doc + int64_t(b) * dw;
		for (int a = a0; a < a1; a++) {
			if (std::memcmp(&row[2 * a], &drow[a], sizeof(float)) != 0) {
				x0 = std::min(x0, a);
				x1 = std::max(x1, a + 1);
				y0 = std::min(y0, b);
				y1 = std::max(y1, b + 1);
			}
		}
	}
	if (x1 <= x0 || y1 <= y0) {
		return out;
	}
	PackedFloat32Array values;
	values.resize(int64_t(x1 - x0) * (y1 - y0));
	float *v = values.ptrw();
	for (int b = y0; b < y1; b++) {
		const float *row = H2.data() + int64_t(2 * b) * g.w;
		for (int a = x0; a < x1; a++) {
			*v++ = row[2 * a];
		}
	}
	out["rect"] = Rect2i(x0, y0, x1 - x0, y1 - y0);
	out["values"] = values;
	return out;
}

Rect2i TerraDerive::write_doc(const String &name, const Rect2i &rect, const Variant &target) const {
	const int dw = doc_samples(g.w), dh = doc_samples(g.h);
	const uint8_t *src = nullptr;
	int bytes = 0;
	// Source sample (a, b)'s bytes: H2 (or the water level WL, card terraform-p3-water: the painted
	// water's diff) at the even derive samples, a Painted array at its own.
	int64_t pitch = 0, scale = 1;
	const bool level = name == "H2" || name == "WL";
	if (level) {
		const std::vector<float> &plane = name == "H2" ? H2 : WL;
		if (plane.empty() || target.get_type() != Variant::PACKED_FLOAT32_ARRAY) {
			return Rect2i();
		}
		src = reinterpret_cast<const uint8_t *>(plane.data());
		bytes = 4;
		pitch = g.w;
		scale = 2;
	} else {
		const CharString n = name.utf8();
		for (int a = 0; a < A_COUNT; a++) {
			if (ARRAYS[a].kind == K_DOC && std::strcmp(ARRAYS[a].name, n.get_data()) == 0) {
				src = array_data_c(a);
				bytes = ARRAYS[a].bytes;
			}
		}
		if (src == nullptr || !pplan.on || target.get_type() != Variant::PACKED_BYTE_ARRAY) {
			return Rect2i();
		}
		pitch = pplan.w;
	}
	// The target's own array inside the Variant (shared, as GDScript shares it), not a copy.
	Variant *v = const_cast<Variant *>(&target);
	const int64_t want = int64_t(dw) * dh * bytes;
	int64_t size = 0;
	uint8_t *(*writable)(Variant *) = nullptr;
	const uint8_t *dst = nullptr;
	if (bytes == 4 && level) {
		PackedFloat32Array *arr = VariantInternal::get_float32_array(v);
		size = arr->size() * 4;
		dst = size > 0 ? reinterpret_cast<const uint8_t *>(arr->ptr()) : nullptr;
		writable = [](Variant *p) { return reinterpret_cast<uint8_t *>(VariantInternal::get_float32_array(p)->ptrw()); };
	} else {
		PackedByteArray *arr = VariantInternal::get_byte_array(v);
		size = arr->size();
		dst = size > 0 ? arr->ptr() : nullptr;
		writable = [](Variant *p) { return VariantInternal::get_byte_array(p)->ptrw(); };
	}
	if (size != want || dst == nullptr) {
		return Rect2i();
	}
	int a0 = 0, b0 = 0, a1 = dw, b1 = dh;
	if (rect.size.x > 0 && rect.size.y > 0) {
		a0 = std::max(rect.position.x, 0);
		b0 = std::max(rect.position.y, 0);
		a1 = std::min(rect.position.x + rect.size.x, dw);
		b1 = std::min(rect.position.y + rect.size.y, dh);
	}
	auto at = [&](int a, int b) { return src + (int64_t(scale * b) * pitch + int64_t(scale) * a) * bytes; };
	// The tight rect whose bits differ (memcmp: -0 and +0 differ, as the stages' diff), read only.
	int x0 = a1, y0 = b1, x1 = a0, y1 = b0;
	for (int b = b0; b < b1; b++) {
		for (int a = a0; a < a1; a++) {
			if (std::memcmp(at(a, b), dst + (int64_t(b) * dw + a) * bytes, bytes) != 0) {
				x0 = std::min(x0, a);
				x1 = std::max(x1, a + 1);
				y0 = std::min(y0, b);
				y1 = std::max(y1, b + 1);
			}
		}
	}
	if (x1 <= x0 || y1 <= y0) {
		return Rect2i();
	}
	// Writable only now: a shared buffer is copied (copy on write) only when something changes.
	uint8_t *out = writable(v);
	for (int b = y0; b < y1; b++) {
		if (scale == 1) {
			std::memcpy(out + (int64_t(b) * dw + x0) * bytes, at(x0, b), size_t(x1 - x0) * bytes);
			continue;
		}
		for (int a = x0; a < x1; a++) {
			std::memcpy(out + (int64_t(b) * dw + a) * bytes, at(a, b), bytes);
		}
	}
	return Rect2i(x0, y0, x1 - x0, y1 - y0);
}

Rect2i TerraDerive::doc_moved(
		const Rect2i &rect, int64_t columns, const Variant &heights, const Variant &snapped, double eps) const {
	if (heights.get_type() != Variant::PACKED_FLOAT32_ARRAY || snapped.get_type() != Variant::PACKED_FLOAT32_ARRAY ||
			columns <= 0) {
		return Rect2i();
	}
	Variant *sv = const_cast<Variant *>(&snapped);
	const PackedFloat32Array *ha = VariantInternal::get_float32_array(const_cast<Variant *>(&heights));
	const PackedFloat32Array *sa = VariantInternal::get_float32_array(sv);
	const int64_t n = ha->size();
	if (n == 0 || sa->size() != n || n % columns != 0) {
		return Rect2i();
	}
	const int w = int(columns), h = int(n / columns);
	int a0 = 0, b0 = 0, a1 = w, b1 = h;
	if (rect.size.x > 0 && rect.size.y > 0) {
		a0 = std::max(rect.position.x, 0);
		b0 = std::max(rect.position.y, 0);
		a1 = std::min(rect.position.x + rect.size.x, w);
		b1 = std::min(rect.position.y + rect.size.y, h);
	}
	const float *hp = ha->ptr();
	const float *sp = sa->ptr();
	int x0 = a1, y0 = b1, x1 = a0, y1 = b0;
	for (int b = b0; b < b1; b++) {
		for (int a = a0; a < a1; a++) {
			const int64_t i = int64_t(b) * w + a;
			const bool moved = eps < 0.0 ? std::memcmp(hp + i, sp + i, 4) != 0 : std::abs(double(hp[i]) - double(sp[i])) > eps;
			if (moved) {
				x0 = std::min(x0, a);
				x1 = std::max(x1, a + 1);
				y0 = std::min(y0, b);
				y1 = std::max(y1, b + 1);
			}
		}
	}
	if (x1 <= x0 || y1 <= y0) {
		return Rect2i();
	}
	// Writable only now (copy on write, as write_doc).
	float *out = VariantInternal::get_float32_array(sv)->ptrw();
	for (int b = y0; b < y1; b++) {
		std::memcpy(out + int64_t(b) * w + x0, hp + int64_t(b) * w + x0, size_t(x1 - x0) * 4);
	}
	return Rect2i(x0, y0, x1 - x0, y1 - y0);
}

bool TerraDerive::set_held(bool on) {
	held = on;
	bool waiting = false;
	for (const terra::Dirty &d : deferred) {
		waiting = waiting || d.any();
	}
	return waiting;
}

void TerraDerive::set_held_ease(double ground, double water) {
	ease_ground = std::max(ground, 0.0);
	ease_water = std::max(water, 0.0);
	ease_has_last = false;
}

// The held ease over one carve tile (set_held_ease): `h1` and `wl` the tile's H1 and WL as the last
// derive left them (run_rect's snapshot, row by row over r), the arrays holding the carve's target.
// The ground moves at most ease_step_g toward its target; the water as a depth over it (a dry sample
// is depth 0, so water rises from its bed and sinks into it) at most ease_step_w, and a sample whose
// depth is 0 or less is dry (WL under H1 by the target's offset). Sets ease_left[t] when any
// sample is still short of its target.
void TerraDerive::ease_tile(const terra::Rect &r, const std::vector<uint8_t> &h1, const std::vector<uint8_t> &wl, int t) {
	const int rw = r.x1 - r.x0;
	const float *oh = reinterpret_cast<const float *>(h1.data());
	const float *ow = reinterpret_cast<const float *>(wl.data());
	bool left = false;
	for (int j = r.y0; j < r.y1; j++) {
		for (int i = r.x0; i < r.x1; i++) {
			const int64_t at = int64_t(j) * g.w + i;
			const size_t k = size_t(j - r.y0) * rw + (i - r.x0);
			const float th = H1[at], tw = WL[at];
			const float ph = oh[k], pw = ow[k];
			const float td = std::max(tw - th, 0.0f), pd = std::max(pw - ph, 0.0f);
			const float h = th > ph ? std::min(th, ph + ease_step_g) : std::max(th, ph - ease_step_g);
			const float d = td > pd ? std::min(td, pd + ease_step_w) : std::max(td, pd - ease_step_w);
			if (h == th && d == td) {
				continue; // at its target: the carve's own bits
			}
			left = true;
			H1[at] = h;
			// Dry: the target's own offset under its ground (the carve's H1 - 1, or a bank's level).
			WL[at] = d > 0.0f ? h + d : h + std::min(tw - th, 0.0f);
		}
	}
	ease_left[t] = left ? 1 : 0;
}

PackedByteArray TerraDerive::doc_surfaces(const Rect2i &rect) const {
	const int dw = doc_samples(g.w), dh = doc_samples(g.h);
	PackedByteArray out;
	if (PI.empty()) {
		return out;
	}
	int a0 = 0, b0 = 0, a1 = dw, b1 = dh;
	if (rect.size.x > 0 && rect.size.y > 0) {
		a0 = std::max(rect.position.x, 0);
		b0 = std::max(rect.position.y, 0);
		a1 = std::min(rect.position.x + rect.size.x, dw);
		b1 = std::min(rect.position.y + rect.size.y, dh);
	}
	if (a1 <= a0 || b1 <= b0) {
		return out;
	}
	const int64_t n = int64_t(a1 - a0) * (b1 - b0) * 4;
	out.resize(n * 2);
	uint8_t *o = out.ptrw();
	for (int p = 0; p < 2; p++) {
		const uint8_t *plane = p == 0 ? PI.data() : PW.data();
		for (int b = b0; b < b1; b++) {
			const uint8_t *row = plane + int64_t(2 * b) * g.w * 4;
			for (int a = a0; a < a1; a++) {
				std::memcpy(o, row + int64_t(2 * a) * 4, 4);
				o += 4;
			}
		}
	}
	return out;
}

} // namespace godot
