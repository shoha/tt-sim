extends RefCounted

## Render-job probe (`call` op): the alignment of the UI mix's primitives, read from the window's
## own pixels (plan 2026-11-30-ui-mix-build card 2; the port of the Table mock's settings measure,
## mid_mix_set.gd align(), the owner's note of 2026-11-30: "make sure that the controls are aligned
## vertically in their cards properly and that there is a proper amount of padding to the cards").
## A regression probe: jobs/ui_primitives_look.json runs it over the gallery (ui_gallery.gd).
##
## Model. It finds every visible subject by class, so it measures a real screen as well as the
## gallery, and appends one line per subject to `<dir>/align.txt`:
## - SettingCard: the card's edges by sub-pixel coverage (each pixel's distance from the page over
##   the fill's), its middle against the control's inked rows' middle, the text block's padding and
##   the left and right insets (card edge to the first inked text column, the control's last inked
##   column to the card edge).
## - Pebble with words (not cut): the words' cap band (topmost inked row to the baseline, the last
##   row that holds at least BASELINE_SHARE of the busiest row's ink, so a descender does not count)
##   against the pebble's middle; for a pebble of words alone also their inked middle across.
## - KeyChip placed with place_inside (its parent no container): its room to each edge of its
##   parent in canvas px and in window px; "tangent" when the window gap is under one pixel.
## `action` `measure` (`tag`, `dir`); returns the worst offsets for the job log.

const FILE := "align.txt"
const BASELINE_SHARE := 0.3
## A word's ink: a pixel this far from the pebble's fill (summed channels); soft words less.
const INK := 0.45
const SOFT_INK := 0.25
## An offset past this is written OVER (the plan's centring bar).
const OVER_PX := 0.5


static func run(base: Node, step: Dictionary) -> String:
	if String(step.get("action", "measure")) != "measure":
		return "unknown action %s" % step.get("action", "")
	var img := base.get_viewport().get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	var k := Vector2(img.get_size()) / base.get_viewport().get_visible_rect().size
	var tag := String(step.get("tag", ""))
	var lines := PackedStringArray()
	var root := base.get_tree().root
	var cards := _cards(root, img, k, tag, lines)
	var words := _pebbles(root, img, k, tag, lines)
	var chips := _chips(root, k, tag, lines)
	_append(String(step.get("dir", "")).path_join(FILE), lines)
	return "align %s: %s; %s; %s" % [tag, cards, words, chips]


static func _visible(root: Node, type: String) -> Array[Control]:
	var out: Array[Control] = []
	for node in root.find_children("*", type, true, false):
		var control := node as Control
		if control and control.is_visible_in_tree():
			out.append(control)
	return out


## Whether `control` lies wholly inside the list that scrolls it (a card scrolled out of view, or
## cut by the list's edge, has no pixels of its own to measure), or is in no list at all.
static func _shown_whole(control: Control) -> bool:
	var up := control.get_parent()
	while up != null and up is not ScrollContainer:
		up = up.get_parent()
	if up == null:
		return true
	return (up as Control).get_global_rect().grow(0.5).encloses(control.get_global_rect())


# --- setting cards ---------------------------------------------------------------------------


static func _cards(
	root: Node, img: Image, k: Vector2, tag: String, lines: PackedStringArray
) -> String:
	var worst := 0.0
	var lefts: Array[float] = []
	var rights: Array[float] = []
	var card_lefts: Array[float] = []
	var count := 0
	var over := 0
	for node in _visible(root, "SettingCard"):
		var card := node as SettingCard
		if card.control == null or not _shown_whole(card):
			continue
		count += 1
		var cr := _px(card, k)
		var ct := _px(card.control, k)
		var cy := int(cr.get_center().y)
		var cx := int(cr.get_center().x)
		var fill := img.get_pixel(int(cr.position.x + 8.0 * k.x), cy)
		var page := img.get_pixel(int(cr.position.x - 6.0), cy)
		var top := _edge(img, Vector2i(cx, int(cr.position.y) - 5), Vector2i(0, 1), 10, page, fill)
		var bot := _edge(img, Vector2i(cx, int(cr.end.y) + 5), Vector2i(0, -1), 10, page, fill)
		var left := _edge(img, Vector2i(int(cr.position.x) - 6, cy), Vector2i(1, 0), 12, page, fill)
		var rgt := _edge(img, Vector2i(int(cr.end.x) + 6, cy), Vector2i(-1, 0), 12, page, fill)
		var y0 := int(top) + 2
		var y1 := int(bot) - 2
		var c_box := Rect2i(int(ct.position.x) - 2, y0, int(ct.size.x) + 4, y1 - y0)
		var c_ink := _ink(img, c_box, fill, 0.15)
		var t_box := Rect2i(int(left) + 4, y0, int(ct.position.x - left) - 12, y1 - y0)
		var t_ink := _ink(img, t_box, fill, 0.45)
		var card_mid := (top + bot) * 0.5
		var ctl_mid := (c_ink.position.y + c_ink.end.y) * 0.5
		var d := ctl_mid - card_mid
		worst = maxf(worst, absf(d))
		var li := t_ink.position.x - left
		var ri := rgt - c_ink.end.x
		lefts.append(li)
		rights.append(ri)
		card_lefts.append(left)
		if absf(d) > OVER_PX:
			over += 1
		lines.append(
			(
				(
					"%s | card %s | %.1f-%.1f tall %.1f mid %.2f | control mid %.2f (%+.2f)%s"
					+ " | text pad top %.1f bottom %.1f | inset left %.1f right %.1f"
				)
				% [
					tag,
					card.title_label.text,
					top,
					bot,
					bot - top,
					card_mid,
					ctl_mid,
					d,
					" OVER" if absf(d) > OVER_PX else "",
					t_ink.position.y - top,
					bot - t_ink.end.y,
					li,
					ri,
				]
			)
		)
	if count == 0:
		return "no setting cards"
	_strip(root, img, k, tag, card_lefts.min(), lines)
	return (
		"%d cards (%d OVER %.1f px), control off centre <= %.2f px, insets L %.1f-%.1f R %.1f-%.1f"
		% [count, over, OVER_PX, worst, lefts.min(), lefts.max(), rights.min(), rights.max()]
	)


