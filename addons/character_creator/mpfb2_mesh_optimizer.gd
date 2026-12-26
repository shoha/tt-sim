class_name Mpfb2MeshOptimizer
extends RefCounted

## Static mesh optimizer for finalized baked MPFB2 board tokens:
## 1. Per-shader-family surface merging (`MergedGarments` + `MergedHairCards`): collapses
##    11-18 baked garment/hair surfaces into 2 unified skinned surfaces (3 total with BaseBody)
##    while baking linear albedo tints, painted NMM metalness, Texture2DArray preset indices,
##    and per-vertex flowing-hem weights into `ARRAY_COLOR` and `ARRAY_TEX_UV2`.
## 2. Deterministic vertex-compacted tabletop `LOD1` generation via Godot 4.7's native
##    `ImporterMesh.generate_lods()`, keeping `BaseBody`'s `UV2` 2D-face patch 100% lossless
##    while cutting total visible avatar triangles from ~46-63K to ~18-23K.
## 3. Unified low-poly (~1.5K-2.4K tri) smooth-normal skinned proxy mesh for both shadow casting
##    (`SHADOWS_ONLY`) and A2 stencil `TokenGhost` outlines, sharing the token's existing
##    `Skeleton3D` and canonical 53-bone `Skin`.

const FLOWING_GARMENT_IDS: PackedStringArray = [
	"cloak_traveler",
	"cape_short_shoulder",
	"robe_archmage",
	"dress_pleated",
	"kilt_highland",
	"coat_tactical",
	"coat_noble",
	"torso_kaftan",
	"torso_kimono",
	"torso_hanfu",
	"outer_poncho",
	"legs_hakama",
]
## Outer garments whose shape extends markedly outside BaseBody's watertight silhouette
## (fitted tunics, trousers, boots and inner armor are already covered cleanly by the
## watertight BaseBody proxy hull without wasting triangle budget or tearing sleeves).
const PROXY_SILHOUETTE_GARMENTS: Dictionary = {
	"cloak_traveler": 360,
	"cape_short_shoulder": 260,
	"robe_archmage": 440,
	"dress_pleated": 360,
	"kilt_highland": 240,
	"coat_tactical": 400,
	"coat_noble": 340,
	"hat_wizard": 450,
	"hood_ranger": 220,
	"pauldrons_heroic": 210,
	"mantle_fur_barbarian": 200,
	"torso_kaftan": 420,
	"torso_kimono": 440,
	"torso_hanfu": 440,
	"outer_poncho": 340,
	"legs_hakama": 340,
	"head_hijab": 240,
	"head_keffiyeh": 260,
	"head_turban": 260,
	"head_dastar": 260,
	"head_headwrap": 280,
	"prosthetic_arm_hook_l": 240,
	"prosthetic_arm_hook_r": 240,
	"prosthetic_arm_steel_l": 360,
	"prosthetic_arm_steel_r": 360,
	"prosthetic_arm_clockwork_l": 360,
	"prosthetic_arm_clockwork_r": 360,
	"prosthetic_arm_bionic_l": 360,
	"prosthetic_arm_bionic_r": 360,
	"prosthetic_leg_peg_l": 260,
	"prosthetic_leg_peg_r": 260,
	"prosthetic_leg_steel_l": 260,
	"prosthetic_leg_steel_r": 260,
	"prosthetic_leg_clockwork_l": 260,
	"prosthetic_leg_clockwork_r": 260,
	"prosthetic_leg_blade_l": 260,
	"prosthetic_leg_blade_r": 260,
}
const PROXY_BODY_TARGET_TRIS := 1600
const PROXY_TOTAL_CAP_TRIS := 2950
const PROXY_TOTAL_CAP_TRIS_WHEELCHAIR := 3300

const LOD1_BODY_NONFACE_TARGET_TRIS := 2600
const LOD1_GARMENT_RATIO := 0.45
const LOD1_GARMENT_MIN_TRIS := 6000
const LOD1_GARMENT_MAX_TRIS := 14000
## Keep beards (3.9K tris) 100% lossless so disconnected alpha beard cards never thin out;
## full hairstyles (> 5K tris) take one clean 50% step.
const LOD1_HAIR_DECIMATE_MIN_TRIS := 5000
const LOD1_HAIR_RATIO := 0.50
const LOD1_HAIR_MIN_TRIS := 3000
const LOD1_HAIR_MAX_TRIS := 6000

const NORMAL_WELD_QUANT := 2000.0  # 0.5 mm position quantization for smooth proxy normals


## Builds a name -> bone_index dictionary from `skeleton`.
static func skeleton_bone_map(skeleton: Skeleton3D) -> Dictionary:
	var out: Dictionary = {}
	if skeleton == null:
		return out
	for bi in skeleton.get_bone_count():
		out[skeleton.get_bone_name(bi)] = bi
	return out


## Remaps a garment template's local bind indices to canonical `Skeleton3D` bone indices.
static func build_bone_remap(skin_binds: Array, bone_map: Dictionary) -> PackedInt32Array:
	var remap := PackedInt32Array()
	remap.resize(skin_binds.size())
	for i in skin_binds.size():
		var bind := skin_binds[i] as Dictionary
		var bname := String(bind.get("name", ""))
		if bone_map.has(bname):
			remap[i] = int(bone_map[bname])
		else:
			remap[i] = maxi(int(bind.get("bone", 0)), 0)
	return remap


## Merges baked opaque garment surfaces (`garment_painted.gdshader`) and alpha hair surfaces
## (`hair_cards.gdshader`) into at most 2 unified skinned `ArrayMesh`es referencing canonical
## `Skeleton3D` bone indices (0..52).
## Returns `{"garments_mesh": ArrayMesh|null, "hair_mesh": ArrayMesh|null,
## "garment_slots": Array[String], "hair_slots": Array[String],
## "has_flowing_garments": bool, "tint_colors": PackedColorArray}`.
static func merge_baked_garments(
	garment_items: Array[Dictionary],
	bone_map: Dictionary,
	prop_items: Array[Dictionary] = [],
	skeleton: Skeleton3D = null,
	sliders: Dictionary = {}
) -> Dictionary:
	var g_buf := _make_merge_buf(true)
	var h_buf := _make_merge_buf(false)

	var seated_ctx: Dictionary = {}
	if not prop_items.is_empty():
		for pitem in prop_items:
			if String(pitem.get("slot", "")) == Mpfb2PropAttacher.MOBILITY_CHAIR_SLOT:
				seated_ctx = pitem.get("seated_ctx", {}) as Dictionary
				if seated_ctx.is_empty() and skeleton != null:
					var chair_metrics: Dictionary = pitem.get("metrics", {}) as Dictionary
					if not chair_metrics.is_empty():
						seated_ctx = Mpfb2SeatedGarmentFitter.build_seated_context(
							skeleton, chair_metrics, sliders
						)
				break

	# Detect active `hair_mode: "hood_front"` garment or prop and compute its morphed hood frame
	# once so hair surfaces clip cleanly to front bangs & cheek locks (+0 extra draws!).
	var hood_front_active := false
	var hood_frame: Dictionary = {}
	for item in garment_items:
		if Mpfb2HoodHairClipper.is_hood_front_manifest(item.get("manifest", {}) as Dictionary):
			hood_front_active = true
			hood_frame = Mpfb2HoodHairClipper.compute_hood_frame_from_item(item)
			break
	if not hood_front_active:
		for pitem in prop_items:
			if Mpfb2HoodHairClipper.is_hood_front_manifest(pitem.get("manifest", {}) as Dictionary):
				hood_front_active = true
				var pverts := PackedVector3Array()
				for ps_v in pitem.get("surfaces", []):
					var parr: Array = (ps_v as Dictionary).get("arrays", [])
					if (
						parr.size() > Mesh.ARRAY_VERTEX
						and parr[Mesh.ARRAY_VERTEX] is PackedVector3Array
					):
						pverts.append_array(parr[Mesh.ARRAY_VERTEX] as PackedVector3Array)
				hood_frame = Mpfb2HoodHairClipper.compute_hood_frame_from_verts(pverts)
				break

	var garment_slots: Array[String] = []
	var hair_slots: Array[String] = []
	var has_flowing := false
	var primary_tints := PackedColorArray()
	var accent_tints := PackedColorArray()
	var hair_tints := PackedColorArray()

	var replaced_info := Mpfb2LimbCuller.collect_replaced_bones_from_items(garment_items)
	var replaced_bone_indices := Mpfb2LimbCuller.resolve_bone_index_set(replaced_info, bone_map)
	var sole_match := Mpfb2LimbCuller.resolve_unilateral_sole_match_from_items(garment_items)
	var sole_match_slot := String(sole_match.get("slot", ""))
	var sole_drop_y := float(sole_match.get("drop_y", 0.0))
	var sole_knee_y := float(sole_match.get("knee_y", 0.0))
	var sole_ankle_y := float(sole_match.get("ankle_y", 0.0))

	for item in garment_items:
		var gid := String(item["id"])
		var slot := String(item["slot"])
		var manifest: Dictionary = item["manifest"]
		var garment_replaced_indices := (
			Mpfb2LimbCuller.resolve_garment_replaced_bone_indices(
				slot, manifest, replaced_info, bone_map
			)
			if not replaced_bone_indices.is_empty()
			else {}
		)
		var cull_for_limbs := not garment_replaced_indices.is_empty()
		var baked_meshes: Array = item.get("baked_meshes", [])
		var baked_surfaces: Array = item.get("baked_surfaces", [])
		var use_cpu_surfaces := not baked_surfaces.is_empty()
		var tpl_entries: Array = item["tpl_entries"]
		var mat_tints: Dictionary = item.get("mat_tints", {})
		var fallback_tint: Variant = item.get("garment_tint", null)
		var tint_names: Array = manifest.get("tint_materials", [])
		var is_flowing := bool(manifest.get("flowing", false)) or FLOWING_GARMENT_IDS.has(gid)
		var hem_w := 0.85 if is_flowing else 0.0
		var apply_seated_fit := (
			not seated_ctx.is_empty() and not bool(item.get("seated_fitted", false))
		)
		var seated_mode := (
			Mpfb2SeatedGarmentFitter.classify_garment(gid, slot, manifest)
			if apply_seated_fit
			else Mpfb2SeatedGarmentFitter.MODE_NONE
		)
		var seated_flowing := (
			Mpfb2SeatedGarmentFitter.is_flowing_skirt_garment(gid, manifest)
			if seated_mode != Mpfb2SeatedGarmentFitter.MODE_NONE
			else false
		)
		var mi_count := (
			mini(baked_surfaces.size(), tpl_entries.size())
			if use_cpu_surfaces
			else mini(baked_meshes.size(), tpl_entries.size())
		)

		for mi_idx in mi_count:
			var entry := tpl_entries[mi_idx] as Dictionary
			var remap := build_bone_remap(entry.get("skin_binds", []) as Array, bone_map)
			var tpl_mats: Array = entry.get("materials", [])
			var src_tpl_mesh := entry.get("mesh") as Mesh
			var mesh: Mesh = null if use_cpu_surfaces else (baked_meshes[mi_idx] as Mesh)
			if not use_cpu_surfaces and mesh == null:
				continue
			var surf_list: Array = baked_surfaces[mi_idx] if use_cpu_surfaces else []
			var surf_count := surf_list.size() if use_cpu_surfaces else mesh.get_surface_count()

			for s in surf_count:
				var src_mat: Material = (
					(
						src_tpl_mesh.surface_get_material(s)
						if src_tpl_mesh != null and s < src_tpl_mesh.get_surface_count()
						else null
					)
					if use_cpu_surfaces
					else mesh.surface_get_material(s)
				)
				if src_mat == null and s < tpl_mats.size():
					src_mat = tpl_mats[s] as Material
				var mname := src_mat.resource_name if src_mat != null else ""
				var preset := MaterialLibrary.resolve_preset_id(mname, manifest)
				var col := _resolve_surface_tint(
					src_mat, mname, tint_names, mat_tints, fallback_tint
				)
				var lin := col.srgb_to_linear()

				var arr: Array = (
					(surf_list[s] as Array) if use_cpu_surfaces else mesh.surface_get_arrays(s)
				)
				if arr.is_empty():
					continue
				if hood_front_active and slot == "hair":
					arr = Mpfb2HoodHairClipper.clip_surface_arrays(arr, hood_frame)
					if arr.is_empty():
						continue
				if cull_for_limbs:
					arr = Mpfb2LimbCuller.cull_surface_arrays_for_replaced_bones(
						arr, remap, garment_replaced_indices
					)
					if arr.is_empty():
						continue
				if not sole_match_slot.is_empty() and slot == sole_match_slot:
					arr = Mpfb2LimbCuller.extend_prosthetic_leg_arrays_for_sole_drop(
						arr, sole_drop_y, sole_knee_y, sole_ankle_y
					)
				if seated_mode != Mpfb2SeatedGarmentFitter.MODE_NONE:
					arr = Mpfb2SeatedGarmentFitter.contain_surface_arrays(
						arr, remap, seated_ctx, seated_mode, seated_flowing
					)
				var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var vcount := verts.size()
				if vcount == 0:
					continue

				if preset == MaterialLibrary.PRESET_HAIR_CARDS:
					if not hair_slots.has(slot):
						hair_slots.append(slot)
					hair_tints.append(col)
					_append_surface(
						arr, remap, Color(lin.r, lin.g, lin.b, 1.0), Vector2.ZERO, h_buf
					)
				else:
					if not garment_slots.has(slot):
						garment_slots.append(slot)
					if hem_w > 0.001:
						has_flowing = true
					if s == 0 and preset != MaterialLibrary.PRESET_METAL_GOLD:
						if slot in ["torso", "outer", "legs", "dress", "full_outfit"]:
							primary_tints.append(col)
						else:
							accent_tints.append(col)
					elif preset == MaterialLibrary.PRESET_VISOR_GLASS and slot == "accessory":
						primary_tints.append(col)
					else:
						accent_tints.append(col)

					var pidx := MaterialLibrary.merged_preset_index(preset)
					var nmm := MaterialLibrary.nmm_metalness_for_preset(preset)
					_append_surface(
						arr,
						remap,
						Color(lin.r, lin.g, lin.b, nmm),
						Vector2(float(pidx), hem_w),
						g_buf
					)

	# Merge rigid 1-bone props directly into MergedGarments (+0 draw calls, +0 nodes!).
	# Encodes UV2.y = -1.0 sentinel so supine down01 floor_clamp_y clamps props cleanly with 0 hem sway.
	var empty_remap := PackedInt32Array()
	for pitem in prop_items:
		var pslot := String(pitem.get("slot", ""))
		var psurfs: Array = pitem.get("surfaces", [])
		for ps_v in psurfs:
			var ps := ps_v as Dictionary
			var arr: Array = ps.get("arrays", [])
			if arr.is_empty():
				continue
			var preset := String(ps.get("preset", MaterialLibrary.PRESET_CLOTH_LINEN))
			var col: Color = ps.get("color", Color.WHITE) as Color
			var lin := col.srgb_to_linear()
			var pidx := MaterialLibrary.merged_preset_index(preset)
			var nmm := MaterialLibrary.nmm_metalness_for_preset(preset)
			var uv2_y := float(ps.get("uv2_y", -1.0))
			if not pslot.is_empty() and not garment_slots.has(pslot):
				garment_slots.append(pslot)
			accent_tints.append(col)
			_append_surface(
				arr,
				empty_remap,
				Color(lin.r, lin.g, lin.b, nmm),
				Vector2(float(pidx), uv2_y),
				g_buf
			)

	# Order tint colors so authentic main outfit hues lead while keeping secondary/hair fallbacks
	# when primary is foliage green (e.g. Woodland Ranger under green canopies).
	var tint_colors := _collect_authentic_tints(primary_tints, accent_tints, hair_tints)

	var garments_mesh := _finalize_merge_buf(
		g_buf, "MergedGarments", Mpfb2AssetCache.get_shared_merged_garment_material()
	)
	if garments_mesh != null:
		garments_mesh.set_meta(&"mpfb2_tint_colors", tint_colors)
		garments_mesh.set_meta(&"merged_garments", true)

	var hair_mesh := _finalize_merge_buf(
		h_buf, "MergedHairCards", Mpfb2AssetCache.get_shared_merged_hair_material()
	)
	if hair_mesh != null and garments_mesh == null and not hair_tints.is_empty():
		hair_mesh.set_meta(&"mpfb2_tint_colors", hair_tints)

	return {
		"garments_mesh": garments_mesh,
		"hair_mesh": hair_mesh,
		"garment_slots": garment_slots,
		"hair_slots": hair_slots,
		"has_flowing_garments": has_flowing,
		"has_rigid_props": not prop_items.is_empty(),
		"tint_colors": tint_colors,
	}


