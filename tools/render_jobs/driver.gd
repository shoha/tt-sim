extends Node

## Render-job driver, added to the tree by run.gd. Runs a job (Array of step Dictionaries)
## over real frames and sets root meta "render_job_done" to a summary when finished. Logs
## every step to out_dir/log.txt (appended). The ops are documented in REFERENCE.md.

const Steady := preload("res://tools/render_jobs/steady.gd")
## A `call` step whose probe names a blocker waits at most this long (seconds) for it to clear.
const CALL_HOLD_S := 60.0
## A `call` step's first load of its script at least this long (ms) is noted on its line
## (_run_call).
const FIRST_LOAD_NOTE_MS := 5.0
## The authoring autosave slot a render job owns, and the folder SafeDelete must find it in.
## A job never reads or writes user://levels/_autosave/ (README "Levels, hangs and the process
## check"): an autosave left there by the author would raise "Recover an unsaved map?" on the
## job's first `new_map` or `dress`, and the job would never open a map.
const AUTOSAVE_SLOT := "user://render_jobs/_autosave_slot/"
const AUTOSAVE_SLOT_BASE := "user://render_jobs"

var steps: Array = []
var out_dir: String = ""
var root_node: Node = null
var frames: PackedFloat64Array = []
## Build / look split (README "Build once, look many"). `saved` is the job's saved-level
## declaration ({folder, load}), set by a `saved` step or the job's top-level "saved" key; the
## flags come from run.gd's arguments.
## `full` (`--full`) keeps captures at the window's size; without it they are halved.
var saved: Dictionary = {}
var saved_mode: bool = false
var only: PackedStringArray = []
var full: bool = false
var _i: int = -1
var _state: Dictionary = {}
## The last screen stroke's plane height (`"plane": "last"`, _aim).
var _last_plane_y := NAN
var _log: PackedStringArray = []
var _last_usec: int = 0
var _recording: bool = false
var _rec_name: String = ""
var _rec_extra: Array = []
var _captures: Array[Dictionary] = []
var _saved_loaded: bool = false
## `wind`: while frozen every capture freezes the wind first (materials made since, a placed
## prop's or a regrown cell's, included); the saved speeds put them back on a thaw.
var _wind_frozen: bool = false
var _wind_saved: Dictionary = {}
## What `thumbnail_prepare` froze (ThumbnailShot.prepare's result), for `thumbnail`.
var _thumbnail_held: Dictionary = {"fade": false, "parts": {}, "winds": {}}
## The current `call` step's first load of its script (ms), 0 when it was loaded already.
var _first_load_ms := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -100
	_last_usec = Time.get_ticks_usec()
	get_tree().root.set_meta("render_job_done", "")
	if saved_mode or full or not only.is_empty():
		log_line("flags: saved %s, only %s, full %s" % [saved_mode, ",".join(only), full])
	var slot_error := open_autosave_slot()
	if slot_error != "":
		log_line("autosave slot: %s" % slot_error)
	_next()


## The job's end, also a failed one and a quit at the timeout (run.gd's _finalize calls
## close_autosave_slot again for a run that ends without this node leaving the tree).
func _exit_tree() -> void:
	close_autosave_slot()


## Points the authoring autosave (AuthoringAutosave.directory) at AUTOSAVE_SLOT, emptied first
## (a killed run may have left one), for the rest of the process: the author's own slot under
## user://levels/_autosave/ is then neither read (no recovery prompt) nor written. Returns ""
## or what went wrong.
static func open_autosave_slot() -> String:
	AuthoringAutosave.directory = AUTOSAVE_SLOT
	var error := close_autosave_slot()
	if DirAccess.make_dir_recursive_absolute(AUTOSAVE_SLOT) != OK:
		return "cannot make %s" % AUTOSAVE_SLOT
	if not SafeDelete.mark(AUTOSAVE_SLOT, "render job autosave slot", AUTOSAVE_SLOT_BASE):
		return "cannot mark %s" % AUTOSAVE_SLOT
	return error


## Discards exactly the job's slot: its two autosave files, then the folder through SafeDelete
## (inside AUTOSAVE_SLOT_BASE, marked, no links). Does nothing unless the autosave still points
## at the slot, and leaves it pointing there, so a write after this never lands in the author's
## slot. Returns "" or SafeDelete's refusal.
static func close_autosave_slot() -> String:
	if AuthoringAutosave.directory != AUTOSAVE_SLOT:
		return ""
	AuthoringAutosave.discard()
	if not DirAccess.dir_exists_absolute(AUTOSAVE_SLOT):
		return ""
	var gone := SafeDelete.tree(AUTOSAVE_SLOT, AUTOSAVE_SLOT_BASE)
	return "" if gone["ok"] else String(gone["error"])


func log_line(s: String) -> void:
	_log.append(s)
	print("RJ| " + s)
	var path := out_dir.path_join("log.txt")
	var f := FileAccess.open(path, FileAccess.READ_WRITE)
	if f == null:
		f = FileAccess.open(path, FileAccess.WRITE)
	f.seek_end()
	f.store_line(s)
	f.close()


func gm() -> GameMap:
	return root_node.get("_game_map") as GameMap


func ctrl() -> AuthoringController:
	return root_node.get("_authoring_controller") as AuthoringController


func _next() -> void:
	_i += 1
	_state = {"t": 0.0, "phase": 0}
	while _i < steps.size():
		var reason := _skip_reason(steps[_i])
		if reason == "":
			break
		log_line("skip %s (%s)" % [String(steps[_i].op), reason])
		if reason == "build":
			_insert_saved_load()
		_i += 1
	if _i >= steps.size():
		get_tree().root.set_meta(
			"render_job_done", "\n".join(_log) if not _log.is_empty() else "ok"
		)
		queue_free()
		return
	var step: Dictionary = steps[_i]
	log_line("step %d %s" % [_i, JSON.stringify(step)])


