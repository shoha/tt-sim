class_name ProceduralSoundBank
extends RefCounted

## Deterministic, zero-binary-asset procedural synthesizer and in-memory cache of seamless
## looping environmental beds, spatial water loops, one-shot SFX, and generative ambient
## tabletop music loops (`22050 Hz`, 16-bit PCM `AudioStreamWAV`).
##
## Every stream is generated once on first request from a fixed seed, crossfaded with an
## equal-power circular splice for loops (zero wrap discontinuity or clicks), peak-safe
## with clean headroom, and cached statically in memory. Safe under `--headless` and
## `--audio-driver Dummy`, with zero external resource or scene dependencies.

const SAMPLE_RATE := 22050

# Environmental ambient loops (mono / global SFX beds and spatial 3D water loops)
const ENV_WIND := &"env_wind"
const ENV_RAIN := &"env_rain"
const ENV_STORM := &"env_storm"
const ENV_RIVER := &"env_river"
const ENV_WATERFALL := &"env_waterfall"
const ENV_FOREST_DAY := &"env_forest_day"
const ENV_NIGHT := &"env_night"
const ENV_CAVE := &"env_cave"
const ENV_HEARTH := &"env_hearth"

# One-shot SFX (thunder, biome accents, EyeView footsteps, token combat / emote feedback)
const SFX_THUNDER := &"sfx_thunder"
const SFX_BIRD_CHIRP := &"sfx_bird_chirp"
const SFX_CAVE_DRIP := &"sfx_cave_drip"
const FOOTSTEP_GRASS := &"footstep_grass"
const FOOTSTEP_STONE := &"footstep_stone"
const FOOTSTEP_WOOD := &"footstep_wood"
const FOOTSTEP_WATER := &"footstep_water"
const TOKEN_DAMAGE := &"token_damage"
const TOKEN_DOWN := &"token_down"
const TOKEN_EMOTE := &"token_emote"

# Generative ambient tabletop music loops and plucked accent (BUS_MUSIC)
const MUSIC_DAY := &"music_day"
const MUSIC_DUSK := &"music_dusk"
const MUSIC_NIGHT := &"music_night"
const MUSIC_STORM := &"music_storm"
const MUSIC_PLUCK := &"music_pluck"

# Canonical music mood keys accepted by AudioManager.play_music_mood()
const MOOD_DAY := &"day"
const MOOD_DUSK := &"dusk"
const MOOD_NIGHT := &"night"
const MOOD_STORM := &"storm"

const LOOP_SOUNDS: Array[StringName] = [
	ENV_WIND,
	ENV_RAIN,
	ENV_STORM,
	ENV_RIVER,
	ENV_WATERFALL,
	ENV_FOREST_DAY,
	ENV_NIGHT,
	ENV_CAVE,
	ENV_HEARTH,
	MUSIC_DAY,
	MUSIC_DUSK,
	MUSIC_NIGHT,
	MUSIC_STORM,
]

const ONESHOT_SOUNDS: Array[StringName] = [
	SFX_THUNDER,
	SFX_BIRD_CHIRP,
	SFX_CAVE_DRIP,
	FOOTSTEP_GRASS,
	FOOTSTEP_STONE,
	FOOTSTEP_WOOD,
	FOOTSTEP_WATER,
	TOKEN_DAMAGE,
	TOKEN_DOWN,
	TOKEN_EMOTE,
	MUSIC_PLUCK,
]

const MUSIC_SOUNDS: Array[StringName] = [
	MUSIC_DAY,
	MUSIC_DUSK,
	MUSIC_NIGHT,
	MUSIC_STORM,
]

const _MUSIC_MOOD_ALIASES: Dictionary = {
	&"day": MUSIC_DAY,
	&"pastoral": MUSIC_DAY,
	&"summer": MUSIC_DAY,
	&"music_day": MUSIC_DAY,
	&"dusk": MUSIC_DUSK,
	&"mystery": MUSIC_DUSK,
	&"autumn": MUSIC_DUSK,
	&"sunset": MUSIC_DUSK,
	&"music_dusk": MUSIC_DUSK,
	&"night": MUSIC_NIGHT,
	&"dungeon": MUSIC_NIGHT,
	&"cave": MUSIC_NIGHT,
	&"enclosed": MUSIC_NIGHT,
	&"music_night": MUSIC_NIGHT,
	&"storm": MUSIC_STORM,
	&"grimdark": MUSIC_STORM,
	&"winter": MUSIC_STORM,
	&"music_storm": MUSIC_STORM,
}

## Modal pitch ratios (relative to MUSIC_PLUCK's C4 fundamental) for sparse harp/bell
## generative accents layered on BUS_MUSIC over the active ambient pad.
const _MUSIC_SCALES: Dictionary = {
	MOOD_DAY: [0.5, 0.75, 1.0, 1.125, 1.25, 1.5, 1.6667, 2.0],
	MOOD_DUSK: [0.5, 0.6667, 0.8409, 1.0, 1.125, 1.3333, 1.5, 1.6818],
	MOOD_NIGHT: [0.5, 0.6667, 0.7492, 0.8909, 1.0, 1.1892, 1.3348, 1.5],
	MOOD_STORM: [0.5, 0.5946, 0.6667, 0.7492, 0.8909, 1.0, 1.1225, 1.3348],
}

const _LUT_SIZE := 2048
const _LUT_MASK := 2047
const _PCM_SCALE := 26000.0
const _INV_RNG := 2.0 / 2147483648.0

## sound_id (StringName) -> AudioStreamWAV
static var _cache: Dictionary = {}
static var _sin_lut: PackedFloat32Array = PackedFloat32Array()


## Every sound identifier synthesized by this bank.
static func all_sounds() -> Array[StringName]:
	var out: Array[StringName] = []
	out.append_array(LOOP_SOUNDS)
	out.append_array(ONESHOT_SOUNDS)
	return out


## True when `sound_id` is a known procedural sound in this bank.
static func has_sound(sound_id: StringName) -> bool:
	return LOOP_SOUNDS.has(sound_id) or ONESHOT_SOUNDS.has(sound_id)


