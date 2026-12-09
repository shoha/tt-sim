extends RefCounted
## The river test bed's film recorder (card river-testbed), a render-job `call` script. Each case of
## tools/river_testbed/cases/ is one job, run once per arm by run_suite.ps1, which sets two
## environment variables: RT_ARM ("off": TerraRiverProfile off, the 190 line; "on": the continuous
## river) and RT_FILMS (the folder the films go to, `user://` allowed).
##   arm                  sets TerraRiverProfile from RT_ARM (before new_map and again after it)
##   film_start {case}    films every frame into <RT_FILMS>/<arm>_<case>/f_NNNNN.jpg (1280 x 720)
##   film_stop            writes the film's logs (below) and reports frames, press and release
##   undo, redo           the authoring controller's undo or redo (Ctrl+Z / Ctrl+Y); the film counts
##                        BUSY_FRAMES frames after each as held, so the sheets and the release
##                        window take the history step in (card river-explore)
##   rebuild_check        the peer's view, headless: a fresh derive of the session's document (what
##                        a peer or a reload builds from the ops) against the live session's settled
##                        derive and the drawn water field; writes rebuild.txt beside the film
## Logs beside the frames, read by rt_measure.gd:
##   times.txt   "n usec pressed held" per frame
##   view.txt    "n pressed held" then the pen (pen x z count hit x z y), the painted field's
##               first fall (falls n ...) and the first drawn step (w weight steps n face ...),
##               as card river-sketch5's film
##   derive.txt  "ms total_usec floats" per held send (TerraWaterLive.frames, the derive's "total")
##   walk.bin    {"grid", "prims", "sends", "arm"}: the held sends as the derive saw them, for the
##               replay (the river audit's walk format, tests/fixtures/held_fall_walk.bin)


const BUSY_FRAMES := 6
const FIELD_KEYS: Array[String] = [
	"w", "ew", "depth", "energy", "steep", "shore", "lateral", "flow_u", "foot", "owner"
]


static func arm() -> String:
	return "on" if OS.get_environment("RT_ARM") == "on" else "off"


static func films_root() -> String:
	var root := OS.get_environment("RT_FILMS")
	if root == "":
		root = "user://render_jobs/river_testbed"
	return ProjectSettings.globalize_path(root)