## Board item 97: the picked section's left edge (its fill, by sub-pixel coverage from the sheet
## at its left) against the cards' left edge, for every labelled horizontal IconRail on show.
static func _strip(
	root: Node, img: Image, k: Vector2, tag: String, cards_left: float, lines: PackedStringArray
) -> void:
	for node in _visible(root, "IconRail"):
		var rail := node as IconRail
		var items: Dictionary = rail.get("_items")
		var item := items.get(rail.selected) as Control
		if item == null or not item.is_visible_in_tree() or not rail.show_labels:
			continue
		var r := _px(item, k)
		var y := int(r.get_center().y)
		var page := img.get_pixel(int(r.position.x) - 8, y)
		var fill := img.get_pixel(int(r.position.x + 6.0 * k.x), y)
		var left := _edge(img, Vector2i(int(r.position.x) - 6, y), Vector2i(1, 0), 12, page, fill)
		var d := left - cards_left
		lines.append(
			(
				"%s | strip %s picked %s | left %.2f | cards left %.2f | %+.2f%s"
				% [
					tag,
					rail.name,
					rail.selected,
					left,
					cards_left,
					d,
					" OVER" if absf(d) > OVER_PX else ""
				]
			)
		)


# --- pebbles ---------------------------------------------------------------------------------


static func _pebbles(
	root: Node, img: Image, k: Vector2, tag: String, lines: PackedStringArray
) -> String:
	var worst_y := 0.0
	var worst_x := 0.0
	var count := 0
	for node in _visible(root, "Pebble"):
		var pebble := node as Pebble
		if pebble.words.is_empty() or pebble.is_cut():
			continue
		var pr := _px(pebble, k)
		# A pebble on a closed drawer is visible in the tree but parked past the canvas.
		if not Rect2(Vector2.ZERO, Vector2(img.get_size())).encloses(pr):
			lines.append("%s | words %s | off canvas, skipped" % [tag, pebble.words])
			continue
		var wl := _px(pebble.words_label(), k)
		var mid := pr.get_center()
		var fill := img.get_pixel(int(pr.position.x + 6.0 * k.x), int(mid.y))
		var x0 := int(wl.position.x) - 1
		var x1 := int(minf(wl.end.x, pr.end.x - 4.0 * k.x))
		var box := Rect2i(x0, int(pr.position.y + 4.0 * k.y), x1 - x0, int(pr.size.y - 8.0 * k.y))
		var band := _cap_band(img, box, fill, SOFT_INK if pebble.disabled else INK)
		if band.size.y <= 0.0:
			lines.append("%s | words %s | no ink" % [tag, pebble.words])
			continue
		count += 1
		var dy := band.get_center().y - mid.y
		worst_y = maxf(worst_y, absf(dy))
		var across := " OVER" if absf(dy) > OVER_PX else ""
		var alone := pebble.icon_name.is_empty() and pebble.count < 0 and not pebble.chevron
		if alone:
			var dx := band.get_center().x - mid.x
			worst_x = maxf(worst_x, absf(dx))
			across += " | across %+.2f%s" % [dx, " OVER" if absf(dx) > OVER_PX else ""]
		lines.append(
			(
				"%s | words %s (%s) | cap band %.1f-%.1f on pebble %.1f-%.1f | off middle %+.2f%s"
				% [
					tag,
					pebble.words,
					pebble.theme_type_variation,
					band.position.y,
					band.end.y,
					float(pr.position.y),
					float(pr.end.y),
					dy,
					across
				]
			)
		)
	return (
		"%d pebbles, words off middle <= %.2f px down, <= %.2f px across"
		% [count, worst_y, worst_x]
	)