## True when `sound_id` is a seamless forward-looping bed or music track.
static func is_loop(sound_id: StringName) -> bool:
	return LOOP_SOUNDS.has(sound_id)


## Resolves a mood alias (`day`, `dusk`, `night`, `storm`, `pastoral`, `dungeon`, `music_day`,
## ...) to its canonical `MUSIC_*` stream identifier, or `&""` if unknown.
static func resolve_music_stream_id(mood_key: StringName) -> StringName:
	var lowered := StringName(String(mood_key).strip_edges().to_lower())
	return _MUSIC_MOOD_ALIASES.get(lowered, &"")


## Canonical mood key (`MOOD_DAY` / `MOOD_DUSK` / `MOOD_NIGHT` / `MOOD_STORM`) for any alias.
static func canonical_music_mood(mood_key: StringName) -> StringName:
	var stream_id := resolve_music_stream_id(mood_key)
	match stream_id:
		MUSIC_DAY:
			return MOOD_DAY
		MUSIC_DUSK:
			return MOOD_DUSK
		MUSIC_NIGHT:
			return MOOD_NIGHT
		MUSIC_STORM:
			return MOOD_STORM
		_:
			return &""


## Modal pitch ratios for subtle generative accents matching `mood_key`.
static func music_scale_ratios(mood_key: StringName) -> PackedFloat32Array:
	var mood := canonical_music_mood(mood_key)
	var raw: Array = _MUSIC_SCALES.get(mood, _MUSIC_SCALES[MOOD_DAY])
	var out := PackedFloat32Array()
	out.resize(raw.size())
	for i in raw.size():
		out[i] = float(raw[i])
	return out


## Returns the cached `AudioStreamWAV` for `sound_id`, synthesizing deterministically on first
## request. Returns null for unknown identifiers.
static func get_stream(sound_id: StringName) -> AudioStreamWAV:
	if _cache.has(sound_id):
		return _cache[sound_id] as AudioStreamWAV
	if not has_sound(sound_id):
		return null
	_ensure_lut()
	var stream := _synthesize(sound_id)
	if stream != null:
		_cache[sound_id] = stream
	return stream


## Synthesizes every sound in the bank if not already cached and returns `{"count", "ms"}`.
static func warm_all() -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var ids := all_sounds()
	for id in ids:
		get_stream(id)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	return {"count": ids.size(), "ms": ms}


## Clears the in-memory stream cache (used by tests to verify determinism and cold timing).
static func clear_cache() -> void:
	_cache.clear()


## Number of synthesized streams currently cached in memory.
static func cached_count() -> int:
	return _cache.size()


## Decodes a 16-bit PCM `AudioStreamWAV` into normalized [-1, 1] float samples (channel 0 for
## stereo). Pure helper for verification and tests.
static func decode_pcm16(stream: AudioStreamWAV) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if stream == null or stream.format != AudioStreamWAV.FORMAT_16_BITS:
		return out
	var bytes := stream.data
	var stride := 4 if stream.stereo else 2
	var frames := int(float(bytes.size()) / float(stride))
	out.resize(frames)
	for i in frames:
		out[i] = float(bytes.decode_s16(i * stride)) / 32768.0
	return out


## Measures the wrap discontinuity of a looping `AudioStreamWAV`: `|last - first| / rms_step`
## across consecutive samples. Values well below 4.0 indicate a click-free seamless splice.
static func measure_loop_seam_ratio(stream: AudioStreamWAV) -> float:
	var samples := decode_pcm16(stream)
	var n := samples.size()
	if n < 4:
		return INF
	var sum_sq := 0.0
	for i in range(1, n):
		var d := samples[i] - samples[i - 1]
		sum_sq += d * d
	var rms_step := sqrt(sum_sq / float(n - 1))
	if rms_step <= 1e-9:
		return 0.0
	return absf(samples[n - 1] - samples[0]) / rms_step


static func _ensure_lut() -> void:
	if _sin_lut.size() == _LUT_SIZE:
		return
	_sin_lut.resize(_LUT_SIZE)
	var inv := TAU / float(_LUT_SIZE)
	for i in _LUT_SIZE:
		_sin_lut[i] = sin(float(i) * inv)


static func _synthesize(sound_id: StringName) -> AudioStreamWAV:
	match sound_id:
		ENV_WIND:
			return _synth_wind()
		ENV_RAIN:
			return _synth_rain()
		ENV_STORM:
			return _synth_storm()
		ENV_RIVER:
			return _synth_river()
		ENV_WATERFALL:
			return _synth_waterfall()
		ENV_FOREST_DAY:
			return _synth_forest_day()
		ENV_NIGHT:
			return _synth_night()
		ENV_CAVE:
			return _synth_cave()
		ENV_HEARTH:
			return _synth_hearth()
		SFX_THUNDER:
			return _synth_thunder()
		SFX_BIRD_CHIRP:
			return _synth_bird_chirp()
		SFX_CAVE_DRIP:
			return _synth_cave_drip()
		FOOTSTEP_GRASS:
			return _synth_footstep_grass()
		FOOTSTEP_STONE:
			return _synth_footstep_stone()
		FOOTSTEP_WOOD:
			return _synth_footstep_wood()
		FOOTSTEP_WATER:
			return _synth_footstep_water()
		TOKEN_DAMAGE:
			return _synth_token_damage()
		TOKEN_DOWN:
			return _synth_token_down()
		TOKEN_EMOTE:
			return _synth_token_emote()
		MUSIC_DAY:
			# C Lydian / C major9 pastoral drone (C3, G3, D4, E4)
			return _synth_music_pad(130.81, 1.5, 2.25, 2.5, 0.04, 701)
		MUSIC_DUSK:
			# D Dorian / mystery warm pad (D3, A3, E4, F4)
			return _synth_music_pad(146.83, 1.5, 2.25, 2.3784, 0.04, 709)
		MUSIC_NIGHT:
			# A Aeolian / dark cavern pad (A2, E3, B3, C4)
			return _synth_music_pad(110.0, 1.5, 2.25, 2.3784, 0.03, 719)
		MUSIC_STORM:
			# G/D brooding low drone (G2, D3, G3, Bb3)
			return _synth_music_pad(98.0, 1.5, 2.0, 2.3784, 0.04, 727)
		MUSIC_PLUCK:
			return _synth_music_pluck()
		_:
			return null


