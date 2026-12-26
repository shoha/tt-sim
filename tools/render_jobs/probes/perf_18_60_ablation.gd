extends SceneTree

## Standalone in-run 18 m / 60 m GPU ablation probe for Wave P5-B (Forward+ depth-prepass &
## overdraw diet). Builds the exact same 512 m valley map as tools/bench/perf_512m.gd (without
## modifying perf_512m.gd), opens it in Play mode at pinned 1920x1080 (vsync off), and measures
## per-contributor wall/CPU/draw-call/primitive deltas at table_18m (18 m) and tactical_60m (60 m)
## with start/end baseline drift checks, per-shader inventory, and optional PNG captures.

const Report := preload("res://tools/bench/perf_512m_report.gd")
const HIDE_LAYER := 1 << 19
const TARGET_VIEWS: Array[Dictionary] = [
	{"id": "table_18m", "size_m": 18.0},
	{"id": "tactical_60m", "size_m": 60.0},
]
const ABLATIONS: Array[String] = [
	"air_inline",
	"no_tree_strokes",
	"no_tree_limbs",
	"no_tree_masses",
	"no_tree_impostors",
	"no_bushes",
	"no_trees",
	"no_plants",
	"no_grass_marks",
	"no_dabs",
	"no_solids",
	"no_water",
	"no_weather",
	"no_ground",
	"no_shadows",
]

var _started := false
var _frames := 0
var _start_msec := 0
var _temp_folder := ""


func _initialize() -> void:
	_start_msec = Time.get_ticks_msec()


func _process(_delta: float) -> bool:
	_frames += 1
	if (Time.get_ticks_msec() - _start_msec) / 1000.0 > 600.0:
		printerr("ABL1860| watchdog timeout")
		_cleanup_temp_level()
		quit(3)
		return true
	if not _started and _frames >= 3:
		_started = true
		_run.call_deferred()
	return false


static func _s(rel: String) -> Resource:
	return load("res://" + rel)


## Validates `--reuse-folder` as a single folder segment with no path separators or traversal.
static func is_valid_reuse_folder(folder_name: String) -> bool:
	return (
		not folder_name.is_empty()
		and folder_name != "."
		and folder_name != ".."
		and not folder_name.contains("/")
		and not folder_name.contains("\\")
		and not folder_name.contains("..")
	)


func _parse_opts() -> Dictionary:
	var out := {
		"out": "",
		"frames": 24,
		"settle": 10,
		"size_ft": Report.DEFAULT_SIZE_FT,
		"screenshot_dir": "",
		"all_views": false,
		"reuse_folder": "",
		"keep_folder": false,
	}
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out["out"] = a.substr(6)
		elif a.begins_with("--frames="):
			out["frames"] = maxi(int(a.substr(9)), 5)
		elif a.begins_with("--settle="):
			out["settle"] = maxi(int(a.substr(9)), 3)
		elif a.begins_with("--size-ft="):
			out["size_ft"] = maxi(int(a.substr(10)), 50)
		elif a.begins_with("--screenshot-dir="):
			out["screenshot_dir"] = a.substr(17)
		elif a == "--all-views":
			out["all_views"] = true
		elif a.begins_with("--reuse-folder="):
			out["reuse_folder"] = a.substr(15)
		elif a == "--keep-folder":
			out["keep_folder"] = true
	return out


