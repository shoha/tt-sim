class_name SettingsSpec
extends RefCounted

## The Settings menu's information architecture as data: which tab each setting sits in, in what
## order, and the one plain sentence on its card. SettingsLayout reads this when the menu opens
## and lays one SettingCard per row (UI mix card 3, the owner's "Good: build it" on the mix's
## Settings: tabs across the top, one card per setting, changes apply at once).
##
## To add a row (a card that brings a new setting):
## 1. Declare the row in settings_menu.tscn as the existing rows are: an HBoxContainer with a
##    Label first (the card's title) and the control after it (a unique name on the control, the
##    one the code reads). It can sit anywhere under a tab's Content.
## 2. Add `{"row": "<the row's node name>", "desc": "<one plain sentence>"}` to its tab below, in
##    reading order. Optional keys:
##    - `"title"`: the card's title when the row's own label would not read alone on its card.
##    - `"desc_node"`: adopt an existing Label as the sentence (text the code updates).
##    - `"derived": true`: the control only shows other rows' values (the Quality preset), so a
##      section reset leaves it to refresh itself.
##    - `"attach": true`: a row the code shows and hides (the Quality note) goes under the card
##      above it, below its sentence.
##    - `"foldout"`: the card stays inside that Foldout (Display's Advanced).
##    - `"steps": true`: an OptionButton shown as a stepped slider (Text size, Render scale; an
##      Auto choice becomes a pill beside it, SettingsMirrors); one of four
##      choices or fewer with short words shows as segmented pills on its own (SettingsMirrors).
##    - `"bare": true`: a block that is not a setting (the shortcut list) stands without a card;
##      `"note": true`: a Label that is a line of text (the About credits), likewise.
## 3. Read and write the control in SettingsValues.write / show_saved (behind SettingsMenu's
##    _write_values / _show_saved_values), and give it a default in SettingsValues.show_defaults:
##    "Reset this section" reads those.
## A row the table does not list is still shown: SettingsLayout puts it on a card at the end of
## its tab, so a missed line never loses a setting.

