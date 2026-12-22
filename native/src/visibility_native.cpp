#include "visibility_native.h"
#include "visibility_core.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/color.hpp>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <vector>

namespace godot {

namespace {

inline bool finite_v2(const Vector2 &v) {
	return std::isfinite(v.x) && std::isfinite(v.y);
}

inline bool finite_v3(const Vector3 &v) {
	return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z);
}

std::vector<ttvis::Seg2d> to_segments(const PackedVector2Array &arr) {
	std::vector<ttvis::Seg2d> segs;
	const int64_t n = arr.size() / 2;
	if (n <= 0) {
		return segs;
	}
	const Vector2 *ptr = arr.ptr();
	if (ptr == nullptr) {
		return segs;
	}
	segs.reserve(static_cast<size_t>(n));
	for (int64_t i = 0; i < n; ++i) {
		const Vector2 &a = ptr[i * 2];
		const Vector2 &b = ptr[i * 2 + 1];
		if (!finite_v2(a) || !finite_v2(b)) {
			continue;
		}
		segs.push_back({ { a.x, a.y }, { b.x, b.y } });
	}
	return segs;
}

std::vector<ttvis::Vec2d> to_poly(const PackedVector2Array &arr) {
	std::vector<ttvis::Vec2d> out;
	const int64_t n = arr.size();
	if (n <= 0) {
		return out;
	}
	const Vector2 *ptr = arr.ptr();
	if (ptr == nullptr) {
		return out;
	}
	out.reserve(static_cast<size_t>(n));
	for (int64_t i = 0; i < n; ++i) {
		if (!finite_v2(ptr[i])) {
			return {};
		}
		out.push_back({ ptr[i].x, ptr[i].y });
	}
	return out;
}

PackedVector2Array from_poly(const std::vector<ttvis::Vec2d> &poly) {
	PackedVector2Array out;
	if (poly.empty()) {
		return out;
	}
	out.resize(static_cast<int64_t>(poly.size()));
	Vector2 *ptr = out.ptrw();
	if (ptr == nullptr) {
		return PackedVector2Array();
	}
	for (size_t i = 0; i < poly.size(); ++i) {
		ptr[i] = Vector2(static_cast<float>(poly[i].x), static_cast<float>(poly[i].y));
	}
	return out;
}

} // namespace

void TTVisibilityNative::_bind_methods() {
	ClassDB::bind_method(D_METHOD("version"), &TTVisibilityNative::version);
	ClassDB::bind_method(
			D_METHOD("visibility_polygon_2d", "origin", "max_radius", "segments"),
			&TTVisibilityNative::visibility_polygon_2d);
	ClassDB::bind_method(
			D_METHOD("test_los_2d", "origin", "target", "segments"),
			&TTVisibilityNative::test_los_2d);
	ClassDB::bind_method(
			D_METHOD("point_in_polygon_2d", "point", "polygon", "include_boundary"),
			&TTVisibilityNative::point_in_polygon_2d, DEFVAL(true));
	ClassDB::bind_method(
			D_METHOD("test_los_3d", "eye", "target", "wall_quads", "slabs"),
			&TTVisibilityNative::test_los_3d);
	ClassDB::bind_method(
			D_METHOD("project_opening_visibility_2d", "eye", "slab_y", "target_y", "max_radius",
					"upper_vis_poly", "openings", "lower_segments"),
			&TTVisibilityNative::project_opening_visibility_2d);
	ClassDB::bind_method(
			D_METHOD("raster_light_pools_rect", "grid_size", "origin", "texel_m", "dirty_rect",
					"lights", "segments", "interior_mask", "rgba_in", "wall_soft_m", "near_m",
					"outlines"),
			&TTVisibilityNative::raster_light_pools_rect, DEFVAL(0.2f), DEFVAL(0.2f),
			DEFVAL(Array()));
	ClassDB::bind_method(
			D_METHOD("raster_polygons_bitset", "grid_size", "origin", "extent", "polygons",
					"bitset_in"),
			&TTVisibilityNative::raster_polygons_bitset);
}

String TTVisibilityNative::version() const {
	return String("ttvis 2 sweep2d los3d lightpool outlines bitset");
}

PackedVector2Array TTVisibilityNative::visibility_polygon_2d(
		const Vector2 &origin, float max_radius, const PackedVector2Array &segments) const {
	if (!finite_v2(origin) || !std::isfinite(max_radius) || max_radius <= 1e-6f) {
		return PackedVector2Array();
	}
	const std::vector<ttvis::Seg2d> segs = to_segments(segments);
	const std::vector<ttvis::Vec2d> poly = ttvis::compute_visibility_polygon_2d(
			{ origin.x, origin.y }, static_cast<double>(max_radius), segs);
	return from_poly(poly);
}

