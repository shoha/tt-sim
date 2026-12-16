extends RefCounted

## Render-job probe (`call` op) for the ground look's frame timings
## (docs/history/performance_log.md
## "Ground look and grass masses (ground ship, 2026-10-15)"; jobs/ground_timing_build.json and
## ground_timing_play.json). It runs on a checkout without the look bake as well as one with it,
## so the look's parts are reached by node name and dynamic calls (the script parses where
## GroundLookBake does not exist) and answer "no look bake" there. Pairs with perf.gd (start /
## stop sampling, info, mem, ground_std, skirt). `action`:
## - `save` (`name`): writes the open authoring map as `_timing_<build>_<name>`, `<build>` being
##   `head` where GroundLookBake exists and `base` where it does not, replacing an earlier one.
## - `play` / `dress` (`name`): perf.gd's timed `play` and `dress` of that build's level.
## - `cleanup`: deletes every `_timing_` level folder, and nothing else.
## - `sweep` (`name`, `configs`, `shared`, `settle` default 1.5, `s` default 4): inserts into the
##   driver, after this step, per config: `state` with `shared` merged under the config, a
##   `settle` wait, perf.gd `info` and a perf.gd `start` / `stop` window of `s` seconds, labeled
##   "<name> <config label>". A config with `"head": true` is skipped on the base build.
## - `state` (`scatter`, `look`, `tuft`, `code`, `base`, `std`, `skirt`): sets a configuration,
##   each field optional (absent keeps it). `std` / `skirt` (`on` / `off`) are perf.gd's
##   `ground_std` and `skirt`. `scatter`: `all`, `none`, or `nomass` (every MultiMesh
##   with custom data hidden: the massed grass assets, their unanchored rows included). `look`:
##   `on` (the bake's own binding), `off` (look_present 0, what a map with no looked biome
##   binds), `norim` (on, with the accent and path rims and the wet core widths at 0, so the rim
##   path is skipped), `plain` (on, every slot's accent shape PLAIN_SHAPE: no stretch or break),
##   `norim_plain` (both). `tuft`: `on` (the bake binds the grass) or `off` (zone_tuft_strength 0
##   on every bound grass material, what a Blender map's grass has). `code`: `new` (the res://
##   shaders), `old_ground` / `old_grass` / `old_both` (the ground's or the foliage's include
##   swapped, through Shader.code, for the one in the checkout at `base`, which has no look path
##   at all). Logs what it set and how many scatter materials draw looked code. An old code whose
##   include is missing at `base`, or the same as the res:// one, fails the job with an error and
##   swaps nothing (keeping the new code would make a parity check pass against itself).
## - `bake_info`: slots, bake size, bakes so far, the last sync's CPU ms, and timed rebinds of the
##   ground and the grass, warm and with the tuft reference cache cleared (the open's cost).
## - `rebake`: GroundLookBake.sync(true) now and its CPU ms (wrap it in `record` for its frames).
## - `bake_gpu` (`s`, `px`): renders every slot's viewport each frame for `s` seconds with
##   render-time measurement (an UPDATE_ONCE viewport reads 0), logs the GPU median per slot;
##   `px` renders at that square size instead (the 2048 px cap), then rebakes at the real size.
## - `bake_free`: frees the slot viewports (look off), for a memory delta between two `mem`s.
## - `regen_watch` (`name`): from now until the authoring scatter's regeneration is applied, and
##   until its growth ends: wall ms of each, frames and worst frame, the last worker and apply ms.
## - `compile` (`path`, default the bake shader): a salted copy of a canvas_item shader (so no
##   cache holds it) drawn once in a 64 px SubViewport; logs get_rid() ms and the ms from there to
##   the end of the frame that drew it (wrap it in `record` for the frame times).
## - `stamps_fresh`: drops GroundMassStamps' kept materials, so the next restamp makes new ones
##   and compiles their canvas pipelines (the cost of a restamp without kept materials).
## - `restamp`: GroundLookBake._restamp() now (each slot redrawn on the next frame).
## - `restamp_remade`: the same with every slot's stamp nodes freed first, so it makes them anew
##   (the cost of a restamp that reuses none; the next render then drops them every other time:
##   follow it with `rerender` for the bytes those stamps draw).
## - `bake_bytes` (`name`): an MD5 of each slot's baked image, read back from the GPU.
## - `restamp_none`: every slot's stamps removed and the bake redrawn (the bake with no masses).
## - `rerender`: every slot redrawn as it stands (no new stamps).
## - `stamp_info` (`name`): what a restamp would receive now (anchored MultiMeshes, anchors,
##   masses) and the masses each slot's stamps drew last.
## The ground's shaders swapped by `code` are both variants (plain and looked) of the map's and
## the skirt's, so one run compares them against the include at `base`.