## Builds a vertex-compacted tabletop `LOD1` `ArrayMesh` from `src_mesh` via `ImporterMesh`.
## When `preserve_uv2_face` is true (BaseBody), triangles touching the 2D face atlas `UV2`
## patch are preserved 100% lossless while remaining body triangles are decimated cleanly.
static func build_lod1_mesh(
	src_mesh: ArrayMesh, target_tris: int, preserve_uv2_face: bool = false
) -> ArrayMesh:
	if src_mesh == null or src_mesh.get_surface_count() == 0:
		return src_mesh
	var arr := src_mesh.surface_get_arrays(0)
	if arr.is_empty():
		return src_mesh
	var built := build_lod1_arrays_cpu(arr, target_tris, preserve_uv2_face)
	return finalize_lod1_mesh(src_mesh, built)


## Pure-CPU worker-thread-safe tabletop `LOD1` decimation + vertex compaction.
## Operates strictly on `Array` / `Packed*Array` data and a local `ImporterMesh` (never touches
## `SceneTree`, `Node`, or `RenderingServer`). Pass the result to `finalize_lod1_mesh()` on the
## main thread to construct the `ArrayMesh`.
static func build_lod1_arrays_cpu(
	arr: Array, target_tris: int, preserve_uv2_face: bool = false
) -> Dictionary:
	if arr.is_empty():
		return {"reduced": false}
	var idx_v: Variant = arr[Mesh.ARRAY_INDEX]
	if not (idx_v is PackedInt32Array):
		return {"reduced": false}
	var indices := idx_v as PackedInt32Array
	var orig_tris := indices.size() / 3
	if orig_tris <= target_tris or orig_tris < 120:
		return {"reduced": false}

	var kept_indices: PackedInt32Array
	if preserve_uv2_face and arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array:
		kept_indices = _decimate_preserving_uv2_face(arr, target_tris)
	else:
		kept_indices = _decimate_indices_importer(arr, target_tris)

	if kept_indices.is_empty() or kept_indices.size() >= indices.size():
		return {"reduced": false}

	return _compact_surface_arrays(arr, kept_indices)


## Main-thread finalizer turning a `build_lod1_arrays_cpu()` result into an `ArrayMesh`
## preserving source surface material, surface name, and MPFB2 tint/merged metadata.
static func finalize_lod1_mesh(src_mesh: ArrayMesh, built: Dictionary) -> ArrayMesh:
	if src_mesh == null or not bool(built.get("reduced", false)):
		return src_mesh
	var dst_arr: Array = built.get("arrays", [])
	if dst_arr.is_empty():
		return src_mesh
	var flags := int(built.get("flags", 0))
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, dst_arr, [], {}, flags)
	if src_mesh.get_surface_count() > 0:
		var mat := src_mesh.surface_get_material(0)
		if mat != null:
			out.surface_set_material(0, mat)
		var sname := src_mesh.surface_get_name(0)
		if not sname.is_empty():
			out.surface_set_name(0, sname)
	if src_mesh.has_meta(&"mpfb2_tint_colors"):
		out.set_meta(&"mpfb2_tint_colors", src_mesh.get_meta(&"mpfb2_tint_colors"))
	if src_mesh.has_meta(&"merged_garments"):
		out.set_meta(&"merged_garments", true)
	return out


## Computes tabletop `LOD1` triangle target for a merged garment surface.
static func lod1_garment_target(orig_tris: int) -> int:
	return clampi(
		int(round(float(orig_tris) * LOD1_GARMENT_RATIO)),
		LOD1_GARMENT_MIN_TRIS,
		LOD1_GARMENT_MAX_TRIS
	)


## Computes tabletop `LOD1` triangle target for a merged hair-card surface: keeps beards and
## medium hair cards (<= 8K tris) 100% lossless so disconnected alpha quads never thin out.
static func lod1_hair_target(orig_tris: int) -> int:
	if orig_tris <= LOD1_HAIR_DECIMATE_MIN_TRIS:
		return orig_tris
	return clampi(
		int(round(float(orig_tris) * LOD1_HAIR_RATIO)), LOD1_HAIR_MIN_TRIS, LOD1_HAIR_MAX_TRIS
	)


## Computes a morph-invariant decimated proxy topology (`old_verts`, `indices`, `bones`,
## `weights`) once per neutral template surface. When `neutral_bones` (from base template) is
## provided, ensures every triangle winds outward away from its governing neutral bone segment.
static func build_proxy_topology_from_arrays(
	src_arr: Array, target_tris: int, neutral_bones: Array = []
) -> Dictionary:
	if src_arr.is_empty():
		return {}
	var part_indices := _decimate_indices_importer(src_arr, target_tris)
	if part_indices.is_empty():
		return {}
	var src_verts: PackedVector3Array = src_arr[Mesh.ARRAY_VERTEX]
	var src_bones: PackedInt32Array = src_arr[Mesh.ARRAY_BONES]
	var src_weights: PackedFloat32Array = src_arr[Mesh.ARRAY_WEIGHTS]
	var vcount := src_verts.size()
	var local_remap := PackedInt32Array()
	local_remap.resize(vcount)
	local_remap.fill(-1)

	var old_verts := PackedInt32Array()
	var new_indices := PackedInt32Array()
	new_indices.resize(part_indices.size())
	for i in part_indices.size():
		var oi := part_indices[i]
		var ni := local_remap[oi]
		if ni < 0:
			ni = old_verts.size()
			local_remap[oi] = ni
			old_verts.append(oi)
		new_indices[i] = ni

	var nv := old_verts.size()
	var comp_verts := PackedVector3Array()
	comp_verts.resize(nv)
	var comp_bones := PackedInt32Array()
	comp_bones.resize(nv * 4)
	var comp_weights := PackedFloat32Array()
	comp_weights.resize(nv * 4)
	for ni in nv:
		var oi := old_verts[ni]
		comp_verts[ni] = src_verts[oi]
		var ob := oi * 4
		var db := ni * 4
		for k in 4:
			comp_bones[db + k] = src_bones[ob + k]
			comp_weights[db + k] = src_weights[ob + k]

	if not neutral_bones.is_empty():
		_fix_body_proxy_winding_outward_bones(
			comp_verts, comp_bones, comp_weights, new_indices, neutral_bones
		)

	return {
		"old_verts": old_verts,
		"indices": new_indices,
		"bones": comp_bones,
		"weights": comp_weights,
	}


