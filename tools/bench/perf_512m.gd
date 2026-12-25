extends SceneTree

## Pinned 512 m automated benchmark, live GPU/CPU profiler, and bottleneck discovery harness
## (PERF-0; docs/PERFORMANCE.md). Loads game scripts lazily via _s() so `--script` compiles
## cleanly before autoloads exist and test_boot_graph stays unchanged.

const SCHEMA_VERSION := 1
const DEFAULT_SIZE_FT := 1680
const DEFAULT_SEED := 1234
const DEFAULT_BIOME := "temperate_forest_summer_s1"
const DEFAULT_LANDFORM := "valley"
const HIDE_LAYER := 1 << 19
const CAMERA_VIEWS := [
	{"id": "table_18m", "size_m": 18.0},
	{"id": "tactical_60m", "size_m": 60.0},
	{"id": "wide_150m", "size_m": 150.0},
	{"id": "overview_320m", "size_m": 320.0},
]
const RANK_SPEC := [
	["open", "total_open_ms", "", "End-to-end map open", -1.0],
	["open", "new_map_ms", "", "NewMap.create full recipe", -1.0],
	["open", "terra_derive_full_ms", "", "Native TerraDerive.derive_full()", -1.0],
	["open", "paint_starting_cover_ms", "", "GDScript cover noise loop", 500.0],
	["open", "paint_sparse_ms", "", "LandformPlacement.paint_sparse loop", 500.0],
	["open", "terrain_collision_build_ms", "", "TerrainCollision Jolt build", 200.0],
	["open", "ground_grid_build_ms", "", "GroundGrid Texture2DArray upload", 200.0],
	["open", "painter_surfaces_zones_ms", "", "PainterSurfaces zone/path rebuild", -1.0],
	["open", "scatter_regen_ms", "", "AuthoredScatter starting-cover regen", 2000.0],
	["edit_cpu", "sculpt_stroke", "worst_ms", "Held sculpt frame worst", 16.7],
	["edit_cpu", "paint_stroke", "first_dab_ms", "First held paint dab", 16.7],
	["edit_cpu", "water_stroke", "worst_ms", "Live river stroke worst", 16.7],
	["edit_cpu", "atmosphere_scrub", "worst_ms", "Time-of-day scrub worst", 16.7],
	["edit_cpu", "painter_occlusion", "full_total_ms", "PainterOcclusion full rebuild", 50.0],
	["edit_cpu", "prop_move_far_from_water", "total_ms", "Prop move far from water", 10.0],
]

var _started := false
var _frames := 0
var _start_msec := 0
var _temp_folder := ""


func _initialize() -> void:
	_start_msec = Time.get_ticks_msec()


func _process(_delta: float) -> bool:
	_frames += 1
	if (Time.get_ticks_msec() - _start_msec) / 1000.0 > 1200.0:
		_cleanup_temp_level()
		quit(3)
		return true
	if not _started and _frames >= 3:
		_started = true
		_run_cli.call_deferred()
	return false


## Parses CLI user args (after `--`) into a deterministic config dictionary.
static func parse_args(args: PackedStringArray) -> Dictionary:
	var c := {"size_ft": DEFAULT_SIZE_FT, "seed": DEFAULT_SEED, "biome_id": DEFAULT_BIOME}
	c["landform"] = DEFAULT_LANDFORM
	c["out_path"] = ""
	c["cpu_only"] = false
	c["skip_edits"] = false
	c["mode"] = "both"
	c["gpu_frames"] = 45
	c["settle_frames"] = 15
	c["resolution"] = Vector2i(1920, 1080)
	var sm := {"--biome": "biome_id", "--landform": "landform", "--out": "out_path"}
	var im := {
		"--size-ft": ["size_ft", 50],
		"--gpu-frames": ["gpu_frames", 5],
		"--settle": ["settle_frames", 1]
	}
	var i := 0
	while i < args.size():
		var tok := String(args[i])
		var eq := tok.find("=")
		var k := tok.substr(0, eq) if eq > 0 else tok
		var nxt := i + 1 < args.size() and not String(args[i + 1]).begins_with("--")
		var v := tok.substr(eq + 1) if eq > 0 else (String(args[i + 1]) if nxt else "")
		var step := 1 if eq > 0 or not nxt else 2
		if k in ["--cpu-only", "--skip-edits"]:
			c[k.substr(2).replace("-", "_")] = true
			step = 1
		elif sm.has(k):
			c[sm[k]] = v
		elif im.has(k):
			c[im[k][0]] = maxi(int(v), int(im[k][1]))
		elif k == "--seed":
			c["seed"] = int(v) & 0x7fffffff
		elif k == "--mode" and v in ["both", "authoring", "play"]:
			c["mode"] = v
		elif k == "--resolution" and v.split("x").size() == 2:
			var p := v.split("x")
			if int(p[0]) >= 320 and int(p[1]) >= 240:
				c["resolution"] = Vector2i(int(p[0]), int(p[1]))
		i += step
	return c


## Builds the deterministic map & sweep spec dictionary from parsed config.
static func build_spec(cfg: Dictionary) -> Dictionary:
	var sft := int(cfg.get("size_ft", DEFAULT_SIZE_FT))
	var c := roundi(float(sft) / 5.0)
	var ext := float(c) * 1.524
	var smp := roundi(ext / 0.25) + 1
	var views: Array[Dictionary] = []
	for e: Dictionary in CAMERA_VIEWS:
		views.append(e.duplicate())
	var d := {"size_ft": sft, "depth_ft": sft, "cells_x": c, "cells_z": c}
	d["extent_m"] = snappedf(ext, 0.01)
	d["samples_x"] = smp
	d["samples_z"] = smp
	d["derive_samples_x"] = 2 * smp - 1
	d["derive_samples_z"] = 2 * smp - 1
	d["biome_id"] = String(cfg.get("biome_id", DEFAULT_BIOME))
	d["landform"] = String(cfg.get("landform", DEFAULT_LANDFORM))
	d["seed"] = int(cfg.get("seed", DEFAULT_SEED)) & 0x7fffffff
	d["time_of_day"] = 19.2
	d["rain_intensity"] = 0.7
	d["wind_intensity"] = 0.4
	d["dusk_lights_target"] = 6
	d["camera_views"] = views
	return d


