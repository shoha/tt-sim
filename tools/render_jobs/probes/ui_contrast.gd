extends RefCounted

## Render-job probe (`call` op): the contrast of the UI mix's primitives, read from the window's
## own pixels (plan 2026-11-30-ui-mix-build card 2; the port of the Table mock's measure,
## mid_mix_check.gd and table_measure.gd). A regression probe: jobs/ui_primitives_look.json runs it
## over the gallery (probes/ui_gallery.gd) on the sheet, the parchment and two wood tones.
##
## Model. While a page is built, each control registers what it shows: `fg`, the part that says
## what the control is or what state it is in, and `bg`, what is behind that part (both callables
## that return a canvas rect when measured, so a control a container has not sized yet is read at
## its laid-out size). measure() reads the last drawn frame and, per entry, the WCAG luminance of
## every pixel of `fg` against the median of `bg`:
## - `peak`: the pixel farthest from the background (a rim or a ring probed with a strip across
##   its edge: the mock's `darkest`, round 10b).
## - `top`: the inked pixel a tenth of the way from the farthest (text: the glyphs' cores, not
##   their anti-aliased edges nor the label's empty room).
## - `stroke`: the median of the inked pixels (those past a fifth of the peak's distance).
## - `solid`: the farthest mean of a 2x2 block, which a hairline (or an aliased glyph whose pixels
##   hit or miss) cannot reach and a stroke of two pixels does (round 2: the 20 px rail glyphs'
##   `stroke` read 12.7:1 while they looked broken).
## - `fill`: the median of the whole rect (a switch's or a slider's track body).
## - `mass`: the mean HSV value of the rect (a pebble's weight over the board), no ratio.
## Each kind is judged on its own measure: text on `top` (4.5:1), rim and ring on `peak` (3:1),
## icon on `solid` (3:1), track on `fill` (3:1); an `edge` (a filled pebble's hairline rim,
## whose boundary is its fill) and a part registered unjudged are written as "info". `action`:
## - `clear`: forget every entry (a gallery page does this before it registers its own).
## - `reset` (`dir`): delete `<dir>/contrast.txt` and `<dir>/align.txt` (a run's first step).
## - `measure` (`tag`, `dir`): append one line per entry to `<dir>/contrast.txt`; return the
##   count, the failures and the three worst ratios for the job log.

## `ring45`: a pick's ink ring held to the words' bar (the picked swatch's, ui-mix-build r4).
const TARGETS := {"text": 4.5, "rim": 3.0, "ring": 3.0, "ring45": 4.5, "icon": 3.0, "track": 3.0}
const FILE := "contrast.txt"

## {name, kind, fg: Callable, bg: Callable, owner: Control} per registered part.
static var entries: Array = []


static func run(base: Node, step: Dictionary) -> String:
	match String(step.get("action", "measure")):
		"clear":
			entries.clear()
			return "contrast entries cleared"
		"reset":
			# A fresh run's files: this probe's and ui_align.gd's lines are appended per page.
			var dir := String(step.get("dir", ""))
			for file in [FILE, "align.txt"]:
				if not dir.is_empty() and FileAccess.file_exists(dir.path_join(file)):
					DirAccess.remove_absolute(dir.path_join(file))
			return "contrast and align files reset in %s" % dir
		"measure":
			return measure(base, String(step.get("tag", "")), String(step.get("dir", "")))
	return "unknown action %s" % step.get("action", "")


## Registers a part of `owner` of `kind` ("text", "rim", "ring", "icon", "track", "edge" or
## "mass"): `fg` and `bg` return canvas rects (bg is ignored for a mass). With `judged` false the
## part is measured and written but held to no target (a disabled control, a pebble's edge, a
## track on a surface it never sits on).
static func add(
	owner: Control, name: String, kind: String, fg: Callable, bg: Callable, judged := true
) -> void:
	# Words are held to 4.5:1 on every ground in every state (round 4, ruling 1): a text row is
	# never info.
	var held := judged or kind == "text"
	entries.append({"name": name, "kind": kind, "fg": fg, "bg": bg, "owner": owner, "judged": held})


## `rect` in `control`'s local px, as a canvas rect.
static func local(control: Control, rect: Rect2) -> Rect2:
	return Rect2(control.get_global_position() + rect.position, rect.size)


static func measure(base: Node, tag: String, dir: String) -> String:
	var img := base.get_viewport().get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	var k := Vector2(img.get_size()) / base.get_viewport().get_visible_rect().size
	var lines := PackedStringArray()
	var scored: Array = []
	var fails := 0
	for e: Dictionary in entries:
		# A part whose owner was freed (a screen rebuilt since it registered: the title's cards, the
		# Settings sheet's pages) is skipped before the cast, since casting a freed object is an
		# error that ended the whole measure (card ui-type-digits).
		var held: Variant = e["owner"]
		if not is_instance_valid(held):
			continue
		var owner := held as Control
		if owner == null or not owner.is_visible_in_tree() or _faded(owner):
			continue
		var fr := _px((e["fg"] as Callable).call(), k)
		if String(e["kind"]) == "mass":
			var v := _mean_v(img, fr)
			lines.append("%s | mass | %s | V %.3f" % [tag, e["name"], v])
			continue
		var bg := _median(_lums(img, _px((e["bg"] as Callable).call(), k)))
		var lums := _lums(img, fr)
		if bg < 0.0 or lums.is_empty():
			lines.append("%s | %s | %s | no pixels" % [tag, e["kind"], e["name"]])
			continue
		var m := _measures(lums, bg)
		m["solid"] = ratio(_box_peak(img, fr, bg), bg)
		var kind := String(e["kind"])
		var judged: float = m[_judged_by(kind)]
		var target: float = TARGETS.get(kind, 3.0)
		var verdict := "info"
		if bool(e.get("judged", true)) and TARGETS.has(kind):
			var ok := judged + 0.005 >= target
			verdict = "ok" if ok else "LOW"
			if not ok:
				fails += 1
			scored.append([judged / target, "%s %s %.2f:1" % [e["name"], kind, judged]])
		lines.append(
			(
				(
					"%s | %s | %s | %.2f:1 %s (target %.1f) | peak %.2f top %.2f solid %.2f"
					+ " stroke %.2f fill %.2f"
				)
				% [
					tag,
					kind,
					e["name"],
					judged,
					verdict,
					target,
					m["peak"],
					m["top"],
					m["solid"],
					m["stroke"],
					m["fill"]
				]
			)
		)
	_append(dir.path_join(FILE), lines)
	scored.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var worst := PackedStringArray()
	for i in mini(3, scored.size()):
		worst.append(String(scored[i][1]))
	return (
		"contrast %s: %d parts, %d under target; worst %s"
		% [tag, scored.size(), fails, "; ".join(worst)]
	)


