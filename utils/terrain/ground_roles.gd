class_name GroundRoles
extends RefCounted

## The ground's roles: which of five tones a ground surface or a biome paints in
## (docs/history/painter_log.md "Ground roles"). Functions of the served palette, no scene tree.
##
## A surface that states its paint (SurfacePaint: a `paint` block in its surface.json, read through
## PaletteLibrary.surface_paint) is drawn as it says: a `floor` paints in the path slots (role
## `path`) with the block's pattern kind, and a biome whose ground surface states one paints as
## that surface. The indoor floors (dungeon, crypt, cave, tavern, hall) are such surfaces. The word
## rules below cover every surface that states none.
##
## The model. The painted ground does not draw tt-sim's PBR surface sets; it draws one of ROLES,
## each a sheet role (TONE_ROLE) with its own tone ramp:
##   meadow  open grass, the default            -> sheet `ground`
##   floor   forest floor, litter, moss, ash    -> sheet `floor`
##   path    roads, tracks, paving, gravel      -> sheet `path`
##   rock    cliffs and scree                   -> sheet `stone`
##   shore   sand, mud, riverbeds               -> sheet `shore`
## A surface id's role comes from its WORDS (the id split at `_`): the first of SURFACE_RULES
## whose words include one of the id's wins, so `gravel_sandstone` is a path (gravel), never a
## shore (the word `sand` is not `sandstone`). A biome's role is the role of its own ground surface;
## since a map document names biomes by compiled id (`temperate_forest_summer_s1`), not by surface,
## BIOME_RULES read the id's words the same way, and the tests hold them to the surface each core
## biome-def names. Every core surface and biome resolves by a rule; an id no rule knows (a user
## library's) paints as DEFAULT_ROLE.
## The five roles above are the base ones; ROLES also holds `dry`, `ash`, `earth` and `char`,
## which are derived from them (TONE_ROLE, DERIVED).
##
## The word rules stand in for paint data the outdoor surfaces do not carry: a surface's stated
## paint, where it has one, always wins over them, so an imported library's surfaces keep their
## meaning whatever their names.

const ROLES: Array[String] = [
	"meadow", "floor", "path", "rock", "shore", "dry", "ash", "earth", "char"
]
## The sheet role each ground role paints with (index for index with ROLES). A role in DERIVED
## paints with its base role's tone moved by the sheet's numbers. `ash` is a biome's ground (a burnt
## forest's, from the stone tone); `char` is the scorch a fire event leaves: the
## floor's luminance in a warm charcoal tint (char_of), never a keyed color, laid over whatever
## ground was there. They are different things and both stay.
const TONE_ROLE: Dictionary = {
	"meadow": "ground",
	"floor": "floor",
	"path": "path",
	"rock": "stone",
	"shore": "shore",
	"dry": "ground",
	"ash": "stone",
	"earth": "path",
	"char": "floor",
}
## The tint the floor's luminance takes for the scorched ground (char_of): a warm charcoal, never
## the floor's green.
const CHAR_TINT := Vector3(0.84, 0.58, 0.42)
## The most luminance the scorched ground keeps from the floor's ramp (linear).
const CHAR_MAX := 0.1
## The tones the painted look derives from a keyframed role instead of keying them: name -> [the
## sheet role it is derived from, the prefix of its three sheet numbers `<prefix>-hue` (degrees),
## `<prefix>-chroma` (a factor) and `<prefix>-lift`]. dry, ash and earth are ground roles (the
## savanna's straw, a burnt forest's ash, the badlands' baked earth, the third texel group of the
## zone map); dry-grass is the tufts of a dry biome.
const DERIVED: Dictionary = {
	"dry": ["ground", "dry"],
	"ash": ["stone", "ash"],
	"earth": ["path", "earth"],
	"dry-grass": ["grass", "drygrass"],
	"cactus": ["leaf", "cactus"],
	"charcoal": ["bark", "charcoal"],
}
## The zone map's second texture holds these (r dry, g ash, b earth): index in ROLES from here.
const BIOME_ROLES_FROM := 5
const DEFAULT_ROLE := "meadow"
## [role, words], first match wins (see the header). The char role is the event fire's scar: the
## ash surface it stamps (FireSweep.ASH); a burnt biome is the `ash` role (BIOME_RULES).
const SURFACE_RULES: Array = [
	["char", ["ash", "char", "charred", "cinder", "scorched"]],
	["rock", ["cliff", "scree", "rock", "boulder"]],
	["shore", ["sand", "mud", "riverbed", "shore", "beach"]],
	["floor", ["floor", "litter", "duff", "moss", "peat", "opening", "leaves"]],
	[
		"path",
		[
			"road",
			"path",
			"track",
			"dirt",
			"gravel",
			"cobblestone",
			"flagstone",
			"paving",
			"kerb",
			"plaza",
			"concrete",
			"asphalt",
			"planks",
			"boards",
			"tiles",
		]
	],
	["meadow", ["grass", "meadow", "glade", "lawn", "snow"]],
]
## The patterns a path surface paints with (index = the ground shader's kind number, path_pattern):
## dirt the plain stroked band, cobble rounded dabs in courses, plates irregular flagstones, tiles
## a square grid, gravel a scatter of pebble dots, planks boards; the indoor floors: ashlar coursed
## blocks in running bond, slabs large tomb slabs (a few cracked or sunken), earth bare ground in
## broad soft-edged bedrock shelves over darker hollows, with no joints and no marks, chequer
## square tiles in two tones. A
## surface's stated paint names its kind; else a path surface's kind comes from its words as its
## role does (PATH_KIND_RULES, first match wins), dirt when none matches.
const PATH_KINDS: Array[String] = [
	"dirt", "cobble", "plates", "tiles", "gravel", "planks", "ashlar", "slabs", "earth", "chequer"
]
## The size in meters each kind's pattern is drawn at (index for index with PATH_KINDS; the ground
## shader's own constants): a stated paint's scale_m redraws the pattern at its size over this.
const PATH_KIND_SIZE: Array[float] = [0.4, 0.4, 0.95, 0.7, 0.2, 0.3, 0.6, 1.2, 3.0, 0.6]
const PATH_KIND_RULES: Array = [
	["cobble", ["cobblestone", "cobble", "cobbles", "setts"]],
	["plates", ["flagstone", "flagstones", "paving"]],
	["tiles", ["tiles", "plaza", "kerb", "concrete"]],
	["gravel", ["gravel", "scree", "shingle"]],
	["planks", ["planks", "boards", "boardwalk", "deck"]],
]
const BIOME_RULES: Array = [
	["ash", ["burnt"]],
	["earth", ["badlands", "desert"]],
	["dry", ["savanna"]],
	["shore", ["beach", "dunes"]],
	["meadow", ["meadow", "grassland", "alpine", "wetland", "birch", "woodland"]],
	["floor", ["forest", "taiga", "jungle"]],
]