## Deterministic summary statistics for a millisecond sample series.
static func stats_of(values: PackedFloat64Array) -> Dictionary:
	var n := values.size()
	if n == 0:
		return {
			"n": 0, "min_ms": 0.0, "mean_ms": 0.0, "median_ms": 0.0, "p95_ms": 0.0, "worst_ms": 0.0
		}
	var s := values.duplicate()
	s.sort()
	var sum := 0.0
	for v in s:
		sum += v
	var p95 := clampi(ceili(0.95 * float(n)) - 1, 0, n - 1)
	var d := {"n": n, "min_ms": _r3(s[0]), "mean_ms": _r3(sum / n), "median_ms": _r3(s[n / 2])}
	d["p95_ms"] = _r3(s[p95])
	d["worst_ms"] = _r3(s[n - 1])
	return d


## Validates a benchmark report dictionary against the PERF-0 JSON schema.
static func validate_report(report: Dictionary) -> PackedStringArray:
	var errs := PackedStringArray()
	var dicts := "meta,spec,creation_open,authoring_edits,gpu_sweep,scene_inventory".split(",")
	for k in PackedStringArray(["schema_version", "bottlenecks"]) + dicts:
		if not report.has(k):
			errs.append("missing top-level key: %s" % k)
	if int(report.get("schema_version", -1)) != SCHEMA_VERSION:
		errs.append("schema_version must equal %d" % SCHEMA_VERSION)
	for dk in dicts:
		if not (report.get(dk) is Dictionary):
			errs.append("%s must be Dictionary" % dk)
	if report.get("meta") is Dictionary:
		for mk in "rendering_method,headless,native_available".split(","):
			if not (report["meta"] as Dictionary).has(mk):
				errs.append("meta missing key: %s" % mk)
	if report.get("spec") is Dictionary:
		var sd: Dictionary = report["spec"]
		if int(sd.get("cells_x", 0)) <= 0 or float(sd.get("extent_m", 0.0)) <= 0.0:
			errs.append("spec cells_x and extent_m must be positive")
	var oreq := "new_map_ms,ground_grid_build_ms,terrain_collision_build_ms,"
	if report.get("creation_open") is Dictionary:
		var od: Dictionary = report["creation_open"]
		for ok_k in (oreq + "painter_surfaces_zones_ms,water_warm_ms,total_open_ms").split(","):
			if not od.has(ok_k):
				errs.append("creation_open missing key: %s" % ok_k)
			elif float(od[ok_k]) < 0.0:
				errs.append("creation_open.%s must be >= 0" % ok_k)
	if not (report.get("bottlenecks") is Array):
		errs.append("bottlenecks must be Array")
	return errs


## Ranks the top 10 measured bottlenecks across open, authoring edits, and GPU sweep.
static func rank_bottlenecks(report: Dictionary) -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	var od: Dictionary = report.get("creation_open", {})
	var ed: Dictionary = report.get("authoring_edits", {})
	for r: Array in RANK_SPEC:
		var is_open := String(r[0]) == "open"
		var sec: Dictionary = od if is_open else ed.get(r[1], {})
		var v := float(sec.get(r[1] if is_open else r[2], 0.0))
		var metric := String(r[1]) if is_open else "%s.%s" % [r[1], r[2]]
		var surp := (
			(float(r[4]) > 0.0 and v > float(r[4])) or bool(sec.get("water_flow_refreshed", false))
		)
		_push_item(items, r[0], metric, v, "ms", r[3], surp)
	var gd: Dictionary = report.get("gpu_sweep", {})
	for mk: String in ["play", "authoring"]:
		if not (gd.get(mk) is Dictionary):
			continue
		for vid: String in gd[mk]:
			if not (gd[mk][vid] is Dictionary) or vid.contains("_no_"):
				continue
			var rd: Dictionary = gd[mk][vid]
			var gms := float((rd.get("gpu_ms", {}) as Dictionary).get("median_ms", 0.0))
			var fms := float((rd.get("frame_ms", {}) as Dictionary).get("median_ms", 0.0))
			var ms_val := gms if gms > 0.0 else fms
			var dc := int(rd.get("draw_calls", 0))
			var pr := int(rd.get("primitives", 0))
			var det := "%d dc, %d prims, %.0f MB" % [dc, pr, float(rd.get("video_mem_mb", 0.0))]
			_push_item(
				items, "gpu_frame", "%s.%s.frame_ms" % [mk, vid], ms_val, "ms", det, ms_val > 16.7
			)
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["score"] > b["score"])
	var ranked: Array[Dictionary] = []
	for i in mini(10, items.size()):
		var e := items[i].duplicate()
		e.erase("score")
		e["rank"] = i + 1
		ranked.append(e)
	return ranked


## Fast deterministic headless smoke benchmark for unit tests (small map size).
static func run_small_cpu_smoke(host: Node, sft: int = 50, sv: int = DEFAULT_SEED) -> Dictionary:
	var cfg := parse_args(PackedStringArray(["--size-ft=%d" % sft, "--seed=%d" % sv, "--cpu-only"]))
	var spec := build_spec(cfg)
	var r := {"schema_version": SCHEMA_VERSION, "spec": spec}
	r["meta"] = _collect_meta(Vector2i.ZERO, Vector2i.ZERO, false)
	r["creation_open"] = _measure_creation_cpu(spec, host)
	for sk in "authoring_edits,gpu_sweep,scene_inventory".split(","):
		r[sk] = {"skipped": true}
	r["bottlenecks"] = rank_bottlenecks(r)
	return r


static func _s(rel: String) -> Resource:
	return load("res://" + rel)


static func _r3(v: float) -> float:
	return snappedf(v, 0.001)


static func _ms(t0: int) -> float:
	return _r3((Time.get_ticks_usec() - t0) / 1000.0)


