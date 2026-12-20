class_name BuildingView
extends Node3D

## Decoupled multi-story cutaway building renderer.
##
## Strictly separates three concerns:
##   1. Visual camera cutaway (`view_floor = 0 | 1 | 2` and `roof_hidden` + per-floor RoomCutaway
##      near-wall stubs at `STUB_M = 1.0`, `CORNER_M = 0.55`, and 2-pass glass ghosts).
##   2. Open-sky per-floor interior lighting (`FloorLightPools` gated by `interior_mask` under
##      `summer` open-sky mood + automatic exterior window daylight shafts, zero cross-floor bleed).
##   3. Authoritative gameplay visibility (`FowField`: exact C++ 2D sweep per floor -> GPU
##      rasterized `fow_visible` / `fow_explored` painterly glaze + exact 3D eye-to-target LoS
##      through `slab_openings[]`).
##
## Toggling `view_floor` or `roof_hidden` NEVER calls `fow.recompute()` or modifies FoW / LoS.

const SURFACE_SHADER := "res://shaders/building_surface.gdshader"
const WALL_SHADER := "res://shaders/building_wall.gdshader"
const GHOST_DEPTH_SHADER := "res://shaders/building_wall_ghost_depth.gdshader"
const GHOST_SHADER := "res://shaders/building_wall_ghost.gdshader"

const WALL_STYLES := {
	"masonry": {"lit": Color(0.64, 0.59, 0.53), "shd": Color(0.35, 0.34, 0.44), "pat": 1},
	"plaster": {"lit": Color(0.86, 0.80, 0.68), "shd": Color(0.46, 0.44, 0.54), "pat": 2},
	"wood": {"lit": Color(0.48, 0.33, 0.21), "shd": Color(0.24, 0.18, 0.19), "pat": 3},
}

var plan: BuildingPlan = null
var light_pools: FloorLightPools = null
var fow: FowField = null
var grid_overlay: GridOverlay = null
var world_bounds := Rect2(-16.0, -16.0, 32.0, 32.0)
var view_floor := 0
var roof_hidden := true
var fow_enabled := true
var sun_dir := Vector3(0.45, 0.72, 0.52)

var _yard_node: MeshInstance3D = null
var _floor_nodes: Array[Node3D] = []
var _roof_node: Node3D = null
var _door_pivots: Dictionary = {}
var _target_tokens: Array[Dictionary] = []

## Per-floor RoomCutaway state: {"cutaway": RoomCutaway, "runs": Array, "img": Image,
## "tex": ImageTexture}
var _floor_cutaways: Array[Dictionary] = []
var _all_materials: Array[ShaderMaterial] = []
var _ground_field: GroundHeightField = null
var _floor_deck_images: Array[Image] = []
var _last_view := Vector3(INF, 0.0, 0.0)
var _saved_cam_view := Vector3(-0.707, -0.707, 1.8)


## Builds the full multi-story scene from `building_plan`, attaching `FloorLightPools` and
## `FowField` and wiring all shader uniforms.
func setup(
	building_plan: BuildingPlan,
	bounds := Rect2(-16.0, -16.0, 32.0, 32.0),
	grid: GridOverlay = null,
	open_sky := true
) -> void:
	plan = building_plan
	world_bounds = bounds
	grid_overlay = grid

	FloorLightPools.publish_default_palette()
	light_pools = FloorLightPools.new()
	light_pools.sun_dir = sun_dir
	light_pools.setup(plan, world_bounds, FloorLightPools.TEXEL_M, open_sky)

	if fow != null and is_instance_valid(fow):
		if fow.get_parent() == self:
			remove_child(fow)
		fow.queue_free()
	fow = FowField.new()
	fow.name = "FowField"
	add_child(fow)
	fow.setup(plan, world_bounds, FowField.DEFAULT_RESOLUTION)

	_build_scene_geometry()
	_build_grid_decks()
	sync_shader_bindings()
	set_view_floor(0)
	apply_cutaway_view(Vector3(0.55, 0.55, 1.8))