# ============================================================================
# Environmental Seamless Loops
# ============================================================================


## Wind bed: warm filtered brown/pink noise with slow gust breath.
static func _synth_wind() -> AudioStreamWAV:
	var n := 2205  # 0.80 s at 8x upsample -> 17,640 samples at 22050 Hz
	var xfade := 320
	var total := n + xfade
	var buf := PackedFloat32Array()
	buf.resize(total)
	var rng: int = 10111
	var lp1 := 0.0
	var lp2 := 0.0
	var hp := 0.0
	var prev_in := 0.0
	var lut := _sin_lut
	var lfo_step := float(_LUT_SIZE) / float(n)
	var plfo := 0.0
	for i in total:
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		var swell := 0.65 + 0.35 * lut[int(plfo) & _LUT_MASK]
		plfo += lfo_step
		var cutoff := 0.085 + 0.085 * swell
		lp1 += (white - lp1) * cutoff
		lp2 += (lp1 - lp2) * (cutoff * 1.35)
		hp = 0.95 * (hp + lp2 - prev_in)
		prev_in = lp2
		buf[i] = hp * (0.75 + 0.45 * swell)
	_apply_circular_xfade(buf, n, xfade)
	return _pack_mono_8x(buf, n, true, 0.72)


## Rain patter: steady soft rain sheen layered with crisp raindrop micro-impulses.
static func _synth_rain() -> AudioStreamWAV:
	var n := 3308  # 0.60 s at 4x upsample -> 13,232 samples at 22050 Hz
	var xfade := 420
	var total := n + xfade
	var buf := PackedFloat32Array()
	buf.resize(total)
	var rng: int = 20231
	var lp := 0.0
	var hp := 0.0
	var prev_x := 0.0
	var drop_env := 0.0
	var drop_phase := 0.0
	var drop_step := 410.0
	var lut := _sin_lut
	for i in total:
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		lp += (white - lp) * 0.56
		hp = 0.78 * (hp + lp - prev_x)
		prev_x = lp
		if (rng & 63) == 0:
			drop_env = 0.38 + 0.42 * (float((rng >> 8) & 255) / 255.0)
			drop_step = 260.0 + float((rng >> 16) & 127) * 2.4
		drop_env *= 0.90
		drop_phase += drop_step
		buf[i] = hp * 0.82 + lut[int(drop_phase) & _LUT_MASK] * drop_env * 0.55
	_apply_circular_xfade(buf, n, xfade)
	return _pack_mono_4x(buf, n, true, 0.74)


## Heavy storm rumble: deep rolling wind pressure + dense downpour body.
static func _synth_storm() -> AudioStreamWAV:
	var n := 2205  # 0.80 s at 8x upsample -> 17,640 samples at 22050 Hz
	var xfade := 320
	var total := n + xfade
	var buf := PackedFloat32Array()
	buf.resize(total)
	var rng: int = 30347
	var brown := 0.0
	var mid := 0.0
	var lut := _sin_lut
	var lfo_step := (2.0 * float(_LUT_SIZE)) / float(n)
	var plfo := 0.0
	for i in total:
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		brown = brown * 0.94 + white * 0.13
		mid += (white - mid) * 0.24
		var gust := 0.68 + 0.32 * lut[int(plfo) & _LUT_MASK]
		plfo += lfo_step
		buf[i] = brown * 1.55 + mid * 0.48 * gust
	_apply_circular_xfade(buf, n, xfade)
	return _pack_mono_8x(buf, n, true, 0.76)


## River babble: flowing water noise modulated by multi-rate bubble resonance (mono for 3D).
static func _synth_river() -> AudioStreamWAV:
	var n := 3308  # 0.60 s at 4x upsample -> 13,232 samples at 22050 Hz
	var xfade := 420
	var total := n + xfade
	var buf := PackedFloat32Array()
	buf.resize(total)
	var rng: int = 40459
	var lp := 0.0
	var bp := 0.0
	var prev_lp := 0.0
	var bub_env := 0.0
	var bub_phase := 0.0
	var bub_step := 180.0
	var lut := _sin_lut
	var lfo_step := (3.0 * float(_LUT_SIZE)) / float(n)
	var plfo := 0.0
	for i in total:
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		var swirl := 0.5 + 0.5 * lut[int(plfo) & _LUT_MASK]
		plfo += lfo_step
		lp += (white - lp) * (0.24 + 0.16 * swirl)
		bp = 0.84 * (bp + lp - prev_lp)
		prev_lp = lp
		if (rng & 127) == 0:
			bub_env = 0.38
			bub_step = 150.0 + float((rng >> 10) & 63) * 3.1
		bub_env *= 0.968
		bub_step *= 1.0016
		bub_phase += bub_step
		buf[i] = bp * 0.85 + lp * 0.35 + lut[int(bub_phase) & _LUT_MASK] * bub_env * 0.40
	_apply_circular_xfade(buf, n, xfade)
	return _pack_mono_4x(buf, n, true, 0.74)


## Waterfall rush: deep plunging roar + steady foamy high-mid cascade (mono for 3D).
static func _synth_waterfall() -> AudioStreamWAV:
	var n := 3308  # 0.60 s at 4x upsample -> 13,232 samples at 22050 Hz
	var xfade := 420
	var total := n + xfade
	var buf := PackedFloat32Array()
	buf.resize(total)
	var rng: int = 50581
	var roar := 0.0
	var spray := 0.0
	var prev_spray := 0.0
	var hp := 0.0
	var lut := _sin_lut
	var lfo_step := (2.0 * float(_LUT_SIZE)) / float(n)
	var plfo := 0.0
	for i in total:
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		roar = roar * 0.91 + white * 0.16
		spray += (white - spray) * 0.42
		hp = 0.82 * (hp + spray - prev_spray)
		prev_spray = spray
		var surge := 0.82 + 0.18 * lut[int(plfo) & _LUT_MASK]
		plfo += lfo_step
		buf[i] = (roar * 1.45 + hp * 0.55) * surge
	_apply_circular_xfade(buf, n, xfade)
	return _pack_mono_4x(buf, n, true, 0.78)