const PREFIX := "_timing_"
const SELF := "res://tools/render_jobs/probes/ground_timing.gd"
const PERF := "res://tools/render_jobs/probes/perf.gd"
const BAKE_NODE := "GroundLookBake"
const BAKE_SHADER := "res://shaders/ground_light_field_bake.gdshader"
const UNIFORMS := "res://utils/terrain/ground_look_uniforms.gd"
const FOLIAGE_SHADERS := [
	"res://shaders/wind_foliage.gdshader",
	"res://shaders/wind_foliage_no_aa.gdshader",
	"res://shaders/wind_foliage_painted.gdshader",
	"res://shaders/wind_foliage_painted_no_aa.gdshader",
]
const FOLIAGE_INCLUDE := "shaders/wind_foliage_main.gdshaderinc"
const GROUND_SHADERS := [
	"res://shaders/authored_ground.gdshader",
	"res://shaders/authored_ground_skirt.gdshader",
	"res://shaders/authored_ground_looked.gdshader",
	"res://shaders/authored_ground_skirt_looked.gdshader",
]
const STAMPS := "res://utils/terrain/ground_mass_stamps.gd"
const GROUND_INCLUDE := "shaders/authored_ground.gdshaderinc"
const PLAIN_SHAPE := Vector4(1.0, 0.0, 0.0, 1.0)
const WATCH := "TimingWatch"

## res:// shader path -> its original code, kept from the first swap.
static var _original: Dictionary = {}
static var _code: String = "new"


