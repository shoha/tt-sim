#include "manner_native.h"

#include <cmath>
#include <cstring>
#include <string>
#include <vector>

#include <godot_cpp/core/class_db.hpp>

#include "manner_fit_core.h"

using namespace godot;

namespace {

static_assert(sizeof(Vector3) == sizeof(ttmanner::Vec3f), "Vector3 must match float32 Vec3f");
static_assert(sizeof(Color) == sizeof(ttmanner::Color4f), "Color must match float32 Color4f");

inline Vector3 to_gv(const ttmanner::Vec3f &v) {
	return Vector3(v.x, v.y, v.z);
}

inline ttmanner::Vec3f to_mv(const Vector3 &v) {
	return { v.x, v.y, v.z };
}

inline Color to_gc(const ttmanner::Color4f &c) {
	return Color(c.r, c.g, c.b, c.a);
}

inline Dictionary make_edge(const Vector3 &a, const Vector3 &b, const String &kind) {
	Dictionary e;
	e["a"] = a;
	e["b"] = b;
	e["kind"] = kind;
	return e;
}

inline Array make_typed_dict_array() {
	Array arr;
	arr.set_typed(Variant::DICTIONARY, StringName(), Variant());
	return arr;
}

/// Exact port of ProcgenManner.kind_of(path, material).
static std::string kind_of_utf8(const std::string &path, const std::string &material) {
	size_t slash = path.rfind('/');
	std::string last = (slash == std::string::npos) ? path : path.substr(slash + 1);
	auto begins_with = [](const std::string &s, const char *p) -> bool {
		size_t n = std::strlen(p);
		return s.size() >= n && s.compare(0, n, p) == 0;
	};
	auto has_segment = [](const std::string &s, const char *seg) -> bool {
		size_t slen = std::strlen(seg);
		size_t pos = 0;
		while (pos <= s.size()) {
			size_t next = s.find('/', pos);
			size_t len = (next == std::string::npos) ? (s.size() - pos) : (next - pos);
			if (len == slen && s.compare(pos, len, seg) == 0) {
				return true;
			}
			if (next == std::string::npos) {
				break;
			}
			pos = next + 1;
		}
		return false;
	};
	if (material == "glass") {
		if (begins_with(last, "pane")) {
			return "pane";
		}
		return begins_with(last, "muntin") ? "muntin" : "glass";
	}
	if (path.find("leaf") != std::string::npos && has_segment(path, "leaf")) {
		if (last == "leaf") {
			return "door_leaf";
		}
		return last == "handle" ? "door_handle" : "door_panel";
	}
	if (path.find("case") != std::string::npos && has_segment(path, "case")) {
		return "door_case";
	}
	if (begins_with(last, "shutter")) {
		return "shutter";
	}
	if (begins_with(last, "sill")) {
		return "sill";
	}
	if (begins_with(path, "frame/")) {
		return "beam";
	}
	if (last == "head" || last == "jamb0" || last == "jamb1" || last == "lintel" ||
			(path.find("frame") != std::string::npos && has_segment(path, "frame"))) {
		return "frame";
	}
	if (path.find("chimney") != std::string::npos) {
		return "chimney";
	}
	if (begins_with(last, "step")) {
		return "step";
	}
	// last.rstrip("0123456789") == "roof"
	size_t end = last.size();
	while (end > 0 && last[end - 1] >= '0' && last[end - 1] <= '9') {
		--end;
	}
	if (end == 4 && last.compare(0, 4, "roof") == 0) {
		return "roof_part";
	}
	return "block";
}

/// Exact port of ProcgenManner.slot_of(kind, material).
static const char *slot_of_utf8(const std::string &kind, const std::string &material) {
	if (kind == "pane" || kind == "muntin" || kind == "glass") {
		return "glass";
	}
	if (kind == "roof_part" || kind == "roof_flat" || kind == "roof_round" ||
			kind == "roof_profile" || kind == "ridge") {
		return "roof";
	}
	if (kind == "door_handle") {
		return "metal";
	}
	if (kind == "shutter" || kind == "sill" || kind == "frame" || kind == "beam") {
		return "trim";
	}
	auto mat_slot = [&](const char *fallback) -> const char * {
		if (material == "plaster" || material == "adobe" || material == "brick" ||
				material == "log" || material == "boards") {
			return "wall";
		}
		if (material == "thatch" || material == "tile" || material == "slate" ||
				material == "shingle" || material == "turf") {
			return "roof";
		}
		if (material == "wood") {
			return "trim";
		}
		if (material == "stone" || material == "masonry") {
			return "stone";
		}
		if (material == "glass") {
			return "glass";
		}
		if (material == "metal") {
			return "metal";
		}
		return fallback;
	};
	if (kind == "gable_end") {
		return mat_slot("wall");
	}
	if (kind.size() >= 5 && kind.compare(0, 5, "door_") == 0) {
		return "door";
	}
	return mat_slot("trim");
}

static Variant flush_variant(const Variant &item);

static Array flush_array_impl(const Array &source) {
	Array list;
	int64_t n = source.size();
	list.resize(n);
	for (int64_t i = 0; i < n; ++i) {
		list[i] = flush_variant(source[i]);
	}
	return list;
}

static Dictionary flush_dict_impl(const Dictionary &source) {
	Dictionary table;
	Array keys = source.keys();
	int64_t n = keys.size();
	for (int64_t i = 0; i < n; ++i) {
		Variant key = keys[i];
		table[key] = flush_variant(source[key]);
	}
	return table;
}

static Variant flush_variant(const Variant &item) {
	Variant::Type kind = item.get_type();
	if (kind == Variant::FLOAT) {
		double v = (double)item;
		return std::fabs(v) < ttmanner::FLUSH_BELOW ? Variant(0.0) : item;
	}
	if (kind == Variant::VECTOR3) {
		Vector3 v = (Vector3)item;
		return Vector3(
				std::fabs((double)v.x) < ttmanner::FLUSH_BELOW ? 0.0f : v.x,
				std::fabs((double)v.y) < ttmanner::FLUSH_BELOW ? 0.0f : v.y,
				std::fabs((double)v.z) < ttmanner::FLUSH_BELOW ? 0.0f : v.z);
	}
	if (kind == Variant::ARRAY) {
		return flush_array_impl((Array)item);
	}
	if (kind == Variant::DICTIONARY) {
		return flush_dict_impl((Dictionary)item);
	}
	return item;
}

} // namespace

