class_name PainterSheet
extends RefCounted

## The painted look's sheet: the tones of every mood, keyed by the sun's height (docs/systems/
## painter.md). Pure functions over plain data, no scene tree; the scene host (PainterScene) and
## the tests read it, and so do the ground, plant and building painters.
##
## The model. A sheet is text in the painter's own dialect (comments /* */, `name: value;`
## declarations, colors as `oklch(L C H)` or `#rrggbb`, `var(--token)` references):
##   sheet := ( ":world" "{" decl* "}" | "@mood" name "{" world? key* "}" )*
##   key   := "@key" (high | low | night) elevation-degrees "{" decl* "}"
## A mood holds up to three keyframes, each a complete tone set for one sun height: `high` (a
## midday sun), `low` (the sun near the horizon) and `night` (the sun under it). The resolver
## blends the two keyframes either side of the level's sun elevation (smoothstep in elevation,
## then OKLCH by the short way round the hue circle), and holds the end keyframes past their
## elevations. The sun's DIRECTION is never in the sheet: the level's time of day or manual sun
## sets it, and the painter only reads its elevation.
##
## Tones tuned for one sun per mood break at other suns (cold front walls, magenta roofs at a low
## sun), so an open-sky mood needs all three keyframes.
##
## Two kinds of mood. An open-sky mood follows the level's sun through its keyframes. An ENCLOSED
## mood (`enclosed: 1` in its `:world` block: a dungeon, a tavern, a cave) has no sun and no clock:
## exactly one keyframe, `high`, held at every hour, and a dim fixed key from `key-el` degrees up
## at azimuth `key-az` (PainterScene aims it), so forms still turn and nothing is black; the light
## of such a place comes from its light pools (LightPoolField). clock_elevation() is the elevation
## every reader of an enclosed mood takes.
##
## A HELD mood (`held: 1`: the editing light) keeps the open sky, its far ground and its air, but
## holds its light as an enclosed mood does: one `high` keyframe at every hour and the key fixed at
## key-el and key-az (is_still()). `cast-shadow` is the share of the level's shadow darkness the key
## casts, so a mood can light the board with no cast shadows at all.
##
## Families and tints. A mood may be a FAMILY of tinted members:
##   mood  := "@mood" name "{" world? key* tint* "}"
##   tint  := "@tint" name "{" world? ( "@key" keyname "{" decl* "}" )* "}"
## The family states what its members share (its `:world`, its keyframes); each tint is one member,
## the mood `<family>.<tint>` (TINT_MARK), and overrides numbers and roles over the whole family:
## the tint's `:world` declarations win over the family's `:world` AND its keyframes, and a tint's
## `@key high { ... }` (no elevation: the family's keyframe sets it) wins over that keyframe; a
## tint's dusk and blue keys start from its own low and night keys (INHERITS), as a mood's do. A
## family with tints is not itself a mood: only its members are, so every reader (RenderStyle, the
## scene host, the painters) takes the member's id as it takes any mood's. The lint reads each
## member as a whole mood, and also reports a tint not in MOODS, a tint key the family lacks and a
## tint declaration that names no role, number or `--` token.
##
## Defaults. A keyframe must set every COLOR_ROLES and NUMBER_PROPS entry. The DEFAULT_ROLES and
## DEFAULT_NUMBERS (the ground's and the plants' extra tones, the tone ramp, the thinning) may
## instead come from a declaration of the same name, without `--`, in the mood's `:world` block,
## else in the sheet's: keyframe, then mood, then sheet. The lint checks each resolves.