## Sets which floor the camera is viewing (`0` = Ground, `1` = Balcony/Upper, `2` = Roof/Exterior).
## Strictly visual: NEVER triggers `fow.recompute()` or alters gameplay vision/exploration.
func set_view_floor(floor_idx: int) -> void:
	if plan == null:
		return
	view_floor = clampi(floor_idx, 0, plan.floor_count())
	roof_hidden = view_floor < plan.floor_count()
	_apply_floor_visibility()
	_sync_grid_overlay_decks()
	_apply_cutaway_raw(Vector3.ZERO if not roof_hidden else _saved_cam_view)


## Explicitly hides or shows the roof (visual only; NEVER touches `FowField`).
func set_roof_hidden(hidden: bool) -> void:
	roof_hidden = hidden
	if _roof_node != null:
		_roof_node.visible = not roof_hidden
	_apply_cutaway_raw(Vector3.ZERO if not roof_hidden else _saved_cam_view)


## Enables or disables painterly FoW glaze rendering on the 3D scene (for A/B comparisons).
func set_fow_enabled(enabled: bool) -> void:
	fow_enabled = enabled
	for mat in _all_materials:
		mat.set_shader_parameter("fow_on", 1.0 if fow_enabled else 0.0)


## Updates per-floor RoomCutaway side textures for camera ground-view vector `view`
## (`RoomCutaway.view_of(-cam.global_basis.z)`). Never touches `FowField` or `FloorLightPools`.
func apply_cutaway_view(view: Vector3) -> void:
	_saved_cam_view = view
	_apply_cutaway_raw(Vector3.ZERO if not roof_hidden else view)


func _apply_cutaway_raw(view: Vector3) -> void:
	_last_view = view
	for fi in _floor_cutaways.size():
		var fc: Dictionary = _floor_cutaways[fi]
		var cut: RoomCutaway = fc["cutaway"]
		var runs: Array = fc["runs"]
		var img: Image = fc["img"]
		var tex: ImageTexture = fc["tex"]
		if img == null or tex == null:
			continue
		for ri in runs.size():
			var run: Dictionary = runs[ri]
			var whole := cut.whole_sides(run, view, float(run["height"]))
			for k in whole.size():
				img.set_pixel(k, ri * 2 + 1, Color(float(whole[k]), 0.0, 0.0, 1.0))
		tex.update(img)


## Updates RoomCutaway directly from a Camera3D's current orientation.
func apply_camera(cam: Camera3D) -> void:
	if cam == null:
		return
	apply_cutaway_view(RoomCutaway.view_of(-cam.global_basis.z))


## Toggles door `portal_id` open/closed and updates door mesh, LoS/FoW, and `FloorLightPools`
## incrementally. Returns timing stats in milliseconds.
func toggle_door(portal_id: String) -> Dictionary:
	return set_door_open(portal_id, not plan.is_door_open(portal_id))


## Sets door `portal_id` to `is_open` and updates door leaf, LoS/FoW, and `FloorLightPools`.
func set_door_open(portal_id: String, is_open: bool) -> Dictionary:
	var t_total0 := Time.get_ticks_usec()
	plan.set_door_open(portal_id, is_open)
	_update_door_visual(portal_id, is_open)

	var fow_stats := fow.recompute()
	var light_stats := light_pools.update_for_portal(portal_id)
	update_token_visibility()

	var total_ms := (Time.get_ticks_usec() - t_total0) / 1000.0
	return {
		"portal_id": portal_id,
		"open": is_open,
		"los_fow_cpu_ms": float(fow_stats["ms"]),
		"light_cpu_ms": float(light_stats["ms"]),
		"total_cpu_ms": total_ms,
	}


## Registers a target token node whose visibility is strictly driven by authoritative 3D LoS
## (independent of camera cutaway).
func register_target_token(id: String, node: Node3D, chest_offset := 1.1) -> void:
	_target_tokens.append({"id": id, "node": node, "chest_offset": chest_offset})
	update_token_visibility()