static func _push_item(
	items: Array[Dictionary], cat: String, m: String, v: float, u: String, det: String, surp: bool
) -> void:
	if v <= 0.0:
		return
	var w := 80.0 if cat == "gpu_frame" else (10.0 if cat == "edit_cpu" else 1.0)
	var d := {"category": cat, "metric": m, "value": _r3(v), "unit": u, "detail": det}
	d["is_surprise"] = surp
	d["score"] = v * w
	items.append(d)


static func _collect_meta(wsz: Vector2i, vsz: Vector2i, gp: bool) -> Dictionary:
	var tc := _s("utils/terraform/terra_core.gd")
	var d := {"timestamp_utc": Time.get_datetime_string_from_system(true) + "Z"}
	d["godot_version"] = String(Engine.get_version_info().get("string", ""))
	d["os_name"] = OS.get_name()
	d["cpu_model"] = OS.get_processor_name()
	d["gpu_adapter"] = RenderingServer.get_video_adapter_name()
	d["rendering_method"] = RenderingServer.get_current_rendering_method()
	d["headless"] = DisplayServer.get_name() == "headless"
	d["native_available"] = bool(tc.call("native_available"))
	d["native_version"] = String(tc.call("native_version"))
	d["window_size"] = [wsz.x, wsz.y]
	d["world_viewport_size"] = [vsz.x, vsz.y]
	d["gpu_profile_enabled"] = gp
	return d


func _run_cli() -> void:
	var cfg := parse_args(OS.get_cmdline_user_args())
	var spec := build_spec(cfg)
	var hd := DisplayServer.get_name() == "headless"
	var run_gpu := not hd and not bool(cfg["cpu_only"])
	var gp := "--gpu-profile" in OS.get_cmdline_args()
	var gr: Dictionary = _s("tools/native_sync_guard.gd").call("check_project", "PERF512|")
	if String(gr.get("action", "ok")) == "fail":
		quit(2)
		return
	_s("utils/idle_throttle.gd").set("enabled", false)
	var auto_dir := "user://_perf512m_auto_%d/" % OS.get_process_id()
	_s("scenes/states/authoring/authoring_autosave.gd").set("directory", auto_dir)
	Engine.max_fps = 0
	var res: Vector2i = cfg["resolution"]
	if not hd:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		if root.get_window() != null:
			root.get_window().size = res
	var meth := RenderingServer.get_current_rendering_method()
	print("PERF512| start %dft method=%s gpu=%s" % [spec["size_ft"], meth, str(run_gpu)])
	var host := Node3D.new()
	root.add_child(host)
	current_scene = host
	_s("utils/foliage/foliage_library.gd").call("apply_saved")
	var cr := _measure_creation_cpu(spec, host)
	var au := await _open_live_authoring(host, spec, cr, res, hd)
	var gm: Node = au["game_map"]
	var ctrl: Node = au["controller"]
	var vp_sz := (gm.get("world_viewport") as SubViewport).size if gm != null else Vector2i.ZERO
	var edits := {"skipped": true}
	if not bool(cfg["skip_edits"]) and ctrl != null and ctrl.get("editor") != null:
		var ed: Object = ctrl.get("editor")
		edits = {
			"sculpt_stroke": await _bench_sculpt(ctrl, ed),
			"paint_stroke": await _bench_paint(ctrl, ed),
			"water_stroke": await _bench_water(ctrl, ed),
			"atmosphere_scrub": await _bench_atmosphere(ctrl),
			"painter_occlusion": _bench_occlusion(ctrl),
			"prop_move_far_from_water": await _bench_prop_move(ctrl, ed),
		}
	var inv := _collect_scene_inventory(gm, ctrl)
	var gsw := {"skipped": not run_gpu}
	if run_gpu and gm != null:
		var mopt := String(cfg["mode"])
		var nf := int(cfg["gpu_frames"])
		var ns := int(cfg["settle_frames"])
		if mopt in ["both", "authoring"]:
			gsw["authoring"] = await _run_gpu_sweep(gm, nf, ns, res, "auth")
		if mopt in ["both", "play"]:
			var sv := _save_temp_play_level(ctrl)
			cr["ttmap_size_mb"] = _r3(float(sv["ttmap_bytes"]) / 1048576.0)
			await _teardown(host, ctrl, gm, false)
			var pl := await _open_live_play(host, sv["level"], res, hd)
			cr["play_load_ms"] = _r3(float(pl["play_load_ms"]))
			if pl["game_map"] != null:
				gsw["play"] = await _run_gpu_sweep(pl["game_map"], nf, ns, res, "play")
			await _teardown(host, pl["controller"], pl["game_map"], true)
	else:
		await _teardown(host, ctrl, gm, false)
	_cleanup_temp_level()
	var wsz := DisplayServer.window_get_size() if not hd else Vector2i.ZERO
	var rep := {"schema_version": SCHEMA_VERSION, "meta": _collect_meta(wsz, vp_sz, gp)}
	rep["spec"] = spec
	rep["creation_open"] = cr
	rep["authoring_edits"] = edits
	rep["gpu_sweep"] = gsw
	rep["scene_inventory"] = inv
	rep["bottlenecks"] = rank_bottlenecks(rep)
	var errs := validate_report(rep)
	var out_p := String(cfg["out_path"])
	out_p = "user://bench/perf_512m_%s.json" % meth if out_p.is_empty() else out_p
	_write_json(out_p, rep)
	print("PERF512| wrote %s" % ProjectSettings.globalize_path(out_p))
	host.free()
	quit(0 if errs.is_empty() else 1)


