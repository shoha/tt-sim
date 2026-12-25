class_name PainterTreeImpostorBake
extends RefCounted
## Bakes 8x8 (128x128/cell) hemispherical octahedral G-buffer atlases from live PainterTrees
## geometry (block-in masses, limb ribbons, and L0/L1 strokes) using an orthographic capture
## camera. Outputs two linear RGBA8 1024x1024 atlases per (species, bare_state):
##   atlas_a: R bit-packed (low 3 bits = role 0..4, high 5 bits = snow readiness 0..31),
##            G radial AO / tone bias (0.5 neutral), B palette variant, A hard alpha mask
##   atlas_b: RGB continuous 3D tree-local proxy normal (ln * 0.5 + 0.5),
##            A normalized view-ray depth offset (0..1)
## Also provides lossless ZSTD disk caching under Paths.DATA_ROOT keyed by species form hash.

const GRID := 8
const CELL_PX := 128
const ATLAS_PX := GRID * CELL_PX
const DILATE_RADIUS := 6
const DEFAULT_AGE := 0.6
const DEFAULT_OPENNESS := 0.28
const DEFAULT_SEED := 11
const RADIUS_PAD_M := 0.55
const BUSH_RADIUS_PAD_M := 0.15
const DEFAULT_BUSH_RADIUS_M := 0.90
const DEFAULT_BUSH_HEIGHT_M := 1.20
const BUSH_SLOT_PER_INST := 10
const BAKE_PX_M := 24.0 / 1080.0
const BAKE_LOD := 0.207
const BAKE_BLOCKIN_SHADER := "res://painter/shaders/painter_tree_impostor_bake_blockin.gdshader"
const BAKE_STROKE_SHADER := "res://painter/shaders/painter_tree_impostor_bake_stroke.gdshader"
const ROLES_PATH := "res://painter/trees/tree_roles.json"
const UNIFORMS_PATH := "res://painter/trees/tree_uniforms.json"
const MAP_W := 17
const BOUND_GROW := 2.5
const CACHE_SUBDIR := "tree_impostor_cache/"
const CACHE_MAGIC := 0x32495454  # "TTI2"
const BAKE_VERSION := 2
const HEADER_FLOATS := 10
const DIGEST_BYTES := 32

static var _env_sig := ""


## Hemispherical octahedral decode: grid uv in [0, 1]^2 -> unit direction with y >= 0.
static func hemi_oct_decode(uv: Vector2) -> Vector3:
	var f := uv * 2.0 - Vector2.ONE
	var o := Vector2(f.x + f.y, f.x - f.y) * 0.5
	var n := Vector3(o.x, 1.0 - absf(o.x) - absf(o.y), o.y)
	return n.normalized()


## Hemispherical octahedral encode: unit direction (y >= 0) -> grid uv in [0, 1]^2.
static func hemi_oct_encode(dir: Vector3) -> Vector2:
	var d := Vector3(dir.x, maxf(dir.y, 0.0), dir.z)
	var denom := maxf(absf(d.x) + absf(d.y) + absf(d.z), 1e-6)
	var p := d / denom
	var o := Vector2(p.x + p.z, p.x - p.z)
	return (o * 0.5 + Vector2(0.5, 0.5)).clamp(Vector2.ZERO, Vector2.ONE)


## Orthonormal capture camera basis for view direction `v_dir` (from tree center toward camera).
static func cell_basis(v_dir: Vector3) -> Basis:
	var ref_up := Vector3(0.0, 0.0, -1.0) if absf(v_dir.y) > 0.999 else Vector3.UP
	var right_v := ref_up.cross(v_dir).normalized()
	var up_v := v_dir.cross(right_v)
	return Basis(right_v, up_v, v_dir)


## Per-user disk cache directory (automatically isolated under Paths.DATA_ROOT in tests).
static func cache_dir() -> String:
	return Paths.DATA_ROOT + CACHE_SUBDIR


