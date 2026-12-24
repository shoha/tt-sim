extends GutTest

## V3 Procedural Audio, Positional Ambient Soundscapes & Active Music Bus:
## 1. ProceduralSoundBank deterministic seamless AudioStreamWAV synthesis, PCM16 validity,
##    click-free loop boundary seams, and fast cached initialization.
## 2. AmbienceDirector reactive mix targets across Sunny/Rain/Storm/Night/Dusk/Cave/Hearth,
##    camera mode presence (OrbitView, PerspectiveOrbitView, EyeView), and Authoring preview.
## 3. Spatial 3D water/waterfall anchor extraction (BallisticWaterfall, WaterField, MapDocument),
##    pooling cap (<= 4 AudioStreamPlayer3D), ortho/perspective attenuation, and zero-leak teardown.
## 4. AudioManager BUS_MUSIC mood crossfade, mute/volume compliance, and focus-loss ducking.
## 5. EyeView surface-aware footsteps (grass/stone/wood/water) & BoardTokenAnimationTree SFX
##    routing (`damage01`, `down01`, `emote01`) plus live GameMap integration.

const GAME_MAP_SCENE := preload("res://scenes/states/playing/game_map.tscn")

var _saved_music_vol: float = 1.0
var _saved_music_muted: bool = false
var _saved_sfx_vol: float = 1.0
var _saved_sfx_muted: bool = false
var _game_map: GameMap = null
var _procedural_played: Array[StringName] = []
var _music_moods: Array[StringName] = []


func before_all() -> void:
	_game_map = GAME_MAP_SCENE.instantiate()
	var stand_in := Node.new()
	get_tree().root.add_child(stand_in)
	get_tree().current_scene = stand_in
	add_child(_game_map)
	get_tree().current_scene = null
	stand_in.free()


func before_each() -> void:
	_saved_music_vol = AudioManager.get_bus_volume(AudioManager.BUS_MUSIC)
	_saved_music_muted = AudioManager.is_bus_muted(AudioManager.BUS_MUSIC)
	_saved_sfx_vol = AudioManager.get_bus_volume(AudioManager.BUS_SFX)
	_saved_sfx_muted = AudioManager.is_bus_muted(AudioManager.BUS_SFX)
	AudioManager.stop_music(0.0)
	AudioManager.clear_procedural_cooldowns()
	AudioManager.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	AudioManager.advance_music(1.0)
	_procedural_played.clear()
	_music_moods.clear()
	if not AudioManager.procedural_sfx_played.is_connected(_on_procedural_sfx_played):
		AudioManager.procedural_sfx_played.connect(_on_procedural_sfx_played)
	if not AudioManager.music_mood_changed.is_connected(_on_music_mood_changed):
		AudioManager.music_mood_changed.connect(_on_music_mood_changed)


func after_each() -> void:
	if is_instance_valid(_game_map):
		AmbienceDirector.detach(_game_map)
	if AudioManager.procedural_sfx_played.is_connected(_on_procedural_sfx_played):
		AudioManager.procedural_sfx_played.disconnect(_on_procedural_sfx_played)
	if AudioManager.music_mood_changed.is_connected(_on_music_mood_changed):
		AudioManager.music_mood_changed.disconnect(_on_music_mood_changed)
	AudioManager.stop_music(0.0)
	AudioManager.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	AudioManager.advance_music(1.0)
	AudioManager.set_bus_volume(AudioManager.BUS_MUSIC, _saved_music_vol)
	AudioManager.set_bus_mute(AudioManager.BUS_MUSIC, _saved_music_muted)
	AudioManager.set_bus_volume(AudioManager.BUS_SFX, _saved_sfx_vol)
	AudioManager.set_bus_mute(AudioManager.BUS_SFX, _saved_sfx_muted)
	FoliageDensityController.fraction = 1.0


func after_all() -> void:
	if is_instance_valid(_game_map):
		AmbienceDirector.detach(_game_map)
		_game_map.free()
		_game_map = null
	FoliageDensityController.fraction = 1.0


func _on_procedural_sfx_played(sound: StringName) -> void:
	_procedural_played.append(sound)


func _on_music_mood_changed(mood: StringName) -> void:
	_music_moods.append(mood)


# ============================================================================
# 1. ProceduralSoundBank Synthesis, Determinism, Seams & Speed
# ============================================================================