static func _measure_creation_cpu(spec: Dictionary, host: Node) -> Dictionary:
	var nm := _s("utils/new_map.gd")
	var tc := _s("utils/terraform/terra_core.gd")
	var pal := _s("utils/palette/palette_library.gd")
	var rp := String(pal.get("DEFAULT_ROOT"))
	pal.call("get_palette", rp)
	var bid := String(spec["biome_id"])
	var lf := String(spec["landform"])
	var sft := int(spec["size_ft"])
	var sv := int(spec["seed"])
	var cells := Vector2i(int(spec["cells_x"]), int(spec["cells_z"]))
	var surf := String((pal.call("biome", bid, rp) as Dictionary).get("ground_surface", "grass"))
	var pv := String(pal.call("palette_version", rp))
	var t := Time.get_ticks_usec()
	var flat: RefCounted = _s("resources/map_document.gd").call("create_flat", cells, surf, pv, sv)
	var o := {"doc_alloc_ms": _ms(t)}
	t = Time.get_ticks_usec()
	var sl_cls := _s("utils/starting_landform.gd")
	var sh: Dictionary = sl_cls.call("apply", flat, lf, sv, bid, rp)
	o["starting_landform_ms"] = _ms(t)
	var nat := bool(tc.call("native_available"))
	var prims: GDScript = _s("utils/terraform/landform_prims.gd") if nat else null
	t = Time.get_ticks_usec()
	var doc: RefCounted = nm.call("create", sft, bid, sv, rp, lf, sft, prims)
	o["new_map_ms"] = _ms(t)
	t = Time.get_ticks_usec()
	var gld: Dictionary = sh.get("glade", {})
	var clr: Array = sh.get("clearings", [])
	nm.call(
		"paint_starting_cover",
		doc,
		bid,
		sh.get("stage", Vector2.ZERO),
		gld,
		clr,
		sh.get("wood", {})
	)
	o["paint_starting_cover_ms"] = _ms(t)
	t = Time.get_ticks_usec()
	_s("utils/landform/landform_placement.gd").call("paint_sparse", doc, bid, rp)
	o["paint_sparse_ms"] = _ms(t)
	t = Time.get_ticks_usec()
	_s("utils/water/water_warm.gd").call("warm")
	o["water_warm_scripts_ms"] = _ms(t)
	o["water_warm_ms"] = o["water_warm_scripts_ms"]
	var zks := "terra_derive_full_ms,terra_derive_memory_mb,ground_grid_build_ms,"
	for zk in (zks + "terrain_collision_build_ms,painter_surfaces_zones_ms").split(","):
		o[zk] = 0.0
	o["terra_derive_stages_usec"] = {}
	o["total_open_ms"] = o["new_map_ms"]
	if nat and doc.get("terra") != null:
		var der: RefCounted = tc.call("make_derive", doc)
		for p: Dictionary in (doc.get("terra") as RefCounted).get("prims"):
			if not bool(p.get("muted", false)):
				der.call("set_prim", int(p["id"]), int(p["kind"]), p["data"])
		tc.call("set_painted", der, doc)
		t = Time.get_ticks_usec()
		var rep: Dictionary = der.call("derive_full")
		o["terra_derive_full_ms"] = _ms(t)
		o["terra_derive_stages_usec"] = (rep.get("usec", {}) as Dictionary).duplicate(true)
		o["terra_derive_memory_mb"] = _r3(float(der.call("memory_bytes")) / 1048576.0)
		var pr: Node3D = _s("scenes/terrain/authored_terrain.gd").new()
		host.add_child(pr)
		pr.set("document", doc)
		pr.set("palette_root", rp)
		pr.set("_material", ShaderMaterial.new())
		t = Time.get_ticks_usec()
		pr.call("update_collision")
		o["terrain_collision_build_ms"] = _ms(t)
		t = Time.get_ticks_usec()
		_s("scenes/terrain/ground_grid.gd").call("attach", pr, der)
		o["ground_grid_build_ms"] = _ms(t)
		pr.free()
		var gc := float(o["ground_grid_build_ms"]) + float(o["terrain_collision_build_ms"])
		o["total_open_ms"] = _r3(float(o["new_map_ms"]) + gc)
	return o


func _open_live_authoring(
	host: Node, spec: Dictionary, cr: Dictionary, res: Vector2i, hd: bool
) -> Dictionary:
	var t_open := Time.get_ticks_usec()
	var gm: Node = (_s("scenes/states/playing/game_map.tscn") as PackedScene).instantiate()
	host.add_child(gm)
	_pin_viewport(gm, res, hd)
	var ctrl: Node = _s("scenes/states/authoring/authoring_controller.gd").new()
	host.add_child(ctrl)
	ctrl.call("setup", gm)
	var lvl: Resource = _s("resources/level_data.gd").new()
	lvl.set("level_name", "PERF-0 512m")
	lvl.set("look", _s("painter/render_style.gd").call("season_look", "summer"))
	var ms := spec.duplicate()
	ms["season"] = "summer"
	var t := Time.get_ticks_usec()
	ctrl.call("start", {"level": lvl, "new_map": ms})
	var dl := Time.get_ticks_msec() + 240000
	while not bool(ctrl.get("_is_open")) and Time.get_ticks_msec() < dl:
		await process_frame
	cr["open_sheet_ms"] = _ms(t)
	print("PERF512| sheet %.0fms" % cr["open_sheet_ms"])
	t = Time.get_ticks_usec()
	var sc: Node = ctrl.get("scatter")
	if sc != null:
		sc.set("grow_seconds", 0.0)
	var sdl := Time.get_ticks_msec() + 300000
	while sc != null and Time.get_ticks_msec() < sdl:
		var busy := bool(sc.call("has_prepared_species")) or bool(sc.call("is_regenerating"))
		if not busy and not bool(sc.call("is_growing")):
			break
		await process_frame
	cr["scatter_regen_ms"] = _ms(t)
	print("PERF512| scatter %.0fms" % cr["scatter_regen_ms"])
	var surf: Object = _get_painter_surfaces(ctrl.call("get_environment_manager"))
	if surf != null:
		var wf: Object = surf.get("_water").get("_field") if surf.get("_water") != null else null
		if wf != null:
			var wt: Dictionary = wf.get("timings")
			cr["water_field_build_ms"] = _r3(float(wt.get("field", 0.0)))
			cr["water_mesh_build_ms"] = _r3(float(wt.get("mesh", 0.0)))
			cr["water_tex_upload_ms"] = _r3(float(wt.get("textures", 0.0)))
			var wsum := float(wt.get("field", 0.0)) + float(wt.get("mesh", 0.0))
			cr["water_warm_ms"] = _r3(
				float(cr["water_warm_scripts_ms"]) + wsum + float(wt.get("textures", 0.0))
			)
		t = Time.get_ticks_usec()
		surf.set("_zone_whole", true)
		surf.call("_rebuild_zone")
		cr["painter_surfaces_zones_ms"] = _ms(t)
		cr["painter_zone_ms"] = _r3(float(surf.get("last_zone_usec")) / 1000.0)
		cr["painter_paths_ms"] = _r3(float(surf.get("last_paths_usec")) / 1000.0)
		print("PERF512| zones %.0fms" % cr["painter_surfaces_zones_ms"])
	t = Time.get_ticks_usec()
	await _populate_realistic_512m(ctrl, spec)
	cr["village_lights_rain_ms"] = _ms(t)
	await _wait_authoring_idle(ctrl, 120)
	cr["total_open_ms"] = _ms(t_open)
	var doc: RefCounted = ctrl.get("document")
	if sc != null and doc != null:
		doc.set("scatter", sc.call("rows_by_asset"))
		var md := _s("resources/map_document.gd")
		cr["scatter_rows"] = int(md.call("row_count", doc.get("scatter")))
		cr["scatter_species"] = int(sc.call("resolved_species_count"))
	print("PERF512| open %.0fms rows=%d" % [cr["total_open_ms"], int(cr.get("scatter_rows", 0))])
	return {"game_map": gm, "controller": ctrl}