## Updates registered target tokens' visibility strictly from `fow.is_target_visible_3d()`.
func update_token_visibility() -> void:
	if fow == null:
		return
	for rec in _target_tokens:
		var node: Node3D = rec["node"]
		if not is_instance_valid(node):
			continue
		var target_pos := node.global_position + Vector3(0.0, float(rec["chest_offset"]), 0.0)
		node.visible = fow.is_target_visible_3d(target_pos)


## Pushes FloorLightPools Texture2DArrays and FowField ViewportTextures onto all building materials.
func sync_shader_bindings() -> void:
	var pool_arr := light_pools.get_pool_texture_array()
	var mask_arr := light_pools.get_mask_texture_array()
	var pool_rect := light_pools.shader_rect()
	var fow_rect := fow.shader_rect()
	var vis0 := fow.get_visible_texture(0)
	var exp0 := fow.get_explored_texture(0)
	var vis1 := fow.get_visible_texture(mini(1, plan.floor_count() - 1))
	var exp1 := fow.get_explored_texture(mini(1, plan.floor_count() - 1))
	for mat in _all_materials:
		mat.set_shader_parameter("floor_light_pools", pool_arr)
		mat.set_shader_parameter("floor_interior_masks", mask_arr)
		mat.set_shader_parameter("floor_pool_rect", pool_rect)
		mat.set_shader_parameter("floor_pool_on", 1.0)
		mat.set_shader_parameter("floor_layer_count", light_pools.floor_count)
		mat.set_shader_parameter("fow_vis_f0", vis0)
		mat.set_shader_parameter("fow_exp_f0", exp0)
		mat.set_shader_parameter("fow_vis_f1", vis1)
		mat.set_shader_parameter("fow_exp_f1", exp1)
		mat.set_shader_parameter("fow_rect", fow_rect)
		mat.set_shader_parameter("fow_on", 1.0 if fow_enabled else 0.0)


## Returns the GroundHeightField covering the yard and Floor 0 slab (used by GridOverlay).
func get_ground_field() -> GroundHeightField:
	return _ground_field


## Returns whether `floor_idx`'s visual node group is currently visible.
func is_floor_node_visible(floor_idx: int) -> bool:
	if floor_idx < 0 or floor_idx >= _floor_nodes.size():
		return false
	return _floor_nodes[floor_idx].visible


## Returns whether the Roof visual node is currently visible.
func is_roof_node_visible() -> bool:
	return _roof_node != null and _roof_node.visible


func _apply_floor_visibility() -> void:
	for fi in _floor_nodes.size():
		_floor_nodes[fi].visible = fi <= view_floor
	if _roof_node != null:
		_roof_node.visible = not roof_hidden


func _build_grid_decks() -> void:
	var step_m := 0.25
	var cols := ceili(world_bounds.size.x / step_m) + 1
	var rows := ceili(world_bounds.size.y / step_m) + 1
	var flat := PackedFloat32Array()
	flat.resize(cols * rows)
	flat.fill(0.0)
	_ground_field = GroundHeightField.from_samples(
		self, flat, cols, rows, world_bounds.position, Vector2(step_m, step_m)
	)
	_floor_deck_images.clear()
	for fi in plan.floor_count():
		var deck_vals := plan.deck_heights_for_floor(
			fi, cols, rows, world_bounds.position, Vector2(step_m, step_m)
		)
		_floor_deck_images.append(GroundHeightField.deck_image(deck_vals, cols, rows))
	if grid_overlay != null:
		grid_overlay.set_ground(_ground_field)


func _sync_grid_overlay_decks() -> void:
	if grid_overlay == null or _floor_deck_images.is_empty():
		return
	var max_layer := mini(view_floor, _floor_deck_images.size() - 1)
	var active: Array[Image] = []
	for fi in range(max_layer + 1):
		active.append(_floor_deck_images[fi])
	grid_overlay.set_deck_stack(active)


