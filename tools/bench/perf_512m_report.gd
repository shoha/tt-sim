extends RefCounted

## Pure reporting, schema validation, CLI parsing, scene inventory, and bottleneck ranking for
## tools/bench/perf_512m.gd (PERF-0; docs/PERFORMANCE.md). Kept in a sibling module with lazy
## loads so perf_512m.gd stays concise and test_boot_graph stays unchanged.

const SCHEMA_VERSION := 1
const DEFAULT_SIZE_FT := 1680
const DEFAULT_SEED := 1234
const DEFAULT_BIOME := "temperate_forest_summer_s1"
const DEFAULT_LANDFORM := "valley"
## Guard ceiling (100 TB in bytes) catching Metal 4.0 uint64 underflow wraparound (~1.84e19 B).
const MAX_VALID_MEM_BYTES := 1e14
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


static func _s(rel: String) -> Resource:
	return load("res://" + rel)


static func r3(v: float) -> float:
	return snappedf(v, 0.001)


## Converts a Performance memory monitor byte count to MB, returning -1.0 when invalid or wrapped
## around uint64 underflow (observed on Godot 4.7.2 Metal 4.0 RENDER_TEXTURE_MEM_USED).
static func safe_mem_mb(raw_bytes: float) -> float:
	if is_nan(raw_bytes) or is_inf(raw_bytes) or raw_bytes < 0.0 or raw_bytes > MAX_VALID_MEM_BYTES:
		return -1.0
	return r3(raw_bytes / 1048576.0)