func _populate_realistic_512m(ctrl: Node, spec: Dictionary) -> void:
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
	var pw := _frac_world(ed, Vector2(0.72, 0.28))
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
		led.call(
			"add_light",
			"lamp" if i % 2 == 0 else "torch",
			Vector2(vc.x - 10.0 + 4.0 * i, vc.z + (-3.5 if i % 2 == 0 else 3.5))
		)
	ctrl.call(
		"_on_atmosphere_sun_changed",
		_s("utils/default_sun.gd").call("settings_for_time", float(spec["time_of_day"]))
	)
	var w := {
		"rain_intensity": float(spec["rain_intensity"]),
		"snow_intensity": 0.0,
		"fog_intensity": 0.15
	}
	w["wind_intensity"] = float(spec["wind_intensity"])
	w["wind_seed"] = 42.0
	w["wind_direction_deg"] = -1.0
	ctrl.call("_on_atmosphere_weather_changed", w)
	await _wait_frames(5)


func _run_dabs(
	ed: Object, f0: Vector2, f1: Vector2, n: int, rad: float, dt: float
) -> PackedFloat64Array:
	var frames := PackedFloat64Array()
	var p0 := _frac_world(ed, f0)
	var p1 := _frac_world(ed, f1)
	for i in n:
		var t0 := Time.get_ticks_usec()
		ed.call("stroke_dab", p0.lerp(p1, float(i) / n), p0.lerp(p1, float(i + 1) / n), rad, dt)
		ed.call("flush")
		frames.append((Time.get_ticks_usec() - t0) / 1000.0)
		await process_frame
	return frames


func _bench_sculpt(ctrl: Node, ed: Object) -> Dictionary:
	await _wait_authoring_idle(ctrl, 120)
	var op := int(_s("utils/height_brush.gd").get("RAISE"))
	if not bool(ed.call("begin_height_stroke", op, 0.0)):
		return {"error": "sculpt refused"}
	var frames := await _run_dabs(ed, Vector2(0.18, 0.72), Vector2(0.26, 0.78), 20, 5.0, 1.0 / 60.0)
	var ts := Time.get_ticks_usec()
	ed.call("end_stroke")
	var sf := await _wait_authoring_idle(ctrl, 300)
	var sess: Node = ed.get("terra").call("session")
	var st := stats_of(frames)
	st["frames_n"] = 20
	st["settle_ms"] = _ms(ts)
	st["settle_frames"] = sf
	st["last_held_stages"] = sess.get("last_held_stages").duplicate(true) if sess != null else {}
	return st


func _bench_paint(ctrl: Node, ed: Object) -> Dictionary:
	await _wait_authoring_idle(ctrl, 120)
	var pal := _s("utils/palette/palette_library.gd")
	var built: PackedStringArray = pal.call(
		"surfaces_with_role", "built", String(ed.get("palette_root"))
	)
	var surf := String(built[0]) if not built.is_empty() else "cobblestone"
	if not bool(ed.call("begin_surface_stroke", surf, false)):
		return {"error": "paint refused"}
	var frames := await _run_dabs(ed, Vector2(0.20, 0.22), Vector2(0.28, 0.26), 15, 3.5, 0.12)
	var te := Time.get_ticks_usec()
	ed.call("end_stroke")
	var end_ms := _ms(te)
	var ts := Time.get_ticks_usec()
	await _wait_authoring_idle(ctrl, 240)
	var st := stats_of(frames)
	st["frames_n"] = 15
	st["first_dab_ms"] = _r3(frames[0]) if not frames.is_empty() else 0.0
	st["end_stroke_ms"] = end_ms
	st["settle_ms"] = _ms(ts)
	return st