func _build_scene_geometry() -> void:
	for child in get_children():
		if child != fow:
			remove_child(child)
			child.queue_free()
	_floor_nodes.clear()
	_floor_cutaways.clear()
	_all_materials.clear()
	_door_pivots.clear()

	var surf_shader := load(SURFACE_SHADER) as Shader
	var wall_shader := load(WALL_SHADER) as Shader
	var ghost_depth_shader := load(GHOST_DEPTH_SHADER) as Shader
	var ghost_shader := load(GHOST_SHADER) as Shader

	# 1. Sunlit summer meadow yard around the tavern.
	var yard_mat := _make_surface_mat(
		surf_shader, Color(0.45, 0.64, 0.30), Color(0.24, 0.37, 0.30), 3
	)
	var yard_outline := PackedVector2Array(
		[
			world_bounds.position,
			Vector2(world_bounds.end.x, world_bounds.position.y),
			world_bounds.end,
			Vector2(world_bounds.position.x, world_bounds.end.y),
		]
	)
	_yard_node = MeshInstance3D.new()
	_yard_node.name = "SummerYard"
	_yard_node.mesh = BuildingMeshBuilder.build_punched_slab(yard_outline, [], -0.02, 0.15)
	_yard_node.material_override = yard_mat
	_yard_node.set_instance_shader_parameter(&"floor_idx", 0)
	_yard_node.set_instance_shader_parameter(&"indoor_surface", 0.0)
	_yard_node.set_instance_shader_parameter(&"apply_fow", 1.0)
	add_child(_yard_node)

	var plank_mat := _make_surface_mat(
		surf_shader, Color(0.46, 0.31, 0.18), Color(0.24, 0.19, 0.22), 2
	)
	var stone_mat := _make_surface_mat(
		surf_shader, Color(0.28, 0.31, 0.38), Color(0.16, 0.18, 0.26), 1
	)
	var wood_mat := _make_surface_mat(
		surf_shader, Color(0.50, 0.34, 0.20), Color(0.24, 0.18, 0.20), 2
	)
	var ember_mat := _make_surface_mat(
		surf_shader, Color(1.0, 0.58, 0.20), Color(0.85, 0.36, 0.12), 0
	)

	# 2. Build each floor independently.
	for fi in plan.floor_count():
		var f := plan.get_floor(fi)
		var fy := float(f["floor_y"])
		var ch := float(f["ceiling_h"])
		var fnode := Node3D.new()
		fnode.name = "Floor_%d" % fi
		add_child(fnode)
		_floor_nodes.append(fnode)

		# Punched floor slab (balcony openings punched cleanly on Floor 1).
		var slab_mi := MeshInstance3D.new()
		slab_mi.name = "Slab"
		slab_mi.mesh = BuildingMeshBuilder.build_punched_slab(
			f["slab_outline"], f.get("slab_openings", []), fy, float(f.get("slab_thickness", 0.22))
		)
		slab_mi.material_override = plank_mat
		slab_mi.set_instance_shader_parameter(&"floor_idx", fi)
		slab_mi.set_instance_shader_parameter(&"indoor_surface", 1.0)
		slab_mi.set_instance_shader_parameter(&"apply_fow", 1.0)
		fnode.add_child(slab_mi)

		# Storeroom flagstone patch on Floor 0 for distinct room readability.
		if fi == 0:
			for room: Dictionary in f.get("rooms", []):
				if String(room.get("surface", "")) == "flagstone":
					var flag_mi := MeshInstance3D.new()
					flag_mi.name = "Flagstone_%s" % String(room["id"])
					flag_mi.mesh = BuildingMeshBuilder.build_punched_slab(
						room["outline"], [], fy + 0.012, 0.04
					)
					flag_mi.material_override = stone_mat
					flag_mi.set_instance_shader_parameter(&"floor_idx", fi)
					flag_mi.set_instance_shader_parameter(&"indoor_surface", 1.0)
					flag_mi.set_instance_shader_parameter(&"apply_fow", 1.0)
					fnode.add_child(flag_mi)

		# Floor stairs if present.
		if f.has("stairs"):
			var st_info: Dictionary = f["stairs"]
			var stair_mi := MeshInstance3D.new()
			stair_mi.name = "Stairs"
			stair_mi.mesh = BuildingMeshBuilder.build_stairs(
				st_info["rect"], float(st_info["from_y"]), float(st_info["to_y"])
			)
			stair_mi.material_override = wood_mat
			stair_mi.set_instance_shader_parameter(&"floor_idx", fi)
			stair_mi.set_instance_shader_parameter(&"indoor_surface", 1.0)
			stair_mi.set_instance_shader_parameter(&"apply_fow", 1.0)
			fnode.add_child(stair_mi)

		# Cutaway walls + 2-pass ghosts using RoomCutaway on this floor's room outlines.
		_build_floor_walls(
			fnode, fi, f, fy, ch, wall_shader, ghost_depth_shader, ghost_shader, wood_mat
		)

		# Toggleable hinged doors on this floor.
		_build_floor_doors(fnode, fi, fy, wood_mat)

		# Props for clear architectural landmarks (hearth, tables, upstairs bed).
		_build_floor_props(fnode, fi, fy, stone_mat, wood_mat, ember_mat)

	# 3. Gabled terracotta roof + chimney (hidden when view_floor < floor_count).
	_roof_node = Node3D.new()
	_roof_node.name = "Roof"
	add_child(_roof_node)
	var roof_meshes := BuildingMeshBuilder.build_gabled_roof(plan.footprint, plan.roof)
	var roof_mat := _make_surface_mat(
		surf_shader, Color(0.72, 0.36, 0.24), Color(0.36, 0.22, 0.28), 4
	)
	var gable_mat := _make_surface_mat(
		surf_shader, Color(0.86, 0.80, 0.68), Color(0.46, 0.44, 0.54), 0
	)
	for entry in [
		["RoofSlopes", roof_meshes["roof"], roof_mat],
		["RoofGables", roof_meshes["gables"], gable_mat],
		["Chimney", roof_meshes["chimney"], stone_mat],
	]:
		var mi := MeshInstance3D.new()
		mi.name = entry[0]
		mi.mesh = entry[1]
		mi.material_override = entry[2]
		mi.set_instance_shader_parameter(&"floor_idx", plan.floor_count() - 1)
		mi.set_instance_shader_parameter(&"indoor_surface", 0.0)
		mi.set_instance_shader_parameter(&"apply_fow", 0.0)
		_roof_node.add_child(mi)