## Parses CLI user args (after `--`) into a deterministic config dictionary.
static func parse_args(args: PackedStringArray) -> Dictionary:
	var c := {
		"size_ft": DEFAULT_SIZE_FT,
		"seed": DEFAULT_SEED,
		"biome_id": DEFAULT_BIOME,
		"landform": DEFAULT_LANDFORM,
		"out_path": "",
		"cpu_only": false,
		"skip_edits": false,
		"mode": "both",
		"gpu_frames": 45,
		"settle_frames": 15,
		"resolution": Vector2i(1920, 1080),
	}
	var sm := {"--biome": "biome_id", "--landform": "landform", "--out": "out_path"}
	var im := {
		"--size-ft": ["size_ft", 50],
		"--gpu-frames": ["gpu_frames", 5],
		"--settle": ["settle_frames", 1],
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
		else:
			step = 1
		i += step
	return c


## Builds the deterministic map & sweep spec dictionary from parsed config.
static func build_spec(cfg: Dictionary) -> Dictionary:
	var sft := int(cfg.get("size_ft", DEFAULT_SIZE_FT))
	var cells := roundi(float(sft) / 5.0)
	var ext := float(cells) * 1.524
	var smp := roundi(ext / 0.25) + 1
	var views: Array[Dictionary] = []
	for e: Dictionary in CAMERA_VIEWS:
		views.append(e.duplicate())
	return {
		"size_ft": sft,
		"depth_ft": sft,
		"cells_x": cells,
		"cells_z": cells,
		"extent_m": snappedf(ext, 0.01),
		"samples_x": smp,
		"samples_z": smp,
		"derive_samples_x": 2 * smp - 1,
		"derive_samples_z": 2 * smp - 1,
		"biome_id": String(cfg.get("biome_id", DEFAULT_BIOME)),
		"landform": String(cfg.get("landform", DEFAULT_LANDFORM)),
		"seed": int(cfg.get("seed", DEFAULT_SEED)) & 0x7fffffff,
		"time_of_day": 19.2,
		"rain_intensity": 0.7,
		"wind_intensity": 0.4,
		"dusk_lights_target": 6,
		"camera_views": views,
	}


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
	return {
		"n": n,
		"min_ms": r3(s[0]),
		"mean_ms": r3(sum / float(n)),
		"median_ms": r3(s[n / 2]),
		"p95_ms": r3(s[p95]),
		"worst_ms": r3(s[n - 1]),
	}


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


static func _push_item(
	items: Array[Dictionary], cat: String, m: String, v: float, u: String, det: String, surp: bool
) -> void:
	if v <= 0.0:
		return
	var w := 80.0 if cat == "gpu_frame" else (10.0 if cat == "edit_cpu" else 1.0)
	(
		items
		. append(
			{
				"category": cat,
				"metric": m,
				"value": r3(v),
				"unit": u,
				"detail": det,
				"is_surprise": surp,
				"score": v * w,
			}
		)
	)


## Builds the metadata block for a benchmark report.
static func collect_meta(
	wsz: Vector2i, vsz: Vector2i, gp: bool, errors: PackedStringArray = PackedStringArray()
) -> Dictionary:
	var tc := _s("utils/terraform/terra_core.gd")
	var d := {
		"timestamp_utc": Time.get_datetime_string_from_system(true) + "Z",
		"godot_version": String(Engine.get_version_info().get("string", "")),
		"os_name": OS.get_name(),
		"cpu_model": OS.get_processor_name(),
		"gpu_adapter": RenderingServer.get_video_adapter_name(),
		"rendering_method": RenderingServer.get_current_rendering_method(),
		"headless": DisplayServer.get_name() == "headless",
		"native_available": bool(tc.call("native_available")),
		"native_version": String(tc.call("native_version")),
		"window_size": [wsz.x, wsz.y],
		"world_viewport_size": [vsz.x, vsz.y],
		"gpu_profile_enabled": gp,
	}
	if not errors.is_empty():
		d["errors"] = Array(errors)
	return d


## Collects visible scene inventory at the active camera pose, separating SHADOWS_ONLY casters
## from visible draw geometry and splitting PainterBush cells vs live/impostored PainterTree cells.
static func collect_scene_inventory(
	vp: SubViewport, cam: Camera3D, map_box: Node, doc: RefCounted
) -> Dictionary:
	if vp == null:
		return {"skipped": true}
	var rig: Variant = _s("tools/render_jobs/probes/perfaudit_gpu.gd").get("Rig")
	var classes := {}
	var species := {}
	var textures := {}
	var sub := {
		"light_3d_count": vp.find_children("*", "Light3D", true, false).size(),
		"collision_tiles": 0,
		"visible_draw_nodes": 0,
		"visible_draw_triangles": 0,
		"shadows_only_nodes": 0,
		"shadows_only_triangles": 0,
		"painter_bush_nodes": 0,
		"painter_bush_instances": 0,
		"painter_bush_triangles": 0,
		"painter_tree_live_nodes": 0,
		"painter_tree_live_instances": 0,
		"painter_tree_live_triangles": 0,
		"painter_tree_impostor_nodes": 0,
		"painter_tree_impostor_instances": 0,
		"painter_tree_shadows_only_nodes": 0,
		"painter_tree_shadows_only_triangles": 0,
	}
	for node in vp.find_children("*", "GeometryInstance3D", true, false):
		var gi := node as GeometryInstance3D
		if not gi.is_visible_in_tree():
			continue
		var is_sh_only := gi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		var base_ck := String(rig.call("class_of", gi))
		var ck := base_ck + (":shadows_only" if is_sh_only else "")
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
		var tris := (int(rig.call("triangles", mesh)) if mesh != null else 0) * inst
		var cast := 1 if gi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF else 0
		_accum(classes, ck, inst, tris, cast)
		if is_sh_only:
			sub["shadows_only_nodes"] = int(sub["shadows_only_nodes"]) + 1
			sub["shadows_only_triangles"] = int(sub["shadows_only_triangles"]) + tris
		else:
			sub["visible_draw_nodes"] = int(sub["visible_draw_nodes"]) + 1
			sub["visible_draw_triangles"] = int(sub["visible_draw_triangles"]) + tris
		_tally_tree_or_bush(gi, base_ck, is_sh_only, inst, tris, sub)
		if gi is MultiMeshInstance3D and mesh != null:
			var sp := mesh.resource_name if not mesh.resource_name.is_empty() else String(gi.name)
			_accum(species, sp, inst, tris, cast)
		_collect_textures(gi, mesh, base_ck, textures)
	if map_box != null:
		var tc: Node = map_box.find_child("TerrainCollision", true, false)
		sub["collision_tiles"] = tc.get_child_count() if tc != null else 0
	if doc != null:
		var md := _s("resources/map_document.gd")
		sub["scatter_rows"] = int(md.call("row_count", doc.get("scatter")))
		sub["prop_rows"] = int(md.call("row_count", doc.get("props")))
	var by_t := func(a: Dictionary, b: Dictionary) -> bool: return a["triangles"] > b["triangles"]
	var cl := classes.values()
	cl.sort_custom(by_t)
	var sl := species.values()
	sl.sort_custom(by_t)
	var tl := textures.values()
	tl.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["mb"] > b["mb"])
	return {
		"camera_size_m": r3(cam.size) if cam != null else 0.0,
		"shader_classes": cl,
		"subsystems": sub,
		"top_multimesh_species": sl.slice(0, mini(20, sl.size())),
		"top_textures": tl.slice(0, mini(20, tl.size())),
	}