static func _fix_body_proxy_winding_outward_bones(
	verts: PackedVector3Array,
	bones: PackedInt32Array,
	weights: PackedFloat32Array,
	indices: PackedInt32Array,
	neutral_bones: Array
) -> void:
	var bc := neutral_bones.size()
	if bc == 0:
		return
	var global_xfs: Array[Transform3D] = []
	global_xfs.resize(bc)
	var computed := PackedByteArray()
	computed.resize(bc)
	computed.fill(0)
	for bi in bc:
		_resolve_bone_global_rest(bi, neutral_bones, global_xfs, computed)

	var bone_pos := PackedVector3Array()
	var bone_child_pos := PackedVector3Array()
	var has_child := PackedByteArray()
	bone_pos.resize(bc)
	bone_child_pos.resize(bc)
	has_child.resize(bc)
	has_child.fill(0)
	for bi in bc:
		bone_pos[bi] = global_xfs[bi].origin
		bone_child_pos[bi] = bone_pos[bi]
	for bi in bc:
		var p := int((neutral_bones[bi] as Dictionary)["parent"])
		if p >= 0 and p < bc and has_child[p] == 0:
			bone_child_pos[p] = bone_pos[bi]
			has_child[p] = 1
	for bi in bc:
		if has_child[bi] == 0:
			var p := int((neutral_bones[bi] as Dictionary)["parent"])
			if p >= 0 and p < bc:
				bone_child_pos[bi] = bone_pos[p]

	_flip_inward_triangles(verts, bones, weights, indices, bone_pos, bone_child_pos)


static func _resolve_bone_global_rest(
	bi: int, neutral_bones: Array, out_xfs: Array[Transform3D], computed: PackedByteArray
) -> Transform3D:
	if computed[bi] != 0:
		return out_xfs[bi]
	var b := neutral_bones[bi] as Dictionary
	var rest := b["rest"] as Transform3D
	var p := int(b["parent"])
	var g := (
		_resolve_bone_global_rest(p, neutral_bones, out_xfs, computed) * rest
		if (p >= 0 and p < neutral_bones.size() and p != bi)
		else rest
	)
	out_xfs[bi] = g
	computed[bi] = 1
	return g


## Builds a multi-surface, anatomical-bone-stratified decimated proxy topology for prosthetic
## limbs so `ShadowProxy` & `TokenGhost A2` include ALL surfaces (sockets, iron hooks, leather
## cuffs, brass bands, ferrules, rubber grips) and preserve full hand/finger & sole bounds
## without `ImporterMesh.generate_lods()` collapsing disconnected finger or socket shells.
static func build_prosthetic_proxy_topology(
	surf_arrs: Array, skin_binds: Array, target_tris: int
) -> Dictionary:
	if surf_arrs.is_empty() or target_tris <= 0:
		return {}

	var bind_bucket := PackedInt32Array()
	bind_bucket.resize(skin_binds.size())
	for bi in skin_binds.size():
		bind_bucket[bi] = _prosthetic_proxy_bucket_for_bone(
			String((skin_binds[bi] as Dictionary).get("name", ""))
		)

	# Bucket index: 0=socket, 1=mid, 2=distal, 3=tip/thumb, 4=index, 5=middle, 6=ring, 7=pinky
	const NUM_BUCKETS := 8
	var bucket_tris: Array = []
	for _b in NUM_BUCKETS:
		bucket_tris.append([])

	var valid_surfs: Array[Array] = []
	for s in surf_arrs.size():
		var arr_v: Variant = surf_arrs[s]
		if not (arr_v is Array):
			valid_surfs.append([])
			continue
		var arr := arr_v as Array
		valid_surfs.append(arr)
		if arr.size() <= Mesh.ARRAY_INDEX:
			continue
		var verts_v: Variant = arr[Mesh.ARRAY_VERTEX]
		var idx_v: Variant = arr[Mesh.ARRAY_INDEX]
		var bones_v: Variant = arr[Mesh.ARRAY_BONES]
		var weights_v: Variant = arr[Mesh.ARRAY_WEIGHTS]
		if (
			not (verts_v is PackedVector3Array)
			or not (idx_v is PackedInt32Array)
			or not (bones_v is PackedInt32Array)
			or not (weights_v is PackedFloat32Array)
		):
			continue
		var verts := verts_v as PackedVector3Array
		var indices := idx_v as PackedInt32Array
		var bones := bones_v as PackedInt32Array
		var weights := weights_v as PackedFloat32Array
		var vcount := verts.size()
		if vcount == 0 or indices.is_empty() or bones.is_empty():
			continue
		var stride := bones.size() / vcount
		var vert_bucket := PackedInt32Array()
		vert_bucket.resize(vcount)
		var blen := bind_bucket.size()
		for vi in vcount:
			var base := vi * stride
			var dom_b := -1
			var dom_w := -1.0
			for k in mini(stride, 4):
				var w := weights[base + k]
				if w > dom_w:
					dom_w = w
					dom_b = bones[base + k]
			vert_bucket[vi] = bind_bucket[dom_b] if (dom_b >= 0 and dom_b < blen) else 1
		for ti in range(0, indices.size(), 3):
			var i0 := indices[ti]
			var i1 := indices[ti + 1]
			var i2 := indices[ti + 2]
			var b0 := vert_bucket[i0]
			var b1 := vert_bucket[i1]
			var b2 := vert_bucket[i2]
			var tb := b0 if (b0 == b1 or b0 == b2) else (b1 if b1 == b2 else maxi(b0, maxi(b1, b2)))
			(bucket_tris[tb] as Array).append(Vector4i(s, i0, i1, i2))

	var bucket_floors := PackedInt32Array([45, 75, 55, 32, 32, 32, 32, 32])
	var non_empty: Array[int] = []
	var total_orig := 0
	var floor_sum := 0
	for b in NUM_BUCKETS:
		var tc := (bucket_tris[b] as Array).size()
		if tc > 0:
			non_empty.append(b)
			total_orig += tc
			floor_sum += mini(tc, bucket_floors[b])
	if total_orig == 0:
		return {}

	var bucket_targets := PackedInt32Array()
	bucket_targets.resize(NUM_BUCKETS)
	var extra := maxi(target_tris - floor_sum, 0)
	var floor_scale := (
		minf(1.0, float(target_tris) / float(maxi(floor_sum, 1))) if floor_sum > 0 else 1.0
	)
	for b in non_empty:
		var tc := (bucket_tris[b] as Array).size()
		var fl := int(round(float(mini(tc, bucket_floors[b])) * floor_scale))
		var share := int(round(float(extra) * (float(tc) / float(total_orig))))
		bucket_targets[b] = mini(tc, maxi(fl + share, 12))

	var out_surfs := PackedByteArray()
	var out_verts := PackedInt32Array()
	var out_bones := PackedInt32Array()
	var out_weights := PackedFloat32Array()
	var out_indices := PackedInt32Array()

	for b in non_empty:
		var btris: Array = bucket_tris[b]
		var btarget := bucket_targets[b]
		# Weld coincident same-hemisphere seam/bevel vertices within the same bucket (0.5 mm grid)
		# so ImporterMesh.generate_lods() simplifies beveled metal shells cleanly without creating
		# non-manifold edges across double-sided inner/outer cuff linings.
		var weld_buckets: Dictionary = {}
		var local_surfs := PackedByteArray()
		var local_old_v := PackedInt32Array()
		var local_verts := PackedVector3Array()
		var local_src_norms := PackedVector3Array()
		var local_bones := PackedInt32Array()
		var local_weights := PackedFloat32Array()
		var local_idx := PackedInt32Array()
		for ti in btris.size():
			var t4 := btris[ti] as Vector4i
			var s := t4.x
			var sarr := valid_surfs[s]
			var sverts: PackedVector3Array = sarr[Mesh.ARRAY_VERTEX]
			var snorms_v: Variant = sarr[Mesh.ARRAY_NORMAL]
			var has_sn := (
				snorms_v is PackedVector3Array
				and (snorms_v as PackedVector3Array).size() == sverts.size()
			)
			var snorms: PackedVector3Array = (
				snorms_v as PackedVector3Array if has_sn else PackedVector3Array()
			)
			var sbones: PackedInt32Array = sarr[Mesh.ARRAY_BONES]
			var sweights: PackedFloat32Array = sarr[Mesh.ARRAY_WEIGHTS]
			var sstride := sbones.size() / sverts.size()
			var vs := [t4.y, t4.z, t4.w]
			var tri_l := [0, 0, 0]
			for c in 3:
				var vi: int = vs[c]
				var vp := sverts[vi]
				var vn := snorms[vi] if has_sn else Vector3.UP
				var wkey := Vector3i(
					roundi(vp.x * NORMAL_WELD_QUANT),
					roundi(vp.y * NORMAL_WELD_QUANT),
					roundi(vp.z * NORMAL_WELD_QUANT)
				)
				var li := -1
				if weld_buckets.has(wkey):
					for cand_li in weld_buckets[wkey] as Array:
						if not has_sn or local_src_norms[int(cand_li)].dot(vn) > -0.15:
							li = int(cand_li)
							break
				if li < 0:
					li = local_verts.size()
					if not weld_buckets.has(wkey):
						weld_buckets[wkey] = [li]
					else:
						(weld_buckets[wkey] as Array).append(li)
					local_surfs.append(s)
					local_old_v.append(vi)
					local_verts.append(vp)
					local_src_norms.append(vn)
					var ob := vi * sstride
					for k in 4:
						local_bones.append(sbones[ob + k] if k < sstride else 0)
						local_weights.append(sweights[ob + k] if k < sstride else 0.0)
				tri_l[c] = li
			if tri_l[0] != tri_l[1] and tri_l[1] != tri_l[2] and tri_l[2] != tri_l[0]:
				local_idx.append(tri_l[0])
				local_idx.append(tri_l[1])
				local_idx.append(tri_l[2])
		if local_idx.is_empty():
			continue

		var local_norms := _compute_welded_smooth_normals(local_verts, local_src_norms, local_idx)
		var barr: Array = []
		barr.resize(Mesh.ARRAY_MAX)
		barr[Mesh.ARRAY_VERTEX] = local_verts
		barr[Mesh.ARRAY_NORMAL] = local_norms
		barr[Mesh.ARRAY_BONES] = local_bones
		barr[Mesh.ARRAY_WEIGHTS] = local_weights
		barr[Mesh.ARRAY_INDEX] = local_idx

		var bucket_diag := _indices_aabb(local_verts, local_idx).size.length()
		var max_shrink := clampf(bucket_diag * 0.028, 0.006, 0.012)
		var kept_idx := _decimate_indices_preserving_aabb(barr, btarget, max_shrink)
		if kept_idx.is_empty():
			continue

		# Compact kept bucket vertices into the unified multi-surface output topology.
		var remap := PackedInt32Array()
		remap.resize(local_verts.size())
		remap.fill(-1)
		var base_out := out_verts.size()
		var i_off := out_indices.size()
		out_indices.resize(i_off + kept_idx.size())
		var kept_local := PackedInt32Array()
		for i in kept_idx.size():
			var li := kept_idx[i]
			var ni := remap[li]
			if ni < 0:
				ni = kept_local.size()
				remap[li] = ni
				kept_local.append(li)
			out_indices[i_off + i] = base_out + ni

		var kn := kept_local.size()
		out_surfs.resize(base_out + kn)
		out_verts.resize(base_out + kn)
		var b_off := out_bones.size()
		out_bones.resize(b_off + kn * 4)
		out_weights.resize(b_off + kn * 4)
		for ni in kn:
			var li := kept_local[ni]
			out_surfs[base_out + ni] = local_surfs[li]
			out_verts[base_out + ni] = local_old_v[li]
			var lb := li * 4
			var db := b_off + ni * 4
			for k in 4:
				out_bones[db + k] = local_bones[lb + k]
				out_weights[db + k] = local_weights[lb + k]

	if out_verts.is_empty() or out_indices.is_empty():
		return {}

	# When bone-bucket cut boundaries prevent ImporterMesh from simplifying down to `target_tris`
	# (e.g. steel/peg/clockwork leg shells split across thigh/calf/foot), run one unified welded
	# pass directly on the original surfaces so multi-surface prosthetics compact cleanly within
	# budget while strictly bounding total AABB shrink (<= 9.5 mm) against original geometry.
	var bucket_tris_out := out_indices.size() / 3
	if bucket_tris_out > int(round(float(target_tris) * 1.15)):
		var unified := _compact_prosthetic_unified(valid_surfs, target_tris)
		if not unified.is_empty():
			var uni_tris := (unified["indices"] as PackedInt32Array).size() / 3
			if uni_tris > 0 and uni_tris < bucket_tris_out:
				return unified

	return {
		"old_surfs": out_surfs,
		"old_verts": out_verts,
		"indices": out_indices,
		"bones": out_bones,
		"weights": out_weights,
	}


