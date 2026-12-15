extends RefCounted

## Spike probe, a one-off comparison: five ways to give the table view atmosphere, each a
## switchable set of Environment overrides, a screen pass or a few nodes, so one render job can
## show today's look against each on the same map. Not game code; nothing here merges.
##
## A Rig node in the world viewport holds the switched-on directions and re-applies their
## Environment overrides every frame (after the painter's own writes), restoring what it changed
## on the next switch:
##   air     the game's air pass (PainterAir: valley air and far darks); proofs dbgair (the
##           valley amount) and dbgairdist (the far darks' distance).
##   valley_probe  Godot's height fog alone (density 0).
##   bands   a full-screen pass keyed on view depth: far planes lighter, cooler, softer.
##   body   glow on bright highlights, the darks lifted toward the sky, a warm wash sunward.
##   agx     the AgX tonemap at an exposure matched to today's mean luminance (luma match).
##   life    drifting sunlit motes and low mist ribbons over the low ground, on the rig's clock.
##   vol     Godot's volumetric fog with sun scattering, plus fog volumes over the low ground.
##
## Actions (step "action"):
##   sun {hour}              the level's sun at that hour; the switched directions are kept
##   set {dirs: [...]}       switch to these directions ([] is today's look); any mix
##   luma {ref, match}       mean linear luminance of the window: ref stores it, match scales
##                           the AgX exposure toward the stored value, else logs the change
##   film {frames, dir, fps} the window as JPG frames, the rig's clock stepped 1/fps per frame
##   sheet {dir, names, cols, file, w, h}  a contact sheet of captures, row by row
##   report                  what the rig holds

const SCREEN_SHADER := "res://tools/render_jobs/probes/atmo/atmo_screen.gdshader"
const MOTE_SHADER := "res://tools/render_jobs/probes/atmo/atmo_mote.gdshader"
const MIST_SHADER := "res://tools/render_jobs/probes/atmo/atmo_mist.gdshader"
const RIG_NAME := "AtmoRig"

static var _ref_luma := -1.0
static var _ref_img: Image = null


## Runs one action; returns the line the job logs.
static func run(base: Node, step: Dictionary) -> String:
	var action := String(step.get("action", "report"))
	match action:
		"sun":
			return _sun(base, float(step.get("hour", 15.0)))
		"set":
			var rig := _rig(base)
			if rig == null:
				return "no map"
			var raw: Variant = step.get("dirs", [])
			var dirs: Array = []
			if raw is String:
				for part in String(raw).split("+", false):
					if part != "none":
						dirs.append(part)
			else:
				dirs = Array(raw)
			# The air is the game's own (PainterScene, PainterAir): "air" switches it on; its
			# proofs are "dbgair" (the valley amount) and "dbgairdist" (the far darks' distance).
			# "airA", "airB", "airC" switch it on in PainterAir.mode 1, 2, 3, "airBC" in mode 4
			# (B and C together); the step's "strength" sets PainterAir.strength (1 if absent).
			var proof := 1 if dirs.has("dbgair") else (2 if dirs.has("dbgairdist") else 0)
			var look := ["air", "airA", "airB", "airC", "airBC"].find(
				dirs.filter(func(d: Variant) -> bool: return String(d).begins_with("air")).front()
				if dirs.any(func(d: Variant) -> bool: return String(d).begins_with("air"))
				else ""
			)
			_manager(base).apply_render_style()
			_life_main(_painted_life(_manager(base)), dirs.has("main"))
			var painter: Object = _painted_scene(_manager(base))
			var air: Object = painter.get("air") if painter != null else null
			if air != null:
				air.set(&"debug", proof)
				air.set(&"mode", maxi(look, 0))
				air.set(&"strength", float(step.get("strength", 1.0)))
			var said := rig.switch(dirs, step)
			var life: Object = _painted_life(_manager(base))
			if is_instance_valid(life):
				said += (
					" | life: motes %d, water cells %d, ribbons %d, amounts %.2f/%.2f, shown %s"
					% [
						PainterLife.mote_count(life.get("bounds")),
						int(life.get("water_cells")),
						int(life.get("ribbons")),
						float(life.get("mote_amount")),
						float(life.get("mist_amount")),
						str(life.get("visible")),
					]
				)
			return said
		"hint":
			# The "Your first strokes" card survives hide_ui after new_map: dismiss it through its
			# own button's signal (never the mouse).
			var shut := 0
			for card in base.get_tree().root.find_children("*", "PanelContainer", true, false):
				if not card is AuthoringWelcome or not card.is_visible_in_tree():
					continue
				for button in card.find_children("*", "Button", true, false):
					(button as Button).pressed.emit()
					shut += 1
			return "hint: %d button(s) pressed" % shut
		"clock":
			# Pins the rig's clock and the game's life clock to one value (t), or frees both
			# (t < 0), so the probe's and the game's mist draw the same noise.
			var pinned := _rig(base)
			var t := float(step.get("t", -1.0))
			if pinned != null:
				pinned.auto_clock = t < 0.0
				if t >= 0.0:
					pinned.clock = t
			PainterLife.clock_override = t
			return "clock %s" % ("pinned %.2f" % t if t >= 0.0 else "free")
		"mistinfo":
			return _mist_info(base)
		"luma":
			return _luma(base, step)
		"film":
			return _film(base, step)
		"sheet":
			return _sheet(step)
		"measure":
			return _measure(step)
		"report":
			var found := _rig(base)
			return found.report() if found != null else "no map"
	return "unknown action %s" % action


