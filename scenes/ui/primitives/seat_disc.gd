class_name SeatDisc
extends Control

## A player's disc (docs/THEME_GUIDE.md "UI Primitives"; plan card 2): their seat's colour
## (SeatColours) with their initial in ink or cream by contrast (4.5:1 or more), centred by
## Urbanist's cap height, inside the pebble's thin rim. Drawn from roles and the seat table; a
## plate's head row and the room's people show it.

const DIAMETER := 24.0
## Urbanist's cap height in em (the theme kit's CAP_URBANIST).
const CAP := 0.70
## The glyph a disc of no seat (the Unowned plate) draws in place of an initial.
const PAWN_ICON := "chess"

@export var seat: int = 0:
	set(value):
		seat = value
		queue_redraw()

## The letter on the disc (SeatColours.initial_of a name).
@export var initial: String = "?":
	set(value):
		initial = value
		queue_redraw()

@export var diameter: float = DIAMETER:
	set(value):
		diameter = value
		custom_minimum_size = Vector2(value, value)
		queue_redraw()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(diameter, diameter)


## A disc for `player_name` at `seat_index`.
static func make(player_name: String, seat_index: int) -> SeatDisc:
	var disc := SeatDisc.new()
	disc.seat = seat_index
	disc.initial = SeatColours.initial_of(player_name)
	return disc


## The fill and the initial's colour this disc draws. A seat under 0 is no player's (the Unowned
## plate): the ink fill, its initial in cream.
func fill_colour() -> Color:
	return ThemeColors.INK if seat < 0 else SeatColours.of(seat)


func initial_colour() -> Color:
	return SeatColours.initial_on(fill_colour())


func _draw() -> void:
	var centre := size * 0.5
	var radius := minf(size.x, size.y) * 0.5
	draw_circle(centre, radius, ThemeColors.of(self, ThemeColors.EDGE), true, -1.0, true)
	draw_circle(centre, radius - 1.5, fill_colour(), true, -1.0, true)
	if seat < 0:
		# No player's: a pawn (the Tokens pebble's glyph) in the initial's colour, not a letter
		# (round 7, ruling 9: the "U" read as a person).
		var pawn := IconButton.load_icon(PAWN_ICON)
		if pawn != null:
			var side := radius * 1.1
			draw_texture_rect(
				pawn, Rect2(centre - Vector2(side, side) * 0.5, Vector2(side, side)), false,
				initial_colour()
			)
			return
	var font := get_theme_font(&"font", &"SeatInitial")
	var px := get_theme_font_size(&"font_size", &"SeatInitial")
	var width := font.get_string_size(initial, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var baseline := centre.y + CAP * px * 0.5
	draw_string(
		font,
		Vector2(centre.x - width * 0.5, baseline),
		initial,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		px,
		initial_colour()
	)