static func _compact_prosthetic_unified(valid_surfs: Array[Array], target_tris: int) -> Dictionary:
	var weld_buckets: Dictionary = {}
	var u_surfs := PackedByteArray()
	var u_old_v := PackedInt32Array()
	var u_verts := PackedVector3Array()
	var u_src_norms := PackedVector3Array()
	var u_bones := PackedInt32Array()
	var u_weights := PackedFloat32Array()
	var u_idx := PackedInt32Array()

	for s in valid_surfs.size():
		var sarr := valid_surfs[s]
		if sarr.size() <= Mesh.ARRAY_INDEX:
			continue
		var sverts_v: Variant = sarr[Mesh.ARRAY_VERTEX]
		var sidx_v: Variant = sarr[Mesh.ARRAY_INDEX]
		var sbones_v: Variant = sarr[Mesh.ARRAY_BONES]
		var sweights_v: Variant = sarr[Mesh.ARRAY_WEIGHTS]
		if (
			not (sverts_v is PackedVector3Array)
			or not (sidx_v is PackedInt32Array)
			or not (sbones_v is PackedInt32Array)
			or not (sweights_v is PackedFloat32Array)
		):
			continue
		var sverts := sverts_v as PackedVector3Array
		var sidx := sidx_v as PackedInt32Array
		var sbones := sbones_v as PackedInt32Array
		var sweights := sweights_v as PackedFloat32Array
		var vcount := sverts.size()
		if vcount == 0 or sidx.is_empty() or sbones.is_empty():
			continue
		var sstride := sbones.size() / vcount
		var snorms_v: Variant = sarr[Mesh.ARRAY_NORMAL]
		var has_sn := (
			snorms_v is PackedVector3Array and (snorms_v as PackedVector3Array).size() == vcount
		)
		var snorms: PackedVector3Array = (
			snorms_v as PackedVector3Array if has_sn else PackedVector3Array()
		)
		var v_remap := PackedInt32Array()
		v_remap.resize(vcount)
		for vi in vcount:
			var vp := sverts[vi]
			var vn := snorms[vi] if has_sn else Vector3.UP
			var wkey := Vector3i(
				roundi(vp.x * NORMAL_WELD_QUANT),
				roundi(vp.y * NORMAL_WELD_QUANT),
				roundi(vp.z * NORMAL_WELD_QUANT)
			)
			var li := -1
			if weld_buckets.has(wkey):
				for cand_li in weld_buckets[wkey] as Array:
					if not has_sn or u_src_norms[int(cand_li)].dot(vn) > -0.15:
						li = int(cand_li)
						break
			if li < 0:
				li = u_verts.size()
				if not weld_buckets.has(wkey):
					weld_buckets[wkey] = [li]
				else:
					(weld_buckets[wkey] as Array).append(li)
				u_surfs.append(s)
				u_old_v.append(vi)
				u_verts.append(vp)
				u_src_norms.append(vn)
				var ob := vi * sstride
				for k in 4:
					u_bones.append(sbones[ob + k] if k < sstride else 0)
					u_weights.append(sweights[ob + k] if k < sstride else 0.0)
			v_remap[vi] = li
		for ti in range(0, sidx.size(), 3):
			var a := v_remap[sidx[ti]]
			var b := v_remap[sidx[ti + 1]]
			var c := v_remap[sidx[ti + 2]]
			if a != b and b != c and c != a:
				u_idx.append(a)
				u_idx.append(b)
				u_idx.append(c)
	if u_idx.is_empty():
		return {}

	var barr: Array = []
	barr.resize(Mesh.ARRAY_MAX)
	barr[Mesh.ARRAY_VERTEX] = u_verts
	barr[Mesh.ARRAY_NORMAL] = _compute_welded_smooth_normals(u_verts, u_src_norms, u_idx)
	barr[Mesh.ARRAY_BONES] = u_bones
	barr[Mesh.ARRAY_WEIGHTS] = u_weights
	barr[Mesh.ARRAY_INDEX] = u_idx

	var kept_idx := _decimate_indices_preserving_aabb(barr, target_tris, 0.0095)
	if kept_idx.is_empty():
		return {}

	var compact_remap := PackedInt32Array()
	compact_remap.resize(u_verts.size())
	compact_remap.fill(-1)
	var kept_local := PackedInt32Array()
	var out_idx := PackedInt32Array()
	out_idx.resize(kept_idx.size())
	for i in kept_idx.size():
		var li := kept_idx[i]
		var ni := compact_remap[li]
		if ni < 0:
			ni = kept_local.size()
			compact_remap[li] = ni
			kept_local.append(li)
		out_idx[i] = ni

	var kn := kept_local.size()
	var out_surfs := PackedByteArray()
	out_surfs.resize(kn)
	var out_verts := PackedInt32Array()
	out_verts.resize(kn)
	var out_bones := PackedInt32Array()
	out_bones.resize(kn * 4)
	var out_weights := PackedFloat32Array()
	out_weights.resize(kn * 4)
	for ni in kn:
		var li := kept_local[ni]
		out_surfs[ni] = u_surfs[li]
		out_verts[ni] = u_old_v[li]
		var lb := li * 4
		var db := ni * 4
		for k in 4:
			out_bones[db + k] = u_bones[lb + k]
			out_weights[db + k] = u_weights[lb + k]

	return {
		"old_surfs": out_surfs,
		"old_verts": out_verts,
		"indices": out_idx,
		"bones": out_bones,
		"weights": out_weights,
	}


static func _prosthetic_proxy_bucket_for_bone(bname: String) -> int:
	if bname.begins_with("upperarm_") or bname.begins_with("thigh_"):
		return 0
	if bname.begins_with("lowerarm_") or bname.begins_with("calf_"):
		return 1
	if bname.begins_with("hand_") or bname.begins_with("foot_"):
		return 2
	if bname.begins_with("ball_") or bname.begins_with("thumb_"):
		return 3
	if bname.begins_with("index_"):
		return 4
	if bname.begins_with("middle_"):
		return 5
	if bname.begins_with("ring_"):
		return 6
	if bname.begins_with("pinky_"):
		return 7
	return 1


static func _indices_aabb(verts: PackedVector3Array, indices: PackedInt32Array) -> AABB:
	if indices.is_empty():
		return AABB()
	var lo := verts[indices[0]]
	var hi := lo
	for i in range(1, indices.size()):
		var v := verts[indices[i]]
		if v.x < lo.x:
			lo.x = v.x
		elif v.x > hi.x:
			hi.x = v.x
		if v.y < lo.y:
			lo.y = v.y
		elif v.y > hi.y:
			hi.y = v.y
		if v.z < lo.z:
			lo.z = v.z
		elif v.z > hi.z:
			hi.z = v.z
	return AABB(lo, hi - lo)


static func _aabb_max_shrink(orig: AABB, cand: AABB) -> float:
	var orig_end := orig.position + orig.size
	var cand_end := cand.position + cand.size
	return maxf(
		maxf(
			maxf(cand.position.x - orig.position.x, orig_end.x - cand_end.x),
			maxf(cand.position.y - orig.position.y, orig_end.y - cand_end.y)
		),
		maxf(cand.position.z - orig.position.z, orig_end.z - cand_end.z)
	)


## Decimates one anatomical sub-mesh via `ImporterMesh.generate_lods()` while rejecting any LOD
## that shrinks its AABB by more than `max_shrink_m` on any face (prevents fingertip/ferrule drop).
static func _decimate_indices_preserving_aabb(
	arr: Array, target_tris: int, max_shrink_m: float = 0.008
) -> PackedInt32Array:
	var orig_idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var orig_tris := orig_idx.size() / 3
	if orig_tris <= target_tris:
		return orig_idx

	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var orig_aabb := _indices_aabb(verts, orig_idx)

	var im := ImporterMesh.new()
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arr)
	im.generate_lods(PI, PI, [])
	var lod_count := im.get_surface_lod_count(0)
	if lod_count <= 0:
		return orig_idx

	var best_valid := PackedInt32Array()
	var best_valid_diff := 999999
	var best_valid_within_cap := false
	var fallback_cand := PackedInt32Array()
	var fallback_shrink := 0.015
	var cap_tris := float(target_tris) * 1.25

	for li in lod_count:
		var cand := im.get_surface_lod_indices(0, li)
		var cand_tris := cand.size() / 3
		if cand_tris <= 0:
			continue
		var shrink := _aabb_max_shrink(orig_aabb, _indices_aabb(verts, cand))
		if shrink > max_shrink_m:
			if shrink <= fallback_shrink and (fallback_cand.is_empty() or shrink < fallback_shrink):
				fallback_shrink = shrink
				fallback_cand = cand
			continue
		var diff := absi(cand_tris - target_tris)
		if float(cand_tris) <= cap_tris:
			if not best_valid_within_cap or diff < best_valid_diff:
				best_valid_within_cap = true
				best_valid_diff = diff
				best_valid = cand
		elif (
			not best_valid_within_cap
			and (best_valid.is_empty() or cand_tris < best_valid.size() / 3)
		):
			best_valid_diff = diff
			best_valid = cand

	if not best_valid.is_empty():
		return best_valid
	if not fallback_cand.is_empty():
		return fallback_cand
	return orig_idx