## Deterministic cache key for `(species, bare)` covering bake parameters, species form data,
## roles, uniforms, wide mode, and transitive bake shader sources.
static func cache_key(species: String, bare: bool) -> String:
	var is_bush := PainterTreeSpecies.is_bush(species)
	var sp_sig := (
		(
			"bush:r=%.3f|h=%.3f|pad=%.3f"
			% [DEFAULT_BUSH_RADIUS_M, DEFAULT_BUSH_HEIGHT_M, BUSH_RADIUS_PAD_M]
		)
		if is_bush
		else JSON.stringify(PainterTreeSpecies.data().get("species", {}).get(species, {}), "", true)
	)
	var sig := (
		"v%d|g%d|c%d|a%.3f|o%.3f|s%d|env=%s|%s|%d|%s"
		% [
			BAKE_VERSION,
			GRID,
			CELL_PX,
			DEFAULT_AGE,
			DEFAULT_OPENNESS,
			DEFAULT_SEED,
			_bake_env_signature(),
			species,
			1 if bare else 0,
			sp_sig,
		]
	)
	return "%s_%d_%s" % [_safe_stem(species), 1 if bare else 0, sig.sha256_text().substr(0, 16)]


static func _bake_env_signature() -> String:
	if not _env_sig.is_empty():
		return _env_sig
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(("wide=%d\n" % PainterTreeSpecies.wide()).to_utf8_buffer())
	ctx.update(FileAccess.get_file_as_string(ROLES_PATH).to_utf8_buffer())
	ctx.update(FileAccess.get_file_as_string(UNIFORMS_PATH).to_utf8_buffer())
	var sources := GraphicsWarmup.shader_sources_for(
		[BAKE_BLOCKIN_SHADER, BAKE_STROKE_SHADER],
		func(p: String) -> String: return FileAccess.get_file_as_string(p)
	)
	for s: String in sources:
		ctx.update(s.to_utf8_buffer())
	_env_sig = ctx.finish().hex_encode().substr(0, 16)
	return _env_sig


static func _safe_stem(text: String) -> String:
	var out := ""
	for i in text.length():
		var c := text.unicode_at(i)
		var ok := (
			(c >= 48 and c <= 57)
			or (c >= 65 and c <= 90)
			or (c >= 97 and c <= 122)
			or c == 95
			or c == 45
		)
		out += text[i] if ok else "_"
	return out if not out.is_empty() else "species"


static func _payload_digest(
	header_bytes: PackedByteArray, bytes_a: PackedByteArray, bytes_b: PackedByteArray
) -> PackedByteArray:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(header_bytes)
	ctx.update(bytes_a)
	ctx.update(bytes_b)
	return ctx.finish()


static func _valid_bounds(pos: Vector3, size: Vector3, center: Vector3, radius: float) -> bool:
	return (
		pos.is_finite()
		and size.is_finite()
		and center.is_finite()
		and is_finite(radius)
		and radius > 0.01
		and size.x > 0.0
		and size.y > 0.0
		and size.z > 0.0
	)


static func _remove_corrupt(path: String) -> void:
	var abs_path := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(abs_path):
		DirAccess.remove_absolute(abs_path)


## Disk path for a cached `(species, bare)` atlas pair.
static func cache_path(species: String, bare: bool) -> String:
	return cache_dir() + cache_key(species, bare) + ".imp"