func test_bank_synthesizes_all_valid_non_silent_finite_pcm16_streams() -> void:
	ProceduralSoundBank.clear_cache()
	var report := ProceduralSoundBank.warm_all()
	var cold_ms := float(report["ms"])
	gut.p("ProceduralSoundBank.warm_all(): %d sounds in %.2f ms" % [int(report["count"]), cold_ms])
	assert_eq(ProceduralSoundBank.cached_count(), ProceduralSoundBank.all_sounds().size())
	assert_lt(
		cold_ms,
		TimingBudget.limit(60.0),
		"cold bank synthesis stays fast (%s)" % TimingBudget.describe(60.0)
	)

	for id in ProceduralSoundBank.all_sounds():
		var wav := ProceduralSoundBank.get_stream(id)
		assert_not_null(wav, "%s synthesizes a stream" % String(id))
		assert_eq(wav.format, AudioStreamWAV.FORMAT_16_BITS, "%s is 16-bit PCM" % String(id))
		assert_eq(wav.mix_rate, ProceduralSoundBank.SAMPLE_RATE, "%s is 22050 Hz" % String(id))
		assert_gt(wav.data.size(), 100, "%s carries non-empty PCM bytes" % String(id))

		var samples := ProceduralSoundBank.decode_pcm16(wav)
		assert_gt(samples.size(), 100, "%s decodes frames" % String(id))
		var peak := 0.0
		var sq := 0.0
		var sum := 0.0
		for v in samples:
			assert_true(is_finite(v), "%s sample is finite" % String(id))
			peak = maxf(peak, absf(v))
			sq += v * v
			sum += v
		var mean := sum / float(samples.size())
		assert_lt(absf(mean), 1e-3, "%s has negligible DC offset (mean %.6f)" % [String(id), mean])
		var rms := sqrt(sq / float(samples.size()))
		assert_gt(rms, 0.02, "%s is non-silent (rms %.4f)" % [String(id), rms])
		assert_lte(peak, 0.99, "%s stays within headroom (peak %.4f)" % [String(id), peak])

		if ProceduralSoundBank.is_loop(id):
			assert_eq(wav.loop_mode, AudioStreamWAV.LOOP_FORWARD, "%s loops forward" % String(id))
			assert_eq(wav.loop_begin, 0, "%s loop_begin is 0" % String(id))
			assert_eq(wav.loop_end, samples.size(), "%s loop_end matches frames" % String(id))
			var seam := ProceduralSoundBank.measure_loop_seam_ratio(wav)
			assert_lt(seam, 4.0, "%s has click-free seamless boundary (ratio %.3f)" % [id, seam])
		else:
			assert_eq(wav.loop_mode, AudioStreamWAV.LOOP_DISABLED, "%s is one-shot" % String(id))
			assert_lt(absf(samples[0]), 0.08, "%s starts cleanly near zero" % String(id))
			assert_lt(
				absf(samples[samples.size() - 1]), 0.08, "%s ends cleanly near zero" % String(id)
			)

	# Spatial water loops must stay mono so AudioStreamPlayer3D pans accurately.
	assert_false(ProceduralSoundBank.get_stream(ProceduralSoundBank.ENV_RIVER).stereo)
	assert_false(ProceduralSoundBank.get_stream(ProceduralSoundBank.ENV_WATERFALL).stereo)
	# Ambient music pads are wide stereo.
	for music_id in ProceduralSoundBank.MUSIC_SOUNDS:
		assert_true(ProceduralSoundBank.get_stream(music_id).stereo, "%s is stereo" % music_id)


func test_bank_synthesis_is_byte_deterministic_and_cached() -> void:
	ProceduralSoundBank.clear_cache()
	var first_bytes := {}
	for id in ProceduralSoundBank.all_sounds():
		var wav := ProceduralSoundBank.get_stream(id)
		first_bytes[id] = wav.data.duplicate()
		# Cache hit returns identical object reference.
		assert_same(ProceduralSoundBank.get_stream(id), wav, "%s returns cached stream" % id)

	ProceduralSoundBank.clear_cache()
	assert_eq(ProceduralSoundBank.cached_count(), 0)
	for id in ProceduralSoundBank.all_sounds():
		var again := ProceduralSoundBank.get_stream(id)
		assert_eq(again.data, first_bytes[id], "%s regenerates byte-identical PCM" % id)

	assert_null(ProceduralSoundBank.get_stream(&"_no_such_sound"))
	assert_eq(
		ProceduralSoundBank.resolve_music_stream_id(&"pastoral"), ProceduralSoundBank.MUSIC_DAY
	)
	assert_eq(
		ProceduralSoundBank.resolve_music_stream_id(&"mystery"), ProceduralSoundBank.MUSIC_DUSK
	)
	assert_eq(
		ProceduralSoundBank.resolve_music_stream_id(&"dungeon"), ProceduralSoundBank.MUSIC_NIGHT
	)
	assert_eq(
		ProceduralSoundBank.resolve_music_stream_id(&"grimdark"), ProceduralSoundBank.MUSIC_STORM
	)
	assert_gt(ProceduralSoundBank.music_scale_ratios(&"day").size(), 4)


# ============================================================================
# 2. AmbienceDirector Reactive Mix Solver
# ============================================================================