func _process(delta: float) -> void:
	var now := Time.get_ticks_usec()
	var frame_ms := (now - _last_usec) / 1000.0
	_last_usec = now
	if _recording:
		frames.append(frame_ms)
		var mon := [
			Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_CANVAS),
			Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_MESH),
			Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_SURFACE),
			Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_DRAW),
			Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_SPECIALIZATION),
		]
		_rec_extra.append(
			(
				"%.1f ms | pipe canvas %d mesh %d surface %d draw %d spec %d | proc %.1f"
				% [
					frame_ms,
					mon[0],
					mon[1],
					mon[2],
					mon[3],
					mon[4],
					Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
				]
			)
		)
	if _i < 0 or _i >= steps.size():
		return
	var step: Dictionary = steps[_i]
	# Real time while a probe holds the clock (fire_ab.gd hold: Engine.time_scale 0).
	_state.t += delta if Engine.time_scale > 0.0 else frame_ms / 1000.0
	var done := true
	match String(step.op):
		"title":
			root_node.call("change_state", 0)
		"wait_title":
			done = int(root_node.call("get_current_state")) == 0
		"new_map":
			root_node.call(
				"_begin_authoring",
				{
					"level": null,
					"new_map":
					{
						"size_ft": int(step.get("size", 200)),
						"biome_id": String(step.get("biome", "")),
						"landform": String(step.get("landform", StartingLandform.FLAT)),
						"seed": int(step.get("seed", 1234))
					},
					"return_to": &"title"
				}
			)
		"play":
			var level := LevelManager.load_level_folder(String(step.folder), false)
			root_node.call("_on_play_level_requested", level)
		"dress":
			# Opens an existing level in authoring (a GLB-only level opens as a dressing
			# layer). Nothing is written unless something saves.
			var dressed := LevelManager.load_level_folder(String(step.folder), false)
			root_node.call("_begin_authoring", {"level": dressed, "return_to": &"title"})
		"index":
			_write_index(step)
		"saved":
			# Declares the saved level `--saved` loads in place of the build steps that follow
			# (`folder`, `load` "dress" or "play"); a top-level "saved" key does the same for a
			# whole job. Inside an expanded template it names one level per expansion.
			saved = step
			_saved_loaded = false
		"expand_biomes":
			# Inserts step.template once per palette biome (or per id in step.biomes),
			# "{biome}" and "{name}" filled in, so the job follows whatever palette is
			# installed.
			var added: Array = []
			var chosen: Array = step.get("biomes", [])
			for biome: Dictionary in PaletteLibrary.biomes():
				if not chosen.is_empty() and not chosen.has(biome.get("id", "")):
					continue
				var text := JSON.stringify(step.template)
				var paths: Array = biome.get("path_surfaces", [])
				text = text.replace("{biome}", String(biome.get("id", "")))
				text = text.replace("{name}", String(biome.get("name", "")))
				# The biome's first path surface (P4b-3: a path meeting a bridge per biome).
				text = text.replace("{path}", String(paths[0]) if not paths.is_empty() else "dirt")
				added.append_array(JSON.parse_string(text))
			for k in added.size():
				steps.insert(_i + 1 + k, added[k])
			log_line("expanded into %d steps" % added.size())
		"expand":
			# Inserts step.template once per entry of step.values, in order, "{value}" filled
			# in (level folders, say, where expand_biomes takes palette biomes).
			var added: Array = []
			for value in step.get("values", []):
				var text := JSON.stringify(step.template).replace("{value}", str(value))
				added.append_array(JSON.parse_string(text))
			for k in added.size():
				steps.insert(_i + 1 + k, added[k])
			log_line("expanded into %d steps" % added.size())
		"expand_ab":
			# An in-run shader A/B: per entry of step.configs, swap the ground shader to that
			# version (probes/ground_perf.gd; "std" draws the chunks with perf.gd's
			# StandardMaterial3D instead) and sample step.s seconds (probes/perf.gd).
			var added: Array = []
			var perf := "res://tools/render_jobs/probes/perf.gd"
			var configs: Array = step.get("configs", [])
			for k in configs.size():
				var version := String(configs[k])
				var label := "%s %s #%d" % [step.get("label", ""), version, k]
				var std := version == "std"
				added.append({"op": "call", "script": perf, "action": "ground_std", "on": std})
				if not std:
					added.append(
						{
							"op": "call",
							"script": "res://tools/render_jobs/probes/ground_perf.gd",
							"action": "shader",
							"version": version
						}
					)
				added.append({"op": "wait", "s": 0.5})
				added.append({"op": "call", "script": perf, "action": "start", "name": label})
				added.append({"op": "wait", "s": float(step.get("s", 3.0))})
				added.append({"op": "call", "script": perf, "action": "stop"})
			for k in added.size():
				steps.insert(_i + 1 + k, added[k])
			log_line("expanded into %d steps" % added.size())
		"wait_ready":
			done = _wait_ready(step)
		"wait":
			done = _state.t >= float(step.get("s", 1.0))
		"settle":
			done = _settle(step)
		"foliage_library":
			_foliage_library()
		"library_dev":
			_library_dev(step)
		"place_seed":
			var c := ctrl()
			if c != null and c.editor != null:
				c.editor.seed_placement(int(step.get("seed", 1234)))
				log_line("placement seeded %d" % int(step.get("seed", 1234)))
			else:
				log_line("place_seed: no authoring editor open; not seeded")
		"wind":
			_wind_frozen = bool(step.get("freeze", true))
			if _wind_frozen:
				var n := Steady.freeze_wind(get_tree().root, _wind_saved)
				log_line("wind frozen (%d materials)" % n)
			else:
				log_line("wind thawed (%d materials)" % Steady.thaw_wind(_wind_saved))
		"no_autosave":
			var c := ctrl()
			if c:
				var timer: Timer = c.saving.timer
				timer.stop()
				timer.paused = true
				for conn in timer.timeout.get_connections():
					timer.timeout.disconnect(conn.callable)
		"hide_ui":
			var c := ctrl()
			if c and c.panel:
				c.panel.visible = not bool(step.get("hide", true))
		"home":
			gm().get_camera_controller().call("_reset_camera_to_home")
		"zoom":
			var cc := gm().get_camera_controller()
			if step.has("size"):
				cc.set("_target_zoom", float(step.size))
			else:
				for _n in 60:
					cc.zoom_out_step()
		"view":
			# Yaw, pitch and zoom of the active view through the controller's public API, at once
			# (the camera_rig probe's way), then the state the bridge reports. Only the orbit view
			# exists; `mode` (default "orbit") must name the active one.
			var cc := gm().get_camera_controller()
			var mode := String(cc.view_mode().mode_name())
			if String(step.get("mode", "orbit")) != mode:
				log_line("view: mode %s asked, %s active; nothing changed" % [step.get("mode"), mode])
			else:
				if step.has("yaw"):
					cc.set_yaw_now(float(step.yaw))
				if step.has("pitch"):
					cc.set_pitch_now(float(step.pitch))
				if step.has("zoom"):
					(cc.view_mode() as OrbitView).target_zoom = float(step.zoom)
				log_line(
					(
						"view %s yaw %.1f pitch %.1f fov %.1f"
						% [mode, cc.current_yaw(), cc.current_pitch(), cc.view_mode().fov_deg()]
					)
				)
		"look_at":
			done = _framed(_look_at.bind(step))
		"stroke":
			done = _stroke(step)
		"release":
			# Ends a stroke left pressed by `release: false`, keeping the brush active.
			var brush := ctrl().brush
			brush.pressed = false
			brush.finish_gesture()
		"cancel":
			# Right-click during a held stroke (release: false): drops it (P4-4).
			ctrl().brush.cancel_gesture()
		"hover":
			# The Sculpt tool with `tile` over map point `at`, not pressed, `ctrl` held: the
			# cursor and its readout as an author sees them before pressing.
			var c := ctrl()
			var tiles := {
				"raise": HeightBrush.RAISE,
				"smooth": HeightBrush.SMOOTH,
				"flatten": HeightBrush.FLATTEN,
				"tier": HeightBrush.TIER,
				"lower": HeightBrush.LOWER,
				"tier_cut": HeightBrush.TIER_CUT,
				"terrace": TerraSculpt.TERRACE,
				"soften": TerraSculpt.SOFTEN,
			}
			c.call("_on_sculpt_selected", int(tiles.get(String(step.get("tile", "tier")), 0)))
			if step.has("radius"):
				c.brush.set_radius(float(step.radius))
			c.brush.ctrl = bool(step.get("ctrl", false))
			var at: Array = step.at
			_set_pointer(c.brush, Vector3(float(at[0]), 0.0, float(at[1])))
		"place":
			var c := ctrl()
			var rule := c.editor.species_rule(String(step.biome), String(step.species))
			if rule.is_empty():
				log_line("no species %s in %s; not placed" % [step.species, step.biome])
			else:
				var at: Array = step.at
				# Bedded on the terrain as the Place brush beds a press (P3-7: at Y = 0 a
				# prop placed in a sunken hollow hung its trunk in the air).
				var p: Vector3 = c.brush.bedded(Vector3(float(at[0]), 0.0, float(at[1])))
				c.editor.place_prop(rule, p, Vector3.UP)
				c.editor.commit_prop_edit()
		"bridge_kind":
			# The Bridge tool through its tile (P4b-2): `kind` is any Crossing.KIND_NAMES entry
			# ("plank", "stones", "arch", "ford"; P4d-3), an unknown one plank.
			var found := Crossing.KIND_NAMES.find(String(step.get("kind", "plank")))
			if found < 0:
				log_line("unknown bridge kind %s; plank" % step.get("kind", ""))
			ctrl().call("_on_bridge_kind_selected", maxi(found, 0))
		"gesture":
			done = _gesture(step)
		"input":
			done = _input_events(step)
		"capture":
			done = _capture(step)
		"thumbnail_prepare":
			var at: Array = step.get("at", [0.0, 0.0])
			_thumbnail_held = ThumbnailShot.prepare(
				gm(),
				float(step.get("zoom", LibraryThumbnailer.CAMERA_ZOOM)),
				Vector2(float(at[0]), float(at[1]))
			)
			log_line("thumbnail scene prepared (%d materials)" % _thumbnail_held["winds"].size())
		"thumbnail":
			done = _thumbnail(step)
		"vsync_off":
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
			RenderingServer.viewport_set_measure_render_time(
				gm().world_viewport.get_viewport_rid(), true
			)
		"gpu":
			done = _gpu(step)
		"record":
			_recording = bool(step.get("on", true))
			if _recording:
				frames = PackedFloat64Array()
				_rec_extra = []
				_rec_name = String(step.get("name", "rec"))
			else:
				_dump_record()
		"eval":
			var e := Expression.new()
			e.parse(String(step.expr))
			var r: Variant = e.execute([], root_node, false)
			log_line("eval %s -> %s" % [step.expr, str(r)])
		"call":
			var cold := not ResourceLoader.has_cached(String(step.script))
			var load_from := Time.get_ticks_usec()
			var script := load(String(step.script)) as GDScript
			if cold:
				_first_load_ms = (Time.get_ticks_usec() - load_from) / 1000.0
			if script == null or not script.can_instantiate():
				log_line("call %s FAILED to load; stopping the job" % step.script)
				_i = steps.size()
			elif not _call_ready(script, step):
				done = false
			elif Steady.frames_view(script, step):
				done = _framed(_run_call.bind(script, step))
			else:
				_run_call(script, step)
		_:
			log_line("unknown op %s" % step.op)
	if done:
		_next()