## Saves a baked atlas record atomically as a ZSTD-compressed lossless RGBA8 binary file with a
## SHA-256 integrity digest over header metadata and both atlas payloads.
static func save_cached(record: Dictionary) -> bool:
	var species := str(record.get("species", ""))
	var bare := bool(record.get("bare", false))
	var atlas_a := record.get("atlas_a") as Image
	var atlas_b := record.get("atlas_b") as Image
	if species.is_empty() or atlas_a == null or atlas_b == null:
		return false
	if (
		atlas_a.get_format() != Image.FORMAT_RGBA8
		or atlas_b.get_format() != Image.FORMAT_RGBA8
		or atlas_a.get_width() != ATLAS_PX
		or atlas_a.get_height() != ATLAS_PX
		or atlas_b.get_width() != ATLAS_PX
		or atlas_b.get_height() != ATLAS_PX
	):
		return false
	var box: AABB = record["aabb"]
	var center: Vector3 = record["center"]
	var radius := float(record["radius"])
	if not _valid_bounds(box.position, box.size, center, radius):
		return false
	var dir_abs := ProjectSettings.globalize_path(cache_dir())
	if DirAccess.make_dir_recursive_absolute(dir_abs) != OK:
		return false
	var header := PackedFloat32Array(
		[
			box.position.x,
			box.position.y,
			box.position.z,
			box.size.x,
			box.size.y,
			box.size.z,
			center.x,
			center.y,
			center.z,
			radius,
		]
	)
	var header_bytes := header.to_byte_array()
	var bytes_a := atlas_a.get_data()
	var bytes_b := atlas_b.get_data()
	var digest := _payload_digest(header_bytes, bytes_a, bytes_b)
	var dst := cache_path(species, bare)
	var tmp := "%s.%d.tmp" % [dst, OS.get_process_id()]
	var f := FileAccess.open_compressed(tmp, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return false
	f.store_32(CACHE_MAGIC)
	f.store_32(BAKE_VERSION)
	f.store_32(ATLAS_PX)
	f.store_buffer(header_bytes)
	f.store_buffer(digest)
	f.store_buffer(bytes_a)
	f.store_buffer(bytes_b)
	var write_ok := f.get_error() == OK
	f.close()
	if not write_ok:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return false
	var err := DirAccess.rename_absolute(
		ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(dst)
	)
	if err != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return false
	return true


## Loads a cached `(species, bare)` atlas record if present and valid; deletes corrupt files and
## returns {} on miss or integrity failure.
static func load_cached(species: String, bare: bool) -> Dictionary:
	var path := cache_path(species, bare)
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		_remove_corrupt(path)
		return {}
	var magic := f.get_32()
	var ver := f.get_32()
	var px := f.get_32()
	var header_bytes := f.get_buffer(HEADER_FLOATS * 4)
	var stored_digest := f.get_buffer(DIGEST_BYTES)
	var byte_len := ATLAS_PX * ATLAS_PX * 4
	var bytes_a := f.get_buffer(byte_len)
	var bytes_b := f.get_buffer(byte_len)
	var read_ok := f.get_error() == OK and f.get_position() == f.get_length()
	f.close()
	if (
		not read_ok
		or magic != CACHE_MAGIC
		or ver != BAKE_VERSION
		or px != ATLAS_PX
		or header_bytes.size() != HEADER_FLOATS * 4
		or stored_digest.size() != DIGEST_BYTES
		or bytes_a.size() != byte_len
		or bytes_b.size() != byte_len
	):
		_remove_corrupt(path)
		return {}
	var header := header_bytes.to_float32_array()
	var pos := Vector3(header[0], header[1], header[2])
	var size := Vector3(header[3], header[4], header[5])
	var center := Vector3(header[6], header[7], header[8])
	var radius := header[9]
	if (
		not _valid_bounds(pos, size, center, radius)
		or _payload_digest(header_bytes, bytes_a, bytes_b) != stored_digest
	):
		_remove_corrupt(path)
		return {}
	var atlas_a := Image.create_from_data(ATLAS_PX, ATLAS_PX, false, Image.FORMAT_RGBA8, bytes_a)
	var atlas_b := Image.create_from_data(ATLAS_PX, ATLAS_PX, false, Image.FORMAT_RGBA8, bytes_b)
	return {
		"species": species,
		"bare": bare,
		"atlas_a": atlas_a,
		"atlas_b": atlas_b,
		"aabb": AABB(pos, size),
		"center": center,
		"radius": radius,
		"bake_ms": 0.0,
		"cached": true,
	}


## Bakes an 8x8 (128x128/cell) G-buffer atlas pair for `species` (`bare` for winter leaf drop).
## `host` must be inside the SceneTree so the temporary SubViewport renders on the GPU.
## Returns {} when headless or if GPU image capture fails (always cleaning up viewports).
static func bake_species(
	host: Node,
	species: String,
	bare: bool = false,
	age: float = DEFAULT_AGE,
	openness: float = DEFAULT_OPENNESS,
	tree_seed: int = DEFAULT_SEED
) -> Dictionary:
	if (
		DisplayServer.get_name() == "headless"
		or host == null
		or not is_instance_valid(host)
		or not host.is_inside_tree()
	):
		return {}
	var t0 := Time.get_ticks_usec()
	var is_bush := PainterTreeSpecies.is_bush(species)
	var d: Dictionary
	if is_bush:
		var bush_r := DEFAULT_BUSH_RADIUS_M
		var bush_h := DEFAULT_BUSH_HEIGHT_M * 0.5
		var bush_box := {"c": bush_h * 0.92, "r": Vector3(bush_r, bush_h, bush_r)}
		d = PainterTreePack.pack_bush(PainterTreeBush.masses(bush_box, tree_seed), tree_seed)
		d["bush"] = true
	else:
		var masses := PainterTreeGrowth.tree(
			PainterTreeSpecies.architecture(species),
			{"age": age, "openness": openness},
			tree_seed,
			PainterTreeSpecies.is_conifer(species)
		)
		d = PainterTreePack.pack(masses, tree_seed, 3.0, PainterTreeSpecies.wide())
	var box: AABB = d["aabb"]
	var center := box.get_center()
	var pad := BUSH_RADIUS_PAD_M if is_bush else RADIUS_PAD_M
	var radius := box.size.length() * 0.5 + pad

	var vp := _make_viewport(host)
	var paused := _pause_other_viewports(host, vp)
	var cam := _make_camera(vp, radius)
	var mats := _make_bake_materials(species, d, age, bare, center, radius)
	_build_tree_nodes(vp, d, mats, bare)

	var atlas_a := Image.create(ATLAS_PX, ATLAS_PX, false, Image.FORMAT_RGBA8)
	var atlas_b := Image.create(ATLAS_PX, ATLAS_PX, false, Image.FORMAT_RGBA8)
	var step := 1.0 / float(GRID - 1)
	var ok := true

	for iy in GRID:
		if not ok:
			break
		for ix in GRID:
			var v_dir := hemi_oct_decode(Vector2(float(ix) * step, float(iy) * step))
			cam.global_transform = Transform3D(cell_basis(v_dir), center + v_dir * (2.0 * radius))
			cam.force_update_transform()
			for m in mats:
				m.set_shader_parameter(&"bake_view_dir", v_dir)
			var imgs: Array[Image] = []
			for pass_i in 3:
				for m in mats:
					m.set_shader_parameter(&"bake_pass", pass_i)
				vp.render_target_update_mode = SubViewport.UPDATE_ONCE
				RenderingServer.force_draw(false, 0.0)
				var tex := vp.get_texture()
				var img := tex.get_image() if tex != null else null
				if img == null:
					ok = false
					break
				imgs.append(img)
			if not ok:
				break
			var cell_pair := _pack_and_dilate_cell(imgs[0], imgs[1], imgs[2], DILATE_RADIUS)
			var dst := Vector2i(ix * CELL_PX, iy * CELL_PX)
			atlas_a.blit_rect(cell_pair[0], Rect2i(0, 0, CELL_PX, CELL_PX), dst)
			atlas_b.blit_rect(cell_pair[1], Rect2i(0, 0, CELL_PX, CELL_PX), dst)

	_resume_viewports(paused)
	if vp.get_parent() != null:
		vp.get_parent().remove_child(vp)
	vp.free()
	if not ok:
		return {}

	return {
		"species": species,
		"bare": bare,
		"atlas_a": atlas_a,
		"atlas_b": atlas_b,
		"aabb": box,
		"center": center,
		"radius": radius,
		"bake_ms": float(Time.get_ticks_usec() - t0) / 1000.0,
		"cached": false,
	}


static func _make_viewport(host: Node) -> SubViewport:
	var vp := SubViewport.new()
	vp.name = "TreeImpostorBakerVP"
	vp.size = Vector2i(CELL_PX, CELL_PX)
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.use_hdr_2d = true
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.0, 0.0, 0.0, 0.0)
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)
	host.add_child(vp)
	return vp


