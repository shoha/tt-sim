class_name PlayWords
extends RefCounted

## Every word the play HUD shows, in one table of whole sentences and format strings, never
## built by concatenation, so a later translation can reorder them ("set by %s", "and %d
## more"). say() reads a word through the TranslationServer; fmt() fills a format string. The
## time pebble's words come from the sun's hour and the weather (time_words), pure, so the
## rules are unit-tested.

const WORDS := {
	&"tokens": "Tokens",
	&"tokens_tip": "Add a token to the table",
	&"initiative": "Turns",
	&"initiative_tip": "Initiative and turn order tracker",
	&"dice": "Dice",
	&"dice_tip": "Dice roller and table roll log",
	&"measure": "Measure",
	&"measure_tip": "Measure distances (M). Tab changes the shape, right click ends it",
	&"sightline": "Sightline",
	&"sightline_tip": "Check 3D line of sight and cover from a token (L)",
	&"cutaway": "Cutaway",
	&"cutaway_tip": "Hide cave and overhang roofs to view interiors",
	&"fow": "Fog",
	&"fow_tip": "Dynamic Fog of War, token vision, and GM reveal/hide brush",
	&"pins": "Pins",
	&"pins_tip": "Map annotations and numbered room, trap, clue & secret pins (N)",
	&"director": "Scenes",
	&"director_tip": "Director's Cut camera bookmarks, Eye-View reveals & scene beats",
	&"settings": "Settings",
	&"events": "Events",
	&"events_tip": "Fire and collapse on the table",
	&"leave": "Leave",
	&"leave_tip": "Back to the room, your table, or quit (Esc)",
	&"room_tip": "The room: who is here, the code and the shelf (Tab)",
	&"solo_tip": "This map: save it with its tokens where they stand",
	&"time_tip": "The sky, sun, weather and look of this map",
	&"set_by": "Set by %s",
	&"set_by_host": "Set by the host",
	&"time_sky": "%s, %s",
	&"unowned": "Unowned",
	&"you": "you",
	&"host": "host",
	&"host_you": "host, you",
	&"hidden_row": "%s, hidden",
	&"find_tip": "Find %s on the map. Right click for its menu",
	&"save_map": "Save map",
	&"save_map_tip": "Save this map with its tokens where they stand",
	&"player": "Player",
	&"night": "Night",
	&"dawn": "Dawn",
	&"morning": "Morning",
	&"midday": "Midday",
	&"afternoon": "Afternoon",
	&"evening": "Evening",
	&"clear": "clear sky",
	&"rain": "rain",
	&"snow": "snow",
	&"fog": "fog",
	&"wind": "wind",
}

## The weather intensity past which it is named (else the sky is clear).
const WEATHER_NAMED := 0.15


## The word for `key`, through the TranslationServer.
static func say(key: StringName) -> String:
	return TranslationServer.translate(String(WORDS[key]))


## The format string `key` filled with `args`.
static func fmt(key: StringName, args: Array) -> String:
	return say(key) % args


## The time pebble's words: the part of the day at `hour` (0-24) and the weather that leads,
## "Afternoon, rain"; with no weather named the part of the day alone ("Afternoon"), since "clear
## sky" spoke against a None, Cloudy or Storm sky picture (part 2). Pure.
static func time_words(hour: float, rain: float, snow: float, fog: float, wind: float) -> String:
	var weather := _weather_word(rain, snow, fog, wind)
	if weather == &"clear":
		return say(_part_of_day(hour))
	return fmt(&"time_sky", [say(_part_of_day(hour)), say(weather)])


static func _part_of_day(hour: float) -> StringName:
	var h := fposmod(hour, 24.0)
	if h < 5.0 or h >= 21.0:
		return &"night"
	if h < 7.5:
		return &"dawn"
	if h < 11.0:
		return &"morning"
	if h < 13.5:
		return &"midday"
	if h < 18.0:
		return &"afternoon"
	return &"evening"


static func _weather_word(rain: float, snow: float, fog: float, wind: float) -> StringName:
	if snow >= WEATHER_NAMED and snow >= rain:
		return &"snow"
	if rain >= WEATHER_NAMED:
		return &"rain"
	if fog >= WEATHER_NAMED:
		return &"fog"
	if wind >= 0.6:
		return &"wind"
	return &"clear"