## Wall-clock watch of a regeneration (`regen_watch`) or of a bake's GPU time (`bake_gpu`).
class Watch:
	extends Node
	var mode := ""
	var label := ""
	var scatter: Node = null
	var bake: Node = null
	var viewports: Array = []
	var resized := false
	var gpu: Array = []
	var start_us := 0
	var last_us := 0
	var until_us := 0
	var frames := PackedFloat64Array()
	var busy_seen := false
	var applied_ms := -1.0

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		start_us = Time.get_ticks_usec()
		last_us = start_us

	func _process(_delta: float) -> void:
		var now := Time.get_ticks_usec()
		frames.append((now - last_us) / 1000.0)
		last_us = now
		if mode == "bake_gpu":
			_bake_frame(now)
		else:
			_regen_frame(now)

	func _bake_frame(now: int) -> void:
		if frames.size() > 5:
			for s in viewports.size():
				var rid: RID = (viewports[s] as SubViewport).get_viewport_rid()
				# A packed array in an Array is a copy when read: append, then store it back.
				var samples: PackedFloat64Array = gpu[s]
				samples.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
				gpu[s] = samples
		if now < until_us:
			return
		var parts := PackedStringArray()
		for s in viewports.size():
			var vp := viewports[s] as SubViewport
			vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
			RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), false)
			parts.append("slot %d %s %s" % [s, str(vp.size), _stats(gpu[s], "gpu")])
		if resized:
			bake.call("sync", true)
		_log("bake_gpu %s | %s | %s" % [label, " | ".join(parts), _stats(frames, "frame")])
		queue_free()

	func _regen_frame(now: int) -> void:
		var regen: bool = scatter.call("is_regenerating")
		var growing: bool = scatter.call("is_growing")
		busy_seen = busy_seen or regen
		var waited := (now - start_us) / 1000.0
		if applied_ms < 0.0 and not regen and (busy_seen or waited > 300.0):
			applied_ms = waited
		if (applied_ms >= 0.0 and not growing and not regen) or waited > 30000.0:
			_log(
				(
					(
						"regen %s: applied +%.0f ms (busy seen %s), growth done +%.0f ms, %s,"
						+ " last worker %.1f ms, last apply %.1f ms"
					)
					% [
						label,
						applied_ms,
						str(busy_seen),
						waited,
						_stats(frames, "frames"),
						float(scatter.get("last_worker_usec")) / 1000.0,
						float(scatter.get("last_apply_usec")) / 1000.0,
					]
				)
			)
			queue_free()

	func _log(s: String) -> void:
		for node in get_tree().root.get_children():
			if node.has_method("log_line"):
				node.call("log_line", s)
				return
		print("RJ| " + s)

	static func _stats(values: PackedFloat64Array, stat_label: String) -> String:
		var s := values.duplicate()
		s.sort()
		var n := s.size()
		if n == 0:
			return "%s n 0" % stat_label
		return (
			"%s n %d median %.3f p10 %.3f p90 %.3f worst %.3f"
			% [stat_label, n, s[n / 2], s[n / 10], s[mini(n - 1, n * 9 / 10)], s[n - 1]]
		)


static func run(base: Node, step: Dictionary) -> String:
	match String(step.get("action", "")):
		"save":
			return _save(base, _folder(String(step.get("name", ""))))
		"play", "dress":
			var perf := load(PERF) as GDScript
			var folder := _folder(String(step.get("name", "")))
			return perf.call("run", base, {"action": step.action, "folder": folder})
		"cleanup":
			return _cleanup()
		"sweep":
			return _sweep(base, step)
		"state":
			return _state(base, step)
		"bake_info":
			return _bake_info(base)
		"rebake":
			var bake := _bake(base)
			if bake == null:
				return "no look bake"
			bake.call("sync", true)
			var sync_ms: float = bake.get("last_bake_usec") / 1000.0
			return "rebake: sync %.2f ms CPU, bakes %d" % [sync_ms, bake.get("bakes")]
		"bake_gpu":
			return _bake_gpu(base, step)
		"bake_free":
			var bake := _bake(base)
			if bake == null:
				return "no look bake"
			bake.call("_unbind")
			return "bake viewports freed, look off"
		"regen_watch":
			var c: Node = base.get("_authoring_controller")
			var scatter: Node = c.get("scatter") if c != null else null
			if scatter == null:
				return "no authoring scatter"
			var watch := Watch.new()
			watch.mode = "regen"
			watch.label = String(step.get("name", ""))
			watch.scatter = scatter
			_add_watch(base, watch)
			return "watching regeneration %s" % watch.label
		"compile":
			return _compile(base, String(step.get("path", BAKE_SHADER)))
		"stamps_fresh":
			var kept: Variant = (load(STAMPS) as GDScript).get("_materials")
			if not kept is Dictionary:
				return "stamps_fresh: no kept materials in this build"
			var n := (kept as Dictionary).size()
			(kept as Dictionary).clear()
			return "stamps_fresh: %d kept materials dropped" % n
		"restamp", "restamp_remade":
			var bake := _bake(base)
			if bake == null:
				return "no look bake"
			if step.action == "restamp_remade":
				for vp: SubViewport in bake.get("_viewports"):
					for stamp_name in ["MassShade", "MassLift"]:
						var old := vp.get_node_or_null(stamp_name)
						if old != null:
							vp.remove_child(old)
							old.free()
			bake.call("_restamp")
			return "%s, bakes %d" % [step.action, bake.get("bakes")]
		"bake_bytes":
			return _bake_bytes(base, String(step.get("name", "")))
		"stamp_info":
			return _stamp_info(base, String(step.get("name", "")))
		"restamp_none", "rerender":
			var bake := _bake(base)
			if bake == null:
				return "no look bake"
			var viewports: Array = bake.get("_viewports")
			for s in viewports.size():
				if step.action == "restamp_none":
					var mass: Dictionary = (bake.get("_looks")[s] as Dictionary).mass
					var stamps := load(STAMPS) as GDScript
					stamps.call("draw", viewports[s], {}, bake.get("_rect"), bake.get("_px"), mass, Vector2(0, -1))
				(viewports[s] as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE
			return "%s on %d slots" % [step.action, viewports.size()]
	return "unknown action %s" % step.get("action", "")


static func _bake_bytes(base: Node, label: String) -> String:
	var bake := _bake(base)
	if bake == null:
		return "no look bake"
	var parts := PackedStringArray()
	for vp: SubViewport in bake.get("_viewports"):
		var image := vp.get_texture().get_image()
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_MD5)
		ctx.update(image.get_data())
		parts.append("%s %s md5 %s" % [vp.name, str(image.get_size()), ctx.finish().hex_encode()])
	return "bake_bytes %s: %s" % [label, " | ".join(parts)]