## The moods a sheet must define (RenderStyle maps the environment presets onto them).
## `enclosed_provisional` is the enclosed mood used by enclosed biomes and the five indoor presets.
## `editing` is the held, shadowless daylight of the bright_editor preset. The Otherworld family's
## two tints are the realms of the hell and ethereal presets: Ember and Fey.
const MOODS: Array[String] = [
	"summer",
	"dusk",
	"grimdark",
	"winter",
	"autumn",
	"enclosed_provisional",
	"editing",
	"otherworld.ember",
	"otherworld.fey",
]
## The mark between a family's name and its tint's in a member mood's id (`otherworld.ember`).
const TINT_MARK := "."
## Keyframe names, lowest sun first. `blue` (the blue hour at the horizon) and `dusk` (the last of
## the sun, held from the low key) are optional: a mood without them blends low into night.
const KEYS: Array[String] = ["night", "blue", "dusk", "low", "high"]
## The keyframes every mood must set.
const REQUIRED_KEYS: Array[String] = ["night", "low", "high"]
## An optional keyframe starts from its neighbor's declarations and sets only what differs (the
## dusk key holds the low key's grade, the blue key is the night's palette before the moon).
const INHERITS: Dictionary = {"dusk": "low", "blue": "night"}
## Color roles every keyframe sets. The environment uses sun, sky, horizon, ambient and haze;
## the rest are the tones the ground, plants, trees and roofs are painted with.
const COLOR_ROLES: Array[String] = [
	"sun",
	"sky",
	"horizon",
	"ambient",
	"haze",
	"ground",
	"leaf",
	"bark",
	"stone",
	"path",
	"roof-clay",
	"roof-slate",
	"roof-shingle",
	"roof-turf",
	"roof-thatch",
]
## Number properties every keyframe sets: the sun's and the ambient light's energy.
const NUMBER_PROPS: Array[String] = ["sun-energy", "ambient-energy"]
## Color roles a keyframe may leave to a `:world` default (see the header): the ground's forest
## floor and shore, the grass, the ground's pale drift and fallen-leaf marks, the six flower
## accents (PainterFlowerHue.ROLES), the conifers' needles and a bare season's clinging
## dry leaves (PainterTreeTones), and the
## buildings' walls and timber (PainterBuildings: plaster, a stone wall, log and board walls, the
## beams, frames and doors) and the water's (PainterWater: the three depth bands of the wash, the
## lighter and the darker stroke, the white water, the sun's glint and the ice), and the valley
## air's (PainterScene.valley_air_color: the air that settles in the map's hollows, by the hour),
## and the light pools' room palette (pool-shade, pool-mid, pool-lit, pool-core: what every
## surface under an enclosed mood's pools is repainted in, LightPoolField.palette_of), and the
## motes' own color, which the key light's color multiplies (PainterLife: a gold dust, sparks, a
## fey glow), and the fire's (PainterFireTint: the day smoke's lit and shade sides, smoke and
## smoke-shade, and the flames' cream heart, flame-core; each drawn only as far as its share,
## smoke-tint and flame-core-tint, takes it).
const DEFAULT_ROLES: Array[String] = [
	"mote",
	"valley-air",
	"needle",
	"plaster",
	"wall-stone",
	"wall-log",
	"wall-boards",
	"timber",
	"floor",
	"shore",
	"grass",
	"drift",
	"litter",
	"flower-gold",
	"flower-rose",
	"flower-violet",
	"flower-white",
	"flower-red",
	"flower-blue",
	"dry-leaf",
	"water-shallow",
	"water-mid",
	"water-deep",
	"water-lit",
	"water-shade",
	"water-foam",
	"water-glint",
	"water-ice",
	"pool-shade",
	"pool-mid",
	"pool-lit",
	"pool-core",
	"smoke",
	"smoke-shade",
	"flame-core",
]
## Numbers a keyframe may leave to a `:world` default. The tone ramp (PainterTones.ramp: how a
## role's shade and lit colors are drawn from it, the ground's own ramp under `ground-`), the
## plants' light steps (tone-lo, tone-hi, N.L thresholds), the thinning of grass and flowers in
## groups (keep-*: the share kept, keep-freq-*: 1/m of the world noise that groups them; keep-litter
## the fallen leaves' and twigs' share, 0 under winter's snow, grouped by the grass's noise), the
## camera pitch in degrees below which a meadow tuft keeps its cards rather than its painted mark
## (grass-mark-pitch, PainterGrassMarks: 0 marks at every pitch), the
## flowers' value drifts (flower-mix, 1/m), the flowers' painted marks
## (painter_flower_marks.gdshaderinc: flower-head, a head's width in meters; flower-floor, its least
## width in pixels; flower-thin and flower-bud, the shares of a clump's heads left out and drawn as
## small buds; flower-own, the share of a plant's heads in its own color; flower-far-lo and
## flower-far-hi, the pixel footprints in meters between which a mound's heads blend into one
## cushion), and the ground's brush marks (marks: the share of
## cells that hold one, mark-thin: how far a flat area thins them, drift-marks and litter-marks:
## how much of the small marks, patches: the block-in's variation, mark-px-*: the pixel footprints
## in meters between which a mark fades out, cut: the shadow step's wiggle). The painted trees'
## own (PainterTreeTones): a crown's shade hue, pull and keep and lit pull and a stem's shade pull
## and keep in place of the species' (crown-*, bark-*), how much less deep a stem's shade is than
## a role's (bark-shade-lift), a crown's lit step's extra lift and chroma factor and its shade's
## extra lift (crown-lit-lift, crown-lit-chroma, crown-shade-lift), the share of a crown's up side
## the frost deposit takes (crown-deposit), the share of a broadleaf's leaf clumps it keeps
## (leaf-keep, 1 in leaf; each species falls by its leaf role's `fall` from tree_roles.json), how
## far a crown's kept leaves turn to the `dry-leaf` color (leaf-turn) and how much less deep a
## turned leaf's shade is (dry-shade-lift: the share of its lightness it keeps more), how much of
## its own chroma it keeps and how far it pulls to the crowns' shade hue (dry-shade-keep,
## dry-shade-pull), how much heavier the snow lies on a conifer's boughs
## (needle-snow, times its `settle`), the share of the leaf's lightness and chroma a bush takes
## on the crowns' ramp (bush-value, bush-chroma) and its hue turn from the leaf in degrees
## (bush-turn), and how far a sun's cast shadow steps a
## tree into its cool tint (tree-cast).
## The buildings' (PainterBuildings), all relative to the mood's ramp so one value
## serves every mood and sun: walls' shade hue turned from the mood's shade-hue (wall-shade-turn,
## degrees), their pull as a share of its shade-pull (wall-pull, stone walls and chimneys
## stone-pull) and their shade that much less deep (wall-shade-lift); the roofs' pull share and
## lift (roof-pull, roof-shade-lift); timber's
## own turn and pull share (timber-shade-turn, timber-pull: a brown turned toward the violet
## shade goes the short way through red to maroon); and the share of the mood's lit-lift and
## lit-pull every building role takes (building-lit: a pale wall under the full lift is white);
## and how much of a roof lies under snow (roof-snow, 0 to 1, in the drift role's color); the share
## of a recipe paint's hue turn a roof takes (paint-turn, 0 to 1: 1 the whole turn).
## The fire's (PainterFireTint): the share of the smoke and smoke-shade roles the day smoke takes
## over the smoke shader's own tones (smoke-tint, 0 to 1) and the share of the flame-core role the
## flames' heart takes over its own cream (flame-core-tint, 0 to 1).
## The biome tones derived from a keyframed role (GroundRoles.DERIVED): per name a target
## hue (degrees), a chroma factor and a lightness shift, so a dry biome's straw, an ash ground and
## a baked earth follow the mood and the sun the role they come from follows: dry- from `ground`,
## drygrass- from `grass`, ash- from `stone`, earth- from `path`.
## The ground's path surfaces and cliff stone (PainterGroundPaths): how far a path surface's own
## measured color moves the path tone (path-own, 0 to 1); the cliff stone's hue turn from
## `stone` (cliff-turn, degrees), chroma factor and lightness shift (cliff-chroma, cliff-lift), the
## share of the ground's shade pull its shade takes and how much less deep it is (cliff-pull,
## cliff-shade-lift), the light on a cliff's top edge and the dark at its foot (cliff-edge, a
## value step) and the faces' bands (cliff-strata, 0 to 1). The polish: the share of the bare
## rock's own chroma and hue a mood's cliff takes over its stone's (cliff-own, 0 to 1: winter's,
## whose blue stone would paint a badlands tier blue), the snow cap on a cliff's lip
## (cliff-snow, 0 to 1), how far its foot and its lit face go to its shade color (cliff-foot,
## cliff-face) and the lip's gold tint (cliff-warm); a path under snow lifted toward the snow and
## dusted at its edge (path-dust, 0 to 1). The meadow's swathes (PainterMeadowSwathes): the share
## of the meadow under gold and under moss (gold-share, moss-share) and each one's hue turn from
## `ground` (degrees), chroma factor and lightness shift (gold-turn, gold-chroma, gold-lift,
## moss-turn, ...), the reddest hue the gold may take (gold-hue-min: a yellow-green dusk or
## autumn ground turned by gold-turn read salmon) and the most of its tone a swathe takes over the
## meadow (swathe-mix, 0 to 1).
## The village fields (PainterFields): the tilled soil's hue, chroma factor and lightness shift
## from `path` (soil-hue, soil-chroma, soil-lift); how far a crop's own measured color moves the
## grass (crop-own, 0 to 1), a crop's lightness shift and chroma factor (crop-lift, crop-chroma);
## the share of snow over the rows (field-snow, 0 to 1: winter's).
## The water's (PainterWater, painter_water.gdshader): the share of the stroke lattice's cells that
## hold a stroke (water-strokes), a stroke's length in meters (water-stroke-len), its boil's period
## in seconds (water-boil), how much of the sun's side glints (water-glints), the wash's deepest
## alpha (water-opacity), the shore ribbon's width in meters (water-foam-width) and how far still
## water freezes (ice-over, 0 to 1: winter's).
## The painted key light (PainterScene.key_rotation; 0 leaves the level's sun as it is): the
## lowest elevation in degrees the key stands at while the sun is up (key-min), the highest
## (key-max: 90 lets it follow the sun to the top of the sky; a realm whose sun keeps to the lower
## sky lowers it, so the key rakes all day while the tones still follow the sun), and the moon's
## elevation in degrees, the key turned to the far side of the sky while the sun is under the
## horizon (moon-el). The fog's density (fog-density: below 0 the level's own stands; PainterScene)
## and how much of the sky it covers (fog-sky, 0 to 1: Godot's fog_sky_affect; below 0 the level's
## stands).
## The valley air's strength (valley-air-amount: how much of the air the lowest
## ground takes, 0 for none; PainterScene.valley_air_amount) and the far darks' (far-air-amount:
## how far the far ground's darks are drawn toward the sky's hue, 0 to 1; far_air_amount). The
## life in the air (PainterLife.life_amounts): the share of the sunlit motes that show
## (mote-amount, 0 to 1) and a mote's size as a factor on the shader's own (mote-size), the mist
## on the water while the sun stands east of noon (mist-amount)
## and after it (dusk-mist-amount). The share of a surface's own hue the light pools' shade and
## middle steps keep (pool-own-hue, 0 to 1). Under the pools, the strength of a token's soft
## contact shadow around its feet (pool-token-contact) and of its shadow cast away from the source
## that lights its feet most (pool-token-cast); PoolTokenShadows. Under the open sky, the strength
## of the soft cool mark a token's body sits on (token-seat), which a shadowless mood sets so a
## small token stays seated on the ground.
const DEFAULT_NUMBERS: Array[String] = [
	"fog-density",
	"fog-sky",
	"valley-air-amount",
	"far-air-amount",
	"mote-amount",
	"mote-size",
	"mist-amount",
	"dusk-mist-amount",
	"shade-hue",
	"shade-pull",
	"shade-depth",
	"shade-keep",
	"lit-hue",
	"lit-pull",
	"lit-lift",
	"hue-spread",
	"value-spread",
	"ground-shade-pull",
	"ground-shade-depth",
	"ground-shade-keep",
	"ground-lit-pull",
	"ground-lit-lift",
	"grass-shade-keep",
	"grass-lit-pull",
	"grass-lit-lift",
	"grass-hue-spread",
	"grass-value-spread",
	"ground-hue-spread",
	"ground-value-spread",
	"tone-lo",
	"tone-hi",
	"keep-grass",
	"keep-flower",
	"keep-litter",
	"keep-freq-grass",
	"keep-freq-flower",
	"grass-mark-pitch",
	"flower-mix",
	"flower-head",
	"flower-floor",
	"flower-thin",
	"flower-bud",
	"flower-own",
	"flower-far-lo",
	"flower-far-hi",
	"marks",
	"occ-pool",
	"occ-core",
	"occ-dark",
	"occ-soil",
	"occ-cool",
	"occ-shade",
	"base-dark",
	"mark-thin",
	"drift-marks",
	"litter-marks",
	"patches",
	"mark-px-lo",
	"mark-px-hi",
	"cut",
	"crown-shade-hue",
	"crown-shade-pull",
	"crown-shade-keep",
	"crown-lit-pull",
	"crown-lit-lift",
	"crown-lit-chroma",
	"crown-shade-lift",
	"crown-deposit",
	"leaf-keep",
	"leaf-turn",
	"dry-shade-lift",
	"dry-shade-keep",
	"dry-shade-pull",
	"needle-snow",
	"bush-value",
	"bush-chroma",
	"bush-turn",
	"bark-shade-pull",
	"bark-shade-keep",
	"bark-shade-lift",
	"tree-cast",
	"wall-shade-turn",
	"wall-pull",
	"stone-pull",
	"wall-shade-lift",
	"roof-pull",
	"roof-shade-lift",
	"timber-shade-turn",
	"timber-pull",
	"building-lit",
	"roof-snow",
	"paint-turn",
	"smoke-tint",
	"flame-core-tint",
	"dry-hue",
	"dry-chroma",
	"dry-lift",
	"drygrass-hue",
	"drygrass-chroma",
	"drygrass-lift",
	"ash-hue",
	"ash-chroma",
	"ash-lift",
	"earth-hue",
	"earth-chroma",
	"earth-lift",
	"cactus-hue",
	"cactus-chroma",
	"cactus-lift",
	"charcoal-hue",
	"charcoal-chroma",
	"charcoal-lift",
	"crossing-turn",
	"crossing-chroma",
	"crossing-value",
	"path-own",
	"cliff-turn",
	"cliff-chroma",
	"cliff-lift",
	"cliff-pull",
	"cliff-shade-lift",
	"cliff-edge",
	"cliff-strata",
	"cliff-own",
	"cliff-snow",
	"cliff-foot",
	"cliff-face",
	"cliff-warm",
	"path-dust",
	"gold-share",
	"gold-turn",
	"gold-chroma",
	"gold-lift",
	"gold-hue-min",
	"moss-share",
	"moss-turn",
	"moss-chroma",
	"moss-lift",
	"swathe-mix",
	"soil-hue",
	"soil-chroma",
	"soil-lift",
	"crop-own",
	"crop-lift",
	"crop-chroma",
	"field-snow",
	"water-strokes",
	"water-stroke-len",
	"water-boil",
	"water-glints",
	"water-opacity",
	"water-foam-width",
	"ice-over",
	"key-min",
	"key-max",
	"moon-el",
	"enclosed",
	"held",
	"cast-shadow",
	"key-el",
	"key-az",
	"pool-own-hue",
	"pool-token-contact",
	"pool-token-cast",
	"token-seat",
]
## Below this OKLCH chroma a color's hue is meaningless: a blend takes the other end's hue.
const GRAY_CHROMA := 0.02
## The sheets the game ships, by id.
const SHEETS_DIR := "res://painter/sheets/"

