extends GutTest

## Unit & live Godot 4.7.2 integration tests for Ticket 27's five real-time weight,
## grounding, tabletop inertia, living motion, and 7-slider mass-profile systems:
## 1. MotionProfile deterministic mass/spring/cadence ordering across all 6 archetypes.
## 2. ProportionPelvisGroundModifier sole grounding within +/-0.8 cm across all 6 archetypes
##    and grounded stances (idle, combat_idle, walk, attack_melee, pose_heroic).
## 3. LivingMotionModifier real >= 1.2 deg biological chest breathing arc on playing clips
##    (solving LivingIdleController's self-cancelling 0.056 deg bug) + deterministic off mode.
## 4. BoardTokenAnimationTree smooth xfade transitions (damage01, down01_start -> down01,
##    revive down01 -> battlewait01), one-shot emote handling, hitstop, and pack compatibility.
## 5. TabletopInertiaModifier drag lean, organic release (<= 0.08 rad plinth tilt), 45 deg
##    yaw snap follow-through, and token_landed(0.5) knee-bend squash (Dwarf > Archmage).

const MOTION_PROFILE_PATH := "res://utils/mpfb2/motion_profile.gd"
const MPFB2_VIEW_PATH := "res://scenes/board_token/mpfb2_token_view.gd"
const ARCHETYPES: Array[String] = [
	"paladin",
	"archmage",
	"stout_dwarf",
	"tavern_bard",
	"woodland_ranger",
	"scifi_scout",
]
const GROUNDED_STANCES: Array[String] = [
	"idle",
	"combat_idle",
	"walk",
	"walk_proud",
	"walk_heavy",
	"attack_melee",
	"pose_heroic",
]
const PLINTH_STANCES: Array[String] = [
	"idle",
	"battlewait01",
	"combat_idle",
	"attack_melee",
	"cast_spell",
	"pose_heroic",
	"pose_relaxed",
	"idle_proud",
]
const PLINTH_TOP_RIM_M := 0.470

var _old_scene: Node = null
var _scene: Node3D = null


func before_each() -> void:
	_old_scene = get_tree().current_scene
	_scene = Node3D.new()
	_scene.name = "Mpfb2WeightedMotionTestScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene


func after_each() -> void:
	get_tree().current_scene = _old_scene
	_scene.free()


func _make_standalone_view(arch_id: String, living: bool) -> Node3D:
	var view_script: Variant = load(MPFB2_VIEW_PATH)
	var view: Node3D = view_script.new()
	view.set_living_idle_enabled(living)
	_scene.add_child(view)
	var recipe := CharacterCreatorRecipe.from_archetype(arch_id)
	assert_true(view.apply_recipe(recipe), "apply_recipe succeeded for %s" % arch_id)
	return view


func _step_frames(count: int) -> void:
	for _i in count:
		await get_tree().process_frame


# --- 1. MotionProfile -------------------------------------------------------------------------


func test_motion_profile_orders_mass_spring_and_cadence_across_all_six_archetypes() -> void:
	var profile_cls: Variant = load(MOTION_PROFILE_PATH)
	assert_not_null(profile_cls, "motion_profile.gd loads by path")

	var profiles := {}
	for arch_id in ARCHETYPES:
		var recipe := CharacterCreatorRecipe.from_archetype(arch_id)
		var p: Dictionary = profile_cls.from_recipe(recipe)
		profiles[arch_id] = p
		assert_between(float(p.mass_index), 0.55, 1.85, "%s mass_index range" % arch_id)
		assert_between(float(p.agility), 0.72, 1.25, "%s agility range" % arch_id)
		assert_between(float(p.spring_hz), 2.4, 4.4, "%s spring_hz range" % arch_id)
		assert_between(float(p.damping_zeta), 0.58, 0.80, "%s damping_zeta range" % arch_id)
		assert_between(float(p.landing_drop_m), 0.025, 0.085, "%s landing_drop_m range" % arch_id)
		assert_between(float(p.breath_hz), 0.18, 0.27, "%s breath_hz range" % arch_id)
		assert_between(float(p.cadence_scale), 0.80, 1.18, "%s cadence_scale range" % arch_id)
		(
			gut
			. p(
				(
					(
						"MotionProfile %-16s mass=%.2f spring=%.2fHz zeta=%.2f drop=%.1fcm breath=%.2fHz"
						+ " cadence=%.2fx"
					)
					% [
						arch_id,
						float(p.mass_index),
						float(p.spring_hz),
						float(p.damping_zeta),
						float(p.landing_drop_m) * 100.0,
						float(p.breath_hz),
						float(p.cadence_scale),
					]
				)
			)
		)

	var dwarf: Dictionary = profiles["stout_dwarf"]
	var paladin: Dictionary = profiles["paladin"]
	var archmage: Dictionary = profiles["archmage"]
	assert_gt(float(dwarf.mass_index), float(paladin.mass_index), "Dwarf heavier than Paladin")
	assert_gt(
		float(paladin.mass_index), float(archmage.mass_index), "Paladin heavier than Archmage"
	)
	for arch_id in ARCHETYPES:
		if arch_id != "stout_dwarf":
			assert_gt(
				float(dwarf.mass_index),
				float(profiles[arch_id].mass_index),
				"Stout Dwarf is heaviest vs %s" % arch_id
			)
		if arch_id != "archmage":
			assert_lt(
				float(archmage.mass_index),
				float(profiles[arch_id].mass_index),
				"Elven Archmage is lightest vs %s" % arch_id
			)

	assert_lt(float(dwarf.spring_hz), float(archmage.spring_hz), "Dwarf has slower resonant spring")
	assert_gt(
		float(dwarf.landing_drop_m), float(archmage.landing_drop_m), "Dwarf compresses deeper"
	)
	assert_lt(float(dwarf.breath_hz), float(archmage.breath_hz), "Dwarf breathes slower")
	assert_lt(float(dwarf.cadence_scale), float(archmage.cadence_scale), "Dwarf moves slower")

	# Verify idle_proud is exposed cleanly without removing any prior STANCE_DEFS IDs.
	assert_true(CharacterCreatorRecipe.is_valid_stance("idle_proud"), "idle_proud valid stance")
	for legacy_id in [
		"battlewait01",
		"idle",
		"combat_idle",
		"pose_heroic",
		"pose_relaxed",
		"cast_spell",
		"wave",
		"victory",
	]:
		assert_true(
			CharacterCreatorRecipe.is_valid_stance(legacy_id),
			"legacy stance %s remains valid" % legacy_id
		)


# --- 2. Sole Grounding Across All 6 Archetypes ------------------------------------------------