# look-atmosphere-2: dir "main" puts main's life look (56379bf7) back on the game's PainterLife for
# an in-run main | branch film: the flat mist drawn at the water's priority (the tile seams) and the
# motes at 0.2 to 0.5 m. Without it, the branch's own values.
static func _life_main(life: Object, main: bool) -> void:
	if not is_instance_valid(life):
		return
	var mist: ShaderMaterial = life.get("_mist_material")
	var motes: ShaderMaterial = life.get("_mote_material")
	mist.render_priority = 0 if main else PainterLife.MIST_PRIORITY
	mist.set_shader_parameter(&"rise", 0.0 if main else PainterLife.EDGE_RISE)
	mist.set_shader_parameter(&"feather", 0.0 if main else PainterLife.EDGE_FEATHER)
	motes.set_shader_parameter(&"small", 0.2 if main else 0.11)
	motes.set_shader_parameter(&"large", 0.5 if main else 0.28)


static func _manager(base: Node) -> LevelEnvironmentManager:
	var ctrl: Object = base.get("_authoring_controller")
	if ctrl == null:
		return null
	return ctrl.get("_environment") as LevelEnvironmentManager


## The painted look's scene host (a PainterScene), null before the first Painted draw.
static func _painted_scene(manager: LevelEnvironmentManager) -> PainterScene:
	var look := manager.get_painter() as PaintedLook
	return look.scene if look != null else null


## The painted look's life in the air (a PainterLife), null until it is made and once it is freed.
static func _painted_life(manager: LevelEnvironmentManager) -> Object:
	var look := manager.get_painter() as PaintedLook
	return look.life if look != null and look.has_life() else null


static func _rig(base: Node) -> Rig:
	var gm: Object = base.get("_game_map")
	var manager := _manager(base)
	if gm == null or manager == null:
		return null
	var vp: SubViewport = gm.get("world_viewport")
	var rig := vp.get_node_or_null(RIG_NAME) as Rig
	if rig != null:
		return rig
	rig = Rig.new()
	rig.name = RIG_NAME
	var world_env: WorldEnvironment = manager.get("_world_environment")
	rig.env = world_env.environment
	rig.sun = manager.get("_sun_light")
	rig.painter = _painted_scene(manager)
	rig.camera = vp.get_camera_3d()
	vp.add_child(rig)
	return rig


static func _sun(base: Node, hour: float) -> String:
	var manager := _manager(base)
	if manager == null:
		return "no environment manager"
	var rig := _rig(base)
	var dirs: Array = rig.dirs.duplicate() if rig != null else []
	if rig != null:
		rig.clear()
	var settings := DefaultSun.settings_for_time(hour)
	manager.apply_sun_settings(settings)
	if rig != null and not dirs.is_empty():
		rig.switch(dirs, rig.params)
	var air := ""
	var painter: Object = _painted_scene(manager)
	if painter != null and not Dictionary(painter.get("applied")).is_empty():
		var applied: Dictionary = painter.get("applied")
		var sheet := PainterSheet.load_sheet(String(applied["sheet"]))
		var mood := String(applied["mood"])
		var el := float(applied["elevation"])
		var lch := PainterSheet.lch_of_color(PainterScene.valley_air_color(sheet, mood, el))
		air = (
			", valley air oklch(%.3f %.3f %.1f) amount %.3f (painter el %.1f, ground %s)"
			% [lch.x, lch.y, lch.z, PainterScene.valley_air_amount(sheet, mood, el), el,
				painter.get("ground")]
		)
	return "sun %.1f h: elevation %.1f, kept %s%s" % [hour, settings.elevation_degrees, dirs, air]


static func _window_luma(base: Node) -> Array:
	var img := base.get_tree().root.get_texture().get_image()
	img.resize(192, 108, Image.INTERPOLATE_BILINEAR)
	var total := 0.0
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y).srgb_to_linear()
			total += 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
	return [total / float(img.get_width() * img.get_height()), img]