## Forest day bed: smooth sunlit foliage wind / leaf rustle (discrete songbird calls are
## triggered organically by AmbienceDirector via SFX_BIRD_CHIRP).
static func _synth_forest_day() -> AudioStreamWAV:
	var n := 3308  # 0.60 s at 4x upsample -> 13,232 samples at 22050 Hz
	var xfade := 420
	var total := n + xfade
	var buf := PackedFloat32Array()
	buf.resize(total)
	var rng: int = 60689
	var lp := 0.0
	var hp := 0.0
	var prev_lp := 0.0
	var lut := _sin_lut
	var lfo_step := float(_LUT_SIZE) / float(n)
	var plfo := 0.0
	for i in total:
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		lp += (white - lp) * 0.30
		hp = 0.88 * (hp + lp - prev_lp)
		prev_lp = lp
		var breeze := 0.72 + 0.28 * lut[int(plfo) & _LUT_MASK]
		plfo += lfo_step
		buf[i] = hp * 0.42 * breeze
	_apply_circular_xfade(buf, n, xfade)
	return _pack_mono_4x(buf, n, true, 0.65)


## Night bed: quiet evening air + soft rhythmic cricket trills.
static func _synth_night() -> AudioStreamWAV:
	var n := 4410  # 0.40 s at 2x upsample -> 8,820 samples at 22050 Hz (preserves 4 kHz crickets)
	var xfade := 512
	var total := n + xfade
	var buf := PackedFloat32Array()
	buf.resize(total)
	var rng: int = 70793
	var lp := 0.0
	var lut := _sin_lut
	var eff_rate := float(SAMPLE_RATE) * 0.5
	var c1_step := 3920.0 * float(_LUT_SIZE) / eff_rate
	var c2_step := 4186.0 * float(_LUT_SIZE) / eff_rate
	var pulse_step := 18.0 * float(_LUT_SIZE) / eff_rate
	var gate_step := (2.0 * float(_LUT_SIZE)) / float(n)
	var p1 := 0.0
	var p2 := 0.0
	var pp := 0.0
	var pg := 0.0
	for i in total:
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		lp += (white - lp) * 0.06
		var g1 := maxf(0.0, lut[int(pg) & _LUT_MASK] - 0.35) * 1.5
		var g2 := maxf(0.0, lut[int(pg + 760.0) & _LUT_MASK] - 0.45) * 1.4
		var pulse := 0.5 + 0.5 * lut[int(pp) & _LUT_MASK]
		var cricket := lut[int(p1) & _LUT_MASK] * g1 * 0.14 + lut[int(p2) & _LUT_MASK] * g2 * 0.10
		buf[i] = lp * 0.25 + cricket * pulse
		p1 += c1_step
		p2 += c2_step
		pp += pulse_step
		pg += gate_step
	_apply_circular_xfade(buf, n, xfade)
	return _pack_mono_2x(buf, n, true, 0.62)


## Cave / dungeon bed: dark cavernous air resonance (discrete stone water drips are
## triggered organically by AmbienceDirector via SFX_CAVE_DRIP).
static func _synth_cave() -> AudioStreamWAV:
	var n := 2205  # 0.80 s at 8x upsample -> 17,640 samples at 22050 Hz
	var xfade := 320
	var total := n + xfade
	var buf := PackedFloat32Array()
	buf.resize(total)
	var rng: int = 80897
	var drone := 0.0
	var air := 0.0
	var lut := _sin_lut
	var eff_rate := float(SAMPLE_RATE) * 0.125
	var hum_step := 73.42 * float(_LUT_SIZE) / eff_rate
	var ph := 0.0
	for i in total:
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		drone = drone * 0.955 + white * 0.085
		air += (white - air) * 0.15
		buf[i] = drone * 1.15 + air * 0.18 + lut[int(ph) & _LUT_MASK] * 0.06
		ph += hum_step
	_apply_circular_xfade(buf, n, xfade)
	return _pack_mono_8x(buf, n, true, 0.68)


## Indoor warm hearth / tavern murmur: cozy room resonance + soft wood crackle.
static func _synth_hearth() -> AudioStreamWAV:
	var n := 3308  # 0.60 s at 4x upsample -> 13,232 samples at 22050 Hz
	var xfade := 420
	var total := n + xfade
	var buf := PackedFloat32Array()
	buf.resize(total)
	var rng: int = 90917
	var room := 0.0
	var warmth := 0.0
	var crackle := 0.0
	var lut := _sin_lut
	var lfo_step := (2.0 * float(_LUT_SIZE)) / float(n)
	var plfo := 0.0
	for i in total:
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		room = room * 0.92 + white * 0.14
		warmth += (white - warmth) * 0.14
		if (rng & 255) == 0:
			crackle = 0.45 + 0.40 * (float((rng >> 10) & 127) / 127.0)
		crackle *= 0.82
		var murmur := 0.75 + 0.25 * lut[int(plfo) & _LUT_MASK]
		plfo += lfo_step
		buf[i] = room * 1.15 * murmur + warmth * 0.35 + white * crackle * 0.55
	_apply_circular_xfade(buf, n, xfade)
	return _pack_mono_4x(buf, n, true, 0.68)


# ============================================================================
# One-Shot SFX (Thunder, Footsteps, Token Combat / Emote)
# ============================================================================