func _build_floor_walls(
	fnode: Node3D,
	fi: int,
	f: Dictionary,
	fy: float,
	ch: float,
	wall_shader: Shader,
	ghost_depth_shader: Shader,
	ghost_shader: Shader,
	wood_mat: ShaderMaterial
) -> void:
	var runs := plan.cutaway_runs(fi)
	var floor_portals: Array = []
	for p in plan.portals:
		if int(p.get("floor", -1)) == fi:
			floor_portals.append(p)

	var sides_img := Image.create(4, maxi(1, runs.size() * 2), false, Image.FORMAT_RGBAF)
	for ri in runs.size():
		var pts: PackedVector2Array = runs[ri]["points"]
		sides_img.set_pixel(0, ri * 2, Color(pts[0].x, pts[0].y, pts[1].x, pts[1].y))
		sides_img.set_pixel(0, ri * 2 + 1, Color(1.0, 0.0, 0.0, 1.0))
	var sides_tex := ImageTexture.create_from_image(sides_img)

	var style_mats: Dictionary = {}
	var ghost_mats: Dictionary = {}
	for style_name: String in WALL_STYLES:
		var spec: Dictionary = WALL_STYLES[style_name]
		var wmat := ShaderMaterial.new()
		wmat.shader = wall_shader
		wmat.set_shader_parameter("tone", spec["lit"])
		wmat.set_shader_parameter("shade_tone", spec["shd"])
		wmat.set_shader_parameter("pattern", int(spec["pat"]))
		wmat.set_shader_parameter("room_sides", sides_tex)
		wmat.set_shader_parameter("corner_m", RoomCutaway.CORNER_M)
		wmat.set_shader_parameter("sun_dir", sun_dir)
		_all_materials.append(wmat)
		style_mats[style_name] = wmat

		var gcolor := ShaderMaterial.new()
		gcolor.shader = ghost_shader
		gcolor.set_shader_parameter("tone", spec["lit"])
		gcolor.set_shader_parameter("room_sides", sides_tex)
		gcolor.set_shader_parameter("corner_m", RoomCutaway.CORNER_M)
		_all_materials.append(gcolor)

		var gdepth := ShaderMaterial.new()
		gdepth.shader = ghost_depth_shader
		gdepth.set_shader_parameter("room_sides", sides_tex)
		gdepth.set_shader_parameter("corner_m", RoomCutaway.CORNER_M)
		gdepth.next_pass = gcolor
		ghost_mats[style_name] = gdepth

	var walls_arr: Array = f.get("walls", [])
	var ri := 0
	for wi in walls_arr.size():
		var w: Dictionary = walls_arr[wi]
		var style := String(w.get("style", "masonry"))
		if style == "balustrade":
			var rail := MeshInstance3D.new()
			rail.name = "Rail_%s" % String(w["id"])
			rail.mesh = BuildingMeshBuilder.build_balustrade(
				w["a"], w["b"], fy, float(w.get("height", 1.0))
			)
			rail.material_override = wood_mat
			rail.set_instance_shader_parameter(&"floor_idx", fi)
			rail.set_instance_shader_parameter(&"indoor_surface", 1.0)
			rail.set_instance_shader_parameter(&"apply_fow", 1.0)
			fnode.add_child(rail)
			continue

		var wh := float(w.get("height", ch))
		var stub_h := minf(wh, RoomLook.STUB_M)
		var thick := float(w.get("thickness", 0.35))
		var stub_mesh := BuildingMeshBuilder.build_wall_mesh(
			w["a"], w["b"], fy, stub_h, thick, floor_portals
		)
		var whole_mesh := BuildingMeshBuilder.build_wall_mesh(
			w["a"], w["b"], fy, wh, thick, floor_portals
		)
		var wmat: ShaderMaterial = style_mats.get(style, style_mats["masonry"])
		var gmat: ShaderMaterial = ghost_mats.get(style, ghost_mats["masonry"])

		for part in 3:
			var mi := MeshInstance3D.new()
			mi.name = "%s_%s" % [String(w["id"]), ["stub", "whole", "ghost"][part]]
			mi.mesh = stub_mesh if part == 0 else whole_mesh
			if part == 2:
				mi.material_override = gmat
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				mi.sorting_offset = RoomView.GHOST_SORT
			else:
				mi.material_override = wmat
				mi.set_instance_shader_parameter(&"part", part)
			mi.set_instance_shader_parameter(&"floor_idx", fi)
			mi.set_instance_shader_parameter(&"run_row", ri)
			mi.set_instance_shader_parameter(&"side_count", 1)
			mi.set_instance_shader_parameter(&"foot_y", fy)
			mi.set_instance_shader_parameter(&"cut_y", fy + stub_h)
			mi.set_instance_shader_parameter(&"top_y", fy + wh)
			mi.set_instance_shader_parameter(&"apply_fow", 1.0)
			fnode.add_child(mi)
		ri += 1

	(
		_floor_cutaways
		. append(
			{
				"cutaway": RoomCutaway.new(plan.floor_room_outlines(fi)),
				"runs": runs,
				"img": sides_img,
				"tex": sides_tex,
			}
		)
	)