static func _luma(base: Node, step: Dictionary) -> String:
	var got := _window_luma(base)
	var luma: float = got[0]
	var img: Image = got[1]
	if bool(step.get("ref", false)):
		_ref_luma = luma
		_ref_img = img
		return "luma ref %.4f" % luma
	var delta := 0.0
	if _ref_img != null:
		for y in img.get_height():
			for x in img.get_width():
				var a := img.get_pixel(x, y)
				var b := _ref_img.get_pixel(x, y)
				delta += (absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)) / 3.0
		delta = delta * 255.0 / float(img.get_width() * img.get_height())
	var line := "luma %.4f (ref %.4f), mean change %.1f levels" % [luma, _ref_luma, delta]
	if bool(step.get("match", false)) and _ref_luma > 0.0 and luma > 0.0:
		var rig := _rig(base)
		if rig != null:
			rig.exposure *= clampf(_ref_luma / luma, 0.5, 2.0)
			line += ", exposure now %.3f" % rig.exposure
	return line


static func _film(base: Node, step: Dictionary) -> String:
	var rig := _rig(base)
	if rig == null:
		return "no map"
	var dir := String(step.get("dir", ""))
	if dir == "":
		return "film needs a dir"
	DirAccess.make_dir_recursive_absolute(dir)
	var filmer := Filmer.new()
	filmer.rig = rig
	filmer.frames = int(step.get("frames", 240))
	filmer.fps = float(step.get("fps", 30.0))
	filmer.dir = dir
	filmer.orbit = float(step.get("orbit", 0.0))
	base.add_child(filmer)
	return "filming %d frames into %s" % [filmer.frames, dir]


# The mean OKLCH of one fixed set of pixels in each named capture of {dir}: the pixels of capture
# {mask} (below the top 15 %, every third) whose hue lies in {hue: [lo, hi]} at chroma {chroma}
# or more (the pond: blue in today's look; the greens). Logs per capture the mean lightness, the
# mean chroma and the hue of the mean OKLab a, b.
static func _measure(step: Dictionary) -> String:
	var dir := String(step["dir"])
	var mask := Image.load_from_file(ProjectSettings.globalize_path("%s/%s.png" % [dir, step["mask"]]))
	if mask == null or mask.is_empty():
		return "measure: no mask capture"
	var hue: Array = step.get("hue", [200.0, 270.0])
	var cmin := float(step.get("chroma", 0.05))
	# {rect: [x0, y0, x1, y1]} (shares of the frame) and {lmax} (the shade: lightness at or under
	# it in the mask capture) narrow the pixels to one fixed patch.
	var rect: Array = step.get("rect", [0.0, 0.15, 1.0, 1.0])
	var lmax := float(step.get("lmax", 2.0))
	var w := mask.get_width()
	var h := mask.get_height()
	var picked: Array[Vector2i] = []
	for y in range(int(h * float(rect[1])), int(h * float(rect[3])), 3):
		for x in range(int(w * float(rect[0])), int(w * float(rect[2])), 3):
			var lch := PainterSheet.lch_of_color(mask.get_pixel(x, y))
			if lch.x > lmax:
				continue
			if lch.y >= cmin and lch.z >= float(hue[0]) and lch.z <= float(hue[1]):
				picked.append(Vector2i(x, y))
	var out := "measure %s: %d px" % [String(step.get("label", "")), picked.size()]
	if picked.is_empty():
		return out
	for name: String in step["names"]:
		var img := Image.load_from_file(ProjectSettings.globalize_path("%s/%s.png" % [dir, name]))
		if img == null or img.is_empty() or img.get_width() != w:
			out += " | %s missing" % name
			continue
		var sum := Vector4.ZERO
		for at in picked:
			var lch := PainterSheet.lch_of_color(img.get_pixelv(at))
			var rad := deg_to_rad(lch.z)
			sum += Vector4(lch.x, lch.y, lch.y * cos(rad), lch.y * sin(rad))
		sum /= float(picked.size())
		var mean_hue := fposmod(rad_to_deg(atan2(sum.w, sum.z)), 360.0)
		out += " | %s L %.3f C %.4f h %.1f" % [name, sum.x, sum.y, mean_hue]
	return out