func test_mix_targets_react_across_sunny_rain_storm_night_dusk_cave_hearth_and_cameras() -> void:
	var sunny := (
		AmbienceDirector
		. compute_mix_targets(
			{
				"mood": "summer",
				"preset": "outdoor_day",
				"elevation_deg": 48.0,
				"rain_intensity": 0.0,
				"wind_intensity": 0.1,
				"wind_speed_mps": 2.0,
				"camera_mode": &"orbit",
				"camera_distance": 14.0,
			}
		)
	)
	assert_gt(float(sunny["beds"][ProceduralSoundBank.ENV_FOREST_DAY]), 0.35, "sunny forest bed")
	assert_gt(float(sunny["beds"][ProceduralSoundBank.ENV_WIND]), 0.05, "gentle outdoor breeze")
	assert_eq(float(sunny["beds"][ProceduralSoundBank.ENV_RAIN]), 0.0, "no rain on sunny day")
	assert_eq(float(sunny["beds"][ProceduralSoundBank.ENV_STORM]), 0.0, "no storm on sunny day")
	assert_eq(float(sunny["beds"][ProceduralSoundBank.ENV_CAVE]), 0.0, "no cave outdoors")
	assert_false(bool(sunny["thunder_active"]), "no thunder on sunny day")
	assert_eq(sunny["music_mood"], ProceduralSoundBank.MOOD_DAY, "sunny selects Day music")

	var storm := (
		AmbienceDirector
		. compute_mix_targets(
			{
				"mood": "grimdark",
				"preset": "outdoor_overcast",
				"elevation_deg": 24.0,
				"rain_intensity": 0.9,
				"wind_intensity": 0.95,
				"wind_speed_mps": 13.5,
				"camera_mode": &"eye",
				"camera_distance": 0.0,
			}
		)
	)
	assert_gt(float(storm["beds"][ProceduralSoundBank.ENV_RAIN]), 0.80, "heavy rain bed surges")
	assert_gt(float(storm["beds"][ProceduralSoundBank.ENV_STORM]), 0.70, "storm rumble surges")
	assert_gt(float(storm["beds"][ProceduralSoundBank.ENV_WIND]), 0.80, "gale wind surges")
	assert_lt(
		float(storm["beds"][ProceduralSoundBank.ENV_FOREST_DAY]),
		0.08,
		"birds quiet down in heavy storm"
	)
	assert_true(bool(storm["thunder_active"]), "heavy storm enables distant thunder")
	assert_gt(float(storm["wind_pitch"]), 1.08, "gale raises wind pitch")
	assert_eq(storm["music_mood"], ProceduralSoundBank.MOOD_STORM, "storm selects Storm music")

	var night := (
		AmbienceDirector
		. compute_mix_targets(
			{
				"mood": "summer",
				"preset": "outdoor_night",
				"elevation_deg": -8.0,
				"time_of_day": 23.0,
				"camera_mode": &"eye",
			}
		)
	)
	assert_gt(float(night["beds"][ProceduralSoundBank.ENV_NIGHT]), 0.50, "night crickets active")
	assert_eq(
		float(night["beds"][ProceduralSoundBank.ENV_FOREST_DAY]), 0.0, "no day birds at night"
	)
	assert_eq(night["music_mood"], ProceduralSoundBank.MOOD_NIGHT, "night selects Night music")

	var dusk := (
		AmbienceDirector
		. compute_mix_targets(
			{
				"mood": "dusk",
				"preset": "outdoor_sunset",
				"elevation_deg": 7.0,
				"time_of_day": 18.0,
				"camera_mode": &"perspective_orbit",
				"camera_distance": 20.0,
			}
		)
	)
	assert_eq(dusk["music_mood"], ProceduralSoundBank.MOOD_DUSK, "dusk selects Dusk music")

	var cave := (
		AmbienceDirector
		. compute_mix_targets(
			{
				"mood": RenderStyle.ENCLOSED_MOOD,
				"preset": "cave",
				"is_enclosed": true,
				"rain_intensity": 1.0,
				"wind_intensity": 1.0,
				"camera_mode": &"eye",
			}
		)
	)
	assert_gt(float(cave["beds"][ProceduralSoundBank.ENV_CAVE]), 0.70, "cave bed active")
	assert_eq(float(cave["beds"][ProceduralSoundBank.ENV_RAIN]), 0.0, "rain silenced in cave")
	assert_eq(float(cave["beds"][ProceduralSoundBank.ENV_WIND]), 0.0, "wind silenced in cave")
	assert_false(bool(cave["thunder_active"]), "thunder silenced in enclosed cave")
	assert_eq(
		cave["music_mood"], ProceduralSoundBank.MOOD_NIGHT, "cave selects Dungeon/Night music"
	)

	var tavern := (
		AmbienceDirector
		. compute_mix_targets(
			{
				"mood": RenderStyle.ENCLOSED_MOOD,
				"preset": "tavern",
				"is_enclosed": true,
				"has_hearth": true,
				"camera_mode": &"orbit",
				"camera_distance": 14.0,
			}
		)
	)
	assert_gt(float(tavern["beds"][ProceduralSoundBank.ENV_HEARTH]), 0.50, "hearth bed in tavern")
	assert_eq(tavern["music_mood"], ProceduralSoundBank.MOOD_DUSK, "tavern gets warm Dusk music")

	# Camera presence hierarchy: EyeView > PerspectiveOrbitView > wide OrbitView, Authoring softer.
	var eye_mix := AmbienceDirector.compute_mix_targets(
		{"mood": "summer", "camera_mode": &"eye", "camera_distance": 0.0}
	)
	var persp_mix := AmbienceDirector.compute_mix_targets(
		{"mood": "summer", "camera_mode": &"perspective_orbit", "camera_distance": 45.0}
	)
	var far_orbit := AmbienceDirector.compute_mix_targets(
		{"mood": "summer", "camera_mode": &"orbit", "camera_distance": 90.0}
	)
	var auth_mix := AmbienceDirector.compute_mix_targets(
		{"mood": "summer", "camera_mode": &"orbit", "camera_distance": 14.0, "authoring": true}
	)
	assert_gt(float(eye_mix["camera_presence"]), float(persp_mix["camera_presence"]))
	assert_gt(float(persp_mix["camera_presence"]), float(far_orbit["camera_presence"]))
	assert_lt(
		float(auth_mix["beds"][ProceduralSoundBank.ENV_FOREST_DAY]),
		float(sunny["beds"][ProceduralSoundBank.ENV_FOREST_DAY]),
		"authoring mode gently attenuates preview ambience"
	)


# ============================================================================
# 3. Spatial 3D Water & Waterfall Anchor Pooling and Clean Teardown
# ============================================================================