## A map's sheet id when its base ground states its paint: `<sheet>@<surface>` (floor_id()).
const FLOOR_MARK := "@"
## On a map whose base ground states its paint (an indoor floor: SurfacePaint), the loose stones
## belong to that floor: the `stone` role is pulled this far toward the floor's stone, which is the
## floor's own tone FLOOR_STONE_DARK darker in OKLCH lightness and at FLOOR_STONE_CHROMA of its
## chroma. So cave rubble is an umber gray, dungeon rubble a blue gray, crypt rubble a bone gray,
## and the scatter's rocks, with every other reader of the role, follow from the one sheet. The
## rest stays at the sheet's own stone, so a mood still moves it. The stone is darker than its
## floor because a rock's lit face takes the ramp's lift: at 0.06 darker (pull 0.85) a cave
## boulder's lit face rendered about (180, 170, 150) on its (114, 79, 52) floor, the brightest
## thing in the frame; at these numbers it renders (96, 79, 60).
const FLOOR_STONE_PULL := 0.9
const FLOOR_STONE_DARK := 0.16
const FLOOR_STONE_CHROMA := 0.7
## The frame key (an Array of role names) listing the roles a floor sheet tints (with_floor_stone):
## their ramps keep the tinted tone's hue in every step (keeps_own_hue(), PainterTones.ramp).
const FLOOR_ROLES_KEY := "floor-roles"

