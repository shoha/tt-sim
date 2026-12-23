class_name Mpfb2BoardPack
extends RefCounted

## Compact chunked binary board-asset pack & sparse morph codec for MPFB2 avatars.
##
## Eliminates cold-boot GLB parsing (`base_body.glb` + 17 garment GLBs = 68.7 MB),
## GPU 50-blendshape uploads on board tokens, runtime proxy decimation, and the
## 177.2 MB dense `bs_arrays` resident RAM footprint in `Mpfb2AssetCache`:
## - Each GLB has an independent ZSTD-compressed base chunk (skeleton/bones, skin binds,
##   material stubs, exact float32 rest surface arrays, and pre-computed morph-invariant
##   proxy topologies), loaded lazily on first use of that GLB.
## - Each surface's non-zero sparse morph deltas (`idx` + `dv` quantized to 1/131072 m for
##   < 6e-5 m multi-morph accuracy, plus separate sparse `nidx` + `dn` for significant
##   normal deltas) are ZSTD-compressed as one native `var_to_bytes()` chunk per surface
##   so ZSTD shares vertex-index runs across all 50 morphs (`~12–13 MB` total on disk) and
##   deserializes in native C++ (`bytes_to_var()`, ~1 ms/surface, zero GDScript loops!).
## - Unused morphs are discarded immediately after pulling active recipe morphs into
##   `Mpfb2AssetCache`'s bounded sparse LRU (`<= 25 MB` resident across all 6 archetypes).
## - Automatic fallback extracts compact per-surface ZSTD sparse chunks from source GLBs
##   if the pack is absent or an external custom GLB is loaded (never retaining dense BS).

const PACK_PATH := "res://assets/base_mesh/mpfb2_board_pack.mpfb2cache"
const MAGIC := "MP2P"
const FORMAT_VERSION := 2
const POS_EPS_SQ := 1.0e-10  # 0.010 mm position pruning threshold (max combined error < 6e-5 m)
const NORM_EPS_SQ := 0.0025  # |dn| >= 0.05 (~2.8 deg) separate sparse normal threshold
const V_QUANT_STEP := 131072.0
const V_QUANT_INV := 1.0 / 131072.0
const N_QUANT_STEP := 16.0
const N_QUANT_INV := 1.0 / 16.0

static var _pack_checked := false
static var _pack_available := false
static var _pack_toc: Dictionary = {}
static var _pack_file: FileAccess = null


## Releases open pack handle & TOC cache (called by `Mpfb2AssetCache.clear_caches()`).
static func clear_caches() -> void:
	if _pack_file != null:
		_pack_file.close()
		_pack_file = null
	_pack_toc.clear()
	_pack_checked = false
	_pack_available = false


## Returns true if the pre-packed board cache file exists and has a valid header + TOC.
static func is_available() -> bool:
	_ensure_open()
	return _pack_available


## Returns true if `glb_path` has a pre-packed entry inside the board pack.
static func has_entry(glb_path: String) -> bool:
	_ensure_open()
	if not _pack_available:
		return false
	var entries: Dictionary = _pack_toc.get("entries", {})
	return entries.has(glb_path)


## Reads and decodes the base chunk for `glb_path` (skeleton/skin binds, materials, rest
## surface arrays, per-surface sparse morph chunk offset, and pre-computed proxy topologies).
static func load_entry(glb_path: String) -> Dictionary:
	_ensure_open()
	if not _pack_available or _pack_file == null:
		return {}
	var entries: Dictionary = _pack_toc.get("entries", {})
	if not entries.has(glb_path):
		return {}
	var meta := entries[glb_path] as Dictionary
	var offset := int(meta.get("base_offset", 0))
	var comp_size := int(meta.get("base_comp", 0))
	var raw_size := int(meta.get("base_raw", 0))
	if comp_size <= 0 or raw_size <= 0:
		return {}
	_pack_file.seek(offset)
	var comp := _pack_file.get_buffer(comp_size)
	if comp.size() != comp_size:
		return {}
	var raw := comp.decompress(raw_size, FileAccess.COMPRESSION_ZSTD)
	if raw.size() != raw_size:
		return {}
	var decoded: Variant = bytes_to_var(raw)
	if not (decoded is Dictionary):
		return {}
	return decoded as Dictionary