## Runs a `call` step and logs its result. A probe script loaded for the first time compiles in
## its step's frame (tools/render_jobs/probes/walls.gd: 107 ms with an authoring map open), which a
## recording around the step counts as the game's: the line says so past FIRST_LOAD_NOTE_MS (a
## "first wall" frame of 122-133 ms was 107 ms of this). Call the probe once before the recording
## starts (any action loads it).
func _run_call(script: GDScript, step: Dictionary) -> void:
	var note := ""
	if _first_load_ms >= FIRST_LOAD_NOTE_MS:
		note = " [first load of the script: %.1f ms, in this frame]" % _first_load_ms
	_first_load_ms = 0.0
	log_line("call %s -> %s%s" % [step.script, str(script.call("run", root_node, step)), note])


## A framing step's frame (Steady.framed: the zoom ease ended, `place` run once the camera is at
## rest, then held until it stands still); logs what it gave up waiting for. True when done.
func _framed(place: Callable) -> bool:
	var result := Steady.framed(gm(), _state, place)
	if result != "" and result != "hold":
		log_line(result)
	return result != "hold"


## `look_at`: pans so the screen center looks at world XZ `at`, or at a piece (RenderPieceAim
## spec; "dx"/"dz" look that many meters off it, for a piece set near the screen's edge).
func _look_at(step: Dictionary) -> void:
	var cc := gm().get_camera_controller()
	var off: Vector2 = cc.call("_get_view_center_ground_offset")
	var holder := gm().cameraholder_node
	var at: Array = []
	if step.at is Dictionary:
		var found := RenderPieceAim.map_of(step.at, ctrl(), gm().camera_node)
		at = [found.x, found.y] if found != Vector2.INF else [0.0, 0.0]
		at[0] += float(step.at.get("dx", 0.0))
		at[1] += float(step.at.get("dz", 0.0))
	else:
		at = step.at
	holder.global_position = Vector3(
		float(at[0]) - off.x, holder.global_position.y, float(at[1]) - off.y
	)