func test_sole_grounding_within_8mm_across_all_six_archetypes_and_grounded_stances() -> void:
	var view := _make_standalone_view("paladin", false)
	var worst_overall_m := 0.0

	for arch_id in ARCHETYPES:
		var recipe := CharacterCreatorRecipe.from_archetype(arch_id)
		assert_true(view.apply_recipe(recipe), "apply %s" % arch_id)
		var skel: Skeleton3D = view.assembler.skeleton
		var ap: AnimationPlayer = view.assembler.animation_player
		var gmod: SkeletonModifier3D = view.ground_modifier
		assert_not_null(gmod, "ProportionPelvisGroundModifier attached")

		var last_sole := [999.0]
		var last_body := [999.0]
		var on_updated := func() -> void:
			last_sole[0] = float(gmod.call("measure_lowest_sole_y", skel))
			last_body[0] = float(gmod.call("measure_lowest_body_or_sole_y", skel))
		skel.skeleton_updated.connect(on_updated)

		var arch_worst_m := 0.0
		for stance in GROUNDED_STANCES:
			assert_true(ap.has_animation(stance), "%s has clip %s" % [arch_id, stance])
			gmod.set("current_clip_id", stance)
			gmod.call("request_snap")
			var clip := ap.get_animation(stance)
			var sample_times: Array[float] = [0.0, clip.length * 0.33, clip.length * 0.67]
			for t in sample_times:
				ap.play(stance, 0.0)
				ap.seek(t, true)
				ap.pause()
				gmod.call("request_snap")
				await get_tree().process_frame
				var err_m := absf(float(last_sole[0]))
				arch_worst_m = maxf(arch_worst_m, err_m)
				worst_overall_m = maxf(worst_overall_m, err_m)
				assert_lte(
					err_m,
					0.008,
					"%s %s @%.2fs sole Y=%.4fm within +/-8mm" % [arch_id, stance, t, last_sole[0]]
				)

		# Verify collapsed down01 applies one-sided non-penetration lift (>= 0) so
		# collapsed miniatures rest cleanly ON TOP of y = 0 across all body proportions.
		gmod.set("current_clip_id", "down01")
		gmod.call("request_snap")
		ap.play("down01", 0.0)
		ap.seek(0.2, true)
		ap.pause()
		await get_tree().process_frame
		assert_gte(
			float(gmod.get("last_pelvis_y_offset")),
			-0.001,
			"%s down01 non-penetration lift is one-sided (>= 0)" % arch_id
		)
		assert_gte(
			float(last_body[0]),
			-0.008,
			"%s down01 lowest body/sole rests on top of y = 0" % arch_id
		)

		skel.skeleton_updated.disconnect(on_updated)
		gut.p("Grounding %-16s max abs sole error = %.2f mm" % [arch_id, arch_worst_m * 1000.0])

	gut.p("Overall max abs sole error across 6x5 matrix = %.2f mm" % (worst_overall_m * 1000.0))
	assert_lte(worst_overall_m, 0.008, "all 6 archetypes grounded within +/-0.8 cm")

	# Also verify smoothed live playback (instant_snap = false) stays within +/-8 mm on
	# Stout Dwarf walking (historically -4.2 to -6.5 cm underground boot clipping!).
	var dwarf_live := _make_standalone_view("stout_dwarf", true)
	var d_skel: Skeleton3D = dwarf_live.assembler.skeleton
	var d_gmod: SkeletonModifier3D = dwarf_live.ground_modifier
	var d_sole := [999.0]
	d_skel.skeleton_updated.connect(
		func() -> void: d_sole[0] = float(d_gmod.call("measure_lowest_sole_y", d_skel))
	)
	dwarf_live.assembler.play_animation("walk", 0.85, 0.0)
	var max_live_err := 0.0
	for _f in 24:
		dwarf_live.assembler.animation_player.advance(0.033)
		await get_tree().process_frame
		max_live_err = maxf(max_live_err, absf(float(d_sole[0])))
	gut.p("Stout Dwarf smoothed live walk max abs sole error = %.2f mm" % (max_live_err * 1000.0))
	assert_lte(max_live_err, 0.008, "smoothed live walk stays grounded within +/-8 mm")


# --- 3. LivingMotionModifier Biological Breathing & Deterministic Off Mode --------------------


func test_living_motion_modifier_produces_readable_breathing_arc_on_playing_clip() -> void:
	var view_live := _make_standalone_view("paladin", true)
	var view_ref := _make_standalone_view("paladin", false)
	var skel_live: Skeleton3D = view_live.assembler.skeleton
	var skel_ref: Skeleton3D = view_ref.assembler.skeleton
	var lmod: SkeletonModifier3D = view_live.living_modifier
	assert_not_null(lmod, "LivingMotionModifier attached")

	# Verify asymmetric biological breath curve properties (35% inhale, 10% crest, 55% exhale).
	var lmod_script: Variant = lmod.get_script()
	assert_almost_eq(float(lmod_script.breath_curve(0.0)), 0.0, 0.001, "start of inhale = 0")
	assert_almost_eq(float(lmod_script.breath_curve(0.40)), 1.0, 0.001, "crest plateau = 1")
	assert_lt(
		float(lmod_script.breath_curve(0.75)),
		float(lmod_script.breath_curve(0.40)),
		"exhale relaxes smoothly"
	)

	# Measure real post-modifier spine_03 forward-vector pitch delta on playing `idle` clip
	# at exhale trough (phase 0.0) vs inhale crest (phase 0.40) against identical clip frame!
	var spine_idx := skel_live.find_bone("spine_03")
	var live_pitch := [0.0]
	var ref_pitch := [0.0]
	skel_live.skeleton_updated.connect(
		func() -> void:
			var up_v := skel_live.get_bone_global_pose(spine_idx).basis.y
			live_pitch[0] = rad_to_deg(atan2(up_v.z, up_v.y))
	)
	skel_ref.skeleton_updated.connect(
		func() -> void:
			var up_v := skel_ref.get_bone_global_pose(spine_idx).basis.y
			ref_pitch[0] = rad_to_deg(atan2(up_v.z, up_v.y))
	)

	view_live.assembler.play_animation("idle", 1.0, 0.0)
	view_ref.assembler.play_animation("idle", 1.0, 0.0)
	lmod.set("breath_hz", 0.22)
	lmod.set("_breath_phase", 0.995)
	view_live.assembler.animation_player.seek(0.5, true)
	view_ref.assembler.animation_player.seek(0.5, true)
	await get_tree().process_frame
	var delta_trough_deg: float = float(live_pitch[0]) - float(ref_pitch[0])
	var reported_trough := float(lmod.get("last_chest_pitch_deg"))

	lmod.set("_breath_phase", 0.395)
	view_live.assembler.animation_player.seek(0.5, true)
	view_ref.assembler.animation_player.seek(0.5, true)
	await get_tree().process_frame
	var delta_crest_deg: float = float(live_pitch[0]) - float(ref_pitch[0])
	var reported_crest := float(lmod.get("last_chest_pitch_deg"))

	var measured_arc_deg := absf(delta_crest_deg - delta_trough_deg)
	var reported_arc_deg := absf(reported_crest - reported_trough)
	gut.p(
		(
			"LivingMotionModifier breathing arc: measured=%.2f deg (reported=%.2f deg)"
			% [measured_arc_deg, reported_arc_deg]
		)
	)
	assert_gte(measured_arc_deg, 1.2, "post-modifier breathing arc >= 1.2 deg on playing clip")
	assert_lte(measured_arc_deg, 2.8, "breathing stays natural and subtle")

	# Turning living_idle_enabled off deterministically freezes breathing, sway, and look-at.
	view_live.set_living_idle_enabled(false)
	await get_tree().process_frame
	assert_almost_eq(float(lmod.get("last_chest_pitch_deg")), 0.0, 0.0001, "breathing zeroed")
	assert_almost_eq(float(lmod.get("last_sway_x_m")), 0.0, 0.0001, "sway zeroed")
	assert_false((lmod.get("head_look_at") as LookAtModifier3D).active, "HeadLookAt disabled")
	assert_false((lmod.get("neck_look_at") as LookAtModifier3D).active, "NeckLookAt disabled")
	assert_null(
		view_live.assembler.living_idle, "retired LivingIdleController skipped on 2D face atlas"
	)
	assert_false(
		bool(view_live.expression_controller.get("living_enabled")),
		"2D expression living mode disabled"
	)