func _build_floor_doors(fnode: Node3D, fi: int, fy: float, wood_mat: ShaderMaterial) -> void:
	for p in plan.portals:
		if int(p.get("floor", -1)) != fi:
			continue
		if String(p.get("kind", "")) != BuildingPlan.PORTAL_DOOR:
			continue
		var a: Vector2 = p["a"]
		var b: Vector2 = p["b"]
		var width := a.distance_to(b)
		var head := float(p.get("head_y", 2.2))
		var pivot := Node3D.new()
		pivot.name = "Door_%s" % String(p["id"])
		pivot.position = Vector3(a.x, fy, a.y)
		var base_yaw := -atan2(b.y - a.y, b.x - a.x)
		pivot.set_meta(&"base_yaw", base_yaw)
		var leaf := MeshInstance3D.new()
		leaf.name = "Leaf"
		leaf.mesh = BuildingMeshBuilder.build_door_leaf(width, head, 0.14)
		leaf.material_override = wood_mat
		leaf.set_instance_shader_parameter(&"floor_idx", fi)
		leaf.set_instance_shader_parameter(&"indoor_surface", 1.0)
		leaf.set_instance_shader_parameter(&"apply_fow", 1.0)
		pivot.add_child(leaf)
		fnode.add_child(pivot)
		_door_pivots[String(p["id"])] = pivot
		_update_door_visual(String(p["id"]), bool(p.get("open", false)))


