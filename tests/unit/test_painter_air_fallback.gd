extends GutTest

## Renderer-aware PainterAir guard & inline opaque-shader fallback verification:
## - Resolves Forward+ MSAA 0x -> COMPOSITOR, Forward+ MSAA 2x/4x/8x -> INLINE_FALLBACK,
##   Forward Mobile (0x/2x/4x/8x) -> INLINE_FALLBACK, Compatibility -> INLINE_FALLBACK.
## - Never attaches a POST_OPAQUE CompositorEffect on renderers without POST_OPAQUE support.
## - Syncs and clears global uniforms on MSAA switches, camera projection switches (ortho vs
##   perspective Eye View), and Painted -> Classic release.
## - Guarantees opaque Painted shaders include painter_air.gdshaderinc with zero new varyings while
##   all water, elevated WaterLayer, BallisticWaterfall, mist, and GridOverlay shaders exclude it.

const OPAQUE_AIR_SHADERS: Array[String] = [
	"res://painter/shaders/painter_ground.gdshader",
	"res://painter/shaders/painter_ground_clip.gdshader",
	"res://painter/shaders/painter_ground_clip_fast.gdshader",
	"res://painter/shaders/painter_ground_dab.gdshader",
	"res://painter/shaders/painter_cave_rock.gdshader",
	"res://painter/shaders/painter_structure_manner.gdshader",
	"res://painter/shaders/painter_structure.gdshader",
	"res://painter/shaders/painter_yard.gdshader",
	"res://painter/shaders/painter_yard_ground.gdshader",
	"res://painter/shaders/painter_prop.gdshader",
	"res://painter/shaders/painter_plant.gdshader",
	"res://painter/shaders/painter_solid.gdshader",
	"res://painter/shaders/painter_grass_mark.gdshader",
	"res://painter/shaders/painter_grass_mark_nostencil.gdshader",
	"res://painter/shaders/painter_tree_blockin.gdshader",
	"res://painter/shaders/painter_tree_stroke.gdshader",
	"res://painter/shaders/painter_tree_impostor.gdshader",
]

const PERSP_ONLY_WATER_SHADERS: Array[String] = [
	"res://painter/shaders/painter_water.gdshader",
	"res://painter/shaders/painter_water_layer.gdshader",
	"res://painter/shaders/painter_ballistic_waterfall.gdshader",
]

const UNGLAZED_WATER_SHADERS: Array[String] = [
	"res://painter/shaders/painter_waterfall_mist.gdshader",
	"res://painter/shaders/painter_waterfall.gdshader",
	"res://shaders/grid_overlay.gdshader",
]


func after_each() -> void:
	PainterAir.clear_globals()


func test_resolve_mode_matrix_across_renderers_and_msaa() -> void:
	# Forward+: 0x uses native POST_OPAQUE compute compositor; any MSAA > 0 uses inline fallback
	# (Godot 4.7.2 Metal MSAA resolve overwrites POST_OPAQUE output).
	assert_eq(
		PainterAir.resolve_mode("forward_plus", Viewport.MSAA_DISABLED),
		PainterAir.AirMode.COMPOSITOR,
		"Forward+ MSAA 0x -> COMPOSITOR"
	)
	for msaa: Viewport.MSAA in [Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_8X]:
		assert_eq(
			PainterAir.resolve_mode("forward_plus", msaa),
			PainterAir.AirMode.INLINE_FALLBACK,
			"Forward+ MSAA %d -> INLINE_FALLBACK" % msaa
		)

	# Forward Mobile: lacks POST_OPAQUE callback and color STORAGE_BIT -> INLINE_FALLBACK for all
	# MSAA levels, and supports_compositor_for is false (never attaches CompositorEffect).
	for msaa: Viewport.MSAA in [
		Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_8X
	]:
		assert_eq(
			PainterAir.resolve_mode("mobile", msaa),
			PainterAir.AirMode.INLINE_FALLBACK,
			"Forward Mobile MSAA %d -> INLINE_FALLBACK" % msaa
		)

	assert_eq(
		PainterAir.resolve_mode("gl_compatibility", Viewport.MSAA_DISABLED),
		PainterAir.AirMode.INLINE_FALLBACK,
		"Compatibility -> INLINE_FALLBACK"
	)
	assert_true(PainterAir.supports_compositor_for("forward_plus"), "Forward+ supports compositor")
	assert_false(PainterAir.supports_compositor_for("mobile"), "Mobile does not support compositor")
	assert_false(
		PainterAir.supports_compositor_for("gl_compatibility"),
		"Compatibility does not support compositor"
	)