## Seek-reads and decompresses one surface's sparse morph Dictionary
## (`bname -> {idx, dv, nidx, dn}`) in native C++ (`bytes_to_var`, zero GDScript decode loops).
static func read_surface_morphs(offset: int, comp_size: int, raw_size: int) -> Dictionary:
	_ensure_open()
	if not _pack_available or _pack_file == null or comp_size <= 0 or raw_size <= 0:
		return {}
	_pack_file.seek(offset)
	var comp := _pack_file.get_buffer(comp_size)
	if comp.size() != comp_size:
		return {}
	var raw := comp.decompress(raw_size, FileAccess.COMPRESSION_ZSTD)
	if raw.size() != raw_size:
		return {}
	var decoded: Variant = bytes_to_var(raw)
	return decoded as Dictionary if decoded is Dictionary else {}


## Decompresses an in-memory ZSTD surface morph chunk (`[comp: PackedByteArray, raw_size: int]`).
static func decode_surface_morphs_mem(comp: PackedByteArray, raw_size: int) -> Dictionary:
	if comp.is_empty() or raw_size <= 0:
		return {}
	var raw := comp.decompress(raw_size, FileAccess.COMPRESSION_ZSTD)
	if raw.size() != raw_size:
		return {}
	var decoded: Variant = bytes_to_var(raw)
	return decoded as Dictionary if decoded is Dictionary else {}


## Extracts a compact ZSTD-compressed per-surface sparse morph dictionary directly from a live
## `Mesh` surface so the GLB fallback path frees dense `bs_arrays` immediately (0 dense RAM!).
## Returns `[comp: PackedByteArray, raw_size: int]` (empty Array if no non-zero morphs).
static func extract_surface_morphs_zstd(src_mesh: Mesh, surf_idx: int, base_arr: Array) -> Array:
	var am := src_mesh as ArrayMesh
	if am == null or am.get_blend_shape_count() == 0:
		return []
	var base_v: PackedVector3Array = base_arr[Mesh.ARRAY_VERTEX]
	var base_n_v: Variant = base_arr[Mesh.ARRAY_NORMAL]
	var has_base_n := (
		base_n_v is PackedVector3Array and (base_n_v as PackedVector3Array).size() == base_v.size()
	)
	var base_n: PackedVector3Array = (
		base_n_v as PackedVector3Array if has_base_n else PackedVector3Array()
	)
	var is_norm := am.blend_shape_mode == Mesh.BLEND_SHAPE_MODE_NORMALIZED
	var bs_arrs := src_mesh.surface_get_blend_shape_arrays(surf_idx)
	var bs_count := mini(am.get_blend_shape_count(), bs_arrs.size())
	var surf_dict: Dictionary = {}
	for bi in bs_count:
		var bname := String(am.get_blend_shape_name(bi))
		var bsa: Array = bs_arrs[bi]
		var bv_v: Variant = bsa[Mesh.ARRAY_VERTEX]
		if not (bv_v is PackedVector3Array) or (bv_v as PackedVector3Array).size() != base_v.size():
			continue
		var bv: PackedVector3Array = bv_v
		var bn_v: Variant = bsa[Mesh.ARRAY_NORMAL] if bsa.size() > Mesh.ARRAY_NORMAL else null
		var has_bn := (
			has_base_n
			and bn_v is PackedVector3Array
			and (bn_v as PackedVector3Array).size() == base_v.size()
		)
		var bn: PackedVector3Array = bn_v as PackedVector3Array if has_bn else PackedVector3Array()
		var v_idxs := PackedInt32Array()
		var dvs := PackedVector3Array()
		var n_idxs := PackedInt32Array()
		var dns := PackedVector3Array()
		for vi in base_v.size():
			var dv := (bv[vi] - base_v[vi]) if is_norm else bv[vi]
			if dv.length_squared() >= POS_EPS_SQ:
				v_idxs.append(vi)
				dvs.append(
					Vector3(
						roundf(dv.x * V_QUANT_STEP) * V_QUANT_INV,
						roundf(dv.y * V_QUANT_STEP) * V_QUANT_INV,
						roundf(dv.z * V_QUANT_STEP) * V_QUANT_INV
					)
				)
			if has_bn:
				var dn := (bn[vi] - base_n[vi]) if is_norm else bn[vi]
				if dn.length_squared() >= NORM_EPS_SQ:
					n_idxs.append(vi)
					dns.append(
						Vector3(
							roundf(dn.x * N_QUANT_STEP) * N_QUANT_INV,
							roundf(dn.y * N_QUANT_STEP) * N_QUANT_INV,
							roundf(dn.z * N_QUANT_STEP) * N_QUANT_INV
						)
					)
		if v_idxs.is_empty() and n_idxs.is_empty():
			continue
		surf_dict[bname] = {
			"idx": v_idxs,
			"dv": dvs,
			"nidx": n_idxs,
			"dn": dns,
		}
	if surf_dict.is_empty():
		return []
	var raw := var_to_bytes(surf_dict)
	var comp := raw.compress(FileAccess.COMPRESSION_ZSTD)
	return [comp, raw.size()]