## Each tab's rows in reading order. Tab order and icons live in SettingsMenu.SECTIONS.
const TABS := {
	"Display":
	[
		{"row": "Fullscreen", "desc": "Fill the whole screen. F11 switches it at any time."},
		{
			"row": "RenderScale",
			"steps": true,
			"desc": "How many pixels the board draws. Lower is faster on a slow card; menus stay sharp.",
		},
		{
			"row": "Quality",
			"derived": true,
			"desc": "One choice for shadows, ambient occlusion and render scale.",
		},
		{"row": "QualityNoteRow", "attach": true},
		{
			"row": "ShadowQuality",
			"desc": "How soft shadow edges are. Higher looks smoother and costs more.",
		},
		{
			"row": "Look",
			"desc": "How the board is lit and coloured on your screen: Painted (default) or Classic.",
		},
		{
			"row": "TokenShading",
			"desc": "Painted matches tokens to the board; Original keeps each model's own shading.",
		},
		{"row": "LofiFilter", "desc": "A soft, low-resolution pixel look over the 3D view."},
		{
			"row": "VSync",
			"desc": "Match your screen's refresh rate so it never tears. Off has the least delay.",
		},
		{
			"row": "TokenGhost",
			"desc": "Show a see-through outline of a token hidden behind trees, rocks or walls.",
		},
		{
			"row": "TokenPins",
			"desc": "Always keeps a pin over every token; Top-down only shows it from a high view.",
		},
		{
			"row": "EyeSmoothing",
			"desc": "Smooth edges when walking the table at eye level. Turn off if that runs slowly.",
		},
		{
			"row": "ShadowCascades",
			"desc": "How the sun's shadows are split by distance. Blended is smoothest, Single fastest.",
		},
		{
			"row": "Antialiasing",
			"desc": "Smooths jagged edges on foliage. x4 is smoothest and uses more graphics memory.",
		},
		{
			"row": "FoliageEdges",
			"desc": "Smooth feathers leaf and grass edges; Fast keeps them crisp and draws faster.",
		},
		{
			"row": "WaterQuality",
			"desc": "Ripple detail and see-through refraction in water. Lower is faster.",
		},
		{
			"row": "GroundDetail",
			"desc": "How much of the ground is drawn once and reused. Fewer levels use less memory.",
		},
		{
			"row": "IdleThrottle",
			"desc": "Slow the game while its window is in the background, to save power and heat.",
		},
		{
			"row": "CellTintOpacity",
			"title": "Grid shading",
			"desc": "How strongly each grid cell is shaded. At 0 only the lines show.",
		},
		{"row": "LineThickness", "title": "Grid lines", "desc": "How heavy the grid lines are."},
		{
			"row": "FadeDistance",
			"title": "Grid reach",
			"desc": "How far from the middle of the view the grid reaches before it fades.",
		},
		{
			"row": "SSAO",
			"foldout": "Advanced",
			"desc": "Soft shading in corners and crevices. Uses more of the graphics card.",
		},
		{
			"row": "SSR",
			"foldout": "Advanced",
			"desc": "Nearby things reflect in shiny surfaces such as water. Uses more graphics power.",
		},
		{
			"row": "SDFGI",
			"foldout": "Advanced",
			"desc": "Light bounces between surfaces for richer lighting. Uses much more graphics power.",
		},
		{
			"row": "RendererMethod",
			"foldout": "Advanced",
			"desc": "Which graphics backend runs the game. Default suits most; it takes effect on restart.",
		},
	],
	"Sound":
	[
		{
			"row": "MasterVolume",
			"desc": "How loud everything is. The sliders below sit under this one.",
		},
		{"row": "MusicVolume", "desc": "Background music."},
		{
			"row": "SFXVolume",
			"desc": "Tokens being picked up, moved and dropped, and the table itself.",
		},
		{"row": "UIVolume", "desc": "Clicks, ticks and the sounds menus make as they open."},
	],
	"Controls":
	[
		{
			"row": "InputDevice",
			"desc": "Which key names the hints show. Auto follows the device you used last.",
		},
		{"row": "ControlsList", "bare": true},
	],
	"Interface":
	[
		{
			"row": "InterfaceSize",
			"title": "Text size",
			"steps": true,
			"desc": "How large menus and text are. Auto suits this screen.",
		},
		{
			"row": "ReduceMotion",
			"desc": "Menus fade instead of sliding. Follows your system's setting too.",
		},
		{
			"row": "WindMotion",
			"desc": "How much plants, cloth and weather sway in the wind. At 0 everything holds still.",
		},
	],
	"Network":
	[
		{
			"row": "P2PEnabled",
			"desc": "When a map needs an asset with no download link, fetch it straight from the host.",
		},
		{"row": "ClearCache", "desc_node": "CacheInfo"},
	],
	"About":
	[
		{"row": "AboutVersion"},
		{
			"row": "Prereleases",
			"desc": "Test builds arrive early and may be unstable. Leave off unless you want to try them.",
		},
		{"row": "CheckUpdates", "desc_node": "UpdateStatus"},
		{"row": "Licences", "desc_node": "LicencesInfo"},
		{"row": "AboutCopyright", "note": true},
		{"row": "CoreCredit", "note": true},
	],
}

## The scene's tabs that are renamed (the mix's words), merged into another tab, or left out.
const RENAMED := {"Audio": "Sound", "Graphics": "Display", "Accessibility": "Interface"}
const MERGED := {"Grid": "Display", "Updates": "About"}
## Rows that are not shown: VersionInfo said the version the About card says.
const HIDDEN := ["VersionInfo"]
## Rows a Steam build hides (Steam updates the game itself).
const STEAM_HIDDEN := ["Prereleases", "CheckUpdates"]

## Controls whose change saves and applies through their own handler (Interface size, Reduce
## motion, the prerelease channel and the input device). Their defaults are not part of
## _show_defaults.
const LIVE_DEFAULTS := {
	"InterfaceSizeOption": InterfaceSize.AUTO,
	"ReduceMotionCheck": false,
	"PrereleasesCheck": false,
	"InputDeviceOption": 0,
}

## Every change applies at once and is saved (UI mix card 3, "Changes apply at once"). The rows
## the board previews cheaply apply through SettingsApply.preview; these go through the whole of
## SettingsApply.all instead (a window mode, a renderer, a resize or a shader warm-up), once per
## change and never per slider tick.
const FULL_APPLY := [
	"FullscreenCheck",
	"VSyncCheck",
	"RenderScaleOption",
	"AntialiasingOption",
	"FoliageEdgesOption",
	"ShadowCascadesOption",
	"GroundDetailOption",
	"IdleThrottleCheck",
	"EyeSmoothingCheck",
	"LookOption",
	"RendererMethodOption",
	"P2PEnabledCheck",
]

## Display changes that can strand a player (a window mode, a render scale too low to read, a
## renderer): they apply at once and offer Undo in a toast, which puts the previous value back.
const UNDO_ROWS := {
	"FullscreenCheck": "Fullscreen changed",
	"RenderScaleOption": "Render scale changed",
	"RendererMethodOption": "Renderer changes on the next start",
}