func test_spatial_water_anchor_extraction_camera_attenuation_pooling_and_teardown() -> void:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass_alpine", "1", 42)
	var river := WaterBody.river(
		1,
		PackedVector2Array([Vector2(-12.0, 0.0), Vector2(0.0, 0.0), Vector2(12.0, 0.0)]),
		PackedFloat32Array([2.0, 2.2, 2.0]),
		WaterBody.Depth.WAIST,
		0.0,
		1.2
	)
	doc.water_bodies = [river]
	(
		MapWaterIO
		. set_ballistic_waterfalls(
			doc,
			[
				{
					"id": 1,
					"brink": [2.0, 4.5, -2.0],
					"launch_dir": [0.0, 1.0],
					"launch_speed": 2.0,
					"brink_width": 3.0,
					"plunge_y": 0.0,
					"energy": 0.9,
				}
			]
		)
	)
	var anchors := AmbienceDirector.collect_water_anchors(doc, null, null)
	assert_gte(anchors.size(), 3, "extracts ballistic waterfall + river anchors")
	var has_fall := false
	var has_river := false
	for a in anchors:
		if a["kind"] == &"waterfall":
			has_fall = true
		elif a["kind"] == &"river":
			has_river = true
	assert_true(has_fall, "ballistic waterfall anchor found")
	assert_true(has_river, "river anchors found")

	# WaterField extraction: steep high-energy cell -> waterfall, flowing cell -> river.
	var wf := WaterField.new()
	wf.size = Vector2i(16, 16)
	wf.step = Vector2(1.0, 1.0)
	wf.origin = Vector2(-8.0, -8.0)
	var n := wf.size.x * wf.size.y
	wf.depth.resize(n)
	wf.w.resize(n)
	wf.steep.resize(n)
	wf.energy.resize(n)
	wf.flow_u.resize(n)
	wf.flow_u.fill(WaterField.NO_FLOW_U)
	wf.depth[0] = 0.8
	wf.steep[0] = 0.75
	wf.energy[0] = 0.9
	wf.depth[15 * 16 + 15] = 0.5
	wf.flow_u[15 * 16 + 15] = 4.0
	wf.energy[15 * 16 + 15] = 0.25
	var field_anchors := AmbienceDirector.collect_water_anchors(null, null, wf)
	assert_eq(field_anchors.size(), 2, "WaterField produces waterfall and river anchors")

	# Pooling cap strictly <= 4 even with 12 nearby candidates.
	var many: Array[Dictionary] = []
	for i in 12:
		(
			many
			. append(
				{
					"id": "r_%d" % i,
					"kind": &"river" if i > 0 else &"waterfall",
					"at": Vector3(float(i) * 1.5, 0.0, 0.0),
					"strength": 0.9,
				}
			)
		)
	var eye_picked := AmbienceDirector.pick_water_anchors(
		many, &"eye", Vector3(0.0, 1.6, 0.0), Vector3.FORWARD, 0.0, Vector3.ZERO
	)
	assert_eq(eye_picked.size(), AmbienceDirector.MAX_WATER_ANCHORS, "capped at 4 spatial anchors")
	assert_eq(eye_picked[0]["kind"], &"waterfall", "closest waterfall ranks loudest")

	# Far outside EyeView reach drops to 0.
	var far_picked := AmbienceDirector.pick_water_anchors(
		many, &"eye", Vector3(200.0, 1.6, 200.0), Vector3.FORWARD, 0.0, Vector3.ZERO
	)
	assert_eq(far_picked.size(), 0, "distant water outside EyeView reach is silent")

	# Orthographic camera high above the board still hears water along its sight axis.
	var ortho_picked := AmbienceDirector.pick_water_anchors(
		many, &"orbit", Vector3(0.0, 80.0, 0.0), Vector3.DOWN, 18.0, Vector3.ZERO
	)
	assert_eq(ortho_picked.size(), AmbienceDirector.MAX_WATER_ANCHORS, "ortho axis picks water")
	assert_gt(float(ortho_picked[0]["gain"]), 0.4, "ortho sight-axis water is clearly audible")

	# PerspectiveOrbitView attenuates relative to ground pivot.
	var persp_near := AmbienceDirector.pick_water_anchors(
		many,
		&"perspective_orbit",
		Vector3(0.0, 30.0, 30.0),
		Vector3(0.0, -0.7, -0.7),
		20.0,
		Vector3(0.0, 0.0, 0.0)
	)
	var persp_far := AmbienceDirector.pick_water_anchors(
		many,
		&"perspective_orbit",
		Vector3(120.0, 30.0, 120.0),
		Vector3(0.0, -0.7, -0.7),
		20.0,
		Vector3(120.0, 0.0, 120.0)
	)
	assert_gt(persp_near.size(), 0, "PerspectiveOrbitView hears water near pivot")
	assert_eq(persp_far.size(), 0, "PerspectiveOrbitView drops water far from pivot")

	# Regression #4: elevated waterfall at (0, 22, 0) centered over y=0 pivot stays loud.
	var elevated_only: Array[Dictionary] = [
		{"id": "high_fall", "kind": &"waterfall", "at": Vector3(0.0, 22.0, 0.0), "strength": 0.9}
	]
	var persp_elevated := AmbienceDirector.pick_water_anchors(
		elevated_only,
		&"perspective_orbit",
		Vector3(0.0, 28.0, 24.0),
		Vector3(0.0, -0.7, -0.7),
		18.0,
		Vector3.ZERO
	)
	assert_eq(persp_elevated.size(), 1, "elevated waterfall over y=0 pivot is picked")
	assert_gt(float(persp_elevated[0]["gain"]), 0.75, "XZ pivot distance keeps high fall loud")

	# Regression #3: stepped river drops (WaterFalls.drops) emit waterfall anchors directly.
	var stepped_doc := MapDocument.create_flat(Vector2i(20, 20), "grass_alpine", "1", 99)
	var upper_reach := WaterBody.river(
		1,
		PackedVector2Array([Vector2(-8.0, 0.0), Vector2(0.0, 0.0)]),
		PackedFloat32Array([2.0, 2.0]),
		WaterBody.Depth.WAIST,
		3.0,
		1.0
	)
	var lower_reach := WaterBody.river(
		2,
		PackedVector2Array([Vector2(0.0, 0.0), Vector2(8.0, 0.0)]),
		PackedFloat32Array([2.0, 2.0]),
		WaterBody.Depth.WAIST,
		0.5,
		1.0
	)
	stepped_doc.water_bodies = [upper_reach, lower_reach]
	var stepped_anchors := AmbienceDirector.collect_water_anchors(stepped_doc, null, null)
	var found_stepped_fall := false
	for anchor in stepped_anchors:
		if anchor["kind"] == &"waterfall":
			found_stepped_fall = true
			var at: Vector3 = anchor["at"]
			assert_almost_eq(at.x, 0.0, 0.05, "stepped waterfall sits at lip X")
			assert_almost_eq(at.z, 0.0, 0.05, "stepped waterfall sits at lip Z")
			assert_between(at.y, 0.5, 3.0, "stepped waterfall height lies along drop")
	assert_true(found_stepped_fall, "WaterFalls.drops produces a spatial waterfall anchor")

	# Live AmbienceDirector node creates <= 4 AudioStreamPlayer3D on BUS_SFX and frees all on clear.
	var director := AmbienceDirector.new()
	director.drive_music = false
	add_child(director)
	director.setup(null, null, null, null, doc)
	director.advance(1.5)
	assert_lte(director.water_players().size(), AmbienceDirector.MAX_WATER_ANCHORS)
	assert_gt(director.water_players().size(), 0, "live director instantiates spatial water pool")
	for p in director.water_players():
		assert_eq(p.bus, AudioManager.BUS_SFX, "spatial anchor routes to BUS_SFX")
		assert_eq(p.attenuation_model, AudioStreamPlayer3D.ATTENUATION_DISABLED)
	director.clear()
	assert_eq(director.water_players().size(), 0, "clear() frees all spatial players")
	assert_eq(director.active_bed_count(), 0, "clear() frees all bed players")
	assert_eq(director.get_child_count(), 0, "zero leaked audio player children after clear()")
	director.queue_free()
	await wait_process_frames(2)