static var _cache: Dictionary = {}


## The sheet id a map with base ground `surface` is drawn with: `sheet_id` itself, or
## `<sheet_id>@<surface>` when that surface states its paint (PaletteLibrary.surface_paint), whose
## load_sheet() carries the floor's stone (FLOOR_STONE_PULL).
static func floor_id(sheet_id: String, surface: String) -> String:
	if surface.is_empty() or PaletteLibrary.surface_paint(surface).is_empty():
		return sheet_id
	return sheet_id + FLOOR_MARK + surface


## `compiled` with its `stone` role pulled toward the stone of a floor stated by `tones` (linear
## RGB, one or two: SurfacePaint), in every mood and key (FLOOR_STONE_PULL). Pure; `compiled` is
## not touched.
static func with_floor_stone(compiled: Dictionary, tones: Array) -> Dictionary:
	var mean := Color(0.0, 0.0, 0.0)
	for t: Variant in tones:
		mean += Color(float(t[0]), float(t[1]), float(t[2])) / float(tones.size())
	var floor_lch := lch_of_color(Color(mean.r, mean.g, mean.b).linear_to_srgb())
	var stone := Vector3(
		maxf(floor_lch.x - FLOOR_STONE_DARK, 0.05), floor_lch.y * FLOOR_STONE_CHROMA, floor_lch.z
	)
	var out := {}
	for mood: String in compiled:
		var frames: Array = []
		for frame: Dictionary in compiled[mood]:
			var copy := frame.duplicate()
			var lch: Dictionary = (frame["lch"] as Dictionary).duplicate()
			lch["stone"] = lerp_lch(lch["stone"], stone, FLOOR_STONE_PULL)
			copy["lch"] = lch
			copy[FLOOR_ROLES_KEY] = ["stone"]
			frames.append(copy)
		out[mood] = frames
	return out


