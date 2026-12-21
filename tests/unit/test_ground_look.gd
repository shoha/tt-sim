extends GutTest

## The ground look as uniforms (GroundLookUniforms) and its bake owner (GroundLookBake): a biome's
## merged look gives back the uniforms frozen in the FIXTURE, a map whose biomes carry no look
## leaves every gate off, and a map of several biomes gives each its own slot and values.

const FIXTURE := "res://tests/fixtures/ground_look_r20_grassland.json"
const TAIGA := "boreal_taiga_summer_s1"
## The installed palette's biomes that carry a ground_look (ASSET_PIPELINE section 9).
const ZONED := [
	"grassland_meadow_summer_s1",
	"savanna_summer_s1",
	"birch_woodland_summer_s1",
	"wetland_riparian_summer_s1",
	"alpine_meadow_summer_s1",
	"temperate_forest_summer_s1",
]
const SURFACES := {
	"grass_meadow_r5": {"role": "ground"},
	"dirt_opening_r5": {"role": "ground"},
	"dirt_road_packed_r5": {"role": "built"},
	"turf": {"role": "ground"},
	"glade": {"role": "ground"},
	"moss": {"role": "ground"},
	"mud": {"role": "ground"},
}
## Set by the consumer at run time (or the probe's dry drift, not in the format).
const RUN_TIME := [
	"light_field_ref",
	"light_field_zoned",
	"light_field_dry",
	"light_field_dry_scale_m",
	"light_field_dry_tint",
]
const LAYERS := {"turf": 0, "glade": 3, "moss": 4, "mud": 5, "dirt_opening_r5": 6}


func _fixture() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))


func _look(raw: Dictionary) -> Dictionary:
	var warnings: Array[String] = []
	return GroundLook.validate(raw, "b", "turf", SURFACES, warnings)


func _layer_of(surface: Variant) -> int:
	return int(LAYERS.get(String(surface), -1))


func _assert_same(got: Variant, want: Variant, key: String) -> void:
	if want is Array:
		assert_true(got is Array and got.size() == want.size(), "%s: shape" % key)
		for i in want.size():
			assert_almost_eq(float(got[i]), float(want[i]), 1e-6, "%s[%d]" % [key, i])
	else:
		assert_almost_eq(float(got), float(want), 1e-6, key)


func test_grassland_merged_uniforms_equal_round_20() -> void:
	var fixture := _fixture()
	var look := _look(fixture.ground_look)
	var uniforms := GroundLookUniforms.uniforms(look)
	var compared := 0
	for group in ["field", "rim", "shape"]:
		var want: Dictionary = fixture[group]
		for key: String in want:
			if key in RUN_TIME:
				continue
			assert_true(uniforms.has(key), "%s is a contract uniform" % key)
			if key == "zone_layers":
				assert_eq(uniforms[key], want[key], key)
			elif uniforms.has(key):
				_assert_same(uniforms[key], want[key], key)
			compared += 1
	assert_eq(compared, 86, "every round 20 uniform but the run-time ones")
	assert_eq(uniforms.rim_surfaces, fixture.rim_surfaces)
	assert_eq(uniforms.ref_surface, "grass_meadow_r5")


func test_every_contract_key_has_a_uniform_name() -> void:
	var keys := 0
	for group: String in GroundLook.BASE:
		if GroundLook.BASE[group] is Dictionary:
			for key: String in GroundLook.BASE[group]:
				assert_true(GroundLookUniforms.NAMES.has("%s.%s" % [group, key]), key)
				keys += 1
		else:
			assert_true(GroundLookUniforms.NAMES.has(group), group)
			keys += 1
	assert_eq(keys, 89, "the contract's 89 keys")
	assert_eq(GroundLookUniforms.NAMES.size(), 89)


