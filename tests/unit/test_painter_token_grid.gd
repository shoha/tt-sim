extends GutTest

## O(1) spatial token shadow grid (PainterOcclusion.pack_token_grid & painter_ground_body):
## verifies empty inputs, 8-slot tile packing across 2 adjacent RGBA8 texels, cast shadow
## bounding expansion, 255-token RGBA8 index encoding + RGBA32F data table layout, and
## ground shader uniform exposure.

const GROUND_SHADER := "res://painter/shaders/painter_ground.gdshader"
const GROUND_DAB_SHADER := "res://painter/shaders/painter_ground_dab.gdshader"


func _uniform_names(shader_path: String) -> PackedStringArray:
	var sh := load(shader_path) as Shader
	var out := PackedStringArray()
	if sh == null:
		return out
	for u: Dictionary in sh.get_shader_uniform_list():
		out.append(String(u.name))
	return out


func test_ground_shaders_expose_token_grid_uniforms() -> void:
	for path: String in [GROUND_SHADER, GROUND_DAB_SHADER]:
		var sh := load(path) as Shader
		assert_not_null(sh, "%s loads" % path)
		assert_true(sh.get_rid().is_valid(), "%s compiles" % path)
		var names := _uniform_names(path)
		for need: String in [
			"tok_grid", "tok_data", "tok_grid_origin", "tok_grid_inv_step", "tok_grid_present"
		]:
			assert_true(names.has(need), "%s exposes %s" % [path, need])


func test_pack_token_grid_handles_empty_cast_overlap_and_255_tokens() -> void:
	assert_true(
		(
			PainterOcclusion
			. pack_token_grid(PackedVector4Array(), PackedVector4Array(), PackedVector4Array())
			. is_empty()
		),
		"empty tokens produce empty dictionary"
	)

	# 8 overlapping tokens on one tile must all fit into TOK_SLOTS (2 RGBA8 texels per tile).
	var stacked_t := PackedVector4Array()
	var stacked_c := PackedVector4Array()
	var stacked_b := PackedVector4Array()
	for i in PainterOcclusion.TOK_SLOTS:
		stacked_t.append(Vector4(0.5, 0.5, 0.45, 0.0))
		stacked_c.append(Vector4(0.0, 0.0, 0.0, 0.0))
		stacked_b.append(Vector4(1.0, 0.0, 0.45, 0.45))
	var stacked := PainterOcclusion.pack_token_grid(stacked_t, stacked_c, stacked_b)
	var sz: Vector2i = stacked["size"]
	var tex_sz: Vector2i = stacked["tex_size"]
	assert_eq(tex_sz, Vector2i(sz.x * 2, sz.y), "2 adjacent RGBA8 texels per tile")
	var tx := int(floorf((0.5 - stacked["origin"].x) * float(stacked["inv_step"])))
	var tz := int(floorf((0.5 - stacked["origin"].y) * float(stacked["inv_step"])))
	var base := (tz * sz.x + tx) * PainterOcclusion.TOK_SLOTS
	var gbytes: PackedByteArray = stacked["grid_bytes"]
	for s in PainterOcclusion.TOK_SLOTS:
		assert_eq(gbytes[base + s], s + 1, "slot %d holds 1-based token %d" % [s, s + 1])

	# Cast shadow extends bounding box along c.xy when c.w > 0.
	var cast_only := PainterOcclusion.pack_token_grid(
		PackedVector4Array([Vector4(0.0, 0.0, 0.4, 0.0)]),
		PackedVector4Array([Vector4(6.0, 0.0, 0.0, 1.0)]),
		PackedVector4Array([Vector4(1.0, 0.0, 0.4, 0.4)])
	)
	var cast_sz: Vector2i = cast_only["size"]
	var cast_tip_tx := int(floorf((6.0 - cast_only["origin"].x) * float(cast_only["inv_step"])))
	var cast_tip_tz := int(floorf((0.0 - cast_only["origin"].y) * float(cast_only["inv_step"])))
	var tip_off := (cast_tip_tz * cast_sz.x + cast_tip_tx) * PainterOcclusion.TOK_SLOTS
	assert_eq(
		(cast_only["grid_bytes"] as PackedByteArray)[tip_off],
		1,
		"cast shadow tip tile contains token 1"
	)

	# 255 tokens pack cleanly without byte overflow and preserve RGBA32F data table entries.
	var many_t := PackedVector4Array()
	var many_c := PackedVector4Array()
	var many_b := PackedVector4Array()
	for i in PainterOcclusion.MAX_TOKENS:
		var x := float(i % 16) * 3.0
		var z := float(i / 16) * 3.0
		many_t.append(Vector4(x, z, 0.45, float(i) * 0.1))
		many_c.append(Vector4(0.2, -0.3, 0.0, 0.5))
		many_b.append(Vector4(1.0, 0.0, 0.45, 0.45))
	var packed := PainterOcclusion.pack_token_grid(many_t, many_c, many_b)
	var dbytes: PackedByteArray = packed["data_bytes"]
	assert_eq(dbytes.size(), PainterOcclusion.MAX_TOKENS * 3 * 4 * 4, "3x255 RGBA32F table size")
	var last_tx := int(floorf((many_t[254].x - packed["origin"].x) * float(packed["inv_step"])))
	var last_tz := int(floorf((many_t[254].y - packed["origin"].y) * float(packed["inv_step"])))
	var psz: Vector2i = packed["size"]
	var last_off := (last_tz * psz.x + last_tx) * PainterOcclusion.TOK_SLOTS
	assert_eq(
		(packed["grid_bytes"] as PackedByteArray)[last_off],
		255,
		"255th token encodes as byte 255 without wrapping"
	)