## The inked box of `r` with its bottom cut at the baseline (BASELINE_SHARE).
static func _cap_band(img: Image, r: Rect2i, fill: Color, t: float) -> Rect2:
	var ri := r.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var rows: Array[int] = []
	var lo_x := 1 << 20
	var hi_x := -1
	for y in range(ri.position.y, ri.end.y):
		var n := 0
		for x in range(ri.position.x, ri.end.x):
			if _diff(img.get_pixel(x, y), fill) > t:
				n += 1
				lo_x = mini(lo_x, x)
				hi_x = maxi(hi_x, x)
		rows.append(n)
	var busiest: int = rows.max() if not rows.is_empty() else 0
	if busiest == 0:
		return Rect2()
	var first := -1
	var base := -1
	for i in rows.size():
		if rows[i] > 0 and first < 0:
			first = i
		if rows[i] >= busiest * BASELINE_SHARE:
			base = i
	var top := float(ri.position.y + first)
	var bottom := float(ri.position.y + base + 1)
	return Rect2(float(lo_x), top, float(hi_x - lo_x + 1), bottom - top)


# --- key chips -------------------------------------------------------------------------------


static func _chips(root: Node, k: Vector2, tag: String, lines: PackedStringArray) -> String:
	var count := 0
	var tangent := 0
	var least := 1.0e9
	for node in _visible(root, "KeyChip"):
		var chip := node as KeyChip
		var parent := chip.get_parent() as Control
		if parent == null or parent is Container:
			continue
		count += 1
		var gaps := [
			chip.position.x,
			chip.position.y,
			parent.size.x - chip.position.x - chip.size.x,
			parent.size.y - chip.position.y - chip.size.y,
		]
		var pr := _rect(parent, k)
		var cr := _rect(chip, k)
		var window_gaps := [
			cr.position.x - pr.position.x,
			cr.position.y - pr.position.y,
			pr.end.x - cr.end.x,
			pr.end.y - cr.end.y,
		]
		var nearest: float = window_gaps.min()
		# A parent too small for the chip at the floor is the caller's layout fault: place_inside
		# reports it with push_error (round 3); it is written as a FAULT and counted with the
		# tangent ones.
		var fits := parent.size.x - KeyChip.FLOOR * 2.0 >= chip.size.x
		fits = fits and parent.size.y - KeyChip.FLOOR * 2.0 >= chip.size.y
		var touches := not fits or nearest < KeyChip.FLOOR - 0.5
		least = minf(least, nearest)
		if touches:
			tangent += 1
		lines.append(
			(
				"%s | key %s in %s | room L %.2f T %.2f R %.2f B %.2f | window px >= %.2f | clear %s%s"
				% [
					tag,
					chip.text,
					str(parent.size),
					gaps[0],
					gaps[1],
					gaps[2],
					gaps[3],
					nearest,
					str(chip.is_clear_inside()),
					("" if fits else " | FAULT parent too small") + (" | TANGENT" if touches else "")
				]
			)
		)
	if count == 0:
		return "no placed key chips"
	return "%d placed chips, %d tangent, nearest edge %.2f window px" % [count, tangent, least]


# --- pixels ----------------------------------------------------------------------------------


## A control's canvas rect in window pixels, sub-pixel.
static func _rect(c: Control, k: Vector2) -> Rect2:
	var r := c.get_global_transform() * Rect2(Vector2.ZERO, c.size)
	return Rect2(r.position * k, r.size * k)


static func _px(c: Control, k: Vector2) -> Rect2:
	return _rect(c, k)


## Where a fill begins along `step` from `start` (outside it, on `outside`), over `n` px: the sum of
## each pixel's coverage (its distance from `outside` over the fill's) gives the edge to a fraction
## of a pixel. Returns the edge's coordinate on the step's axis.
static func _edge(
	img: Image, start: Vector2i, step: Vector2i, n: int, outside: Color, inside: Color
) -> float:
	var full := _diff(inside, outside)
	var s := 0.0
	for i in n:
		var p := start + step * i
		s += clampf(_diff(img.get_pixelv(p), outside) / maxf(full, 0.001), 0.0, 1.0)
	var o := float(start.x if step.x != 0 else start.y)
	if step.x + step.y > 0:
		return o + n - s
	return o + 1.0 - (n - s)


## The box of the pixels in `r` that differ from `fill` by more than `t` (summed channels).
static func _ink(img: Image, r: Rect2i, fill: Color, t: float) -> Rect2:
	var lo := Vector2i(1 << 20, 1 << 20)
	var hi := Vector2i(-1, -1)
	var ri := r.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	for y in range(ri.position.y, ri.end.y):
		for x in range(ri.position.x, ri.end.x):
			if _diff(img.get_pixel(x, y), fill) > t:
				lo = Vector2i(mini(lo.x, x), mini(lo.y, y))
				hi = Vector2i(maxi(hi.x, x), maxi(hi.y, y))
	if hi.x < 0:
		return Rect2()
	return Rect2(Vector2(lo), Vector2(hi - lo + Vector2i.ONE))


static func _diff(a: Color, b: Color) -> float:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)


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