static func _make_camera(vp: SubViewport, radius: float) -> Camera3D:
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 2.0 * radius
	cam.near = 0.05
	cam.far = maxf(4.0 * radius, 20.0)
	vp.add_child(cam)
	cam.make_current()
	return cam


static func _make_bake_materials(
	species: String, d: Dictionary, age: float, bare: bool, center: Vector3, radius: float
) -> Array[ShaderMaterial]:
	var uniforms: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(UNIFORMS_PATH))
	var sheet := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	var mood := "winter" if bare else "summer"
	var baked := PainterTreeTones.bake(sheet, mood, 45.0)
	var palette := ImageTexture.create_from_image(baked["palette"])
	var params := ImageTexture.create_from_image(baked["params"])

	var mass_buf := PackedFloat32Array()
	mass_buf.append_array(d["data"])
	mass_buf.resize(PainterTreePack.LAYER_TEXELS * 4)
	var mass_img := Image.create_from_data(
		PainterTreePack.W, PainterTreePack.W, false, Image.FORMAT_RGBAF, mass_buf.to_byte_array()
	)
	var mass_tex := Texture2DArray.new()
	mass_tex.create_from_images([mass_img] as Array[Image])

	var moss := smoothstep(0.55, 1.0, age)
	var trow := PainterTreePack.tree_row(d, 0, 0, 0, 0.0, 0.0, 0.0, moss)
	var tree_img := Image.create_from_data(
		PainterTreePack.TREE_W, 1, false, Image.FORMAT_RGBAF, trow.to_byte_array()
	)
	var tree_tex := ImageTexture.create_from_image(tree_img)

	var line := PainterTreeTones.role_rows(species, 0)
	var rm_buf := PackedFloat32Array()
	rm_buf.resize(MAP_W)
	for i in MAP_W:
		rm_buf[i] = float(line[i]) if i < line.size() else -1.0
	var row_map := ImageTexture.create_from_image(
		Image.create_from_data(MAP_W, 1, false, Image.FORMAT_RF, rm_buf.to_byte_array())
	)
	var occ_buf := PackedFloat32Array()
	occ_buf.resize(8)
	var occ_tex := ImageTexture.create_from_image(
		Image.create_from_data(1, 2, false, Image.FORMAT_RGBAF, occ_buf.to_byte_array())
	)
	var field := ImageTexture.create_from_image(Image.create(1, 1, false, Image.FORMAT_RGBA8))

	var block_sh := load(BAKE_BLOCKIN_SHADER) as Shader
	var stroke_sh := load(BAKE_STROKE_SHADER) as Shader
	var bare_u: Dictionary = uniforms.get("bare", {})
	var n_passes := 3 if bare else 4
	var mats: Array[ShaderMaterial] = []
	for k in n_passes:
		var m := ShaderMaterial.new()
		m.shader = block_sh if k < 2 else stroke_sh
		var own: Dictionary = uniforms["block" if k < 2 else "stroke"]
		for u_name: String in own:
			m.set_shader_parameter(u_name, str_to_var(own[u_name]))
		if bare:
			for u_name: String in bare_u:
				m.set_shader_parameter(u_name, str_to_var(bare_u[u_name]))
		if k < 2:
			m.set_shader_parameter(&"kind10", float(k))
			if k == 0:
				m.set_shader_parameter(&"fast_look", true)
		else:
			m.set_shader_parameter(&"pass10", float(k - 2))
			m.set_shader_parameter(&"brushes", PainterTreeBrushes.texture())
			m.set_shader_parameter(&"px_m", BAKE_PX_M)
		m.set_shader_parameter(&"field16", field)
		m.set_shader_parameter(&"mass_tex", mass_tex)
		m.set_shader_parameter(&"tree_tex", tree_tex)
		m.set_shader_parameter(&"row_map", row_map)
		m.set_shader_parameter(&"occ_tex", occ_tex)
		m.set_shader_parameter(&"palette", palette)
		m.set_shader_parameter(&"role_params", params)
		m.set_shader_parameter(&"lod_level", 0.0 if bare else BAKE_LOD)
		m.set_shader_parameter(&"crown_occ", 0.0 if bare else 1.0)
		m.set_shader_parameter(&"leaf_fall", 1.0 if bare else 0.0)
		m.set_shader_parameter(&"deposit", 0.7 if bare else 0.0)
		m.set_shader_parameter(&"wind_strength", 0.0)
		m.set_shader_parameter(&"view_cull", 0.0)
		m.set_shader_parameter(&"bake_center", center)
		m.set_shader_parameter(&"bake_radius", radius)
		m.set_shader_parameter(&"bake_pass", 0)
		mats.append(m)
	return mats


