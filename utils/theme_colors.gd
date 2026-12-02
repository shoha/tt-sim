class_name ThemeColors
extends RefCounted

## The one colour role table (docs/UI_TASTE.md C1), the mix's material (the UI mix build,
## approved 2026-11-30; docs/THEME_GUIDE.md "Colour roles"). Two layers:
##
## - Tokens are the raw palette below (SHEET, PARCHMENT, INK, SUNFLOWER ...; the Painted
##   Table's PAPER, GLASS, CHALK, LAKE and PERSIMMON stay for the 3D tints and hand-drawn
##   pieces that still read them). Only the theme scripts and 3D tints read tokens directly.
## - Roles are what UI code asks for: TEXT, TEXT_SOFT, ACCENT, STATE ... Each theme leaf
##   maps every role to its own token and writes the map into the theme as colour items of
##   theme type TYPE. The paper leaf (PAPER_ROLES) is the mix's sheet, for anything that
##   stops play; the glass leaf (GLASS_ROLES) is the mix's pebble, opaque parchment with ink
##   words, for anything shown while play continues. Code reads a role through the control
##   it colours, `ThemeColors.of(control, ThemeColors.TEXT_SOFT)`, and so gets the sheet's
##   soft ink under paper and the pebble's under glass. Prefer a theme variation (Caption,
##   BodyState, Primary ...) over reading a role; read a role only to draw or tint by hand.
##
## Sunflower is the one bright colour: the primary fill, ink words on it. What is picked is
## ink, by one rule: a pick among small controls (chips, segments, tiles, rail tools, tabs) is
## an ink fill with cream words or glyph; a pick of a card or row (a map card, a shelf row, a
## browser tile, a Play together face) is an ink ring on it, never a dark fill. Keyboard focus
## is an ink ring OUTSIDE the control with a cream gap (FocusRingStyle), so focus and selection
## differ by shape, never by a blue hue. Big sheets (PANE: a drawer's pane, the token browser)
## are cream on both leaves, with parchment pebbles on them.
##
## A control outside the tree resolves against the project theme (paper), so code that
## colours by hand reads its role when drawing or on NOTIFICATION_THEME_CHANGED, never in
## _init.
##
## themes/painted_theme_base.gd reads this file when the ProgrammaticTheme addon regenerates
## the themes, so moving or renaming it breaks theme regeneration quietly: the committed
## .tres files simply stop updating.

## The theme type both leaves carry the role colours on.
const TYPE := &"ThemeColors"

const PAPER_THEME_PATH := "res://themes/generated/paper_theme.tres"
const GLASS_THEME_PATH := "res://themes/generated/glass_theme.tres"

# -- Paper tokens (menus, dialogs, pause, confirms) --
const PAPER := Color("#FAF3E3")
const PAPER_RAISED := Color("#FFFBF2")
const PAPER_INSET := Color("#F0E5CC")
## Between paper and paper_inset: a raised control's hover, which only deepens (C6).
const PAPER_HOVER := Color("#F5ECD7")
## Decorative pencil borders only (1.78:1 on paper); it never carries meaning.
const PAPER_EDGE := Color("#CDB68C")
## The pencil edge pressed harder: an unfilled slider or switch track, 3:1 on every paper
## surface it sits on (C6: 3.6 on paper, 3.9 raised, 3.2 inset), where the edge itself would
## vanish. A lavender graphite leaning toward ink, not the edge's tan: tan pressed this dark
## read as muddy khaki.
const PAPER_TRACK := Color("#887A8E")