bool TTVisibilityNative::test_los_2d(
		const Vector2 &origin, const Vector2 &target, const PackedVector2Array &segments) const {
	if (!finite_v2(origin) || !finite_v2(target)) {
		return false;
	}
	const std::vector<ttvis::Seg2d> segs = to_segments(segments);
	return ttvis::test_los_2d({ origin.x, origin.y }, { target.x, target.y }, segs);
}

bool TTVisibilityNative::point_in_polygon_2d(
		const Vector2 &point, const PackedVector2Array &polygon, bool include_boundary) const {
	if (!finite_v2(point) || polygon.size() < 3) {
		return false;
	}
	const std::vector<ttvis::Vec2d> poly = to_poly(polygon);
	return ttvis::point_in_polygon_2d({ point.x, point.y }, poly, include_boundary);
}

Dictionary TTVisibilityNative::test_los_3d(const Vector3 &eye, const Vector3 &target,
		const PackedFloat32Array &wall_quads, const Array &slabs) const {
	Dictionary out;
	if (!finite_v3(eye) || !finite_v3(target)) {
		out["visible"] = false;
		out["hit_t"] = 0.0f;
		out["hit_point"] = finite_v3(eye) ? eye : Vector3();
		out["hit_kind"] = static_cast<int32_t>(ttvis::HIT_NONE);
		out["hit_id"] = -1;
		return out;
	}

	std::vector<ttvis::WallQuad3d> walls;
	const int64_t nw = wall_quads.size() / 7;
	if (nw > 0 && wall_quads.ptr() != nullptr) {
		walls.reserve(static_cast<size_t>(nw));
		const float *ptr = wall_quads.ptr();
		for (int64_t i = 0; i < nw; ++i) {
			const int64_t o = i * 7;
			const float ax = ptr[o + 0];
			const float az = ptr[o + 1];
			const float bx = ptr[o + 2];
			const float bz = ptr[o + 3];
			const float y_min = ptr[o + 4];
			const float y_max = ptr[o + 5];
			const float id_f = ptr[o + 6];
			if (!std::isfinite(ax) || !std::isfinite(az) || !std::isfinite(bx) ||
					!std::isfinite(bz) || !std::isfinite(y_min) || !std::isfinite(y_max) ||
					!std::isfinite(id_f)) {
				continue;
			}
			ttvis::WallQuad3d w;
			w.ax = ax;
			w.az = az;
			w.bx = bx;
			w.bz = bz;
			w.y_min = y_min;
			w.y_max = y_max;
			const double id_clamped = std::max(
					static_cast<double>(std::numeric_limits<int32_t>::min()),
					std::min(static_cast<double>(std::numeric_limits<int32_t>::max()),
							static_cast<double>(id_f)));
			w.id = static_cast<int32_t>(id_clamped);
			walls.push_back(w);
		}
	}

	std::vector<ttvis::FloorSlab3d> slab_vec;
	slab_vec.reserve(static_cast<size_t>(slabs.size()));
	for (int64_t i = 0; i < slabs.size(); ++i) {
		if (slabs[i].get_type() != Variant::DICTIONARY) {
			continue;
		}
		const Dictionary sd = slabs[i];
		const Variant outline_var = sd.get("outline", PackedVector2Array());
		if (outline_var.get_type() != Variant::PACKED_VECTOR2_ARRAY) {
			continue;
		}
		ttvis::FloorSlab3d s;
		s.y_slab = static_cast<double>(sd.get("y", 0.0));
		s.thickness = static_cast<double>(sd.get("thickness", 0.2));
		s.id = static_cast<int32_t>(sd.get("id", i));
		s.outline = to_poly(outline_var);
		if (s.outline.size() < 3 || !std::isfinite(s.y_slab) || !std::isfinite(s.thickness) ||
				s.thickness < 0.0) {
			continue;
		}
		const Variant ops_var = sd.get("openings", Array());
		if (ops_var.get_type() == Variant::ARRAY) {
			const Array ops = ops_var;
			s.openings.reserve(static_cast<size_t>(ops.size()));
			for (int64_t k = 0; k < ops.size(); ++k) {
				if (ops[k].get_type() != Variant::PACKED_VECTOR2_ARRAY) {
					continue;
				}
				std::vector<ttvis::Vec2d> op = to_poly(ops[k]);
				if (op.size() >= 3) {
					s.openings.push_back(std::move(op));
				}
			}
		}
		slab_vec.push_back(std::move(s));
	}

	const ttvis::LosResult3d res = ttvis::test_los_3d(
			{ eye.x, eye.y, eye.z }, { target.x, target.y, target.z }, walls, slab_vec);
	out["visible"] = res.visible;
	out["hit_t"] = static_cast<float>(res.hit_t);
	out["hit_point"] = Vector3(static_cast<float>(res.hit_point.x),
			static_cast<float>(res.hit_point.y), static_cast<float>(res.hit_point.z));
	out["hit_kind"] = res.hit_kind;
	out["hit_id"] = res.hit_id;
	return out;
}