func test_material_params_are_typed_and_split() -> void:
	var look := _look(_fixture().ground_look)
	var ref := Color(0.2711, 0.3928, 0.0485)
	var rect := Vector4(-50.0, -50.0, 100.0, 100.0)
	var bake := GroundLookUniforms.bake_params(look, ref, Vector2(3.0, -4.0), rect)
	assert_eq(bake.zone_color_2, Vector3(0.4986, 0.4346, 0.041))
	assert_eq(bake.light_field_ref, Vector3(ref.r, ref.g, ref.b))
	assert_eq(bake.zone_seed_m, Vector2(3.0, -4.0))
	assert_eq(bake.bake_rect, rect)
	assert_almost_eq(float(bake.light_field_cover), 0.4, 1e-6)
	for absent in [
		"zone_strength", "light_field_knee", "zone_tuft_step", "mass_shade", "zone_layers"
	]:
		assert_false(bake.has(absent), "%s is not the bake's" % absent)
	var tuft := GroundLookUniforms.tuft_params(look, ref, Vector2(0.707, -0.707), null, rect)
	assert_almost_eq(float(tuft.zone_tuft_step), 2.35, 1e-6)
	assert_almost_eq(float(tuft.zone_mass_lit_m), 2.5, 1e-6)
	assert_almost_eq(float(tuft.light_field_knee), 0.64, 1e-6)
	assert_eq(tuft.zone_mass_lit_dir, Vector2(0.707, -0.707))
	for absent in ["mass_shade", "mass_lift_push", "zone_cover", "light_field_scale_m"]:
		assert_false(tuft.has(absent), "%s is not the grass's" % absent)


## The light reference, the tuft reference and the accent tint are set on the ground and the grass
## (spatial materials) as a Color, which Godot converts from sRGB to linear there; the bake
## (canvas) and the rim color (a plain vector) take their values raw. The frozen look's frames
## need the same values on the GPU.
func test_spatial_colors_reach_the_gpu_as_round_20s_did() -> void:
	var look := _look(_fixture().ground_look)
	var ref := Color(0.2711, 0.3928, 0.0485)
	# What the frozen look's grass and ground get for grassland's reference.
	var r20_ref := Vector3(0.059736, 0.127878, 0.003802)
	var gpu := GroundLookUniforms.as_r20_spatial(ref)
	for i in 3:
		assert_almost_eq(gpu[i], r20_ref[i], 1e-5, "srgb_to_linear, channel %d" % i)
	var rect := Vector4(-50.0, -50.0, 100.0, 100.0)
	var bake := GroundLookUniforms.bake_params(look, ref, Vector2.ZERO, rect)
	assert_eq(bake.light_field_ref, Vector3(ref.r, ref.g, ref.b), "the bake takes it raw")
	var tuft := GroundLookUniforms.tuft_params(look, ref, Vector2(0.0, -1.0), null, rect)
	assert_eq(tuft.light_field_ref, gpu, "the grass takes it converted")
	var tinted := _look({"zones": look.zones, "rim": {"accent_tint": [1.0, 0.86, 0.55]}})
	var the_plan := GroundLookUniforms.plan([{"biome": "m", "ground": 0}], {"m": tinted}, _layer_of)
	var tables := GroundLookUniforms.ground_tables(the_plan, [tinted], [ref], [null], rect)
	assert_almost_eq(tables.look_ref[0].x, r20_ref.x, 1e-5, "the ground's reference converted")
	assert_almost_eq(tables.look_ref[0].y, r20_ref.y, 1e-5)
	var tint := GroundLookUniforms.as_r20_spatial(Color(1.0, 0.86, 0.55))
	assert_almost_eq(tables.look_accent_tint[0].y, tint.y, 1e-6, "the accent tint converted")
	assert_almost_eq(tables.look_accent_tint[0].x, 1.0, 1e-6, "white stays white")
	var rim: Array = tinted.rim.color_linear
	assert_almost_eq(tables.look_rim_color[0].x, float(rim[0]), 1e-6, "the rim color raw")


func test_a_biome_without_a_look_leaves_every_gate_off() -> void:
	assert_eq(GroundLookUniforms.uniforms({}), {}, "no uniforms")
	var rows := [{"biome": "plain", "ground": 0}, {"biome": "burnt", "ground": 2}]
	var the_plan := GroundLookUniforms.plan(rows, {"plain": {}}, _layer_of)
	assert_true(the_plan.biomes.is_empty(), "no slot")
	assert_eq(Array(the_plan.row_slots).count(-1), GroundLookUniforms.ROW_SLOTS, "no row looked")
	assert_eq(Array(the_plan.layer_slots).count(-1), GroundLookUniforms.LAYER_SLOTS)
	var tables := GroundLookUniforms.ground_tables(the_plan, [], [], [], Vector4.ZERO)
	assert_eq(tables, {"look_present": 0})
	# The installed ship palette (treecube 020bbdc) zones six biomes; the boreal taiga carries no
	# ground_look: a map of it makes no bake and binds nothing.
	var root := PaletteLibrary.DEFAULT_ROOT
	assert_true(PaletteLibrary.ground_look(TAIGA, root).is_empty(), "taiga: no look")
	for zoned in ZONED:
		assert_false(PaletteLibrary.ground_look(zoned, root).is_empty(), "%s is zoned" % zoned)
	var biome := PaletteLibrary.biome(TAIGA)
	var doc := MapDocument.create_flat(Vector2i(8, 8), String(biome.ground_surface), "", 1234)
	doc.biome_ids = PackedStringArray([TAIGA])
	assert_false(GroundLookBake.has_look(doc, root), "no look")
	# shortcut: Classic ground look test kept until Wave 3 deletes Classic ground.
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {}, true)
	assert_null(terrain.ground_look(), "no bake node")
	var present: Variant = terrain.get_material().get_shader_parameter("look_present")
	assert_true(present == null or int(present) == 0, "look_present off")
	assert_eq(terrain.get_material().shader, AuthoredTerrain.GROUND_SHADER, "the plain shader")
	terrain.free()