## Whether `owner` is faded out (its or an ancestor's modulate under half): hidden to the eye
## though visible to the tree, as the Settings footer's More below at rest (ui-mix-settings r3).
static func _faded(owner: Control) -> bool:
	var alpha := 1.0
	var up: Node = owner
	while up is CanvasItem:
		alpha *= (up as CanvasItem).modulate.a
		up = up.get_parent()
	return alpha * owner.self_modulate.a < 0.5


static func _judged_by(kind: String) -> String:
	match kind:
		"text":
			return "top"
		"icon":
			return "solid"
		"track":
			return "fill"
	return "peak"


## The ratios of `lums` against `bg` (module header): `top` is the inked pixel a tenth of the way
## down from the farthest, so a short word in a wide label is read by its glyphs, not its room.
static func _measures(lums: Array[float], bg: float) -> Dictionary:
	# Ordered by contrast, not by distance: a two-tone focus ring (cream gap, ink ring) on wood has
	# its farthest pixel in the cream and its strongest in the ink (round 2).
	var by_distance := lums.duplicate()
	by_distance.sort_custom(func(a: float, b: float) -> bool: return ratio(a, bg) > ratio(b, bg))
	var peak: float = by_distance[0]
	var reach := absf(peak - bg) * 0.2
	var inked: Array[float] = []
	for value: float in by_distance:
		if absf(value - bg) > reach:
			inked.append(value)
	var top: float = inked[inked.size() / 10] if not inked.is_empty() else bg
	return {
		"peak": ratio(peak, bg),
		"top": ratio(top, bg),
		"stroke": ratio(_median(inked), bg) if not inked.is_empty() else 1.0,
		"fill": ratio(_median(lums), bg),
	}


## The farthest-from-`bg` mean of every 2x2 block of `r` (linear luminance): a stroke a full two
## pixels wide somewhere keeps its colour, a 1.5 px hairline or an aliased one is averaged toward
## the background. The icon's weight measure.
static func _box_peak(img: Image, r: Rect2i, bg: float) -> float:
	var ri := r.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var best := bg
	for y in range(ri.position.y, ri.end.y - 1):
		for x in range(ri.position.x, ri.end.x - 1):
			var mean := (
				(
					lum(img.get_pixel(x, y))
					+ lum(img.get_pixel(x + 1, y))
					+ lum(img.get_pixel(x, y + 1))
					+ lum(img.get_pixel(x + 1, y + 1))
				)
				* 0.25
			)
			if ratio(mean, bg) > ratio(best, bg):
				best = mean
	return best


## WCAG relative luminance.
static func lum(c: Color) -> float:
	return 0.2126 * _lin(c.r) + 0.7152 * _lin(c.g) + 0.0722 * _lin(c.b)


static func ratio(a: float, b: float) -> float:
	return (maxf(a, b) + 0.05) / (minf(a, b) + 0.05)


static func _lin(v: float) -> float:
	return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)


## A canvas rect in window pixels, at least one pixel each way (round 10b: at 720 a 1 px probe
## scaled to 0.93 px and was dropped).
static func _px(r: Rect2, k: Vector2) -> Rect2i:
	var s := (r.size * k).round().max(Vector2.ONE)
	return Rect2i(Vector2i((r.position * k).floor()), Vector2i(s))


static func _lums(img: Image, r: Rect2i) -> Array[float]:
	var out: Array[float] = []
	var ri := r.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	for y in range(ri.position.y, ri.end.y):
		for x in range(ri.position.x, ri.end.x):
			out.append(lum(img.get_pixel(x, y)))
	return out


static func _median(values: Array[float]) -> float:
	if values.is_empty():
		return -1.0
	var sorted := values.duplicate()
	sorted.sort()
	return sorted[sorted.size() / 2]


static func _mean_v(img: Image, r: Rect2i) -> float:
	var ri := r.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	if ri.size.x < 1 or ri.size.y < 1:
		return -1.0
	var s := 0.0
	for y in range(ri.position.y, ri.end.y):
		for x in range(ri.position.x, ri.end.x):
			s += img.get_pixel(x, y).v
	return s / float(ri.size.x * ri.size.y)


static func _append(path: String, lines: PackedStringArray) -> void:
	if path.is_empty() or lines.is_empty():
		return
	var f := FileAccess.open(path, FileAccess.READ_WRITE)
	if f == null:
		f = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.seek_end()
	f.store_string("\n".join(lines) + "\n")
	f.close()