# -- The mix's tokens (mock round 10b, mid_chrome.gd role table m2) --
## The sheet: what stops play (settings, dialogs, the desk's panels).
const SHEET := Color("#FFFBEF")
## The pebble: every control over play or the desk, and the in-play panels. Opaque, a step
## into the board's light (V 0.86, aiming at a mean 0.75 with its words and rim over a 0.65
## board).
const PARCHMENT := Color("#DBD0B3")
## The parchment under the pointer and pressed: each a step deeper, so a hover only deepens
## (C6) and the soft words keep 4.5:1 on both (5.1 and 4.7).
const PARCHMENT_HOVER := Color("#D5CAAC")
const PARCHMENT_PRESS := Color("#CEC2A3")
## A pebble pressed (UI mix card 2 round 3): a pebble's hover takes PARCHMENT_PRESS, a clear
## step (the hover's 6 levels read as none), and its press this one deeper; ink keeps 6.7:1 on
## it and the pebble's soft words 4.8.
const PARCHMENT_DEEP := Color("#C4B897")
## Fields, settings cards, the room code field.
const CARD_INSET := Color("#F1EBD9")
## Words, and what is picked: an ink fill with cream words, or an ink ring (8.5:1 on
## parchment, 12.7 on the sheet).
const INK := Color("#2A3326")
## An ink fill under the pointer and pressed (a picked tile hovered): a step deeper each.
const INK_HOVER := Color("#232B20")
const INK_PRESS := Color("#1C2319")
## Captions and placeholders on the sheet (Urbanist 600 or heavier at 15 px and under).
const INK_SOFT := Color("#475143")
## Captions on the pebble: a step darker than the sheet's (6.2:1 on parchment).
const PEBBLE_SOFT := Color("#3F483B")
## What cannot act, its words and glyphs, on every leaf and kind (UI mix card 2 round 4: the soft
## inks lean green, G above R, and read cool grey on the cream): a warm soft ink at INK_SOFT's
## lightness, R above G, 8.0:1 on the sheet and 5.4 on the parchment.
const INK_OFF := Color("#574C42")
## INK_OFF on the parchment (the glass leaf): a step deeper, 7.5:1 (INK is 8.5), since the hollow
## controls' words there measured 3.6 to 4.1:1 at 720 from 5.4 nominal, and the read-only field's
## 4.4 from 7.0 (the small face's antialiasing). The hollow form, not the ink, says "off" there.
const INK_OFF_DEEP := Color("#413830")
## The info toast's glyph disc (round 4, the critic: a lake tint leaned from the cream at the
## discs' lightness read grey, b* +1.6): a clear lake at CIELAB L* 83, b* -20, so it sits at its
## siblings' lightness and reads blue.
const LAKE_DISC := Color("#B2D2F4")
## The glass leaf's raised fill (round 4, the critic: pebbles and tiles on the parchment were the
## ground's own colour, seen by rim and shadow alone): the parchment a clear step lighter, CIELAB
## L* 89.9 against 83.6 (delta 6.3), so a pebble stands off a parchment ground and still sits a
## step into the board's light.
const PARCHMENT_RAISED := Color("#EAE2CB")
## The one bright fill per screen (Open a room with this map, Start play, Save, Done), ink
## words on it. Hover and press a step deeper at sunflower's OKLCH hue (linear light 0.91 and
## 0.77 of rest), so ink keeps 7.2, 6.5 and 5.7:1.
const SUNFLOWER := Color("#F2B53A")
const SUNFLOWER_HOVER := Color("#E8AD37")
const SUNFLOWER_PRESS := Color("#D8A133")
## Unfilled slider and switch tracks, segment rims: 3:1 or more on every mix surface (4.4 on
## the cards, 3.4 on the parchment). The plan's TRACK token, named apart from the TRACK role.
const TRACK_INK := Color("#766B57")
## The pebble's thin rim and small contact shadow, in the board's shade.
const PEBBLE_SHADOW := Color("#24493C", 0.35)
## Selected text in a field: ink's hue washed nearly to the sheet, ink on it 9.6:1 (lake's
## tint left with the blue state marks, round 9).
const INK_TINT := Color("#D6E0C6")
## The semantic marks are told apart by lightness as well as hue (ink at L* 20, brick and pine
## about 35, the warning amber 45) and each toast kind carries its own icon, so the four stay
## more than CIE76 15 apart under protanopia and deuteranopia (test_ui_accessibility).
## Success words and icons on the mix's surfaces: sea green a step deeper and bluer, 4.8:1 on
## the hovered parchment; the bluer lean keeps it apart from ink for a deuteranope (17.2).
const PINE := Color("#125C54")
## Danger words and icons: madder turned a step toward brick, 5.3:1 on the hovered parchment.
## Madder itself sat 8.7 from ink for a protanope; the warmer lean lifts it to 17.1.
const BRICK := Color("#892C1C")
## The compass needle's north end (CameraCompass): a warm painterly vermilion between ember and
## brick, the red a north needle traditionally carries, in the needle's ink outline (board 146).
const VERMILION := Color("#C4452B")
## Warning marks (the alert triangle, the amber budget mark; their words stay ink): ochre deep
## enough to hold 3:1 on every pebble surface (3.1 on the hovered parchment; ochre was 1.4).
const OCHRE_INK := Color("#94651C")
## The seat colours: a player's disc and initial; none near sunflower or ink. Deep enough that
## the cream initial holds 6.5:1 (UI mix card 2 round 3: at 4.8 the 9 px letter read about 3.3:1
## at 720 once anti-aliased).
const SEATS: Array[Color] = [
	Color("#9F3923"),
	Color("#2A5F89"),
	Color("#923C6C"),
	Color("#356631"),
	Color("#6B4C99"),
	Color("#1C646C"),
]
## Persimmon and lake ramps (C8): hover and press each a step deeper at the same OKLCH hue,
## hover 0.4 of the way from rest to press in lightness and chroma (persimmon L 0.537, 0.511,
## 0.470; lake 0.488, 0.464, 0.428), so a hover only deepens (C6) and paper text on every step
## keeps 4.5:1 (persimmon 4.97, 5.55, 6.58; lake 5.60, 6.22, 7.27).
const PERSIMMON := Color("#B4452A")
const PERSIMMON_HOVER := Color("#A93F25")
const PERSIMMON_PRESS := Color("#983621")
const LAKE := Color("#2A6880")
const LAKE_HOVER := Color("#266177")
const LAKE_PRESS := Color("#22566B")
## Lake washed nearly to paper at lake's own hue: selected text in a field. Lake at 0.3 over
## the cream well mixed to a muddy grey-green (user verdict 2026-10-11); this stays clear and
## cool, with ink on it above 12:1.
const LAKE_TINT := Color("#C4E2EE")
## Fills only the confirming button of a danger dialog.
const MADDER := Color("#A12F3A")
## Madder's hover and press, each a step deeper at the same hue (the 2026-11-15 pass: the
## danger button had one colour for rest, hover and press, so it gave no feedback to the pointer).
const MADDER_HOVER := Color("#962B35")
const MADDER_PRESS := Color("#84252E")
## Success text and icons; never a fill.
const MOSS := Color("#46723A")
## The success role on paper (2026-11-15): moss and madder collapsed to the same olive-brown for
## a deuteranope (CIE76 dE 2.3), so success leans toward a blue-green that stays apart from
## madder under protanopia and deuteranopia (dE 17 and 19) while keeping 4.5:1 on paper. MOSS
## stays for the 3D tints that already read it; success text reads this.
const SEA_GREEN := Color("#1B7653")
## The success role on glass: a mint (moss_light read the same as madder_light to a deuteranope,
## dE 6.6; mint is 15.7), above 10:1 on glass.
const MINT := Color("#86E3B4")
## The warning chip.
const OCHRE := Color("#E0A23A")
## Ochre at the depth of the line tools' tints (lake, persimmon): ochre at 1/1.36 of its value,
## so the line ribbon's rails, which lift their tint 1.36 to 1.53 times (LineRibbon.FILLS),
## give back ochre itself (Start a fire's Path). Ochre lifted so clipped to lemon (card F6b).
const OCHRE_DEEP := Color("#A5772B")
## Two more depths of the Path's tint (card F6c): ochre deeper still, so the rails land at the
## fire line's luminance (about 0.35 by day where OCHRE_DEEP's give about 0.49; it read olive
## by day and bronze at night), and a warmer amber-gold between the two, its blue nearly gone
## so it keeps its chroma at the lower value. AMBER_DEEP is the Path's tint (the user's pick,
## 2026-10-19); the two ochres stay as IgniteMode.PATH_HUES options to compare.
const OCHRE_DEEPER := Color("#8F6220")
const AMBER_DEEP := Color("#A56210")