## What a restamp would receive now: the MultiMeshes under the bake's stamp root (those with
## custom data, their anchored instances), the anchors collect() groups and those of MIN_TUFTS or
## more, each slot's masses drawn by the last stamp, and the scatter's anchor table size.
static func _stamp_info(base: Node, label: String) -> String:
	var bake := _bake(base)
	if bake == null:
		return "no look bake"
	var root: Node = bake.call("_stamp_root")
	var counts := [0, 0, 0]
	for node in root.find_children("*", "MultiMeshInstance3D", true, false):
		var mm := (node as MultiMeshInstance3D).multimesh
		counts[0] += 1
		if mm == null or mm.mesh == null or not mm.use_custom_data:
			continue
		counts[1] += 1
		for i in mm.instance_count:
			counts[2] += 1 if mm.get_instance_custom_data(i).a >= 0.5 else 0
	var stamps := load(STAMPS) as GDScript
	var min_tufts: int = stamps.get_script_constant_map().get("MIN_TUFTS", 6)
	var sums: Dictionary = stamps.call("collect", root)
	var masses := 0
	for key: Variant in sums:
		masses += 1 if (sums[key] as PackedFloat64Array)[0] >= min_tufts else 0
	var drawn := PackedStringArray()
	for vp: SubViewport in bake.get("_viewports"):
		var shade := vp.get_node_or_null("MassShade")
		drawn.append(str(shade.get_meta("masses", -1)) if shade != null else "none")
	var scatter: Node = bake.call("_find_scatter")
	var table: Variant = scatter.get("mass_anchors") if scatter != null else null
	return (
		"stamp_info %s: mmi %d, with custom data %d, anchored instances %d, anchors %d, masses %d,"
		% [label, counts[0], counts[1], counts[2], sums.size(), masses]
		+ (
			" drawn %s, scatter anchor table %s, rect %s px %s"
			% [
				",".join(drawn),
				str((table as Dictionary).size()) if table is Dictionary else "none",
				str(bake.get("_rect")),
				str(bake.get("_px")),
			]
		)
	)


## `head` where the look bake exists, `base` where it does not.
static func _build() -> String:
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		if String(entry.get("class", "")) == BAKE_NODE:
			return "head"
	return "base"


static func _folder(name: String) -> String:
	return "%s%s_%s" % [PREFIX, _build(), name]


static func _terrain(base: Node) -> AuthoredTerrain:
	var gm: GameMap = base.get("_game_map")
	if gm == null:
		return null
	for node in gm.map_container.find_children("*", "Node3D", true, false):
		if node is AuthoredTerrain:
			return node
	return null