## Distant thunder roll: muffled crack decaying into rolling sub-bass rumble.
static func _synth_thunder() -> AudioStreamWAV:
	var n := 2205  # 0.80 s at 8x upsample -> 17,640 samples at 22050 Hz
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng: int = 112233
	var brown := 0.0
	var lp := 0.0
	var lut := _sin_lut
	var inv_n := 1.0 / float(n)
	for i in n:
		var t := float(i) * inv_n
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		brown = brown * 0.94 + white * 0.18
		lp += (white - lp) * 0.28
		var attack := minf(1.0, t * 28.0)
		var roll := 0.62 + 0.38 * lut[int(t * 5.0 * float(_LUT_SIZE)) & _LUT_MASK]
		var decay := exp(-t * 2.6) * (1.0 - t)
		var crack := exp(-t * 22.0) * lp * 0.95
		buf[i] = (brown * 1.8 * roll + crack) * attack * decay
	_fade_ends(buf, 24, 110)
	return _pack_mono_8x(buf, n, false, 0.80)


## Distant songbird one-shot: two gentle pentatonic sine-glide chirps (organic forest accent).
static func _synth_bird_chirp() -> AudioStreamWAV:
	var n := 1324  # 0.24 s at 4x upsample -> 5,296 samples at 22050 Hz
	var buf := PackedFloat32Array()
	buf.resize(n)
	var eff_rate := float(SAMPLE_RATE) * 0.25
	_add_bird_chirp(buf, 60, 460, 1568.0, 2093.0, 0.75, eff_rate)
	_add_bird_chirp(buf, 680, 480, 1975.5, 1568.0, 0.62, eff_rate)
	_fade_ends(buf, 30, 120)
	return _pack_mono_4x(buf, n, false, 0.68)


## Echoing stone cavern water drip one-shot (organic cave/dungeon accent).
static func _synth_cave_drip() -> AudioStreamWAV:
	var n := 1544  # 0.28 s at 4x upsample -> 6,176 samples at 22050 Hz
	var buf := PackedFloat32Array()
	buf.resize(n)
	var eff_rate := float(SAMPLE_RATE) * 0.25
	_add_water_drip(buf, 40, 280, 620.0, 1240.0, 0.85, eff_rate)
	_add_water_drip(buf, 640, 280, 620.0, 1240.0, 0.34, eff_rate)
	_fade_ends(buf, 20, 160)
	return _pack_mono_4x(buf, n, false, 0.70)


## Footstep on grass / earth: soft muffled turf thump + brief leafy brush.
static func _synth_footstep_grass() -> AudioStreamWAV:
	var n := 1102  # 0.10 s at 2x upsample -> 2,204 samples at 22050 Hz
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng: int = 221101
	var lp := 0.0
	var hp := 0.0
	var prev_lp := 0.0
	var lut := _sin_lut
	var phase := 0.0
	var inv_n := 1.0 / float(n)
	var rate_scale := float(_LUT_SIZE) / (float(SAMPLE_RATE) * 0.5)
	for i in n:
		var t := float(i) * inv_n
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		lp += (white - lp) * 0.36
		hp = 0.78 * (hp + lp - prev_lp)
		prev_lp = lp
		phase += (120.0 - 55.0 * t) * rate_scale
		var thump := lut[int(phase) & _LUT_MASK] * exp(-t * 9.5) * 0.55
		var brush := hp * exp(-t * 5.5) * 0.65
		buf[i] = (thump + brush) * minf(1.0, t * 24.0)
	_fade_ends(buf, 20, 80)
	return _pack_mono_2x(buf, n, false, 0.72)


## Footstep on stone / cobblestone: crisp muted heel tap + short rock transient.
static func _synth_footstep_stone() -> AudioStreamWAV:
	var n := 1000  # 0.09 s at 2x upsample -> 2,000 samples at 22050 Hz
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng: int = 221107
	var lp := 0.0
	var hp := 0.0
	var prev_lp := 0.0
	var lut := _sin_lut
	var p1 := 0.0
	var p2 := 0.0
	var inv_n := 1.0 / float(n)
	var rate_scale := float(_LUT_SIZE) / (float(SAMPLE_RATE) * 0.5)
	var s2 := 890.0 * rate_scale
	for i in n:
		var t := float(i) * inv_n
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		lp += (white - lp) * 0.62
		hp = 0.70 * (hp + lp - prev_lp)
		prev_lp = lp
		p1 += (380.0 - 160.0 * t) * rate_scale
		p2 += s2
		var tap := (
			lut[int(p1) & _LUT_MASK] * exp(-t * 16.0) * 0.62
			+ lut[int(p2) & _LUT_MASK] * exp(-t * 28.0) * 0.30
		)
		var grit := hp * exp(-t * 14.0) * 0.55
		buf[i] = (tap + grit) * minf(1.0, t * 48.0)
	_fade_ends(buf, 12, 75)
	return _pack_mono_2x(buf, n, false, 0.74)


## Footstep on wood / plank bridge: warm hollow wooden body knock.
static func _synth_footstep_wood() -> AudioStreamWAV:
	var n := 1200  # 0.11 s at 2x upsample -> 2,400 samples at 22050 Hz
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng: int = 221113
	var lp := 0.0
	var lut := _sin_lut
	var p1 := 0.0
	var p2 := 0.0
	var inv_n := 1.0 / float(n)
	var rate_scale := float(_LUT_SIZE) / (float(SAMPLE_RATE) * 0.5)
	for i in n:
		var t := float(i) * inv_n
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		lp += (white - lp) * 0.42
		p1 += (185.0 - 45.0 * t) * rate_scale
		p2 += (390.0 - 60.0 * t) * rate_scale
		var body := (
			lut[int(p1) & _LUT_MASK] * exp(-t * 10.5) * 0.75
			+ lut[int(p2) & _LUT_MASK] * exp(-t * 16.5) * 0.35
		)
		buf[i] = (body + lp * exp(-t * 18.0) * 0.28) * minf(1.0, t * 40.0)
	_fade_ends(buf, 14, 85)
	return _pack_mono_2x(buf, n, false, 0.75)