# -- Glass tokens (HUD, drawers, hints, context menu, toasts) --
## Plum, at a chroma and opacity that survive the board through it: #1E1A28 at 0.86 let a
## sunlit green board pull it to a neutral charcoal (43, 43, 46); this reads plum over a
## green board (45, 39, 56) and over dusk (38, 30, 50), chalk above 12:1 on both.
const GLASS := Color("#251B35", 0.90)
const GLASS_RAISED := Color("#332C40", 0.92)
## The top rim and dividers on glass.
const GLASS_RIM := Color("#FAF3E3", 0.14)
const CHALK := Color("#FAF3E3")
const CHALK_SOFT := Color("#CFC5D6")
## An unfilled track on glass: 3:1 on glass over a white or a black board.
const GLASS_TRACK := Color("#958DA0")
## Ember at its lightest: the place cursor's 3D tint. Too bright for a fill on glass: at dusk
## it outshone the board (G12), so the glass primary takes EMBER_FILL, one OKLCH step deeper.
const EMBER := Color("#F08C5C")
## The glass primary fill (ink text on it) and inline action, then its hover and press, each
## a step deeper at the same hue: ink on them stays above 4.5:1 (5.5, 5.1 and 4.6).
const EMBER_FILL := Color("#E8814F")
const EMBER_HOVER := Color("#E07A4A")
const EMBER_PRESS := Color("#D9733F")
const LAKE_LIGHT := Color("#7CC6DD")
const LAKE_LIGHT_HOVER := Color("#6DBAD2")
const LAKE_LIGHT_PRESS := Color("#5CA9C2")
## Lake as shallow water lit by the sun: a pond stroke's preview laid on the ground at 0.75
## (WaterBrush.POND_COLOR). Lake or lake light, thinner, over the tan bed mixed to grey or mint
## (card arrival-preview round 7); this reads as water over grass and sand alike.
const LAKE_SHALLOW := Color("#66BFEB")
const MOSS_LIGHT := Color("#A6D58A")
const MADDER_LIGHT := Color("#FF928C")
const OCHRE_LIGHT := Color("#F5C766")