static func _bake(base: Node) -> Node:
	var terrain := _terrain(base)
	return terrain.get_node_or_null(BAKE_NODE) if terrain != null else null


static func _scatter_nodes(base: Node) -> Array[MultiMeshInstance3D]:
	var gm: GameMap = base.get("_game_map")
	var out: Array[MultiMeshInstance3D] = []
	if gm == null:
		return out
	for node in gm.map_container.find_children("*", "MultiMeshInstance3D", true, false):
		if not String(node.name).contains("PipelineWarm"):
			out.append(node as MultiMeshInstance3D)
	return out


static func _add_watch(base: Node, watch: Watch) -> void:
	var old := base.get_tree().root.get_node_or_null(WATCH)
	if old != null:
		old.name = WATCH + "_old"
		old.queue_free()
	watch.name = WATCH
	base.get_tree().root.add_child(watch)


## Inserts the sweep's steps into the driver's list after the current step (as expand_ab does).
static func _sweep(base: Node, step: Dictionary) -> String:
	var driver := _driver(base)
	if driver == null:
		return "sweep: no driver"
	var steps: Array = driver.get("steps")
	var at: int = driver.get("_i")
	var shared: Dictionary = step.get("shared", {})
	var name := String(step.get("name", ""))
	var added: Array = []
	var skipped := PackedStringArray()
	for config: Dictionary in step.get("configs", []):
		var label := "%s %s" % [name, config.get("label", "")]
		if bool(config.get("head", false)) and _build() != "head":
			skipped.append(String(config.get("label", "")))
			continue
		var state := shared.duplicate()
		state.merge(config, true)
		state.merge({"op": "call", "script": SELF, "action": "state"}, true)
		added.append(state)
		added.append({"op": "wait", "s": float(step.get("settle", 1.5))})
		added.append({"op": "call", "script": PERF, "action": "info", "name": label})
		added.append({"op": "call", "script": PERF, "action": "start", "name": label})
		added.append({"op": "wait", "s": float(step.get("s", 4.0))})
		added.append({"op": "call", "script": PERF, "action": "stop"})
	for k in added.size():
		steps.insert(at + 1 + k, added[k])
	return "sweep %s: %d steps, skipped %s" % [name, added.size(), str(skipped)]


static func _state(base: Node, step: Dictionary) -> String:
	var parts := PackedStringArray()
	if step.has("code"):
		var coded := _set_code(base, String(step.code), String(step.get("base", "")))
		if coded.begins_with("FAILED"):
			return coded
		parts.append(coded)
	if step.has("scatter"):
		parts.append(_set_scatter(base, String(step.scatter)))
	var perf := load(PERF) as GDScript
	if step.has("std"):
		parts.append(perf.call("run", base, {"action": "ground_std", "on": step.std == "on"}))
	if step.has("skirt"):
		parts.append(perf.call("run", base, {"action": "skirt", "visible": step.skirt == "on"}))
	var bake := _bake(base)
	if bake != null and step.has("look"):
		parts.append(_set_look(base, bake, String(step.look)))
	if bake != null and step.has("tuft"):
		if String(step.tuft) == "on":
			bake.call("_bind_grass")
		else:
			for mat: ShaderMaterial in bake.get("_grass_bound"):
				mat.set_shader_parameter("zone_tuft_strength", 0.0)
		parts.append("tuft %s on %d materials" % [step.tuft, bake.get("_grass_bound").size()])
	parts.append(_looked_code(base))
	return "state | " + " | ".join(parts)


static func _set_scatter(base: Node, mode: String) -> String:
	var shown := 0
	var hidden := 0
	for mmi in _scatter_nodes(base):
		var mass := mmi.multimesh != null and mmi.multimesh.use_custom_data
		mmi.visible = mode == "all" or (mode == "nomass" and not mass)
		shown += 1 if mmi.visible else 0
		hidden += 0 if mmi.visible else 1
	return "scatter %s: shown %d hidden %d" % [mode, shown, hidden]


