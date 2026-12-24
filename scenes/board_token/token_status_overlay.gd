class_name TokenStatusOverlay
extends Control

## Single-Control board overlay owned by TokenMarkers that draws painted on-board HP arcs/bars,
## Bloodied/Down cues, active-turn rings, and crisp status-effect badges over visible BoardTokens.
##
## Architecture & performance:
##   - One Control child under TokenMarkers (zero per-token scene nodes; perf budget untouched).
##   - When no visible token is damaged, active in initiative, or carrying status effects, stays
##     hidden with zero _draw() cost at rest.
##   - Strictly enforces GM-hidden, Fog-of-War, and Preview-as-Player visibility rules via
##     TokenStatus.visible_overlay_info() so Players never learn hidden token positions or exact
##     enemy HP numbers.
##   - Reads all colors through ThemeColors roles (glass theme) — zero hard-coded UI color
##     literals.

const ARC_SEGMENTS := 24
const ARC_START_RAD := PI * 0.14
const ARC_END_RAD := PI * 0.86
const ARC_BACK_WIDTH := 6.5
const ARC_FILL_WIDTH := 3.5
const TURN_RING_WIDTH := 3.0
const BAR_WIDTH_PX := 46.0
const BAR_HEIGHT_PX := 6.0
const BADGE_PAD_X := 5.0
const BADGE_PAD_Y := 2.0
const BADGE_GAP := 3.0
const BADGE_FONT_SIZE := 11
const CUE_FONT_SIZE := 10
const CORNER_RADIUS := 4.0

## Current frame's resolved overlay descriptors (read by unit tests in headless mode).
var _entries: Array[Dictionary] = []
var _pill_box: StyleBoxFlat = null


func _init() -> void:
	name = "TokenStatusOverlay"
	theme = ThemeColors.glass_theme()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible = false
	_pill_box = StyleBoxFlat.new()
	_pill_box.set_border_width_all(1)
	_pill_box.set_corner_radius_all(int(CORNER_RADIUS))


## Returns a shallow copy of the current frame's drawn token overlay entries (for unit tests).
func get_drawn_entries() -> Array[Dictionary]:
	return _entries.duplicate(true)


## Replaces the current frame's overlay entries and redraws only when non-empty or clearing.
func set_entries(next_entries: Array[Dictionary]) -> void:
	if next_entries.is_empty():
		if not _entries.is_empty() or visible:
			_entries.clear()
			visible = false
			queue_redraw()
		return
	_entries = next_entries
	visible = true
	queue_redraw()


func _draw() -> void:
	if _entries.is_empty():
		return
	var font := get_theme_font(&"font", &"Caption")
	if font == null:
		font = ThemeDB.fallback_font
	var ink := ThemeColors.of(self, ThemeColors.TEXT)
	var paper := ThemeColors.of(self, ThemeColors.SURFACE)
	var accent := ThemeColors.of(self, ThemeColors.ACCENT)
	var on_state := ThemeColors.of(self, ThemeColors.ON_STATE)

	for entry in _entries:
		var alpha := float(entry.get("alpha", 1.0))
		if alpha <= 0.01:
			continue
		var has_pin := bool(entry.get("has_pin", true))
		var center := entry.get("center", Vector2.ZERO) as Vector2
		var head_r := float(entry.get("head_radius", 22.0))
		var is_active_turn := bool(entry.get("active_turn", false))
		var show_bar := bool(entry.get("show_bar", false))
		var ratio := float(entry.get("ratio", 1.0))
		var band: TokenStatus.HealthBand = entry.get("band", TokenStatus.HealthBand.FULL)
		var cue_text := String(entry.get("cue_text", ""))
		var badges: Array = entry.get("badges", [])

		if is_active_turn:
			var ring_r := head_r + 4.5 if has_pin else 22.0
			var ink_a := ink
			ink_a.a = 0.9 * alpha
			var acc_a := accent
			acc_a.a = alpha
			draw_arc(center, ring_r, 0.0, TAU, 36, ink_a, TURN_RING_WIDTH + 3.0, true)
			draw_arc(center, ring_r, 0.0, TAU, 36, acc_a, TURN_RING_WIDTH, true)

		var badge_top_y := center.y + head_r + 5.0
		if has_pin:
			if show_bar:
				_draw_hp_arc(center, head_r + 2.0, ratio, band, alpha, ink)
				badge_top_y = center.y + head_r + 8.0
		else:
			badge_top_y = center.y - 18.0
			if show_bar:
				_draw_hp_bar(center + Vector2(0.0, -24.0), ratio, band, alpha, ink, paper)
				badge_top_y = center.y - 14.0

		if not cue_text.is_empty():
			var cue_role := TokenStatus.health_role(band)
			var cue_col := ThemeColors.of(self, cue_role)
			cue_col.a = alpha
			var pill_h := _draw_pill(
				font,
				Vector2(center.x, badge_top_y),
				cue_text,
				CUE_FONT_SIZE,
				cue_col,
				on_state,
				ink,
				alpha
			)
			badge_top_y += pill_h + BADGE_GAP

		if not badges.is_empty():
			_draw_badge_row(font, Vector2(center.x, badge_top_y), badges, on_state, ink, alpha)