static func _sheet(step: Dictionary) -> String:
	var dir := String(step.get("dir", ""))
	var names: Array = step.get("names", [])
	var cols := int(step.get("cols", 2))
	var w := int(step.get("w", 1280))
	var h := int(step.get("h", 720))
	var file := String(step.get("file", ""))
	var rows := int(ceil(float(names.size()) / float(cols)))
	var sheet := Image.create(w * cols, h * rows, false, Image.FORMAT_RGB8)
	sheet.fill(Color(0.1, 0.1, 0.1))
	var missing: Array[String] = []
	for i in names.size():
		# "<name>@top": the top half's center at 2x (the far ground, where bands B acts).
		var shot := String(names[i])
		var top := shot.ends_with("@top")
		shot = shot.trim_suffix("@top")
		var img := Image.load_from_file(ProjectSettings.globalize_path("%s/%s.png" % [dir, shot]))
		if img == null or img.is_empty():
			missing.append(shot)
			continue
		if top:
			var size := img.get_size()
			img = img.get_region(Rect2i(size.x / 4, 0, size.x / 2, size.y / 2))
		elif step.has("crop"):
			# {crop: [x, y]}: a w x h region at true size from that pixel (a close look).
			var at: Array = step["crop"]
			img = img.get_region(Rect2i(int(at[0]), int(at[1]), w, h))
		img.convert(Image.FORMAT_RGB8)
		if img.get_width() != w or img.get_height() != h:
			img.resize(w, h, Image.INTERPOLATE_LANCZOS)
		sheet.blit_rect(img, Rect2i(0, 0, w, h), Vector2i((i % cols) * w, (i / cols) * h))
	DirAccess.make_dir_recursive_absolute(file.get_base_dir())
	var err := sheet.save_png(file)
	return "sheet %s (%dx%d) err %d missing %s" % [file, w * cols, h * rows, err, missing]


## Each ribbon's turn (radians), length and depth (its basis's x and z), noise phase and drift
## (custom r, g) and height in the game's [param game] and the probe's [param probe], one line per
## ribbon, then the first ribbon whose numbers differ (-1 for none).
static func _ribbon_rows(game: MultiMesh, probe: MultiMesh) -> Array[String]:
	var out: Array[String] = []
	var first := -1
	for i in mini(game.instance_count, probe.instance_count):
		var a := _ribbon_row(game, i)
		var b := _ribbon_row(probe, i)
		if first < 0 and a != b:
			first = i
		out.append("ribbon %d game %s | probe %s" % [i, a, b])
	out.append("first ribbon that differs: %d" % first)
	return out


static func _ribbon_row(mm: MultiMesh, i: int) -> String:
	var t := mm.get_instance_transform(i)
	var c := mm.get_instance_custom_data(i) if mm.use_custom_data else Color()
	return (
		"turn %.4f len %.3f depth %.3f phase %.4f drift %.4f y %.3f"
		% [
			atan2(-t.basis.x.z, t.basis.x.x),
			t.basis.x.length(),
			t.basis.z.length(),
			c.r,
			c.g,
			t.origin.y,
		]
	)


## How many of the game's ribbons [param game] match the probe's [param probe], transform and
## custom data alike, and the largest gap between two origins (meters).
static func _ribbon_match(game: MultiMesh, probe: MultiMesh) -> String:
	var same := 0
	var gap := 0.0
	var custom := game.use_custom_data and probe.use_custom_data
	for i in mini(game.instance_count, probe.instance_count):
		var a := game.get_instance_transform(i)
		var b := probe.get_instance_transform(i)
		gap = maxf(gap, a.origin.distance_to(b.origin))
		var data_same := (
			not custom
			or game.get_instance_custom_data(i).is_equal_approx(probe.get_instance_custom_data(i))
		)
		if a.is_equal_approx(b) and data_same:
			same += 1
	return (
		"game vs probe ribbons: %d of %d/%d the same (custom data %s), largest origin gap %.5f m"
		% [same, game.instance_count, probe.instance_count, str(custom), gap]
	)


## Where the game's and the probe's mist ribbons sit against the water's surface
## (PainterLife.water_boxes(), the zones' tops) and how the mist and the water draw (render
## priority, the shader's render_mode, the drawn water's height).
static func _mist_info(base: Node) -> String:
	var lines: Array[String] = []
	var root := base.get_tree().current_scene
	var boxes := PainterLife.water_boxes(root)
	var found: Array[MultiMeshInstance3D] = []
	var life: Object = _painted_life(_manager(base))
	if is_instance_valid(life) and life.get("_mist") is MultiMeshInstance3D:
		found.append(life.get("_mist"))
	var rig := _rig(base)
	if rig != null:
		for node in rig.get_children():
			# QuadMesh is a PlaneMesh too (the probe's motes): only the ribbons' plain PlaneMesh.
			var mesh: Mesh = (
				(node as MultiMeshInstance3D).multimesh.mesh if node is MultiMeshInstance3D else null
			)
			if mesh is PlaneMesh and not mesh is QuadMesh:
				found.append(node)
	for node in found:
		lines.append(_ribbon_line(node, boxes))
	if is_instance_valid(life):
		lines.append("life bounds %s" % str(life.get("bounds")))
		if found.size() >= 2:
			lines.append(_ribbon_match(found[0].multimesh, found[1].multimesh))
			lines.append_array(_ribbon_rows(found[0].multimesh, found[1].multimesh))
	var seen := {}
	for item in root.find_children("*", "GeometryInstance3D", true, false):
		var geo := item as GeometryInstance3D
		var mat := geo.material_override as ShaderMaterial
		if mat == null and geo is MeshInstance3D and (geo as MeshInstance3D).mesh != null:
			var mesh := (geo as MeshInstance3D).mesh
			if mesh.get_surface_count() > 0:
				mat = mesh.surface_get_material(0) as ShaderMaterial
		if mat == null or mat.shader == null:
			continue
		var path := mat.shader.resource_path
		if seen.has(path) or not (path.contains("water") or path.contains("mist")):
			continue
		seen[path] = true
		var box := geo.global_transform * geo.get_aabb()
		var mode := ""
		for code_line in mat.shader.code.split("\n"):
			if code_line.begins_with("render_mode"):
				mode = code_line.strip_edges()
		lines.append(
			(
				"%s on %s: prio %d, y %.2f..%.2f, %s"
				% [path.get_file(), geo.name, mat.render_priority, box.position.y, box.end.y, mode]
			)
		)
	# The job log cuts a long line; the whole report goes to stdout too.
	for line in lines:
		print("MISTINFO ", line)
	return " || ".join(lines)