void TTMannerNative::_bind_methods() {
	ClassDB::bind_method(D_METHOD("version"), &TTMannerNative::version);
	ClassDB::bind_method(D_METHOD("fit_one", "vertices", "normals", "ranges_flat"), &TTMannerNative::fit_one);
	ClassDB::bind_method(
			D_METHOD("fit_batch",
					"surfaces_verts", "surfaces_norms", "surfaces_cols", "surfaces_kinds",
					"piece_ids", "piece_surface_idx", "piece_range_offsets", "ranges_flat",
					"piece_has_hinge", "piece_hinge_at",
					"face_origins", "face_alongs", "face_outs", "face_lengths",
					"has_layout", "half_thickness", "floor_level", "eave_level"),
			&TTMannerNative::fit_batch);
	ClassDB::bind_method(D_METHOD("flush_array", "items"), &TTMannerNative::flush_array);
	ClassDB::bind_method(D_METHOD("flush_vectors", "points"), &TTMannerNative::flush_vectors);
}

String TTMannerNative::version() const {
	return String("ttmanner 1 fit_batch flush");
}

Dictionary TTMannerNative::fit_one(
		const PackedVector3Array &vertices,
		const PackedVector3Array &normals,
		const PackedInt32Array &ranges_flat) const {
	Dictionary out;
	int32_t rc = (int32_t)(ranges_flat.size() / 2);
	if (rc <= 0 || vertices.is_empty()) {
		return out;
	}
	std::vector<ttmanner::Range> ranges((size_t)rc);
	const int32_t *rp = ranges_flat.ptr();
	for (int32_t i = 0; i < rc; ++i) {
		ranges[(size_t)i] = { rp[i * 2], rp[i * 2 + 1] };
	}
	ttmanner::FitResult r = ttmanner::fit_piece(
			reinterpret_cast<const ttmanner::Vec3f *>(vertices.ptr()),
			(int32_t)vertices.size(),
			reinterpret_cast<const ttmanner::Vec3f *>(normals.ptr()),
			(int32_t)normals.size(),
			ranges.data(),
			rc);
	if (!r.valid) {
		return out;
	}
	out["origin"] = to_gv(r.origin);
	out["u"] = to_gv(r.u);
	out["v"] = to_gv(r.v);
	out["n"] = to_gv(r.n);
	out["u_len"] = r.u_len;
	out["v_len"] = r.v_len;
	out["thickness"] = r.thickness;
	out["centre"] = to_gv(r.centre);
	return out;
}