func _run() -> void:
	var opts := _parse_opts()
	var hd := DisplayServer.get_name() == "headless"
	var res := Vector2i(1920, 1080)
	_s("utils/idle_throttle.gd").set("enabled", false)
	var auto_dir := "user://_abl1860_auto_%d/" % OS.get_process_id()
	_s("scenes/states/authoring/authoring_autosave.gd").set("directory", auto_dir)
	Engine.max_fps = 0
	if not hd:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		if root.get_window() != null:
			root.get_window().size = res
	var meth := RenderingServer.get_current_rendering_method()
	print("ABL1860| start method=%s size_ft=%d" % [meth, int(opts["size_ft"])])

	var host := Node3D.new()
	root.add_child(host)
	current_scene = host
	_s("utils/foliage/foliage_library.gd").call("apply_saved")

	var lvl: Resource = null
	var reuse := String(opts["reuse_folder"])
	if not reuse.is_empty():
		if not is_valid_reuse_folder(reuse):
			printerr("ABL1860| invalid --reuse-folder '%s': must be a single folder name" % reuse)
			host.free()
			quit(2)
			return
		var lm: Node = root.get_node_or_null("LevelManager")
		var folder := String(lm.call("folder_path", reuse))
		if FileAccess.file_exists(folder.path_join("level.json")):
			lvl = lm.call("load_level_folder", reuse, false)
	if lvl == null:
		lvl = await _build_512m_play_level(host, int(opts["size_ft"]), res, hd, reuse)
	if lvl == null:
		printerr("ABL1860| failed to build/load 512 m play level")
		host.free()
		quit(1)
		return

	var pl := await _open_play(host, lvl, res, hd)
	var gm: Node = pl["game_map"]
	var pc: Node = pl["controller"]
	var vp: SubViewport = gm.get("world_viewport")
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)

	var views_to_run: Array[Dictionary] = []
	if bool(opts["all_views"]):
		for vc: Dictionary in Report.CAMERA_VIEWS:
			views_to_run.append(vc)
	else:
		views_to_run.append_array(TARGET_VIEWS)

	var results := {"method": meth, "views": {}}
	var nf := int(opts["frames"])
	var ns := int(opts["settle"])
	var shot_dir := String(opts["screenshot_dir"])
	if not shot_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(shot_dir)

	for vc: Dictionary in views_to_run:
		var vid := String(vc["id"])
		var sz := float(vc["size_m"])
		_set_camera_size(gm, sz)
		await _wait_clipmap_settled(gm, 30000)
		var base0 := await _sample(gm, nf, ns)
		var inv := _shader_inventory(gm)
		print(
			(
				(
					"ABL1860| %s BASE0 wall=%.2fms (p95=%.2f) cpu=%.2f vis_dc=%d sh_dc=%d "
					+ "vis_obj=%d sh_obj=%d prims=%d"
				)
				% [
					vid,
					float(base0["frame_ms"]["median_ms"]),
					float(base0["frame_ms"]["p95_ms"]),
					float(base0["cpu_ms"]["median_ms"]),
					int(base0["visible_draw_calls"]),
					int(base0["shadow_draw_calls"]),
					int(base0["visible_objects"]),
					int(base0["shadow_objects"]),
					int(base0["primitives"]),
				]
			)
		)
		if not shot_dir.is_empty() and not hd:
			await _save_shot(vp, shot_dir.path_join("%s_%s_base.png" % [meth, vid]))

		var abl_map := {}
		var prev_ref := base0
		for ab: String in ABLATIONS:
			var saved := _apply_ablation(gm, pc, ab, {})
			var ar := await _sample(gm, nf, mini(ns, 6))
			if ab == "air_inline" and not shot_dir.is_empty() and not hd:
				await _save_shot(vp, shot_dir.path_join("%s_%s_air_inline.png" % [meth, vid]))
			_apply_ablation(gm, pc, "", saved)
			var post_ref := await _sample(gm, mini(nf, 12), mini(ns, 4))
			var ref_ms := (
				0.5
				* (
					float(prev_ref["frame_ms"]["median_ms"])
					+ float(post_ref["frame_ms"]["median_ms"])
				)
			)
			var am := float(ar["frame_ms"]["median_ms"])
			var delta := ref_ms - am
			ar["ref_ms"] = Report.r3(ref_ms)
			ar["delta_ms"] = Report.r3(delta)
			abl_map[ab] = ar
			prev_ref = post_ref
			print(
				(
					(
						"ABL1860| %s %-18s wall=%6.2fms ref=%6.2fms delta=%+6.2fms "
						+ "vis_dc=%4d sh_dc=%3d vis_obj=%4d prims=%d"
					)
					% [
						vid,
						ab,
						am,
						ref_ms,
						delta,
						int(ar["visible_draw_calls"]),
						int(ar["shadow_draw_calls"]),
						int(ar["visible_objects"]),
						int(ar["primitives"]),
					]
				)
			)

		var base1 := prev_ref
		var drift := (
			float(base1["frame_ms"]["median_ms"])
			/ maxf(float(base0["frame_ms"]["median_ms"]), 0.01)
		)
		print(
			(
				"ABL1860| %s BASE1 wall=%.2fms drift=%.3fx"
				% [vid, float(base1["frame_ms"]["median_ms"]), drift]
			)
		)
		for k: String in inv.keys():
			var row: Dictionary = inv[k]
			print(
				(
					"ABL1860| %s INV %-32s vis=%3d sh=%3d tot=%3d"
					% [vid, k, int(row["vis"]), int(row["sh"]), int(row["tot"])]
				)
			)
		results["views"][vid] = {
			"base0": base0,
			"base1": base1,
			"drift": Report.r3(drift),
			"ablations": abl_map,
			"inventory": inv,
		}

	var out_p := String(opts["out"])
	if not out_p.is_empty():
		Report.write_json(out_p, results)
		print("ABL1860| wrote %s" % out_p)

	await _teardown_play(host, pc, gm)
	if not bool(opts["keep_folder"]):
		_cleanup_temp_level()
	host.free()
	await _shutdown_caches()
	quit.call_deferred(0)