class Film:
	extends Node
	var dir := ""
	var n := 0
	var brush: Object = null
	var live: Object = null
	var editor: Object = null
	var session: Object = null
	var times: PackedStringArray = []
	var views: PackedStringArray = []
	var stamps: Array[int] = []
	var flags: Array[int] = []
	var tasks: Array[int] = []
	var veiled: Array[CanvasLayer] = []
	var walk := {}
	var sends: Array = []
	var busy := 0

	func scan() -> void:
		veiled.clear()
		for node in get_tree().root.find_children("*", "CanvasLayer", true, false):
			if (node as CanvasLayer).layer == Constants.LAYER_INPUT_HINTS:
				veiled.append(node as CanvasLayer)

	## The walk's fixed part: the derive grid and every primitive but drawn rivers, as the film starts.
	func start_walk() -> void:
		for node in get_tree().root.find_children("TerraSession", "", true, false):
			session = node
		if session == null or session.get("doc") == null or session.get("terra") == null:
			return
		var prims: Array = []
		for p: Dictionary in session.get("terra").get("prims"):
			if int(p["kind"]) == TerraCore.RIVER_DRAWN or TerraDoc.is_muted(p):
				continue
			prims.append({"id": p["id"], "kind": p["kind"], "data": p["data"].duplicate()})
		walk = {
			"grid": TerraCore.grid_for(session.get("doc")),
			"prims": prims,
			"arm": OS.get_environment("RT_ARM"),
		}

	func _process(_delta: float) -> void:
		if n % 10 == 0:
			scan()
		for layer in veiled:
			if is_instance_valid(layer):
				layer.visible = false
		var now := Time.get_ticks_usec()
		var pressed := 1 if brush != null and bool(brush.get("pressed")) else 0
		var held := 0
		if live != null and (bool(live.call("is_drawing")) or bool(live.call("is_stroking"))):
			held = 1
		if busy > 0:
			pressed = 1
			held = 1
			busy -= 1
		if live != null:
			var sent: PackedFloat32Array = live.get("_sent")
			if not sent.is_empty() and (sends.is_empty() or sends[sends.size() - 1] != sent):
				sends.append(sent.duplicate())
		var img := get_viewport().get_texture().get_image()
		times.append("%d %d %d %d" % [n, now, pressed, held])
		views.append("%d %d %d %s" % [n, pressed, held, view_line()])
		stamps.append(now)
		flags.append(1 if pressed + held > 0 else 0)
		tasks.append(WorkerThreadPool.add_task(Film.save.bind(img, "%s/f_%05d.jpg" % [dir, n])))
		n += 1

	## The painted field's first fall and the first drawn step, then the pen.
	func view_line() -> String:
		var out := ""
		var fl := PackedFloat32Array()
		var face := " face none"
		for node in get_tree().root.find_children("TerraSession", "", true, false):
			var bridge: Object = node.get("bridge")
			var wv: WeakRef = bridge.get("_water_view") if bridge != null else null
			if wv != null and wv.get_ref() is PainterWaterField:
				var src: Object = (wv.get_ref() as PainterWaterField).source
				if src != null and src.get("_falls") != null:
					fl = src.get("_falls")
				if src != null:
					face = _face_log(src)
		out += _pen_log()
		if fl.size() < 7:
			out += " falls 0"
		else:
			out += (
				" falls %d facing %.2f bottom %.3f at %.2f %.2f"
				% [fl.size() / 7, rad_to_deg(atan2(fl[3], fl[2])), fl[5], fl[0], fl[1]]
			)
		return out + face

	func _pen_log() -> String:
		var wb: Object = brush.get("_water_mode") if brush != null else null
		if wb == null:
			return "pen - - 0"
		var pts: PackedVector2Array = wb.get("river")
		if pts.is_empty():
			return "pen - - 0"
		var p := pts[pts.size() - 1]
		var hit: Vector3 = brush.get("hit")
		if hit == Vector3.INF:
			hit = Vector3(INF, 0, INF)
		return "pen %.2f %.2f %d hit %.2f %.2f %.2f" % [p.x, p.y, pts.size(), hit.x, hit.z, hit.y]

	## The first drawn step of the first river that has one: its weight, lip and foot arcs.
	static func _face_log(src: Object) -> String:
		for r: Dictionary in src.get("rivers"):
			var steps: Array = r.get("steps", [])
			if steps.is_empty():
				continue
			var st: Vector4 = steps[0]
			var sw: PackedFloat32Array = r.get("step_w", PackedFloat32Array())
			return (
				" w %.3f steps %d face lip %.2f foot %.2f top %.2f bot %.2f"
				% [sw[0] if sw.size() > 0 else -1.0, steps.size(), st.x, st.y, st.z, st.w]
			)
		return " face none"

	static func save(img: Image, path: String) -> void:
		if img.get_width() != 1280:
			img.resize(1280, 720, Image.INTERPOLATE_BILINEAR)
		img.save_jpg(path, 0.92)

	func stop() -> String:
		set_process(false)
		for t in tasks:
			WorkerThreadPool.wait_for_task_completion(t)
		for layer in veiled:
			if is_instance_valid(layer):
				layer.visible = true
		var secs := 0.0
		if n > 1:
			secs = (stamps[n - 1] - stamps[0]) / 1e6
		var fps := (n - 1) / secs if secs > 0.0 else 30.0
		var press := flags.find(1)
		var release := flags.rfind(1) + 1 if press >= 0 else -1
		var der := PackedStringArray()
		if live != null:
			for f: Dictionary in live.get("frames"):
				var st: Dictionary = f.get("derive", {})
				var row := [int(f.get("ms", 0)), int(st.get("total", -1)), int(f.get("floats", 0))]
				der.append("%d %d %d" % row)
		for what in [
			["times.txt", times], ["view.txt", views], ["derive.txt", der], ["fps.txt", ["%.3f" % fps]]
		]:
			var f := FileAccess.open(dir + "/" + String(what[0]), FileAccess.WRITE)
			f.store_string("\n".join(what[1]) + "\n")
			f.close()
		if not walk.is_empty():
			walk["sends"] = sends
			var wf := FileAccess.open(dir + "/walk.bin", FileAccess.WRITE)
			wf.store_var(walk)
			wf.close()
		return (
			"film stopped, %d frames, %.2f s, fps %.2f, press frame %d, release frame %d, %d sends"
			% [n, secs, fps, press, release, sends.size()]
		)


