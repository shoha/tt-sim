extends GutTest

## The assets the menu design language needs: a KeyChip panel variation in the
## generated themes, a named backdrop role, and the icons the new menu rows ask
## for by name.

const NEW_ICONS := ["player-play", "home", "copy", "logout", "arrow-left", "share"]


func test_key_chip_variation_is_in_both_generated_themes() -> void:
	for theme: Theme in [ThemeColors.paper_theme(), ThemeColors.glass_theme()]:
		assert_not_null(theme)
		assert_true(theme.has_stylebox("panel", "KeyChip"), "KeyChip panel stylebox")
		assert_eq(theme.get_type_variation_base("KeyChip"), &"PanelContainer")


func test_backdrop_has_a_role_on_both_themes() -> void:
	assert_eq(
		ThemeColors.paper_theme().get_color(ThemeColors.BACKDROP, ThemeColors.TYPE),
		ThemeColors.SKY_TOP
	)
	assert_true(ThemeColors.glass_theme().has_color(ThemeColors.BACKDROP, ThemeColors.TYPE))


## The one face (Urbanist, OFL, beside its licence) is every leaf's default font and every role's
## but the numeric ones, which take Inter for its tabular figures. The roles are built on
## Urbanist-Text.ttf, the same font with its digits taken out (card ui-type-digits).
func test_both_themes_speak_urbanist() -> void:
	var urbanist := load("res://assets/fonts/urbanist/Urbanist-Text.ttf") as FontFile
	var inter := load("res://assets/fonts/Inter-VariableFont_opsz,wght.ttf") as FontFile
	assert_not_null(urbanist, "the font imports")
	assert_true(FileAccess.file_exists("res://assets/fonts/urbanist/OFL.txt"), "its licence")
	var numeric := [&"Code", &"Count", &"PebbleCountLabel", &"SettingValue", &"ValueChip"]
	numeric.append_array([&"WashField", &"Numeric", &"CaptionNumeric"])
	for theme: Theme in [ThemeColors.paper_theme(), ThemeColors.glass_theme()]:
		assert_eq((theme.default_font as FontVariation).base_font, urbanist)
		for type: StringName in theme.get_font_type_list():
			for item: StringName in theme.get_font_list(type):
				var face := theme.get_font(item, type) as FontVariation
				if face != null:
					var want := inter if type in numeric else urbanist
					assert_eq(face.base_font, want, "%s %s" % [type, item])


func test_every_new_menu_icon_loads() -> void:
	for icon_name in NEW_ICONS:
		assert_not_null(IconButton.load_icon(icon_name), icon_name)
