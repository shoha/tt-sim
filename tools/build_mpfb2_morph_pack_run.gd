extends RefCounted

## Reproducible offline generator for `res://assets/base_mesh/mpfb2_board_pack.mpfb2cache`.
##
## Reads `base_body.glb` and every garment GLB registered in `GarmentCatalog`, extracts:
## 1. Skeleton rest hierarchy, per-mesh Skin binds, and surface material stubs.
## 2. Exact float32 rest surface arrays (zero precision loss on rest geometry).
## 3. Pre-computed morph-invariant decimated shadow/ghost proxy topologies (`BaseBody` +
##    every silhouette garment in `Mpfb2MeshOptimizer.PROXY_SILHOUETTE_GARMENTS`).
## 4. Per-(surface, morph) ZSTD-compressed quantized sparse non-zero morph deltas
##    (`idx: delta-u16`, `dv: delta-i16` < 2e-5 m error, `dn: delta-i8`).
##
## Output is written atomically and deterministically (sorted keys, fixed TOC layout)
## to `Mpfb2BoardPack.PACK_PATH` (`~9–11 MB`, tracked via Git LFS).


func run() -> int:
	var t0 := Time.get_ticks_usec()
	Mpfb2AssetCache.clear_caches()

	var cat := GarmentCatalog.new()
	var cat_count := cat.load_catalog()
	if cat_count <= 0:
		push_error("build_mpfb2_morph_pack: failed to load GarmentCatalog (count=%d)" % cat_count)
		return 1

	var base_path := CharacterAssembler.DEFAULT_BASE_BODY_PATH
	var garment_by_glb: Dictionary = {}
	var manifest_by_glb: Dictionary = {}
	for g_v in cat.get_all_garments():
		var g := g_v as Dictionary
		var gp := String(g.get("glb_path", "")).strip_edges()
		var gid := String(g.get("id", "")).strip_edges()
		if not gp.is_empty():
			garment_by_glb[gp] = gid
			manifest_by_glb[gp] = g
	var garment_glbs: Array = garment_by_glb.keys()
	garment_glbs.sort()

	# First stage: collect compressed base chunks and compressed morph blocks in memory so we
	# can compute exact file offsets after serializing the TOC header!
	var pending_entries: Array[Dictionary] = []
	var total_morph_chunks := 0
	var total_morph_comp := 0
	var total_base_comp := 0

	# 1. Base body entry.
	var base_entry := _build_base_entry(base_path)
	if base_entry.is_empty():
		push_error("build_mpfb2_morph_pack: failed to extract base_body.glb")
		return 1
	pending_entries.append(base_entry)

	# 2. All garment entries in deterministic sorted GLB order.
	for gp_v in garment_glbs:
		var gp := String(gp_v)
		var gid := String(garment_by_glb[gp])
		var g_entry := _build_garment_entry(gp, gid, manifest_by_glb.get(gp, {}) as Dictionary)
		if g_entry.is_empty():
			push_error("build_mpfb2_morph_pack: failed to extract garment %s (%s)" % [gid, gp])
			return 1
		pending_entries.append(g_entry)

	# 3. All rigid 1-bone prop entries under res://assets/props/ (0 morph chunks!).
	var prop_cat := PropCatalog.new()
	prop_cat.load_catalog()
	var prop_by_glb: Dictionary = {}
	for p_v in prop_cat.get_all_props():
		var p := p_v as Dictionary
		var pp := String(p.get("glb_path", "")).strip_edges()
		var pid := String(p.get("id", "")).strip_edges()
		if not pp.is_empty():
			prop_by_glb[pp] = pid
	var prop_glbs: Array = prop_by_glb.keys()
	prop_glbs.sort()
	for pp_v in prop_glbs:
		var pp := String(pp_v)
		var pid := String(prop_by_glb[pp])
		var p_entry := _build_prop_entry(pp, pid)
		if p_entry.is_empty():
			push_error("build_mpfb2_morph_pack: failed to extract prop %s (%s)" % [pid, pp])
			return 1
		pending_entries.append(p_entry)

	# Reserve fixed-width TOC padding so payload offsets never shift when TOC numbers fill in.
	var toc_entries_placeholder: Dictionary = {}
	for pe in pending_entries:
		toc_entries_placeholder[String(pe["glb_path"])] = {
			"base_offset": 999999999,
			"base_comp": 999999999,
			"base_raw": 999999999,
		}

	var initial_toc_str := JSON.stringify(
		{"version": Mpfb2BoardPack.FORMAT_VERSION, "entries": toc_entries_placeholder}, "", true
	)
	var toc_slot_len := initial_toc_str.to_utf8_buffer().size() + 256
	var cursor := 12 + toc_slot_len

	var body_chunks: Array[PackedByteArray] = []
	var final_toc_entries: Dictionary = {}

	for pe in pending_entries:
		var gp := String(pe["glb_path"])
		var payload_dict: Dictionary = pe["payload"]
		var surf_blobs: Array = pe["surf_blobs"]  # [{mi, s, comp, raw_size}]
		var meshes_list: Array = payload_dict.get("meshes", []) as Array

		# Place one ZSTD-compressed sparse morph chunk per surface and record exact file offset.
		for sb_v in surf_blobs:
			var sb := sb_v as Dictionary
			var comp: PackedByteArray = sb["comp"]
			var mi_idx := int(sb["mi"])
			var s_idx := int(sb["s"])
			var surf_rec: Dictionary = (meshes_list[mi_idx]["surfaces"] as Array)[s_idx]
			surf_rec["morph_chunk"] = [cursor, comp.size(), int(sb["raw_size"])]
			body_chunks.append(comp)
			cursor += comp.size()
			total_morph_chunks += 1
			total_morph_comp += comp.size()

		# Serialize and ZSTD-compress the base chunk carrying those exact morph chunk offsets.
		var base_raw := var_to_bytes(payload_dict)
		var base_comp := base_raw.compress(FileAccess.COMPRESSION_ZSTD)
		var base_offset := cursor
		body_chunks.append(base_comp)
		cursor += base_comp.size()
		total_base_comp += base_comp.size()

		final_toc_entries[gp] = {
			"base_offset": base_offset,
			"base_comp": base_comp.size(),
			"base_raw": base_raw.size(),
		}

	var toc_json := JSON.stringify(
		{"version": Mpfb2BoardPack.FORMAT_VERSION, "entries": final_toc_entries}, "", true
	)
	var toc_bytes := toc_json.to_utf8_buffer()
	if toc_bytes.size() > toc_slot_len:
		push_error(
			"build_mpfb2_morph_pack: TOC overflow (%d > %d)" % [toc_bytes.size(), toc_slot_len]
		)
		return 1
	var padded_toc := PackedByteArray()
	padded_toc.resize(toc_slot_len)
	for i in toc_bytes.size():
		padded_toc[i] = toc_bytes[i]
	for i in range(toc_bytes.size(), toc_slot_len):
		padded_toc[i] = 0x20

	var abs_out := ProjectSettings.globalize_path(Mpfb2BoardPack.PACK_PATH)
	var fa := FileAccess.open(abs_out, FileAccess.WRITE)
	if fa == null:
		push_error("build_mpfb2_morph_pack: cannot open output %s" % abs_out)
		return 1
	fa.store_buffer(Mpfb2BoardPack.MAGIC.to_ascii_buffer())
	fa.store_32(Mpfb2BoardPack.FORMAT_VERSION)
	fa.store_32(toc_slot_len)
	fa.store_buffer(padded_toc)
	for chunk in body_chunks:
		fa.store_buffer(chunk)
	fa.close()

	var total_bytes := cursor
	var dt_s := float(Time.get_ticks_usec() - t0) / 1000000.0
	print(
		(
			"Built %s: %.2f MB (entries=%d, base=%.2f MB, surf_morph_chunks=%d / %.2f MB) in %.2f s"
			% [
				Mpfb2BoardPack.PACK_PATH,
				float(total_bytes) / 1048576.0,
				pending_entries.size(),
				float(total_base_comp) / 1048576.0,
				total_morph_chunks,
				float(total_morph_comp) / 1048576.0,
				dt_s,
			]
		)
	)
	Mpfb2AssetCache.clear_caches()
	return 0