static func _build_tree_nodes(
	vp: SubViewport, d: Dictionary, mats: Array[ShaderMaterial], bare: bool
) -> void:
	var xf := Transform3D.IDENTITY
	var is_bush := bool(d.get("bush", false))
	var per_ell := PainterTreeBush.PADS if is_bush else PainterTreePack.ELL_PER_INST
	var per_slot := BUSH_SLOT_PER_INST if is_bush else PainterTreePack.SLOT_PER_INST
	var bufs: Array[PackedFloat32Array] = [
		PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()
	]
	PainterTreePack.add_instances(bufs[0], xf, 0, int(d["n_ell"]), per_ell)
	if not is_bush:
		PainterTreePack.add_instances(bufs[1], xf, 0, int(d["n_seg"]), PainterTreePack.SEG_PER_INST)
	var slots := int(d["n_slots"]) if bare else int(d["n_live"])
	PainterTreePack.add_instances(bufs[2], xf, 0, slots, per_slot)
	var meshes: Array[Mesh] = [
		PainterTreeMeshes.block(per_ell, is_bush),
		null if is_bush else PainterTreeMeshes.ribbon(),
		PainterTreeMeshes.strokes(0, per_slot),
		PainterTreeMeshes.strokes(1, per_slot),
	]
	var box: AABB = (d["aabb"] as AABB).grow(BOUND_GROW)
	for k in mats.size():
		if meshes[k] == null:
			continue
		var node := MultiMeshInstance3D.new()
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = meshes[k]
		var buf: PackedFloat32Array = bufs[mini(k, 2)]
		mm.instance_count = buf.size() / 16
		mm.buffer = buf
		node.multimesh = mm
		node.material_override = mats[k]
		node.custom_aabb = box
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		vp.add_child(node)