## Whether a `call` step may run now: a probe with a static `blocker(root, step) -> String` holds
## its step while that names a reason (water.gd's save waits for a scatter regeneration in
## flight, else it would save the rows from before a Dress or paint), for at most CALL_HOLD_S
## seconds; then the step runs anyway and the log says what it was still waiting for.
func _call_ready(script: GDScript, step: Dictionary) -> bool:
	var has_blocker := script.get_script_method_list().any(
		func(m: Dictionary) -> bool: return m.name == "blocker"
	)
	if not has_blocker:
		return true
	var reason := String(script.call("blocker", root_node, step))
	if reason == "":
		return true
	if _state.t >= CALL_HOLD_S:
		log_line("call %s ran after %.0f s still held: %s" % [step.script, CALL_HOLD_S, reason])
		return true
	return false


## `wait_ready`: done once nothing holds it (Steady.holds) for `settle` seconds. Held past 10 s,
## and then every 30 s, it logs what still holds it.
func _wait_ready(step: Dictionary) -> bool:
	var settle := float(step.get("settle", 2.0))
	var g := gm()
	if g == null or not is_instance_valid(g):
		return false
	var holding := Steady.holds(g, ctrl())
	if holding.is_empty():
		return _state.t >= settle
	_state.t = 0.0
	var waited := (Time.get_ticks_msec() - int(_state.get_or_add("since", Time.get_ticks_msec())))
	if waited >= float(_state.get("report_at", 10.0)) * 1000.0:
		log_line("wait_ready held %.0f s: %s" % [waited / 1000.0, "; ".join(holding)])
		_state.report_at = waited / 1000.0 + 30.0
	return false


## `settle`: done once nothing has moved on its own (Steady.busy) for `frames` frames in a
## row, then ends the zoom ease exactly on its target (CameraController.finish_zoom) so the
## next look_at or capture starts from the same camera every run; logs how long it took. At
## `timeout` seconds it gives up, logs what was still busy and carries on.
func _settle(step: Dictionary) -> bool:
	var reason := Steady.busy(gm(), ctrl())
	_state.rest = 0 if reason != "" else int(_state.get("rest", 0)) + 1
	if _state.rest >= int(step.get("frames", 3)):
		gm().get_camera_controller().finish_zoom()
		log_line("settled in %.2f s" % _state.t)
		return true
	if _state.t >= float(step.get("timeout", 10.0)):
		log_line("settle timeout after %.1f s: %s still busy" % [_state.t, reason])
		return true
	return false


## `library_dev`: sets the content-library developer override (LibraryRegistry) to the folder
## `path` ("" clears it) for this run, nothing persisted, and serves the libraries again through
## FoliageLibrary.refresh_libraries, which lays the compiled libraries over the palette and
## rebuilds an open map from its document in memory; follow it with `wait_ready`. A library
## that fails to read or compile stops the job.
func _library_dev(step: Dictionary) -> void:
	var path := String(step.get("path", ""))
	if path == "":
		LibraryRegistry.clear()
	else:
		LibraryRegistry.set_dev_override(path)
	var result := FoliageLibrary.refresh_libraries()
	var content: Dictionary = result.get("content_library", {})
	if not result["ok"] or (path != "" and not content.get("ok", false)):
		log_line("library dev FAILED: %s; stopping the job" % content.get("error", result["error"]))
		_i = steps.size()
		return
	log_line(
		(
			"library dev '%s': %s, biomes %s, %d warnings"
			% [
				path,
				"applied" if content.get("applied", false) else "off",
				str(content.get("biomes", [])),
				(content.get("warnings", []) as Array).size(),
			]
		)
	)


## `foliage_library`: serves the libraries again (FoliageLibrary.refresh_libraries) and, when a
## map is open, rebuilds it from the document in memory (Root's handler of
## EventBus.foliage_library_changed); follow it with `wait_ready`. A failure stops the job, since
## every capture after it would show the wrong plants.
func _foliage_library() -> void:
	var result := FoliageLibrary.refresh_libraries()
	if not result["ok"]:
		log_line("foliage library FAILED: %s; stopping the job" % result["error"])
		_i = steps.size()
		return
	log_line(
		(
			"foliage library: %d assets in the palette"
			% (PaletteLibrary.get_palette()["assets"] as Dictionary).size()
		)
	)


