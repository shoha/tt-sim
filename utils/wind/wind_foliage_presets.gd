class_name WindFoliagePresets
extends RefCounted

## Base wind-sway presets per foliage category, kept apart from WindFoliage so data resources
## (FoliageSettings / LevelData) read default sway parameters without naming WindFoliage.

const PRESETS := {
	"tree":
	{
		"sway_speed": 0.6,
		"sway_amplitude": 0.06,
		"sway_frequency": 0.15,
		"backlight": 0.0,
		"flutter_amplitude": 0.012,
		"flutter_speed": 3.0,
		"gust_strength": 0.6,
		# 0.5, not 1.0: at 1.0 a storm (sway scale 3.2) shears a crown's leaf cards off the
		# limbs; 0.5 gives 1.6 at windy, 2.1 storm.
		"wind_response": 0.5,
	},
	"grass":
	{
		"sway_speed": 1.6,
		"sway_amplitude": 0.03,
		"sway_frequency": 0.4,
		"backlight": 0.0,
		"flutter_amplitude": 0.02,
		"flutter_speed": 4.0,
		"gust_strength": 0.7,
		"wind_response": 1.25,
	},
	# Wall climbers and window planters (decor assets): held by their wall or box, so a small, quick
	# sway with a lively leaf flutter and no base darkening (a wall, not the ground, is behind them).
	"climber":
	{
		"sway_speed": 1.2,
		"sway_amplitude": 0.02,
		"sway_frequency": 0.3,
		"backlight": 0.0,
		"flutter_amplitude": 0.022,
		"flutter_speed": 4.5,
		"gust_strength": 0.5,
		"wind_response": 0.6,
	},
}