func _build_512m_play_level(
	host: Node, size_ft: int, res: Vector2i, hd: bool, custom_folder: String
) -> Resource:
	var cfg := Report.parse_args(PackedStringArray(["--size-ft=%d" % size_ft]))
	var spec := Report.build_spec(cfg)
	var gm: Node = (_s("scenes/states/playing/game_map.tscn") as PackedScene).instantiate()
	host.add_child(gm)
	_pin_viewport(gm, res, hd)
	var ctrl: Node = _s("scenes/states/authoring/authoring_controller.gd").new()
	host.add_child(ctrl)
	ctrl.call("setup", gm)
	var lvl: Resource = _s("resources/level_data.gd").new()
	lvl.set("level_name", "ABL1860 512m")
	lvl.set("look", _s("painter/render_style.gd").call("season_look", "summer"))
	var ms := spec.duplicate()
	ms["season"] = "summer"
	ctrl.call("start", {"level": lvl, "new_map": ms})
	var dl := Time.get_ticks_msec() + 240000
	while not bool(ctrl.get("_is_open")) and Time.get_ticks_msec() < dl:
		await process_frame
	var sc: Node = ctrl.get("scatter")
	if sc != null:
		sc.set("grow_seconds", 0.0)
	var sdl := Time.get_ticks_msec() + 300000
	while sc != null and Time.get_ticks_msec() < sdl:
		var busy := bool(sc.call("has_prepared_species")) or bool(sc.call("is_regenerating"))
		if not busy and not bool(sc.call("is_growing")):
			break
		await process_frame
	await _populate(ctrl, spec)
	await _wait_authoring_idle(ctrl, 120)
	var doc: RefCounted = ctrl.get("document")
	for k: String in ["scatter", "props"]:
		if ctrl.get(k) != null:
			doc.set(k, ctrl.get(k).call("rows_by_asset"))
	var folder_name := custom_folder
	if folder_name.is_empty():
		folder_name = "_abl1860_%d" % OS.get_process_id()
		_temp_folder = folder_name
	var lm: Node = root.get_node_or_null("LevelManager")
	var folder := String(lm.call("folder_path", folder_name))
	DirAccess.make_dir_recursive_absolute(folder)
	var ttmap := folder.path_join("map.ttmap")
	_s("utils/map/map_document_io.gd").call("write", doc, ttmap)
	lvl.set("level_folder", folder_name)
	lvl.set("map_document", "map.ttmap")
	var jf := FileAccess.open(folder.path_join("level.json"), FileAccess.WRITE)
	if jf != null:
		jf.store_string(JSON.stringify(lvl.call("to_dict"), "\t"))
		jf.close()
	var rel: Resource = lm.call("load_level_folder", folder_name, false)
	if ctrl.get("editor") != null:
		ctrl.get("editor").call("finish_height_work")
	ctrl.call("teardown")
	host.remove_child(ctrl)
	ctrl.queue_free()
	var mbox: Node = gm.get("map_container")
	if mbox != null:
		for child in mbox.get_children():
			mbox.remove_child(child)
			child.free()
	host.remove_child(gm)
	gm.queue_free()
	await _wait_frames(6)
	return rel