static func _ribbon_line(node: MultiMeshInstance3D, boxes: Array[AABB]) -> String:
	var mm := node.multimesh
	var over: Array[String] = []
	var firsts: Array[String] = []
	var lo := INF
	var hi := -INF
	for i in mm.instance_count:
		var at := node.global_transform * mm.get_instance_transform(i).origin
		lo = minf(lo, at.y)
		hi = maxf(hi, at.y)
		if i < 3:
			firsts.append("(%.2f, %.2f, %.2f)" % [at.x, at.y, at.z])
		for box in boxes:
			var inside := at.x >= box.position.x and at.x <= box.end.x
			if inside and at.z >= box.position.z and at.z <= box.end.z:
				over.append("%+.2f" % (at.y - box.end.y))
				break
	var mat := node.material_override as ShaderMaterial
	var game := mat.shader.resource_path.contains("painter")
	return (
		(
			"%s: %d ribbons y %.2f..%.2f, first %s, over water (y - surface) %s, color %s, "
			+ "opacity %s, clock %s, prio %d, cull %.0f, at %s, shown %s"
		)
		% [
			mat.shader.resource_path.get_file(),
			mm.instance_count,
			lo,
			hi,
			" ".join(firsts),
			" ".join(over),
			str(mat.get_shader_parameter(&"mist_color")),
			str(mat.get_shader_parameter(&"amount" if game else &"opacity")),
			str(mat.get_shader_parameter(&"clock")),
			mat.render_priority,
			node.extra_cull_margin,
			str(node.global_position),
			str(node.is_visible_in_tree()),
		]
	)


