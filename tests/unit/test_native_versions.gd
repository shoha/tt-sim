extends GutTest

## All-8-class native GDExtension health check: whenever the native extension is loaded at all
## (TTScatterNative or any sibling class exists in ClassDB), every one of the 8 registered C++
## classes must exist and pass its GDScript version and capability checks instead of silently
## falling back or marking individual tests pending. When no native extension is built/loaded at
## all, cleanly marks pending. Also verifies NativeSyncGuard's pure stamp and ClassDB verdict logic.

const NativeSyncGuard := preload("res://tools/native_sync_guard.gd")
const REBUILD_HINT := "rebuild with: python3 tools/native_sync.py --build"
const ALL_CLASSES: Array[StringName] = [
	&"TerraDerive",
	&"TTScatterNative",
	&"TTMannerNative",
	&"TTMapCodecNative",
	&"TTVisibilityNative",
	&"TTWaterBodiesNative",
	&"TTTreeTablesNative",
	&"TTFireNative",
]


func _any_native_loaded() -> bool:
	for cls_name in ALL_CLASSES:
		if ClassDB.class_exists(cls_name):
			return true
	return false


func test_all_eight_native_classes_exist_and_match_expected_versions() -> void:
	if not _any_native_loaded():
		pending("the native library is not built (%s): GDScript path only" % REBUILD_HINT)
		return

	for cls_name in ALL_CLASSES:
		assert_true(
			ClassDB.class_exists(cls_name),
			"native class %s missing from ClassDB (%s)" % [cls_name, REBUILD_HINT]
		)

	# 1. TerraDerive (TerraCore)
	assert_true(TerraCore.native_available(), "TerraCore.native_available() (%s)" % REBUILD_HINT)
	assert_eq(TerraCore.native_version(), TerraCore.NATIVE_VERSION, "TerraDerive version")
	assert_eq(TerraCore.native_status()["status"], TerraCore.STATUS_READY, "TerraCore status")

	# 2. TTScatterNative (ScatterNative)
	assert_true(ScatterNative.available(), "ScatterNative.available() (%s)" % REBUILD_HINT)
	assert_true(ScatterNative.active(), "ScatterNative.active()")
	var scatter_ver := ScatterNative.version()
	assert_true(scatter_ver.begins_with("ttscatter "), "TTScatterNative version prefix")
	for token in [
		ScatterNative.CAPABILITY_CURVES,
		ScatterNative.CAPABILITY_WATER,
		ScatterNative.CAPABILITY_CHUNK,
		ScatterNative.CAPABILITY_FIELDS,
		ScatterNative.CAPABILITY_WFIELD,
		ScatterNative.CAPABILITY_CROP,
		"terra",
	]:
		assert_string_contains(
			scatter_ver, token, "TTScatterNative missing '%s' (%s)" % [token, REBUILD_HINT]
		)
	assert_true(ScatterNative.chunk_active(), "ScatterNative.chunk_active()")
	assert_not_null(ScatterNative.wfield_instance(), "ScatterNative.wfield_instance()")

	# 3. TTMannerNative (PainterMannerNative)
	assert_true(
		PainterMannerNative.available(), "PainterMannerNative.available() (%s)" % REBUILD_HINT
	)
	assert_true(PainterMannerNative.active(), "PainterMannerNative.active() (%s)" % REBUILD_HINT)
	assert_eq(
		PainterMannerNative.version(),
		PainterMannerNative.EXPECTED_VERSION,
		"TTMannerNative version"
	)

	# 4. TTMapCodecNative (MapRowsCodec)
	assert_true(
		MapRowsCodec.native_available(), "MapRowsCodec.native_available() (%s)" % REBUILD_HINT
	)
	assert_true(MapRowsCodec.native_active(), "MapRowsCodec.native_active() (%s)" % REBUILD_HINT)
	assert_eq(
		MapRowsCodec.native_version(),
		MapRowsCodec.EXPECTED_NATIVE_VERSION,
		"TTMapCodecNative version"
	)

	# 5. TTVisibilityNative (VisibilityNative)
	assert_true(
		VisibilityNative.is_available(), "VisibilityNative.is_available() (%s)" % REBUILD_HINT
	)
	assert_eq(
		VisibilityNative.native_version(),
		VisibilityNative.NATIVE_VERSION,
		"TTVisibilityNative version"
	)

	# 6. TTWaterBodiesNative (WaterBodiesNative)
	assert_true(WaterBodiesNative.available(), "WaterBodiesNative.available() (%s)" % REBUILD_HINT)
	assert_true(WaterBodiesNative.active(), "WaterBodiesNative.active()")
	assert_true(WaterBodiesNative.flow_active(), "WaterBodiesNative.flow_active()")
	assert_true(WaterBodiesNative.debris_active(), "WaterBodiesNative.debris_active()")
	assert_true(WaterBodiesNative.hydrology_active(), "WaterBodiesNative.hydrology_active()")
	assert_eq(
		WaterBodiesNative.version(),
		WaterBodiesNative.EXPECTED_VERSION,
		"TTWaterBodiesNative version"
	)

	# 7. TTTreeTablesNative (PainterTreeTablesNative)
	assert_true(
		PainterTreeTablesNative.available(),
		"PainterTreeTablesNative.available() (%s)" % REBUILD_HINT
	)
	assert_true(
		PainterTreeTablesNative.active(), "PainterTreeTablesNative.active() (%s)" % REBUILD_HINT
	)
	assert_eq(
		PainterTreeTablesNative.version(),
		PainterTreeTablesNative.EXPECTED_VERSION,
		"TTTreeTablesNative version"
	)

	# 8. TTFireNative (FireNative)
	assert_true(FireNative.is_available(), "FireNative.is_available() (%s)" % REBUILD_HINT)
	assert_eq(FireNative.native_version(), FireNative.NATIVE_VERSION, "TTFireNative version")
	var fire_caps := FireNative.capabilities()
	for req in FireNative.REQUIRED_CAPS:
		assert_true(
			fire_caps.has(req), "TTFireNative missing capability '%s' (%s)" % [req, REBUILD_HINT]
		)