func _populate(ctrl: Node, spec: Dictionary) -> void:
	var ed: Object = ctrl.get("editor")
	if ed == null:
		return
	var doc: RefCounted = ed.get("document")
	var ext: Vector2 = doc.call("extent_m")
	var waist := int(_s("resources/water_body.gd").get("Depth")["WAIST"])
	var row_k := int(_s("resources/wall.gd").get("Kind")["ROW"])
	var has_riv := false
	for b: RefCounted in doc.get("water_bodies"):
		has_riv = has_riv or bool(b.call("is_river"))
	if not has_riv:
		var rpts := PackedVector2Array([-ext * 0.22, Vector2(0.0, ext.y * 0.04), ext * 0.22])
		ed.get("terra").call("carve_river", rpts, PackedFloat32Array([3.0]), waist)
		ed.call("finish_height_work")
	var pw: Vector3 = ed.call("to_world", Vector3(0.22 * ext.x, 0.0, -0.22 * ext.y))
	if bool(ed.get("terra").call("paint_pond_begin", waist, pw)):
		ed.call("stroke_dab", pw, pw + Vector3(3.0, 0.0, 2.0), 6.0, 0.6)
		ed.call("flush")
		ed.call("end_stroke")
		ed.call("finish_height_work")
	var vc := Vector3(-ext.x * 0.12, 0.0, -ext.y * 0.14)
	var st_len := minf(24.0, ext.x * 0.35)
	var sa: Vector3 = ed.call("to_world", vc - Vector3(st_len * 0.5, 0.0, 0.0))
	var sb: Vector3 = ed.call("to_world", vc + Vector3(st_len * 0.5, 0.0, 0.0))
	var st_id := int(ed.get("walls").call("place", row_k, sa, sb, -1.0, {"seed": 7, "side": 2}))
	ed.call("finish_height_work")
	if st_id >= 0:
		ed.get("settlements").call("dress", st_id, "farming_hamlet")
		ed.call("finish_height_work")
	var sed: Object = ed.get("structures")
	for i in 4:
		var c := Vector2(vc.x - 9.0 + 6.0 * i, vc.z + (-7.0 if i < 2 else 7.0))
		var pl := PackedVector2Array(
			[c + Vector2(-2.5, -2), c + Vector2(2.5, -2), c + Vector2(2.5, 2), c + Vector2(-2.5, 2)]
		)
		var lot: RefCounted = sed.call("lot", "core:cottage", pl, 100)
		if lot != null:
			sed.call("add", lot)
	ed.call("finish_height_work")
	var led: Object = ed.get("lights")
	for i in 6:
		var lpos := Vector2(vc.x - 10.0 + 4.0 * i, vc.z + (-3.5 if i % 2 == 0 else 3.5))
		led.call("add_light", "lamp" if i % 2 == 0 else "torch", lpos)
	var sun_s := _s("utils/default_sun.gd")
	ctrl.call(
		"_on_atmosphere_sun_changed", sun_s.call("settings_for_time", float(spec["time_of_day"]))
	)
	var w := {
		"rain_intensity": float(spec["rain_intensity"]),
		"snow_intensity": 0.0,
		"fog_intensity": 0.15,
		"wind_intensity": float(spec["wind_intensity"]),
		"wind_seed": 42.0,
		"wind_direction_deg": -1.0,
	}
	ctrl.call("_on_atmosphere_weather_changed", w)
	await _wait_frames(5)