## Packs the three linear HDR pass images into two RGBA8 cell images and dilates opaque G-buffer
## attributes outward into transparent border pixels (preserving alpha = 0) so parallax
## reprojection never samples black background texels.
static func _pack_and_dilate_cell(
	img0: Image, img1: Image, img2: Image, radius: int
) -> Array[Image]:
	var w := img0.get_width()
	var h := img0.get_height()
	var n := w * h
	var ba := PackedByteArray()
	var bb := PackedByteArray()
	ba.resize(n * 4)
	bb.resize(n * 4)
	var filled := PackedByteArray()
	filled.resize(n)
	var frontier := PackedInt32Array()

	for y in h:
		for x in w:
			var idx := y * w + x
			var c0 := img0.get_pixel(x, y)
			if c0.a > 0.5:
				var c1 := img1.get_pixel(x, y)
				var c2 := img2.get_pixel(x, y)
				var o := idx * 4
				var role_i := clampi(roundi(c0.r * 4.0), 0, 4)
				var snow_q := clampi(roundi(c2.g * 31.0), 0, 31)
				ba[o] = (snow_q << 3) | role_i
				ba[o + 1] = clampi(roundi(c0.g * 255.0), 0, 255)
				ba[o + 2] = clampi(roundi(c0.b * 255.0), 0, 255)
				ba[o + 3] = 255
				bb[o] = clampi(roundi(c1.r * 255.0), 0, 255)
				bb[o + 1] = clampi(roundi(c1.g * 255.0), 0, 255)
				bb[o + 2] = clampi(roundi(c1.b * 255.0), 0, 255)
				bb[o + 3] = clampi(roundi(c2.r * 255.0), 0, 255)
				filled[idx] = 1

	# Seed BFS frontier with transparent pixels adjacent to an opaque pixel (2 = queued).
	for y in h:
		for x in w:
			var idx := y * w + x
			if filled[idx] == 1:
				continue
			if _has_filled_neighbor(filled, x, y, w, h):
				filled[idx] = 2
				frontier.append(idx)

	for _step in radius:
		if frontier.is_empty():
			break
		var next := PackedInt32Array()
		var newly := PackedInt32Array()
		for idx in frontier:
			if filled[idx] == 1:
				continue
			var x := idx % w
			var y := idx / w
			var src := _nearest_filled_neighbor(filled, x, y, w, h)
			if src < 0:
				continue
			var dst_o := idx * 4
			var src_o := src * 4
			ba[dst_o] = ba[src_o]
			ba[dst_o + 1] = ba[src_o + 1]
			ba[dst_o + 2] = ba[src_o + 2]
			ba[dst_o + 3] = 0
			bb[dst_o] = bb[src_o]
			bb[dst_o + 1] = bb[src_o + 1]
			bb[dst_o + 2] = bb[src_o + 2]
			bb[dst_o + 3] = bb[src_o + 3]
			newly.append(idx)
		for idx in newly:
			filled[idx] = 1
		for idx in newly:
			var x := idx % w
			var y := idx / w
			for d_off: Vector2i in [
				Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)
			]:
				var nx := x + d_off.x
				var ny := y + d_off.y
				if nx >= 0 and nx < w and ny >= 0 and ny < h:
					var nidx := ny * w + nx
					if filled[nidx] == 0:
						filled[nidx] = 2
						next.append(nidx)
		frontier = next

	return [
		Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, ba),
		Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, bb),
	]