func _bench_water(ctrl: Node, ed: Object) -> Dictionary:
	await _wait_authoring_idle(ctrl, 120)
	var waist := int(_s("resources/water_body.gd").get("Depth")["WAIST"])
	var live: Object = ed.get("terra").get("water_live")
	var p0 := _frac_world(ed, Vector2(0.74, 0.68))
	var p1 := _frac_world(ed, Vector2(0.84, 0.76))
	if live == null or not bool(live.call("begin", "river", waist, p0)):
		return {"error": "live river refused"}
	var frames := PackedFloat64Array()
	var pts := PackedVector2Array([Vector2(p0.x, p0.z)])
	for i in 15:
		var pt := p0.lerp(p1, float(i + 1) / 15.0)
		pts.append(Vector2(pt.x, pt.z))
		var t0 := Time.get_ticks_usec()
		live.call("river_frame", pts, 1.8)
		frames.append((Time.get_ticks_usec() - t0) / 1000.0)
		await process_frame
	var ts := Time.get_ticks_usec()
	live.call("end_river", pts, 1.8)
	await _wait_authoring_idle(ctrl, 400)
	var surf: Object = _get_painter_surfaces(ctrl.call("get_environment_manager"))
	var pw: Object = surf.get("_water") if surf != null else null
	var wf: Object = pw.get("_field") if pw != null else null
	var wt: Dictionary = wf.get("timings") if wf != null else {}
	var st := stats_of(frames)
	st["live_used"] = true
	st["frames_n"] = frames.size()
	st["settle_ms"] = _ms(ts)
	st["flow_upload_ms"] = _r3(float(wt.get("textures", 0.0)))
	st["water_field_worker_ms"] = (wt.get("worker", {}) as Dictionary).duplicate(true)
	return st


func _bench_atmosphere(ctrl: Node) -> Dictionary:
	var sun_s := _s("utils/default_sun.gd")
	var ticks := PackedFloat64Array()
	for h: float in [17.8, 18.4, 19.0, 19.6, 19.2]:
		var t0 := Time.get_ticks_usec()
		ctrl.call("_on_atmosphere_sun_changed", sun_s.call("settings_for_time", h))
		ticks.append((Time.get_ticks_usec() - t0) / 1000.0)
		await process_frame
	var st := stats_of(ticks)
	st["ticks_n"] = 5
	st["per_tick_ms"] = Array(ticks).map(func(v: float) -> float: return _r3(v))
	return st


func _bench_occlusion(ctrl: Node) -> Dictionary:
	var surf: Object = _get_painter_surfaces(ctrl.call("get_environment_manager"))
	if surf == null or surf.get("_occlusion") == null:
		return {"error": "no PainterOcclusion"}
	var occ: Object = surf.get("_occlusion")
	(occ.get("_marks") as Array).clear()
	(occ.get("_held") as Dictionary).clear()
	var t0 := Time.get_ticks_usec()
	occ.call("rebuild")
	var d := {"full_total_ms": _ms(t0), "texel_m": _r3(float(occ.get("texel_m")))}
	var s: Dictionary = (occ.call("stats") as Dictionary).duplicate(true)
	var t1 := Time.get_ticks_usec()
	occ.call("rebuild")
	d["incremental_total_ms"] = _ms(t1)
	for k in "collect_ms,bake_ms,upload_ms,dabs_ms".split(","):
		d[k] = _r3(float(s.get(k, 0.0)))
	for k in "marks,sites,dabs_built,texels".split(","):
		d[k] = int(s.get(k, 0))
	return d


func _bench_prop_move(ctrl: Node, ed: Object) -> Dictionary:
	await _wait_authoring_idle(ctrl, 120)
	var flow := _s("utils/water/water_flow_baker.gd")
	var b_ids: PackedStringArray = ed.get("document").get("biome_ids")
	var bid := b_ids[0] if not b_ids.is_empty() else DEFAULT_BIOME
	var rules: Array = _s("utils/palette/palette_library.gd").call(
		"species", bid, String(ed.get("palette_root"))
	)
	var obs_rule := {}
	for r: Dictionary in rules:
		var a: Array = r.get("assets", [])
		if not a.is_empty() and bool(flow.call("is_obstacle_asset", String(a[0]))):
			obs_rule = r
			break
	if obs_rule.is_empty():
		return {"error": "no obstacle prop"}
	var far := _frac_world(ed, Vector2(0.12, 0.88))
	far.y = float(ed.call("ground_height_at", far))
	var dst := far + Vector3(4.5, 0.0, 2.5)
	dst.y = float(ed.call("ground_height_at", dst))
	var h: Dictionary = ed.call("place_prop", obs_rule, far, Vector3.UP)
	ed.call("commit_prop_edit")
	await _wait_authoring_idle(ctrl, 60)
	var mv: Object = ed.get("prop_move")
	var t0 := Time.get_ticks_usec()
	mv.call("move", h, dst, Vector3.UP)
	var t1 := Time.get_ticks_usec()
	mv.call("commit")
	var t2 := Time.get_ticks_usec()
	var wn: Node = ed.get("map_root").get_node_or_null("AuthoredWater")
	var ref := wn != null and bool(wn.call("is_refreshing"))
	await _wait_authoring_idle(ctrl, 120)
	var d := {
		"obstacle_asset_id": String(h.get("asset_id", "")), "move_ms": _r3((t1 - t0) / 1000.0)
	}
	d["commit_ms"] = _r3((t2 - t1) / 1000.0)
	d["total_ms"] = _r3((t2 - t0) / 1000.0)
	d["settle_ms"] = _ms(t2)
	d["water_flow_refreshed"] = ref
	return d


func _run_gpu_sweep(gm: Node, nf: int, ns: int, res: Vector2i, tag: String) -> Dictionary:
	_pin_viewport(gm, res, false)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var vp: SubViewport = gm.get("world_viewport")
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	var out := {}
	for vc: Dictionary in CAMERA_VIEWS:
		var vid := String(vc["id"])
		_set_camera_size(gm, float(vc["size_m"]))
		var r := await _sample_viewpoint(gm, nf, ns)
		out[vid] = r
		var gms := float(r["gpu_ms"]["median_ms"])
		var wms := float(r["frame_ms"]["median_ms"])
		print(
			"PERF512| %s %s gpu=%.2f wall=%.2f dc=%d" % [tag, vid, gms, wms, int(r["draw_calls"])]
		)
	for ab: String in ["no_scatter", "no_grass_dabs", "no_trees", "no_shadows", "no_weather"]:
		var saved := _set_ablation(gm, ab, {})
		_set_camera_size(gm, 320.0)
		var ar := await _sample_viewpoint(gm, mini(nf, 15), mini(ns, 6))
		out["overview_320m_" + ab] = ar
		_set_ablation(gm, "", saved)
		var aw := float(ar["frame_ms"]["median_ms"])
		var dw := float(out["overview_320m"]["frame_ms"]["median_ms"]) - aw
		print("PERF512| %s ov_%s wall=%.2f d=%.2f dc=%d" % [tag, ab, aw, dw, int(ar["draw_calls"])])
	return out