func test_the_looked_shaders_follow_the_maps_biomes() -> void:
	var biome := PaletteLibrary.biome(TAIGA)
	var doc := MapDocument.create_flat(Vector2i(8, 8), String(biome.ground_surface), "", 1234)
	doc.biome_ids = PackedStringArray([TAIGA])
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {}, true)
	add_child_autofree(terrain)
	assert_eq(terrain.get_material().shader, AuthoredTerrain.GROUND_SHADER, "taiga: plain ground")
	assert_eq(terrain.get_skirt_material().shader, AuthoredTerrain.SKIRT_SHADER, "and skirt")
	# A looked biome painted in later: its bake binds the looked shaders once drawn (headless
	# draws no frame, so the drawn callback is called here).
	doc.biome_ids.append(ZONED[0])
	terrain.update_ground_region(Rect2i(0, 0, 4, 4))
	var bake := terrain.ground_look()
	assert_not_null(bake, "the grassland makes a bake")
	assert_false(terrain.is_looked(), "plain until the bake is drawn")
	bake._on_baked()
	assert_true(terrain.is_looked(), "looked once bound")
	assert_eq(terrain.get_skirt_material().shader, AuthoredTerrain.SKIRT_LOOKED_SHADER)
	assert_eq(int(terrain.get_material().get_shader_parameter("look_present")), 1)
	var skirt := TerrainSkirt.material(
		terrain.get_material(), terrain.layer_binding(), doc, 24.0, 0.3
	)
	assert_eq(skirt.shader, AuthoredTerrain.SKIRT_LOOKED_SHADER, "a new skirt follows the ground")
	# The last looked biome gone: the plain shaders again.
	doc.biome_ids = PackedStringArray([TAIGA])
	bake.sync(false)
	assert_false(terrain.is_looked(), "plain with no looked biome")
	assert_eq(terrain.get_skirt_material().shader, AuthoredTerrain.SKIRT_SHADER)


func test_mass_stamps_keep_their_materials_across_restamps() -> void:
	var vp := SubViewport.new()
	add_child_autofree(vp)
	var sums := {Vector2i.ZERO: PackedFloat64Array([8.0, 0.0, 0.0, 2.0, 1.0, 0.2])}
	var mass := {
		"shade": 0.3,
		"lift": 0.1,
		"shade_size": 1.0,
		"shade_push": 0.2,
		"lift_size": 1.0,
		"lift_push": 0.2
	}
	var rect := Vector4(-4.0, -4.0, 8.0, 8.0)
	var px := Vector2i(32, 32)
	assert_eq(GroundMassStamps.draw(vp, sums, rect, px, mass, Vector2(0.0, -1.0)), 1, "one mass")
	var shade := vp.get_node(GroundMassStamps.SHADE_NODE) as Node2D
	var lift := vp.get_node(GroundMassStamps.LIFT_NODE) as Node2D
	var shade_mat := shade.material as CanvasItemMaterial
	var lift_mat := lift.material as CanvasItemMaterial
	assert_eq(shade_mat.blend_mode, CanvasItemMaterial.BLEND_MODE_MUL)
	assert_eq(lift_mat.blend_mode, CanvasItemMaterial.BLEND_MODE_ADD)
	var shade_tex: Texture2D = shade.get_meta("texture")
	GroundMassStamps.draw(vp, sums, rect, px, mass, Vector2(1.0, 0.0))
	assert_same(vp.get_node(GroundMassStamps.SHADE_NODE), shade, "the stamp nodes are kept")
	assert_same(vp.get_node(GroundMassStamps.LIFT_NODE), lift, "both")
	assert_same(shade.get_meta("texture"), shade_tex, "and the shade's texture (same strength)")
	assert_same(shade.material, shade_mat, "the shade's material is kept")
	assert_same(lift.material, lift_mat, "and the lift's")
	assert_eq(GroundMassStamps.draw(vp, {}, rect, px, mass, Vector2(1.0, 0.0)), 0, "no masses")
	assert_same(vp.get_node(GroundMassStamps.SHADE_NODE), shade, "drawn empty, still kept")
	assert_eq(shade.get_meta("masses"), 0)
	mass.shade = 0.5
	GroundMassStamps.draw(vp, sums, rect, px, mass, Vector2(1.0, 0.0))
	assert_ne(shade.get_meta("texture"), shade_tex, "a new strength makes the shade a new texture")


