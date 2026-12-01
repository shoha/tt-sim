class_name SeatColours
extends RefCounted

## A stable colour per seat (docs/THEME_GUIDE.md "UI Primitives"; plan card 2): a player's disc
## and initial. Six colours (ThemeColors.SEATS: brick, slate blue, plum, moss, violet, teal),
## each at least MIN_APART in OKLab from the sunflower (the one bright fill) and from ink (words
## and picks), so a seat never reads as an action or a selection. Seat n takes colour n mod 6.
## The initial on a disc is ink or cream, whichever has the higher contrast; both are 4.5:1 or
## more on every seat colour. Pure functions.

## The least OKLab distance between a seat colour and the sunflower or ink.
const MIN_APART := 0.15
## WCAG's ratio for body-size words.
const TEXT_CONTRAST := 4.5


## The colour of seat `seat` (any integer; it wraps).
static func of(seat: int) -> Color:
	return ThemeColors.SEATS[posmod(seat, ThemeColors.SEATS.size())]


## How many seat colours there are before they repeat.
static func count() -> int:
	return ThemeColors.SEATS.size()


## The initial's colour on `fill`: ink or cream, whichever stands further from it.
static func initial_on(fill: Color) -> Color:
	var ink := ThemeColors.INK
	var cream := ThemeColors.SHEET
	return ink if contrast(ink, fill) >= contrast(cream, fill) else cream


## WCAG 2 contrast ratio of two opaque colours.
static func contrast(a: Color, b: Color) -> float:
	var la := luminance(a)
	var lb := luminance(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


## WCAG relative luminance.
static func luminance(colour: Color) -> float:
	var lin := colour.srgb_to_linear()
	return 0.2126 * lin.r + 0.7152 * lin.g + 0.0722 * lin.b


## `colour` in OKLab (L, a, b).
static func oklab(colour: Color) -> Vector3:
	var lin := colour.srgb_to_linear()
	var l := 0.4122214708 * lin.r + 0.5363325363 * lin.g + 0.0514459929 * lin.b
	var m := 0.2119034982 * lin.r + 0.6806995451 * lin.g + 0.1073969566 * lin.b
	var s := 0.0883024619 * lin.r + 0.2817188376 * lin.g + 0.6299787005 * lin.b
	var l3 := pow(l, 1.0 / 3.0)
	var m3 := pow(m, 1.0 / 3.0)
	var s3 := pow(s, 1.0 / 3.0)
	return Vector3(
		0.2104542553 * l3 + 0.7936177850 * m3 - 0.0040720468 * s3,
		1.9779984951 * l3 - 2.4285922050 * m3 + 0.4505937099 * s3,
		0.0259040371 * l3 + 0.7827717662 * m3 - 0.8086757660 * s3
	)


## The Euclidean distance of `a` and `b` in OKLab.
static func oklab_distance(a: Color, b: Color) -> float:
	return oklab(a).distance_to(oklab(b))


## The first letter of `player_name`, upper case, or "?" when it has none.
static func initial_of(player_name: String) -> String:
	var trimmed := player_name.strip_edges()
	return trimmed.left(1).to_upper() if not trimmed.is_empty() else "?"
