class_name Settlement
extends RefCounted

## One dressed street or village in a MapDocument (`MapDocument.settlements`): which character
## (a procgen settlement kit) furnishes it, the seed, how rich and how busy it is, and the
## street it dresses. The props themselves (barrels, wells, lamps, stalls ...) are NEVER stored:
## SettlementPlan derives them from this record and the street's lots, on every peer, so a map
## carries tens of bytes per village and moving a house moves only its own frontage's props.
## Summary: docs/systems/settlements.md, design: docs/systems/villages.md.
##
## `source` is the id of the street (a row Wall) the settlement dresses, or 0 once the street was
## split into buildings: then `frozen` holds the frontage records (ProcgenFrontage.to_dict) the
## street had at the split, and the props stay where they were. A settlement whose street is gone
## draws nothing (and returns with the street on undo).
##
## The three override lists name placements by their slot id (SettlementPlan): `removed` slots
## are not drawn, `swapped` maps a slot to another prop, `pinned` maps a slot to a placement that
## is drawn as recorded whatever the rules now say (a pin has to carry its placement, or a
## re-dress would lose it).
##
## `plazas` are up to MAX_PLAZAS discs {"at": Vector2 (map XZ, 1 cm), "radius": meters (0.1)} the
## street opens into: the kit's plaza rules furnish them (the first frontage carries them to
## ProcgenSettlement) and the Dress paves them with the kit's plaza surface. A plaza is always
## a disc; there is no polygon form. They are saved with the record and round trip byte for
## byte; the paint itself is the map's (SettlementGround).
##
## `ground` lists the paint strokes the last Dress laid for this settlement (SettlementGroundIO:
## up to MAX_STROKES capsules in paint order, held to a hundredth). It is how Clear and a re-dress
## take back exactly that paint (SettlementPaint.unlay) and nothing the author painted by hand.
## Saved with the record, left out when empty.
##
## `fields` are up to MAX_FIELDS discs {"at": Vector2 (map XZ, 1 cm), "radius": meters (1 cm),
## "kind": a FIELD_KINDS entry} laid round the village's edge with the Village tool:
## crop rows, an orchard or a garden. Their paint goes into `ground` like a
## plaza's; their furnishings (a scarecrow, fruit trees, shrubs) are derived by VillageFields, never
## stored. Saved like plazas, left out when empty.
##
## `bridges` are the ids of the crossings (MapDocument.crossings) the last Dress laid where the
## street crosses water (VillageBridges): ordinary Crossing records, so they draw,
## follow sculpts and reach peers as any bridge does, and this list is how Clear and a re-dress
## take back exactly those and never a bridge the author placed by hand. Up to MAX_BRIDGES ids in
## 1..Crossing.MAX_ID, saved as a list, left out when empty.
##
## `boundary` is the kind of line round the village's edge (VillageBoundary.KINDS: a stone wall, a
## low stone wall or a hedge; "" for none), drawn by the Dress from the character and
## the seed. The line itself, its gates and its piers are derived (VillageBoundary.plan), never
## stored. Saved as a name, left out when "".
##
## `boundary_manual` is true when the author chose the boundary in the Village pane (None included):
## a re-dress and a change of character then keep `boundary`, where otherwise they draw it again
## from the kit and the seed (the pane's Automatic). Saved as true, left out when false.

## The characters: procgen's settlement kits, in its order (a saved map stores the name).
## A copy of ProcgenSettlement.NAMES that keeps procgen's settlement code off the start-up graph;
## test_boot_graph.gd pins it.
const KIND_NAMES: Array[String] = [
	"farming_hamlet", "market_town", "harbour_town", "hill_fort_village", "modern_town"
]
const MAX_ID := 32
const MAX_SEED := 1000000000
const MAX_DENSITY := 1.5
const MAX_FROZEN := 2
const MAX_LOTS := 64
const MAX_OVERRIDES := 64
const MAX_TEXT := 64
const WEALTH_STEP := 0.01
const DEFAULT_WEALTH := 0.5
const DEFAULT_DENSITY := 0.6
const MAX_PLAZAS := 4
const PLAZA_MIN_RADIUS_M := 2.0
const PLAZA_MAX_RADIUS_M := 16.0
const PLAZA_STEP_M := 0.01
## A plaza's center stays within this of the map's middle (a map is at most 640 m a side).
const PLAZA_MAX_REACH_M := 1000.0
const MAX_FIELDS := 4
const FIELD_MIN_RADIUS_M := 2.5
const FIELD_MAX_RADIUS_M := 18.0
## The kinds of field, in the pane's order.
const FIELD_KINDS: Array[String] = ["crops", "orchard", "garden"]
## Bridges one Dress lays at most (one per wet run of its street).
const MAX_BRIDGES := 8
## Boundary kinds a settlement record may store (VillageBoundary.KINDS mirrors this so
## MapSettlementIO does not pull the village/wall/structure geometry web into start-up).
const BOUNDARY_KINDS: Array[String] = ["wall", "low_wall", "hedge"]

var id: int = 0
var kit: String = KIND_NAMES[0]
var seed_value: int = 0
var wealth: float = DEFAULT_WEALTH
var density: float = DEFAULT_DENSITY
var source: int = 0
var frozen: Array[Dictionary] = []
var removed: PackedStringArray = PackedStringArray()
var pinned: Dictionary = {}
var swapped: Dictionary = {}
var plazas: Array[Dictionary] = []
var ground: Array[Dictionary] = []
var fields: Array[Dictionary] = []
var bridges: PackedInt32Array = PackedInt32Array()
var boundary: String = ""
var boundary_manual: bool = false


static func make(settlement_id: int, kit_name: String, street: int, seed_number: int) -> Settlement:
	var settlement := Settlement.new()
	settlement.id = settlement_id
	settlement.kit = kit_name
	settlement.source = street
	settlement.seed_value = seed_number
	return settlement


func copy() -> Settlement:
	var out := Settlement.make(id, kit, source, seed_value)
	out.wealth = wealth
	out.density = density
	out.frozen = frozen.duplicate(true)
	out.removed = removed.duplicate()
	out.pinned = pinned.duplicate(true)
	out.swapped = swapped.duplicate()
	out.plazas = plazas.duplicate(true)
	out.ground = ground.duplicate(true)
	out.fields = fields.duplicate(true)
	out.bridges = bridges.duplicate()
	out.boundary = boundary
	out.boundary_manual = boundary_manual
	return out


func same_as(other: Settlement) -> bool:
	return other != null and fingerprint() == other.fingerprint()


## A short text that changes when any field does (the record's saved form, hashed): the key a
## layer compares to know a settlement needs its props derived again.
func fingerprint() -> String:
	return JSON.stringify(MapSettlementIO.settlement_json(self), "", true, true).md5_text()