# --- 4. BoardTokenAnimationTree Transitions, One-Shot Emotes & Hitstop ------------------------


func test_animation_tree_transitions_damage_death_revive_and_one_shot_emotes() -> void:
	# Archmage defaults to one-shot `cast_spell`.
	var archmage := CharacterCreatorRecipe.from_archetype("archmage")
	var token := AvatarTokenFactory.create(archmage, "Lyra")
	_scene.add_child(token)
	var view := AvatarTokenFactory.mpfb2_view_of(token)
	assert_not_null(view)
	var anim_tree := (
		token.rigid_body.find_child("BoardTokenAnimationTree", true, false)
		as BoardTokenAnimationTree
	)
	assert_not_null(anim_tree, "BoardTokenAnimationTree attached to MPFB2 token")

	await _step_frames(3)

	# Verify non-zero xfade_time on state-machine transitions & down01 -> battlewait01 revive edge.
	var blend_root := anim_tree.tree.tree_root as AnimationNodeBlendTree
	assert_not_null(blend_root, "tree_root uses AnimationNodeBlendTree with TimeScale")
	var sm_node := blend_root.get_node(&"StateMachine") as AnimationNodeStateMachine
	assert_not_null(sm_node, "StateMachine present inside BlendTree")

	var expected_xfades := {
		"battlewait01->damage01": 0.08,
		"damage01->battlewait01": 0.25,
		"battlewait01->down01_start": 0.12,
		"down01->battlewait01": 0.35,
	}
	var found_xfades := {}
	for i in sm_node.get_transition_count():
		var key := (
			"%s->%s"
			% [String(sm_node.get_transition_from(i)), String(sm_node.get_transition_to(i))]
		)
		found_xfades[key] = sm_node.get_transition(i).xfade_time
	for key in expected_xfades.keys():
		assert_true(found_xfades.has(key), "transition %s exists" % key)
		assert_almost_eq(
			float(found_xfades.get(key, 0.0)),
			float(expected_xfades[key]),
			0.001,
			"transition %s xfade_time" % key
		)

	# One-shot `cast_spell` must NOT force LOOP_LINEAR on emote01, while battlewait01 loops idle.
	var ap: AnimationPlayer = view.animation_player()
	assert_true(ap.has_animation(&"emote01"), "one-shot stance aliased to emote01")
	assert_eq(
		ap.get_animation(&"emote01").loop_mode,
		Animation.LOOP_NONE,
		"one-shot emote01 stays LOOP_NONE"
	)
	assert_eq(
		ap.get_animation(&"battlewait01").loop_mode,
		Animation.LOOP_LINEAR,
		"grounded idle battlewait01 stays LOOP_LINEAR"
	)

	# Freshly spawned tabletop token with a one-shot stance (Archmage -> cast_spell) must
	# start its periodic ambient emote timer immediately on bind_animation_tree().
	assert_gt(
		float(view.get("_emote_timer_s")),
		0.0,
		"fresh Archmage spawn starts periodic ambient emote timer (> 0)"
	)

	# Verify manifest-driven Mixamo hitstop_norm_t per clip and BoardTokenAnimationTree delay.
	var cat: AnimationCatalog = view.assembler.animation_catalog
	assert_almost_eq(cat.get_hitstop_norm_t("attack_melee"), 0.500, 0.001, "attack_melee norm_t")
	assert_almost_eq(cat.get_hitstop_norm_t("cast_spell"), 0.420, 0.001, "cast_spell norm_t")
	assert_almost_eq(cat.get_hitstop_norm_t("damage01"), 0.306, 0.001, "damage01 norm_t")
	assert_almost_eq(cat.get_hitstop_norm_t("idle"), 0.0, 0.001, "idle has no hitstop")

	assert_true(anim_tree.play_emote(2, 0.420), "play_emote accepts manifest hitstop_norm_t")
	var emote_clip := ap.get_animation(&"emote01")
	var expected_delay := (emote_clip.length * 0.420) / maxf(anim_tree.get_cadence_scale(), 0.55)
	assert_almost_eq(
		float(anim_tree.get("_pending_hitstop_delay_s")),
		expected_delay,
		0.02,
		"BoardTokenAnimationTree schedules hitstop at manifest hitstop_norm_t"
	)

	# Cadence scale driven from Archmage's MotionProfile (> 1.0x).
	assert_gt(anim_tree.get_cadence_scale(), 1.0, "Archmage cadence_scale > 1.0")

	# Exercise hitstop briefly: TimeScale drops near 0.05 then restores cadence_scale.
	var orig_cadence := anim_tree.get_cadence_scale()
	anim_tree.trigger_hitstop(0.033)
	assert_lt(
		float(anim_tree.tree.get(BoardTokenAnimationTree.TIME_SCALE_PARAM)),
		orig_cadence * 0.2,
		"hitstop gates TimeScale near zero"
	)
	anim_tree._process(0.05)
	assert_almost_eq(
		float(anim_tree.tree.get(BoardTokenAnimationTree.TIME_SCALE_PARAM)),
		orig_cadence,
		0.001,
		"hitstop restores cadence_scale cleanly"
	)

	# Exercise full combat reaction cycle: take_damage -> damage01 -> battlewait01 ->
	# lethal damage -> down01_start -> down01 -> revive() -> battlewait01.
	var tree_node := anim_tree.tree
	token.take_damage(-20)
	tree_node.advance(0.05)
	assert_eq(anim_tree.get_current_state(), &"damage01", "take_damage travels to damage01")
	for _s in 24:
		tree_node.advance(0.06)
	assert_eq(
		anim_tree.get_current_state(), &"battlewait01", "damage01 auto-returns to battlewait01"
	)

	token.take_damage(-200)
	tree_node.advance(0.08)
	tree_node.advance(0.08)
	var after_ko := anim_tree.get_current_state()
	assert_true(
		after_ko == &"down01_start" or after_ko == &"down01",
		"lethal hit travels into down01_start -> down01 (got %s)" % String(after_ko)
	)
	for _s in 60:
		tree_node.advance(0.06)
	assert_eq(anim_tree.get_current_state(), &"down01", "down01_start transitions into down01 hold")

	token.revive()
	tree_node.advance(0.15)
	tree_node.advance(0.25)
	assert_eq(
		anim_tree.get_current_state(), &"battlewait01", "revive travels smoothly to battlewait01"
	)

	# Verify builtin_packs models (including pig without a death clip) stay 100% compatible.
	for pack_id in ["cow", "pig"]:
		var bytes := FileAccess.get_file_as_bytes(
			"res://builtin_packs/beasts/models/%s.glb" % pack_id
		)
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		assert_eq(doc.append_from_buffer(bytes, "", state), OK)
		var model := doc.generate_scene(state) as Node3D
		var pack_token := BoardTokenFactory.create_from_scene(model)
		_scene.add_child(pack_token)
		await _step_frames(2)
		var p_tree := (
			pack_token.rigid_body.find_child("BoardTokenAnimationTree", true, false)
			as BoardTokenAnimationTree
		)
		assert_not_null(p_tree, "%s has BoardTokenAnimationTree" % pack_id)
		pack_token.take_damage(-10)
		p_tree.tree.advance(0.06)
		assert_eq(p_tree.get_current_state(), &"damage01", "%s plays damage01" % pack_id)
		pack_token.take_damage(-200)
		for _s in 25:
			p_tree.tree.advance(0.1)
		if pack_id == "cow":
			assert_eq(p_tree.get_current_state(), &"down01", "cow settles in down01")
		pack_token.revive()
		for _s in 15:
			p_tree.tree.advance(0.1)
		assert_eq(p_tree.get_current_state(), &"battlewait01", "%s revives cleanly" % pack_id)