## A loaded level's anchored grass is built after its terrain, so its masses come from the
## scatter's first restamp; the first brush dab's restamp then has to redraw into the stamps the
## bake rendered. Headless draws no frame, so this checks what the render needs: the restamp
## keeps those stamp nodes and draws every mass into them. A restamp that made the nodes anew drew
## none of them in the next render every other time (docs/systems/authored_terrain.md).
func test_a_loaded_levels_first_dab_redraws_its_masses_into_the_kept_stamps() -> void:
	var biome := PaletteLibrary.biome(ZONED[0])
	var doc := MapDocument.create_flat(Vector2i(8, 8), String(biome.ground_surface), "", 1234)
	doc.biome_ids = PackedStringArray([ZONED[0]])
	var level := Node3D.new()
	add_child_autofree(level)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {}, true)
	level.add_child(terrain)
	var bake := terrain.ground_look()
	assert_not_null(bake, "the grassland makes a bake")
	level.add_child(_anchored_grass(Vector2(1.0, 1.0), 8))
	bake._restamp()
	var vp := bake._viewports[0] as SubViewport
	var shade := vp.get_node(GroundMassStamps.SHADE_NODE) as Node2D
	assert_eq(shade.get_meta("masses"), 1, "the load's restamp draws the mass")
	var canvas_item := shade.get_canvas_item()
	bake._restamp()
	assert_true(is_instance_valid(shade), "the first dab's restamp keeps the rendered stamps")
	assert_same(vp.get_node(GroundMassStamps.SHADE_NODE), shade, "the same node")
	assert_eq(shade.get_canvas_item(), canvas_item, "and canvas item")
	assert_eq(shade.get_meta("masses"), 1, "with the mass drawn into it")


## The painted trees' nodes are skipped by the mass collect (their first read was a GPU readback,
## 27 ms a node), and the sums are the same as reading them: a tree's
## instances (PainterTreePack.add_instances) are never anchored.
func test_the_mass_collect_skips_painted_trees_with_the_same_sums() -> void:
	var level := Node3D.new()
	add_child_autofree(level)
	level.add_child(_anchored_grass(Vector2(1.0, 1.0), 8))
	level.add_child(_anchored_grass(Vector2(-3.0, 2.0), 7))
	var buf := PackedFloat32Array()
	for k in 3:
		var xf := Transform3D(Basis(), Vector3(2.0 * k, 0.5, -1.0 * k))
		PainterTreePack.add_instances(buf, xf, 5 + k, 10, 4)
	assert_gt(buf.size(), 0, "tree instances made")
	for i in buf.size() / 16:
		assert_eq(buf[i * 16 + 15], 0.0, "a tree instance's custom .a (the anchor flag) is 0")
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = BoxMesh.new()
	mm.instance_count = buf.size() / 16
	mm.buffer = buf
	var tree := MultiMeshInstance3D.new()
	tree.multimesh = mm
	level.add_child(tree)
	# Headless MultiMeshes read back placeholder values, so the grass alone is the reference: a real
	# renderer reads the tree node's own floats, whose anchor flag is 0 (above).
	level.remove_child(tree)
	var grass_only := GroundMassStamps.collect(level)
	level.add_child(tree)
	tree.set_meta(GroundMassStamps.NOT_MASS_META, true)
	assert_eq(
		GroundMassStamps.collect(level), grass_only, "the tree node skipped: the grass's sums"
	)
	var anchored := _anchored_grass(Vector2(4.0, 4.0), 8)
	anchored.set_meta(GroundMassStamps.NOT_MASS_META, true)
	level.add_child(anchored)
	assert_eq(GroundMassStamps.collect(level), grass_only, "a node marked a tree is never read")
	tree.free()