## Fast proxy builder reusing morph-invariant cached proxy topologies (`BaseBody` + silhouette
## garments): gathers baked CPU vertex positions directly in ~2 ms with zero `ImporterMesh` work.
static func build_shadow_ghost_proxy_fast(
	unstripped_body_arrays: Array,
	body_topo: Dictionary,
	garment_items: Array[Dictionary],
	bone_map: Dictionary,
	prop_items: Array[Dictionary] = []
) -> ArrayMesh:
	var p_verts := PackedVector3Array()
	var p_src_norms := PackedVector3Array()
	var p_bones := PackedInt32Array()
	var p_weights := PackedFloat32Array()
	var p_indices := PackedInt32Array()

	var replaced_info := Mpfb2LimbCuller.collect_replaced_bones_from_items(garment_items)
	var replaced_bone_indices := Mpfb2LimbCuller.resolve_bone_index_set(replaced_info, bone_map)
	var sole_match := Mpfb2LimbCuller.resolve_unilateral_sole_match_from_items(garment_items)
	var sole_match_slot := String(sole_match.get("slot", ""))
	var sole_drop_y := float(sole_match.get("drop_y", 0.0))
	var sole_knee_y := float(sole_match.get("knee_y", 0.0))
	var sole_ankle_y := float(sole_match.get("ankle_y", 0.0))

	if not unstripped_body_arrays.is_empty() and not body_topo.is_empty():
		var eff_body_topo := (
			Mpfb2LimbCuller.filter_proxy_topology_for_replaced_bones(
				body_topo, replaced_bone_indices
			)
			if not replaced_bone_indices.is_empty()
			else body_topo
		)
		if not eff_body_topo.is_empty():
			_append_proxy_from_topo(
				unstripped_body_arrays,
				eff_body_topo,
				PackedInt32Array(),
				p_verts,
				p_src_norms,
				p_bones,
				p_weights,
				p_indices
			)

	# Process prosthetic limbs before outer cloaks/hats so prosthetic hands, hooks, blades, and
	# sockets never lose silhouette budget under `effective_proxy_cap_tris()`.
	var proxy_cap := effective_proxy_cap_tris(prop_items)
	var chair_reserved_tris := _mobility_chair_proxy_tris(prop_items)
	var garment_cap := maxi(proxy_cap - chair_reserved_tris, PROXY_BODY_TARGET_TRIS)
	var ordered_items: Array[Dictionary] = []
	for item in garment_items:
		if Mpfb2LimbCuller.is_prosthetic_slot(String(item.get("slot", ""))):
			ordered_items.append(item)
	for item in garment_items:
		if not Mpfb2LimbCuller.is_prosthetic_slot(String(item.get("slot", ""))):
			ordered_items.append(item)

	for item in ordered_items:
		var gid := String(item["id"])
		var gslot := String(item.get("slot", ""))
		var gmanifest: Dictionary = item.get("manifest", {}) as Dictionary
		var default_target := proxy_silhouette_target(gid, gmanifest)
		if default_target <= 0:
			continue
		var rem := garment_cap - (p_indices.size() / 3)
		if rem < 80:
			break
		var target_tris := mini(default_target, rem)
		var tpl_entries: Array = item.get("tpl_entries", [])
		if tpl_entries.is_empty():
			continue
		var entry := tpl_entries[0] as Dictionary
		var src_tpl_mesh := entry.get("mesh") as Mesh
		var skin_binds: Array = entry.get("skin_binds", []) as Array
		var surf_list: Array = []
		var baked_surfaces: Array = item.get("baked_surfaces", [])
		if not baked_surfaces.is_empty() and not (baked_surfaces[0] as Array).is_empty():
			surf_list = baked_surfaces[0] as Array
		else:
			var baked_meshes: Array = item.get("baked_meshes", [])
			if not baked_meshes.is_empty() and baked_meshes[0] is Mesh:
				var bm := baked_meshes[0] as Mesh
				for s in bm.get_surface_count():
					surf_list.append(bm.surface_get_arrays(s))
		if surf_list.is_empty() or (surf_list[0] as Array).is_empty():
			continue
		if not sole_match_slot.is_empty() and gslot == sole_match_slot:
			var extended_list: Array = []
			for s_arr in surf_list:
				extended_list.append(
					Mpfb2LimbCuller.extend_prosthetic_leg_arrays_for_sole_drop(
						s_arr as Array, sole_drop_y, sole_knee_y, sole_ankle_y
					)
				)
			surf_list = extended_list
		var glb_path := String(item.get("glb_path", gid))
		var is_prosthetic := Mpfb2LimbCuller.is_prosthetic_slot(gslot)
		var g_topo: Dictionary = {}
		if is_prosthetic:
			var multi_prefix := "g|%s|0|all" % glb_path
			if target_tris < default_target:
				var default_topo := Mpfb2AssetCache.get_cached_proxy_topology(
					"%s|%d" % [multi_prefix, default_target]
				)
				if not default_topo.is_empty():
					var default_tris := (default_topo["indices"] as PackedInt32Array).size() / 3
					if default_tris <= target_tris:
						g_topo = default_topo
			if g_topo.is_empty():
				g_topo = Mpfb2AssetCache.get_or_build_prosthetic_proxy_topology(
					"%s|%d" % [multi_prefix, target_tris],
					glb_path,
					src_tpl_mesh,
					surf_list.size(),
					skin_binds,
					target_tris
				)
		else:
			var surface_key := "g|%s|0|0" % glb_path
			if target_tris < default_target:
				var default_topo := Mpfb2AssetCache.get_cached_proxy_topology(
					"%s|%d" % [surface_key, default_target]
				)
				if not default_topo.is_empty():
					var default_tris := (default_topo["indices"] as PackedInt32Array).size() / 3
					if default_tris <= target_tris:
						g_topo = default_topo
			if g_topo.is_empty():
				g_topo = Mpfb2AssetCache.get_or_build_proxy_topology(
					"%s|%d" % [surface_key, target_tris],
					surface_key,
					src_tpl_mesh,
					0,
					target_tris,
					[]
				)
		if g_topo.is_empty():
			continue
		var remap := build_bone_remap(skin_binds, bone_map)
		if not replaced_bone_indices.is_empty():
			var garment_rep := Mpfb2LimbCuller.resolve_garment_replaced_bone_indices(
				gslot, gmanifest, replaced_info, bone_map
			)
			if not garment_rep.is_empty():
				g_topo = Mpfb2LimbCuller.filter_proxy_topology_for_replaced_bones(
					g_topo, garment_rep, remap
				)
				if g_topo.is_empty():
					continue
		if g_topo.has("old_surfs"):
			_append_proxy_from_topo_multi(
				surf_list, g_topo, remap, p_verts, p_src_norms, p_bones, p_weights, p_indices
			)
		else:
			_append_proxy_from_topo(
				surf_list[0] as Array,
				g_topo,
				remap,
				p_verts,
				p_src_norms,
				p_bones,
				p_weights,
				p_indices
			)

	# Append rigid/multi-bone prop ProxyHulls so ShadowProxy & TokenGhost A2 outlines include
	# swords, shields, backpacks, wings, and animated wheelchairs at +0 draw calls & +0 nodes!
	var id_remap := PackedInt32Array()
	for pitem in prop_items:
		var pparts: Array = pitem.get("proxy_parts", [])
		if not pparts.is_empty():
			for part_v in pparts:
				var part_arr: Array = (part_v as Dictionary).get("arrays", [])
				if part_arr.is_empty():
					continue
				var pidx_p: Variant = part_arr[Mesh.ARRAY_INDEX]
				if not (pidx_p is PackedInt32Array) or (pidx_p as PackedInt32Array).is_empty():
					continue
				_append_proxy_part(
					part_arr,
					pidx_p as PackedInt32Array,
					id_remap,
					p_verts,
					p_src_norms,
					p_bones,
					p_weights,
					p_indices
				)
			continue
		var parr: Array = pitem.get("proxy_arrays", [])
		if parr.is_empty():
			continue
		var pidx_v: Variant = parr[Mesh.ARRAY_INDEX]
		if not (pidx_v is PackedInt32Array) or (pidx_v as PackedInt32Array).is_empty():
			continue
		_append_proxy_part(
			parr,
			pidx_v as PackedInt32Array,
			id_remap,
			p_verts,
			p_src_norms,
			p_bones,
			p_weights,
			p_indices
		)

	if p_verts.is_empty() or p_indices.is_empty():
		return ArrayMesh.new()

	var p_norms := _compute_welded_smooth_normals(p_verts, p_src_norms, p_indices)
	var out_arr: Array = []
	out_arr.resize(Mesh.ARRAY_MAX)
	out_arr[Mesh.ARRAY_VERTEX] = p_verts
	out_arr[Mesh.ARRAY_NORMAL] = p_norms
	out_arr[Mesh.ARRAY_BONES] = p_bones
	out_arr[Mesh.ARRAY_WEIGHTS] = p_weights
	out_arr[Mesh.ARRAY_INDEX] = p_indices

	var proxy_mesh := ArrayMesh.new()
	proxy_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out_arr)
	proxy_mesh.surface_set_name(0, "ShadowGhostProxy")
	return proxy_mesh


static func _append_proxy_from_topo(
	src_arr: Array,
	topo: Dictionary,
	bone_remap: PackedInt32Array,
	dst_verts: PackedVector3Array,
	dst_src_norms: PackedVector3Array,
	dst_bones: PackedInt32Array,
	dst_weights: PackedFloat32Array,
	dst_indices: PackedInt32Array
) -> void:
	var old_verts: PackedInt32Array = topo["old_verts"]
	var part_indices: PackedInt32Array = topo["indices"]
	var topo_bones: PackedInt32Array = topo["bones"]
	var topo_weights: PackedFloat32Array = topo["weights"]
	var nv := old_verts.size()
	if nv == 0 or part_indices.is_empty():
		return

	var src_verts: PackedVector3Array = src_arr[Mesh.ARRAY_VERTEX]
	var src_norms_v: Variant = src_arr[Mesh.ARRAY_NORMAL]
	var has_sn := (
		src_norms_v is PackedVector3Array
		and (src_norms_v as PackedVector3Array).size() == src_verts.size()
	)
	var src_norms: PackedVector3Array = (
		src_norms_v as PackedVector3Array if has_sn else PackedVector3Array()
	)

	var base_v := dst_verts.size()
	dst_verts.resize(base_v + nv)
	dst_src_norms.resize(base_v + nv)
	for ni in nv:
		var oi := old_verts[ni]
		dst_verts[base_v + ni] = src_verts[oi]
		dst_src_norms[base_v + ni] = src_norms[oi] if has_sn else Vector3.UP

	var b_off := dst_bones.size()
	dst_bones.resize(b_off + nv * 4)
	dst_weights.resize(b_off + nv * 4)
	var remap_len := bone_remap.size()
	if remap_len > 0:
		for i in nv * 4:
			var bid := topo_bones[i]
			dst_bones[b_off + i] = bone_remap[bid] if (bid >= 0 and bid < remap_len) else bid
			dst_weights[b_off + i] = topo_weights[i]
	else:
		for i in nv * 4:
			dst_bones[b_off + i] = topo_bones[i]
			dst_weights[b_off + i] = topo_weights[i]

	var i_off := dst_indices.size()
	dst_indices.resize(i_off + part_indices.size())
	for i in part_indices.size():
		dst_indices[i_off + i] = base_v + part_indices[i]