# --- 5. TabletopInertiaModifier: Drag, 45° Turn Whip, Drop Landing Squash & IK ----------------


func test_tabletop_inertia_drag_yaw_snap_and_drop_squash_scale_with_mass() -> void:
	var dwarf_token := AvatarTokenFactory.create(
		CharacterCreatorRecipe.from_archetype("stout_dwarf"), "Bram"
	)
	var mage_token := AvatarTokenFactory.create(
		CharacterCreatorRecipe.from_archetype("archmage"), "Lyra"
	)
	_scene.add_child(dwarf_token)
	_scene.add_child(mage_token)
	await _step_frames(3)

	var dwarf_view := AvatarTokenFactory.mpfb2_view_of(dwarf_token)
	var mage_view := AvatarTokenFactory.mpfb2_view_of(mage_token)
	var dwarf_inertia: SkeletonModifier3D = dwarf_view.inertia_modifier
	var mage_inertia: SkeletonModifier3D = mage_view.inertia_modifier
	var dwarf_ground: SkeletonModifier3D = dwarf_view.ground_modifier
	assert_not_null(dwarf_inertia)
	assert_not_null(mage_inertia)

	# A. Drag lean & organic release (no hard snap) + plinth tilt clamped <= 0.08 rad.
	var drag := dwarf_token.get_dragging_object()
	dwarf_view.on_drag_started()
	for _i in 10:
		drag._apply_lean_to_visuals(Vector3(3.5, 0.0, 2.0), 0.016)
		dwarf_inertia._process_modification_with_delta(0.016)
	var lean_during_drag := (dwarf_inertia.get("last_lean_vec") as Vector2).length()
	assert_gt(
		lean_during_drag, 0.05, "drag velocity drives skeletal lean (%.3f rad)" % lean_during_drag
	)
	var plinth_tilt := (
		dwarf_view.transform.basis.orthonormalized().get_rotation_quaternion().get_angle()
	)
	assert_lte(
		plinth_tilt, 0.081, "plinth tilt stays subtle <= 0.08 rad (got %.4f rad)" % plinth_tilt
	)

	# Release must NOT hard-snap skeletal spring to 0 on frame 1; it settles organically.
	dwarf_view.on_drag_ended(Vector3(3.5, 0.0, 2.0), false)
	dwarf_inertia._process_modification_with_delta(0.016)
	assert_true(bool(dwarf_inertia.call("is_settling")), "spring keeps settling after release")
	assert_gt(
		(dwarf_inertia.get("last_lean_vec") as Vector2).length(),
		0.01,
		"release does not hard-snap lean to zero"
	)
	for _i in 140:
		dwarf_inertia._process_modification_with_delta(0.016)
	assert_lt(
		(dwarf_inertia.get("last_lean_vec") as Vector2).length(),
		0.005,
		"lean settles cleanly back to rest"
	)

	# B. 45-degree rotation snap follow-through.
	dwarf_inertia._process_modification_with_delta(0.016)
	dwarf_token.rigid_body.rotation.y += deg_to_rad(45.0)
	dwarf_inertia._process_modification_with_delta(0.016)
	var peak_yaw_lag := absf(float(dwarf_inertia.get("last_yaw_lag")))
	assert_gt(peak_yaw_lag, 0.15, "45 deg yaw snap induces torso lag (%.3f rad)" % peak_yaw_lag)
	for _i in 120:
		dwarf_inertia._process_modification_with_delta(0.016)
	assert_lt(
		absf(float(dwarf_inertia.get("last_yaw_lag"))),
		0.01,
		"yaw follow-through settles smoothly to rest"
	)

	# C. Drop landing squash (0.5 m drop): Stout Dwarf compresses deeper than Elven Archmage,
	#    activates TwoBoneIK3D during knee bend, and turns IK back off once settled.
	dwarf_inertia.call("reset_to_rest")
	mage_inertia.call("reset_to_rest")
	dwarf_token.token_landed.emit(0.5)
	mage_token.token_landed.emit(0.5)

	var dwarf_peak_m := 0.0
	var mage_peak_m := 0.0
	var ik_activated := false
	var dwarf_ik := dwarf_ground.get("leg_ik") as TwoBoneIK3D
	assert_not_null(dwarf_ik, "native TwoBoneIK3D attached")

	for _i in 45:
		dwarf_ground._process_modification_with_delta(0.016)
		dwarf_inertia._process_modification_with_delta(0.016)
		mage_inertia._process_modification_with_delta(0.016)
		dwarf_peak_m = maxf(dwarf_peak_m, -float(dwarf_inertia.get("last_drop_y")))
		mage_peak_m = maxf(mage_peak_m, -float(mage_inertia.get("last_drop_y")))
		if dwarf_ik.active:
			ik_activated = true

	gut.p(
		(
			(
				"Landing squash (0.5m drop): Stout Dwarf = %.2f cm,"
				+ " Elven Archmage = %.2f cm, TwoBoneIK active=%s"
			)
			% [dwarf_peak_m * 100.0, mage_peak_m * 100.0, str(ik_activated)]
		)
	)
	assert_between(dwarf_peak_m, 0.045, 0.095, "Stout Dwarf lands with heavy 4.5-9.5 cm squash")
	assert_between(mage_peak_m, 0.020, 0.050, "Elven Archmage lands with light 2.0-5.0 cm touch")
	assert_gt(dwarf_peak_m, mage_peak_m * 1.4, "Stout Dwarf compresses much deeper than Archmage")
	assert_true(ik_activated, "TwoBoneIK3D activates during landing knee-bend compression")

	for _i in 140:
		dwarf_ground._process_modification_with_delta(0.016)
		dwarf_inertia._process_modification_with_delta(0.016)
	assert_lt(absf(float(dwarf_inertia.get("last_drop_y"))), 0.001, "drop settles to rest")
	assert_false(dwarf_ik.active, "TwoBoneIK3D returns inactive when settled for 500-token LOD")


