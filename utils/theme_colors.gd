class_name ThemeColors
extends RefCounted

## The one colour role table (docs/UI_TASTE.md C1), Painted Table tokens. Two layers:
##
## - Tokens are the raw palette below (PAPER, INK, PERSIMMON, GLASS, CHALK, EMBER ...),
##   sizes and ratios from the 2026-10-09 theme recommendation. Only the theme scripts and
##   3D tints read tokens directly.
## - Roles are what UI code asks for: TEXT, TEXT_SOFT, ACCENT, STATE ... Each theme leaf
##   maps every role to its own token (PAPER_ROLES for anything that stops play,
##   GLASS_ROLES for anything shown while play continues) and writes the map into the
##   theme as colour items of theme type TYPE. Code reads a role through the control it
##   colours, `ThemeColors.of(control, ThemeColors.TEXT_SOFT)`, and so gets ink_soft under
##   paper and chalk_soft under glass. Prefer a theme variation (Caption, BodyState,
##   Primary ...) over reading a role; read a role only to draw or tint by hand.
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
const INK := Color("#2B2335")
const INK_SOFT := Color("#5C5066")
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
## Shadows are ink-tinted: the warm brown of the first recommendation read as a beige lip
## over the sky.
const SHADOW_REST := Color("#2B2335", 0.16)
const SHADOW_LIFTED := Color("#2B2335", 0.22)
## Under glass: a plum near-black rather than pure black (C4).
const SHADOW_GLASS := Color("#0E0B14", 0.25)

# -- Role names --
const SURFACE := &"surface"
const SURFACE_RAISED := &"surface_raised"
const SURFACE_INSET := &"surface_inset"
## Hover and press wash a raised control deeper, never lighter (C6), on paper and on glass.
const SURFACE_HOVER := &"surface_hover"
const SURFACE_PRESS := &"surface_press"
const EDGE := &"edge"
## An unfilled slider or switch track: unlike EDGE it carries meaning, so it holds 3:1.
const TRACK := &"track"
const TEXT := &"text"
const TEXT_SOFT := &"text_soft"
## Warm means do: the primary action's fill and the unsaved dot. Never focus (FOCUS).
const ACCENT := &"accent"
const ACCENT_HOVER := &"accent_hover"
const ACCENT_PRESS := &"accent_press"
const ON_ACCENT := &"on_accent"
## Cool means is: on-states, the rail indicator, a value changed from default, and on glass
## the text and lines of state (the selected ring). Small glyphs (checks, switches) fill
## with it; a large selected surface fills with SELECTED instead.
const STATE := &"state"
const STATE_HOVER := &"state_hover"
const STATE_PRESS := &"state_press"
const ON_STATE := &"on_state"
## A selected tile or list row. Lake on both leaves: on glass lake_light as a fill outshone
## the board (a 0.49 luminance tile over a board peaking at 0.40), so glass fills deep lake
## with chalk text and draws its STATE ring around it.
const SELECTED := &"selected"
const SELECTED_HOVER := &"selected_hover"
const ON_SELECTED := &"on_selected"
## The highlight behind selected text in a LineEdit or TextEdit, under the field's own TEXT
## (text keeps its colour). Opaque, so the well under it cannot muddy it: a pale lake tint
## on paper, deep lake on glass (chalk on it 5.6:1).
const SELECTION := &"selection"
const SUCCESS := &"success"
## The warning chip's fill (ink text on it); on glass it also reads as text.
const WARNING := &"warning"
## Destructive text and icons; DANGER_FILL is the danger-confirm button only.
const DANGER := &"danger"
const DANGER_FILL := &"danger_fill"
## The danger button's hover and press: a step deeper each, so it answers the pointer like
## every other button (C6).
const DANGER_FILL_HOVER := &"danger_fill_hover"
const DANGER_FILL_PRESS := &"danger_fill_press"
const ON_DANGER := &"on_danger"
## The keyboard focus ring. Focus is a state, so it is lake (about 6:1 on paper) or
## lake_light on glass, never a control's fill hue: a persimmon ring read as a validation
## error and as a second primary.
const FOCUS := &"focus"
const SHADOW := &"shadow"
## A solid backdrop that replaces the table rather than dims it (the lobbies).
const BACKDROP := &"backdrop"

const PAPER_ROLES := {
	SURFACE: PAPER,
	SURFACE_RAISED: PAPER_RAISED,
	SURFACE_INSET: PAPER_INSET,
	SURFACE_HOVER: PAPER_HOVER,
	SURFACE_PRESS: PAPER_INSET,
	EDGE: PAPER_EDGE,
	TRACK: PAPER_TRACK,
	TEXT: INK,
	TEXT_SOFT: INK_SOFT,
	ACCENT: PERSIMMON,
	ACCENT_HOVER: PERSIMMON_HOVER,
	ACCENT_PRESS: PERSIMMON_PRESS,
	ON_ACCENT: PAPER,
	STATE: LAKE,
	STATE_HOVER: LAKE_HOVER,
	STATE_PRESS: LAKE_PRESS,
	ON_STATE: PAPER,
	SELECTED: LAKE,
	SELECTED_HOVER: LAKE_HOVER,
	ON_SELECTED: PAPER,
	SELECTION: LAKE_TINT,
	SUCCESS: SEA_GREEN,
	WARNING: OCHRE,
	DANGER: MADDER,
	DANGER_FILL: MADDER,
	DANGER_FILL_HOVER: MADDER_HOVER,
	DANGER_FILL_PRESS: MADDER_PRESS,
	ON_DANGER: PAPER,
	FOCUS: LAKE,
	SHADOW: SHADOW_REST,
	BACKDROP: SKY_TOP,
}

const GLASS_ROLES := {
	SURFACE: GLASS,
	SURFACE_RAISED: GLASS_RAISED,
	SURFACE_INSET: GLASS_RAISED,
	SURFACE_HOVER: Color("#2A2436", 0.94),
	SURFACE_PRESS: Color("#211C2C", 0.96),
	EDGE: GLASS_RIM,
	TRACK: GLASS_TRACK,
	TEXT: CHALK,
	TEXT_SOFT: CHALK_SOFT,
	ACCENT: EMBER_FILL,
	ACCENT_HOVER: EMBER_HOVER,
	ACCENT_PRESS: EMBER_PRESS,
	ON_ACCENT: INK,
	STATE: LAKE_LIGHT,
	STATE_HOVER: LAKE_LIGHT_HOVER,
	STATE_PRESS: LAKE_LIGHT_PRESS,
	ON_STATE: INK,
	SELECTED: LAKE,
	SELECTED_HOVER: LAKE_HOVER,
	ON_SELECTED: CHALK,
	SELECTION: LAKE,
	SUCCESS: MINT,
	WARNING: OCHRE_LIGHT,
	DANGER: MADDER_LIGHT,
	DANGER_FILL: MADDER,
	DANGER_FILL_HOVER: MADDER_HOVER,
	DANGER_FILL_PRESS: MADDER_PRESS,
	ON_DANGER: CHALK,
	FOCUS: LAKE_LIGHT,
	SHADOW: SHADOW_GLASS,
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
