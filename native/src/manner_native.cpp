#include "manner_native.h"

#include <cmath>
#include <cstring>
#include <string>
#include <unordered_map>
#include <vector>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>

#include "manner_fit_core.h"
#include "manner_mesh_core.h"

using namespace godot;

namespace {

static_assert(sizeof(Vector3) == sizeof(ttmanner::Vec3f), "Vector3 must match float32 Vec3f");
static_assert(sizeof(Vector2) == sizeof(ttmanner::Vec2f), "Vector2 must match float32 Vec2f");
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
	ClassDB::bind_method(
			D_METHOD("build_mesh", "arrays", "tags", "table", "records", "opts"),
			&TTMannerNative::build_mesh);
	ClassDB::bind_method(
			D_METHOD("build_collider", "faces", "opts"),
			&TTMannerNative::build_collider);
}

String TTMannerNative::version() const {
	return String("ttmanner 2 fit_batch flush mesh_build collider");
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

namespace {

constexpr int64_t MESH_ARRAY_VERTEX = 0;
constexpr int64_t MESH_ARRAY_NORMAL = 1;
constexpr int64_t MESH_ARRAY_COLOR = 3;
constexpr int64_t MESH_ARRAY_TEX_UV = 4;
constexpr int64_t MESH_ARRAY_TEX_UV2 = 5;
constexpr int64_t MESH_ARRAY_CUSTOM0 = 6;
constexpr int64_t MESH_ARRAY_CUSTOM1 = 7;
constexpr int64_t MESH_ARRAY_INDEX = 12;
constexpr int64_t MESH_ARRAY_MAX = 13;

static int32_t kind_to_manner_code(const std::string &kind) {
	if (kind == "wall_face" || kind == "coping") {
		return ttmanner::CODE_WALL;
	}
	if (kind == "roof_slope" || kind == "roof_part" || kind == "roof_round" || kind == "roof_profile") {
		return ttmanner::CODE_ROOF;
	}
	if (kind == "roof_flat") {
		return ttmanner::CODE_FLAT;
	}
	if (kind == "gable_end") {
		return ttmanner::CODE_GABLE;
	}
	if (kind == "beam" || kind == "frame" || kind == "sill" || kind == "shutter" ||
			kind == "door_case" || kind == "chimney" || kind == "block" || kind == "step" ||
			kind == "cornice" || kind == "quoin" || kind == "parapet" || kind == "viga") {
		return ttmanner::CODE_BOX;
	}
	if (kind == "door_leaf" || kind == "door_panel") {
		return ttmanner::CODE_LEAF;
	}
	if (kind == "ridge") {
		return ttmanner::CODE_RIDGE;
	}
	return ttmanner::CODE_NONE;
}

static int32_t frame_kind_from_dict(const Dictionary &r, const std::string &kind) {
	Variant fv = r.get("frame", "");
	std::string f = std::string(String(fv).utf8().get_data());
	if (f == "cylindrical") {
		return ttmanner::FRAME_CYLINDRICAL;
	}
	if (f == "conical") {
		return ttmanner::FRAME_CONICAL;
	}
	if (f == "profile") {
		return ttmanner::FRAME_PROFILE;
	}
	if (kind == "roof_round") {
		return ttmanner::FRAME_CONICAL;
	}
	if (kind == "roof_profile") {
		return ttmanner::FRAME_PROFILE;
	}
	return ttmanner::FRAME_PLANAR;
}

static ttmanner::FieldOpts parse_field_opts(const Dictionary &opts) {
	ttmanner::FieldOpts out;
	out.amp = (double)opts.get("amp", 0.0);
	out.phase = to_mv((Vector3)opts.get("phase", Vector3()));
	out.foot = (double)opts.get("foot", 0.0);
	out.hand = (double)opts.get("hand", 0.0);
	out.has_eave = opts.has("eave");
	out.eave = out.has_eave ? (double)opts["eave"] : 0.0;
	out.center = to_mv((Vector3)opts.get("center", Vector3()));
	out.axis = to_mv((Vector3)opts.get("axis", Vector3(1.0f, 0.0f, 0.0f)));
	Vector2 half = (Vector2)opts.get("half", Vector2(1.0f, 1.0f));
	out.half = { half.x, half.y };
	out.has_top = opts.has("top");
	out.top = out.has_top ? (double)opts["top"] : ((out.has_eave ? out.eave : out.foot + 2.5) + 2.0);
	out.door_dir = to_mv((Vector3)opts.get("door_dir", Vector3()));
	out.cut = (bool)opts.get("cut", true);
	out.fringe = (bool)opts.get("fringe", true);
	return out;
}

static Array pack_surface_arrays(
		const std::vector<ttmanner::Vec3f> &pos,
		const std::vector<ttmanner::Vec3f> &nor,
		const std::vector<ttmanner::Color4f> &col,
		const std::vector<ttmanner::Vec2f> &uv,
		const std::vector<ttmanner::Vec2f> &uv2,
		const std::vector<float> &cus,
		const std::vector<float> &ledge,
		const std::vector<int32_t> &index) {
	PackedVector3Array p_pos;
	p_pos.resize((int64_t)pos.size());
	if (!pos.empty()) {
		std::memcpy(p_pos.ptrw(), pos.data(), pos.size() * sizeof(ttmanner::Vec3f));
	}
	PackedVector3Array p_nor;
	p_nor.resize((int64_t)nor.size());
	if (!nor.empty()) {
		std::memcpy(p_nor.ptrw(), nor.data(), nor.size() * sizeof(ttmanner::Vec3f));
	}
	PackedColorArray p_col;
	p_col.resize((int64_t)col.size());
	if (!col.empty()) {
		std::memcpy(p_col.ptrw(), col.data(), col.size() * sizeof(ttmanner::Color4f));
	}
	PackedVector2Array p_uv;
	p_uv.resize((int64_t)uv.size());
	if (!uv.empty()) {
		std::memcpy(p_uv.ptrw(), uv.data(), uv.size() * sizeof(ttmanner::Vec2f));
	}
	PackedVector2Array p_uv2;
	p_uv2.resize((int64_t)uv2.size());
	if (!uv2.empty()) {
		std::memcpy(p_uv2.ptrw(), uv2.data(), uv2.size() * sizeof(ttmanner::Vec2f));
	}
	PackedFloat32Array p_cus;
	p_cus.resize((int64_t)cus.size());
	if (!cus.empty()) {
		std::memcpy(p_cus.ptrw(), cus.data(), cus.size() * sizeof(float));
	}
	PackedFloat32Array p_ledge;
	p_ledge.resize((int64_t)ledge.size());
	if (!ledge.empty()) {
		std::memcpy(p_ledge.ptrw(), ledge.data(), ledge.size() * sizeof(float));
	}
	PackedInt32Array p_idx;
	p_idx.resize((int64_t)index.size());
	if (!index.empty()) {
		std::memcpy(p_idx.ptrw(), index.data(), index.size() * sizeof(int32_t));
	}

	Array arr;
	arr.resize(MESH_ARRAY_MAX);
	arr[MESH_ARRAY_VERTEX] = p_pos;
	arr[MESH_ARRAY_NORMAL] = p_nor;
	arr[MESH_ARRAY_COLOR] = p_col;
	arr[MESH_ARRAY_TEX_UV] = p_uv;
	arr[MESH_ARRAY_TEX_UV2] = p_uv2;
	arr[MESH_ARRAY_CUSTOM0] = p_cus;
	arr[MESH_ARRAY_CUSTOM1] = p_ledge;
	arr[MESH_ARRAY_INDEX] = p_idx;
	return arr;
}

} // namespace

Dictionary TTMannerNative::build_mesh(
		const Array &arrays,
		const PackedInt32Array &tags,
		const PackedStringArray &table,
		const Dictionary &records,
		const Dictionary &opts) const {
	Dictionary result;
	if (arrays.size() < MESH_ARRAY_MAX) {
		return result;
	}
	PackedVector3Array src = arrays[MESH_ARRAY_VERTEX];
	PackedVector3Array normals = arrays[MESH_ARRAY_NORMAL];
	int32_t vc = (int32_t)src.size();
	if (vc <= 0 || normals.size() < vc) {
		return result;
	}

	PackedColorArray colors;
	if (arrays[MESH_ARRAY_COLOR].get_type() == Variant::PACKED_COLOR_ARRAY) {
		colors = arrays[MESH_ARRAY_COLOR];
	}
	PackedInt32Array index;
	if (arrays[MESH_ARRAY_INDEX].get_type() == Variant::PACKED_INT32_ARRAY) {
		index = arrays[MESH_ARRAY_INDEX];
	}
	PackedVector2Array uvs;
	if (arrays[MESH_ARRAY_TEX_UV].get_type() == Variant::PACKED_VECTOR2_ARRAY) {
		uvs = arrays[MESH_ARRAY_TEX_UV];
	}
	std::vector<float> ledges;
	if (arrays[MESH_ARRAY_TEX_UV2].get_type() == Variant::PACKED_VECTOR2_ARRAY) {
		PackedVector2Array uv2_in = arrays[MESH_ARRAY_TEX_UV2];
		int32_t n2 = (int32_t)uv2_in.size();
		ledges.resize((size_t)n2);
		const Vector2 *p2 = uv2_in.ptr();
		for (int32_t k = 0; k < n2; ++k) {
			ledges[(size_t)k] = p2[k].y;
		}
	}

	Dictionary walls;
	if (opts.has("walls") && opts["walls"].get_type() == Variant::DICTIONARY) {
		walls = opts["walls"];
	}

	int32_t table_count = (int32_t)table.size();
	std::vector<int32_t> tag_to_rec((size_t)table_count, -1);
	std::unordered_map<std::string, int32_t> id_to_rec;
	std::vector<ttmanner::RecordSpec> specs;
	std::vector<ttmanner::Vec3f> profile_pts;
	std::vector<ttmanner::HoleRect> holes;
	std::vector<ttmanner::EdgeSeg> eave_edges;

	for (int32_t ti = 0; ti < table_count; ++ti) {
		String path = table[ti];
		if (!records.has(path)) {
			continue;
		}
		Variant rv = records[path];
		if (rv.get_type() != Variant::DICTIONARY) {
			continue;
		}
		Dictionary r = rv;
		std::string kind_s(String(r.get("kind", "")).utf8().get_data());
		int32_t code = kind_to_manner_code(kind_s);
		if (code == ttmanner::CODE_NONE) {
			continue;
		}
		String id_str = String(r.get("id", path));
		std::string id_utf8(id_str.utf8().get_data());
		auto it = id_to_rec.find(id_utf8);
		if (it != id_to_rec.end()) {
			tag_to_rec[(size_t)ti] = it->second;
			continue;
		}
		int32_t ri = (int32_t)specs.size();
		id_to_rec.emplace(id_utf8, ri);
		tag_to_rec[(size_t)ti] = ri;

		ttmanner::RecordSpec spec;
		spec.code = code;
		spec.frame_kind = frame_kind_from_dict(r, kind_s);
		spec.u_len = (double)r.get("u_len", 0.0);
		spec.v_len = (double)r.get("v_len", 0.0);
		Vector3 origin = (Vector3)r.get("origin", Vector3());
		Vector3 u_vec = (Vector3)r.get("u", Vector3(1, 0, 0));
		Vector3 v_vec = (Vector3)r.get("v", Vector3(0, 1, 0));
		bool has_n = r.has("n");
		Vector3 n_vec = has_n ? (Vector3)r["n"] : Vector3(0, 0, 1);
		spec.origin = to_mv(origin);
		spec.u = to_mv(u_vec);
		spec.v = to_mv(v_vec);
		spec.n = to_mv(n_vec);
		spec.has_n = has_n ? 1 : 0;
		spec.down = to_mv((Vector3)r.get("down", -v_vec));
		spec.axis_centre = to_mv((Vector3)r.get("axis_centre", origin));
		spec.angle0 = (double)r.get("angle0", 0.0);
		Vector3 base_v = (Vector3)r.get("base", origin);
		spec.base = to_mv(base_v);
		spec.apex = to_mv((Vector3)r.get("apex", base_v + Vector3(0, 1, 0)));
		spec.profile_across = to_mv((Vector3)r.get("profile_across", v_vec));
		spec.floor_num = (int32_t)(int64_t)r.get("floor", 0);
		spec.is_wall_or_gable = (kind_s == "wall_face" || kind_s == "gable_end") ? 1 : 0;
		spec.is_beam = (kind_s == "beam") ? 1 : 0;
		spec.is_frame_kind = (kind_s == "frame" || kind_s == "door_case") ? 1 : 0;
		spec.is_chimney = (kind_s == "chimney") ? 1 : 0;

		std::string mat_s(String(r.get("material", "")).utf8().get_data());
		spec.is_thatch_roof = (kind_s == "roof_slope" && mat_s == "thatch") ? 1 : 0;
		double fr = (double)r.get("fringe", 0.0);
		spec.fringe_len = fr > 0.05 ? fr : ttmanner::TOOTH_LEN_M;
		spec.fringe_seed = (uint64_t)Variant(id_str).hash();

		double code_f = (double)code;
		double acc_raw = (double)r.get("accent", 0.5);
		double acc_clamped = acc_raw < 0.0 ? 0.0 : (acc_raw > 1.0 ? 1.0 : acc_raw);
		double accent_f = acc_clamped * 0.999;
		if (kind_s == "wall_face") {
			double course = (double)r.get("log_course", r.get("course", 0.0));
			if (course <= 0.0) {
				course = (double)r.get("board_width", 0.0);
			}
			double c_clamped = course < 0.0 ? 0.0 : (course > 0.45 ? 0.45 : course);
			code_f += c_clamped;
		} else if (kind_s == "roof_slope") {
			String shape_s = String(r.get("shape", ""));
			if (shape_s.begins_with("hip") && r.has("edges") && r["edges"].get_type() == Variant::ARRAY) {
				double vl = (double)spec.v_len;
				if (vl > 0.01) {
					Array edges = r["edges"];
					for (int64_t ei = 0; ei < edges.size(); ++ei) {
						Dictionary ed = edges[ei];
						if (String(ed.get("kind", "")) == String("hip")) {
							Vector3 ea = (Vector3)ed.get("a", Vector3());
							Vector3 eb = (Vector3)ed.get("b", Vector3());
							double run = std::fabs((double)(eb - ea).dot(u_vec));
							double ratio = run / vl;
							ratio = ratio < 0.0 ? 0.0 : (ratio > 4.0 ? 4.0 : ratio);
							accent_f += std::round(ratio * 16.0);
							break;
						}
					}
				}
			}
		}
		spec.code_f = (float)code_f;
		spec.accent_f = (float)accent_f;

		if (spec.frame_kind == ttmanner::FRAME_PROFILE && r.has("profile_pts") &&
				r["profile_pts"].get_type() == Variant::ARRAY) {
			Array pts = r["profile_pts"];
			if (pts.size() >= 2) {
				spec.profile_offset = (int32_t)profile_pts.size();
				spec.profile_count = (int32_t)pts.size();
				for (int64_t pi = 0; pi < pts.size(); ++pi) {
					profile_pts.push_back(to_mv((Vector3)pts[pi]));
				}
			}
		}

		if (r.has("holes") && r["holes"].get_type() == Variant::ARRAY) {
			Array hs = r["holes"];
			if (hs.size() > 0) {
				spec.hole_offset = (int32_t)holes.size();
				spec.hole_count = (int32_t)hs.size();
				for (int64_t hi = 0; hi < hs.size(); ++hi) {
					Dictionary hd = hs[hi];
					holes.push_back({
							(float)(double)hd.get("u0", 0.0),
							(float)(double)hd.get("u1", 0.0),
							(float)(double)hd.get("v0", 0.0),
							(float)(double)hd.get("v1", 0.0),
					});
				}
			}
		}

		if (spec.is_thatch_roof && r.has("edges") && r["edges"].get_type() == Variant::ARRAY) {
			Array edges = r["edges"];
			spec.eave_offset = (int32_t)eave_edges.size();
			for (int64_t ei = 0; ei < edges.size(); ++ei) {
				Dictionary ed = edges[ei];
				if (String(ed.get("kind", "")) == String("eave")) {
					eave_edges.push_back({
							to_mv((Vector3)ed.get("a", Vector3())),
							to_mv((Vector3)ed.get("b", Vector3())),
					});
				}
			}
			spec.eave_count = (int32_t)eave_edges.size() - spec.eave_offset;
		}

		if (!walls.is_empty() && r.has("proud") && r.has("side")) {
			double proud = (double)r["proud"];
			int64_t side = (int64_t)r["side"];
			if (proud >= 0.0 && walls.has(side)) {
				double lift = ttmanner::MIN_PROUD_M - proud;
				lift = lift < 0.0 ? 0.0 : (lift > ttmanner::MIN_PROUD_M ? ttmanner::MIN_PROUD_M : lift);
				Vector3 wn = (Vector3)walls[side];
				spec.stand_off_lift = to_mv(wn * (float)lift);
			}
		}

		specs.push_back(spec);
	}

	std::vector<int32_t> vert_rec((size_t)vc, -1);
	const int32_t *tp = tags.ptr();
	int32_t t_n = (int32_t)tags.size();
	int32_t limit = vc < t_n ? vc : t_n;
	for (int32_t k = 0; k < limit; ++k) {
		int32_t t = tp[k];
		if (t >= 0 && t < table_count) {
			vert_rec[(size_t)k] = tag_to_rec[(size_t)t];
		}
	}

	ttmanner::MeshBuildInput in;
	in.vertices = reinterpret_cast<const ttmanner::Vec3f *>(src.ptr());
	in.vertex_count = vc;
	in.normals = reinterpret_cast<const ttmanner::Vec3f *>(normals.ptr());
	in.normal_count = (int32_t)normals.size();
	in.colors = colors.size() == vc ? reinterpret_cast<const ttmanner::Color4f *>(colors.ptr()) : nullptr;
	in.color_count = (int32_t)colors.size();
	in.uvs = !uvs.is_empty() ? reinterpret_cast<const ttmanner::Vec2f *>(uvs.ptr()) : nullptr;
	in.uv_count = (int32_t)uvs.size();
	in.ledges = !ledges.empty() ? ledges.data() : nullptr;
	in.ledge_count = (int32_t)ledges.size();
	in.indices = !index.is_empty() ? index.ptr() : nullptr;
	in.index_count = (int32_t)index.size();
	in.vert_record = vert_rec.data();
	in.vert_record_count = vc;
	in.records = specs.data();
	in.record_count = (int32_t)specs.size();
	in.profile_pts = profile_pts.data();
	in.profile_pt_count = (int32_t)profile_pts.size();
	in.holes = holes.data();
	in.hole_count = (int32_t)holes.size();
	in.eave_edges = eave_edges.data();
	in.eave_edge_count = (int32_t)eave_edges.size();
	in.opts = parse_field_opts(opts);

	ttmanner::MeshBuildOutput built;
	if (!ttmanner::build_manner_mesh(in, built)) {
		return result;
	}

	Array shadow = arrays.duplicate();
	PackedVector3Array p_shadow;
	p_shadow.resize((int64_t)built.shadow_pos.size());
	if (!built.shadow_pos.empty()) {
		std::memcpy(p_shadow.ptrw(), built.shadow_pos.data(), built.shadow_pos.size() * sizeof(ttmanner::Vec3f));
	}
	shadow[MESH_ARRAY_VERTEX] = p_shadow;

	PackedFloat32Array p_pieces;
	p_pieces.resize((int64_t)built.pieces.size());
	if (!built.pieces.empty()) {
		std::memcpy(p_pieces.ptrw(), built.pieces.data(), built.pieces.size() * sizeof(float));
	}

	Array tris;
	tris.append(built.tri_src);
	tris.append(built.tri_draw);
	tris.append(built.tri_shadow);

	result["draw"] = pack_surface_arrays(
			built.draw_pos,
			built.draw_nor,
			built.draw_col,
			built.draw_uv,
			built.draw_uv2,
			built.draw_cus,
			built.draw_ledge,
			built.draw_index);
	result["shadow"] = shadow;
	result["pieces"] = p_pieces;
	result["triangles"] = tris;
	if (built.has_lod) {
		result["lod"] = pack_surface_arrays(
				built.lod_pos,
				built.lod_nor,
				built.lod_col,
				built.lod_uv,
				built.lod_uv2,
				built.lod_cus,
				built.lod_ledge,
				built.lod_index);
		result["lod_triangles"] = built.tri_lod;
	}
	return result;
}

PackedVector3Array TTMannerNative::build_collider(
		const PackedVector3Array &faces,
		const Dictionary &opts) const {
	PackedVector3Array out;
	if (faces.size() < 3) {
		return out;
	}
	std::vector<ttmanner::Vec3f> moved;
	ttmanner::build_manner_collider(
			reinterpret_cast<const ttmanner::Vec3f *>(faces.ptr()),
			(int32_t)faces.size(),
			parse_field_opts(opts),
			moved);
	out.resize((int64_t)moved.size());
	if (!moved.empty()) {
		std::memcpy(out.ptrw(), moved.data(), moved.size() * sizeof(ttmanner::Vec3f));
	}
	return out;
}