func _stroke(step: Dictionary) -> bool:
	var c := ctrl()
	var brush := c.brush
	var points: Array = step.points
	if bool(step.get("curve", false)):
		# A hand's curve through the points (Catmull-Rom), not straight runs between them.
		if not _state.has("curve"):
			_state.curve = _catmull_rom(points)
		points = _state.curve
	if _state.phase == 0:
		var mode := String(step.get("mode", "paint"))
		brush.set_radius(float(step.get("radius", 4.0)))
		brush.set_flow(float(step.get("flow", 1.0)))
		_state.ctrl = mode == "clear"
		_state.shift = false
		if mode == "paint":
			c.call("_use_biome", String(step.biome))
			c.call("_select_tool", AuthoringPanel.TOOL_BIOME)
		elif mode == "sculpt":
			# The Sculpt tool through its tile, with the press's modifiers (P3-5).
			var tiles := {
				"raise": HeightBrush.RAISE,
				"smooth": HeightBrush.SMOOTH,
				"flatten": HeightBrush.FLATTEN,
				"tier": HeightBrush.TIER,
				"lower": HeightBrush.LOWER,
				"tier_cut": HeightBrush.TIER_CUT,
				"terrace": TerraSculpt.TERRACE,
				"soften": TerraSculpt.SOFTEN,
			}
			c.call("_on_sculpt_selected", int(tiles.get(String(step.get("tile", "raise")), 0)))
			_state.ctrl = bool(step.get("ctrl", false))
			_state.shift = bool(step.get("shift", false))
		elif mode == "surface":
			# The Paint tool through its tile (P3-6); Ctrl at the press erases paint.
			c.call("_on_paint_selected", String(step.get("surface", "")))
			_state.ctrl = bool(step.get("ctrl", false))
		elif mode == "path":
			# The Paint hub's Path tab: the line is drawn along the points and lands on release,
			# `width` meters wide (default 1.6), of `surface` (picked as its Paint tile is; absent:
			# the Paint tab's pick). Ctrl at the press erases paths.
			if step.has("surface"):
				c.call("_on_paint_selected", String(step.surface))
			c.call("_select_tool", PathTool.ID)
			PathTool.of(brush).width = float(step.get("width", 1.6))
			_state.ctrl = bool(step.get("ctrl", false))
		elif mode == "water":
			# The Water tool through its tiles (P4-4): a river is drawn along the points and
			# carved on release, a pond painted; Ctrl at the press erases water.
			var depth := WaterBody.DEPTH_NAMES.find(String(step.get("depth", "waist")))
			c.call("_on_water_depth_selected", maxi(depth, 0))
			var pond := String(step.get("shape", "river")) == "pond"
			c.call(
				"_on_water_shape_selected",
				WaterBrush.Shape.POND if pond else WaterBrush.Shape.RIVER
			)
			if step.has("flow_speed"):
				WaterTool.of(brush).speed = float(step.flow_speed)
			# Again in the Water mode, whose brush may be narrower than the others'.
			brush.set_radius(float(step.get("radius", 4.0)))
			_state.ctrl = bool(step.get("ctrl", false))
		elif mode == "rooms":
			# The Rooms tool: its gestures are told apart by what lies under the press, so the
			# points alone say which one runs (a one-point stroke with a `hold` is a click).
			if c.get("_active_tool") != RoomsTool.ID:
				c.call("_select_tool", RoomsTool.ID)
		elif mode == "fire":
			# The Fire tool at an intensity tile ("embers", "flames", "blaze") and a shape
			# ("area" default, "line"); Ctrl at the press puts fire out.
			var tiles := {
				"embers": FireBrush.EMBERS, "flames": FireBrush.FLAMES, "blaze": FireBrush.BLAZE
			}
			c.call("_select_tool", FireTool.ID)
			FireTool.of(brush).intensity = int(tiles.get(String(step.get("tile", "flames")), 176))
			# "shape": "line" draws a line of fire along the points, laid on release (F5).
			var line := String(step.get("shape", "area")) == "line"
			FireTool.of(brush).shape = FireBrush.Shape.LINE if line else FireBrush.Shape.AREA
			_state.ctrl = bool(step.get("ctrl", false))
		else:
			c.call("_select_tool", AuthoringPanel.TOOL_THIN)
		_state.phase = 1
		_state.dist = 0.0
		# The modifiers held for the whole stroke (a `hover` step may have left Ctrl on).
		brush.ctrl = _state.ctrl
		brush.shift = _state.shift
		_aim(brush, step, points, 0.0)
		return false
	if _state.phase == 1:
		brush.pressed = true
		brush.press_pending = true
		brush.press_ctrl = _state.ctrl
		brush.press_shift = _state.shift
		_state.phase = 2
		return false
	var speed := float(step.get("speed", 6.0))
	var total := _length(points)
	_state.dist += speed * get_process_delta_time()
	var hold := float(step.get("hold", 0.0))
	if _state.dist >= total:
		_aim(brush, step, points, total)
		_state.held = float(_state.get("held", 0.0)) + get_process_delta_time()
		if _state.held < hold:
			return false
		if not bool(step.get("release", true)):
			# Still pressed at the end point (a capture mid-stroke); a `release` step ends it.
			return true
		if bool(step.get("keep_active", false)):
			brush.pressed = false
			brush.finish_gesture()
		else:
			brush.finish_gesture()
		return true
	_aim(brush, step, points, _state.dist)
	return false


## The pointer at distance `dist` along a stroke's `points`. By default (`"driver": "world"`) it
## aims at that map point on the ground the brush's pointer meets there (_set_pointer). With
## `"driver": "screen"` it moves as a hand does: the points lie on the flat plane of the press's
## ground, so the screen pointer runs on along the stroke at a steady pace and never back up the
## screen where the line climbs a wall the camera cannot see (the world driver's pointer moves
## back up while its target climbs a bank's hidden inner wall). With `"plane": "last"` a screen
## stroke lies on the previous screen stroke's plane, so a stroke drawn over an earlier one runs
## where the hand ran on screen (pressed in a river the first stroke carved, the press's ground is
## the bed, and the stroke lands 2-3 m off the first).
func _aim(brush: BrushTool, step: Dictionary, points: Array, dist: float) -> void:
	var world := _point_at(points, dist)
	if String(step.get("driver", "world")) != "screen":
		_set_pointer(brush, world)
		return
	var cam := gm().camera_node
	if not _state.has("plane_y"):
		var start := _point_at(points, 0.0)
		var c := ctrl()
		var sculpt := c != null and c.editor != null and c.editor.can_sculpt()
		_state.plane_y = brush.pointer_ground_height_at(start) if sculpt else 0.0
		if step.has("plane_y"):
			# A plane the step names: a world Y, or "rooms", the plane the Rooms tool's pointer
			# meets on the enclosed floor (RoomBrush.plane_y: the walls' tops).
			var plan := c.editor.document.rooms as RoomPlan if c != null and c.editor != null else null
			if String(step.plane_y) == "rooms" and plan != null:
				_state.plane_y = c.editor.to_world(Vector3(0.0, RoomBrush.plane_y(plan), 0.0)).y
			else:
				_state.plane_y = float(step.plane_y)
		elif String(step.get("plane", "")) == "last" and not is_nan(_last_plane_y):
			_state.plane_y = _last_plane_y
		_last_plane_y = _state.plane_y
		var end := _point_at(points, _length(points))
		var from := cam.unproject_position(Vector3(start.x, _state.plane_y, start.z))
		var to := cam.unproject_position(Vector3(end.x, _state.plane_y, end.z))
		_state.screen_from = from
		_state.screen_dir = (to - from).normalized()
		_state.along = -INF
	var screen := cam.unproject_position(Vector3(world.x, _state.plane_y, world.z))
	var along := hand_along(screen, _state.screen_from, _state.screen_dir, _state.along)
	if is_nan(along):
		return
	_state.along = along
	brush.pointer = screen
	brush.has_pointer = true