func _open_play(host: Node, lvl: Resource, res: Vector2i, hd: bool) -> Dictionary:
	var gm: Node = (_s("scenes/states/playing/game_map.tscn") as PackedScene).instantiate()
	host.add_child(gm)
	_pin_viewport(gm, res, hd)
	var pc: Node = _s("scenes/states/playing/level_play_controller.gd").new()
	host.add_child(pc)
	pc.call("setup", gm)
	var flag := {"done": false}
	pc.connect("level_loaded", func(_l: Variant) -> void: flag["done"] = true)
	pc.call("play_level", lvl)
	var dl := Time.get_ticks_msec() + 180000
	var env: Object = pc.get("_environment_manager")
	while (
		Time.get_ticks_msec() < dl
		and (not bool(flag["done"]) or (env != null and bool(env.call("painter_pending"))))
	):
		await process_frame
	await _wait_clipmap_settled(gm, 60000)
	await _wait_frames(5)
	return {"game_map": gm, "controller": pc}


func _sample(gm: Node, nf: int, ns: int) -> Dictionary:
	await _wait_frames(ns)
	var vp: SubViewport = gm.get("world_viewport")
	var rid := vp.get_viewport_rid()
	var wall := PackedFloat64Array()
	var cpu := PackedFloat64Array()
	var last := Time.get_ticks_usec()
	for _f in nf:
		await process_frame
		var now := Time.get_ticks_usec()
		wall.append((now - last) / 1000.0)
		last = now
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
	var r_o := RenderingServer.VIEWPORT_RENDER_INFO_OBJECTS_IN_FRAME
	var r_p := RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME
	var r_d := RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME
	var vt := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE
	var st := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW
	return {
		"frame_ms": Report.stats_of(wall),
		"cpu_ms": Report.stats_of(cpu),
		"draw_calls": int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"primitives": int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
		"visible_objects": RenderingServer.viewport_get_render_info(rid, vt, r_o),
		"visible_primitives": RenderingServer.viewport_get_render_info(rid, vt, r_p),
		"visible_draw_calls": RenderingServer.viewport_get_render_info(rid, vt, r_d),
		"shadow_objects": RenderingServer.viewport_get_render_info(rid, st, r_o),
		"shadow_primitives": RenderingServer.viewport_get_render_info(rid, st, r_p),
		"shadow_draw_calls": RenderingServer.viewport_get_render_info(rid, st, r_d),
	}


