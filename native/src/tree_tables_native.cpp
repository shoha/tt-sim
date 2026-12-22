#include "tree_tables_native.h"
#include "tree_tables_core.h"

#include <cstring>
#include <vector>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <godot_cpp/variant/vector3i.hpp>

namespace godot {

namespace {

PackedFloat32Array vec_to_packed_f32(const std::vector<float> &v) {
	PackedFloat32Array out;
	if (v.empty()) {
		return out;
	}
	out.resize(static_cast<int64_t>(v.size()));
	std::memcpy(out.ptrw(), v.data(), v.size() * sizeof(float));
	return out;
}

} // namespace

void TTTreeTablesNative::_bind_methods() {
	ClassDB::bind_method(D_METHOD("version"), &TTTreeTablesNative::version);
	ClassDB::bind_method(D_METHOD("build_tables", "args"), &TTTreeTablesNative::build_tables);
	ClassDB::bind_method(
			D_METHOD(
					"build_tables_from_trees",
					"trees",
					"lines",
					"map_w",
					"near_m",
					"species_map",
					"species_has_variants",
					"role_table",
					"variant_count"),
			&TTTreeTablesNative::build_tables_from_trees);
}

String TTTreeTablesNative::version() const {
	return String("tttrees 1 tables conifer_variants");
}

Dictionary TTTreeTablesNative::build_tables(const Dictionary &args) const {
	Dictionary out;
	const int32_t lines = static_cast<int32_t>(static_cast<int64_t>(args.get(String("lines"), 0)));
	const int32_t map_w = static_cast<int32_t>(static_cast<int64_t>(args.get(String("map_w"), 17)));
	const float near_m = static_cast<float>(static_cast<double>(args.get(String("near_m"), 18.0)));
	const int32_t species_count = static_cast<int32_t>(static_cast<int64_t>(args.get(String("species_count"), 0)));
	const int32_t variant_count = static_cast<int32_t>(static_cast<int64_t>(args.get(String("variant_count"), 5)));

	const PackedInt32Array keys = args.get(String("keys"), PackedInt32Array());
	const PackedFloat32Array pos = args.get(String("pos"), PackedFloat32Array());
	const PackedInt32Array rows = args.get(String("rows"), PackedInt32Array());
	const PackedInt32Array species = args.get(String("species"), PackedInt32Array());
	const PackedByteArray flags = args.get(String("flags"), PackedByteArray());
	const PackedFloat32Array forms = args.get(String("forms"), PackedFloat32Array());
	const PackedInt32Array role_table = args.get(String("role_table"), PackedInt32Array());

	const int32_t count = static_cast<int32_t>(rows.size());
	if (lines <= 0 || map_w < tttrees::ROLE_COLS || variant_count <= 0) {
		return out;
	}
	if (count > 0 && (keys.size() < static_cast<int64_t>(count) * 3
			|| pos.size() < static_cast<int64_t>(count) * 3
			|| species.size() < count
			|| flags.size() < count
			|| forms.size() < static_cast<int64_t>(count) * 7)) {
		return out;
	}
	if (species_count > 0
			&& role_table.size() < static_cast<int64_t>(species_count) * variant_count * tttrees::ROLE_COLS) {
		return out;
	}

	tttrees::TablesInput in;
	in.count = count;
	in.lines = lines;
	in.map_w = map_w;
	in.near_m = near_m;
	in.species_count = species_count;
	in.variant_count = variant_count;
	in.keys = count > 0 ? keys.ptr() : nullptr;
	in.pos = count > 0 ? pos.ptr() : nullptr;
	in.rows = count > 0 ? rows.ptr() : nullptr;
	in.species = count > 0 ? species.ptr() : nullptr;
	in.flags = count > 0 ? flags.ptr() : nullptr;
	in.forms = count > 0 ? forms.ptr() : nullptr;
	in.role_table = species_count > 0 ? role_table.ptr() : nullptr;

	tttrees::TablesOutput res;
	if (!tttrees::build_tables(in, res)) {
		return out;
	}
	out["rows"] = vec_to_packed_f32(res.rows);
	out["occ"] = vec_to_packed_f32(res.occ);
	return out;
}

Dictionary TTTreeTablesNative::build_tables_from_trees(
		const Dictionary &trees,
		int32_t lines,
		int32_t map_w,
		float near_m,
		const Dictionary &species_map,
		const PackedByteArray &species_has_variants,
		const PackedInt32Array &role_table,
		int32_t variant_count) const {
	Dictionary out;
	if (lines <= 0 || map_w < tttrees::ROLE_COLS || variant_count <= 0) {
		return out;
	}
	const int32_t species_count = static_cast<int32_t>(species_has_variants.size());
	if (species_count > 0
			&& role_table.size() < static_cast<int64_t>(species_count) * variant_count * tttrees::ROLE_COLS) {
		return out;
	}

	const int32_t count = static_cast<int32_t>(trees.size());
	std::vector<int32_t> keys(static_cast<size_t>(count) * 3u);
	std::vector<float> pos(static_cast<size_t>(count) * 3u);
	std::vector<int32_t> rows(static_cast<size_t>(count));
	std::vector<int32_t> species(static_cast<size_t>(count));
	std::vector<uint8_t> flags(static_cast<size_t>(count), 0u);
	std::vector<float> forms(static_cast<size_t>(count) * 7u, 0.0f);

	if (count > 0) {
		const Array dkeys = trees.keys();
		const Array dvals = trees.values();
		const uint8_t *has_var_ptr = species_has_variants.ptr();

		const Variant nil_v;
		const String k_row("row");
		const String k_pos("pos");
		const String k_species("species");
		const String k_bush("bush");
		const String k_basis("basis");
		const String k_d("d");
		const String k_form7("form7");
		const String k_forms("forms");
		const String k_c("c");
		const String k_r("r");
		const String k_kind("kind");

		for (int32_t i = 0; i < count; ++i) {
			const Vector3i key = dkeys[i];
			keys[static_cast<size_t>(i) * 3u + 0u] = key.x;
			keys[static_cast<size_t>(i) * 3u + 1u] = key.y;
			keys[static_cast<size_t>(i) * 3u + 2u] = key.z;

			const Dictionary t = dvals[i];
			const Variant p_var = t.get(k_pos, nil_v);
			const Vector3 p = p_var.get_type() == Variant::VECTOR3 ? static_cast<Vector3>(p_var) : Vector3();
			pos[static_cast<size_t>(i) * 3u + 0u] = p.x;
			pos[static_cast<size_t>(i) * 3u + 1u] = p.y;
			pos[static_cast<size_t>(i) * 3u + 2u] = p.z;

			const Variant row_var = t.get(k_row, nil_v);
			rows[static_cast<size_t>(i)] =
					row_var.get_type() == Variant::INT ? static_cast<int32_t>(static_cast<int64_t>(row_var)) : -1;

			const Variant sp_name = t.get(k_species, nil_v);
			const Variant sp_v = sp_name.get_type() == Variant::STRING ? species_map.get(sp_name, nil_v) : nil_v;
			const int32_t sp_idx =
					sp_v.get_type() == Variant::INT ? static_cast<int32_t>(static_cast<int64_t>(sp_v)) : -1;
			species[static_cast<size_t>(i)] = sp_idx;

			uint8_t fl = 0u;
			const Variant bush_var = t.get(k_bush, nil_v);
			const bool is_bush = bush_var.get_type() == Variant::BOOL && static_cast<bool>(bush_var);
			if (is_bush) {
				fl |= tttrees::FLAG_BUSH;
			}
			if (!is_bush && sp_idx >= 0 && sp_idx < species_count && has_var_ptr[sp_idx] != 0u) {
				fl |= tttrees::FLAG_CONIFER_VARIANTS;
			}

			const Variant d_var = t.get(k_d, nil_v);
			if (d_var.get_type() == Variant::DICTIONARY) {
				const Dictionary d = d_var;
				const Variant f7_var = d.get(k_form7, nil_v);
				if (f7_var.get_type() == Variant::PACKED_FLOAT32_ARRAY) {
					const PackedFloat32Array f7 = f7_var;
					if (f7.size() >= 7) {
						const float *fp = f7.ptr();
						Vector3 c(fp[0], fp[1], fp[2]);
						Vector3 r(fp[3], fp[4], fp[5]);
						const Variant b_var = t.get(k_basis, nil_v);
						if (b_var.get_type() == Variant::BASIS) {
							const Basis b = b_var;
							c = b.xform(c);
							r *= b.get_column(0).length();
						}
						const size_t fb = static_cast<size_t>(i) * 7u;
						forms[fb + 0u] = c.x;
						forms[fb + 1u] = c.y;
						forms[fb + 2u] = c.z;
						forms[fb + 3u] = r.x;
						forms[fb + 4u] = r.y;
						forms[fb + 5u] = r.z;
						forms[fb + 6u] = fp[6];
						fl |= tttrees::FLAG_HAS_FORM;
					}
				} else {
					const Variant f_var = d.get(k_forms, nil_v);
					if (f_var.get_type() == Variant::ARRAY) {
						const Array f_arr = f_var;
						if (f_arr.size() > 0 && f_arr[0].get_type() == Variant::DICTIONARY) {
							const Dictionary f0 = f_arr[0];
							const Variant c_var = f0.get(k_c, nil_v);
							const Variant r_var = f0.get(k_r, nil_v);
							Vector3 c = c_var.get_type() == Variant::VECTOR3 ? static_cast<Vector3>(c_var) : Vector3();
							Vector3 r = r_var.get_type() == Variant::VECTOR3 ? static_cast<Vector3>(r_var) : Vector3();
							r *= 0.85f;
							const Variant b_var = t.get(k_basis, nil_v);
							if (b_var.get_type() == Variant::BASIS) {
								const Basis b = b_var;
								c = b.xform(c);
								r *= b.get_column(0).length();
							}
							const float kind = static_cast<float>(static_cast<double>(f0.get(k_kind, 0.0)));
							const size_t fb = static_cast<size_t>(i) * 7u;
							forms[fb + 0u] = c.x;
							forms[fb + 1u] = c.y;
							forms[fb + 2u] = c.z;
							forms[fb + 3u] = r.x;
							forms[fb + 4u] = r.y;
							forms[fb + 5u] = r.z;
							forms[fb + 6u] = kind;
							fl |= tttrees::FLAG_HAS_FORM;
						}
					}
				}
			}
			flags[static_cast<size_t>(i)] = fl;
		}
	}

	tttrees::TablesInput in;
	in.count = count;
	in.lines = lines;
	in.map_w = map_w;
	in.near_m = near_m;
	in.species_count = species_count;
	in.variant_count = variant_count;
	in.keys = count > 0 ? keys.data() : nullptr;
	in.pos = count > 0 ? pos.data() : nullptr;
	in.rows = count > 0 ? rows.data() : nullptr;
	in.species = count > 0 ? species.data() : nullptr;
	in.flags = count > 0 ? flags.data() : nullptr;
	in.forms = count > 0 ? forms.data() : nullptr;
	in.role_table = species_count > 0 ? role_table.ptr() : nullptr;

	tttrees::TablesOutput res;
	if (!tttrees::build_tables(in, res)) {
		return out;
	}
	out["rows"] = vec_to_packed_f32(res.rows);
	out["occ"] = vec_to_packed_f32(res.occ);
	return out;
}

} // namespace godot