static func _set_look(base: Node, bake: Node, mode: String) -> String:
	var terrain := _terrain(base)
	var mats := [terrain.get_material(), terrain.get_skirt_material()]
	if mode == "off":
		for mat: ShaderMaterial in mats:
			if mat != null:
				mat.set_shader_parameter("look_present", 0)
		return "look off"
	bake.call("_bind_ground")
	for mat: ShaderMaterial in mats:
		if mat == null:
			continue
		if mode.contains("norim"):
			var rim := PackedVector4Array(mat.get_shader_parameter("look_rim"))
			var more := PackedVector4Array(mat.get_shader_parameter("look_rim_more"))
			for i in rim.size():
				rim[i] = Vector4(0.0, 0.0, rim[i].z, rim[i].w)
			for i in more.size():
				more[i] = Vector4(more[i].x, more[i].y, 0.0, more[i].w)
			mat.set_shader_parameter("look_rim", rim)
			mat.set_shader_parameter("look_rim_more", more)
		if mode.contains("plain"):
			var shape := PackedVector4Array(mat.get_shader_parameter("look_shape"))
			for i in shape.size():
				shape[i] = PLAIN_SHAPE
			mat.set_shader_parameter("look_shape", shape)
	var present: Variant = mats[0].get_shader_parameter("look_present")
	return "look %s (look_present %s)" % [mode, str(present)]


## The foliage's and the ground's include, each either the res:// one or the older one read from
## `base_dir`, through Shader.code on the shared Shader resources.
## An `old_*` code whose include cannot be read at `base_dir`, or reads the same as the res://
## one, stops the job with an error (_fail) before anything is swapped: keeping the new code there
## would make a parity check compare the new code with itself and pass.
static func _set_code(base: Node, code: String, base_dir: String) -> String:
	var old_grass := code == "old_grass" or code == "old_both"
	var old_ground := code == "old_ground" or code == "old_both"
	if not code in ["new", "old_grass", "old_ground", "old_both"]:
		return _fail(base, "code '%s' is none of new, old_grass, old_ground, old_both" % code)
	for wanted: Array in [[old_grass, FOLIAGE_INCLUDE], [old_ground, GROUND_INCLUDE]]:
		var problem := _old_include_problem(base_dir, String(wanted[1])) if wanted[0] else ""
		if problem != "":
			return _fail(base, "code %s: %s" % [code, problem])
	var grass := _swap(FOLIAGE_SHADERS, FOLIAGE_INCLUDE, old_grass, base_dir)
	var ground := _swap(GROUND_SHADERS, GROUND_INCLUDE, old_ground, base_dir)
	_code = code
	return "code %s: foliage %s, ground %s" % [code, grass, ground]


## Why the pre-change include `include_rel` under `base_dir` cannot stand for the old code, or "".
static func _old_include_problem(base_dir: String, include_rel: String) -> String:
	if base_dir == "" or not base_dir.is_absolute_path():
		return "`base` must be the absolute path of a pre-change checkout, got '%s'" % base_dir
	if not DirAccess.dir_exists_absolute(base_dir):
		return "the base checkout %s is missing" % base_dir
	var path := base_dir.path_join(include_rel)
	if not FileAccess.file_exists(path):
		return "no %s in the base checkout %s" % [include_rel, base_dir]
	var old := FileAccess.get_file_as_string(path)
	if old == "":
		return "%s is empty or unreadable" % path
	if old == FileAccess.get_file_as_string("res://" + include_rel):
		return "%s is the same as res://%s: old and new would be one code" % [path, include_rel]
	return ""