## The peer's view (rebuild_check): a fresh derive of the session's document against the live
## session's settled derive (the derive's outputs) and the drawn field (the field's keys). Each
## line names what differs; "same" when nothing does.
static func rebuild_check(tree: SceneTree, label: String) -> String:
	var session: Node = null
	for node in tree.root.find_children("TerraSession", "", true, false):
		session = node
	if session == null:
		return "rebuild: no session"
	var settled: Object = session.call("settled_derive")
	if settled == null:
		return "rebuild: the session is not settled"
	var doc: MapDocument = session.get("doc")
	var fresh: Object = TerraCache.derive_for(session.get("terra"), doc)
	if fresh == null:
		return "rebuild: no library"
	var out := PackedStringArray()
	for what in ["doc_heights", "doc_water", "water_records", "falls"]:
		var a: Variant = settled.call(what)
		var b: Variant = fresh.call(what)
		out.append("%s %s" % [what, "same" if a == b else "DIFFERS " + _diff(a, b)])
	var built := TerraWaterField.build(fresh, doc)
	var wf: Object = null
	var bridge: Object = session.get("bridge")
	var wv: WeakRef = bridge.get("_water_view") if bridge != null else null
	if wv != null:
		wf = wv.get_ref()
	if wf != null:
		var field: Object = wf.get("field")
		for key in FIELD_KEYS:
			var a: Variant = field.get(key)
			var b: Variant = built.field.get(key)
			out.append("field %s %s" % [key, "same" if a == b else "DIFFERS " + _diff(a, b)])
	var path := films_root().path_join("rebuild_%s_%s.txt" % [arm(), label])
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("\n".join(out) + "\n")
	f.close()
	var bad := 0
	for line in out:
		bad += 1 if line.contains("DIFFERS") else 0
	return "rebuild: %d of %d differ; %s" % [bad, out.size(), "; ".join(out)]


## How two derive outputs differ: the count of differing entries and the largest difference.
static func _diff(a: Variant, b: Variant) -> String:
	if typeof(a) != typeof(b):
		return "(types %d %d)" % [typeof(a), typeof(b)]
	if a is PackedFloat32Array or a is PackedFloat64Array:
		if a.size() != b.size():
			return "(sizes %d %d)" % [a.size(), b.size()]
		var n := 0
		var worst := 0.0
		for i in a.size():
			var d := absf(float(a[i]) - float(b[i]))
			if d > 0.0 or (is_nan(a[i]) != is_nan(b[i])):
				n += 1
				worst = maxf(worst, d)
		return "(%d entries, max %.4f)" % [n, worst]
	if a is Array or a is PackedByteArray or a is PackedInt32Array:
		return "(sizes %d %d)" % [a.size(), b.size()]
	return "(values)"


static func run(base: Node, step: Dictionary) -> String:
	var tree := base.get_tree()
	var ctrl: Variant = base.get("_authoring_controller")
	match String(step.get("action", "")):
		"arm":
			TerraRiverProfile.set_enabled(arm() == "on")
			return "river testbed arm %s, profile %s" % [arm(), TerraRiverProfile.enabled()]
		"film_start":
			var film := Film.new()
			film.name = "RiverTestbedFilm"
			film.dir = films_root().path_join("%s_%s" % [arm(), String(step.get("case", "x"))])
			DirAccess.make_dir_recursive_absolute(film.dir)
			for old in DirAccess.get_files_at(film.dir):
				DirAccess.remove_absolute(film.dir.path_join(old))
			film.process_priority = 1000
			if ctrl != null:
				film.brush = ctrl.brush
				film.editor = ctrl.editor
				if ctrl.editor != null and ctrl.editor.terra != null:
					film.live = ctrl.editor.terra.water_live
			tree.root.add_child(film)
			film.scan()
			film.start_walk()
			return "film to %s" % film.dir
		"undo", "redo":
			if ctrl == null:
				return "no authoring controller"
			ctrl.call(String(step.action))
			var film := tree.root.get_node_or_null("RiverTestbedFilm")
			if film != null:
				film.set("busy", BUSY_FRAMES)
			return "%s ran" % String(step.action)
		"rebuild_check":
			return rebuild_check(tree, String(step.get("case", "x")))
		"film_stop":
			var film := tree.root.get_node_or_null("RiverTestbedFilm")
			if film == null:
				return "no film"
			var said: String = film.call("stop")
			tree.root.remove_child(film)
			film.queue_free()
			return said
	return "unknown action"