Array TTMannerNative::fit_batch(
		const Array &surfaces_verts,
		const Array &surfaces_norms,
		const Array &surfaces_cols,
		const PackedStringArray &surfaces_kinds,
		const PackedStringArray &piece_ids,
		const PackedInt32Array &piece_surface_idx,
		const PackedInt32Array &piece_range_offsets,
		const PackedInt32Array &ranges_flat,
		const PackedInt32Array &piece_has_hinge,
		const PackedVector3Array &piece_hinge_at,
		const PackedVector3Array &face_origins,
		const PackedVector3Array &face_alongs,
		const PackedVector3Array &face_outs,
		const PackedFloat64Array &face_lengths,
		bool has_layout,
		double half_thickness,
		double floor_level,
		double eave_level) const {
	Array out = make_typed_dict_array();
	int32_t s_count = (int32_t)surfaces_verts.size();
	int32_t p_count = (int32_t)piece_ids.size();
	int32_t f_count = has_layout ? (int32_t)face_lengths.size() : 0;
	int32_t total_ranges = (int32_t)(ranges_flat.size() / 2);

	// Validate all parallel array bounds before dereferencing any raw pointers.
	if (surfaces_norms.size() < s_count || surfaces_cols.size() < s_count ||
			surfaces_kinds.size() < s_count) {
		return out;
	}
	if (has_layout && (face_origins.size() < f_count || face_alongs.size() < f_count ||
							  face_outs.size() < f_count)) {
		return out;
	}
	if (piece_surface_idx.size() < p_count || piece_range_offsets.size() < p_count + 1 ||
			piece_has_hinge.size() < p_count || piece_hinge_at.size() < p_count) {
		return out;
	}
	const int32_t *ps = piece_surface_idx.ptr();
	const int32_t *po = piece_range_offsets.ptr();
	for (int32_t pi = 0; pi < p_count; ++pi) {
		int32_t si = ps[pi];
		int32_t r0 = po[pi];
		int32_t r1 = po[pi + 1];
		if (si < 0 || si >= s_count || r0 < 0 || r1 < r0 || r1 > total_ranges) {
			return out;
		}
	}

	std::vector<PackedVector3Array> sv((size_t)s_count);
	std::vector<PackedVector3Array> sn((size_t)s_count);
	std::vector<PackedColorArray> sc((size_t)s_count);
	std::vector<std::string> sk((size_t)s_count);
	for (int32_t i = 0; i < s_count; ++i) {
		sv[(size_t)i] = (PackedVector3Array)surfaces_verts[i];
		sn[(size_t)i] = (PackedVector3Array)surfaces_norms[i];
		sc[(size_t)i] = (PackedColorArray)surfaces_cols[i];
		sk[(size_t)i] = std::string(surfaces_kinds[i].utf8().get_data());
	}

	std::vector<ttmanner::WallFace> faces((size_t)f_count);
	if (f_count > 0) {
		const Vector3 *fo = face_origins.ptr();
		const Vector3 *fa = face_alongs.ptr();
		const Vector3 *fn = face_outs.ptr();
		const double *fl = face_lengths.ptr();
		for (int32_t i = 0; i < f_count; ++i) {
			faces[(size_t)i] = { to_mv(fo[i]), to_mv(fa[i]), to_mv(fn[i]), fl[i] };
		}
	}

	const int32_t *rf = ranges_flat.ptr();
	std::vector<ttmanner::Range> all_ranges((size_t)total_ranges);
	for (int32_t i = 0; i < total_ranges; ++i) {
		all_ranges[(size_t)i] = { rf[i * 2], rf[i * 2 + 1] };
	}

	const String k_opening("opening");
	const String k_hinge("hinge");
	const String k_u0("u0");
	const String k_u1("u1");

	const int32_t *ph = piece_has_hinge.ptr();
	const Vector3 *pa = piece_hinge_at.ptr();

	for (int32_t pi = 0; pi < p_count; ++pi) {
		int32_t si = ps[pi];
		int32_t r0 = po[pi];
		int32_t r1 = po[pi + 1];
		int32_t rc = r1 - r0;
		const ttmanner::Range *rp = rc > 0 ? (all_ranges.data() + r0) : nullptr;
		const PackedVector3Array &verts = sv[(size_t)si];
		const PackedVector3Array &norms = sn[(size_t)si];
		const PackedColorArray &cols = sc[(size_t)si];
		const std::string &mat = sk[(size_t)si];

		Dictionary piece;
		String id = piece_ids[pi];
		std::string id_s(id.utf8().get_data());
		piece["id"] = id;

		ttmanner::FitResult r = ttmanner::fit_piece(
				reinterpret_cast<const ttmanner::Vec3f *>(verts.ptr()),
				(int32_t)verts.size(),
				reinterpret_cast<const ttmanner::Vec3f *>(norms.ptr()),
				(int32_t)norms.size(),
				rp,
				rc);
		if (r.valid) {
			piece["origin"] = to_gv(r.origin);
			piece["u"] = to_gv(r.u);
			piece["v"] = to_gv(r.v);
			piece["n"] = to_gv(r.n);
			piece["u_len"] = r.u_len;
			piece["v_len"] = r.v_len;
			piece["thickness"] = r.thickness;
			piece["centre"] = to_gv(r.centre);
		}

		piece["material"] = surfaces_kinds[si];
		std::string kind_s = kind_of_utf8(id_s, mat);
		String kind(kind_s.c_str());
		piece["kind"] = kind;
		size_t slash = id_s.rfind('/');
		std::string part_s = (slash == std::string::npos) ? id_s : id_s.substr(slash + 1);
		piece["part"] = String(part_s.c_str());
		piece["slot"] = String(slot_of_utf8(kind_s, mat));

		ttmanner::Color4f baked = ttmanner::mean_colour(
				reinterpret_cast<const ttmanner::Color4f *>(cols.ptr()),
				(int32_t)cols.size(),
				rp,
				rc);
		piece["baked"] = to_gc(baked);

		bool has_edges = false;
		Array edges;
		if ((kind_s == "pane" || kind_s == "door_leaf") && r.valid) {
			edges = make_typed_dict_array();
			Vector3 o = to_gv(r.origin);
			Vector3 uv = to_gv(r.u) * (float)r.u_len;
			Vector3 vv = to_gv(r.v) * (float)r.v_len;
			edges.append(make_edge(o, o + uv, k_opening));
			edges.append(make_edge(o + uv, o + uv + vv, k_opening));
			edges.append(make_edge(o + uv + vv, o + vv, k_opening));
			edges.append(make_edge(o + vv, o, k_opening));
			piece["edges"] = edges;
			has_edges = true;
		}
		if (ph[pi] != 0 && r.valid) {
			Vector3 o = to_gv(r.origin);
			Vector3 uv = to_gv(r.u);
			Vector3 vv = to_gv(r.v);
			bool at_start = (double)(pa[pi] - o).dot(uv) < r.u_len * 0.5;
			Vector3 foot = at_start ? o : (o + uv * (float)r.u_len);
			piece["hinge_side"] = at_start ? k_u0 : k_u1;
			if (!has_edges) {
				edges = Array();
			}
			edges.append(make_edge(foot, foot + vv * (float)r.v_len, k_hinge));
			piece["edges"] = edges;
		}

		if (has_layout && r.valid) {
			ttmanner::StandOffResult so = ttmanner::stand_off(
					r.centre,
					reinterpret_cast<const ttmanner::Vec3f *>(verts.ptr()),
					(int32_t)verts.size(),
					rp,
					rc,
					faces.data(),
					f_count,
					half_thickness,
					floor_level,
					eave_level);
			if (so.hit) {
				piece["side"] = (int64_t)so.side;
				piece["proud"] = so.proud;
				piece["back"] = so.back;
			}
		}

		out.append(piece);
	}
	return out;
}