func test_native_sync_guard_evaluates_stamp_and_live_class_verdicts() -> void:
	# Fresh build passes everywhere.
	assert_eq(
		NativeSyncGuard.evaluate_stamp_check({"status": "fresh", "reason": "ok"}, false)["action"],
		"ok"
	)

	# Missing binary without gdextension is GDScript-only (ok); gdextension without binary fails.
	assert_eq(
		(
			NativeSyncGuard
			. evaluate_stamp_check(
				{"status": "missing", "binary_present": false, "gdextension_present": false}, false
			)["action"]
		),
		"ok"
	)
	assert_eq(
		(
			NativeSyncGuard
			. evaluate_stamp_check(
				{
					"status": "missing",
					"binary_present": false,
					"gdextension_present": true,
					"expected_lib": "native/bin/libttscatter.macos.template_debug.dylib",
				},
				false
			)["action"]
		),
		"fail"
	)

	# Hash mismatch fails locally AND on CI.
	var stale_hash := {
		"status": "stale",
		"reason": "hash_mismatch",
		"built_sha256": "aaaa1111bbbb2222",
		"current_sha256": "cccc3333dddd4444",
	}
	var fail_local := NativeSyncGuard.evaluate_stamp_check(stale_hash, false)
	assert_eq(fail_local["action"], "fail")
	assert_string_contains(String(fail_local["message"]), "python3 tools/native_sync.py --build")
	assert_eq(NativeSyncGuard.evaluate_stamp_check(stale_hash, true)["action"], "fail")

	# Missing stamp warns locally, but is skipped cleanly on CI (artifact unpack drops dotfiles).
	var missing_stamp := {"status": "stale", "reason": "missing_stamp"}
	assert_eq(NativeSyncGuard.evaluate_stamp_check(missing_stamp, false)["action"], "warn")
	assert_eq(NativeSyncGuard.evaluate_stamp_check(missing_stamp, true)["action"], "ok")

	# Live ClassDB evaluation: none loaded -> ok; partial load -> fail; stale TerraDerive -> fail.
	assert_eq(
		NativeSyncGuard.evaluate_live_classes([] as Array[StringName], "", "terra 56")["action"],
		"ok"
	)
	var partial: Array[StringName] = [&"TTScatterNative", &"TerraDerive"]
	var partial_verdict := NativeSyncGuard.evaluate_live_classes(partial, "terra 56", "terra 56")
	assert_eq(partial_verdict["action"], "fail")
	assert_string_contains(String(partial_verdict["message"]), "TTFireNative")
	var stale_terra := NativeSyncGuard.evaluate_live_classes(
		ALL_CLASSES, "terra 52 older", TerraCore.NATIVE_VERSION
	)
	assert_eq(stale_terra["action"], "fail")
	assert_string_contains(String(stale_terra["message"]), "terra 52 older")
	var ok_verdict := NativeSyncGuard.evaluate_live_classes(
		ALL_CLASSES, TerraCore.NATIVE_VERSION, TerraCore.NATIVE_VERSION
	)
	assert_eq(ok_verdict["action"], "ok")

	# Source text parser matches live TerraCore.NATIVE_VERSION.
	var parsed_ver := NativeSyncGuard.expected_terra_version_from_source(
		FileAccess.get_file_as_string(NativeSyncGuard.TERRA_CORE_SOURCE)
	)
	assert_eq(parsed_ver, TerraCore.NATIVE_VERSION)