# -- Shared --
## The morning sky: the BACKDROP role's flat colour (the transition overlay's fade) and the
## biome pictures' sky. The screens outside play stand on PaintedBackdrop.
const SKY_TOP := Color("#A8D2E8")
const SKY_LOW := Color("#F4DDB4")
## The stop-play scrim (C4), used with blur.
const SCRIM := Color("#2B2140", 0.30)
## A sheet's and a card's shadow on paper: the scrim's plum (the warm brown of the first
## recommendation read as a beige lip over the sky; the pebble's shade green, G above R, read
## grey on the cream, UI mix card 2 round 3). The pebble keeps its board shade (PEBBLE_SHADOW).
const SHADOW_REST := Color("#2B2140", 0.20)
const SHADOW_LIFTED := Color("#2B2140", 0.28)
## Under glass: a plum near-black rather than pure black (C4).
const SHADOW_GLASS := Color("#0E0B14", 0.25)
## A map picture developing in (PictureDevelop): the blank print paper it rises from (the
## develop shader's `paper`), and the cream a placeholder turns to before it lifts off, the
## paper a shade warmer so the lift never reads paler or greyer than either.
const PRINT_PAPER := Color(0.97, 0.93, 0.84)
const PRINT_WASH := Color(0.98, 0.925, 0.81)