func _draw_hp_arc(
	center: Vector2,
	radius: float,
	ratio: float,
	band: TokenStatus.HealthBand,
	alpha: float,
	ink: Color,
) -> void:
	var back_col := ink
	back_col.a = 0.88 * alpha
	draw_arc(
		center, radius, ARC_START_RAD, ARC_END_RAD, ARC_SEGMENTS, back_col, ARC_BACK_WIDTH, true
	)
	var track_col := ThemeColors.of(self, ThemeColors.SURFACE_INSET)
	track_col.a = 0.45 * alpha
	draw_arc(
		center, radius, ARC_START_RAD, ARC_END_RAD, ARC_SEGMENTS, track_col, ARC_FILL_WIDTH, true
	)
	var clamped := clampf(ratio, 0.0, 1.0)
	if clamped <= 0.001:
		return
	var fill_col := ThemeColors.of(self, TokenStatus.health_role(band))
	fill_col.a = alpha
	var end_rad := lerpf(ARC_END_RAD, ARC_START_RAD, clamped)
	draw_arc(center, radius, end_rad, ARC_END_RAD, ARC_SEGMENTS, fill_col, ARC_FILL_WIDTH, true)


func _draw_hp_bar(
	center: Vector2,
	ratio: float,
	band: TokenStatus.HealthBand,
	alpha: float,
	ink: Color,
	paper: Color,
) -> void:
	var rect := Rect2(
		center - Vector2(BAR_WIDTH_PX * 0.5, BAR_HEIGHT_PX * 0.5),
		Vector2(BAR_WIDTH_PX, BAR_HEIGHT_PX)
	)
	var border_rect := rect.grow(1.5)
	var ink_a := ink
	ink_a.a = 0.9 * alpha
	draw_rect(border_rect, ink_a, true)
	var track := paper
	track.a = 0.4 * alpha
	draw_rect(rect, track, true)
	var clamped := clampf(ratio, 0.0, 1.0)
	if clamped > 0.001:
		var fill := ThemeColors.of(self, TokenStatus.health_role(band))
		fill.a = alpha
		draw_rect(Rect2(rect.position, Vector2(rect.size.x * clamped, rect.size.y)), fill, true)


func _draw_badge_row(
	font: Font,
	top_center: Vector2,
	badges: Array,
	text_col: Color,
	ink: Color,
	alpha: float,
) -> void:
	var tags: Array[Dictionary] = []
	var shown := mini(badges.size(), TokenStatus.MAX_VISIBLE_BADGES)
	for i in shown:
		var effect := String(badges[i])
		var tag := TokenStatus.short_tag(effect)
		if tag.is_empty():
			continue
		tags.append({"tag": tag, "role": TokenStatus.badge_role(effect)})
	var overflow := badges.size() - shown
	if overflow > 0:
		tags.append({"tag": "+%d" % overflow, "role": ThemeColors.STATE})
	if tags.is_empty():
		return

	var widths: Array[float] = []
	var total_w := 0.0
	var pill_h := font.get_height(BADGE_FONT_SIZE) + BADGE_PAD_Y * 2.0
	for item in tags:
		var tw := (
			font
			. get_string_size(String(item["tag"]), HORIZONTAL_ALIGNMENT_LEFT, -1, BADGE_FONT_SIZE)
			. x
		)
		var w := ceilf(tw) + BADGE_PAD_X * 2.0
		widths.append(w)
		total_w += w
	total_w += BADGE_GAP * float(tags.size() - 1)

	var x := top_center.x - total_w * 0.5
	for i in tags.size():
		var item := tags[i]
		var w := widths[i]
		var fill := ThemeColors.of(self, item["role"] as StringName)
		var fg := (
			ThemeColors.of(self, ThemeColors.ON_ACCENT)
			if item["role"] == ThemeColors.ACCENT
			else text_col
		)
		_draw_pill_rect(
			font,
			Rect2(Vector2(x, top_center.y), Vector2(w, pill_h)),
			String(item["tag"]),
			BADGE_FONT_SIZE,
			fill,
			fg,
			ink,
			alpha
		)
		x += w + BADGE_GAP


func _draw_pill(
	font: Font,
	top_center: Vector2,
	text: String,
	font_px: int,
	fill: Color,
	fg: Color,
	ink: Color,
	alpha: float,
) -> float:
	var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x
	var w := ceilf(tw) + BADGE_PAD_X * 2.0
	var h := font.get_height(font_px) + BADGE_PAD_Y * 2.0
	var rect := Rect2(Vector2(top_center.x - w * 0.5, top_center.y), Vector2(w, h))
	_draw_pill_rect(font, rect, text, font_px, fill, fg, ink, alpha)
	return h


func _draw_pill_rect(
	font: Font,
	rect: Rect2,
	text: String,
	font_px: int,
	fill: Color,
	fg: Color,
	ink: Color,
	alpha: float,
) -> void:
	var bg := fill
	bg.a = 0.94 * alpha
	_pill_box.bg_color = bg
	var rim := ink
	rim.a = 0.85 * alpha
	_pill_box.border_color = rim
	draw_style_box(_pill_box, rect)
	var ink_fg := fg
	ink_fg.a = alpha
	var baseline := Vector2(
		rect.position.x + BADGE_PAD_X, rect.position.y + BADGE_PAD_Y + font.get_ascent(font_px)
	)
	draw_string(font, baseline, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px, ink_fg)