# --- 6. Bounded Native LookAtModifier3D -------------------------------------------------------


func test_look_at_modifier_glances_toward_portrait_target_and_disables_cleanly() -> void:
	var view := _make_standalone_view("tavern_bard", true)
	var skel: Skeleton3D = view.assembler.skeleton
	var lmod: SkeletonModifier3D = view.living_modifier
	var head_look := lmod.get("head_look_at") as LookAtModifier3D
	var neck_look := lmod.get("neck_look_at") as LookAtModifier3D
	assert_not_null(head_look, "native LookAtModifier3D attached for head")
	assert_not_null(neck_look, "native LookAtModifier3D attached for neck_01")
	assert_almost_eq(head_look.primary_limit_angle, deg_to_rad(24.0), 0.001)
	assert_almost_eq(head_look.secondary_limit_angle, deg_to_rad(12.0), 0.001)

	var head_idx := skel.find_bone("head")
	var fwd_x := [0.0]
	skel.skeleton_updated.connect(
		func() -> void: fwd_x[0] = skel.get_bone_global_pose(head_idx).basis.z.x
	)

	# Glance toward a portrait camera offset to +X (character's left).
	view.set_look_target(true, Vector3(0.8, 1.35, 2.2))
	await _step_frames(18)
	assert_true(head_look.active, "HeadLookAt active in portrait glance")
	assert_gt(fwd_x[0], 0.08, "head turns visibly toward +X target (fwd.x=%.3f)" % fwd_x[0])

	view.set_living_idle_enabled(false)
	await _step_frames(2)
	assert_false(head_look.active, "HeadLookAt cleanly disabled for deterministic captures")


# --- 7. True LBS-Skinned Sole, Plinth Rim & Collapse Audits + P2-2 / P2-3 ---------------------


