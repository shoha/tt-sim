extends SceneTree

## The garment live loop's preview (tools/character_pipeline/live.py, docs/systems/characters.md):
## every family wearing an outfit, drawn by the figure shader under the game's default light
## (AvatarBuilderPreview's stage), rebuilt whenever the watcher (live_watch.py) publishes a
## new slice. The watcher's current.json names the newest slice and carries its status, the
## conversion's report and, once the QA tool has run, its counts, all shown here.
##
##   godot --path <project> --script res://tools/garment_preview.gd -- live=<dir> [outfit=<name>]
##   godot --path <project> --script res://tools/garment_preview.gd -- [data=<dir>] [outfit=<name>]
##
## Without live= it shows a slice folder (data=, else the installed assets) once.
## Keys: 1-6 the pose (rest, idle, walk, punch, spell, hit), space pause, comma and period step a
## paused clip, Q/E or a left drag turn the figures, B their backs, R face the camera, O the next
## outfit, F/G focus the previous/next figure (Esc the lineup), wheel zoom, H the report, L the
## watcher's whole log in place of its summary, C the colors (default, then each figure its own
## pick from every garment slot's color sets, shifted one more per press: COLOR_STEP).
## For a capture: shot=<png> saves the window SHOT_FRAMES frames after the lineup is built and
## quits (a live= preview waits for the watcher's first publish, `shot_version=` its Nth), with
## pose=<1-6>, focus=<figure>, turn=<degrees>, time=<seconds> into the clip and
## colors=<presses of C>. size=<w>x<h> sets the window (default 1600x900).


func _initialize() -> void:
	var view := View.new()
	for a in OS.get_cmdline_user_args():
		var value := a.get_slice("=", 1)
		match a.get_slice("=", 0):
			"live":
				view.live = value
			"data":
				view.data = value
			"outfit":
				view.outfit = value
			"shot":
				view.shot = value
			"shot_version":
				view.shot_version = int(value)
			"pose":
				view.pose = int(value) - 1
			"focus":
				view.focus = int(value)
			"turn":
				view.yaw = deg_to_rad(float(value))
			"zoom":
				view.zoom = float(value)
			"aim":
				view.aim = float(value)
			"time":
				view.start_time = float(value)
			"colors":
				view.color_shift = int(value)
			"size":
				view.window = Vector2i(int(value.get_slice("x", 0)), int(value.get_slice("x", 1)))
	root.add_child(view)