## The screen driver's distance along its stroke for the pointer `screen` (the stroke runs from
## `from` along `dir` on screen), or NAN where it would fall below `last`: a hand never moves back
## along its stroke, so the pointer holds where it was. Pure.
static func hand_along(screen: Vector2, from: Vector2, dir: Vector2, last: float) -> float:
	var along := (screen - from).dot(dir)
	return NAN if along < last else along


func _set_pointer(brush: BrushTool, world: Vector3) -> void:
	# On sculptable ground the point is lifted onto the ground, so the pointer aims at the
	# map point on raised or sunken ground too (a still pointer then stays still): the ground the
	# brush's pointer meets (a live Water stroke's is the ground it started from).
	var c := ctrl()
	if c != null and c.editor != null and c.editor.can_sculpt():
		world.y = brush.pointer_ground_height_at(world)
	var screen := gm().camera_node.unproject_position(world)
	brush.pointer = screen
	brush.has_pointer = true


## The screen point of map point `at` ([x, z]) on the top walkable surface there (a downward
## ray on layer 1: the ground, a bridge deck or a stone; the document's ground when the ray
## misses): where a real pointer over what is drawn at that point would be. A third number in
## `at` is the height to aim at instead (0: the flat ground itself, not the top of whatever
## stands there: a handle drawn on the ground under a roof).
func _screen_of(at: Variant) -> Vector2:
	# Window pixels. Input carries an event from the window through the root's content scale and
	# the world viewport's container (which does not stretch: the job forces the world viewport to
	# 1920x1080), so a world-viewport point reaches the window by the world viewport's screen
	# transform. At a 1280x720 window (content scale 1.40, canvas 1371x771) a point (456, 301) of
	# the world viewport is the window's (425.7, 281.1); a motion event sent there set the brush's
	# pointer to (456.0, 301.0).
	var cam := gm().camera_node
	var to_window := cam.get_viewport().get_screen_transform()
	if at is Dictionary:
		if (at as Dictionary).has("control"):
			# {"control": node name}: the middle of a visible Control (root canvas), for a real click.
			var node := root_node.find_child(str(at["control"]), true, false) as Control
			if node != null and node.is_visible_in_tree():
				var canvas_to_window := root_node.get_tree().root.get_final_transform()
				return canvas_to_window * node.get_global_rect().get_center()
			log_line("control %s: not shown" % str(at["control"]))
			return Vector2(1200, 500)
		# RenderPieceAim works in world-viewport pixels, so its map-point aims come back unscaled.
		var from_window := to_window.affine_inverse()
		var aimed := RenderPieceAim.screen_of(
			at, ctrl(), cam, func(point: Array) -> Vector2: return from_window * _screen_of(point)
		)
		if aimed == Vector2.INF:
			return Vector2(1200, 500)
		return to_window * aimed
	var world := Vector3(float(at[0]), 0.0, float(at[1]))
	if at.size() > 2:
		world.y = float(at[2])
		return to_window * cam.unproject_position(world)
	var space := gm().world_viewport.find_world_3d().direct_space_state
	var top := DragPlaceController.raycast_terrain_down(space, world, 200.0)
	if top != Vector3.INF:
		world = top
	else:
		var c := ctrl()
		if c != null and c.editor != null and c.editor.can_sculpt():
			world.y = c.editor.ground_height_at(world)
	return to_window * cam.unproject_position(world)


## A real input event pushed through Input, in window pixels (_screen_of), as a mouse or keyboard
## would send it.
func _send(event: InputEvent) -> void:
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _mouse_move(at: Variant, ctrl_held: bool) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = _screen_of(at)
	motion.global_position = motion.position
	motion.ctrl_pressed = ctrl_held
	_send(motion)