func test_true_lbs_skinned_soles_plinth_rim_and_collapse_across_all_six_archetypes() -> void:
	var view := _make_standalone_view("paladin", false)
	var worst_sole_y := 999.0
	var worst_plinth_r := 0.0
	var worst_down_solid_y := 999.0
	var worst_down_rendered_y := 999.0

	for arch_id in ARCHETYPES:
		var recipe := CharacterCreatorRecipe.from_archetype(arch_id)
		assert_true(view.apply_recipe(recipe), "apply %s" % arch_id)
		view.position = Vector3.ZERO
		var skel: Skeleton3D = view.assembler.skeleton
		var ap: AnimationPlayer = view.assembler.animation_player
		var gmod: SkeletonModifier3D = view.ground_modifier
		var imod: SkeletonModifier3D = view.inertia_modifier
		var clamp_meshes: Array = imod.get("floor_clamp_meshes")

		var foot_meshes: Array[MeshInstance3D] = [view.assembler.body_mesh]
		for mi in view.assembler.get_equipped_meshes("feet"):
			if not foot_meshes.has(mi):
				foot_meshes.append(mi)
		var cached_feet := _cache_lbs_meshes(foot_meshes, skel, 0.45, -1)

		var solid_meshes: Array[MeshInstance3D] = [view.assembler.body_mesh]
		var flowing_meshes: Array[MeshInstance3D] = []
		for slot_v in view.assembler.get_equipped_garments().keys():
			for mi: MeshInstance3D in view.assembler.get_equipped_meshes(String(slot_v)):
				var merged := mi.mesh != null and mi.mesh.has_meta(&"merged_garments")
				if (merged or not clamp_meshes.has(mi)) and not solid_meshes.has(mi):
					solid_meshes.append(mi)
				if clamp_meshes.has(mi) and not flowing_meshes.has(mi):
					flowing_meshes.append(mi)
		var cached_solid := _cache_lbs_meshes(solid_meshes, skel, 99.0, -1)
		var cached_flowing := _cache_lbs_meshes(flowing_meshes, skel, 99.0, 1)

		var skin_res := {
			"min_y": 999.0,
			"max_r": 0.0,
			"solid_y": 999.0,
			"flow_y": 999.0,
			"collapse": false,
		}
		var on_upd := func() -> void:
			if bool(skin_res["collapse"]):
				skin_res["solid_y"] = float(_eval_lbs_min_y_and_low_r(cached_solid, skel).min_y)
				skin_res["flow_y"] = float(_eval_lbs_min_y_and_low_r(cached_flowing, skel).min_y)
			else:
				var r := _eval_lbs_min_y_and_low_r(cached_feet, skel)
				skin_res["min_y"] = float(r.min_y)
				skin_res["max_r"] = float(r.max_r)
		skel.skeleton_updated.connect(on_upd)

		# A. Grounded clips including Stout Dwarf walk, walk_proud, walk_heavy, run, attack_melee.
		var sole_clips: Array[String] = GROUNDED_STANCES.duplicate()
		if arch_id == "stout_dwarf":
			sole_clips.append("run")
		for stance in sole_clips:
			var clip := ap.get_animation(stance)
			var is_pose := stance.begins_with("pose_")
			var fracs: Array = [0.0] if is_pose else [0.0, 0.25, 0.50, 0.75]
			gmod.set("current_clip_id", stance)
			gmod.set(
				"current_contact_windows",
				view.assembler.animation_catalog.get_contact_windows(stance)
			)
			for frac_v in fracs:
				var frac := float(frac_v)
				gmod.set("current_clip_norm_t", frac)
				ap.play(stance, 0.0)
				ap.seek(clip.length * frac, true)
				ap.pause()
				gmod.call("request_snap")
				await get_tree().process_frame
				var sy := float(skin_res["min_y"])
				worst_sole_y = minf(worst_sole_y, sy)
				assert_gte(
					sy,
					-0.010,
					(
						"%s %s @%.2f LBS sole Y=%.2f cm >= -1.0 cm"
						% [arch_id, stance, frac, sy * 100.0]
					)
				)
			if stance == "idle":
				for cm_v in clamp_meshes:
					var cm := cm_v as MeshInstance3D
					var fc: Vector4 = cm.get_instance_shader_parameter(&"instance_floor_clamp")
					assert_lte(
						fc.x, 0.001, "%s %s standing floor_clamp_weight == 0" % [arch_id, cm.name]
					)

		# B. Plinth rim check (boot max_r < 0.470 m) on all static/combat/idle stances.
		for stance in PLINTH_STANCES:
			var clip := ap.get_animation(stance)
			var is_pose := stance.begins_with("pose_")
			var fracs: Array = [0.0] if is_pose else [0.0, 0.35, 0.65]
			gmod.set("current_clip_id", stance)
			for frac_v in fracs:
				var frac := float(frac_v)
				ap.play(stance, 0.0)
				ap.seek(clip.length * frac, true)
				ap.pause()
				gmod.call("request_snap")
				await get_tree().process_frame
				var br := float(skin_res["max_r"])
				worst_plinth_r = maxf(worst_plinth_r, br)
				assert_lt(
					br,
					PLINTH_TOP_RIM_M,
					"%s %s @%.2f LBS boot max_r=%.3fm < 0.470m rim" % [arch_id, stance, frac, br]
				)

		# C. Full-body collapse LBS (BaseBody, feet, hat_wizard, armor) + flowing/hair floor clamp.
		skin_res["collapse"] = true
		for down_clip in ["down01_start", "down01"]:
			var clip := ap.get_animation(down_clip)
			var fracs: Array = [0.45, 0.75, 0.95] if down_clip == "down01_start" else [0.5]
			gmod.set("current_clip_id", down_clip)
			for frac_v in fracs:
				var frac := float(frac_v)
				ap.play(down_clip, 0.0)
				ap.seek(clip.length * frac, true)
				ap.pause()
				gmod.call("request_snap")
				await get_tree().process_frame
				var solid_y := float(skin_res["solid_y"])
				worst_down_solid_y = minf(worst_down_solid_y, solid_y)
				assert_gte(
					solid_y,
					-0.010,
					(
						"%s %s @%.2f full-body solid LBS Y=%.2f cm >= -1.0 cm"
						% [arch_id, down_clip, frac, solid_y * 100.0]
					)
				)
				var plinth_top_y := skel.global_position.y
				for cm_v in clamp_meshes:
					var cm := cm_v as MeshInstance3D
					var fc: Vector4 = cm.get_instance_shader_parameter(&"instance_floor_clamp")
					var cw := fc.x
					var cy := fc.y
					assert_gt(
						cw, 0.9, "%s %s %s floor_clamp_weight > 0.9" % [arch_id, down_clip, cm.name]
					)
					assert_gte(
						cy,
						plinth_top_y,
						"%s %s %s floor_clamp_y >= plinth_top_y" % [arch_id, down_clip, cm.name]
					)
					var raw_world_y := plinth_top_y + float(skin_res["flow_y"])
					var rendered_y := _apply_shader_floor_clamp(raw_world_y, cy, cw)
					worst_down_rendered_y = minf(worst_down_rendered_y, rendered_y - plinth_top_y)
					assert_gte(
						rendered_y,
						plinth_top_y,
						(
							"%s %s %s clamped world_y=%.4fm >= plinth_top=%.4fm"
							% [arch_id, down_clip, cm.name, rendered_y, plinth_top_y]
						)
					)

		# Verify world-space floor_clamp_y tracks BOTH base_style="none" (y=0.000m) AND
		# explicit base_style="stone" (y=0.060m) + live board elevation changes!
		if arch_id == "paladin":
			assert_false(view.has_base_disc(), "default Paladin uses base_style='none'")
			assert_true(view.has_contact_shadow(), "default Paladin shows soft contact shadow")
			assert_almost_eq(skel.global_position.y, 0.0, 0.0005, "none base plane y = 0.000 m")
			view.position.y = 2.50
			await get_tree().process_frame
			var elev_top_y := skel.global_position.y
			for cm_v in clamp_meshes:
				var cm := cm_v as MeshInstance3D
				var fc_e: Vector4 = cm.get_instance_shader_parameter(&"instance_floor_clamp")
				assert_gte(
					fc_e.y,
					elev_top_y,
					"elevated Paladin %s floor_clamp_y tracks y=+2.50m" % cm.name
				)
			view.position.y = 0.0
			var stone_rec := recipe.duplicate(true)
			stone_rec["base_style"] = "stone"
			assert_true(view.apply_recipe(stone_rec), "apply stone plinth to Paladin")
			assert_true(view.has_base_disc(), "stone base attaches plinth")
			assert_false(view.has_contact_shadow(), "stone base hides contact shadow")
			assert_almost_eq(
				skel.global_position.y,
				CharacterCreatorRecipe.BASE_HEIGHT_M,
				0.0005,
				"stone plinth top plane y = 0.060 m"
			)
			skin_res["collapse"] = false
			gmod.set("current_clip_id", "idle")
			ap.play("idle", 0.0)
			ap.seek(0.0, true)
			ap.pause()
			gmod.call("request_snap")
			await get_tree().process_frame
			var stone_sole_world_y := skel.global_position.y + float(skin_res["min_y"])
			assert_almost_eq(
				stone_sole_world_y,
				CharacterCreatorRecipe.BASE_HEIGHT_M,
				0.010,
				"stone plinth grounded sole rests on plinth top y = 0.060 m (no sinking)"
			)
			skin_res["collapse"] = true
			gmod.set("current_clip_id", "down01")
			ap.play("down01", 0.0)
			ap.seek(0.2, true)
			ap.pause()
			gmod.call("request_snap")
			await get_tree().process_frame
			var stone_clamp: Array = imod.get("floor_clamp_meshes")
			for cm_v in stone_clamp:
				var cm := cm_v as MeshInstance3D
				var fc_s: Vector4 = cm.get_instance_shader_parameter(&"instance_floor_clamp")
				assert_gte(
					fc_s.y,
					CharacterCreatorRecipe.BASE_HEIGHT_M,
					"stone plinth supine floor_clamp_y >= 0.060 m on %s" % cm.name
				)

		skel.skeleton_updated.disconnect(on_upd)

	var summary := (
		"LBS audit: worst_sole=%.2fcm, worst_plinth_r=%.3fm, "
		+ "worst_down_solid=%.2fcm, worst_down_clamped=%+.2fcm"
	)
	(
		gut
		. p(
			(
				summary
				% [
					worst_sole_y * 100.0,
					worst_plinth_r,
					worst_down_solid_y * 100.0,
					worst_down_rendered_y * 100.0,
				]
			)
		)
	)