## Holds the switched-on directions and re-applies them every frame.
class Rig:
	extends Node

	var env: Environment
	var sun: DirectionalLight3D
	var camera: Camera3D
	var painter: Object
	var dirs: Array = []
	var params: Dictionary = {}
	var clock := 0.0
	var auto_clock := true
	var exposure := 1.0
	var near_d := 10.0
	var far_d := 40.0
	var ground: Dictionary = {}
	var _saved: Dictionary = {}
	var _nodes: Array[Node] = []
	var _screen: ShaderMaterial = null
	var _motes: ShaderMaterial = null
	var _mist: ShaderMaterial = null

	func _init() -> void:
		process_priority = 1000

	func _process(delta: float) -> void:
		if auto_clock:
			clock += delta
		apply()

	## Clears the last switch, then switches on [param next] (direction names).
	func switch(next: Array, step: Dictionary) -> String:
		clear()
		dirs = next.duplicate()
		params = step.duplicate()
		if ground.is_empty():
			ground = _sample_ground(float(step.get("half", 44.0)))
		if "bands" in dirs or "body" in dirs:
			_screen = ShaderMaterial.new()
			_screen.shader = load(SCREEN_SHADER)
			var quad := MeshInstance3D.new()
			var mesh := QuadMesh.new()
			mesh.size = Vector2(2.0, 2.0)
			quad.mesh = mesh
			quad.material_override = _screen
			quad.extra_cull_margin = 16384.0
			quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_add(quad)
		if "life" in dirs:
			_build_life()
		if "vol" in dirs:
			_build_volumes()
		apply()
		return report()

	## Puts back every Environment property the rig changed and frees its nodes.
	func clear() -> void:
		for key: String in _saved:
			env.set(key, _saved[key])
		_saved = {}
		for node in _nodes:
			if is_instance_valid(node):
				node.queue_free()
		_nodes = []
		_screen = null
		_motes = null
		_mist = null
		dirs = []

	func report() -> String:
		var cam := "none"
		if camera != null:
			var ortho := camera.projection == Camera3D.PROJECTION_ORTHOGONAL
			cam = "%s size %.2f fov %.1f" % ["ortho" if ortho else "persp", camera.size, camera.fov]
		return (
			"atmo %s: ground p05 %.2f p50 %.2f p95 %.2f, depth %.1f..%.1f, exposure %.3f, cam %s"
			% [
				dirs,
				float(ground.get("p05", 0.0)),
				float(ground.get("p50", 0.0)),
				float(ground.get("p95", 0.0)),
				near_d,
				far_d,
				exposure,
				cam
			]
		)

	## Writes this frame's overrides from the painter's current tones.
	func apply() -> void:
		if env == null or dirs.is_empty():
			return
		var tones: Dictionary = {}
		if painter != null:
			tones = Dictionary(painter.get("applied")).get("tones", {})
		var sky: Color = tones.get("sky", Color(0.55, 0.7, 0.95))
		var horizon: Color = tones.get("horizon", Color(0.8, 0.86, 0.95))
		var haze: Color = tones.get("haze", horizon)
		var sun_tone: Color = tones.get("sun", Color(1.0, 0.9, 0.75))
		_update_depths()
		if "valley_probe" in dirs:
			_valley(haze, sky)
		if "body" in dirs:
			_put("glow_enabled", true)
			_put("glow_intensity", float(params.get("glow", 0.5)))
			_put("glow_strength", 1.0)
			_put("glow_bloom", 0.0)
			_put("glow_blend_mode", Environment.GLOW_BLEND_MODE_SCREEN)
			_put("glow_hdr_threshold", float(params.get("glow_threshold", 0.62)))
			_put("glow_hdr_scale", 1.5)
			for level in 7:
				var weights := [0.0, 0.0, 0.6, 1.0, 0.8, 0.0, 0.0]
				_put("glow_levels/%d" % (level + 1), weights[level])
		if "agx" in dirs:
			_put("tonemap_mode", Environment.TONE_MAPPER_AGX)
			_put("tonemap_exposure", exposure)
		if "vol" in dirs:
			_put("volumetric_fog_enabled", true)
			_put("volumetric_fog_density", float(params.get("vol_density", 0.006)))
			_put("volumetric_fog_albedo", haze.lerp(Color.WHITE, 0.4))
			_put("volumetric_fog_emission", Color.BLACK)
			_put("volumetric_fog_anisotropy", float(params.get("vol_aniso", 0.6)))
			_put("volumetric_fog_length", far_d + 40.0)
			_put("volumetric_fog_detail_spread", 2.0)
			# Ambient injection at 0.2 only darkens the board: the sun scatters little toward a
			# camera looking down and away from it, so the air needs the sky's light injected.
			_put("volumetric_fog_ambient_inject", float(params.get("vol_ambient", 1.0)))
			_put("volumetric_fog_emission", haze * float(params.get("vol_glow", 0.03)))
			_put("volumetric_fog_sky_affect", 0.0)
		if _screen != null:
			_screen_uniforms(sky, horizon, sun_tone)
		if _motes != null:
			_motes.set_shader_parameter(&"clock", clock)
			_motes.set_shader_parameter(&"mote_color", sun_tone.lerp(Color.WHITE, 0.35))
		if _mist != null:
			_mist.set_shader_parameter(&"clock", clock)
			_mist.set_shader_parameter(&"mist_color", haze.lerp(Color.WHITE, 0.55))
			_mist.set_shader_parameter(&"opacity", float(params.get("mist", 0.5)))

	func _valley(haze: Color, sky: Color) -> void:
		var lo := float(ground.get("p05", 0.0))
		var hi := float(ground.get("p95", 1.0))
		var top := lerpf(lo, hi, float(params.get("valley_top", 0.5)))
		var amount := float(params.get("valley_amount", 0.55))
		var falloff := -log(1.0 - amount) / maxf(top - lo, 0.5)
		_put("fog_enabled", true)
		_put("fog_mode", Environment.FOG_MODE_EXPONENTIAL)
		_put("fog_density", float(params.get("valley_density", 0.0)))
		_put("fog_height", top)
		_put("fog_height_density", falloff)
		_put("fog_sky_affect", 0.0)
		_put("fog_sun_scatter", 0.0)
		_put("fog_aerial_perspective", 0.0)
		_put("fog_light_energy", 1.0)
		# Lighter and nearer the sky than blend factors of 0.3 and 0.2, which read gray-teal.
		_put("fog_light_color", haze.lerp(sky, 0.4).lerp(Color.WHITE, 0.35))

	func _screen_uniforms(sky: Color, horizon: Color, sun_tone: Color) -> void:
		var bands := "bands" in dirs
		var body := "body" in dirs
		_screen.set_shader_parameter(&"near_d", near_d)
		_screen.set_shader_parameter(&"far_d", far_d)
		# Quiet bands: toward the sky's hue at the horizon's lightness, chroma kept at the sky's
		# or more (a pale air at 0.45 grays the top of the frame).
		var sky_lch := PainterSheet.lch_of_color(sky)
		var horizon_lch := PainterSheet.lch_of_color(horizon)
		var air_lch := Vector3(horizon_lch.x, maxf(sky_lch.y, 0.08), sky_lch.z)
		_screen.set_shader_parameter(&"air_color", PainterSheet.color_of_lch(air_lch))
		_screen.set_shader_parameter(&"air_amount", float(params.get("air", 0.15)) if bands else 0.0)
		_screen.set_shader_parameter(&"air_desat", 0.35)
		_screen.set_shader_parameter(&"air_soften", 0.5 if bands else 0.0)
		_screen.set_shader_parameter(&"lift_color", sky)
		_screen.set_shader_parameter(&"lift_amount", float(params.get("lift", 0.1)) if body else 0.0)
		_screen.set_shader_parameter(&"warm_color", sun_tone.lerp(Color.WHITE, 0.2))
		_screen.set_shader_parameter(&"warm_amount", float(params.get("warm", 0.14)) if body else 0.0)
		var to_sun := sun.global_basis.z if sun != null else Vector3.UP
		var local := camera.global_basis.inverse() * to_sun
		var screen_dir := Vector2(local.x, local.y)
		screen_dir = screen_dir.normalized() if screen_dir.length() > 0.01 else Vector2.RIGHT
		_screen.set_shader_parameter(&"sun_screen", screen_dir)

	func _put(key: String, value: Variant) -> void:
		if not _saved.has(key):
			_saved[key] = env.get(key)
		env.set(key, value)

	func _add(node: Node) -> void:
		add_child(node)
		_nodes.append(node)

	# The ground's view depth down the center column of the screen: the nearest and furthest hit.
	func _update_depths() -> void:
		if camera == null:
			return
		var size := camera.get_viewport().get_visible_rect().size
		var space := camera.get_world_3d().direct_space_state
		var lo := INF
		var hi := -INF
		for i in 9:
			var at := Vector2(size.x * 0.5, size.y * (0.97 - 0.94 * float(i) / 8.0))
			var from := camera.project_ray_origin(at)
			var to := from + camera.project_ray_normal(at) * 4000.0
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1))
			if hit.is_empty():
				continue
			var d := (Vector3(hit["position"]) - camera.global_position).dot(
				-camera.global_basis.z
			)
			lo = minf(lo, d)
			hi = maxf(hi, d)
		if lo == INF:
			return
		near_d = lo
		far_d = maxf(hi, lo + 4.0)

	func _sample_ground(half: float) -> Dictionary:
		var space := camera.get_world_3d().direct_space_state
		var points: Array[Vector3] = []
		var n := 28
		for iz in n:
			for ix in n:
				var x := lerpf(-half, half, (float(ix) + 0.5) / float(n))
				var z := lerpf(-half, half, (float(iz) + 0.5) / float(n))
				var query := PhysicsRayQueryParameters3D.create(
					Vector3(x, 400.0, z), Vector3(x, -400.0, z), 1
				)
				var hit := space.intersect_ray(query)
				if not hit.is_empty():
					points.append(Vector3(hit["position"]))
		if points.is_empty():
			return {"p05": 0.0, "p50": 0.0, "p95": 1.0, "lows": [], "half": half}
		points.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.y < b.y)
		var count := points.size()
		return {
			"p05": points[int(count * 0.05)].y,
			"p50": points[int(count * 0.5)].y,
			"p95": points[mini(int(count * 0.95), count - 1)].y,
			"lows": points.slice(0, mini(40, count)),
			"half": half,
		}

	func _ground_y(x: float, z: float) -> float:
		var space := camera.get_world_3d().direct_space_state
		var query := PhysicsRayQueryParameters3D.create(
			Vector3(x, 400.0, z), Vector3(x, -400.0, z), 1
		)
		var hit := space.intersect_ray(query)
		return Vector3(hit["position"]).y if not hit.is_empty() else float(ground.get("p50", 0.0))

	func _build_life() -> void:
		var half := float(ground.get("half", 44.0))
		var rng := RandomNumberGenerator.new()
		rng.seed = 7
		_motes = ShaderMaterial.new()
		_motes.shader = load(MOTE_SHADER)
		_motes.set_shader_parameter(&"box_min", Vector3(-half, 0.0, -half))
		_motes.set_shader_parameter(&"box_size", Vector3(half * 2.0, 0.0, half * 2.0))
		# 0.07 m motes are two pixels at half size: too small to read at table zoom.
		_motes.set_shader_parameter(&"size", float(params.get("mote_size", 0.13)))
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		var quad := QuadMesh.new()
		quad.size = Vector2(1.0, 1.0)
		mm.mesh = quad
		mm.instance_count = int(params.get("motes", 900))
		for i in mm.instance_count:
			var x := rng.randf_range(-half, half)
			var z := rng.randf_range(-half, half)
			var y := _ground_y(x, z) + rng.randf_range(0.3, 2.6)
			mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(x, y, z)))
			mm.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), rng.randf(), rng.randf()))
		_add(_multimesh(mm, _motes))
		_mist = ShaderMaterial.new()
		_mist.shader = load(MIST_SHADER)
		var lows: Array = ground.get("lows", [])
		var ribbons := MultiMesh.new()
		ribbons.transform_format = MultiMesh.TRANSFORM_3D
		ribbons.use_custom_data = true
		var plane := PlaneMesh.new()
		plane.size = Vector2(1.0, 1.0)
		ribbons.mesh = plane
		ribbons.instance_count = mini(lows.size(), 18)
		for i in ribbons.instance_count:
			var at: Vector3 = lows[i * lows.size() / maxi(ribbons.instance_count, 1)]
			var basis := Basis(Vector3.UP, rng.randf_range(-0.4, 0.4)).scaled(
				Vector3(rng.randf_range(7.0, 11.0), 1.0, rng.randf_range(2.2, 3.4))
			)
			# A ray from the riverbed would hang the ribbons under the water. A ray that also hits
			# areas finds the water's surface (its wading zone) where there is one.
			var space := camera.get_world_3d().direct_space_state
			var probe := PhysicsRayQueryParameters3D.create(
				at + Vector3(0.0, 4.0, 0.0), at - Vector3(0.0, 0.5, 0.0), 0xFFFFFFFF
			)
			probe.collide_with_areas = true
			var top := space.intersect_ray(probe)
			var surface := at.y
			if not top.is_empty():
				surface = clampf(Vector3(top["position"]).y, at.y, at.y + 3.0)
			var height := float(params.get("mist_height", 0.35))
			var origin := Vector3(at.x, surface + height, at.z)
			ribbons.set_instance_transform(i, Transform3D(basis, origin))
			ribbons.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), 0.0, 0.0))
		_add(_multimesh(ribbons, _mist))

	func _multimesh(mm: MultiMesh, material: ShaderMaterial) -> MultiMeshInstance3D:
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		node.material_override = material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.extra_cull_margin = 200.0
		return node

	func _build_volumes() -> void:
		var lo := float(ground.get("p05", 0.0))
		var hi := float(ground.get("p95", 1.0))
		var half := float(ground.get("half", 44.0))
		var valley := FogVolume.new()
		valley.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
		var top := lerpf(lo, hi, 0.5)
		valley.size = Vector3(half * 2.0, (top - lo) + 2.0, half * 2.0)
		valley.position = Vector3(0.0, (lo + top) * 0.5, 0.0)
		var material := FogMaterial.new()
		material.density = float(params.get("vol_valley", 0.05))
		material.albedo = Color(1.0, 0.97, 0.92)
		material.height_falloff = 0.6
		material.edge_fade = 0.4
		valley.material = material
		_add(valley)
		var lows: Array = ground.get("lows", [])
		for i in mini(lows.size(), 4):
			var at: Vector3 = lows[i * 10 % maxi(lows.size(), 1)]
			var pool := FogVolume.new()
			pool.shape = RenderingServer.FOG_VOLUME_SHAPE_ELLIPSOID
			pool.size = Vector3(16.0, 4.0, 16.0)
			pool.position = at + Vector3(0.0, 1.2, 0.0)
			var pool_material := FogMaterial.new()
			pool_material.density = float(params.get("vol_pool", 0.12))
			pool_material.albedo = Color(1.0, 1.0, 1.0)
			pool_material.edge_fade = 0.6
			pool.material = pool_material
			_add(pool)