## Whether `role` in `mood` of `compiled` is a floor's tinted role (with_floor_stone), whose ramp
## keeps its own hue in every step (PainterTones.ramp). False on every sheet the game ships.
static func keeps_own_hue(compiled: Dictionary, mood: String, role: String) -> bool:
	var frames: Array = compiled.get(mood, [])
	if frames.is_empty():
		return false
	return role in (frames[0] as Dictionary).get(FLOOR_ROLES_KEY, [])


## The compiled sheet `id` (painter/sheets/<id>.sheet), parsed, linted and cached; {} with an
## error pushed when it is missing or fails the lint. A floor id (floor_id()) is the named sheet
## with that floor's stone (with_floor_stone()).
static func load_sheet(id: String) -> Dictionary:
	if _cache.has(id):
		return _cache[id]
	var mark := id.find(FLOOR_MARK)
	if mark > 0:
		var base := load_sheet(id.substr(0, mark))
		var paint := PaletteLibrary.surface_paint(id.substr(mark + 1))
		if base.is_empty() or paint.is_empty():
			return base
		_cache[id] = with_floor_stone(base, paint["tones"])
		return _cache[id]
	var path := SHEETS_DIR + id + ".sheet"
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		push_error("PainterSheet: cannot read %s" % path)
		return {}
	var parsed := parse(text)
	var errors := lint(parsed)
	if not errors.is_empty():
		push_error("PainterSheet: %s fails the lint: %s" % [path, "; ".join(errors)])
		return {}
	var compiled := compile(parsed)
	_cache[id] = compiled
	return compiled


## Forgets the loaded sheets (tests, and a sheet edited while the game runs).
static func clear_cache() -> void:
	_cache.clear()


## {"tokens": {name: value}, "moods": {name: {"tokens", "keys": {key: {"elevation", "props"}}}},
## "errors": [...]} from sheet text. Structure only; lint() checks the content.
static func parse(text: String) -> Dictionary:
	var out := {"tokens": {}, "moods": {}, "errors": []}
	for block: Dictionary in _blocks(_strip_comments(text), out["errors"]):
		var head: String = block["head"]
		if head == ":world":
			(out["tokens"] as Dictionary).merge(_decls(block["body"]), true)
		elif head.begins_with("@mood "):
			var mood_name := head.substr(6).strip_edges()
			var mood := _parse_mood(block["body"], out["errors"], mood_name)
			var tints: Dictionary = mood["tints"]
			if tints.is_empty():
				out["moods"][mood_name] = mood
			for tint_name: String in tints:
				var member := mood_name + TINT_MARK + tint_name
				out["moods"][member] = _tinted(mood, tints[tint_name], member, out["errors"])
		else:
			(out["errors"] as Array).append("unknown block: %s" % head)
	return out


## Everything wrong with a parsed sheet, as readable lines ([] when it is sound).
static func lint(parsed: Dictionary) -> PackedStringArray:
	var errors := PackedStringArray(parsed.get("errors", []))
	var moods: Dictionary = parsed.get("moods", {})
	for mood_name: String in moods:
		if not MOODS.has(mood_name):
			var kind := "tint" if mood_name.contains(TINT_MARK) else "mood"
			errors.append("unknown %s: %s" % [kind, mood_name])
	for mood_name: String in MOODS:
		if not moods.has(mood_name):
			errors.append("missing mood: %s" % mood_name)
			continue
		var mood: Dictionary = moods[mood_name]
		var keys: Dictionary = mood["keys"]
		var vars_m: Dictionary = (parsed.get("tokens", {}) as Dictionary).duplicate()
		vars_m.merge(mood["tokens"], true)
		var still := (
			String(vars_m.get("enclosed", "0")).to_float() > 0.5
			or String(vars_m.get("held", "0")).to_float() > 0.5
		)
		var needed: Array = ["high"] if still else REQUIRED_KEYS
		for key_name: String in needed:
			if not keys.has(key_name):
				errors.append("%s: missing keyframe %s" % [mood_name, key_name])
		if still and keys.size() != 1:
			errors.append("%s: an enclosed or held mood has one keyframe, high" % mood_name)
		var last := -INF
		for key_name: String in KEYS:
			if not keys.has(key_name):
				continue
			var elevation: float = keys[key_name]["elevation"]
			if elevation <= last:
				errors.append(
					"%s: keyframe %s is not above the one below it" % [mood_name, key_name]
				)
			last = elevation
		for key_name: String in keys:
			if not KEYS.has(key_name):
				errors.append("%s: unknown keyframe %s" % [mood_name, key_name])
				continue
			var vars: Dictionary = (parsed.get("tokens", {}) as Dictionary).duplicate()
			vars.merge(mood["tokens"], true)
			_lint_key(_key_props(keys, key_name), vars, "%s.%s" % [mood_name, key_name], errors)
		_lint_defaults(mood["tokens"], mood_name, errors)
	_lint_defaults(parsed.get("tokens", {}), ":world", errors)
	return errors