func _apply_ablation(gm: Node, pc: Node, mode: String, saved: Dictionary) -> Dictionary:
	var vp: SubViewport = gm.get("world_viewport")
	var cam: Camera3D = gm.get("camera_node")
	if vp == null or cam == null:
		return {}
	if mode.is_empty():
		if saved.has("_air_obj"):
			var air_obj: Object = saved["_air_obj"]
			if is_instance_valid(air_obj):
				air_obj.set("mode_override", int(saved["_air_prev"]))
				air_obj.call("sync_mode")
			return {}
		for k: Variant in saved:
			if is_instance_valid(k):
				if k is DirectionalLight3D:
					(k as DirectionalLight3D).shadow_enabled = bool(saved[k])
				else:
					var gi_r := k as GeometryInstance3D
					gi_r.layers = int(saved[k]["l"])
					gi_r.cast_shadow = (
						int(saved[k]["c"]) as GeometryInstance3D.ShadowCastingSetting
					)
		cam.cull_mask |= HIDE_LAYER
		return {}

	if mode == "air_inline":
		var env: Object = pc.get("_environment_manager") if pc != null else null
		var painted: Object = env.get("_painted") if env != null else null
		var pscene: Object = painted.get("scene") if painted != null else null
		var air_obj: Object = pscene.get("air") if pscene != null else null
		if air_obj != null:
			var prev := int(air_obj.get("mode_override"))
			var inline_val := int(_s("painter/painter_air.gd").get("AirMode")["INLINE_FALLBACK"])
			air_obj.set("mode_override", inline_val)
			air_obj.call("sync_mode")
			return {"_air_obj": air_obj, "_air_prev": prev}
		return {}

	var out := {}
	if mode == "no_shadows":
		for n in vp.find_children("*", "DirectionalLight3D", true, false):
			out[n] = (n as DirectionalLight3D).shadow_enabled
			(n as DirectionalLight3D).shadow_enabled = false
		return out

	var rig: Variant = _s("tools/render_jobs/probes/perfaudit_gpu.gd").get("Rig")
	cam.cull_mask &= ~HIDE_LAYER
	for n in vp.find_children("*", "GeometryInstance3D", true, false):
		var gi := n as GeometryInstance3D
		if not gi.is_visible_in_tree():
			continue
		var ck := String(rig.call("class_of", gi))
		var nm := String(gi.name)
		var hit := false
		match mode:
			"no_tree_strokes":
				hit = ck.contains("painter_tree_stroke")
			"no_tree_limbs":
				hit = nm.begins_with("PainterTree_") and nm.ends_with("_1")
			"no_tree_masses":
				hit = nm.begins_with("PainterTree_") and nm.ends_with("_0")
			"no_tree_impostors":
				hit = ck.contains("painter_tree_impostor")
			"no_bushes":
				hit = nm.begins_with("PainterBush")
			"no_trees":
				hit = (
					ck.contains("painter_tree")
					or nm.begins_with("PainterTree")
					or nm.begins_with("PainterBush")
				)
			"no_plants":
				hit = ck.contains("painter_plant")
			"no_grass_marks":
				hit = ck.contains("painter_grass_mark")
			"no_dabs":
				hit = ck.contains("painter_ground_dab")
			"no_solids":
				hit = ck.contains("painter_solid")
			"no_water":
				hit = ck.contains("painter_water") or ck.contains("waterfall")
			"no_weather":
				hit = ck.contains("particles:")
			"no_ground":
				hit = ck.contains("painter_ground") and not ck.contains("painter_ground_dab")
		if hit:
			out[gi] = {"l": gi.layers, "c": gi.cast_shadow}
			gi.layers = HIDE_LAYER
			gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return out


func _shader_inventory(gm: Node) -> Dictionary:
	var vp: SubViewport = gm.get("world_viewport")
	var rig: Variant = _s("tools/render_jobs/probes/perfaudit_gpu.gd").get("Rig")
	var out := {}
	for n in vp.find_children("*", "GeometryInstance3D", true, false):
		var gi := n as GeometryInstance3D
		if not gi.is_visible_in_tree():
			continue
		var ck := String(rig.call("class_of", gi))
		if not out.has(ck):
			out[ck] = {"vis": 0, "sh": 0, "tot": 0}
		out[ck]["tot"] = int(out[ck]["tot"]) + 1
		if gi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			out[ck]["vis"] = int(out[ck]["vis"]) + 1
		if gi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			out[ck]["sh"] = int(out[ck]["sh"]) + 1
	return out


func _save_shot(vp: SubViewport, path: String) -> void:
	await process_frame
	await process_frame
	var img := vp.get_texture().get_image()
	if img != null:
		img.save_png(path)
		print("ABL1860| saved %s" % path)


func _pin_viewport(gm: Node, res: Vector2i, hd: bool) -> void:
	if hd or gm == null:
		return
	if gm.get("viewport_container") != null:
		(gm.get("viewport_container") as SubViewportContainer).stretch = false
	if gm.get("world_viewport") != null:
		var vp := gm.get("world_viewport") as SubViewport
		vp.size = res
		vp.scaling_3d_scale = 1.0


