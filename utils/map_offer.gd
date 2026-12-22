class_name MapOffer
extends RefCounted

## What a map offers: which map tools its authoring rail shows, which it shows greyed with a
## reason, which it leaves out, and which of play's Visuals sections and weather it has. One rule
## for every place that asks, so the rail, the tool keys, Build's tabs, the welcome card's keys
## line, the F1 list, the play screen's top-right row and the weather all agree.
##
## The question is the map's look (RenderStyle.is_enclosed_look): a new enclosed map is given the
## enclosed look when it is made (AuthoringController), the look is saved with the level, so a
## reopened map, a recovered autosave and play all ask the same thing of the same field.
##
## An open map offers everything. An enclosed map (a dungeon: one floor in solid rock, under a
## roof, with no sun):
##
## | Tool or control            | Offered as | Why                                               |
## |----------------------------|------------|---------------------------------------------------|
## | Water (River, Pond, Crossing) | hidden  | water in rooms is not designed                     |
## | Fire                       | hidden     | fire does not yet burn on room floors             |
## | Build: Buildings, Villages | hidden     | a dungeon has no open ground to build on          |
## | Biome, Sculpt              | greyed     | each says why in one line (REASONS)               |
## | Place, Paint, Build (Walls, Rooms), Light | offered | ENCLOSED_SUMMARIES words Build, Place |
## | Play: Sky, Weather, time   | hidden     | no sky over the rock; its weather is calm         |
##
## A hidden tool has no rail item or tab, its key does nothing, and neither the keys line nor F1
## lists it. A greyed tool keeps its place on the rail, soft and hollow (IconRail's off state); its
## reason shows on hover, and a click on it or its key shows the reason instead of opening it; its
## F1 row gives the reason with its key chip drawn off (KeyChipOff).
## Tool ids are written out here rather than read from the descriptors, so play asks this without
## compiling the authoring tools; test_map_offer checks they match ToolRegistry.

## How a map offers a tool.
enum Offer { OFFERED, GREYED, HIDDEN }

## The tools an enclosed map leaves out (rail tools and Build's tabs).
const ENCLOSED_HIDDEN: Array[StringName] = [
	&"cave", &"water", &"bridge", &"fire", &"structure", &"village"
]
## The tools an enclosed map shows greyed, each with the one line that says why and what to use.
const ENCLOSED_GREYED := {
	&"biome": "Nothing grows underground, so there is no biome to paint here.",
	&"sculpt": "An underground floor is flat. Carve rooms with Build instead.",
}
## The one-line summary an offered tool gives on an enclosed map where its own names tools the map
## leaves out (the rail tooltip and the F1 row read it through ToolDescriptor.summary_on).
const ENCLOSED_SUMMARIES := {
	&"build": "Walls and rooms.",
	&"place": "Set stones and rubble on a room's floor.",
}
## Play's Visuals sections an enclosed map leaves out (its time pebble goes with them,
## LevelEnvironmentManager.has_clock).
const ENCLOSED_PLAY_HIDDEN: Array[StringName] = [&"sky", &"weather"]

## Whether the map is enclosed.
var enclosed: bool = false


## The offer of a map drawn in `look` (LevelData.look; any value RenderStyle.is_enclosed_look
## takes).
static func of_look(look: Variant) -> MapOffer:
	var offer := MapOffer.new()
	offer.enclosed = RenderStyle.is_enclosed_look(look)
	return offer


## How the map offers tool `id` (a ToolRegistry id).
func tool_offer(id: StringName) -> Offer:
	if not enclosed:
		return Offer.OFFERED
	if ENCLOSED_HIDDEN.has(id):
		return Offer.HIDDEN
	if ENCLOSED_GREYED.has(id):
		return Offer.GREYED
	return Offer.OFFERED


## Whether tool `id` can be picked here.
func offers(id: StringName) -> bool:
	return tool_offer(id) == Offer.OFFERED


## Whether tool `id` shows at all (offered or greyed).
func shows(id: StringName) -> bool:
	return tool_offer(id) != Offer.HIDDEN


## Why greyed tool `id` cannot be used here, in one line; "" for a tool that is not greyed.
func reason(id: StringName) -> String:
	if tool_offer(id) != Offer.GREYED:
		return ""
	return String(ENCLOSED_GREYED[id])


## What tool `id` is for here, in one line: `own` (the tool's summary) on an open map, the
## enclosed map's line where the tool's own names what the map leaves out.
func summary(id: StringName, own: String) -> String:
	if enclosed and ENCLOSED_SUMMARIES.has(id):
		return String(ENCLOSED_SUMMARIES[id])
	return own


## Whether play shows Visuals section `id` (LevelEditPanel.RAIL_ITEMS) here.
func shows_section(id: StringName) -> bool:
	return not (enclosed and ENCLOSED_PLAY_HIDDEN.has(id))


## The weather the map draws for `overrides` (WeatherSettings.to_dict()): as given on an open
## map; calm on an enclosed one (no rain, snow, fog or wind under the rock), whatever was saved.
func weather(overrides: Dictionary) -> Dictionary:
	if not enclosed:
		return overrides
	return WeatherSettings.default().to_dict()
