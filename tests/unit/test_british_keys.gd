extends GutTest

## Keys saved under their British spelling before the project moved to American English
## (2026-12-14) still read: an avatar recipe's "colours", a biome rule's "keep_colour" and a tree
## species' "vigour".


func test_a_recipe_with_colours_reads_as_colors() -> void:
	var out := AvatarRecipe.normalized({"format": 1.0, "colours": {"skin": 2.0}})
	assert_false(out.has("colours"))
	assert_eq(out.get("colors"), {"skin": 2})


func test_a_recipe_with_both_keeps_colors() -> void:
	var out := AvatarRecipe.with_current_keys({"colors": {"skin": 1}, "colours": {"skin": 3}})
	assert_eq(out, {"colors": {"skin": 1}})


func test_a_biome_rule_with_keep_colour_reads_as_keep_color() -> void:
	var def := {
		"rules":
		[
			{"key": "a", "keep_colour": true, "seasons": {"winter": {"keep_colour": false}}},
			{"key": "b", "keep_color": false, "keep_colour": true},
		],
		"seasons": [{"id": "autumn", "overrides": {"rules": {"a": {"keep_colour": false}}}}],
	}
	LibraryReader.with_current_keys(def)
	var rules: Array = def["rules"]
	assert_eq(rules[0], {"key": "a", "keep_color": true, "seasons": {"winter": {"keep_color": false}}})
	assert_eq(rules[1], {"key": "b", "keep_color": false})
	assert_eq(def["seasons"][0]["overrides"]["rules"]["a"], {"keep_color": false})


func test_a_species_with_vigour_reads_as_vigor() -> void:
	assert_almost_eq(float(PainterTreeBase.species_of({"vigour": "0.5"})["vigor"]), 0.5, 1e-6)
	var both := PainterTreeBase.species_of({"vigor": "0.7", "vigour": "0.5"})
	assert_almost_eq(float(both["vigor"]), 0.7, 1e-6)