static func _tally_tree_or_bush(
	gi: GeometryInstance3D, base_ck: String, is_sh_only: bool, inst: int, tris: int, sub: Dictionary
) -> void:
	if not base_ck.contains("painter_tree"):
		return
	var nm := String(gi.name)
	if base_ck.contains("impostor"):
		sub["painter_tree_impostor_nodes"] = int(sub["painter_tree_impostor_nodes"]) + 1
		sub["painter_tree_impostor_instances"] = int(sub["painter_tree_impostor_instances"]) + inst
	elif is_sh_only:
		sub["painter_tree_shadows_only_nodes"] = int(sub["painter_tree_shadows_only_nodes"]) + 1
		sub["painter_tree_shadows_only_triangles"] = (
			int(sub["painter_tree_shadows_only_triangles"]) + tris
		)
	elif nm.begins_with("PainterBush"):
		sub["painter_bush_nodes"] = int(sub["painter_bush_nodes"]) + 1
		sub["painter_bush_instances"] = int(sub["painter_bush_instances"]) + inst
		sub["painter_bush_triangles"] = int(sub["painter_bush_triangles"]) + tris
	else:
		sub["painter_tree_live_nodes"] = int(sub["painter_tree_live_nodes"]) + 1
		sub["painter_tree_live_instances"] = int(sub["painter_tree_live_instances"]) + inst
		sub["painter_tree_live_triangles"] = int(sub["painter_tree_live_triangles"]) + tris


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
		var mb := r3(float(img.get_data().size() * lyr) / 1048576.0) if img != null else 0.0
		out[tex.get_rid()] = {
			"mb": mb,
			"layers": lyr,
			"param": String(u["name"]),
			"path": tex.resource_path.get_file(),
			"class_name": ck,
		}


## Writes JSON report atomically and returns true on success, false with printerr on failure.
static func write_json(path: String, report: Dictionary) -> bool:
	var p := ProjectSettings.globalize_path(path)
	if p.is_empty():
		printerr("PERF512| write_json refused empty path")
		return false
	var dir_err := DirAccess.make_dir_recursive_absolute(p.get_base_dir())
	if dir_err != OK and dir_err != ERR_ALREADY_EXISTS:
		printerr("PERF512| failed to create output dir %s (err=%d)" % [p.get_base_dir(), dir_err])
		return false
	var f := FileAccess.open(p, FileAccess.WRITE)
	if f == null:
		printerr(
			"PERF512| failed to open %s for writing (err=%d)" % [p, FileAccess.get_open_error()]
		)
		return false
	f.store_string(JSON.stringify(report, "\t", true) + "\n")
	f.close()
	return FileAccess.file_exists(p)