func _sample_viewpoint(gm: Node, nf: int, ns: int) -> Dictionary:
	await _wait_frames(ns)
	var vp: SubViewport = gm.get("world_viewport")
	var rid := vp.get_viewport_rid()
	var rrid := root.get_viewport_rid()
	var wall := PackedFloat64Array()
	var gpu := PackedFloat64Array()
	var rgpu := PackedFloat64Array()
	var cpu := PackedFloat64Array()
	var last := Time.get_ticks_usec()
	for _f in nf:
		await process_frame
		var now := Time.get_ticks_usec()
		wall.append((now - last) / 1000.0)
		last = now
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
		rgpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rrid))
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
	var cam: Camera3D = gm.get("camera_node")
	var mb := 1048576.0
	var o := {"actual_camera_size": _r3(cam.size) if cam != null else 0.0}
	o["viewport_size"] = [vp.size.x, vp.size.y]
	o["frame_ms"] = stats_of(wall)
	o["gpu_ms"] = stats_of(gpu)
	o["root_gpu_ms"] = stats_of(rgpu)
	o["cpu_ms"] = stats_of(cpu)
	o["draw_calls"] = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	o["primitives"] = int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	o["video_mem_mb"] = _r3(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / mb)
	o["texture_mem_mb"] = _r3(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / mb)
	o["buffer_mem_mb"] = _r3(Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / mb)
	o["static_ram_mb"] = _r3(Performance.get_monitor(Performance.MEMORY_STATIC) / mb)
	o["static_ram_peak_mb"] = _r3(OS.get_static_memory_peak_usage() / mb)
	o["node_count"] = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var r_o := RenderingServer.VIEWPORT_RENDER_INFO_OBJECTS_IN_FRAME
	var r_p := RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME
	var r_d := RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME
	var vt := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE
	var st := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW
	for p: Array in [[vt, "visible"], [st, "shadow"]]:
		o[p[1] + "_objects"] = RenderingServer.viewport_get_render_info(rid, int(p[0]), r_o)
		o[p[1] + "_primitives"] = RenderingServer.viewport_get_render_info(rid, int(p[0]), r_p)
		o[p[1] + "_draw_calls"] = RenderingServer.viewport_get_render_info(rid, int(p[0]), r_d)
	return o


func _collect_scene_inventory(gm: Node, ctrl: Node) -> Dictionary:
	if gm == null or gm.get("world_viewport") == null:
		return {"skipped": true}
	var rig: Variant = _s("tools/render_jobs/probes/perfaudit_gpu.gd").get("Rig")
	var vp: SubViewport = gm.get("world_viewport")
	var classes := {}
	var species := {}
	var textures := {}
	for node in vp.find_children("*", "GeometryInstance3D", true, false):
		var gi := node as GeometryInstance3D
		if not gi.is_visible_in_tree():
			continue
		var ck := String(rig.call("class_of", gi))
		var mesh: Mesh = null
		var inst := 1
		if gi is MultiMeshInstance3D and (gi as MultiMeshInstance3D).multimesh != null:
			var mm := (gi as MultiMeshInstance3D).multimesh
			mesh = mm.mesh
			inst = (
				mm.visible_instance_count if mm.visible_instance_count >= 0 else mm.instance_count
			)
		elif gi is MeshInstance3D:
			mesh = (gi as MeshInstance3D).mesh
		var tris := int(rig.call("triangles", mesh)) if mesh != null else 0
		var cast := 1 if gi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF else 0
		_accum(classes, ck, inst, tris * inst, cast)
		if gi is MultiMeshInstance3D and mesh != null:
			var sp := mesh.resource_name if not mesh.resource_name.is_empty() else String(gi.name)
			_accum(species, sp, inst, tris * inst, cast)
		_collect_textures(gi, mesh, ck, textures)
	var mbox: Node = gm.get("map_container")
	var tc: Node = mbox.find_child("TerrainCollision", true, false) if mbox != null else null
	var sub := {
		"light_3d_count": vp.find_children("*", "Light3D", true, false).size(),
		"collision_tiles": tc.get_child_count() if tc != null else 0
	}
	if ctrl != null and ctrl.get("document") != null:
		var md: GDScript = _s("resources/map_document.gd")
		sub["scatter_rows"] = int(md.call("row_count", ctrl.get("document").get("scatter")))
		sub["prop_rows"] = int(md.call("row_count", ctrl.get("document").get("props")))
	var by_t := func(a: Dictionary, b: Dictionary) -> bool: return a["triangles"] > b["triangles"]
	var cl := classes.values()
	cl.sort_custom(by_t)
	var sl := species.values()
	sl.sort_custom(by_t)
	var tl := textures.values()
	tl.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["mb"] > b["mb"])
	return {
		"shader_classes": cl,
		"subsystems": sub,
		"top_multimesh_species": sl.slice(0, mini(20, sl.size())),
		"top_textures": tl.slice(0, mini(20, tl.size()))
	}


static func _accum(bucket: Dictionary, key: String, inst: int, tris: int, cast: int) -> void:
	if not bucket.has(key):
		bucket[key] = {"name": key, "nodes": 0, "instances": 0, "triangles": 0, "shadow_casters": 0}
	bucket[key]["nodes"] += 1
	bucket[key]["instances"] += inst
	bucket[key]["triangles"] += tris
	bucket[key]["shadow_casters"] += cast