static func _has_filled_neighbor(filled: PackedByteArray, x: int, y: int, w: int, h: int) -> bool:
	if x > 0 and filled[y * w + x - 1] == 1:
		return true
	if x + 1 < w and filled[y * w + x + 1] == 1:
		return true
	if y > 0 and filled[(y - 1) * w + x] == 1:
		return true
	if y + 1 < h and filled[(y + 1) * w + x] == 1:
		return true
	return false


static func _nearest_filled_neighbor(
	filled: PackedByteArray, x: int, y: int, w: int, h: int
) -> int:
	if x > 0 and filled[y * w + x - 1] == 1:
		return y * w + x - 1
	if x + 1 < w and filled[y * w + x + 1] == 1:
		return y * w + x + 1
	if y > 0 and filled[(y - 1) * w + x] == 1:
		return (y - 1) * w + x
	if y + 1 < h and filled[(y + 1) * w + x] == 1:
		return (y + 1) * w + x
	return -1


## Temporarily pauses the main root viewport and sibling SubViewports so force_draw() during
## baking renders only the 128x128 capture SubViewport instead of redrawing the live 1080p world.
static func _pause_other_viewports(host: Node, keep: SubViewport) -> Dictionary:
	var saved := {"sub": [], "root_rid": RID()}
	var tree := host.get_tree()
	if tree == null or tree.root == null:
		return saved
	var root_rid := tree.root.get_viewport_rid()
	if root_rid.is_valid():
		RenderingServer.viewport_set_update_mode(root_rid, RenderingServer.VIEWPORT_UPDATE_DISABLED)
		saved["root_rid"] = root_rid
	var subs: Array = saved["sub"]
	for n in tree.root.find_children("*", "SubViewport", true, false):
		var sv := n as SubViewport
		if sv == keep or sv.render_target_update_mode == SubViewport.UPDATE_DISABLED:
			continue
		subs.append([sv, sv.render_target_update_mode])
		sv.render_target_update_mode = SubViewport.UPDATE_DISABLED
	return saved


static func _resume_viewports(saved: Dictionary) -> void:
	var root_rid: RID = saved.get("root_rid", RID())
	if root_rid.is_valid():
		RenderingServer.viewport_set_update_mode(
			root_rid, RenderingServer.VIEWPORT_UPDATE_WHEN_VISIBLE
		)
	for entry: Array in saved.get("sub", []):
		if is_instance_valid(entry[0]):
			(entry[0] as SubViewport).render_target_update_mode = (
				int(entry[1]) as SubViewport.UpdateMode
			)