func test_draggable_token_local_lean_axis_tracked_tween_and_shader_hem_scale() -> void:
	# P2-2: Rotated token (90 deg Y) must tilt in the exact same WORLD direction as unrotated,
	# and rapid re-grab must kill _lean_reset_tween cleanly.
	var tok_0 := AvatarTokenFactory.create(CharacterCreatorRecipe.from_archetype("paladin"), "P0")
	var tok_90 := AvatarTokenFactory.create(CharacterCreatorRecipe.from_archetype("paladin"), "P90")
	_scene.add_child(tok_0)
	_scene.add_child(tok_90)
	tok_90.rigid_body.rotation.y = deg_to_rad(90.0)
	await _step_frames(2)

	var d0 := tok_0.get_dragging_object()
	var d90 := tok_90.get_dragging_object()
	var v0 := AvatarTokenFactory.mpfb2_view_of(tok_0)
	var v90 := AvatarTokenFactory.mpfb2_view_of(tok_90)
	var world_vel := Vector3(4.0, 0.0, 0.0)
	for _i in 12:
		d0._apply_lean_to_visuals(world_vel, 0.016)
		d90._apply_lean_to_visuals(world_vel, 0.016)

	var world_up_0 := (v0.global_transform.basis.orthonormalized() * Vector3.UP).normalized()
	var world_up_90 := (v90.global_transform.basis.orthonormalized() * Vector3.UP).normalized()
	assert_gt(
		world_up_0.dot(world_up_90),
		0.999,
		(
			"90-deg rotated token tilts in matching world direction (dot=%.5f)"
			% world_up_0.dot(world_up_90)
		)
	)

	d90._reset_lean()
	var reset_tw: Tween = d90.get("_lean_reset_tween") as Tween
	assert_not_null(reset_tw, "_reset_lean tracks _lean_reset_tween")
	assert_true(reset_tw.is_valid(), "_lean_reset_tween is active before re-grab")
	d90._on_dragging_started()
	assert_null(d90.get("_lean_reset_tween"), "_on_dragging_started kills _lean_reset_tween")
	assert_false(reset_tw.is_valid(), "previous lean reset tween is killed on rapid re-grab")
	d90._on_dragging_canceled()

	# P2-3: garment_painted.gdshader instance_inertia.w scales with hip_ratio and damps on down01.
	var imod: SkeletonModifier3D = v0.inertia_modifier
	var flowing: Array = imod.get("flowing_garment_meshes")
	assert_gt(flowing.size(), 0, "Paladin cloak_traveler registered in flowing_garment_meshes")
	var cloak_mi := flowing[0] as MeshInstance3D
	var stand_vec: Vector4 = cloak_mi.get_instance_shader_parameter(&"instance_inertia")
	assert_almost_eq(
		stand_vec.w,
		v0.assembler.skeleton.motion_scale,
		0.01,
		"standing inertia_hem_scale tracks hip_ratio"
	)
	imod.set("current_clip_id", "down01")
	imod.call("sync_hem_scale")
	var down_vec: Vector4 = cloak_mi.get_instance_shader_parameter(&"instance_inertia")
	assert_almost_eq(down_vec.w, 0.0, 0.001, "inertia_hem_scale damps to 0.0 during down01")


# --- 8. Production Mixamo Library Track Hygiene, Provenance & Quat Continuity -----------------


func test_production_mixamo_library_track_hygiene_and_provenance() -> void:
	var cat := AnimationCatalog.new()
	assert_eq(cat.load_catalog(), OK, "production Mixamo AnimationCatalog loads")
	assert_eq(cat.count(), 18, "all 18 production Mixamo clips present")
	assert_true(cat.is_pelvis_translation_enabled(), "pelvis translation enabled")
	assert_true(bool(cat.manifest.get("child_bones_rotation_only", false)))
	assert_true(bool(cat.manifest.get("unit_scale_enforced", false)))
	assert_true(bool(cat.manifest.get("quaternion_continuity_enforced", false)))

	var expected_clips: Array[String] = [
		"idle",
		"battlewait01",
		"idle_proud",
		"combat_idle",
		"walk",
		"walk_proud",
		"walk_heavy",
		"run",
		"attack_melee",
		"cast_spell",
		"wave",
		"victory",
		"damage01",
		"down01_start",
		"down01",
		"pose_heroic",
		"pose_relaxed",
		"pose_tpose",
	]
	var lib := cat.get_animation_library()
	assert_not_null(lib, "production AnimationLibrary loaded")

	var total_quat_flips := 0
	for cid in expected_clips:
		assert_true(cat.has_clip(cid), "production clip '%s' exists" % cid)
		var info := cat.get_clip_info(cid)
		assert_eq(String(info.get("source_dataset", "")), "MIXAMO", "%s is MIXAMO" % cid)
		assert_true(String(info.get("source_fbx", "")).ends_with(".fbx"), "%s records .fbx" % cid)
		var anim := lib.get_animation(StringName(cid))
		assert_not_null(anim, "Animation resource for '%s'" % cid)

		var pos_bones: Array[String] = []
		var scale_tracks := 0
		var rot_tracks := 0
		for ti in anim.get_track_count():
			var tt := anim.track_get_type(ti)
			var tpath := String(anim.track_get_path(ti))
			var bname := tpath.get_slice(":", 1) if tpath.contains(":") else ""
			if tt == Animation.TYPE_POSITION_3D:
				pos_bones.append(bname)
			elif tt == Animation.TYPE_SCALE_3D:
				scale_tracks += 1
			elif tt == Animation.TYPE_ROTATION_3D:
				rot_tracks += 1
				var prev_q := Quaternion.IDENTITY
				for ki in anim.track_get_key_count(ti):
					var q: Quaternion = anim.track_get_key_value(ti, ki)
					if ki > 0:
						if q.dot(prev_q) < 0.0:
							total_quat_flips += 1
						if bname == "ball_l" or bname == "ball_r":
							var step_deg := rad_to_deg(prev_q.normalized().angle_to(q.normalized()))
							assert_lte(
								step_deg,
								20.0,
								"%s %s f%d step=%.1f deg <= 20 deg/f" % [cid, bname, ki, step_deg]
							)
					prev_q = q

		var cw: Dictionary = cat.get_contact_windows(cid)
		for side_k in ["left", "right"]:
			for win_v in cw.get(side_k, []) as Array:
				var win := win_v as Array
				assert_gt(
					float(win[1]),
					float(win[0]),
					"%s %s contact window %s has positive duration" % [cid, side_k, str(win)]
				)

		assert_eq(pos_bones, ["pelvis"], "%s has strictly pelvis-only pos track" % cid)
		assert_eq(scale_tracks, 0, "%s has zero scale tracks (unit scale)" % cid)
		var min_rot := 44 if cid == "pose_tpose" else 51
		assert_gte(rot_tracks, min_rot, "%s animates full MPFB2 rotation rig" % cid)

	assert_eq(total_quat_flips, 0, "zero quaternion hemisphere flips across all 18 clips")