func _update_door_visual(portal_id: String, is_open: bool) -> void:
	if not _door_pivots.has(portal_id):
		return
	var pivot: Node3D = _door_pivots[portal_id]
	var base_yaw := float(pivot.get_meta(&"base_yaw", 0.0))
	pivot.rotation.y = base_yaw + (deg_to_rad(82.0) if is_open else 0.0)


func _build_floor_props(
	fnode: Node3D,
	fi: int,
	fy: float,
	stone_mat: ShaderMaterial,
	wood_mat: ShaderMaterial,
	ember_mat: ShaderMaterial
) -> void:
	if fi == 0:
		# Stone hearth + glowing fire embers on north wall of Main Hall.
		_add_prop_box(
			fnode, "Hearth", Vector3(-3.0, fy, -4.9), Vector3(-1.0, fy + 1.5, -4.2), stone_mat, fi
		)
		_add_prop_box(
			fnode,
			"Embers",
			Vector3(-2.5, fy + 0.05, -4.55),
			Vector3(-1.5, fy + 0.35, -4.15),
			ember_mat,
			fi
		)
		# Taproom bar counter & hall dining table.
		_add_prop_box(
			fnode, "BarCounter", Vector3(-6.4, fy, 2.2), Vector3(-3.8, fy + 1.0, 2.8), wood_mat, fi
		)
		_add_prop_box(
			fnode, "HallTable", Vector3(-0.2, fy, -1.8), Vector3(1.8, fy + 0.78, -0.6), wood_mat, fi
		)
	elif fi == 1:
		# Bed in south guest room.
		_add_prop_box(
			fnode, "GuestBed", Vector3(4.8, fy, 3.0), Vector3(6.5, fy + 0.65, 4.4), wood_mat, fi
		)


func _add_prop_box(
	parent: Node3D, prop_name: String, bmin: Vector3, bmax: Vector3, mat: ShaderMaterial, fi: int
) -> void:
	var mi := MeshInstance3D.new()
	mi.name = prop_name
	mi.mesh = BuildingMeshBuilder.build_box(bmin, bmax)
	mi.material_override = mat
	mi.set_instance_shader_parameter(&"floor_idx", fi)
	mi.set_instance_shader_parameter(&"indoor_surface", 1.0)
	mi.set_instance_shader_parameter(&"apply_fow", 1.0)
	parent.add_child(mi)


func _make_surface_mat(shader: Shader, lit: Color, shade: Color, pat: int) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("base_lit", lit)
	mat.set_shader_parameter("base_shade", shade)
	mat.set_shader_parameter("pattern", pat)
	_all_materials.append(mat)
	return mat
