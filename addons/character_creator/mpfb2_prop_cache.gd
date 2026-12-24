class_name Mpfb2PropCache
extends RefCounted

## Lightweight pure-data cache for rigid 1-bone prop GLBs (0 blendshapes, 0 armature).
##
## Loads packed prop entries lazily from `Mpfb2BoardPack` (zero GLB parsing at runtime)
## with automatic `GLTFDocument` fallback for freshly authored or unpacked custom props.
## Releases cleanly whenever `Mpfb2AssetCache.clear_caches()` runs (0 orphan leaks).

static var _prop_templates: Dictionary = {}  # glb_path -> Dictionary


static func clear_caches() -> void:
	_prop_templates.clear()


static func get_cache_count() -> int:
	return _prop_templates.size()


## Loads and caches a rigid prop template (`visual_mesh`, `visual_surfaces`, `proxy_arrays`).
## Set `bypass_pack = true` during offline `build_mpfb2_morph_pack` generation.
static func get_prop_template(glb_path: String, bypass_pack: bool = false) -> Dictionary:
	if glb_path.is_empty():
		return {}
	if not bypass_pack and _prop_templates.has(glb_path):
		return _prop_templates[glb_path] as Dictionary

	if (
		not bypass_pack
		and not Mpfb2AssetCache._force_glb_fallback
		and Mpfb2BoardPack.has_entry(glb_path)
	):
		var pack_tpl := _load_prop_template_from_pack(glb_path)
		if not pack_tpl.is_empty():
			_prop_templates[glb_path] = pack_tpl
			return pack_tpl

	var glb_tpl := _load_prop_template_from_glb(glb_path)
	if not glb_tpl.is_empty() and not bypass_pack:
		_prop_templates[glb_path] = glb_tpl
	return glb_tpl


static func _load_prop_template_from_pack(glb_path: String) -> Dictionary:
	var raw := Mpfb2BoardPack.load_entry(glb_path)
	if raw.is_empty() or String(raw.get("kind", "")) != "prop":
		return {}
	var raw_surfaces: Array = raw.get("visual_surfaces", [])
	var mat_specs: Array = raw.get("materials", [])
	var mats := Mpfb2BoardPack.build_material_stubs(mat_specs)
	var visual_surfaces: Array[Dictionary] = []
	var am := ArrayMesh.new()
	for s in raw_surfaces.size():
		var srec := raw_surfaces[s] as Dictionary
		var arr: Array = srec.get("arrays", [])
		if arr.is_empty():
			continue
		var m_idx := visual_surfaces.size()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var sname := String(srec.get("name", ""))
		if not sname.is_empty():
			am.surface_set_name(m_idx, sname)
		var mat: Material = mats[s] if s < mats.size() else null
		if mat != null:
			am.surface_set_material(m_idx, mat)
		var mname := mat.resource_name if mat != null else String(srec.get("material_name", ""))
		var alb: Color = (
			(mat as StandardMaterial3D).albedo_color
			if mat is StandardMaterial3D
			else (srec.get("albedo", Color.WHITE) as Color)
		)
		(
			visual_surfaces
			. append(
				{
					"name": sname,
					"arrays": arr,
					"material_name": mname,
					"albedo": alb,
				}
			)
		)

	return {
		"glb_path": glb_path,
		"visual_mesh": am,
		"visual_surfaces": visual_surfaces,
		"materials": mats,
		"proxy_arrays": raw.get("proxy_arrays", []) as Array,
	}


static func _load_prop_template_from_glb(glb_path: String) -> Dictionary:
	var scene := CharacterAssembler.load_glb_scene(glb_path)
	if scene == null:
		return {}

	var meshes: Array[MeshInstance3D] = []
	_collect_meshes(scene, meshes)
	var visual_mi: MeshInstance3D = null
	var proxy_mi: MeshInstance3D = null
	for mi in meshes:
		if mi.mesh == null:
			continue
		if mi.name == "ProxyHull" or mi.name.begins_with("ProxyHull"):
			proxy_mi = mi
		elif visual_mi == null:
			visual_mi = mi

	if visual_mi == null or visual_mi.mesh == null:
		scene.free()
		return {}

	var v_xform := _relative_transform(scene, visual_mi)
	var visual_surfaces: Array[Dictionary] = []
	var mats: Array[Material] = []
	var am := ArrayMesh.new()
	var src_mesh := visual_mi.mesh
	for s in src_mesh.get_surface_count():
		var arr := src_mesh.surface_get_arrays(s)
		if arr.is_empty():
			continue
		if not v_xform.is_equal_approx(Transform3D.IDENTITY):
			arr = _transform_surface_arrays(arr, v_xform)
		var src_mat := visual_mi.get_active_material(s)
		var mname := src_mat.resource_name if src_mat != null else ""
		var alb := (
			(src_mat as StandardMaterial3D).albedo_color
			if src_mat is StandardMaterial3D
			else Color.WHITE
		)
		var mat_stub := StandardMaterial3D.new()
		mat_stub.resource_name = mname
		mat_stub.albedo_color = alb
		mats.append(mat_stub)

		var dst_s := am.get_surface_count()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var sname := (src_mesh as ArrayMesh).surface_get_name(s) if src_mesh is ArrayMesh else mname
		if not sname.is_empty():
			am.surface_set_name(dst_s, sname)
		am.surface_set_material(dst_s, mat_stub)
		(
			visual_surfaces
			. append(
				{
					"name": sname,
					"arrays": arr,
					"material_name": mname,
					"albedo": alb,
				}
			)
		)

	var proxy_arrays: Array = []
	if proxy_mi != null and proxy_mi.mesh != null and proxy_mi.mesh.get_surface_count() > 0:
		proxy_arrays = proxy_mi.mesh.surface_get_arrays(0)
		var p_xform := _relative_transform(scene, proxy_mi)
		if not p_xform.is_equal_approx(Transform3D.IDENTITY) and not proxy_arrays.is_empty():
			proxy_arrays = _transform_surface_arrays(proxy_arrays, p_xform)

	scene.free()
	return {
		"glb_path": glb_path,
		"visual_mesh": am,
		"visual_surfaces": visual_surfaces,
		"materials": mats,
		"proxy_arrays": proxy_arrays,
	}


static func _collect_meshes(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D:
		out.append(node as MeshInstance3D)
	for child in node.get_children():
		_collect_meshes(child, out)


static func _relative_transform(root_node: Node3D, leaf: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = leaf
	while cur != null and cur != root_node:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


static func _transform_surface_arrays(src: Array, xf: Transform3D) -> Array:
	var out := src.duplicate()
	var basis := xf.basis
	var n_basis := basis.inverse().transposed()
	var verts_v: Variant = src[Mesh.ARRAY_VERTEX]
	if verts_v is PackedVector3Array:
		var sv := verts_v as PackedVector3Array
		var dv := PackedVector3Array()
		dv.resize(sv.size())
		for i in sv.size():
			dv[i] = xf * sv[i]
		out[Mesh.ARRAY_VERTEX] = dv
	var norms_v: Variant = src[Mesh.ARRAY_NORMAL]
	if norms_v is PackedVector3Array:
		var sn := norms_v as PackedVector3Array
		var dn := PackedVector3Array()
		dn.resize(sn.size())
		for i in sn.size():
			dn[i] = (n_basis * sn[i]).normalized()
		out[Mesh.ARRAY_NORMAL] = dn
	return out