func _set_camera_size(gm: Node, sz: float) -> void:
	var cc: Node = gm.call("get_camera_controller")
	if cc == null:
		return
	cc.set("min_zoom", minf(float(cc.get("min_zoom")), 10.0))
	cc.set("max_zoom", maxf(float(cc.get("max_zoom")), 400.0))
	var orb: Object = cc.call("orbit_view")
	cc.call("set_view_mode", orb)
	orb.set("target_zoom", sz)
	(gm.get("camera_node") as Camera3D).size = sz
	orb.call("update_camera_offset")
	cc.call("finish_zoom")


func _wait_clipmap_settled(gm: Node, timeout_ms: int) -> bool:
	if gm == null or DisplayServer.get_name() == "headless":
		return true
	var mbox: Node = gm.get("map_container")
	if mbox == null:
		return true
	var terrain: Node = mbox.find_child("AuthoredTerrain", true, false)
	if terrain == null:
		return true
	var cm_cls := _s("scenes/terrain/ground_clipmap.gd")
	var dl := Time.get_ticks_msec() + timeout_ms
	await _wait_frames(2)
	while Time.get_ticks_msec() < dl:
		var cm: Node = cm_cls.call("of", terrain)
		if cm == null or bool(cm.call("is_settled")):
			return true
		await process_frame
	return false


func _wait_authoring_idle(ctrl: Node, max_f: int) -> void:
	var ed: Object = ctrl.get("editor")
	var w := 0
	while w < max_f and ed != null:
		var mr: Node = ed.get("map_root")
		var wn: Node = mr.get_node_or_null("AuthoredWater") if mr != null else null
		var sn: Node = mr.get_node_or_null("TerraSession") if mr != null else null
		var sc: Node = ed.get("scatter")
		var b1 := bool(ed.call("has_height_work")) or bool(ed.get("water").call("is_working"))
		var b2 := (
			(wn != null and bool(wn.call("is_refreshing")))
			or (sn != null and not bool(sn.call("is_ready")))
		)
		if not b1 and not b2 and not (sc != null and bool(sc.call("is_regenerating"))):
			break
		await process_frame
		w += 1


func _teardown_play(host: Node, pc: Node, gm: Node) -> void:
	if pc != null and is_instance_valid(pc):
		pc.call("clear_level")
		if pc.get_parent() == host:
			host.remove_child(pc)
		pc.queue_free()
	if gm != null and is_instance_valid(gm):
		var mbox: Node = gm.get("map_container")
		if mbox != null:
			for child in mbox.get_children():
				mbox.remove_child(child)
				child.free()
		if gm.get_parent() == host:
			host.remove_child(gm)
		gm.queue_free()
	await _wait_frames(6)


func _shutdown_caches() -> void:
	if ResourceLoader.has_cached("res://painter/trees/tree_impostor.gd"):
		_s("painter/trees/tree_impostor.gd").call("clear_cache")
	if ResourceLoader.has_cached("res://painter/painter_sheet.gd"):
		_s("painter/painter_sheet.gd").call("clear_cache")
	await _wait_frames(4)


func _cleanup_temp_level() -> void:
	var auto_cls := _s("scenes/states/authoring/authoring_autosave.gd")
	auto_cls.call("discard")
	var auto_p := ProjectSettings.globalize_path(String(auto_cls.get("directory"))).trim_suffix("/")
	if auto_p.contains("_abl1860_auto_"):
		DirAccess.remove_absolute(auto_p)
	var can_clean := (
		not _temp_folder.is_empty()
		and _temp_folder.begins_with("_abl1860_")
		and is_valid_reuse_folder(_temp_folder)
	)
	var lm: Node = root.get_node_or_null("LevelManager") if can_clean else null
	if lm != null:
		var folder := String(lm.call("folder_path", _temp_folder))
		var d := DirAccess.open(folder)
		if d != null:
			for f in d.get_files():
				d.remove(f)
			DirAccess.remove_absolute(folder.trim_suffix("/"))
	_temp_folder = ""


func _wait_frames(n: int) -> void:
	for _i in n:
		await process_frame