## Writes the window as numbered JPG frames, stepping the rig's clock one frame each draw.
class Filmer:
	extends Node

	var rig: Rig
	var frames := 240
	var fps := 30.0
	var dir := ""
	var orbit := 0.0
	var _done := 0
	var _wind0 := 0.0

	# The game's life (PainterLife) and the wind step with the rig's clock, so the plants sway and
	# the motes drift at the film's own pace.
	func _ready() -> void:
		rig.auto_clock = false
		_wind0 = Wind.clock()
		PainterLife.clock_override = rig.clock
		RenderingServer.frame_post_draw.connect(_grab)

	func _grab() -> void:
		if not is_instance_valid(rig):
			_finish()
			return
		var img := get_tree().root.get_texture().get_image()
		img.resize(1280, 720, Image.INTERPOLATE_BILINEAR)
		img.save_jpg("%s/f_%04d.jpg" % [dir, _done], 0.93)
		_done += 1
		rig.clock += 1.0 / fps
		PainterLife.clock_override = rig.clock
		Wind.set_clock_override(_wind0 + float(_done) / fps)
		if _done >= frames:
			_finish()

	func _finish() -> void:
		if RenderingServer.frame_post_draw.is_connected(_grab):
			RenderingServer.frame_post_draw.disconnect(_grab)
		if is_instance_valid(rig):
			rig.auto_clock = true
		PainterLife.clock_override = -1.0
		queue_free()