func _build_base_entry(base_path: String) -> Dictionary:
	var tpl := Mpfb2AssetCache.get_base_template(base_path, true)
	if tpl.is_empty():
		return {}
	var bones: Array = tpl["bones"]
	var packed_meshes: Array = []
	var surf_blobs: Array = []
	var proxy_topos: Dictionary = {}

	var tpl_meshes: Array = tpl["meshes"]
	for mi_idx in tpl_meshes.size():
		var e := tpl_meshes[mi_idx] as Dictionary
		var src_mesh := e["mesh"] as Mesh
		var skin := e["skin"] as Skin
		var skin_binds := _extract_skin_binds(skin)
		var mat_specs := _extract_material_specs(e["materials"] as Array)
		var surfaces := _extract_surfaces(src_mesh, mi_idx, surf_blobs)

		if bool(e["is_body"]) and not surfaces.is_empty():
			var base_arr: Array = (surfaces[0] as Dictionary)["arrays"]
			var topo_key := "b|%s|0|0" % base_path
			proxy_topos[topo_key] = Mpfb2MeshOptimizer.build_proxy_topology_from_arrays(
				base_arr, Mpfb2MeshOptimizer.PROXY_BODY_TARGET_TRIS, bones
			)

		(
			packed_meshes
			. append(
				{
					"name": String(e["name"]),
					"is_body": bool(e["is_body"]),
					"transform": e["transform"] as Transform3D,
					"skin_binds": skin_binds,
					"materials": mat_specs,
					"surfaces": surfaces,
				}
			)
		)

	return {
		"glb_path": base_path,
		"payload":
		{
			"kind": "base",
			"armature_name": String(tpl["armature_name"]),
			"armature_transform": tpl["armature_transform"] as Transform3D,
			"skeleton_name": String(tpl["skeleton_name"]),
			"skeleton_transform": tpl["skeleton_transform"] as Transform3D,
			"bones": bones,
			"meshes": packed_meshes,
			"proxy_topos": proxy_topos,
		},
		"surf_blobs": surf_blobs,
	}