# ============================================================================
# 4. AudioManager BUS_MUSIC Crossfade, Volume/Mute & Focus-Loss Handling
# ============================================================================


func test_audio_manager_music_mood_crossfade_bus_routing_mute_and_focus_duck() -> void:
	for player in AudioManager.music_players():
		assert_eq(player.bus, AudioManager.BUS_MUSIC, "music voice routes strictly to BUS_MUSIC")

	assert_true(AudioManager.play_music_mood(&"day", 1.0), "play day music succeeds")
	assert_eq(AudioManager.get_music_mood(), ProceduralSoundBank.MOOD_DAY)
	assert_true(AudioManager.is_music_playing())
	assert_eq(_music_moods[-1], ProceduralSoundBank.MOOD_DAY)

	# Fade in over 1.0 s.
	AudioManager.advance_music(0.5)
	var mid_gains := AudioManager.music_gains()
	assert_gt(maxf(mid_gains[0], mid_gains[1]), 0.4, "music fades in smoothly")
	AudioManager.advance_music(0.6)
	var full_gains := AudioManager.music_gains()
	assert_almost_eq(maxf(full_gains[0], full_gains[1]), 1.0, 0.01, "active music reaches full")

	# Crossfade to Storm mood over 1.0 s: both voices overlap mid-transition, then swap cleanly.
	assert_true(AudioManager.play_music_mood(&"storm", 1.0), "crossfade to storm succeeds")
	assert_eq(AudioManager.get_music_mood(), ProceduralSoundBank.MOOD_STORM)
	AudioManager.advance_music(0.5)
	var xfade_gains := AudioManager.music_gains()
	assert_between(xfade_gains[0], 0.35, 0.65, "voice 0 mid-crossfade")
	assert_between(xfade_gains[1], 0.35, 0.65, "voice 1 mid-crossfade")
	AudioManager.advance_music(0.6)
	var after_gains := AudioManager.music_gains()
	assert_almost_eq(minf(after_gains[0], after_gains[1]), 0.0, 0.01, "outgoing voice fades out")
	assert_almost_eq(maxf(after_gains[0], after_gains[1]), 1.0, 0.01, "incoming voice reaches full")

	# BUS_MUSIC volume 0 and mute work cleanly without mutating playback mood.
	AudioManager.set_bus_volume(AudioManager.BUS_MUSIC, 0.0)
	assert_almost_eq(AudioManager.get_bus_volume(AudioManager.BUS_MUSIC), 0.0, 0.001)
	AudioManager.set_bus_mute(AudioManager.BUS_MUSIC, true)
	assert_true(AudioManager.is_bus_muted(AudioManager.BUS_MUSIC))
	AudioManager.set_bus_mute(AudioManager.BUS_MUSIC, false)
	AudioManager.set_bus_volume(AudioManager.BUS_MUSIC, 0.8)

	# Focus-loss smoothly ducks focus_gain without altering user bus mute state.
	AudioManager.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	assert_false(AudioManager.is_app_focused())
	AudioManager.advance_music(0.5)
	assert_almost_eq(AudioManager.focus_gain(), 0.0, 0.01, "focus loss ducks gain to silence")
	assert_false(AudioManager.is_bus_muted(AudioManager.BUS_MUSIC), "does not mutate user mute")
	AudioManager.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	AudioManager.advance_music(0.5)
	assert_almost_eq(AudioManager.focus_gain(), 1.0, 0.01, "focus return restores gain")

	# Regression #2: rapid switch day (0s) -> storm (2s) -> advance(0.2) -> night (0s) must leave
	# the active BUS_MUSIC voice playing night (not silent from stale _music_started).
	assert_true(AudioManager.play_music_mood(&"day", 0.0), "instant day")
	assert_true(AudioManager.play_music_mood(&"storm", 2.0), "crossfade to storm")
	AudioManager.advance_music(0.2)
	assert_true(AudioManager.play_music_mood(&"night", 0.0), "instant cut to night mid-fade")
	assert_eq(AudioManager.get_music_mood(), ProceduralSoundBank.MOOD_NIGHT)
	var night_stream := ProceduralSoundBank.get_stream(ProceduralSoundBank.MUSIC_NIGHT)
	var playing_night := false
	for p in AudioManager.music_players():
		if p.stream == night_stream and p.playing:
			playing_night = true
	assert_true(playing_night, "active BUS_MUSIC player is playing night after rapid 0s cut")

	# stop_music fades to zero cleanly.
	AudioManager.stop_music(0.5)
	assert_eq(AudioManager.get_music_mood(), &"")
	AudioManager.advance_music(0.6)
	assert_false(AudioManager.is_music_playing(), "music stopped after fade-out")

	# Unknown mood warns once and returns false.
	assert_false(AudioManager.play_music_mood(&"_unknown_v3_mood"))
	assert_engine_error(1, "unknown music mood warns")