static func _apply_shader_floor_clamp(world_y: float, floor_y: float, weight: float) -> float:
	if weight <= 0.001:
		return world_y
	var clamp_knee := 0.008
	var y_rel := world_y - floor_y
	if y_rel >= clamp_knee:
		return world_y
	var target_y := floor_y + clamp_knee * exp(maxf((y_rel - clamp_knee) / clamp_knee, -20.0))
	return world_y + (target_y - world_y) * weight


static func _cache_lbs_meshes(
	meshes: Array[MeshInstance3D], skel: Skeleton3D, max_rest_y: float, flow_filter: int = 0
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for mi in meshes:
		if mi == null or mi.mesh == null or mi.skin == null:
			continue
		var skin := mi.skin
		var bc := skin.get_bind_count()
		var bind_bones := PackedInt32Array()
		bind_bones.resize(bc)
		var inv_binds: Array[Transform3D] = []
		inv_binds.resize(bc)
		for k in bc:
			var bn := String(skin.get_bind_name(k))
			bind_bones[k] = skel.find_bone(bn) if not bn.is_empty() else skin.get_bind_bone(k)
			inv_binds[k] = skin.get_bind_pose(k)

		var all_v := PackedVector3Array()
		var all_b := PackedInt32Array()
		var all_w := PackedFloat32Array()
		var bs_count := mi.get_blend_shape_count()
		var is_merged := mi.mesh.has_meta(&"merged_garments")
		for s in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(s)
			if arrays.is_empty():
				continue
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			if bones.is_empty() or weights.is_empty():
				continue
			var uv2: PackedVector2Array = (
				arrays[Mesh.ARRAY_TEX_UV2]
				if is_merged and arrays[Mesh.ARRAY_TEX_UV2] is PackedVector2Array
				else PackedVector2Array()
			)
			var filter_flow := is_merged and flow_filter != 0 and uv2.size() == verts.size()
			var stride := bones.size() / maxi(1, verts.size())
			var bs_arrays := mi.mesh.surface_get_blend_shape_arrays(s)
			var active_bs: Array[int] = []
			var active_w := PackedFloat32Array()
			for bi in mini(bs_count, bs_arrays.size()):
				var w := mi.get_blend_shape_value(bi)
				if absf(w) > 0.0005:
					active_bs.append(bi)
					active_w.append(w)
			for vi in verts.size():
				if filter_flow and (flow_filter < 0) == (absf(uv2[vi].y) > 0.001):
					continue
				var v := verts[vi]
				for ai in active_bs.size():
					var bv: PackedVector3Array = bs_arrays[active_bs[ai]][Mesh.ARRAY_VERTEX]
					if vi < bv.size():
						v += (bv[vi] - verts[vi]) * active_w[ai]
				if v.y > max_rest_y:
					continue
				all_v.append(v)
				for j in 4:
					if j < stride:
						all_b.append(bones[vi * stride + j])
						all_w.append(weights[vi * stride + j])
					else:
						all_b.append(0)
						all_w.append(0.0)
		(
			out
			. append(
				{
					"verts": all_v,
					"bones": all_b,
					"weights": all_w,
					"bind_bones": bind_bones,
					"inv_binds": inv_binds,
				}
			)
		)
	return out


static func _eval_lbs_min_y_and_low_r(
	cached_meshes: Array[Dictionary], skel: Skeleton3D
) -> Dictionary:
	var bc := skel.get_bone_count()
	var gposes: Array[Transform3D] = []
	gposes.resize(bc)
	for bi in bc:
		gposes[bi] = skel.get_bone_global_pose(bi)
	var min_y := 999.0
	var max_r := 0.0
	for cm in cached_meshes:
		var verts: PackedVector3Array = cm["verts"]
		var bones: PackedInt32Array = cm["bones"]
		var weights: PackedFloat32Array = cm["weights"]
		var bind_bones: PackedInt32Array = cm["bind_bones"]
		var inv_binds: Array = cm["inv_binds"]
		var skin_xfs: Array[Transform3D] = []
		skin_xfs.resize(bind_bones.size())
		for k in bind_bones.size():
			var bi := bind_bones[k]
			skin_xfs[k] = (
				gposes[bi] * (inv_binds[k] as Transform3D)
				if bi >= 0 and bi < bc
				else Transform3D.IDENTITY
			)
		for vi in verts.size():
			var v := verts[vi]
			var p := Vector3.ZERO
			var wsum := 0.0
			for j in 4:
				var w := weights[vi * 4 + j]
				if w > 0.0001:
					p += (skin_xfs[bones[vi * 4 + j]] * v) * w
					wsum += w
			p = p / wsum if wsum > 0.001 else v
			if p.y < min_y:
				min_y = p.y
			if p.y < 0.25:
				max_r = maxf(max_r, sqrt(p.x * p.x + p.z * p.z))
	return {"min_y": min_y, "max_r": max_r}