## Logs `message` as an error and ends the job after this step (the driver's own stop, as a call
## that fails to load); returns the line the driver logs for the step.
static func _fail(base: Node, message: String) -> String:
	push_error("ground_timing: %s; stopping the job" % message)
	var driver := _driver(base)
	if driver != null:
		driver.set("_i", (driver.get("steps") as Array).size())
	return "FAILED: %s; stopping the job" % message


## The render-job driver among the root's children, or null.
static func _driver(base: Node) -> Node:
	for node in base.get_tree().root.get_children():
		if node.has_method("log_line") and node.get("steps") is Array:
			return node
	return null


static func _swap(paths: Array, include_rel: String, old: bool, base_dir: String) -> String:
	var line := '#include "res://%s"' % include_rel
	var include := ""
	if old:
		include = FileAccess.get_file_as_string(base_dir.path_join(include_rel))
	var changed := 0
	for path: String in paths:
		var shader := load(path) as Shader
		if not _original.has(path):
			_original[path] = shader.code
		var original := String(_original[path])
		var want := original.replace(line, include) if old else original
		if shader.code != want:
			shader.code = want
			changed += 1
	return "%s (%d recompiled)" % ["old" if old else "new", changed]


## How many scatter surface materials draw one of the swappable foliage Shader resources and
## how many of those include the res:// foliage include (the new code), and the same for the
## terrain's material: a swap reaches only materials that share those resources.
static func _looked_code(base: Node) -> String:
	var shared := {}
	for path: String in FOLIAGE_SHADERS:
		shared[load(path)] = true
	var new_line := '#include "res://%s"' % FOLIAGE_INCLUDE
	var on_shared := 0
	var new_code := 0
	var total := 0
	var seen := {}
	for mmi in _scatter_nodes(base):
		var mesh: Mesh = mmi.multimesh.mesh if mmi.multimesh != null else null
		if mesh == null:
			continue
		for s in mesh.get_surface_count():
			var mat: Material = mmi.material_override
			if mat == null:
				mat = mesh.surface_get_material(s)
			if mat is ShaderMaterial and not seen.has(mat):
				seen[mat] = true
				total += 1
				var shader := (mat as ShaderMaterial).shader
				if shared.has(shader):
					on_shared += 1
					new_code += 1 if shader.code.contains(new_line) else 0
	var terrain := _terrain(base)
	var ground := "no terrain"
	if terrain != null and terrain.get_material() != null:
		var shader := terrain.get_material().shader
		ground = (
			"%s, shared %s, new %s"
			% [
				shader.resource_path.get_file(),
				str(GROUND_SHADERS.map(func(p: String) -> Shader: return load(p)).has(shader)),
				str(shader.code.contains('#include "res://%s"' % GROUND_INCLUDE))
			]
		)
	return (
		"foliage materials %d of %d on the shared shaders, %d with the new include; ground %s"
		% [on_shared, total, new_code, ground]
	)


static func _bake_info(base: Node) -> String:
	var bake := _bake(base)
	if bake == null:
		return "no look bake"
	var viewports: Array = bake.get("_viewports")
	var px: Vector2i = bake.get("_px")
	var t0 := Time.get_ticks_usec()
	bake.call("_bind_ground")
	var t1 := Time.get_ticks_usec()
	bake.call("_bind_grass")
	var t2 := Time.get_ticks_usec()
	var cache: Variant = (load(UNIFORMS) as GDScript).get("_tuft_refs")
	var cleared := cache is Dictionary
	if cleared:
		(cache as Dictionary).clear()
	var t3 := Time.get_ticks_usec()
	bake.call("_bind_grass")
	var t4 := Time.get_ticks_usec()
	return (
		(
			"bake_info: slots %d, %s px each (%.1f MB RGBA8 per slot), bakes %d,"
			+ " last sync %.2f ms CPU | bind ground %.2f ms, bind grass warm %.2f ms,"
			+ " cold %.2f ms (cache cleared %s, %d materials)"
		)
		% [
			viewports.size(),
			str(px),
			px.x * px.y * 4.0 / 1048576.0,
			bake.get("bakes"),
			bake.get("last_bake_usec") / 1000.0,
			(t1 - t0) / 1000.0,
			(t2 - t1) / 1000.0,
			(t4 - t3) / 1000.0,
			str(cleared),
			bake.get("_grass_bound").size(),
		]
	)


