extends SceneTree
## The river test bed's measurement (card river-testbed): one table over every filmed case and arm,
## and the every-3-frames sheets, from the films rt_film.gd wrote (<films>/<arm>_<case>/).
## Headless, no window, no lane:
##   godot --headless --path <tt-sim> --script res://tools/river_testbed/rt_measure.gd --
##       [--films user://render_jobs/river_testbed] [--cases c,perp] [--arms off,on] [--no-replay]
##       [--no-sheets]
## Columns (frame numbers are the film's; px are 1280 x 720 pixels, counted on a nearest 1/4 grid):
##   lip>full   ms from the pen crossing the lip (its last recorded point reaching the first fall
##              record's brink along its facing; with no record, its hit dropping LIP_DROP_M below
##              its highest point) to the first drawn step's weight reaching 1 (the full
##              curtain); "-" when no lip or no full weight. lip>fall: to the painted
##              field's first fall record.
##   falls      the most fall records and drawn steps seen (a two-ledge stroke should reach 2).
##   bare       frames, from the press to 1.5 s after the release, with more than BARE_FRAC of the
##              final water outline showing carved bare ground (brown, changed from the ground
##              before the stroke), and the worst frame's px. The outline is the last frame's water
##              (blue or white) that differs from the frame before the press.
##   held px    changed px per frame (a channel moves more than DIFF) while held: median, p90.
##   jump       changed px over the release's two frames; after: the most in the 1.5 s after.
##   frame ms   frame time while held: median, p95, max.
##   derive ms  the held sends' derive (TerraWaterLive.frames "total"): median, p95, max.
##   pops       the replay of walk.bin through the native derive, as the river audit
##              (tools/river_audit_probe.gd in river-audit): wet/dry flips and level moves over
##              LEVEL_MOVE_M BEHIND_M or more behind the pen, summed over the sends.
##   shift      the line behind the pen: sends it moved over 0.05 m, and the most (m).

const FILMS := "user://render_jobs/river_testbed"
const HEADS := [
	"case",
	"arm",
	"lip>full ms",
	"lip>fall ms",
	"falls/steps",
	"bare frames (worst px @f)",
	"held px med/p90",
	"jump / after",
	"frame ms med/p95/max",
	"derive ms med/p95/max",
	"pops",
	"shift n / max m",
]
const DIFF := 40
const SUB := 4
const LIP_DROP_M := 0.5
const BARE_FRAC := 0.01
const AFTER_S := 1.5
const SHEET_AFTER_S := 1.0
const SHEET_STRIDE := 3
const SHEET_ROWS := 16
const THUMB := Vector2i(320, 180)
## Per case: the crop of the 1280 x 720 film the sheets show (default the centre).
const CROPS := {
	"c": Rect2i(320, 20, 960, 540),
	"perp": Rect2i(320, 20, 960, 540),
	"wig": Rect2i(320, 20, 960, 540),
	"up": Rect2i(320, 20, 960, 540),
}
const DEFAULT_CROP := Rect2i(160, 90, 960, 540)
const BRINK_HOLD := 3
const BRINK_NEAR_M := 1.0
const STEP_M := 0.25
const MARGIN_M := 4.0
const WET_M := 0.03
const LEVEL_MOVE_M := 0.02
const BEHIND_M := 2.0