static func _collect_textures(
	gi: GeometryInstance3D, mesh: Mesh, ck: String, out: Dictionary
) -> void:
	var m: Material = gi.material_override
	if m == null and mesh != null and mesh.get_surface_count() > 0:
		m = mesh.surface_get_material(0)
	var sm := m as ShaderMaterial
	if sm == null or sm.shader == null:
		return
	for u: Dictionary in sm.shader.get_shader_uniform_list():
		var v: Variant = sm.get_shader_parameter(u["name"])
		if not (v is Texture) or out.has((v as Texture).get_rid()):
			continue
		var tex := v as Texture
		var tl := tex as TextureLayered
		var img: Image = (
			tl.get_layer_data(0) if tl != null else (tex.get_image() if tex is Texture2D else null)
		)
		var lyr := tl.get_layers() if tl != null else 1
		var mb := _r3(float(img.get_data().size() * lyr) / 1048576.0) if img != null else 0.0
		var d := {"mb": mb, "layers": lyr, "param": String(u["name"]), "class_name": ck}
		d["path"] = tex.resource_path.get_file()
		out[tex.get_rid()] = d


func _save_temp_play_level(ctrl: Node) -> Dictionary:
	var doc: RefCounted = ctrl.get("document")
	if doc == null:
		return {"level": null, "ttmap_bytes": 0}
	for k: String in ["scatter", "props"]:
		if ctrl.get(k) != null:
			doc.set(k, ctrl.get(k).call("rows_by_asset"))
	var lvl: Resource = ctrl.get("level")
	_temp_folder = "_perf512m_%d" % OS.get_process_id()
	var lm: Node = root.get_node_or_null("LevelManager")
	var folder := String(lm.call("folder_path", _temp_folder))
	DirAccess.make_dir_recursive_absolute(folder)
	var ttmap := folder.path_join("map.ttmap")
	_s("utils/map/map_document_io.gd").call("write", doc, ttmap)
	lvl.set("level_folder", _temp_folder)
	lvl.set("map_document", "map.ttmap")
	var jf := FileAccess.open(folder.path_join("level.json"), FileAccess.WRITE)
	if jf != null:
		jf.store_string(JSON.stringify(lvl.call("to_dict"), "\t"))
		jf.close()
	var rel: Resource = lm.call("load_level_folder", _temp_folder, false)
	return {"level": rel, "ttmap_bytes": FileAccess.get_file_as_bytes(ttmap).size()}


func _open_live_play(host: Node, lvl: Resource, res: Vector2i, hd: bool) -> Dictionary:
	if lvl == null:
		return {"game_map": null, "controller": null, "play_load_ms": 0.0}
	var t0 := Time.get_ticks_usec()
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
	await _wait_frames(30)
	return {"game_map": gm, "controller": pc, "play_load_ms": _ms(t0)}


func _teardown(host: Node, ctrl: Node, gm: Node, is_play: bool) -> void:
	if ctrl != null and is_instance_valid(ctrl):
		if is_play:
			ctrl.call("clear_level")
		elif ctrl.get("editor") != null:
			ctrl.get("editor").call("finish_height_work")
			ctrl.get("editor").get("terra").call("release_water")
		host.remove_child(ctrl)
		ctrl.queue_free()
	if gm != null and is_instance_valid(gm):
		host.remove_child(gm)
		gm.queue_free()
	await _wait_frames(4)


func _cleanup_temp_level() -> void:
	var auto_cls := _s("scenes/states/authoring/authoring_autosave.gd")
	auto_cls.call("discard")
	var auto_p := ProjectSettings.globalize_path(String(auto_cls.get("directory"))).trim_suffix("/")
	if auto_p.contains("_perf512m_auto_"):
		DirAccess.remove_absolute(auto_p)
	var lm: Node = root.get_node_or_null("LevelManager") if not _temp_folder.is_empty() else null
	if lm != null:
		var folder := String(lm.call("folder_path", _temp_folder))
		var d := DirAccess.open(folder)
		if d != null:
			for f in d.get_files():
				d.remove(f)
			DirAccess.remove_absolute(folder.trim_suffix("/"))
	_temp_folder = ""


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


func _set_ablation(gm: Node, mode: String, saved: Dictionary) -> Dictionary:
	var vp: SubViewport = gm.get("world_viewport")
	var cam: Camera3D = gm.get("camera_node")
	if vp == null or cam == null:
		return {}
	if mode.is_empty():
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
	var out := {}
	if mode == "no_shadows":
		for n in vp.find_children("*", "DirectionalLight3D", true, false):
			out[n] = (n as DirectionalLight3D).shadow_enabled
			(n as DirectionalLight3D).shadow_enabled = false
		return out
	var rig: Variant = _s("tools/render_jobs/probes/perfaudit_gpu.gd").get("Rig")
	var pats := {
		"no_scatter":
		["painter_plant", "painter_tree", "painter_grass_mark", "painter_ground_dab", "foliage"],
		"no_grass_dabs": ["painter_grass_mark", "painter_ground_dab", "painter_plant"],
		"no_trees": ["painter_tree"],
		"no_weather": ["particles:"],
	}
	var want: Array = pats.get(mode, [])
	cam.cull_mask &= ~HIDE_LAYER
	for n in vp.find_children("*", "GeometryInstance3D", true, false):
		var gi := n as GeometryInstance3D
		var ck := String(rig.call("class_of", gi))
		if want.any(func(p: String) -> bool: return ck.contains(p)):
			out[gi] = {"l": gi.layers, "c": gi.cast_shadow}
			gi.layers = HIDE_LAYER
			gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return out


func _wait_frames(n: int) -> void:
	for _i in n:
		await process_frame


func _wait_authoring_idle(ctrl: Node, max_f: int) -> int:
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
	return w


static func _frac_world(ed: Object, frac: Vector2) -> Vector3:
	var ext: Vector2 = ed.get("document").call("extent_m")
	return ed.call("to_world", Vector3((frac.x - 0.5) * ext.x, 0.0, (frac.y - 0.5) * ext.y))


static func _get_painter_surfaces(env: Object) -> Object:
	return (
		env.get("_painted").get("surfaces") if env != null and env.get("_painted") != null else null
	)


static func _write_json(path: String, report: Dictionary) -> void:
	var p := ProjectSettings.globalize_path(path)
	DirAccess.make_dir_recursive_absolute(p.get_base_dir())
	var f := FileAccess.open(p, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, "\t", true) + "\n")