## Reconstructs a `Skin` resource from pure-data `skin_binds` entries.
static func build_skin_from_binds(skin_binds: Array) -> Skin:
	if skin_binds.is_empty():
		return null
	var skin := Skin.new()
	for bind_v in skin_binds:
		var bind := bind_v as Dictionary
		var bname := String(bind.get("name", ""))
		var pose := bind["pose"] as Transform3D
		if not bname.is_empty():
			skin.add_named_bind(bname, pose)
		else:
			skin.add_bind(int(bind.get("bone", 0)), pose)
	return skin


## Reconstructs lightweight `StandardMaterial3D` stubs carrying `resource_name` & `albedo_color`.
static func build_material_stubs(mat_specs: Array) -> Array[Material]:
	var mats: Array[Material] = []
	for spec_v in mat_specs:
		var spec := spec_v as Dictionary
		var mat := StandardMaterial3D.new()
		mat.resource_name = String(spec.get("name", ""))
		mat.albedo_color = spec.get("albedo", Color.WHITE) as Color
		mats.append(mat)
	return mats


## Builds a 0-blendshape rest `ArrayMesh` from packed surface records (`name`, `arrays`,
## `materials`). Used only for `BaseBody` template inspection / unmerged fallback.
static func build_rest_mesh(surfaces: Array, mats: Array[Material]) -> ArrayMesh:
	var am := ArrayMesh.new()
	for s in surfaces.size():
		var srec := surfaces[s] as Dictionary
		var arr: Array = srec["arrays"]
		var flags := 0
		var b_v: Variant = arr[Mesh.ARRAY_BONES]
		var v_v: Variant = arr[Mesh.ARRAY_VERTEX]
		if (
			b_v is PackedInt32Array
			and v_v is PackedVector3Array
			and not (v_v as PackedVector3Array).is_empty()
		):
			if (b_v as PackedInt32Array).size() / (v_v as PackedVector3Array).size() == 8:
				flags = Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, flags)
		var sname := String(srec.get("name", ""))
		if not sname.is_empty():
			am.surface_set_name(s, sname)
		if s < mats.size() and mats[s] != null:
			am.surface_set_material(s, mats[s])
	return am


static func _ensure_open() -> void:
	if _pack_checked:
		return
	_pack_checked = true
	_pack_available = false
	if not FileAccess.file_exists(PACK_PATH):
		return
	var fa := FileAccess.open(PACK_PATH, FileAccess.READ)
	if fa == null:
		return
	var magic_bytes := fa.get_buffer(4)
	if magic_bytes.size() != 4 or magic_bytes.get_string_from_ascii() != MAGIC:
		fa.close()
		return
	var ver := fa.get_32()
	if ver != FORMAT_VERSION:
		fa.close()
		return
	var toc_len := fa.get_32()
	if toc_len <= 0 or toc_len > 16 * 1024 * 1024:
		fa.close()
		return
	var toc_bytes := fa.get_buffer(toc_len)
	if toc_bytes.size() != toc_len:
		fa.close()
		return
	var parsed: Variant = JSON.parse_string(toc_bytes.get_string_from_utf8())
	if not (parsed is Dictionary):
		fa.close()
		return
	_pack_toc = parsed as Dictionary
	_pack_file = fa
	_pack_available = true