## A grass rule with `keep_color` (a rosette) is never bound to the zone tuft color; the other
## grass rules of the biome are.
func test_a_keep_color_grass_rule_is_not_bound_to_the_tuft_color() -> void:
	PaletteLibrary.clear_cache()
	var palette: Dictionary = PaletteLibrary.get_palette().duplicate(true)
	for biome: Dictionary in palette.biomes:
		if biome.id == ZONED[0]:
			biome["species"] = [
				{"key": "tuft", "kind": "grass", "assets": ["tuft_asset"]},
				{
					"key": "rosette",
					"kind": "grass",
					"keep_color": true,
					"assets": ["rosette_asset"]
				},
				{"key": "oak", "kind": "tree", "assets": ["oak_asset"]},
			]
	PaletteLibrary._palettes[PaletteLibrary.DEFAULT_ROOT] = palette
	var biome := PaletteLibrary.biome(ZONED[0])
	var doc := MapDocument.create_flat(Vector2i(8, 8), String(biome.ground_surface), "", 1234)
	doc.biome_ids = PackedStringArray([ZONED[0]])
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {}, true)
	add_child_autofree(terrain)
	var bake := terrain.ground_look()
	assert_not_null(bake, "the grassland makes a bake")
	assert_eq(bake._grass_assets(ZONED[0]), PackedStringArray(["tuft_asset"]), "only the tuft")
	PaletteLibrary.clear_cache()


func test_the_palette_keeps_keep_color_and_defaults_it_off() -> void:
	PaletteLibrary.clear_cache()
	for rule in PaletteLibrary.species(ZONED[0]):
		assert_true(rule.has("keep_color"), "every validated rule carries the flag")
		assert_typeof(rule.keep_color, TYPE_BOOL)
	PaletteLibrary.clear_cache()


## A MultiMeshInstance3D of `count` tufts around `anchor` (world XZ), each anchored to it in its
## custom data as AuthoredScatter's massed grass is (ScatterMass.custom_data).
func _anchored_grass(anchor: Vector2, count: int) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = BoxMesh.new()
	mm.instance_count = count
	for i in count:
		var at := anchor + Vector2.from_angle(TAU * i / count) * (0.2 + 0.05 * i)
		mm.set_instance_transform(i, Transform3D(Basis(), Vector3(at.x, 0.0, at.y)))
		mm.set_instance_custom_data(i, Color(0.0, anchor.x - at.x, anchor.y - at.y, 1.0))
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	return node