# ============================================================================
# 5. EyeView Surface-Aware Footsteps & Token Combat / Emote SFX
# ============================================================================


func test_eye_view_surface_aware_footsteps_and_token_combat_sfx_routing() -> void:
	var doc := MapDocument.create_flat(Vector2i(10, 10), "grass_alpine", "1", 7)
	# Paint a stone surface patch at (4.0, 0.0) and place a plank bridge + stone arch + pond.
	var stone_slot := doc.ensure_surface("cobblestone_worn")
	var sample_pt := doc.world_to_sample(Vector2(4.0, 0.0)).round()
	doc.set_surface_weight(doc.sample_index(int(sample_pt.x), int(sample_pt.y)), stone_slot, 255)
	doc.crossings = [
		Crossing.make(
			1, Crossing.Kind.PLANK, Vector2(-4.0, 2.0), Vector2(-4.0, -2.0), Vector3.ZERO, 2.0
		),
		Crossing.make(
			2, Crossing.Kind.ARCH, Vector2(0.0, 5.0), Vector2(4.0, 5.0), Vector3.ZERO, 2.0
		),
	]
	doc.pond_mask.resize(doc.sample_count())
	doc.pond_mask.fill(0)
	var pond_sample := doc.world_to_sample(Vector2(-2.0, -4.0)).round()
	doc.pond_mask[doc.sample_index(int(pond_sample.x), int(pond_sample.y))] = 1

	assert_eq(
		AmbienceDirector.sample_footstep_surface(Vector2(0.0, 0.0), 0.0, doc),
		ProceduralSoundBank.FOOTSTEP_GRASS,
		"grass meadow -> footstep_grass"
	)
	assert_eq(
		AmbienceDirector.sample_footstep_surface(Vector2(4.0, 0.0), 0.0, doc),
		ProceduralSoundBank.FOOTSTEP_STONE,
		"painted cobblestone -> footstep_stone"
	)
	assert_eq(
		AmbienceDirector.sample_footstep_surface(Vector2(-4.0, 0.0), 0.0, doc),
		ProceduralSoundBank.FOOTSTEP_WOOD,
		"plank bridge -> footstep_wood"
	)
	assert_eq(
		AmbienceDirector.sample_footstep_surface(Vector2(2.0, 5.0), 0.0, doc),
		ProceduralSoundBank.FOOTSTEP_STONE,
		"stone arch -> footstep_stone"
	)
	assert_eq(
		AmbienceDirector.sample_footstep_surface(Vector2(-2.0, -4.0), 0.0, doc),
		ProceduralSoundBank.FOOTSTEP_WATER,
		"pond wading -> footstep_water"
	)

	# Stride cadence fires footstep after WALK_STRIDE_M and ignores teleport jumps.
	var director := AmbienceDirector.new()
	director.drive_music = false
	add_child_autofree(director)
	director.setup(null, null, null, null, doc)
	_procedural_played.clear()
	assert_eq(director.step_footsteps(Vector2(0.0, 0.0), 0.0), &"", "first sample primes foot")
	assert_eq(director.step_footsteps(Vector2(0.8, 0.0), 0.0), &"", "below stride stays silent")
	assert_eq(
		director.step_footsteps(Vector2(1.6, 0.0), 0.0),
		ProceduralSoundBank.FOOTSTEP_GRASS,
		"crossing stride triggers footstep_grass"
	)
	assert_has(_procedural_played, ProceduralSoundBank.FOOTSTEP_GRASS)
	assert_eq(director.step_footsteps(Vector2(10.0, 0.0), 0.0), &"", "teleport jump does not fire")

	# Token combat & emote animation states route cleanly to procedural SFX.
	assert_eq(AmbienceDirector.sfx_for_token_state(&"damage01"), ProceduralSoundBank.TOKEN_DAMAGE)
	assert_eq(AmbienceDirector.sfx_for_token_state(&"down01"), ProceduralSoundBank.TOKEN_DOWN)
	assert_eq(AmbienceDirector.sfx_for_token_state(&"emote01"), ProceduralSoundBank.TOKEN_EMOTE)
	assert_eq(AmbienceDirector.sfx_for_token_state(&"battlewait01"), &"")

	_procedural_played.clear()
	assert_eq(director.on_token_state_requested(&"damage01"), ProceduralSoundBank.TOKEN_DAMAGE)
	assert_eq(director.on_token_state_requested(&"down01"), ProceduralSoundBank.TOKEN_DOWN)
	assert_eq(director.on_token_state_requested(&"emote01"), ProceduralSoundBank.TOKEN_EMOTE)
	assert_eq(director.on_token_state_requested(&"battlewait01"), &"")
	assert_eq(
		_procedural_played,
		[
			ProceduralSoundBank.TOKEN_DAMAGE,
			ProceduralSoundBank.TOKEN_DOWN,
			ProceduralSoundBank.TOKEN_EMOTE,
		]
	)
	director.clear()