# -- Role names --
const SURFACE := &"surface"
## A big sheet that holds rows (a drawer's pane, the token browser): cream on both leaves, where
## the glass leaf's SURFACE is the parchment pebble.
const PANE := &"pane"
const SURFACE_RAISED := &"surface_raised"
const SURFACE_INSET := &"surface_inset"
## Hover and press wash a raised control deeper, never lighter (C6), on paper and on glass.
const SURFACE_HOVER := &"surface_hover"
const SURFACE_PRESS := &"surface_press"
## A pebble pressed: a step past SURFACE_PRESS, which is a pebble's hover.
const SURFACE_DEEP := &"surface_deep"
const EDGE := &"edge"
## An unfilled slider or switch track: unlike EDGE it carries meaning, so it holds 3:1.
const TRACK := &"track"
const TEXT := &"text"
const TEXT_SOFT := &"text_soft"
## The words and glyphs of a control that cannot act (INK_OFF, INK_OFF_DEEP on the parchment).
const TEXT_OFF := &"text_off"
## Sunflower means do: the primary action's fill and the count badge, ink words on it. Never
## focus (FOCUS) and never a selection.
const ACCENT := &"accent"
const ACCENT_HOVER := &"accent_hover"
const ACCENT_PRESS := &"accent_press"
const ON_ACCENT := &"on_accent"
## What is: on-states, the rail indicator, a value changed from default. Ink on both leaves
## (round 10: no blue state marks anywhere); small glyphs (checks, switches) fill with it.
const STATE := &"state"
const STATE_HOVER := &"state_hover"
const STATE_PRESS := &"state_press"
const ON_STATE := &"on_state"
## A selected tile or list row: an ink fill with cream words on both leaves.
const SELECTED := &"selected"
const SELECTED_HOVER := &"selected_hover"
const ON_SELECTED := &"on_selected"
## The highlight behind selected text in a LineEdit or TextEdit, under the field's own TEXT
## (text keeps its colour). Opaque, so the well under it cannot muddy it: ink's hue washed
## pale, the same on both leaves since both carry ink words.
const SELECTION := &"selection"
const SUCCESS := &"success"
## Warning icons and marks: 3:1 on every surface they sit on. Their words stay TEXT.
const WARNING := &"warning"
## The warning chip's fill, ink words on it (like DANGER_FILL beside DANGER).
const WARNING_FILL := &"warning_fill"
## Destructive text and icons; DANGER_FILL is the danger-confirm button only.
const DANGER := &"danger"
const DANGER_FILL := &"danger_fill"
## The danger button's hover and press: a step deeper each, so it answers the pointer like
## every other button (C6).
const DANGER_FILL_HOVER := &"danger_fill_hover"
const DANGER_FILL_PRESS := &"danger_fill_press"
const ON_DANGER := &"on_danger"
## The keyboard focus ring: ink, drawn as an offset double ring (a cream gap, then ink, both
## outside the control; FocusRingStyle), so it reads against the control and against the
## board or sheet behind it, and tells focus from an ink selection by its shape. Never the
## fill hue (a warm ring read as a validation error and a second primary) and never sky.
const FOCUS := &"focus"
## The cream gap inside the focus ring.
const FOCUS_GAP := &"focus_gap"
const SHADOW := &"shadow"
## A solid backdrop that replaces the table rather than dims it (the lobbies).
const BACKDROP := &"backdrop"