Array TTMannerNative::flush_array(const Array &items) const {
	Array out = make_typed_dict_array();
	int64_t n = items.size();
	for (int64_t i = 0; i < n; ++i) {
		out.append(flush_dict_impl((Dictionary)items[i]));
	}
	return out;
}

PackedVector3Array TTMannerNative::flush_vectors(const PackedVector3Array &points) const {
	int64_t n = points.size();
	const Vector3 *src = points.ptr();
	bool changed = false;
	for (int64_t i = 0; i < n; ++i) {
		const Vector3 &p = src[i];
		if ((p.x != 0.0f && std::fabs((double)p.x) < ttmanner::FLUSH_BELOW) || (p.x == 0.0f && std::signbit(p.x)) ||
				(p.y != 0.0f && std::fabs((double)p.y) < ttmanner::FLUSH_BELOW) || (p.y == 0.0f && std::signbit(p.y)) ||
				(p.z != 0.0f && std::fabs((double)p.z) < ttmanner::FLUSH_BELOW) || (p.z == 0.0f && std::signbit(p.z))) {
			changed = true;
			break;
		}
	}
	if (!changed) {
		return points;
	}
	PackedVector3Array out;
	out.resize(n);
	Vector3 *dst = out.ptrw();
	for (int64_t i = 0; i < n; ++i) {
		const Vector3 &p = src[i];
		dst[i] = Vector3(
				std::fabs((double)p.x) < ttmanner::FLUSH_BELOW ? 0.0f : p.x,
				std::fabs((double)p.y) < ttmanner::FLUSH_BELOW ? 0.0f : p.y,
				std::fabs((double)p.z) < ttmanner::FLUSH_BELOW ? 0.0f : p.z);
	}
	return out;
}