func _init() -> void:
	var opts := _opts()
	var root := ProjectSettings.globalize_path(String(opts.get("films", FILMS)))
	var arms := String(opts.get("arms", "off,on")).split(",", false)
	var cases := String(opts.get("cases", "")).split(",", false)
	if cases.is_empty():
		cases = _cases_in(root)
	var lines := PackedStringArray(
		["| " + " | ".join(PackedStringArray(HEADS)) + " |", "|---".repeat(HEADS.size()) + "|"]
	)
	for c in cases:
		var films: Array[Dictionary] = []
		for a in arms:
			var dir := root.path_join("%s_%s" % [a, c])
			if not FileAccess.file_exists(dir.path_join("times.txt")):
				print("RT missing %s" % dir)
				continue
			var m := _measure(dir, a, not opts.has("no-replay"))
			m["case"] = c
			m["arm"] = a
			films.append(m)
			var row := _row(m)
			lines.append(row)
			print(row)
		if not opts.has("no-sheets") and not films.is_empty():
			_sheets(root, c, films)
	var f := FileAccess.open(root.path_join("table.md"), FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n")
	f.close()
	print("RT table %s" % root.path_join("table.md"))
	quit()


func _opts() -> Dictionary:
	var out := {}
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		var k := a[i].trim_prefix("--")
		if i + 1 < a.size() and not a[i + 1].begins_with("--"):
			out[k] = a[i + 1]
			i += 2
		else:
			out[k] = true
			i += 1
	return out


func _cases_in(root: String) -> PackedStringArray:
	var out := PackedStringArray()
	for d in DirAccess.get_directories_at(root):
		var c := d.substr(d.find("_") + 1)
		if not out.has(c):
			out.append(c)
	return out


func _row(m: Dictionary) -> String:
	return (
		"| %s | %s | %s | %s | %d/%d | %d (%d @f%d) | %d/%d | %d / %d | %.1f/%.1f/%.1f | %s | %s | %s |"
		% [
			m["case"],
			"190" if m["arm"] == "off" else "profile",
			m["lip_full"],
			m["lip_fall"],
			m["falls"],
			m["steps"],
			m["bare_frames"],
			m["bare_max"],
			m["bare_at"],
			m["held_med"],
			m["held_p90"],
			m["jump"],
			m["after"],
			m["ft"][0],
			m["ft"][1],
			m["ft"][2],
			m["derive"],
			m["pops"],
			m["shift"],
		]
	)


func _measure(dir: String, arm: String, replay: bool) -> Dictionary:
	var m := {}
	var t := _times(dir)
	m["t"] = t
	_frame_times(t, m)
	_pixels(dir, t, m)
	_view(dir, t, m)
	m["derive"] = _derive(dir)
	m["pops"] = "-"
	m["shift"] = "-"
	if replay and FileAccess.file_exists(dir.path_join("walk.bin")):
		_replay(dir, arm, m)
	return m


## {"stamps": PackedInt64Array, "press", "release", "fps"} from times.txt (the pressed flag).
func _times(dir: String) -> Dictionary:
	var stamps := PackedInt64Array()
	var press := -1
	var release := -1
	for line in FileAccess.get_file_as_string(dir.path_join("times.txt")).split("\n", false):
		var p := line.split(" ")
		if p.size() < 3:
			continue
		stamps.append(int(p[1]))
		if int(p[2]) == 1:
			if press < 0:
				press = int(p[0])
			release = int(p[0]) + 1
	var secs := (stamps[stamps.size() - 1] - stamps[0]) / 1e6
	return {"stamps": stamps, "press": press, "release": release, "fps": (stamps.size() - 1) / secs}


func _frame_times(t: Dictionary, m: Dictionary) -> void:
	var st: PackedInt64Array = t["stamps"]
	var dts := PackedFloat32Array()
	for k in range(maxi(t["press"], 0) + 1, mini(t["release"] + 1, st.size())):
		dts.append((st[k] - st[k - 1]) / 1000.0)
	dts.sort()
	m["ft"] = [_q(dts, 0.5), _q(dts, 0.95), _q(dts, 1.0)] if not dts.is_empty() else [0.0, 0.0, 0.0]


func _q(sorted: PackedFloat32Array, q: float) -> float:
	return sorted[clampi(int(sorted.size() * q), 0, sorted.size() - 1)]


func _small(dir: String, fr: int) -> PackedByteArray:
	var path := dir.path_join("f_%05d.jpg" % fr)
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	var img := Image.load_from_file(path)
	img.convert(Image.FORMAT_RGB8)
	img.resize(1280 / SUB, 720 / SUB, Image.INTERPOLATE_NEAREST)
	return img.get_data()


## Changed px while held and round the release, and the bare ground inside the final outline.
func _pixels(dir: String, t: Dictionary, m: Dictionary) -> void:
	var n: int = (t["stamps"] as PackedInt64Array).size()
	var press: int = t["press"]
	var release: int = t["release"]
	var end := mini(n - 1, release + int(t["fps"] * AFTER_S))
	var base := _small(dir, maxi(press - 1, 0))
	var last := _small(dir, n - 1)
	var mask := PackedByteArray()
	mask.resize(base.size() / 3)
	var area := 0
	for k in mask.size():
		var o := k * 3
		var water := _is_water(last[o], last[o + 1], last[o + 2])
		if water and _moved(base, last, o):
			mask[k] = 1
			area += 1
	var held := PackedFloat32Array()
	var jump := 0
	var after := 0
	var bare_frames := 0
	var bare_max := 0
	var bare_at := -1
	var prev := base
	for fr in range(press, end + 1):
		var img := _small(dir, fr)
		if img.is_empty():
			break
		var changed := 0
		var bare := 0
		for k in mask.size():
			var o := k * 3
			if _moved(prev, img, o):
				changed += 1
			if mask[k] == 1 and _moved(base, img, o) and _is_bare(img[o], img[o + 1], img[o + 2]):
				bare += 1
		changed *= SUB * SUB
		if fr <= release:
			held.append(changed)
		elif fr <= release + 1:
			jump = maxi(jump, changed)
		else:
			after = maxi(after, changed)
		if fr == release:
			jump = maxi(jump, changed)
		if area > 0 and bare > area * BARE_FRAC:
			bare_frames += 1
		if bare * SUB * SUB > bare_max:
			bare_max = bare * SUB * SUB
			bare_at = fr
		prev = img
	held.sort()
	m["held_med"] = int(_q(held, 0.5)) if not held.is_empty() else 0
	m["held_p90"] = int(_q(held, 0.9)) if not held.is_empty() else 0
	m["jump"] = jump
	m["after"] = after
	m["bare_frames"] = bare_frames
	m["bare_max"] = bare_max
	m["bare_at"] = bare_at
	m["outline_px"] = area * SUB * SUB


func _moved(a: PackedByteArray, b: PackedByteArray, o: int) -> bool:
	return maxi(absi(a[o] - b[o]), maxi(absi(a[o + 1] - b[o + 1]), absi(a[o + 2] - b[o + 2]))) > DIFF


func _is_water(r: int, g: int, b: int) -> bool:
	return (b > r + 10 and b > 70) or mini(r, mini(g, b)) > 190


func _is_bare(r: int, g: int, b: int) -> bool:
	return r > b + 20 and r >= g - 5 and maxi(r, maxi(g, b)) < 230


## Lip and curtain times and fall counts from view.txt. Card river-drape: the lip is the first held
## frame whose pen's last recorded point stands on or past the brink (the first fall record's point,
## along its facing); before, it was the pen hit's height dropping, which on c, perp and wig came 1
## to 4 s before the pen reached the brink. A film with no fall record keeps the old rule. With a
## record the fall and the full curtain count from the press, so a curtain whole before the pen's
## recorded point crosses (the record lands on the pointer's crossing) reads negative.
func _view(dir: String, t: Dictionary, m: Dictionary) -> void:
	var st: PackedInt64Array = t["stamps"]
	var lines := FileAccess.get_file_as_string(dir.path_join("view.txt")).split("\n", false)
	var brink := _brink(lines)
	var top := -INF
	var lip := -1
	var full := -1
	var fall := -1
	var falls := 0
	var steps := 0
	for line in lines:
		var p := line.split(" ")
		var fr := int(p[0])
		var held: bool = fr >= t["press"] and fr < t["release"]
		var pen := p.find("pen")
		if not brink.is_empty() and held and lip < 0 and pen >= 0 and p[pen + 1] != "-":
			var at := Vector2(float(p[pen + 1]), float(p[pen + 2]))
			if (at - (brink["at"] as Vector2)).dot(brink["dir"]) >= 0.0:
				lip = fr
		var hit := p.find("hit")
		if brink.is_empty() and hit >= 0 and held:
			var y := float(p[hit + 3])
			top = maxf(top, y)
			if lip < 0 and y < top - LIP_DROP_M:
				lip = fr
		var fi := p.find("falls")
		if fi >= 0:
			falls = maxi(falls, int(p[fi + 1]))
			var real: bool = brink.is_empty() or fr >= int(brink["from"])
			if (lip >= 0 or not brink.is_empty()) and fall < 0 and int(p[fi + 1]) > 0 and real:
				fall = fr
		var wi := p.find("w")
		if wi >= 0:
			steps = maxi(steps, int(p[wi + 3]))
			var early: bool = not brink.is_empty() and fr >= maxi(t["press"], int(brink["from"]))
			if (lip >= 0 or early) and full < 0 and float(p[wi + 1]) >= 0.999:
				full = fr
	m["falls"] = falls
	m["steps"] = steps
	m["lip"] = lip
	m["lip_full"] = "%d" % ((st[full] - st[lip]) / 1000) if lip >= 0 and full >= 0 else "-"
	m["lip_fall"] = "%d" % ((st[fall] - st[lip]) / 1000) if lip >= 0 and fall >= 0 else "-"


## The first fall record's brink in view.txt's `lines`: {"at": its point, "dir": its facing, "from":
## its first frame}, or {}. Card river-drape2: a record that holds for fewer than BRINK_HOLD frames
## running within BRINK_NEAR_M of its first point is passed over (perp's film had a one-frame record
## at the river's source from a stray pen point, and its lip>full read 1.2 s from it).
func _brink(lines: PackedStringArray) -> Dictionary:
	var cand := {}
	var run := 0
	for line in lines:
		var p := line.split(" ")
		var fi := p.find("falls")
		var fa := p.find("facing")
		var ai := p.find("at")
		if not (fi >= 0 and int(p[fi + 1]) > 0 and fa >= 0 and ai >= 0):
			cand = {}
			run = 0
			continue
		var at := Vector2(float(p[ai + 1]), float(p[ai + 2]))
		if cand.is_empty() or at.distance_to(cand["at"]) > BRINK_NEAR_M:
			var deg := deg_to_rad(float(p[fa + 1]))
			cand = {"at": at, "dir": Vector2(cos(deg), sin(deg)), "from": int(p[0])}
			run = 0
		run += 1
		if run >= BRINK_HOLD:
			return cand
	return {}


func _derive(dir: String) -> String:
	var ms := PackedFloat32Array()
	for line in FileAccess.get_file_as_string(dir.path_join("derive.txt")).split("\n", false):
		var p := line.split(" ")
		if p.size() >= 2 and int(p[1]) >= 0:
			ms.append(int(p[1]) / 1000.0)
	if ms.is_empty():
		return "-"
	ms.sort()
	return "%.1f/%.1f/%.1f" % [_q(ms, 0.5), _q(ms, 0.95), _q(ms, 1.0)]


## The river audit's replay of the film's held sends (see the header), under the film's arm.
func _replay(dir: String, arm: String, m: Dictionary) -> void:
	var f := FileAccess.open(dir.path_join("walk.bin"), FileAccess.READ)
	var walk: Dictionary = f.get_var()
	f.close()
	var sends: Array = walk.get("sends", [])
	if sends.size() < 2:
		return
	var was := TerraRiverProfile.enabled()
	TerraRiverProfile.set_enabled(arm == "on")
	TerraCore.set_held_hold(true)
	var box := _box(sends[sends.size() - 1])
	var prev_field := {}
	var prev_line := PackedVector2Array()
	var pops := 0
	var shifted := 0
	var max_shift := 0.0
	for data: PackedFloat32Array in sends:
		var d: RefCounted = TerraCore.make_derive_grid(walk["grid"]["size"], walk["grid"]["extent"])
		for p: Dictionary in walk["prims"]:
			d.call("set_prim", p["id"], p["kind"], p["data"])
		d.call("set_prim", 9999, TerraCore.RIVER_DRAWN, data)
		d.call("derive_full")
		var tip := Vector2(data[data.size() - 2], data[data.size() - 1])
		var field := _field(d, box)
		var line := _line(d)
		if not prev_field.is_empty():
			for key: Vector2 in field:
				if tip.distance_to(key) < BEHIND_M:
					continue
				var a: float = prev_field.get(key, NAN)
				var b: float = field[key]
				if is_nan(a) or absf(a - b) > LEVEL_MOVE_M:
					pops += 1
			for key: Vector2 in prev_field:
				if tip.distance_to(key) >= BEHIND_M and not field.has(key):
					pops += 1
			var s := _shift(prev_line, line)
			max_shift = maxf(max_shift, s)
			shifted += 1 if s > 0.05 else 0
		prev_field = field
		prev_line = line
	TerraCore.set_held_hold(false)
	TerraRiverProfile.set_enabled(was)
	m["pops"] = "%d" % pops
	m["shift"] = "%d / %.2f" % [shifted, max_shift]


func _field(d: RefCounted, box: Rect2) -> Dictionary:
	var out := {}
	var x := box.position.x
	while x <= box.end.x:
		var z := box.position.y
		while z <= box.end.y:
			var w := float(d.call("water_at", x, z))
			if w - float(d.call("height_at", x, z)) > WET_M:
				out[Vector2(x, z)] = w
			z += STEP_M
		x += STEP_M
	return out


func _box(data: PackedFloat32Array) -> Rect2:
	var r := Rect2(Vector2(data[3], data[4]), Vector2.ZERO)
	for k in range(3, data.size() - 1, 2):
		r = r.expand(Vector2(data[k], data[k + 1]))
	return r.grow(MARGIN_M)


func _line(d: RefCounted) -> PackedVector2Array:
	var out := PackedVector2Array()
	var rec: Dictionary = d.call("water_records")
	for r: Dictionary in rec["rivers"]:
		var p: PackedFloat32Array = r["pts"]
		for k in range(0, p.size() - 1, 2):
			out.append(Vector2(p[k], p[k + 1]))
		break
	return out


func _shift(a: PackedVector2Array, b: PackedVector2Array) -> float:
	if mini(a.size(), b.size()) < 2:
		return 0.0
	var worst := 0.0
	var end := minf(_length(a), _length(b)) - BEHIND_M
	var s := 0.0
	while s < end:
		worst = maxf(worst, _at(a, s).distance_to(_at(b, s)))
		s += STEP_M
	return worst


func _length(p: PackedVector2Array) -> float:
	var t := 0.0
	for k in range(1, p.size()):
		t += p[k].distance_to(p[k - 1])
	return t


func _at(p: PackedVector2Array, s: float) -> Vector2:
	var t := 0.0
	for k in range(1, p.size()):
		var seg := p[k].distance_to(p[k - 1])
		if t + seg >= s:
			return p[k - 1].lerp(p[k], (s - t) / maxf(seg, 1e-6))
		t += seg
	return p[p.size() - 1]


## Per case: pages of SHEET_ROWS rows, each row two instants SHEET_STRIDE frames apart, each instant
## the arms side by side in `films` order (190 | profile), frames counted from each film's press.
func _sheets(root: String, c: String, films: Array[Dictionary]) -> void:
	var crop: Rect2i = CROPS.get(c, DEFAULT_CROP)
	var span := 0
	for m in films:
		var t: Dictionary = m["t"]
		span = maxi(span, t["release"] - t["press"] + int(t["fps"] * SHEET_AFTER_S))
	var offs: Array[int] = []
	var o := -3
	while o <= span:
		offs.append(o)
		o += SHEET_STRIDE
	var per_page := SHEET_ROWS * 2
	var cols := 2 * films.size()
	var page := 0
	var legend := PackedStringArray()
	for start in range(0, offs.size(), per_page):
		var chunk := offs.slice(start, start + per_page)
		var rows := ceili(chunk.size() / 2.0)
		var out := Image.create(THUMB.x * cols + 8, THUMB.y * rows, false, Image.FORMAT_RGB8)
		out.fill(Color(0.1, 0.1, 0.1))
		for k in chunk.size():
			for a in films.size():
				var t: Dictionary = films[a]["t"]
				var dir := root.path_join("%s_%s" % [films[a]["arm"], c])
				var path := dir.path_join("f_%05d.jpg" % (int(t["press"]) + chunk[k]))
				if not FileAccess.file_exists(path):
					continue
				var img := Image.load_from_file(path)
				img.convert(Image.FORMAT_RGB8)
				var thumb := img.get_region(crop)
				thumb.resize(THUMB.x, THUMB.y, Image.INTERPOLATE_BILINEAR)
				var x := (k % 2) * (THUMB.x * films.size() + 8) + a * THUMB.x
				out.blit_rect(thumb, Rect2i(Vector2i.ZERO, THUMB), Vector2i(x, (k / 2) * THUMB.y))
		var name := "sheet_%s_%d.png" % [c, page]
		out.save_png(root.path_join(name))
		legend.append("%s: press%+d .. press%+d" % [name, chunk[0], chunk[chunk.size() - 1]])
		page += 1
	print("RT sheets %s" % "; ".join(legend))