func test_two_biome_map_gives_each_biome_its_values() -> void:
	var three := [[0.2, 0.3, 0.05], [0.1, 0.2, 0.03], [0.5, 0.4, 0.04]]
	var four := [[0.3, 0.3, 0.1], [0.2, 0.3, 0.1], [0.4, 0.3, 0.1], [0.5, 0.2, 0.1]]
	var a := _look(
		{
			"zones": {"colors_linear": three},
			"brush": {"mean": 3.2},
			"rim": {"surfaces": ["dirt_opening_r5"], "strength": 0.6},
		}
	)
	var b := _look(
		{
			"zones": {"colors_linear": four, "layers": ["glade", "moss"]},
			"brush": {"mean": 4.15, "contrast": 0.3},
			"rim": {"strength": 0.4, "accent_core_m": 0.2, "core_dark": 0.3},
			"accent_shape": {"stretch": 1.0, "break": 0.5, "edge_scale": 0.6},
			"light": {"knee": 0.72},
		}
	)
	var rows := [
		{"biome": "meadow", "ground": 0},
		{"biome": "meadow", "ground": 0},
		{"biome": "forest", "ground": 2},
		{"biome": "burnt", "ground": 5},
	]
	var looks := {"meadow": a, "forest": b, "burnt": {}}
	var the_plan := GroundLookUniforms.plan(rows, looks, _layer_of)
	assert_eq(the_plan.biomes, PackedStringArray(["meadow", "forest"]))
	assert_eq(Array(the_plan.row_slots.slice(0, 5)), [0, 0, 1, -1, -1], "rows to slots")
	assert_eq(the_plan.layer_slots[0], 0, "the meadow's ground")
	assert_eq(the_plan.layer_slots[3], 1, "the forest's zone layers, not its ground")
	assert_eq(the_plan.layer_slots[4], 1)
	assert_eq(the_plan.layer_slots[2], -1)
	assert_eq(the_plan.layer_slots[5], -1, "the burnt forest draws today's ground")
	assert_eq(Array(the_plan.rim_layers.slice(0, 8)), [6, -1, -1, -1, -1, -1, -1, -1])
	var refs := [Color(0.27, 0.39, 0.05), Color(0.3, 0.35, 0.08)]
	var tables := GroundLookUniforms.ground_tables(
		the_plan, [a, b], refs, [null, null], Vector4(-1, -1, 2, 2)
	)
	assert_eq(tables.look_present, 1)
	assert_almost_eq(tables.look_brush[0].w, 3.2, 1e-6, "the meadow's brush mean")
	assert_almost_eq(tables.look_brush[1].w, 4.15, 1e-6, "the forest's")
	assert_almost_eq(tables.look_brush[1].x, 0.3, 1e-6)
	assert_almost_eq(tables.look_rim[0].z, 0.6, 1e-6, "the meadow's rim strength")
	assert_almost_eq(tables.look_rim[1].z, 0.4, 1e-6)
	assert_almost_eq(tables.look_rim_more[1].z, 0.2, 1e-6, "the forest's wet core")
	assert_almost_eq(tables.look_shape[0].z, 0.4, 1e-6, "the base accent break")
	assert_almost_eq(tables.look_shape[1].z, 0.5, 1e-6)
	assert_almost_eq(tables.look_shape[1].w, 0.6, 1e-6)
	assert_almost_eq(tables.look_light[1].z, 0.72, 1e-6, "the forest's knee")
	assert_almost_eq(
		tables.look_ref[1].y, GroundLookUniforms.as_r20_spatial(refs[1]).y, 1e-6, "the forest's ref"
	)
	assert_eq(tables.look_shape[2], Vector4(1, 0, 0, 1), "an unused slot draws today's patches")


func test_looks_past_the_slots_are_dropped() -> void:
	var colors := [[0.2, 0.3, 0.05], [0.1, 0.2, 0.03], [0.5, 0.4, 0.04]]
	var look := _look({"zones": {"colors_linear": colors}})
	var rows := []
	var looks := {}
	for i in GroundLookUniforms.SLOTS + 1:
		rows.append({"biome": "b%d" % i, "ground": i})
		looks["b%d" % i] = look
	var the_plan := GroundLookUniforms.plan(rows, looks, _layer_of)
	assert_eq(the_plan.biomes.size(), GroundLookUniforms.SLOTS)
	assert_eq(the_plan.dropped, PackedStringArray(["b%d" % GroundLookUniforms.SLOTS]))
	assert_eq(the_plan.row_slots[GroundLookUniforms.SLOTS], -1)


func test_the_bake_shader_is_warmed() -> void:
	assert_has(GraphicsWarmup.COVERED_SHADERS, "res://shaders/ground_light_field_bake.gdshader")


## The warm-up draws the bakes' canvas pipelines once in a viewport of the bakes' own format, so a
## map's first bake does not compile them (197 and 82 ms cold).
func test_the_warm_viewport_draws_what_the_bakes_draw() -> void:
	var warm := GroundLookBake.warm_viewport()
	var bake := GroundLookBake.bake_viewport("LookBake0")
	assert_eq(warm.transparent_bg, bake.transparent_bg, "same transparency")
	assert_eq(warm.disable_3d, bake.disable_3d, "2D only")
	assert_eq(warm.use_hdr_2d, bake.use_hdr_2d, "same format")
	assert_eq(warm.render_target_update_mode, SubViewport.UPDATE_ONCE, "draws once")
	var shaders := []
	var blends := []
	for child in warm.get_children():
		var item := child as CanvasItem
		if item.material is ShaderMaterial:
			shaders.append((item.material as ShaderMaterial).shader)
		elif item.material is CanvasItemMaterial:
			blends.append((item.material as CanvasItemMaterial).blend_mode)
	assert_has(shaders, GroundLookBake.BAKE_SHADER, "the light-field bake")
	assert_has(shaders, GroundLookBake.STEEP_SHADER, "the steep bake")
	assert_has(blends, CanvasItemMaterial.BLEND_MODE_MUL, "the mass stamps' multiply")
	assert_has(blends, CanvasItemMaterial.BLEND_MODE_ADD, "the mass stamps' add")
	warm.free()
	bake.free()