static func _bake_gpu(base: Node, step: Dictionary) -> String:
	var bake := _bake(base)
	if bake == null:
		return "no look bake"
	var watch := Watch.new()
	watch.mode = "bake_gpu"
	watch.bake = bake
	watch.viewports = bake.get("_viewports")
	var px := int(step.get("px", 0))
	watch.resized = px > 0
	watch.label = "%s px" % (str(px) if px > 0 else "real")
	for vp: SubViewport in watch.viewports:
		if px > 0:
			vp.size = Vector2i(px, px)
			(vp.get_node("Rect") as ColorRect).size = Vector2(px, px)
		RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		watch.gpu.append(PackedFloat64Array())
	watch.until_us = Time.get_ticks_usec() + int(float(step.get("s", 2.0)) * 1e6)
	_add_watch(base, watch)
	return "bake_gpu %s on %d slots" % [watch.label, watch.viewports.size()]


static func _compile(base: Node, path: String) -> String:
	if not ResourceLoader.exists(path):
		return "compile: no %s" % path
	var source := (load(path) as Shader).code
	var salt := 1.0 + float(Time.get_ticks_usec() % 997 + 1) * 1e-3
	var target := "vec4(1.0)))"
	if not source.contains(target):
		return "compile: no salt point in %s" % path
	var t0 := Time.get_ticks_usec()
	var shader := Shader.new()
	shader.code = source.replace(target, "vec4(%.4f)))" % salt)
	shader.get_rid()
	var t1 := Time.get_ticks_usec()
	var vp := SubViewport.new()
	vp.size = Vector2i(64, 64)
	vp.disable_3d = true
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var rect := ColorRect.new()
	rect.size = Vector2(64, 64)
	var mat := ShaderMaterial.new()
	mat.shader = shader
	rect.material = mat
	vp.add_child(rect)
	base.get_tree().root.add_child(vp)
	var log_drawn := func() -> void:
		var ms := (Time.get_ticks_usec() - t1) / 1000.0
		print("RJ| compile %s salt %.4f: drawn %.1f ms after get_rid" % [path, salt, ms])
		vp.queue_free()
	RenderingServer.frame_post_draw.connect(log_drawn, CONNECT_ONE_SHOT)
	return "compile %s salt %.4f: get_rid %.2f ms" % [path, salt, (t1 - t0) / 1000.0]


static func _save(base: Node, folder: String) -> String:
	var ctrl: AuthoringController = base.get("_authoring_controller")
	if ctrl == null or not folder.begins_with(PREFIX):
		return "no authoring controller"
	var path := LevelManager.folder_path(folder)
	_remove_tree(path)
	DirAccess.make_dir_recursive_absolute(path)
	var saved := ctrl.level.duplicate(true) as LevelData
	saved.level_name = folder
	saved.level_folder = folder
	ctrl.call("_sync_document")
	var ok := AuthoringController.write_level(saved, ctrl.document, null)
	return "saved %s: %s" % [folder, str(ok)]


static func _cleanup() -> String:
	var dir := DirAccess.open(LevelManager.levels_dir)
	if dir == null:
		return "no levels folder"
	var removed := PackedStringArray()
	for folder in dir.get_directories():
		if folder.begins_with(PREFIX):
			if not LevelManager.delete_level_folder(LevelManager.folder_path(folder)):
				_remove_tree(LevelManager.folder_path(folder))
			removed.append(folder)
	return "removed %s" % str(removed)


static func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file in dir.get_files():
		dir.remove(file)
	for sub in dir.get_directories():
		_remove_tree(path.path_join(sub))
	DirAccess.remove_absolute(path)