## The lint-clean parsed sheet as {mood: [{"elevation", "lch": {role: Vector3}, "numbers": {}}]},
## keyframes in ascending elevation.
static func compile(parsed: Dictionary) -> Dictionary:
	var out := {}
	var moods: Dictionary = parsed["moods"]
	for mood_name: String in moods:
		var mood: Dictionary = moods[mood_name]
		var vars: Dictionary = (parsed["tokens"] as Dictionary).duplicate()
		vars.merge(mood["tokens"], true)
		var frames: Array = []
		for key_name: String in KEYS:
			if not (mood["keys"] as Dictionary).has(key_name):
				continue
			var key: Dictionary = mood["keys"][key_name]
			var props := _key_props(mood["keys"], key_name)
			var lch := {}
			var numbers := {}
			for role: String in COLOR_ROLES + DEFAULT_ROLES:
				lch[role] = parse_color(_resolve(_prop(props, vars, role), vars))
			for prop: String in NUMBER_PROPS + DEFAULT_NUMBERS:
				numbers[prop] = _resolve(_prop(props, vars, prop), vars).to_float()
			frames.append(
				{"name": key_name, "elevation": key["elevation"], "lch": lch, "numbers": numbers}
			)
		out[mood_name] = frames
	return out


## The sRGB color of `role` in `mood` for a sun `elevation` degrees above the horizon.
static func tone(compiled: Dictionary, mood: String, role: String, elevation: float) -> Color:
	return color_of_lch(tone_lch(compiled, mood, role, elevation))


## The same tone as OKLCH (L, C, H in degrees).
static func tone_lch(compiled: Dictionary, mood: String, role: String, elevation: float) -> Vector3:
	var span := _span(compiled.get(mood, []), elevation)
	if span.is_empty():
		return Vector3(0.6, 0.0, 0.0)
	var a: Vector3 = span[0]["lch"][role]
	var b: Vector3 = span[1]["lch"][role]
	return lerp_lch(a, b, span[2])


## A number property of `mood` for a sun `elevation` degrees above the horizon.
static func number(compiled: Dictionary, mood: String, prop: String, elevation: float) -> float:
	var span := _span(compiled.get(mood, []), elevation)
	if span.is_empty():
		return 0.0
	return lerpf(float(span[0]["numbers"][prop]), float(span[1]["numbers"][prop]), span[2])


## Whether `mood` is enclosed (no sun, no clock; see the class header).
static func is_enclosed(compiled: Dictionary, mood: String) -> bool:
	return number(compiled, mood, "enclosed", 45.0) > 0.5


## Whether `mood` holds its light still: enclosed, or held (an open sky with no clock; see the
## class header). Such a mood has one keyframe and a key fixed at key-el and key-az.
static func is_still(compiled: Dictionary, mood: String) -> bool:
	return is_enclosed(compiled, mood) or number(compiled, mood, "held", 45.0) > 0.5


## The sun elevation the readers of `mood` take for a level sun `elevation` degrees up: the level's
## for an open-sky mood, the fixed key's (`key-el`) for an enclosed or held one, whatever the clock.
static func clock_elevation(compiled: Dictionary, mood: String, elevation: float) -> float:
	if is_still(compiled, mood):
		return number(compiled, mood, "key-el", 45.0)
	return elevation


## Every role (sRGB Color) and number of `mood` at `elevation`, in one dictionary.
static func tones(compiled: Dictionary, mood: String, elevation: float) -> Dictionary:
	var out := {}
	for role: String in COLOR_ROLES + DEFAULT_ROLES:
		out[role] = tone(compiled, mood, role, elevation)
	for prop: String in NUMBER_PROPS + DEFAULT_NUMBERS:
		out[prop] = number(compiled, mood, prop, elevation)
	return out


# ---------------------------------------------------------------- color (OKLCH)


## "oklch(L C H)" (L may be a percent) or "#rrggbb" as OKLCH; Vector3(-1, 0, 0) when neither.
static func parse_color(text: String) -> Vector3:
	var v := text.strip_edges()
	if v.begins_with("oklch(") and v.ends_with(")"):
		var parts := v.substr(6, v.length() - 7).split(" ", false)
		if parts.size() == 3 and parts[1].is_valid_float() and parts[2].is_valid_float():
			var lightness := parts[0]
			var chroma := parts[1].to_float()
			var hue := parts[2].to_float()
			if lightness.ends_with("%"):
				return Vector3(lightness.trim_suffix("%").to_float() * 0.01, chroma, hue)
			if lightness.is_valid_float():
				return Vector3(lightness.to_float(), chroma, hue)
	if v.begins_with("#") and v.length() == 7 and v.substr(1).is_valid_hex_number():
		return lch_of_color(Color.html(v))
	return Vector3(-1.0, 0.0, 0.0)