Array TTVisibilityNative::project_opening_visibility_2d(const Vector3 &eye, float slab_y,
		float target_y, float max_radius, const PackedVector2Array &upper_vis_poly,
		const Array &openings, const PackedVector2Array &lower_segments) const {
	Array out;
	if (!finite_v3(eye) || !std::isfinite(slab_y) || !std::isfinite(target_y) ||
			!std::isfinite(max_radius) || max_radius <= 1e-6f || upper_vis_poly.size() < 3) {
		return out;
	}
	const std::vector<ttvis::Vec2d> uvis = to_poly(upper_vis_poly);
	if (uvis.size() < 3) {
		return out;
	}
	std::vector<std::vector<ttvis::Vec2d>> ops;
	ops.reserve(static_cast<size_t>(openings.size()));
	for (int64_t i = 0; i < openings.size(); ++i) {
		if (openings[i].get_type() != Variant::PACKED_VECTOR2_ARRAY) {
			continue;
		}
		std::vector<ttvis::Vec2d> op = to_poly(openings[i]);
		if (op.size() >= 3) {
			ops.push_back(std::move(op));
		}
	}
	if (ops.empty()) {
		return out;
	}
	const std::vector<ttvis::Seg2d> lsegs = to_segments(lower_segments);
	const std::vector<std::vector<ttvis::Vec2d>> pieces =
			ttvis::project_opening_visibility_2d({ eye.x, eye.y, eye.z },
					static_cast<double>(slab_y), static_cast<double>(target_y),
					static_cast<double>(max_radius), uvis, ops, lsegs);
	for (const auto &p : pieces) {
		out.append(from_poly(p));
	}
	return out;
}

PackedByteArray TTVisibilityNative::raster_light_pools_rect(const Vector2i &grid_size,
		const Vector2 &origin, float texel_m, const Rect2i &dirty_rect, const Array &lights,
		const PackedVector2Array &segments, const PackedByteArray &interior_mask,
		const PackedByteArray &rgba_in, float wall_soft_m, float near_m,
		const Array &outlines) const {
	const int32_t gw = grid_size.x;
	const int32_t gh = grid_size.y;
	if (gw <= 0 || gh <= 0 || !finite_v2(origin) || !std::isfinite(texel_m) || texel_m <= 0.0f) {
		return PackedByteArray();
	}
	const uint64_t total_cells = static_cast<uint64_t>(gw) * static_cast<uint64_t>(gh);
	if (total_cells == 0 || total_cells > ttvis::MAX_LIGHT_GRID_TEXELS) {
		return PackedByteArray();
	}

	const size_t byte_count = static_cast<size_t>(total_cells) * 4;
	std::vector<uint8_t> rgba(byte_count, 0);
	if (static_cast<size_t>(rgba_in.size()) == byte_count && rgba_in.ptr() != nullptr) {
		std::memcpy(rgba.data(), rgba_in.ptr(), byte_count);
	}

	std::vector<uint8_t> mask;
	if (static_cast<size_t>(interior_mask.size()) == static_cast<size_t>(total_cells) &&
			interior_mask.ptr() != nullptr) {
		mask.assign(interior_mask.ptr(), interior_mask.ptr() + interior_mask.size());
	}

	std::vector<ttvis::LightSource2d> light_vec;
	light_vec.reserve(static_cast<size_t>(lights.size()));
	for (int64_t i = 0; i < lights.size(); ++i) {
		if (lights[i].get_type() != Variant::DICTIONARY) {
			continue;
		}
		const Dictionary ld = lights[i];
		const Variant xz_var = ld.get("xz", Vector2());
		const Vector2 xz = (xz_var.get_type() == Variant::VECTOR2) ? Vector2(xz_var) : Vector2();
		const Variant col_var = ld.get("color", Color(1.0f, 0.7f, 0.35f));
		const Color col = (col_var.get_type() == Variant::COLOR)
				? Color(col_var)
				: Color(1.0f, 0.7f, 0.35f);
		ttvis::LightSource2d ls;
		ls.x = xz.x;
		ls.z = xz.y;
		ls.radius = static_cast<double>(ld.get("radius", 5.0));
		ls.r = col.r;
		ls.g = col.g;
		ls.b = col.b;
		ls.strength = static_cast<float>(ld.get("strength", 1.0));
		ls.breathe = static_cast<float>(ld.get("breathe", 0.0));
		ls.firm = static_cast<float>(ld.get("firm", 0.0));
		ls.phase = static_cast<float>(ld.get("phase", 0.0));
		ls.clip_to_interior = static_cast<bool>(ld.get("clip_to_interior", false));
		light_vec.push_back(ls);
	}

	const std::vector<ttvis::Seg2d> segs = to_segments(segments);
	std::vector<std::vector<ttvis::Vec2d>> outline_vec;
	outline_vec.reserve(static_cast<size_t>(outlines.size()));
	for (int64_t i = 0; i < outlines.size(); ++i) {
		if (outlines[i].get_type() != Variant::PACKED_VECTOR2_ARRAY) {
			continue;
		}
		std::vector<ttvis::Vec2d> poly = to_poly(outlines[i]);
		if (poly.size() >= 3) {
			outline_vec.push_back(std::move(poly));
		}
	}
	const int64_t rx0 = std::max<int64_t>(0, std::min<int64_t>(gw, dirty_rect.position.x));
	const int64_t rz0 = std::max<int64_t>(0, std::min<int64_t>(gh, dirty_rect.position.y));
	const int64_t rx1 = std::max<int64_t>(
			0, std::min<int64_t>(gw, static_cast<int64_t>(dirty_rect.position.x) + dirty_rect.size.x));
	const int64_t rz1 = std::max<int64_t>(
			0, std::min<int64_t>(gh, static_cast<int64_t>(dirty_rect.position.y) + dirty_rect.size.y));

	ttvis::raster_light_pools_rect(gw, gh, static_cast<double>(origin.x),
			static_cast<double>(origin.y), static_cast<double>(texel_m),
			static_cast<int32_t>(rx0), static_cast<int32_t>(rz0),
			static_cast<int32_t>(rx1), static_cast<int32_t>(rz1),
			light_vec, segs, mask, rgba, static_cast<double>(wall_soft_m),
			static_cast<double>(near_m), outline_vec);

	PackedByteArray out;
	out.resize(static_cast<int64_t>(byte_count));
	uint8_t *out_ptr = out.ptrw();
	if (out_ptr == nullptr) {
		return PackedByteArray();
	}
	std::memcpy(out_ptr, rgba.data(), byte_count);
	return out;
}