func _mouse_button(at: Variant, button: MouseButton, pressed: bool, ctrl_held: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.pressed = pressed
	event.position = _screen_of(at)
	event.global_position = event.position
	event.ctrl_pressed = ctrl_held
	_send(event)


func _key(keycode: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = pressed
	event.ctrl_pressed = pressed and keycode == KEY_CTRL
	_send(event)


## `gesture` (P4b-2): a left-button drag along `points` through real input events (motion,
## press, motion at `speed` m/s, release), Ctrl held for the whole gesture with `ctrl`.
## `release: false` stops at the end point still pressed (a capture mid-gesture); an `input`
## step releases it, or a `gesture` with `press: false` carries the drag on from there.
func _gesture(step: Dictionary) -> bool:
	var points: Array = step.points
	var held := bool(step.get("ctrl", false))
	match int(_state.phase):
		0:
			if held:
				_key(KEY_CTRL, true)
			_mouse_move(points[0], held)
			_state.phase = 1
			return false
		1:
			if bool(step.get("press", true)):
				_mouse_button(points[0], MOUSE_BUTTON_LEFT, true, held)
			_state.phase = 2
			_state.dist = 0.0
			return false
	var total := _length(points)
	_state.dist += float(step.get("speed", 4.0)) * get_process_delta_time()
	var d := minf(float(_state.dist), total)
	var p := _point_at(points, d)
	# Points with a height ([x, z, y]) are aimed at that height all along the stroke.
	var aim: Array = [p.x, p.z] if (points[0] as Array).size() < 3 else [p.x, p.z, float(points[0][2])]
	_mouse_move(aim, held)
	if d < total:
		return false
	_state.held = float(_state.get("held", 0.0)) + get_process_delta_time()
	if _state.held < float(step.get("hold", 0.0)):
		return false
	if not bool(step.get("release", true)):
		return true
	_mouse_button(aim, MOUSE_BUTTON_LEFT, false, held)
	if held:
		_key(KEY_CTRL, false)
	return true


## `input` (P4b-2): `events`, one per frame, as real input: {"type": "move", "at"}, {"type":
## "press" / "release", "at", "button" ("left" default, "right")}, {"type": "key", "key"
## ("ctrl", "escape", "tab", "delete", "r", "e", "q"), "pressed" (default true)}, {"type":
## "press_button", "name"} (a Button by node name); mouse events take `ctrl` (held).
func _input_events(step: Dictionary) -> bool:
	var events: Array = step.get("events", [])
	var k := int(_state.phase)
	if k >= events.size():
		return true
	var event: Dictionary = events[k]
	var held := bool(event.get("ctrl", false))
	match String(event.get("type", "move")):
		"move":
			_mouse_move(event.at, held)
		"press", "release":
			var button := (
				MOUSE_BUTTON_RIGHT
				if String(event.get("button", "left")) == "right"
				else MOUSE_BUTTON_LEFT
			)
			_mouse_button(event.at, button, String(event.type) == "press", held)
		"press_button":
			_press_button(String(event.get("name", "")))
		"hover_button", "leave_button":
			_hover_button(String(event.get("name", "")), String(event.type) == "hover_button")
		"key":
			var keys := {
					"ctrl": KEY_CTRL,
					"escape": KEY_ESCAPE,
					"tab": KEY_TAB,
					"delete": KEY_DELETE,
					"r": KEY_R,
						"e": KEY_E,
						"q": KEY_Q,
				}
			_key(
				keys.get(String(event.get("key", "ctrl")), KEY_CTRL),
				bool(event.get("pressed", true))
			)
	_state.phase = k + 1
	return false


## A pane Button found by node name and pressed as a click would (the render job's way to press
## a pane button: `input` event {"type": "press_button", "name"}).
func _press_button(node_name: String) -> void:
	var node := root_node.find_child(node_name, true, false)
	if node is Button and not (node as Button).disabled:
		(node as Button).pressed.emit()
	else:
		log_line("press_button %s: no enabled button" % node_name)


## A pane Button found by node name told the pointer came over it (`over`) or left it: its
## mouse_entered / mouse_exited, for a hover look without a real cursor over the pane.
func _hover_button(node_name: String, over: bool) -> void:
	var node := root_node.find_child(node_name, true, false)
	if node is Button:
		if over:
			(node as Button).mouse_entered.emit()
		else:
			(node as Button).mouse_exited.emit()
	else:
		log_line("hover_button %s: no button" % node_name)


## `points` ([[x, z], ...]) as a Catmull-Rom curve through them, ten pieces per span.
func _catmull_rom(points: Array) -> Array:
	var out: Array = []
	var n := points.size()
	for k in range(n - 1):
		var p0 := Vector2(points[maxi(k - 1, 0)][0], points[maxi(k - 1, 0)][1])
		var p1 := Vector2(points[k][0], points[k][1])
		var p2 := Vector2(points[k + 1][0], points[k + 1][1])
		var p3 := Vector2(points[mini(k + 2, n - 1)][0], points[mini(k + 2, n - 1)][1])
		for s in 10:
			var t := s / 10.0
			var p := (
				0.5
				* (
					2.0 * p1
					+ (p2 - p0) * t
					+ (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t * t
					+ (3.0 * p1 - p0 - 3.0 * p2 + p3) * t * t * t
				)
			)
			out.append([p.x, p.y])
	out.append(points[n - 1])
	return out


func _length(points: Array) -> float:
	var total := 0.0
	for k in range(1, points.size()):
		total += Vector2(points[k][0], points[k][1]).distance_to(
			Vector2(points[k - 1][0], points[k - 1][1])
		)
	return total


func _point_at(points: Array, d: float) -> Vector3:
	var left := d
	for k in range(1, points.size()):
		var a := Vector2(points[k - 1][0], points[k - 1][1])
		var b := Vector2(points[k][0], points[k][1])
		var seg := a.distance_to(b)
		if left <= seg or k == points.size() - 1:
			var p := a.lerp(b, clampf(left / maxf(seg, 0.0001), 0.0, 1.0))
			return Vector3(p.x, 0.0, p.y)
		left -= seg
	return Vector3(points[0][0], 0.0, points[0][1])


## Samples the SubViewport's GPU render time every frame for step.s seconds (after a
## 0.3 s settle) and logs the median under step.name.
func _gpu(step: Dictionary) -> bool:
	if _state.t < 0.3:
		_state.samples = PackedFloat64Array()
		return false
	var rid := gm().world_viewport.get_viewport_rid()
	var samples: PackedFloat64Array = _state.samples
	samples.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	_state.samples = samples
	if _state.t < 0.3 + float(step.get("s", 2.0)):
		return false
	var sorted := samples.duplicate()
	sorted.sort()
	log_line(
		(
			"gpu %s: median %.3f ms, p10 %.3f, p90 %.3f, n %d"
			% [
				String(step.get("name", "")),
				sorted[sorted.size() / 2],
				sorted[sorted.size() / 10],
				sorted[sorted.size() * 9 / 10],
				sorted.size()
			]
		)
	)
	return true


func _capture(step: Dictionary) -> bool:
	if _state.phase == 0:
		_state.phase = 1
		if _wind_frozen:
			# Set before this frame draws, so the frame grabbed below already holds still.
			Steady.freeze_wind(get_tree().root, _wind_saved)
		# Every capture: the lo-fi grain at a fixed clock (Steady.pin_grain), so two runs of a
		# job compare without the grain's TIME phase.
		var map := gm()
		Steady.pin_grain(map.viewport_container if map != null else null)
		RenderingServer.frame_post_draw.connect(_grab.bind(String(step.name)), CONNECT_ONE_SHOT)
	return _state.phase == 2


## `thumbnail` (REFERENCE.md): takes the open map's frame as the biome `biome`'s thumbnail and
## writes it into the library folder `folder` (LibraryWriter.write_thumbnail). Freezes the
## materials that appeared since `thumbnail_prepare`, draws two frames, then grabs. The result
## joins root meta "thumbnail_results" ({biome, ok, file, sha256, bytes, error}).
func _thumbnail(step: Dictionary) -> bool:
	if _state.phase == 0:
		_state.phase = 1
		_state["frames"] = 0
		ThumbnailShot.freeze(gm(), _thumbnail_held)
	elif _state.phase == 1:
		_state["frames"] += 1
		if _state["frames"] >= 3:
			_state.phase = 3
			RenderingServer.frame_post_draw.connect(_grab_thumbnail.bind(step), CONNECT_ONE_SHOT)
	return _state.phase == 2


func _grab_thumbnail(step: Dictionary) -> void:
	var bytes := LibraryThumbnailer.encode(ThumbnailShot.grab(gm()))
	# A step with `"structure": true` draws a structure's tile and names it in `biome` (the
	# result key stays, so the harness reads one list).
	var write: Callable = (
		LibraryWriter.write_structure_thumbnail
		if bool(step.get("structure", false))
		else LibraryWriter.write_thumbnail
	)
	var result: Dictionary = write.call(String(step.folder), String(step.biome), bytes)
	result["biome"] = String(step.biome)
	var results: Array = get_tree().root.get_meta("thumbnail_results", [])
	results.append(result)
	get_tree().root.set_meta("thumbnail_results", results)
	if result["ok"]:
		log_line(
			(
				"thumbnail %s -> %s (%d bytes, sha256 %s)"
				% [step.biome, result["file"], bytes.size(), result["sha256"]]
			)
		)
	else:
		log_line("thumbnail %s FAILED: %s" % [step.biome, result["error"]])
	_state.phase = 2


func _grab(capture_name: String) -> void:
	var step: Dictionary = steps[_i]
	# Both images are halved before saving unless `--full` is given; the step's own `scale`
	# wins over either (pixel-exact diffs pin 1.0, perf jobs pin 0.5).
	var scale := float(step.get("scale", 1.0 if full else 0.5))
	# Without a map (a title-screen dialog) there is no world viewport: the window alone.
	var map := gm()
	var images: Array[Image] = [get_viewport().get_texture().get_image()]
	if map:
		images.append(map.world_viewport.get_texture().get_image())
	if scale != 1.0:
		for img: Image in images:
			img.resize(
				int(img.get_width() * scale),
				int(img.get_height() * scale),
				Image.INTERPOLATE_LANCZOS
			)
	images[0].save_png(out_dir.path_join(capture_name + ".png"))
	# Camera3D.size is stale under a perspective camera (the eye view): log 0 for the zoom and
	# the field of view beside it.
	var ortho := map != null and map.camera_node.projection == Camera3D.PROJECTION_ORTHOGONAL
	var zoom := map.camera_node.size if ortho else 0.0
	var fov := map.camera_node.fov if map != null and not ortho else 0.0
	var sub_size := Vector2i.ZERO
	if map:
		images[1].save_png(out_dir.path_join(capture_name + "_sub.png"))
		sub_size = images[1].get_size()
	var size_text := "%.1f" % zoom if ortho or fov == 0.0 else "fov %.0f" % fov
	var desc := String(step.get("desc", ""))
	_captures.append({"name": capture_name, "desc": desc, "zoom": zoom, "size_text": size_text})
	var win := images[0].get_size()
	log_line("captured %s sub %s win %s zoom %.2f fov %.1f" % [capture_name, sub_size, win, zoom, fov])
	_state.phase = 2


## Why `step` is skipped under the run's flags, or "" to run it. `--saved` skips every step
## tagged `"phase": "build"`; `--only` skips a `capture` whose `name` matches none of its
## patterns and a step tagged `"phase": "look"` whose `for` serves no capture that runs. An
## untagged step always runs.
func _skip_reason(step: Dictionary) -> String:
	var phase := String(step.get("phase", ""))
	if saved_mode and phase == "build":
		return "build"
	if only.is_empty():
		return ""
	if String(step.op) == "capture" and not _wanted(String(step.get("name", ""))):
		return "not in --only"
	if phase == "look" and step.has("for") and not _serves_wanted(String(step["for"])):
		return "for " + String(step["for"])
	return ""


## Whether `capture_name` matches one of the `--only` patterns (`*` and `?` wildcards).
func _wanted(capture_name: String) -> bool:
	for pattern in only:
		if capture_name.match(pattern):
			return true
	return false


## Whether a step's `for` (comma-separated capture names, wildcards allowed) serves a capture
## that runs: a capture step anywhere in the job whose name it matches and `--only` wants, or
## an entry `--only` matches directly (a name that is not a capture, say a GPU A/B's).
func _serves_wanted(for_text: String) -> bool:
	for entry in for_text.split(",", false):
		if _wanted(entry):
			return true
		for other: Dictionary in steps:
			if String(other.get("op", "")) != "capture":
				continue
			var other_name := String(other.get("name", ""))
			if other_name.match(entry) and _wanted(other_name):
				return true
	return false


## `--saved`: in place of the first build step skipped since the last `saved` declaration,
## loads the declared saved level (`dress` by default, or `play`) and waits for it. A missing
## level stops the job: it has to be built once without `--saved`.
func _insert_saved_load() -> void:
	if _saved_loaded:
		return
	_saved_loaded = true
	var folder := String(saved.get("folder", ""))
	if folder == "":
		log_line("--saved with no saved level declared; nothing loaded")
		return
	if not DirAccess.dir_exists_absolute(LevelManager.folder_path(folder)):
		log_line("saved level %s missing (build it without --saved); stopping the job" % folder)
		_i = steps.size()
		return
	var load_op := String(saved.get("load", "dress"))
	var added: Array = [{"op": load_op, "folder": folder}]
	if load_op == "play":
		added.append({"op": "wait", "s": 3.0})
	added.append({"op": "wait_ready", "settle": float(saved.get("settle", 2.0))})
	for k in added.size():
		steps.insert(_i + 1 + k, added[k])
	log_line("loading saved level %s with %s" % [folder, load_op])


## Writes out_dir/INDEX.md: step.title, step.intro, then one row per capture so far (the
## lo-fi composited window image, the raw SubViewport image, the camera size, the caption).
func _write_index(step: Dictionary) -> void:
	var lines := PackedStringArray()
	lines.append("# " + String(step.get("title", "Render set")))
	lines.append("")
	lines.append(String(step.get("intro", "")))
	lines.append("")
	lines.append("| Image (lo-fi window) | Raw 3D view | Camera size | What |")
	lines.append("|---|---|---|---|")
	for entry in _captures:
		lines.append(
			(
				"| %s.png | %s_sub.png | %s | %s |"
				% [entry.name, entry.name, entry.size_text, String(entry.desc)]
			)
		)
	lines.append("")
	lines.append("Written %s." % Time.get_datetime_string_from_system())
	var f := FileAccess.open(out_dir.path_join("INDEX.md"), FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n")
	f.close()
	log_line("index written with %d captures" % _captures.size())


func _dump_record() -> void:
	var sorted := frames.duplicate()
	sorted.sort()
	var worst := sorted[sorted.size() - 1] if not sorted.is_empty() else 0.0
	var median := sorted[sorted.size() / 2] if not sorted.is_empty() else 0.0
	log_line(
		(
			"record %s: %d frames, median %.1f ms, worst %.1f ms"
			% [_rec_name, frames.size(), median, worst]
		)
	)
	var f := FileAccess.open(out_dir.path_join(_rec_name + "_frames.txt"), FileAccess.WRITE)
	for line in _rec_extra:
		f.store_line(line)
	f.close()