## The sheet: cream paper, pebble controls (parchment) on it, inset cards and fields.
const PAPER_ROLES := {
	SURFACE: SHEET,
	PANE: SHEET,
	SURFACE_RAISED: PARCHMENT,
	SURFACE_INSET: CARD_INSET,
	SURFACE_HOVER: PARCHMENT_HOVER,
	SURFACE_PRESS: PARCHMENT_PRESS,
	SURFACE_DEEP: PARCHMENT_DEEP,
	EDGE: PEBBLE_SHADOW,
	TRACK: TRACK_INK,
	TEXT: INK,
	TEXT_SOFT: INK_SOFT,
	TEXT_OFF: INK_OFF,
	ACCENT: SUNFLOWER,
	ACCENT_HOVER: SUNFLOWER_HOVER,
	ACCENT_PRESS: SUNFLOWER_PRESS,
	ON_ACCENT: INK,
	STATE: INK,
	STATE_HOVER: INK_HOVER,
	STATE_PRESS: INK_PRESS,
	ON_STATE: SHEET,
	SELECTED: INK,
	SELECTED_HOVER: INK_HOVER,
	ON_SELECTED: SHEET,
	SELECTION: INK_TINT,
	SUCCESS: PINE,
	WARNING: OCHRE_INK,
	WARNING_FILL: OCHRE,
	DANGER: BRICK,
	DANGER_FILL: MADDER,
	DANGER_FILL_HOVER: MADDER_HOVER,
	DANGER_FILL_PRESS: MADDER_PRESS,
	ON_DANGER: SHEET,
	FOCUS: INK,
	FOCUS_GAP: SHEET,
	SHADOW: SHADOW_REST,
	BACKDROP: SKY_TOP,
}

## The pebble: opaque parchment with ink words over the board, its fields and tiles inset.
const GLASS_ROLES := {
	SURFACE: PARCHMENT,
	PANE: SHEET,
	SURFACE_RAISED: PARCHMENT_RAISED,
	SURFACE_INSET: CARD_INSET,
	SURFACE_HOVER: PARCHMENT_HOVER,
	SURFACE_PRESS: PARCHMENT_PRESS,
	SURFACE_DEEP: PARCHMENT_DEEP,
	EDGE: PEBBLE_SHADOW,
	TRACK: TRACK_INK,
	TEXT: INK,
	TEXT_SOFT: PEBBLE_SOFT,
	TEXT_OFF: INK_OFF_DEEP,
	ACCENT: SUNFLOWER,
	ACCENT_HOVER: SUNFLOWER_HOVER,
	ACCENT_PRESS: SUNFLOWER_PRESS,
	ON_ACCENT: INK,
	STATE: INK,
	STATE_HOVER: INK_HOVER,
	STATE_PRESS: INK_PRESS,
	ON_STATE: SHEET,
	SELECTED: INK,
	SELECTED_HOVER: INK_HOVER,
	ON_SELECTED: SHEET,
	SELECTION: INK_TINT,
	SUCCESS: PINE,
	WARNING: OCHRE_INK,
	WARNING_FILL: OCHRE,
	DANGER: BRICK,
	DANGER_FILL: MADDER,
	DANGER_FILL_HOVER: MADDER_HOVER,
	DANGER_FILL_PRESS: MADDER_PRESS,
	ON_DANGER: SHEET,
	FOCUS: INK,
	FOCUS_GAP: SHEET,
	SHADOW: PEBBLE_SHADOW,
	BACKDROP: Color("#1E1A28"),
}


## The colour `role` (one of the role names above) resolves to for `control`: the glass
## token under a glass root, the paper token elsewhere.
static func of(control: Control, role: StringName) -> Color:
	assert(PAPER_ROLES.has(role), "ThemeColors: unknown role %s" % role)
	return control.get_theme_color(role, TYPE)


## The theme every UI root shown while play continues sets on itself (UI_TASTE.md C8).
static func glass_theme() -> Theme:
	return load(GLASS_THEME_PATH) as Theme


## The project default theme, for anything that stops play.
static func paper_theme() -> Theme:
	return load(PAPER_THEME_PATH) as Theme