# ============================================================================
# 6. Live GameMap Integration & Zero-Leak Teardown
# ============================================================================


func test_game_map_setup_ambience_lives_in_world_viewport_and_cleans_up() -> void:
	var env_mgr := LevelEnvironmentManager.new()
	env_mgr.setup(_game_map)
	var level := LevelData.new()
	level.environment_preset = "outdoor_day"
	level.look = {"sheet": "", "mood": "summer"}
	level.weather = WeatherSettings.default()
	level.weather.rain_intensity = 0.85
	level.weather.wind_intensity = 0.85

	var director := AmbienceDirector.attach(
		_game_map, env_mgr, _game_map.map_container, level, null
	)
	assert_not_null(director)
	assert_eq(
		director.get_parent(),
		_game_map.world_viewport,
		"AmbienceDirector lives under world_viewport so 3D anchors share its 3D audio listener"
	)
	_game_map.apply_weather_overrides(level.weather.to_dict(), level.look)
	director.advance(1.2)
	assert_eq(
		AudioManager.get_music_mood(),
		ProceduralSoundBank.MOOD_STORM,
		"live stormy weather drives BUS_MUSIC to Storm mood"
	)
	assert_gt(director.active_bed_count(), 0, "global beds active during storm")

	# Dynamically added BoardTokenAnimationTree under drag_and_drop_node routes SFX cleanly.
	var model := Node3D.new()
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.mesh = BoxMesh.new()
	model.add_child(mesh_inst)
	var anim_player := AnimationPlayer.new()
	model.add_child(anim_player)
	var token := BoardTokenFactory.create_from_scene(model)
	_game_map.drag_and_drop_node.add_child(token)
	await wait_process_frames(1)
	var trees: Array[Node] = []
	AmbienceMix.collect_nodes_of_class(token, BoardTokenAnimationTree, trees)
	assert_gt(trees.size(), 0, "factory-created animated token has BoardTokenAnimationTree")
	var anim_tree := trees[0] as BoardTokenAnimationTree
	_procedural_played.clear()
	anim_tree.state_requested.emit(&"damage01")
	assert_has(_procedural_played, ProceduralSoundBank.TOKEN_DAMAGE)

	AmbienceDirector.detach(_game_map)
	await wait_process_frames(2)
	assert_null(AmbienceDirector.of(_game_map), "detach clears director from GameMap")
	assert_null(
		_game_map.world_viewport.get_node_or_null(NodePath(AmbienceDirector.NODE_NAME)),
		"AmbienceDirector removed from world_viewport with zero leaks"
	)
	assert_eq(AudioManager.get_music_mood(), &"", "tearing down map stops owned Play music")
	# After detach, signals on the token animation tree are disconnected cleanly.
	_procedural_played.clear()
	anim_tree.state_requested.emit(&"emote01")
	assert_eq(_procedural_played.size(), 0, "detached director no longer receives token events")
	token.queue_free()
	await wait_process_frames(1)


# ============================================================================
# 7. Live Preset Transitions, EyeView Glide Suppression & Organic Accents
# ============================================================================


func test_live_preset_transitions_update_beds_and_music_immediately() -> void:
	var env_mgr := LevelEnvironmentManager.new()
	env_mgr.setup(_game_map)
	var level := LevelData.new()
	level.environment_preset = "cave"
	level.look = {}
	level.weather = WeatherSettings.default()
	env_mgr.apply_level_environment(level, _game_map.world_viewport)

	# Pass level_data = null to confirm AmbienceDirector stays synced through LevelEnvironmentManager
	# alone as well as when LevelData is present.
	var director := AmbienceDirector.attach(_game_map, env_mgr, _game_map.map_container, null, null)
	director.advance(2.0)
	assert_gt(
		float(director.bed_targets()[ProceduralSoundBank.ENV_CAVE]), 0.3, "starts in cave bed"
	)
	assert_eq(AudioManager.get_music_mood(), ProceduralSoundBank.MOOD_NIGHT, "cave -> Night music")

	# cave -> outdoor_day
	env_mgr.apply_environment_settings("outdoor_day", {})
	director.advance(0.1)
	assert_eq(float(director.bed_targets()[ProceduralSoundBank.ENV_CAVE]), 0.0, "cave silenced")
	assert_gt(
		float(director.bed_targets()[ProceduralSoundBank.ENV_FOREST_DAY]),
		0.3,
		"outdoor_day enables forest bed"
	)
	assert_eq(AudioManager.get_music_mood(), ProceduralSoundBank.MOOD_DAY, "outdoor_day -> Day")

	# outdoor_day -> tavern
	env_mgr.apply_environment_settings("tavern", {})
	director.advance(0.1)
	assert_gt(
		float(director.bed_targets()[ProceduralSoundBank.ENV_HEARTH]),
		0.3,
		"tavern enables hearth bed"
	)
	assert_eq(AudioManager.get_music_mood(), ProceduralSoundBank.MOOD_DUSK, "tavern -> Dusk")

	# tavern -> outdoor_night (note: outdoor_day and outdoor_night share mood "summer")
	env_mgr.apply_environment_settings("outdoor_day", {})
	director.advance(0.1)
	assert_eq(AudioManager.get_music_mood(), ProceduralSoundBank.MOOD_DAY)
	env_mgr.apply_environment_settings("outdoor_night", {})
	director.advance(0.1)
	assert_gt(
		float(director.bed_targets()[ProceduralSoundBank.ENV_NIGHT]),
		0.3,
		"outdoor_night enables night crickets bed"
	)
	assert_eq(
		float(director.bed_targets()[ProceduralSoundBank.ENV_FOREST_DAY]),
		0.0,
		"outdoor_night silences daytime forest bed"
	)
	assert_eq(
		AudioManager.get_music_mood(), ProceduralSoundBank.MOOD_NIGHT, "outdoor_night -> Night"
	)

	# Verify organic cave drip / forest bird accents trigger when their beds are audible.
	env_mgr.apply_environment_settings("outdoor_day", {})
	_procedural_played.clear()
	for _i in 24:
		director.advance(0.6)
	assert_has(_procedural_played, ProceduralSoundBank.SFX_BIRD_CHIRP, "organic forest bird accent")

	env_mgr.apply_environment_settings("cave", {})
	_procedural_played.clear()
	for _i in 24:
		director.advance(0.6)
	assert_has(_procedural_played, ProceduralSoundBank.SFX_CAVE_DRIP, "organic cave drip accent")

	AmbienceDirector.detach(_game_map)
	env_mgr.clear()
	await wait_process_frames(2)