## Footstep wading in shallow water: watery splash burst + upward bubble chirp.
static func _synth_footstep_water() -> AudioStreamWAV:
	var n := 1600  # 0.145 s at 2x upsample -> 3,200 samples at 22050 Hz
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng: int = 221119
	var lp := 0.0
	var hp := 0.0
	var prev_lp := 0.0
	var lut := _sin_lut
	var p := 0.0
	var inv_n := 1.0 / float(n)
	var rate_scale := float(_LUT_SIZE) / (float(SAMPLE_RATE) * 0.5)
	for i in n:
		var t := float(i) * inv_n
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		lp += (white - lp) * (0.48 - 0.18 * t)
		hp = 0.80 * (hp + lp - prev_lp)
		prev_lp = lp
		p += (320.0 + 520.0 * t) * rate_scale
		var chirp := lut[int(p) & _LUT_MASK] * exp(-t * 8.5) * 0.35
		var splash := hp * exp(-t * 5.0) * 0.85
		buf[i] = (splash + chirp) * minf(1.0, t * 24.0)
	_fade_ends(buf, 20, 110)
	return _pack_mono_2x(buf, n, false, 0.76)


## Token damage01 SFX: crisp low wooden-miniature impact thud + muffled crunch.
static func _synth_token_damage() -> AudioStreamWAV:
	var n := 1100  # 0.20 s at 4x upsample -> 4,400 samples at 22050 Hz
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng: int = 331101
	var lp := 0.0
	var lut := _sin_lut
	var inv_n := 1.0 / float(n)
	var rate_scale := float(_LUT_SIZE) / (float(SAMPLE_RATE) * 0.25)
	var p1 := 0.0
	var p2 := 0.0
	for i in n:
		var t := float(i) * inv_n
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		lp += (white - lp) * 0.48
		p1 += (175.0 - 95.0 * t) * rate_scale
		p2 += (320.0 - 110.0 * t) * rate_scale
		var impact := (
			lut[int(p1) & _LUT_MASK] * exp(-t * 7.5) * 0.85
			+ lut[int(p2) & _LUT_MASK] * exp(-t * 14.0) * 0.35
		)
		var grit := lp * exp(-t * 11.0) * 0.55
		buf[i] = (impact + grit) * minf(1.0, t * 45.0)
	_fade_ends(buf, 12, 100)
	return _pack_mono_4x(buf, n, false, 0.78)


## Token down01 SFX: heavy descending muted collapse with subtle double bounce.
static func _synth_token_down() -> AudioStreamWAV:
	var n := 1764  # 0.32 s at 4x upsample -> 7,056 samples at 22050 Hz
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng: int = 331109
	var lp := 0.0
	var lut := _sin_lut
	var inv_n := 1.0 / float(n)
	var rate_scale := float(_LUT_SIZE) / (float(SAMPLE_RATE) * 0.25)
	var p1 := 0.0
	var p2 := 0.0
	for i in n:
		var t := float(i) * inv_n
		rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
		var white := float(rng) * _INV_RNG - 1.0
		lp += (white - lp) * 0.34
		p1 += (145.0 - 78.0 * t) * rate_scale
		p2 += (230.0 - 95.0 * t) * rate_scale
		var main_fall := exp(-t * 5.0)
		var bounce := exp(-absf(t - 0.52) * 24.0) * 0.42
		var thud := (
			lut[int(p1) & _LUT_MASK] * (main_fall + bounce) * 0.80
			+ lut[int(p2) & _LUT_MASK] * main_fall * 0.28
		)
		buf[i] = (thud + lp * (main_fall * 0.35 + bounce * 0.45)) * minf(1.0, t * 32.0)
	_fade_ends(buf, 16, 140)
	return _pack_mono_4x(buf, n, false, 0.78)


## Token emote01 SFX: warm consonant C-major pentatonic harmonic shimmer flourish.
static func _synth_token_emote() -> AudioStreamWAV:
	var n := 1984  # 0.36 s at 4x upsample -> 7,936 samples at 22050 Hz
	var buf := PackedFloat32Array()
	buf.resize(n)
	var lut := _sin_lut
	var inv_n := 1.0 / float(n)
	var rate_scale := float(_LUT_SIZE) / (float(SAMPLE_RATE) * 0.25)
	var s1 := 523.25 * rate_scale  # C5
	var s2 := 659.25 * rate_scale  # E5
	var s3 := 783.99 * rate_scale  # G5
	var p1 := 0.0
	var p2 := 0.0
	var p3 := 0.0
	for i in n:
		var t := float(i) * inv_n
		var env := minf(1.0, t * 14.0) * exp(-t * 4.4)
		var shimmer := (
			lut[int(p1) & _LUT_MASK] * 0.50
			+ lut[int(p2) & _LUT_MASK] * 0.35
			+ lut[int(p3) & _LUT_MASK] * 0.25 * exp(-t * 2.5)
		)
		buf[i] = shimmer * env
		p1 += s1
		p2 += s2
		p3 += s3
	_fade_ends(buf, 26, 160)
	return _pack_mono_4x(buf, n, false, 0.72)


# ============================================================================
# Generative Ambient Tabletop Music (BUS_MUSIC)
# ============================================================================