static func _append_proxy_from_topo_multi(
	surf_list: Array,
	topo: Dictionary,
	bone_remap: PackedInt32Array,
	dst_verts: PackedVector3Array,
	dst_src_norms: PackedVector3Array,
	dst_bones: PackedInt32Array,
	dst_weights: PackedFloat32Array,
	dst_indices: PackedInt32Array
) -> void:
	var old_surfs: PackedByteArray = topo["old_surfs"]
	var old_verts: PackedInt32Array = topo["old_verts"]
	var part_indices: PackedInt32Array = topo["indices"]
	var topo_bones: PackedInt32Array = topo["bones"]
	var topo_weights: PackedFloat32Array = topo["weights"]
	var nv := old_verts.size()
	if nv == 0 or part_indices.is_empty() or old_surfs.size() != nv:
		return

	var sc := surf_list.size()
	var s_verts: Array[PackedVector3Array] = []
	var s_norms: Array[PackedVector3Array] = []
	var s_has_n: Array[bool] = []
	for s in sc:
		var arr := surf_list[s] as Array
		var sv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var sn_v: Variant = arr[Mesh.ARRAY_NORMAL]
		var hn := sn_v is PackedVector3Array and (sn_v as PackedVector3Array).size() == sv.size()
		s_verts.append(sv)
		s_norms.append(sn_v as PackedVector3Array if hn else PackedVector3Array())
		s_has_n.append(hn)

	var base_v := dst_verts.size()
	dst_verts.resize(base_v + nv)
	dst_src_norms.resize(base_v + nv)
	for ni in nv:
		var si := old_surfs[ni]
		var oi := old_verts[ni]
		dst_verts[base_v + ni] = s_verts[si][oi]
		dst_src_norms[base_v + ni] = s_norms[si][oi] if s_has_n[si] else Vector3.UP

	var b_off := dst_bones.size()
	dst_bones.resize(b_off + nv * 4)
	dst_weights.resize(b_off + nv * 4)
	var remap_len := bone_remap.size()
	if remap_len > 0:
		for i in nv * 4:
			var bid := topo_bones[i]
			dst_bones[b_off + i] = bone_remap[bid] if (bid >= 0 and bid < remap_len) else bid
			dst_weights[b_off + i] = topo_weights[i]
	else:
		for i in nv * 4:
			dst_bones[b_off + i] = topo_bones[i]
			dst_weights[b_off + i] = topo_weights[i]

	var i_off := dst_indices.size()
	dst_indices.resize(i_off + part_indices.size())
	for i in part_indices.size():
		dst_indices[i_off + i] = base_v + part_indices[i]


## Builds one ~1.5K-2.4K-tri smooth-normal skinned proxy mesh combining watertight unstripped
## `BaseBody` + silhouette-defining garments (excluding hair cards & tiny inner trims), sharing
## the token's canonical 53-bone `Skin`. Used for both `SHADOWS_ONLY` shadows and A2 ghosting.
static func build_shadow_ghost_proxy(
	unstripped_baked_body: ArrayMesh,
	garment_items: Array[Dictionary],
	bone_map: Dictionary,
	skeleton: Skeleton3D = null
) -> ArrayMesh:
	var p_verts := PackedVector3Array()
	var p_src_norms := PackedVector3Array()
	var p_bones := PackedInt32Array()
	var p_weights := PackedFloat32Array()
	var p_indices := PackedInt32Array()

	var replaced_info := Mpfb2LimbCuller.collect_replaced_bones_from_items(garment_items)
	var replaced_bone_indices := Mpfb2LimbCuller.resolve_bone_index_set(replaced_info, bone_map)
	var sole_match := Mpfb2LimbCuller.resolve_unilateral_sole_match_from_items(garment_items)
	var sole_match_slot := String(sole_match.get("slot", ""))
	var sole_drop_y := float(sole_match.get("drop_y", 0.0))
	var sole_knee_y := float(sole_match.get("knee_y", 0.0))
	var sole_ankle_y := float(sole_match.get("ankle_y", 0.0))

	# 1. Watertight decimated BaseBody hull (~1.5K tris) with bone-radial outward winding fix
	# (base_body.glb has inward winding on garment-covered torso/limb shells; flipping those
	# triangles outward makes both SHADOWS_ONLY shadow maps and A2 normal-extruded outlines solid).
	if unstripped_baked_body != null and unstripped_baked_body.get_surface_count() > 0:
		var barr := unstripped_baked_body.surface_get_arrays(0)
		var b_idx := _decimate_indices_importer(barr, PROXY_BODY_TARGET_TRIS)
		var id_remap := PackedInt32Array()
		if not replaced_bone_indices.is_empty():
			b_idx = Mpfb2LimbCuller.filter_indices_for_replaced_bones(
				barr, b_idx, id_remap, replaced_bone_indices
			)
		_append_proxy_part(
			barr, b_idx, id_remap, p_verts, p_src_norms, p_bones, p_weights, p_indices
		)
		if skeleton != null:
			_fix_body_proxy_winding_outward(p_verts, p_bones, p_weights, p_indices, skeleton)

	# 2. Silhouette-defining garments: prosthetics first (combining ALL surfaces & preserving
	# hands/blades/pegs/sockets), then outer garments (cloaks, robes, dresses, coats, hats).
	var ordered_items: Array[Dictionary] = []
	for item in garment_items:
		if Mpfb2LimbCuller.is_prosthetic_slot(String(item.get("slot", ""))):
			ordered_items.append(item)
	for item in garment_items:
		if not Mpfb2LimbCuller.is_prosthetic_slot(String(item.get("slot", ""))):
			ordered_items.append(item)

	for item in ordered_items:
		var gid := String(item["id"])
		var gslot := String(item.get("slot", ""))
		var gmanifest: Dictionary = item.get("manifest", {}) as Dictionary
		var target_tris := proxy_silhouette_target(gid, gmanifest)
		if target_tris <= 0:
			continue
		var rem := PROXY_TOTAL_CAP_TRIS - (p_indices.size() / 3)
		if rem < 80:
			break
		target_tris = mini(target_tris, rem)
		var baked_meshes: Array = item["baked_meshes"]
		var tpl_entries: Array = item["tpl_entries"]
		if baked_meshes.is_empty() or tpl_entries.is_empty():
			continue
		var mesh := baked_meshes[0] as Mesh
		if mesh == null or mesh.get_surface_count() == 0:
			continue
		var entry := tpl_entries[0] as Dictionary
		var skin_binds: Array = entry.get("skin_binds", []) as Array
		var remap := build_bone_remap(skin_binds, bone_map)
		if Mpfb2LimbCuller.is_prosthetic_slot(gslot):
			var surf_list: Array = []
			for s in mesh.get_surface_count():
				var sarr := mesh.surface_get_arrays(s)
				if not sole_match_slot.is_empty() and gslot == sole_match_slot:
					sarr = Mpfb2LimbCuller.extend_prosthetic_leg_arrays_for_sole_drop(
						sarr, sole_drop_y, sole_knee_y, sole_ankle_y
					)
				surf_list.append(sarr)
			var p_topo := build_prosthetic_proxy_topology(surf_list, skin_binds, target_tris)
			if not p_topo.is_empty():
				_append_proxy_from_topo_multi(
					surf_list, p_topo, remap, p_verts, p_src_norms, p_bones, p_weights, p_indices
				)
			continue
		# Surface 0 holds the main cloth/felt/armor hull (trim/clasp/band are secondary surfaces).
		var arr := mesh.surface_get_arrays(0)
		if arr.is_empty():
			continue
		var g_idx := _decimate_indices_importer(arr, target_tris)
		if not replaced_bone_indices.is_empty():
			var garment_rep := Mpfb2LimbCuller.resolve_garment_replaced_bone_indices(
				gslot, gmanifest, replaced_info, bone_map
			)
			if not garment_rep.is_empty():
				g_idx = Mpfb2LimbCuller.filter_indices_for_replaced_bones(
					arr, g_idx, remap, garment_rep
				)
		_append_proxy_part(arr, g_idx, remap, p_verts, p_src_norms, p_bones, p_weights, p_indices)

	if p_verts.is_empty() or p_indices.is_empty():
		return ArrayMesh.new()

	var p_norms := _compute_welded_smooth_normals(p_verts, p_src_norms, p_indices)
	var out_arr: Array = []
	out_arr.resize(Mesh.ARRAY_MAX)
	out_arr[Mesh.ARRAY_VERTEX] = p_verts
	out_arr[Mesh.ARRAY_NORMAL] = p_norms
	out_arr[Mesh.ARRAY_BONES] = p_bones
	out_arr[Mesh.ARRAY_WEIGHTS] = p_weights
	out_arr[Mesh.ARRAY_INDEX] = p_indices

	var proxy_mesh := ArrayMesh.new()
	proxy_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out_arr)
	proxy_mesh.surface_set_name(0, "ShadowGhostProxy")
	return proxy_mesh


static func effective_proxy_cap_tris(prop_items: Array[Dictionary] = []) -> int:
	for pitem in prop_items:
		if String(pitem.get("slot", "")) == "mobility_chair":
			return PROXY_TOTAL_CAP_TRIS_WHEELCHAIR
	return PROXY_TOTAL_CAP_TRIS