func test_eye_view_glide_to_emits_zero_footsteps_while_walking_emits_footsteps() -> void:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass_alpine", "1", 11)
	var cam_ctrl := _game_map.get_camera_controller()
	cam_ctrl.set_view_mode(cam_ctrl.eye)
	var eye := cam_ctrl.eye
	eye.frame_ground(Vector2.ZERO, 0.0)

	var director := AmbienceDirector.attach(_game_map, null, _game_map.map_container, null, doc)
	director.drive_music = false
	_procedural_played.clear()

	# Double-click glide_to moves EyeView.foot() across > 4 m and must emit 0 footsteps.
	eye.glide_to(Vector2(6.0, 0.0))
	for _i in 25:
		eye.process(0.05)
		director.advance(0.05)
	assert_gt(eye.foot().x, 2.0, "EyeView glide_to actually moved the foot")
	var glide_steps := _procedural_played.filter(
		func(s: StringName) -> bool: return String(s).begins_with("footstep_")
	)
	assert_eq(glide_steps.size(), 0, "EyeView glide_to emits 0 footsteps")

	# Normal WASD walking after stopping glide emits surface-aware footsteps.
	eye.cancel_glide()
	_procedural_played.clear()
	eye.set_walk(Vector2(0.0, 1.0), false)
	for _i in 30:
		eye.process(0.05)
		director.advance(0.05)
	eye.set_walk(Vector2.ZERO, false)
	var walk_steps := _procedural_played.filter(
		func(s: StringName) -> bool: return String(s).begins_with("footstep_")
	)
	assert_gt(walk_steps.size(), 0, "WASD walking in EyeView emits footsteps")

	cam_ctrl.set_view_mode(cam_ctrl.orbit_view())
	AmbienceDirector.detach(_game_map)
	UIManager.set_street_hints(false)
	UIManager.clear_hints()
	CanopyFade.reset_windows()
	FoliageLight.last_sun = PainterStateReset.LAST_SUN_FRESH
	await wait_process_frames(2)


func test_authoring_controller_sync_ambience_water_field_runs_cleanly_and_throttles() -> void:
	var doc := MapDocument.create_flat(Vector2i(10, 10), "grass_alpine", "1", 5)
	var map_root := Node3D.new()
	_game_map.map_container.add_child(map_root)
	var history := AuthoringHistory.new()
	var authoring := AuthoringController.new()
	authoring._game_map = _game_map
	authoring.editor = AuthoringEditor.create(doc, map_root, history, "", false)

	var was_authoring := _game_map.authoring_mode
	_game_map.authoring_mode = true
	var director := AmbienceDirector.attach(_game_map, null, map_root, null, doc)
	assert_not_null(director)

	# Must resolve through editor.terra.session().bridge.water_view() with 0 script errors.
	authoring._sync_ambience_water_field()
	assert_true(director._water_dirty, "marks water dirty for 1 Hz authoring refresh")

	# Re-passing the same WaterField keeps the throttled dirty flag instead of rescanning.
	var wf := WaterField.new()
	wf.size = Vector2i(4, 4)
	wf.step = Vector2(1.0, 1.0)
	wf.origin = Vector2(-2.0, -2.0)
	wf.depth.resize(16)
	wf.w.resize(16)
	wf.steep.resize(16)
	wf.energy.resize(16)
	wf.flow_u.resize(16)
	wf.flow_u.fill(WaterField.NO_FLOW_U)
	director.set_water_field(wf)
	assert_same(director.get_water_field(), wf, "first bind attaches live WaterField")
	assert_false(director._water_dirty, "first bind refreshes anchors immediately")
	director.set_water_field(wf)
	assert_true(director._water_dirty, "repeat bind defers to 1 Hz throttle")

	authoring.editor.terra.release_water()
	authoring.editor.rock_keeper.release()
	authoring.free()
	AmbienceDirector.detach(_game_map)
	_game_map.authoring_mode = was_authoring
	map_root.queue_free()
	await wait_process_frames(2)