func test_live_msaa_and_camera_toggle_switches_compositor_and_inline_globals() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(640, 360)
	vp.msaa_3d = Viewport.MSAA_DISABLED
	add_child_autofree(vp)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 14.0
	cam.position = Vector3(0.0, 12.0, 12.0)
	cam.rotation_degrees = Vector3(-35.0, 0.0, 0.0)
	vp.add_child(cam)
	cam.current = true

	var air := PainterAir.new()
	air.viewport = vp
	air.air = Vector3(0.85, 0.04, 0.11)
	air.share = 0.35
	air.top = 3.5
	air.falloff = 0.4
	air.dark = Vector3(0.55, -0.02, -0.09)
	air.darks = 0.55
	air.ground_mid = 1.0

	# MSAA 0x: Forward+ uses native POST_OPAQUE compositor; Mobile uses inline fallback.
	air._pre_draw()
	var method := RenderingServer.get_current_rendering_method()
	if PainterAir.supports_compositor_for(method):
		assert_true(air.uses_compositor(), "Forward+ MSAA 0x uses compositor")
		assert_true(air.enabled, "CompositorEffect enabled on Forward+ MSAA 0x")
		var look0: Vector4 = PainterAir.published[PainterAir.GLOBAL_LOOK]
		assert_almost_eq(look0.w, 0.0, 1e-5, "inline fallback inactive while compositor draws")
	else:
		assert_true(air.uses_inline_fallback(), "Mobile MSAA 0x uses inline fallback")
		assert_false(air.enabled, "CompositorEffect disabled on Mobile MSAA 0x")
		var look0: Vector4 = PainterAir.published[PainterAir.GLOBAL_LOOK]
		assert_almost_eq(look0.w, 1.0, 1e-5, "inline fallback active on Mobile MSAA 0x")

	# Switch viewport to MSAA 4x: compositor disabled, inline fallback globals populated.
	vp.msaa_3d = Viewport.MSAA_4X
	air._pre_draw()
	assert_true(air.uses_inline_fallback(), "MSAA 4x switches to inline fallback")
	assert_false(air.enabled, "CompositorEffect disabled under MSAA 4x")
	var look4: Vector4 = PainterAir.published[PainterAir.GLOBAL_LOOK]
	var air4: Vector4 = PainterAir.published[PainterAir.GLOBAL_AIR]
	var valley4: Vector4 = PainterAir.published[PainterAir.GLOBAL_VALLEY]
	var dark4: Vector4 = PainterAir.published[PainterAir.GLOBAL_DARK]
	assert_almost_eq(look4.w, 1.0, 1e-5, "inline fallback enabled in global uniform")
	assert_almost_eq(air4.w, 0.35, 1e-5, "valley share published")
	assert_almost_eq(valley4.x, 3.5, 1e-5, "valley top published")
	assert_almost_eq(dark4.w, 0.55, 1e-5, "far darks amount published")

	# Perspective camera (Eye View): routes to INLINE_FALLBACK with radial reach band (never runs
	# the ortho POST_OPAQUE compute compositor).
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	air._pre_draw()
	assert_true(air.uses_inline_fallback(), "perspective Eye View routes to inline fallback")
	assert_false(air.enabled, "CompositorEffect disabled under perspective Eye View")
	var look_eye: Vector4 = PainterAir.published[PainterAir.GLOBAL_LOOK]
	var band_eye: Vector4 = PainterAir.published[PainterAir.GLOBAL_BAND]
	assert_almost_eq(look_eye.w, 1.0, 1e-5, "perspective Eye View activates inline air")
	assert_almost_eq(
		band_eye.x, PainterAir.PERSP_BEGIN_M, 1e-5, "perspective foreground kept crisp to 12 m"
	)
	assert_gte(band_eye.y, PainterAir.PERSP_END_MIN_M, "perspective far end reaches map horizon")

	# Back to ortho, then zeroing share & darks (Classic restore) clears inline active bit.
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	air._pre_draw()
	assert_almost_eq((PainterAir.published[PainterAir.GLOBAL_LOOK] as Vector4).w, 1.0, 1e-5)
	air.share = 0.0
	air.darks = 0.0
	air.sync_globals()
	assert_almost_eq(
		(PainterAir.published[PainterAir.GLOBAL_LOOK] as Vector4).w,
		0.0,
		1e-5,
		"leaving Painted clears inline air immediately"
	)


func test_opaque_shaders_compile_inline_air_and_water_shaders_exclude_it() -> void:
	# Inline air include declares zero varyings (preserves Metal 31-varying headroom).
	var inc_src := FileAccess.get_file_as_string("res://painter/shaders/painter_air.gdshaderinc")
	assert_string_contains(inc_src, "painter_air_apply", "include defines painter_air_apply")
	assert_string_contains(inc_src, "pair_chroma_cap", "include preserves gold chroma cap")
	for line in inc_src.split("\n"):
		assert_false(
			line.strip_edges().begins_with("varying "), "painter_air.gdshaderinc adds zero varyings"
		)

	# Every opaque Painted shader loads & compiles cleanly with inline PainterAir.
	for path: String in OPAQUE_AIR_SHADERS:
		var sh := load(path) as Shader
		assert_not_null(sh, "%s loads" % path)
		assert_true(sh.get_rid().is_valid(), "%s compiles cleanly" % path)

	# Water surfaces apply ONLY perspective radial aerial recession (`painter_air_apply_perspective`,
	# skipping ortho and valley air) so distant lakes recede in Perspective views with zero ortho
	# over-glazing.
	for path: String in PERSP_ONLY_WATER_SHADERS:
		var src := FileAccess.get_file_as_string(path)
		assert_true(
			src.contains("painter_air_apply_perspective("),
			"%s applies perspective-only aerial recession" % path
		)
		assert_false(
			src.contains("painter_air_apply("),
			"%s never applies ortho valley air (zero ortho water over-glazing)" % path
		)

	# Mist, waterfall overlays, and GridOverlay MUST exclude painter_air.gdshaderinc completely.
	for path: String in UNGLAZED_WATER_SHADERS:
		var src := FileAccess.get_file_as_string(path)
		assert_false(
			src.contains("painter_air.gdshaderinc"),
			"%s excludes painter_air.gdshaderinc (zero water over-glazing)" % path
		)