static func _mobility_chair_proxy_tris(prop_items: Array[Dictionary]) -> int:
	var tris := 0
	for pitem in prop_items:
		if String(pitem.get("slot", "")) != "mobility_chair":
			continue
		var pparts: Array = pitem.get("proxy_parts", [])
		if not pparts.is_empty():
			for part_v in pparts:
				var parr: Array = (part_v as Dictionary).get("arrays", [])
				if parr.size() > Mesh.ARRAY_INDEX and parr[Mesh.ARRAY_INDEX] is PackedInt32Array:
					tris += (parr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		else:
			var parr: Array = pitem.get("proxy_arrays", [])
			if parr.size() > Mesh.ARRAY_INDEX and parr[Mesh.ARRAY_INDEX] is PackedInt32Array:
				tris += (parr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	return tris


static func proxy_silhouette_target(gid: String, manifest: Dictionary) -> int:
	if bool(manifest.get("mask_only", false)):
		return 0
	if PROXY_SILHOUETTE_GARMENTS.has(gid):
		return int(PROXY_SILHOUETTE_GARMENTS[gid])
	var raw_tris := int(manifest.get("proxy_silhouette_tris", 0))
	if raw_tris > 0:
		return raw_tris
	if bool(manifest.get("proxy_silhouette", false)):
		return GarmentCatalog.DEFAULT_PROXY_SILHOUETTE_TRIS
	if Mpfb2LimbCuller.is_prosthetic_slot(String(manifest.get("slot", ""))):
		return Mpfb2LimbCuller.DEFAULT_PROSTHETIC_PROXY_TRIS
	return 0


static func _resolve_surface_tint(
	src_mat: Material,
	mname: String,
	tint_names: Array,
	mat_tints: Dictionary,
	fallback_tint: Variant
) -> Color:
	if not mname.is_empty() and mat_tints.has(mname) and mat_tints[mname] is Color:
		return mat_tints[mname] as Color
	if fallback_tint is Color and (tint_names.is_empty() or tint_names.has(mname)):
		return fallback_tint as Color
	if src_mat is StandardMaterial3D:
		return (src_mat as StandardMaterial3D).albedo_color
	return Color.WHITE


static func _collect_authentic_tints(
	primary_tints: PackedColorArray, accent_tints: PackedColorArray, hair_tints: PackedColorArray
) -> PackedColorArray:
	var out := PackedColorArray()
	var has_non_foliage_primary := false
	for c in primary_tints:
		out.append(c)
		var is_leafy := (
			c.s > 0.25 and c.h > TokenColors.FOLIAGE_HUE_MIN and c.h < TokenColors.FOLIAGE_HUE_MAX
		)
		if not is_leafy and c.s >= 0.20 and c.v >= 0.20:
			has_non_foliage_primary = true
	if not has_non_foliage_primary:
		for c in hair_tints:
			out.append(c)
		for c in accent_tints:
			out.append(c)
	return out


static func _make_merge_buf(with_uv2: bool) -> Dictionary:
	return {
		"verts": PackedVector3Array(),
		"norms": PackedVector3Array(),
		"tangs": PackedFloat32Array(),
		"uv0": PackedVector2Array(),
		"uv2": PackedVector2Array(),
		"cols": PackedColorArray(),
		"bones": PackedInt32Array(),
		"weights": PackedFloat32Array(),
		"indices": PackedInt32Array(),
		"with_uv2": with_uv2,
	}


static func _finalize_merge_buf(buf: Dictionary, surf_name: String, mat: Material) -> ArrayMesh:
	var verts: PackedVector3Array = buf["verts"]
	var indices: PackedInt32Array = buf["indices"]
	if verts.is_empty() or indices.is_empty():
		return null
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = buf["norms"]
	arr[Mesh.ARRAY_TANGENT] = buf["tangs"]
	arr[Mesh.ARRAY_TEX_UV] = buf["uv0"]
	if bool(buf["with_uv2"]):
		arr[Mesh.ARRAY_TEX_UV2] = buf["uv2"]
	arr[Mesh.ARRAY_COLOR] = buf["cols"]
	arr[Mesh.ARRAY_BONES] = buf["bones"]
	arr[Mesh.ARRAY_WEIGHTS] = buf["weights"]
	arr[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	Mpfb2AsyncLod.register_cpu_arrays(mesh, arr)
	mesh.surface_set_name(0, surf_name)
	if mat != null:
		mesh.surface_set_material(0, mat)
	return mesh


static func _append_surface(
	arr: Array, remap: PackedInt32Array, vert_color: Color, uv2_val: Vector2, dst: Dictionary
) -> void:
	var dst_verts: PackedVector3Array = dst["verts"]
	var dst_norms: PackedVector3Array = dst["norms"]
	var dst_tangs: PackedFloat32Array = dst["tangs"]
	var dst_uv0: PackedVector2Array = dst["uv0"]
	var dst_uv2: PackedVector2Array = dst["uv2"]
	var dst_cols: PackedColorArray = dst["cols"]
	var dst_bones: PackedInt32Array = dst["bones"]
	var dst_weights: PackedFloat32Array = dst["weights"]
	var dst_indices: PackedInt32Array = dst["indices"]
	var write_uv2 := bool(dst["with_uv2"])

	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var vcount := verts.size()
	var base_v := dst_verts.size()
	dst_verts.append_array(verts)

	var norms_v: Variant = arr[Mesh.ARRAY_NORMAL]
	if norms_v is PackedVector3Array and (norms_v as PackedVector3Array).size() == vcount:
		dst_norms.append_array(norms_v as PackedVector3Array)
	else:
		var filler_n := PackedVector3Array()
		filler_n.resize(vcount)
		filler_n.fill(Vector3.UP)
		dst_norms.append_array(filler_n)

	var tangs_v: Variant = arr[Mesh.ARRAY_TANGENT]
	if tangs_v is PackedFloat32Array and (tangs_v as PackedFloat32Array).size() == vcount * 4:
		dst_tangs.append_array(tangs_v as PackedFloat32Array)
	else:
		var filler_t := PackedFloat32Array()
		filler_t.resize(vcount * 4)
		for i in vcount:
			filler_t[i * 4] = 1.0
			filler_t[i * 4 + 3] = 1.0
		dst_tangs.append_array(filler_t)

	var uv0_v: Variant = arr[Mesh.ARRAY_TEX_UV]
	if uv0_v is PackedVector2Array and (uv0_v as PackedVector2Array).size() == vcount:
		dst_uv0.append_array(uv0_v as PackedVector2Array)
	else:
		var filler_u := PackedVector2Array()
		filler_u.resize(vcount)
		dst_uv0.append_array(filler_u)

	if write_uv2:
		var uv2_chunk := PackedVector2Array()
		uv2_chunk.resize(vcount)
		uv2_chunk.fill(uv2_val)
		dst_uv2.append_array(uv2_chunk)

	var col_chunk := PackedColorArray()
	col_chunk.resize(vcount)
	col_chunk.fill(vert_color)
	dst_cols.append_array(col_chunk)

	var src_bones: PackedInt32Array = arr[Mesh.ARRAY_BONES]
	var src_weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
	var b_off := dst_bones.size()
	dst_bones.resize(b_off + vcount * 4)
	dst_weights.resize(b_off + vcount * 4)
	var remap_len := remap.size()
	for i in vcount * 4:
		var old_b := src_bones[i]
		dst_bones[b_off + i] = remap[old_b] if (old_b >= 0 and old_b < remap_len) else old_b
		dst_weights[b_off + i] = src_weights[i]

	var src_idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var i_off := dst_indices.size()
	dst_indices.resize(i_off + src_idx.size())
	for i in src_idx.size():
		dst_indices[i_off + i] = src_idx[i] + base_v

	dst["verts"] = dst_verts
	dst["norms"] = dst_norms
	dst["tangs"] = dst_tangs
	dst["uv0"] = dst_uv0
	dst["uv2"] = dst_uv2
	dst["cols"] = dst_cols
	dst["bones"] = dst_bones
	dst["weights"] = dst_weights
	dst["indices"] = dst_indices


static func _decimate_indices_importer(arr: Array, target_tris: int) -> PackedInt32Array:
	var orig_idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	if orig_idx.size() / 3 <= target_tris:
		return orig_idx

	var im := ImporterMesh.new()
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arr)
	im.generate_lods(deg_to_rad(60.0), deg_to_rad(60.0), [])
	var lod_count := im.get_surface_lod_count(0)
	if lod_count <= 0:
		return orig_idx

	var best_idx := orig_idx
	var best_diff := absi(orig_idx.size() / 3 - target_tris)
	var best_within_cap := false
	var cap_tris := float(target_tris) * 1.18
	for li in lod_count:
		var cand := im.get_surface_lod_indices(0, li)
		var cand_tris := cand.size() / 3
		if cand_tris <= 0:
			continue
		var diff := absi(cand_tris - target_tris)
		# Prefer the closest LOD within the 1.18x target cap; only keep an over-cap LOD if
		# no within-cap LOD exists.
		if float(cand_tris) <= cap_tris:
			if not best_within_cap or diff < best_diff:
				best_within_cap = true
				best_diff = diff
				best_idx = cand
		elif not best_within_cap and best_idx == orig_idx and cand_tris < orig_idx.size() / 3:
			best_diff = diff
			best_idx = cand
	return best_idx


static func _decimate_preserving_uv2_face(arr: Array, nonface_target_tris: int) -> PackedInt32Array:
	var uv2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2]
	var indices: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var face_indices := PackedInt32Array()
	var other_indices := PackedInt32Array()

	for ti in range(0, indices.size(), 3):
		var i0 := indices[ti]
		var i1 := indices[ti + 1]
		var i2 := indices[ti + 2]
		if _is_face_uv2(uv2[i0]) or _is_face_uv2(uv2[i1]) or _is_face_uv2(uv2[i2]):
			face_indices.append(i0)
			face_indices.append(i1)
			face_indices.append(i2)
		else:
			other_indices.append(i0)
			other_indices.append(i1)
			other_indices.append(i2)

	if other_indices.size() / 3 <= nonface_target_tris:
		return indices

	var other_arr := arr.duplicate()
	other_arr[Mesh.ARRAY_INDEX] = other_indices
	var dec_other := _decimate_indices_importer(other_arr, nonface_target_tris)
	var combined := PackedInt32Array()
	combined.resize(face_indices.size() + dec_other.size())
	for i in face_indices.size():
		combined[i] = face_indices[i]
	var off := face_indices.size()
	for i in dec_other.size():
		combined[off + i] = dec_other[i]
	return combined


static func _is_face_uv2(uv: Vector2) -> bool:
	return uv.x > 0.01 and uv.x < 0.99 and uv.y > 0.01 and uv.y < 0.99


static func _compact_surface_arrays(src_arr: Array, kept_indices: PackedInt32Array) -> Dictionary:
	var src_verts: PackedVector3Array = src_arr[Mesh.ARRAY_VERTEX]
	var vcount := src_verts.size()
	var remap := PackedInt32Array()
	remap.resize(vcount)
	remap.fill(-1)

	var old_verts := PackedInt32Array()
	var new_indices := PackedInt32Array()
	new_indices.resize(kept_indices.size())
	for i in kept_indices.size():
		var oi := kept_indices[i]
		var ni := remap[oi]
		if ni < 0:
			ni = old_verts.size()
			remap[oi] = ni
			old_verts.append(oi)
		new_indices[i] = ni

	var nv := old_verts.size()
	var dst_arr: Array = []
	dst_arr.resize(Mesh.ARRAY_MAX)

	var dst_verts := PackedVector3Array()
	dst_verts.resize(nv)
	for ni in nv:
		dst_verts[ni] = src_verts[old_verts[ni]]
	dst_arr[Mesh.ARRAY_VERTEX] = dst_verts

	var src_norms_v: Variant = src_arr[Mesh.ARRAY_NORMAL]
	if src_norms_v is PackedVector3Array and (src_norms_v as PackedVector3Array).size() == vcount:
		var src_n: PackedVector3Array = src_norms_v
		var dst_n := PackedVector3Array()
		dst_n.resize(nv)
		for ni in nv:
			dst_n[ni] = src_n[old_verts[ni]]
		dst_arr[Mesh.ARRAY_NORMAL] = dst_n

	var src_tangs_v: Variant = src_arr[Mesh.ARRAY_TANGENT]
	if (
		src_tangs_v is PackedFloat32Array
		and (src_tangs_v as PackedFloat32Array).size() == vcount * 4
	):
		var src_t: PackedFloat32Array = src_tangs_v
		var dst_t := PackedFloat32Array()
		dst_t.resize(nv * 4)
		for ni in nv:
			var o4 := old_verts[ni] * 4
			var d4 := ni * 4
			dst_t[d4] = src_t[o4]
			dst_t[d4 + 1] = src_t[o4 + 1]
			dst_t[d4 + 2] = src_t[o4 + 2]
			dst_t[d4 + 3] = src_t[o4 + 3]
		dst_arr[Mesh.ARRAY_TANGENT] = dst_t

	var src_uv0_v: Variant = src_arr[Mesh.ARRAY_TEX_UV]
	if src_uv0_v is PackedVector2Array and (src_uv0_v as PackedVector2Array).size() == vcount:
		var src_u: PackedVector2Array = src_uv0_v
		var dst_u := PackedVector2Array()
		dst_u.resize(nv)
		for ni in nv:
			dst_u[ni] = src_u[old_verts[ni]]
		dst_arr[Mesh.ARRAY_TEX_UV] = dst_u

	var src_uv2_v: Variant = src_arr[Mesh.ARRAY_TEX_UV2]
	if src_uv2_v is PackedVector2Array and (src_uv2_v as PackedVector2Array).size() == vcount:
		var src_u2: PackedVector2Array = src_uv2_v
		var dst_u2 := PackedVector2Array()
		dst_u2.resize(nv)
		for ni in nv:
			dst_u2[ni] = src_u2[old_verts[ni]]
		dst_arr[Mesh.ARRAY_TEX_UV2] = dst_u2

	var src_col_v: Variant = src_arr[Mesh.ARRAY_COLOR]
	if src_col_v is PackedColorArray and (src_col_v as PackedColorArray).size() == vcount:
		var src_c: PackedColorArray = src_col_v
		var dst_c := PackedColorArray()
		dst_c.resize(nv)
		for ni in nv:
			dst_c[ni] = src_c[old_verts[ni]]
		dst_arr[Mesh.ARRAY_COLOR] = dst_c

	var src_b_v: Variant = src_arr[Mesh.ARRAY_BONES]
	var src_w_v: Variant = src_arr[Mesh.ARRAY_WEIGHTS]
	var flags := 0
	if src_b_v is PackedInt32Array and src_w_v is PackedFloat32Array:
		var sb: PackedInt32Array = src_b_v
		var sw: PackedFloat32Array = src_w_v
		if not sb.is_empty() and sb.size() == sw.size():
			var stride := sb.size() / vcount
			if stride == 8:
				flags = Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
			var db := PackedInt32Array()
			var dw := PackedFloat32Array()
			db.resize(nv * stride)
			dw.resize(nv * stride)
			for ni in nv:
				var oi := old_verts[ni] * stride
				var di := ni * stride
				for s in stride:
					db[di + s] = sb[oi + s]
					dw[di + s] = sw[oi + s]
			dst_arr[Mesh.ARRAY_BONES] = db
			dst_arr[Mesh.ARRAY_WEIGHTS] = dw

	dst_arr[Mesh.ARRAY_INDEX] = new_indices
	return {"reduced": true, "arrays": dst_arr, "flags": flags}


static func _append_proxy_part(
	src_arr: Array,
	part_indices: PackedInt32Array,
	bone_remap: PackedInt32Array,
	dst_verts: PackedVector3Array,
	dst_src_norms: PackedVector3Array,
	dst_bones: PackedInt32Array,
	dst_weights: PackedFloat32Array,
	dst_indices: PackedInt32Array
) -> void:
	if part_indices.is_empty():
		return
	var src_verts: PackedVector3Array = src_arr[Mesh.ARRAY_VERTEX]
	var src_norms_v: Variant = src_arr[Mesh.ARRAY_NORMAL]
	var has_sn := (
		src_norms_v is PackedVector3Array
		and (src_norms_v as PackedVector3Array).size() == src_verts.size()
	)
	var src_norms: PackedVector3Array = (
		src_norms_v as PackedVector3Array if has_sn else PackedVector3Array()
	)
	var src_bones: PackedInt32Array = src_arr[Mesh.ARRAY_BONES]
	var src_weights: PackedFloat32Array = src_arr[Mesh.ARRAY_WEIGHTS]
	var vcount := src_verts.size()
	var local_remap := PackedInt32Array()
	local_remap.resize(vcount)
	local_remap.fill(-1)

	var used_old := PackedInt32Array()
	var base_v := dst_verts.size()
	var i_off := dst_indices.size()
	dst_indices.resize(i_off + part_indices.size())
	for i in part_indices.size():
		var oi := part_indices[i]
		var ni := local_remap[oi]
		if ni < 0:
			ni = used_old.size()
			local_remap[oi] = ni
			used_old.append(oi)
		dst_indices[i_off + i] = base_v + ni

	var nv := used_old.size()
	dst_verts.resize(base_v + nv)
	dst_src_norms.resize(base_v + nv)
	var b_off := dst_bones.size()
	dst_bones.resize(b_off + nv * 4)
	dst_weights.resize(b_off + nv * 4)
	var bremap_len := bone_remap.size()
	for ni in nv:
		var oi := used_old[ni]
		dst_verts[base_v + ni] = src_verts[oi]
		dst_src_norms[base_v + ni] = src_norms[oi] if has_sn else Vector3.UP
		var ob := oi * 4
		var db := b_off + ni * 4
		for k in 4:
			var bid := src_bones[ob + k]
			dst_bones[db + k] = (
				bone_remap[bid] if (bremap_len > 0 and bid >= 0 and bid < bremap_len) else bid
			)
			dst_weights[db + k] = src_weights[ob + k]


## Ensures every triangle on the decimated BaseBody proxy hull winds outward away from its
## governing bone segment (correcting inside-out covered torso/limb shells in base_body.glb so
## both shadow casting and A2 clip-space normal extrusion expand outward smoothly).
static func _fix_body_proxy_winding_outward(
	verts: PackedVector3Array,
	bones: PackedInt32Array,
	weights: PackedFloat32Array,
	indices: PackedInt32Array,
	skeleton: Skeleton3D
) -> void:
	var bc := skeleton.get_bone_count()
	if bc == 0:
		return
	var bone_pos := PackedVector3Array()
	var bone_child_pos := PackedVector3Array()
	var has_child := PackedByteArray()
	bone_pos.resize(bc)
	bone_child_pos.resize(bc)
	has_child.resize(bc)
	has_child.fill(0)
	for bi in bc:
		bone_pos[bi] = skeleton.get_bone_global_rest(bi).origin
		bone_child_pos[bi] = bone_pos[bi]
	for bi in bc:
		var p := skeleton.get_bone_parent(bi)
		if p >= 0 and p < bc and has_child[p] == 0:
			bone_child_pos[p] = bone_pos[bi]
			has_child[p] = 1
	# For leaf bones (head, toes, fingertips), fall back to their parent segment.
	for bi in bc:
		if has_child[bi] == 0:
			var p := skeleton.get_bone_parent(bi)
			if p >= 0 and p < bc:
				bone_child_pos[bi] = bone_pos[p]

	_flip_inward_triangles(verts, bones, weights, indices, bone_pos, bone_child_pos)


static func _flip_inward_triangles(
	verts: PackedVector3Array,
	bones: PackedInt32Array,
	weights: PackedFloat32Array,
	indices: PackedInt32Array,
	bone_pos: PackedVector3Array,
	bone_child_pos: PackedVector3Array
) -> void:
	var bc := bone_pos.size()
	for ti in range(0, indices.size(), 3):
		var i0 := indices[ti]
		var i1 := indices[ti + 1]
		var i2 := indices[ti + 2]
		var v0 := verts[i0]
		var v1 := verts[i1]
		var v2 := verts[i2]
		var center := (v0 + v1 + v2) * (1.0 / 3.0)
		# Find dominant bone across the 3 vertices.
		var dom_b := 0
		var dom_w := -1.0
		for vi: int in [i0, i1, i2]:
			var off := vi * 4
			for k in 4:
				var w := weights[off + k]
				if w > dom_w:
					dom_w = w
					dom_b = bones[off + k]
		if dom_b < 0 or dom_b >= bc:
			continue
		var a := bone_pos[dom_b]
		var b := bone_child_pos[dom_b]
		var ab := b - a
		var ab_len2 := ab.length_squared()
		var axis_pt := a
		if ab_len2 > 1e-6:
			var t := clampf((center - a).dot(ab) / ab_len2, 0.0, 1.0)
			axis_pt = a + ab * t
		var radial := center - axis_pt
		if radial.length_squared() < 1e-6:
			continue
		var fn := (v2 - v0).cross(v1 - v0)
		if fn.dot(radial) < 0.0:
			indices[ti + 1] = i2
			indices[ti + 2] = i1


## Computes same-hemisphere position-welded smooth vertex normals: coincident UV-seam vertices
## weld smoothly (zero extrusion cracks in A2 stencil outlines), while thin double-sided cloth
## linings (cloaks/robes/hats with opposing normals within 0.5 mm) stay separated instead of
## canceling to zero.
static func _compute_welded_smooth_normals(
	verts: PackedVector3Array, src_norms: PackedVector3Array, indices: PackedInt32Array
) -> PackedVector3Array:
	var vcount := verts.size()
	# First compute per-vertex area-weighted smooth face normals on the decimated topology.
	var face_accum := PackedVector3Array()
	face_accum.resize(vcount)
	face_accum.fill(Vector3.ZERO)
	for ti in range(0, indices.size(), 3):
		var i0 := indices[ti]
		var i1 := indices[ti + 1]
		var i2 := indices[ti + 2]
		var fn := (verts[i2] - verts[i0]).cross(verts[i1] - verts[i0])
		face_accum[i0] += fn
		face_accum[i1] += fn
		face_accum[i2] += fn

	var base_norms := PackedVector3Array()
	base_norms.resize(vcount)
	for i in vcount:
		var fn := face_accum[i]
		if fn.length_squared() > 1e-12:
			base_norms[i] = fn.normalized()
		elif i < src_norms.size() and src_norms[i].length_squared() > 1e-8:
			base_norms[i] = src_norms[i].normalized()
		else:
			base_norms[i] = Vector3.UP

	# Weld coincident seam vertices that face the same hemisphere (dot > 0.15).
	var buckets: Dictionary = {}  # Vector3i -> Array[int] (vertex indices)
	var keys: Array[Vector3i] = []
	keys.resize(vcount)
	for i in vcount:
		var v := verts[i]
		var k := Vector3i(
			roundi(v.x * NORMAL_WELD_QUANT),
			roundi(v.y * NORMAL_WELD_QUANT),
			roundi(v.z * NORMAL_WELD_QUANT)
		)
		keys[i] = k
		if not buckets.has(k):
			buckets[k] = [i]
		else:
			(buckets[k] as Array).append(i)

	var out := PackedVector3Array()
	out.resize(vcount)
	for i in vcount:
		var ni := base_norms[i]
		var acc := ni
		var peers: Array = buckets[keys[i]]
		if peers.size() > 1:
			for j_v in peers:
				var j := int(j_v)
				if j == i:
					continue
				var nj := base_norms[j]
				if ni.dot(nj) > 0.15:
					acc += nj
		out[i] = acc.normalized() if acc.length_squared() > 1e-12 else ni
	return out