## Synthesizes a lush, seamless looping stereo modal pad/drone with exact loop-integer
## harmonic frequencies (all partials <= 370 Hz; 8x linear interpolation from 2756 Hz to
## 22050 Hz keeps Nyquist 4x above the top partial with natural analog warmth).
static func _synth_music_pad(
	root_hz: float, r1: float, r2: float, r3: float, breath_depth: float, seed_val: int
) -> AudioStreamWAV:
	var n := 2205  # 0.80 s at 8x upsample -> 17,640 stereo frames at 22050 Hz
	var dur_s := float(n * 8) / float(SAMPLE_RATE)
	var lut_per_n := float(_LUT_SIZE) / float(n)
	var s0 := maxf(1.0, roundf(root_hz * dur_s)) * lut_per_n
	var s1 := maxf(1.0, roundf(root_hz * r1 * dur_s)) * lut_per_n
	var s2 := maxf(1.0, roundf(root_hz * r2 * dur_s)) * lut_per_n
	var s3 := maxf(1.0, roundf(root_hz * r3 * dur_s)) * lut_per_n
	var rng: int = seed_val * 65537 + 17
	var p0 := float(rng & _LUT_MASK)
	rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
	var p1 := float(rng & _LUT_MASK)
	rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
	var p2 := float(rng & _LUT_MASK)
	rng = (rng * 1664525 + 1013904223) & 0x7FFFFFFF
	var p3 := float(rng & _LUT_MASK)
	var lut := _sin_lut
	var lfo_step := lut_per_n
	var plfo := 0.0
	var b_base := 1.0 - breath_depth * 0.5
	var b_half := breath_depth * 0.5
	var amp := 30000.0
	var v0_0 := lut[int(p0) & _LUT_MASK] * 0.38
	var v1_0 := lut[int(p1) & _LUT_MASK] * 0.26
	var v2_0 := lut[int(p2) & _LUT_MASK] * 0.20
	var v3_0 := lut[int(p3) & _LUT_MASK] * 0.16
	var first_l := (v0_0 * 0.5 + v1_0 * 0.72 + v2_0 * 0.28 + v3_0 * 0.68) * b_base * amp
	var first_r := (v0_0 * 0.5 + v1_0 * 0.28 + v2_0 * 0.72 + v3_0 * 0.32) * b_base * amp
	var words := PackedInt32Array()
	words.resize(n * 8)
	var prev_l := first_l
	var prev_r := first_r
	var idx := 0
	for i in n:
		p0 += s0
		p1 += s1
		p2 += s2
		p3 += s3
		plfo += lfo_step
		var cur_l := first_l
		var cur_r := first_r
		if i < n - 1:
			var breath := b_base + b_half * lut[int(plfo) & _LUT_MASK]
			var v0 := lut[int(p0) & _LUT_MASK] * 0.38
			var v1 := lut[int(p1) & _LUT_MASK] * 0.26
			var v2 := lut[int(p2) & _LUT_MASK] * 0.20
			var v3 := lut[int(p3) & _LUT_MASK] * 0.16
			var gain := breath * amp
			cur_l = (v0 * 0.5 + v1 * 0.72 + v2 * 0.28 + v3 * 0.68) * gain
			cur_r = (v0 * 0.5 + v1 * 0.28 + v2 * 0.72 + v3 * 0.32) * gain
		var dl := (cur_l - prev_l) * 0.125
		var dr := (cur_r - prev_r) * 0.125
		var al := prev_l
		var ar := prev_r
		words[idx] = (int(al) & 0xFFFF) | ((int(ar) & 0xFFFF) << 16)
		al += dl
		ar += dr
		words[idx + 1] = (int(al) & 0xFFFF) | ((int(ar) & 0xFFFF) << 16)
		al += dl
		ar += dr
		words[idx + 2] = (int(al) & 0xFFFF) | ((int(ar) & 0xFFFF) << 16)
		al += dl
		ar += dr
		words[idx + 3] = (int(al) & 0xFFFF) | ((int(ar) & 0xFFFF) << 16)
		al += dl
		ar += dr
		words[idx + 4] = (int(al) & 0xFFFF) | ((int(ar) & 0xFFFF) << 16)
		al += dl
		ar += dr
		words[idx + 5] = (int(al) & 0xFFFF) | ((int(ar) & 0xFFFF) << 16)
		al += dl
		ar += dr
		words[idx + 6] = (int(al) & 0xFFFF) | ((int(ar) & 0xFFFF) << 16)
		al += dl
		ar += dr
		words[idx + 7] = (int(al) & 0xFFFF) | ((int(ar) & 0xFFFF) << 16)
		prev_l = cur_l
		prev_r = cur_r
		idx += 8
	return _build_wav(words.to_byte_array(), n * 8, true, true)


## Warm harp-like plucked modal note at C4 (261.63 Hz) pitch-shifted by `AudioManager` along
## `music_scale_ratios(mood)` to create slow, ever-evolving generative music accents.
static func _synth_music_pluck() -> AudioStreamWAV:
	var n := 2756  # 0.50 s at 4x upsample -> 11,024 samples at 22050 Hz
	var buf := PackedFloat32Array()
	buf.resize(n)
	var lut := _sin_lut
	var inv_n := 1.0 / float(n)
	var rate_scale := float(_LUT_SIZE) / (float(SAMPLE_RATE) * 0.25)
	var s1 := 261.6256 * rate_scale
	var s2 := 523.2511 * rate_scale
	var s3 := 784.8767 * rate_scale
	var p1 := 0.0
	var p2 := 0.0
	var p3 := 0.0
	for i in n:
		var t := float(i) * inv_n
		var attack := minf(1.0, t * 42.0)
		var e1 := exp(-t * 4.2)
		var e2 := exp(-t * 7.8)
		var e3 := exp(-t * 13.0)
		buf[i] = (
			attack
			* (
				lut[int(p1) & _LUT_MASK] * e1 * 0.62
				+ lut[int(p2) & _LUT_MASK] * e2 * 0.28
				+ lut[int(p3) & _LUT_MASK] * e3 * 0.14
			)
		)
		p1 += s1
		p2 += s2
		p3 += s3
	_fade_ends(buf, 20, 210)
	return _pack_mono_4x(buf, n, false, 0.70)


# ============================================================================
# Synthesis Primitives & PackedInt32Array PCM16 Packing
# ============================================================================


static func _add_bird_chirp(
	buf: PackedFloat32Array,
	start: int,
	length: int,
	f_start: float,
	f_end: float,
	amp: float,
	eff_rate: float
) -> void:
	var total := buf.size()
	if start < 0 or start + length >= total:
		return
	var lut := _sin_lut
	var rate_scale := float(_LUT_SIZE) / eff_rate
	var inv_len := 1.0 / float(length)
	var phase := 0.0
	for k in length:
		var t := float(k) * inv_len
		phase += lerpf(f_start, f_end, t) * rate_scale
		var env := sin(t * PI)
		buf[start + k] += lut[int(phase) & _LUT_MASK] * env * env * amp


static func _add_water_drip(
	buf: PackedFloat32Array,
	start: int,
	length: int,
	f_start: float,
	f_end: float,
	amp: float,
	eff_rate: float
) -> void:
	var total := buf.size()
	if start < 0 or start + length >= total:
		return
	var lut := _sin_lut
	var rate_scale := float(_LUT_SIZE) / eff_rate
	var inv_len := 1.0 / float(length)
	var phase := 0.0
	for k in length:
		var t := float(k) * inv_len
		phase += lerpf(f_start, f_end, t * t) * rate_scale
		var env := minf(1.0, t * 18.0) * exp(-t * 6.0)
		buf[start + k] += lut[int(phase) & _LUT_MASK] * env * amp