## The ground role of surface `surface_id`: `path` for a stated floor (the header), else its word
## rule's (DEFAULT_ROLE when no rule knows it).
static func surface_role(surface_id: String) -> String:
	if not PaletteLibrary.surface_paint(surface_id).is_empty():
		return "path"
	return _role(SURFACE_RULES, surface_id)


## The path pattern of surface `surface_id`: its index in PATH_KINDS, the stated paint's kind when
## it has one (0, dirt, for a kind not in PATH_KINDS), else its word rule's (0 when none knows it).
## Meaningful for a path-role surface.
static func path_kind(surface_id: String) -> int:
	var paint := PaletteLibrary.surface_paint(surface_id)
	if not paint.is_empty():
		return maxi(PATH_KINDS.find(str(paint["kind"])), 0)
	var at := _rule(PATH_KIND_RULES, surface_id)
	return 0 if at < 0 else PATH_KINDS.find(str(PATH_KIND_RULES[at][0]))


## How much finer than its kind's own size surface `surface_id`'s pattern is drawn: its kind's
## PATH_KIND_SIZE over the stated scale_m, 1 for a surface that states none (the shader multiplies
## the map point by it).
static func path_zoom(surface_id: String) -> float:
	var paint := PaletteLibrary.surface_paint(surface_id)
	if paint.is_empty():
		return 1.0
	return PATH_KIND_SIZE[path_kind(surface_id)] / maxf(float(paint["scale_m"]), 0.01)


## The ground role of biome `biome_id` (a biome-def id or a compiled one): its ground surface's
## when that states its paint, else its word rule's (DEFAULT_ROLE when no rule knows it).
static func biome_role(biome_id: String) -> String:
	var ground := PaletteLibrary.biome_ground(biome_id)
	if not ground.is_empty() and not PaletteLibrary.surface_paint(ground).is_empty():
		return surface_role(ground)
	return _role(BIOME_RULES, biome_id)


## The burnt ground's linear color for the floor's `color` (linear): its luminance in CHAR_TINT, so
## the mood and the sun still light it and the green is gone.
static func char_of(color: Vector3) -> Vector3:
	# Capped: a winter floor is near white, and its char must still be dark (uncapped, a patch on
	# snow reads terracotta).
	var l := minf(color.dot(Vector3(0.3, 0.59, 0.11)), CHAR_MAX)
	return Vector3(l, l, l) * CHAR_TINT


## The index in SURFACE_RULES that resolves `surface_id`, or -1 when it falls to DEFAULT_ROLE.
## Read by tests: that every shipped surface has a rule.
static func surface_rule(surface_id: String) -> int:
	return _rule(SURFACE_RULES, surface_id)


## The index in BIOME_RULES that resolves `biome_id`, or -1 when it falls to DEFAULT_ROLE. Read
## by tests: that every shipped biome has a rule.
static func biome_rule(biome_id: String) -> int:
	return _rule(BIOME_RULES, biome_id)


## The index of `role` in ROLES (the ground shader's role number), DEFAULT_ROLE's for an unknown.
static func index(role: String) -> int:
	var at := ROLES.find(role)
	return at if at >= 0 else ROLES.find(DEFAULT_ROLE)


static func _role(rules: Array, id: String) -> String:
	var at := _rule(rules, id)
	return DEFAULT_ROLE if at < 0 else str(rules[at][0])


static func _rule(rules: Array, id: String) -> int:
	var words := id.to_lower().split("_", false)
	for i in rules.size():
		for word: String in rules[i][1]:
			if words.has(word):
				return i
	return -1