## The blend of two OKLCH colors: lightness and chroma straight, the hue the short way round
## (a near-gray end takes the other end's hue, as CSS treats a powerless hue).
static func lerp_lch(a: Vector3, b: Vector3, t: float) -> Vector3:
	var hue := a.z
	if a.y < GRAY_CHROMA and b.y >= GRAY_CHROMA:
		hue = b.z
	elif b.y >= GRAY_CHROMA:
		hue = a.z + (fposmod(b.z - a.z + 180.0, 360.0) - 180.0) * t
	return Vector3(lerpf(a.x, b.x, t), lerpf(a.y, b.y, t), fposmod(hue, 360.0))


## OKLCH to OKLab.
static func oklab_of(lch: Vector3) -> Vector3:
	var h := deg_to_rad(lch.z)
	return Vector3(lch.x, lch.y * cos(h), lch.y * sin(h))


## An sRGB color as OKLCH.
static func lch_of_color(c: Color) -> Vector3:
	var lin := c.srgb_to_linear()
	var l := _cbrt(0.4122214708 * lin.r + 0.5363325363 * lin.g + 0.0514459929 * lin.b)
	var m := _cbrt(0.2119034982 * lin.r + 0.6806995451 * lin.g + 0.1073969566 * lin.b)
	var s := _cbrt(0.0883024619 * lin.r + 0.2817188376 * lin.g + 0.6299787005 * lin.b)
	var big_l := 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
	var a := 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
	var b := 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
	return Vector3(big_l, Vector2(a, b).length(), fposmod(rad_to_deg(atan2(b, a)), 360.0))


## OKLCH to an sRGB Color, clipped into the gamut channel by channel.
static func color_of_lch(lch: Vector3) -> Color:
	var lab := oklab_of(lch)
	var l := pow(lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z, 3.0)
	var m := pow(lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z, 3.0)
	var s := pow(lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z, 3.0)
	var r := 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
	var g := -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
	var bl := -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
	return Color(clampf(r, 0.0, 1.0), clampf(g, 0.0, 1.0), clampf(bl, 0.0, 1.0)).linear_to_srgb()


# ---------------------------------------------------------------- internals


static func _cbrt(x: float) -> float:
	return signf(x) * pow(absf(x), 1.0 / 3.0)


## [frame below, frame above, blend 0..1] for `elevation` over ascending `frames`; [] for none.
static func _span(frames: Array, elevation: float) -> Array:
	if frames.is_empty():
		return []
	if elevation <= float(frames[0]["elevation"]):
		return [frames[0], frames[0], 0.0]
	for i in range(frames.size() - 1):
		var lo: float = frames[i]["elevation"]
		var hi: float = frames[i + 1]["elevation"]
		if elevation < hi:
			return [frames[i], frames[i + 1], smoothstep(0.0, 1.0, (elevation - lo) / (hi - lo))]
	var last: Dictionary = frames[frames.size() - 1]
	return [last, last, 0.0]


## {"tokens", "keys", "tints": {name: {"tokens", "keys": {key: props}}}} from a mood's body. A
## tint's keys carry no elevation (`@key high`): the family's keyframe of that name sets it.
static func _parse_mood(body: String, errors: Array, mood_name: String) -> Dictionary:
	var mood := {"tokens": {}, "keys": {}, "tints": {}}
	for block: Dictionary in _blocks(body, errors):
		var head: String = block["head"]
		if head == ":world":
			(mood["tokens"] as Dictionary).merge(_decls(block["body"]), true)
			continue
		var parts := head.split(" ", false)
		if parts.size() == 2 and parts[0] == "@tint":
			mood["tints"][parts[1]] = _parse_tint(
				block["body"], errors, mood_name + TINT_MARK + parts[1]
			)
			continue
		if parts.size() != 3 or parts[0] != "@key" or not parts[2].is_valid_float():
			errors.append("%s: bad block: %s" % [mood_name, head])
			continue
		mood["keys"][parts[1]] = {"elevation": parts[2].to_float(), "props": _decls(block["body"])}
	return mood


static func _parse_tint(body: String, errors: Array, member: String) -> Dictionary:
	var tint := {"tokens": {}, "keys": {}}
	for block: Dictionary in _blocks(body, errors):
		var head: String = block["head"]
		var parts := head.split(" ", false)
		if head == ":world":
			(tint["tokens"] as Dictionary).merge(_decls(block["body"]), true)
		elif parts.size() == 2 and parts[0] == "@key":
			tint["keys"][parts[1]] = _decls(block["body"])
		else:
			errors.append("%s: bad block: %s" % [member, head])
	return tint