class View:
	extends Control

	const FAMILIES := ["Neutral", "Storybook", "Toy", "Heroic", "Willow", "Stout", "Hulking"]
	## Name shown, clip played ("" the rest pose).
	const POSES := [
		["rest", ""],
		["idle", "battlewait01"],
		["walk", "walk01"],
		["punch", "punch01"],
		["spell", "spell01"],
		["hit", "damage01"],
	]
	## The board camera's azimuth (AvatarBuilderPreview.AZIMUTH_RAD); figures face it.
	const AZIMUTH_RAD := PI / 4.0
	const SPACING_M := 0.95
	## The lineup's view: a little lower than the board camera's 21.6 degrees, as the builder's.
	const PITCH_DEG := 16.0
	const CAMERA_DISTANCE_M := 25.0
	## A row's share of the view's height (a figure is 1.85 m at most, with room for its shadow).
	const ROW_HEIGHT_M := 2.3
	const FOCUS_HEIGHT_M := 0.85
	const FOCUS_SIZE_M := 2.1
	const POLL_S := 0.3
	const TURN_RAD_PER_S := 1.6
	const DRAG_RAD_PER_PX := 0.01
	const STEP_S := 1.0 / 24.0
	const LOG_LINES := 14
	## The QA tool's poses, in its order (tools/driver_slice_qa.gd POSES).
	const QA_POSES := ["rest", "battlewait01", "walk01", "punch01", "spell01"]
	const SKY := Color("#a9bfcf")
	const GROUND := Color(0.45, 0.56, 0.33)
	const OVER := "#ff7a6b"
	const SHOT_FRAMES := 20
	## The slots C varies and how far apart each starts, so the three cloth slots differ on one
	## figure (12 cloth sets: primary, secondary and accent a third of the way round apart).
	const COLOR_STEP := {"primary": 0, "secondary": 4, "accent": 8, "leather": 0, "metal": 0}

	var live := ""
	var window := Vector2i(1600, 900)
	var shot := ""
	var shot_version := 1
	var start_time := 0.0
	var data := ""
	var outfit := ""
	var slice: DriverSliceData = null
	var figures: Array[DriverSliceFigure] = []
	var version := -1
	var state: Dictionary = {}
	var pose := 2
	var paused := false
	var yaw := 0.0
	var focus := -1
	var zoom := 1.0
	## The focused figure's height looked at (m); `aim=` on the command line, for a close-up.
	var aim := FOCUS_HEIGHT_M
	var show_report := true
	var full_log := false
	var color_shift := 0
	var _set_sizes: Dictionary = {}

	var _viewport: SubViewport
	var _camera: Camera3D
	var _environment: Environment
	var _row: Node3D
	var _hud: RichTextLabel
	var _poll := 0.0
	var _state_text := ""
	var _dragging := false
	var _built_ms := 0.0
	var _shot_wait := 0
	var _cols := 0
	var _view_height := ROW_HEIGHT_M

	func _ready() -> void:
		var win := get_window()
		win.mode = Window.MODE_WINDOWED
		win.size = window
		win.move_to_center()
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		mouse_filter = Control.MOUSE_FILTER_STOP
		RenderingServer.set_default_clear_color(SKY)
		var container := SubViewportContainer.new()
		container.stretch = true
		container.mouse_filter = Control.MOUSE_FILTER_IGNORE
		container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(container)
		_viewport = SubViewport.new()
		_viewport.own_world_3d = true
		_viewport.msaa_3d = Viewport.MSAA_4X
		container.add_child(_viewport)
		_stage()
		_row = Node3D.new()
		_row.rotation.y = AZIMUTH_RAD
		_viewport.add_child(_row)
		_hud = RichTextLabel.new()
		_hud.bbcode_enabled = true
		_hud.fit_content = true
		_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_hud.position = Vector2(12, 12)
		_hud.size = Vector2(980, 0)
		var panel := StyleBoxFlat.new()
		panel.bg_color = Color(0.05, 0.05, 0.08, 0.6)
		panel.set_content_margin_all(8)
		_hud.add_theme_stylebox_override("normal", panel)
		_hud.add_theme_font_size_override("normal_font_size", 15)
		_hud.add_theme_font_size_override("bold_font_size", 15)
		add_child(_hud)
		if live.is_empty():
			_load(data)
		_report()

	## The avatar builder's stage (AvatarBuilderPreview.build_stage, built from the same parts:
	## that class pulls in game scripts needing the autoloads a --script run lacks): the default
	## environment's tonemapper and ambient, the default sun (casting shadows here, on a ground),
	## an orthographic camera at the board camera's azimuth.
	func _stage() -> void:
		_environment = EnvironmentPresets.create_environment()
		_environment.background_mode = Environment.BG_CLEAR_COLOR
		_environment.glow_enabled = false
		_environment.fog_enabled = false
		_camera = Camera3D.new()
		_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		_camera.keep_aspect = Camera3D.KEEP_HEIGHT
		_camera.near = 0.05
		_camera.far = 80.0
		_camera.environment = _environment
		_viewport.add_child(_camera)
		var sun := DirectionalLight3D.new()
		DefaultSun.apply(sun, DefaultSun.settings_for_time(DefaultSun.DEFAULT_TIME_OF_DAY))
		sun.shadow_enabled = true
		_viewport.add_child(sun)
		var plane := PlaneMesh.new()
		plane.size = Vector2(60, 60)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = GROUND
		mat.roughness = 1.0
		var ground := MeshInstance3D.new()
		ground.mesh = plane
		ground.material_override = mat
		ground.position.y = -0.01
		_viewport.add_child(ground)

	## Stands a figure in the default ambient (AvatarBuilderPreview.light_figure).
	func _light(fig: DriverSliceFigure) -> void:
		var a := _environment.ambient_light_color * _environment.ambient_light_energy
		fig.mesh_instance.set_instance_shader_parameter(
			"ambient_override", Vector4(a.r, a.g, a.b, 1.0)
		)

	## Reads slice folder `dir` (the installed assets when empty) and rebuilds the lineup.
	func _load(dir: String) -> void:
		var fresh := DriverSliceData.new()
		var ok := fresh.read(dir if not dir.is_empty() else DriverSliceData.DEFAULT_ROOT)
		if not ok:
			return
		slice = fresh
		var outfits: Array = slice.index["outfits"].keys()
		var changed: Array = state.get("outfits", [])
		if not changed.is_empty() and outfit not in changed:
			outfit = String(changed[0])
		elif outfit not in outfits:
			outfit = String(outfits[0])
		_rebuild()

	func _rebuild() -> void:
		var t0 := Time.get_ticks_msec()
		var at := start_time
		if not figures.is_empty() and figures[0].player.is_playing():
			at = figures[0].player.current_animation_position
		for fig in figures:
			fig.queue_free()
		figures.clear()
		for i in FAMILIES.size():
			var recipe := {"families": {FAMILIES[i]: 1.0}, "outfit": outfit, "base": "test"}
			if color_shift > 0:
				recipe["colors"] = _colors(i)
			var fig := DriverSliceFigure.build(slice, recipe)
			_row.add_child(fig)
			_light(fig)
			figures.append(fig)
		_built_ms = Time.get_ticks_msec() - t0
		_cols = 0
		_apply_pose(at)

	## Figure i's color picks after color_shift presses of C: each varied slot steps by the
	## press and by the figure, so the lineup shows every metal and leather at once.
	func _colors(i: int) -> Dictionary:
		if _set_sizes.is_empty():
			var kit: Dictionary = JSON.parse_string(
				FileAccess.get_file_as_string(DriverSliceFigure.KIT_JSON)
			)
			for name in kit["color_sets"]:
				_set_sizes[String(name)] = (kit["color_sets"][name] as Array).size()
		var picks := {}
		for slot in COLOR_STEP:
			var n := int(_set_sizes[AvatarPalette.SET_FOR_SLOT[slot]])
			var at := int(DriverSliceFigure.DEFAULT_COLORS[slot]) + color_shift + i
			picks[slot] = (at + int(COLOR_STEP[slot])) % n
		return picks

	## The lineup in as many rows as fill the window best (a tall window takes two or three),
	## each row further back by as much as shows it whole above the one in front.
	func _layout() -> void:
		var aspect := size.x / size.y if size.y > 0.0 else 16.0 / 9.0
		var n := FAMILIES.size()
		var best := n
		var best_h := INF
		for c in range(1, n + 1):
			var rows := ceili(float(n) / c)
			var h := maxf(rows * ROW_HEIGHT_M, (c * SPACING_M + 0.4) / aspect)
			if h < best_h - 1e-6:
				best_h = h
				best = c
		_view_height = best_h
		if best == _cols:
			return
		_cols = best
		var rows := ceili(float(n) / _cols)
		var depth := ROW_HEIGHT_M / sin(deg_to_rad(PITCH_DEG))
		for i in figures.size():
			var r := i / _cols
			var in_row := mini(_cols, n - r * _cols)
			var x := (i % _cols - (in_row - 1) * 0.5) * SPACING_M
			figures[i].position = Vector3(x, 0.0, (r - (rows - 1) * 0.5) * -depth)

	func _apply_pose(at := 0.0) -> void:
		var clip := String(POSES[pose][1])
		for fig in figures:
			if clip.is_empty():
				fig.player.stop()
				fig.skeleton.reset_bone_poses()
				continue
			fig.ensure_clip(clip)
			fig.player.get_animation(StringName(clip)).loop_mode = Animation.LOOP_LINEAR
			fig.player.play(StringName(clip))
			fig.player.seek(at, true)
			if paused:
				fig.player.pause()

	func _process(delta: float) -> void:
		_poll -= delta
		if _poll <= 0.0 and not live.is_empty():
			_poll = POLL_S
			_read_state()
		if Input.is_key_pressed(KEY_Q):
			yaw -= TURN_RAD_PER_S * delta
		if Input.is_key_pressed(KEY_E):
			yaw += TURN_RAD_PER_S * delta
		for fig in figures:
			fig.rotation.y = yaw
		_layout()
		_place_camera()
		var published := live.is_empty() or version >= shot_version
		if not shot.is_empty() and not figures.is_empty() and published:
			_shot_wait += 1
			if _shot_wait == SHOT_FRAMES:
				var image := get_viewport().get_texture().get_image()
				image.save_png(shot)
				print(
					"garment_preview: saved %s (%dx%d; window %s)"
					% [shot, image.get_width(), image.get_height(), get_window().size]
				)
				get_tree().quit()

	func _read_state() -> void:
		var text := FileAccess.get_file_as_string(live.path_join("current.json"))
		if text.is_empty() or text == _state_text:
			return
		var parsed: Variant = JSON.parse_string(text)
		if not parsed is Dictionary:
			return
		_state_text = text
		state = parsed
		# a version is whole before current.json names it, and the watcher may already be converting
		# the next one (a change of base publishes the base, then refits each garment at once)
		var v := int(state.get("version", 0))
		if v > 0 and v != version:
			version = v
			_load(String(state.get("dir", "")))
		_report()

	func _place_camera() -> void:
		var center := Vector3(0.0, FOCUS_HEIGHT_M, 0.0)
		var height := _view_height
		if focus >= 0 and focus < figures.size():
			center = figures[focus].global_position + Vector3.UP * aim
			height = FOCUS_SIZE_M
		_camera.size = height / zoom
		_camera.basis = Basis.from_euler(Vector3(-deg_to_rad(PITCH_DEG), AZIMUTH_RAD, 0.0))
		_camera.position = center + _camera.basis.z * CAMERA_DISTANCE_M

	func _gui_input(event: InputEvent) -> void:
		var mb := event as InputEventMouseButton
		if mb != null:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				_dragging = mb.pressed
			elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
				zoom = minf(zoom * 1.1, 8.0)
			elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				zoom = maxf(zoom / 1.1, 0.5)
			accept_event()
		var mm := event as InputEventMouseMotion
		if mm != null and _dragging:
			yaw += mm.relative.x * DRAG_RAD_PER_PX
			accept_event()

	func _unhandled_key_input(event: InputEvent) -> void:
		var key := event as InputEventKey
		if key == null or not key.pressed or key.echo:
			return
		var k := key.keycode
		if k >= KEY_1 and k < KEY_1 + POSES.size():
			pose = k - KEY_1
			_apply_pose()
		elif k == KEY_SPACE:
			paused = not paused
			for fig in figures:
				if paused:
					fig.player.pause()
				elif not String(POSES[pose][1]).is_empty():
					fig.player.play()
		elif k == KEY_COMMA or k == KEY_PERIOD:
			_step(STEP_S if k == KEY_PERIOD else -STEP_S)
		elif k == KEY_B:
			yaw += PI
		elif k == KEY_R:
			yaw = 0.0
		elif k == KEY_O and slice != null:
			_next_outfit()
		elif k == KEY_G:
			focus = (focus + 1) % FAMILIES.size()
		elif k == KEY_F:
			focus = FAMILIES.size() - 1 if focus <= 0 else focus - 1
		elif k == KEY_ESCAPE:
			focus = -1
		elif k == KEY_H:
			show_report = not show_report
			_hud.visible = show_report
		elif k == KEY_L:
			full_log = not full_log
		elif k == KEY_C and slice != null:
			color_shift = (color_shift + 1) % 12
			_rebuild()
		_report()

	func _step(dt: float) -> void:
		for fig in figures:
			if fig.player.current_animation.is_empty():
				continue
			var at := fig.player.current_animation_position + dt
			fig.player.seek(fposmod(at, fig.player.current_animation_length), true)

	## Cycles the outfits, those holding the garment just converted first.
	func _next_outfit() -> void:
		var order: Array = []
		for o in state.get("outfits", []):
			order.append(String(o))
		var rest: Array = slice.index["outfits"].keys()
		rest.sort()
		for o in rest:
			if String(o) not in order:
				order.append(String(o))
		outfit = String(order[(order.find(outfit) + 1) % order.size()])
		_rebuild()

	func _report() -> void:
		var lines := PackedStringArray()
		var status := String(state.get("status", "static" if live.is_empty() else "waiting"))
		var colors := {"ready": "#9be37c", "converting": "#ffd36b", "error": OVER}
		var color := String(colors.get(status, "#dddddd"))
		var source := "v%d" % version
		if live.is_empty():
			source = data if not data.is_empty() else "installed assets"
		var head := "[b]Garment preview[/b]   slice %s  [color=%s]%s[/color]" % [source, color, status]
		if not live.is_empty():
			head += "  %.1f s" % float(state.get("seconds", 0.0))
		head += "   outfit [b]%s[/b]   pose %s" % [outfit, POSES[pose][0]]
		head += "%s   built in %d ms" % ["  (paused)" if paused else "", int(_built_ms)]
		head += "   colors %s" % ("default" if color_shift == 0 else "varied %d" % color_shift)
		lines.append(head)
		var changed: Array = state.get("changed", [])
		if not changed.is_empty():
			lines.append("changed: %s" % ", ".join(PackedStringArray(changed)))
		# the watcher's summary, or its whole log (L); an error always shows the log
		var log: Array = state.get("summary", [])
		if full_log or status == "error" or log.is_empty():
			log = state.get("log", [])
		for i in range(maxi(0, log.size() - LOG_LINES), log.size()):
			var line := String(log[i])
			if not line.strip_edges().is_empty():
				lines.append("[color=#c8c8c8]%s[/color]" % line.replace("[", "[lb]"))
		_qa_lines(lines)
		lines.append(
			(
				"[color=#9a9a9a]1-6 pose  space pause  ,/. step  Q/E drag turn  B back  R face"
				+ "  O outfit  C colors  F/G focus  Esc lineup  wheel zoom  H report  L log[/color]"
			)
		)
		_hud.text = "\n".join(lines)

	func _qa_lines(lines: PackedStringArray) -> void:
		var qa: Variant = state.get("qa")
		if not qa is Dictionary:
			return
		if qa.get("running", false):
			lines.append(
				"QA: running on %s" % ", ".join(PackedStringArray(state.get("outfits", [])))
			)
			return
		if qa.get("failed", false):
			lines.append("[color=#ff8a80]QA: the tool ended without a report (watch.log)[/color]")
			return
		var budget: Dictionary = qa.get("budget", {})
		var over: Array = qa.get("over", [])
		lines.append(
			(
				"QA (poke through hole cm2 per pose; budget %d/%d/%d): %s"
				% [
					int(budget.get("poke", 0)),
					int(budget.get("through", 0)),
					int(budget.get("hole", 0)),
					(
						"passed"
						if over.is_empty()
						else "[color=%s]over in %d places[/color]" % [OVER, over.size()]
					)
				]
			)
		)
		var keys := ["poke", "through", "hole"]
		for row in qa.get("rows", []):
			if String(row["outfit"]) != outfit:
				continue
			var cells := PackedStringArray()
			for p in QA_POSES:
				if not row["poses"].has(p):
					continue
				var v: Array = row["poses"][p]
				var parts := PackedStringArray()
				for k in 3:
					var s := "%2d" % int(v[k])
					if int(v[k]) > int(budget.get(keys[k], 1 << 30)):
						s = "[color=%s]%s[/color]" % [OVER, s]
					parts.append(s)
				cells.append("%s %s" % [String(p).left(5), " ".join(parts)])
			lines.append("  %-9s %s" % [String(row["family"]), " | ".join(cells)])