PackedByteArray TTVisibilityNative::raster_polygons_bitset(const Vector2i &grid_size,
		const Vector2 &origin, const Vector2 &extent, const Array &polygons,
		const PackedByteArray &bitset_in) const {
	const int32_t gw = grid_size.x;
	const int32_t gh = grid_size.y;
	if (gw <= 0 || gh <= 0 || !finite_v2(origin) || !finite_v2(extent) ||
			extent.x <= 1e-6f || extent.y <= 1e-6f) {
		return PackedByteArray();
	}
	const uint64_t total_cells = static_cast<uint64_t>(gw) * static_cast<uint64_t>(gh);
	if (total_cells == 0 || total_cells > ttvis::MAX_LIGHT_GRID_TEXELS) {
		return PackedByteArray();
	}
	const size_t byte_count = static_cast<size_t>((total_cells + 7ULL) >> 3);
	std::vector<uint8_t> bits(byte_count, 0);
	if (static_cast<size_t>(bitset_in.size()) == byte_count && bitset_in.ptr() != nullptr) {
		std::memcpy(bits.data(), bitset_in.ptr(), byte_count);
	}

	std::vector<std::vector<ttvis::Vec2d>> poly_vec;
	poly_vec.reserve(static_cast<size_t>(polygons.size()));
	for (int64_t i = 0; i < polygons.size(); ++i) {
		if (polygons[i].get_type() != Variant::PACKED_VECTOR2_ARRAY) {
			continue;
		}
		std::vector<ttvis::Vec2d> poly = to_poly(polygons[i]);
		if (poly.size() >= 3) {
			poly_vec.push_back(std::move(poly));
		}
	}

	ttvis::raster_polygons_bitset(gw, gh, static_cast<double>(origin.x),
			static_cast<double>(origin.y), static_cast<double>(extent.x),
			static_cast<double>(extent.y), poly_vec, bits);

	PackedByteArray out;
	out.resize(static_cast<int64_t>(byte_count));
	uint8_t *out_ptr = out.ptrw();
	if (out_ptr == nullptr) {
		return PackedByteArray();
	}
	std::memcpy(out_ptr, bits.data(), byte_count);
	return out;
}

} // namespace godot