## The member mood a `tint` makes of `family` (see the class header): the family's tokens under the
## tint's `:world`, and each family keyframe under the tint's `:world` roles and numbers, then the
## tint's own declarations for that keyframe. Appends to `errors` a tint key the family lacks and a
## tint declaration that names nothing the sheet knows.
static func _tinted(
	family: Dictionary, tint: Dictionary, member: String, errors: Array
) -> Dictionary:
	var known: Array[String] = COLOR_ROLES + DEFAULT_ROLES + NUMBER_PROPS + DEFAULT_NUMBERS
	var overrides := {}
	var tokens: Dictionary = (family["tokens"] as Dictionary).duplicate()
	for name: String in tint["tokens"]:
		if name.begins_with("--"):
			tokens[name] = tint["tokens"][name]
			continue
		if not known.has(name):
			errors.append("%s: the tint sets unknown property %s" % [member, name])
		overrides[name] = tint["tokens"][name]
		if (DEFAULT_ROLES + DEFAULT_NUMBERS).has(name):
			tokens[name] = tint["tokens"][name]
	var keys := {}
	for key_name: String in family["keys"]:
		var props: Dictionary = (family["keys"][key_name]["props"] as Dictionary).duplicate()
		props.merge(overrides, true)
		var own: Dictionary = tint["keys"].get(key_name, {})
		for name: String in own:
			if not known.has(name):
				errors.append("%s.%s: the tint sets unknown property %s" % [member, key_name, name])
		# A dusk or blue key starts from the tint's own low or night key, as a mood's does: else
		# the tint's :world, merged into every key, would hide its parent's repaint.
		props.merge(tint["keys"].get(str(INHERITS.get(key_name, "")), {}), true)
		props.merge(own, true)
		keys[key_name] = {"elevation": family["keys"][key_name]["elevation"], "props": props}
	for key_name: String in tint["keys"]:
		if not (family["keys"] as Dictionary).has(key_name):
			errors.append("%s: the tint sets keyframe %s the family lacks" % [member, key_name])
	return {"tokens": tokens, "keys": keys}


## [{"head", "body"}] for each top-level `head { body }` in `text` (nested braces kept whole).
static func _blocks(text: String, errors: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var i := 0
	while true:
		var open := text.find("{", i)
		if open < 0:
			if not text.substr(i).strip_edges().is_empty():
				errors.append("text outside a block: %s" % text.substr(i).strip_edges().left(40))
			break
		var depth := 1
		var j := open + 1
		while depth > 0 and j < text.length():
			var ch := text[j]
			if ch == "{":
				depth += 1
			elif ch == "}":
				depth -= 1
			j += 1
		if depth > 0:
			errors.append("unclosed block: %s" % text.substr(i, open - i).strip_edges())
			break
		var head := text.substr(i, open - i).strip_edges()
		out.append({"head": head, "body": text.substr(open + 1, j - open - 2)})
		i = j
	return out


static func _decls(body: String) -> Dictionary:
	var out := {}
	for decl: String in body.split(";", false):
		var colon := decl.find(":")
		if colon > 0:
			out[decl.substr(0, colon).strip_edges()] = decl.substr(colon + 1).strip_edges()
	return out


static func _strip_comments(text: String) -> String:
	var out := ""
	var i := 0
	while true:
		var a := text.find("/*", i)
		if a < 0:
			out += text.substr(i)
			break
		out += text.substr(i, a - i)
		var b := text.find("*/", a + 2)
		if b < 0:
			break
		i = b + 2
	return out


## `value` with every var(--token) replaced from `vars` (unknown tokens stay as written).
static func _resolve(value: String, vars: Dictionary) -> String:
	var v := value
	for _guard in 8:
		var a := v.find("var(")
		if a < 0:
			break
		var b := v.find(")", a)
		if b < 0:
			break
		var token := v.substr(a + 4, b - a - 4).strip_edges()
		if not vars.has(token):
			break
		v = v.substr(0, a) + str(vars[token]) + v.substr(b + 1)
	return v


## A keyframe's `name`: its own declaration, else the `:world` default of that name ("" if none).
## A keyframe's declarations, over its INHERITS neighbor's when it has one in `keys`.
static func _key_props(keys: Dictionary, key_name: String) -> Dictionary:
	var own: Dictionary = keys[key_name]["props"]
	var parent := str(INHERITS.get(key_name, ""))
	if parent == "" or not keys.has(parent):
		return own
	var props: Dictionary = (keys[parent]["props"] as Dictionary).duplicate()
	props.merge(own, true)
	return props


static func _prop(props: Dictionary, vars: Dictionary, name: String) -> String:
	return str(props.get(name, vars.get(name, "")))


static func _lint_key(
	props: Dictionary, vars: Dictionary, where: String, errors: PackedStringArray
) -> void:
	var roles: Array[String] = COLOR_ROLES + DEFAULT_ROLES
	var numbers: Array[String] = NUMBER_PROPS + DEFAULT_NUMBERS
	for prop: String in props:
		if not roles.has(prop) and not numbers.has(prop):
			errors.append("%s: unknown role %s" % [where, prop])
	for role: String in roles:
		var value := _prop(props, vars, role)
		if value.is_empty():
			errors.append("%s: missing role %s" % [where, role])
		elif parse_color(_resolve(value, vars)).x < 0.0:
			errors.append("%s: %s is not a color: %s" % [where, role, value])
	for prop: String in numbers:
		var value := _prop(props, vars, prop)
		if value.is_empty():
			errors.append("%s: missing %s" % [where, prop])
		elif not _resolve(value, vars).is_valid_float():
			errors.append("%s: %s is not a number: %s" % [where, prop, value])


## A `:world` block's declarations: `--name` tokens, or defaults named after a DEFAULT_ROLES or
## DEFAULT_NUMBERS entry; anything else is a typo.
static func _lint_defaults(tokens: Dictionary, where: String, errors: PackedStringArray) -> void:
	for name: String in tokens:
		if not name.begins_with("--") and not (DEFAULT_ROLES + DEFAULT_NUMBERS).has(name):
			errors.append("%s: unknown default %s" % [where, name])