func _build_garment_entry(glb_path: String, gid: String, manifest: Dictionary = {}) -> Dictionary:
	var tpl := Mpfb2AssetCache.get_garment_template(glb_path, true)
	if tpl.is_empty():
		return {}
	var packed_meshes: Array = []
	var surf_blobs: Array = []
	var proxy_topos: Dictionary = {}

	var tpl_meshes: Array = tpl["meshes"]
	var target_tris := Mpfb2MeshOptimizer.proxy_silhouette_target(gid, manifest)
	for mi_idx in tpl_meshes.size():
		var e := tpl_meshes[mi_idx] as Dictionary
		var src_mesh := e["mesh"] as Mesh
		var mat_specs := _extract_material_specs(e["materials"] as Array)
		var surfaces := _extract_surfaces(src_mesh, mi_idx, surf_blobs)

		if mi_idx == 0 and target_tris > 0 and not surfaces.is_empty():
			if Mpfb2LimbCuller.is_prosthetic_slot(String(manifest.get("slot", ""))):
				var topo_key := "g|%s|0|all|%d" % [glb_path, target_tris]
				var surf_arrs: Array = []
				for srec_v in surfaces:
					surf_arrs.append((srec_v as Dictionary)["arrays"])
				proxy_topos[topo_key] = Mpfb2MeshOptimizer.build_prosthetic_proxy_topology(
					surf_arrs, e["skin_binds"] as Array, target_tris
				)
			else:
				var topo_key := "g|%s|0|0|%d" % [glb_path, target_tris]
				var base_arr: Array = (surfaces[0] as Dictionary)["arrays"]
				proxy_topos[topo_key] = Mpfb2MeshOptimizer.build_proxy_topology_from_arrays(
					base_arr, target_tris, []
				)

		(
			packed_meshes
			. append(
				{
					"name": String(e["name"]),
					"has_skin": bool(e["has_skin"]),
					"skin_binds": e["skin_binds"] as Array,
					"materials": mat_specs,
					"surfaces": surfaces,
				}
			)
		)

	return {
		"glb_path": glb_path,
		"payload":
		{
			"kind": "garment",
			"meshes": packed_meshes,
			"proxy_topos": proxy_topos,
		},
		"surf_blobs": surf_blobs,
	}


func _build_prop_entry(glb_path: String, _pid: String) -> Dictionary:
	var tpl := Mpfb2PropCache.get_prop_template(glb_path, true)
	if tpl.is_empty():
		return {}
	var mat_specs := _extract_material_specs(tpl.get("materials", []) as Array)
	var visual_surfaces: Array = tpl.get("visual_surfaces", []) as Array
	var payload := {
		"kind": "prop",
		"visual_surfaces": visual_surfaces,
		"materials": mat_specs,
		"proxy_arrays": tpl.get("proxy_arrays", []) as Array,
	}
	var proxy_parts: Array = tpl.get("proxy_parts", []) as Array
	if proxy_parts.size() > 1:
		payload["proxy_parts"] = proxy_parts
	return {
		"glb_path": glb_path,
		"payload": payload,
		"surf_blobs": [],
	}


func _extract_surfaces(src_mesh: Mesh, mi_idx: int, out_blobs: Array) -> Array:
	var surfaces: Array = []
	if src_mesh == null:
		return surfaces
	var am := src_mesh as ArrayMesh
	var bs_names := PackedStringArray()
	if am != null:
		for bi in am.get_blend_shape_count():
			bs_names.append(String(am.get_blend_shape_name(bi)))
	for s in src_mesh.get_surface_count():
		var arr := src_mesh.surface_get_arrays(s)
		var sname := am.surface_get_name(s) if am != null else ""
		var zpair := Mpfb2BoardPack.extract_surface_morphs_zstd(src_mesh, s, arr)
		if zpair.size() == 2:
			(
				out_blobs
				. append(
					{
						"mi": mi_idx,
						"s": s,
						"comp": zpair[0] as PackedByteArray,
						"raw_size": int(zpair[1]),
					}
				)
			)
		(
			surfaces
			. append(
				{
					"name": sname,
					"arrays": arr,
					"bs_names": bs_names,
					"morph_chunk": [],  # filled with [offset, comp_size, raw_size] during layout
				}
			)
		)
	return surfaces


static func _extract_skin_binds(skin: Skin) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if skin == null:
		return out
	var n := skin.get_bind_count()
	out.resize(n)
	for i in n:
		out[i] = {
			"name": StringName(skin.get_bind_name(i)),
			"bone": skin.get_bind_bone(i),
			"pose": skin.get_bind_pose(i),
		}
	return out


static func _extract_material_specs(mats: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for m_v in mats:
		var m := m_v as Material
		var alb := Color.WHITE
		var mname := ""
		if m != null:
			mname = m.resource_name
			if m is StandardMaterial3D:
				alb = (m as StandardMaterial3D).albedo_color
		out.append({"name": mname, "albedo": alb})
	return out