## Equal-power circular crossfade: splices `[n .. n + xfade)` onto `[0 .. xfade)` so that
## `buf[0] == buf[n]` (exact continuation of `buf[n - 1]`) with constant perceived loudness.
static func _apply_circular_xfade(buf: PackedFloat32Array, n: int, xfade: int) -> void:
	var inv := (PI * 0.5) / float(maxi(xfade, 1))
	for k in xfade:
		var angle := float(k) * inv
		buf[k] = buf[k] * sin(angle) + buf[n + k] * cos(angle)


static func _fade_ends(buf: PackedFloat32Array, fade_in: int, fade_out: int) -> void:
	var n := buf.size()
	var fi := mini(fade_in, n)
	var inv_fi := 1.0 / float(maxi(fi, 1))
	for i in fi:
		buf[i] *= float(i) * inv_fi
	var fo := mini(fade_out, n)
	var inv_fo := 1.0 / float(maxi(fo, 1))
	for i in fo:
		buf[n - 1 - i] *= float(i) * inv_fo


## Computes `(mean, gain)` over `0..n` in a single pass so DC removal and normalization need no
## extra scan over the buffer.
static func _dc_and_gain(src: PackedFloat32Array, n: int, target_peak: float) -> Vector2:
	if n <= 0:
		return Vector2(0.0, 1.0)
	var sum := 0.0
	var lo := src[0]
	var hi := src[0]
	for i in n:
		var v := src[i]
		sum += v
		if v < lo:
			lo = v
		if v > hi:
			hi = v
	var mean := sum / float(n)
	var peak := maxf(maxf(hi - mean, mean - lo), 1e-6)
	return Vector2(mean, (minf(target_peak, 0.90) * _PCM_SCALE) / peak)


static func _center_oneshot(src: PackedFloat32Array, n: int) -> void:
	if n <= 0:
		return
	var sum := 0.0
	for i in n:
		sum += src[i]
	var mean := sum / float(n)
	for i in n:
		src[i] -= mean
	_fade_ends(src, mini(16, n), mini(32, n))


## Packs `n` mono samples with 2x linear upsampling into `n` int32 pairs -> PCM16 `AudioStreamWAV`.
static func _pack_mono_2x(
	src: PackedFloat32Array, n: int, loop: bool, target_peak: float
) -> AudioStreamWAV:
	var mean := 0.0
	if not loop:
		_center_oneshot(src, n)
	var mg := _dc_and_gain(src, n, target_peak)
	if loop:
		mean = mg.x
	var gain := mg.y
	var words := PackedInt32Array()
	words.resize(n)
	for i in n:
		var a := (src[i] - mean) * gain
		var next_i := (i + 1) if i + 1 < n else (0 if loop else n - 1)
		var b := (src[next_i] - mean) * gain
		words[i] = (int(a) & 0xFFFF) | ((int((a + b) * 0.5) & 0xFFFF) << 16)
	return _build_wav(words.to_byte_array(), n * 2, false, loop)


## Packs `n` mono samples with 4x linear upsampling into `2 * n` int32 pairs -> PCM16 WAV.
static func _pack_mono_4x(
	src: PackedFloat32Array, n: int, loop: bool, target_peak: float
) -> AudioStreamWAV:
	var mean := 0.0
	if not loop:
		_center_oneshot(src, n)
	var mg := _dc_and_gain(src, n, target_peak)
	if loop:
		mean = mg.x
	var gain := mg.y
	var words := PackedInt32Array()
	words.resize(n * 2)
	for i in n:
		var a := (src[i] - mean) * gain
		var next_i := (i + 1) if i + 1 < n else (0 if loop else n - 1)
		var d := ((src[next_i] - mean) * gain - a) * 0.25
		var wi := i << 1
		words[wi] = (int(a) & 0xFFFF) | ((int(a + d) & 0xFFFF) << 16)
		words[wi + 1] = (int(a + d * 2.0) & 0xFFFF) | ((int(a + d * 3.0) & 0xFFFF) << 16)
	return _build_wav(words.to_byte_array(), n * 4, false, loop)


## Packs `n` mono samples with 8x linear upsampling into `4 * n` int32 pairs -> PCM16 WAV.
static func _pack_mono_8x(
	src: PackedFloat32Array, n: int, loop: bool, target_peak: float
) -> AudioStreamWAV:
	var mean := 0.0
	if not loop:
		_center_oneshot(src, n)
	var mg := _dc_and_gain(src, n, target_peak)
	if loop:
		mean = mg.x
	var gain := mg.y
	var words := PackedInt32Array()
	words.resize(n * 4)
	for i in n:
		var a := (src[i] - mean) * gain
		var next_i := (i + 1) if i + 1 < n else (0 if loop else n - 1)
		var d := ((src[next_i] - mean) * gain - a) * 0.125
		var wi := i << 2
		var v := a
		var s0 := int(v)
		v += d
		words[wi] = (s0 & 0xFFFF) | ((int(v) & 0xFFFF) << 16)
		v += d
		var s2 := int(v)
		v += d
		words[wi + 1] = (s2 & 0xFFFF) | ((int(v) & 0xFFFF) << 16)
		v += d
		var s4 := int(v)
		v += d
		words[wi + 2] = (s4 & 0xFFFF) | ((int(v) & 0xFFFF) << 16)
		v += d
		var s6 := int(v)
		v += d
		words[wi + 3] = (s6 & 0xFFFF) | ((int(v) & 0xFFFF) << 16)
	return _build_wav(words.to_byte_array(), n * 8, false, loop)


static func _build_wav(
	bytes: PackedByteArray, frames: int, stereo: bool, loop: bool
) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = stereo
	wav.data = bytes
	if loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = frames
	else:
		wav.loop_mode = AudioStreamWAV.LOOP_DISABLED
	return wav
