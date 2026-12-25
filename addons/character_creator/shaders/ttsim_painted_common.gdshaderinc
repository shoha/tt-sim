// Shared matte gouache painterly helpers for MPFB2 characters inside tt-sim's Painted Look.
// Couples skin, hair, garments, armor (painted NMM), and plinths directly to PainterScene's live
// Season/Mood globals, inline PainterAir aerial haze, interior fire pools, and GM-hidden Bayer
// dither while preserving per-instance overrides for isolated Character Creator / Thumbnail stages.

#ifndef TTSIM_PAINTED_COMMON_INC
#define TTSIM_PAINTED_COMMON_INC

#include "res://painter/shaders/painter_noise.gdshaderinc"
#include "res://painter/shaders/painter_air.gdshaderinc"
#include "res://painter/shaders/light_pool.gdshaderinc"

// Published by LevelEnvironmentManager (sRGB-encoded ambient_light_color * ambient_light_energy).
global uniform vec3 figure_ambient;
// Viewport pixel height over 1080p for resolution-consistent Bayer dither cells.
global uniform float world_px_scale;
// Published by PainterScene.take() from the active sheet mood at the current sun elevation:
//   painted_token_shade: rgb = linear shade hue target, a = shade pull strength (0..1)
//   painted_token_lit:   rgb = linear sunlit key hue tint, a = sunlit lift strength (0..1)
//   painted_token_tone:  x = shade floor, y = key_lit (blue-hour fade), z = cast shadow scale, w = active
global uniform vec4 painted_token_shade;
global uniform vec4 painted_token_lit;
global uniform vec4 painted_token_tone;

// Per-instance GM-hidden Bayer dither (0.0 opaque .. 0.5 GM-hidden .. 1.0 invisible).
instance uniform float hidden_fade = 0.0;
// Per-instance ambient override for Creator Preview / Thumbnails:
// rgb = ambient color * energy, a = override blend weight (0.0 = board globals, 1.0 = isolated preview).
instance uniform vec4 ambient_override = vec4(0.0);
// Per-instance matte gouache mood overrides used when ambient_override.a >= 0.5 (Creator / Thumbnails).
instance uniform vec4 mood_shade_override = vec4(0.32, 0.36, 0.72, 0.48);
instance uniform vec4 mood_lit_override = vec4(1.06, 1.00, 0.84, 0.22);
instance uniform float mood_shade_floor_override = 0.48;

const vec3 TTSIM_LUMA = vec3(0.2126, 0.7152, 0.0722);

// Token light-pool constants kept for eye_living.gdshader & eye_tearline.gdshader compatibility.
const float TTSIM_POOL_DIM = 0.28;
const float TTSIM_POOL_DIM_COOL = 0.34;
const vec2 TTSIM_POOL_DIM_UP = vec2(0.80, 1.15);
const float TTSIM_POOL_LIT = 1.02;
const float TTSIM_POOL_LIT_WARM = 0.30;
const float TTSIM_POOL_FAR = 0.96;
const float TTSIM_POOL_FAR_COOL = 0.58;
const float TTSIM_POOL_FAR_SINK = 0.46;
const float TTSIM_POOL_SRC_UP = 0.75;
const vec2 TTSIM_POOL_TERM = vec2(-0.40, -0.06);
const vec2 TTSIM_POOL_REACH = vec2(0.10, 0.42);
const float TTSIM_POOL_RIM_POWER = 3.0;
const float TTSIM_POOL_RIM = 0.95;
const float TTSIM_POOL_RIM_KEEP = 0.22;

// 4x4 ordered Bayer threshold matching shaders/avatar_figure.gdshaderinc.
float ttsim_bayer4(vec2 p) {
	p /= max(1.0, floor(world_px_scale + 0.5));
	ivec2 q = ivec2(mod(p, 4.0));
	int i = q.x + q.y * 4;
	int m[16] = int[](0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5);
	return (float(m[i]) + 0.5) / 16.0;
}

bool ttsim_is_hidden_discard(vec2 frag_xy) {
	return hidden_fade > 0.0 && ttsim_bayer4(frag_xy) < hidden_fade;
}

// True when rendering in an isolated preview stage (Character Creator / AvatarThumbnails).
bool ttsim_is_preview_stage() {
	return ambient_override.a >= 0.5;
}

// Effective scene ambient (blending figure_ambient -> ambient_override.rgb by ambient_override.a).
vec3 ttsim_effective_ambient() {
	float w = clamp(ambient_override.a, 0.0, 1.0);
	return max(mix(figure_ambient, ambient_override.rgb, w), vec3(1e-4));
}

// True when enclosed room light pools apply to this instance (mode 1, suppressed in previews).
bool ttsim_use_light_pool() {
	return lp_is_enclosed() && !ttsim_is_preview_stage();
}

// True when open-sky dusk/night additive light pools apply (mode 2, suppressed in previews).
bool ttsim_use_outdoor_light_pool() {
	return lp_is_outdoor() && !ttsim_is_preview_stage();
}

// Active Season/Mood shade tint (rgb = linear target hue, a = pull strength).
vec4 ttsim_mood_shade() {
	return ttsim_is_preview_stage() ? mood_shade_override : painted_token_shade;
}

// Active Season/Mood lit tint (rgb = linear key hue tint, a = sunlit lift strength).
vec4 ttsim_mood_lit() {
	return ttsim_is_preview_stage() ? mood_lit_override : painted_token_lit;
}

// Active shadow lightness floor in [0.25, 0.85].
float ttsim_mood_shade_floor() {
	float v = ttsim_is_preview_stage() ? mood_shade_floor_override : painted_token_tone.x;
	return clamp(v, 0.25, 0.85);
}

// Active key lit amount (1.0 day/night, fades smoothly through 0.0 during blue hour).
float ttsim_mood_key_lit() {
	return ttsim_is_preview_stage() ? 1.0 : clamp(painted_token_tone.y, 0.0, 1.0);
}

// Active cast-shadow scale (0.0 in shadowless editing mood, 1.0 in standard outdoor moods).
float ttsim_mood_cast_scale() {
	return ttsim_is_preview_stage() ? 1.0 : clamp(painted_token_tone.z, 0.0, 1.0);
}

// Soft ambient hue + level tint kept for eye_living.gdshader & eye_tearline.gdshader.
vec3 ttsim_ambient_tint() {
	vec3 a = ttsim_effective_ambient();
	float lum = max(dot(a, TTSIM_LUMA), 1e-4);
	vec3 hue = a / lum;
	float level = clamp(lum / 0.42, 0.24, 1.15);
	return mix(vec3(1.0), hue, 0.35) * mix(1.0, level, 0.72);
}

// Hue-preserving albedo saturation + soft luminance knee keeping gouache rich under Linear tonemap.
vec3 ttsim_albedo_knee(vec3 c, float sat, float knee) {
	float lum = dot(c, TTSIM_LUMA);
	vec3 col = max(mix(vec3(lum), c, sat), vec3(0.0));
	float l = max(dot(col, TTSIM_LUMA), 1e-4);
	float kneed = l <= knee ? l : knee + (1.0 - knee) * (1.0 - exp(-(l - knee) / (1.0 - knee)));
	return col * (kneed / l);
}

// Builds a PainterTones-style 3-step matte gouache ramp (shade, mid, lit) from base_col
// coupled to the live Season/Mood shade & lit hues.
// face_protect in [0, 1] raises the shadow floor on faces so hat brims and Dusk shadows never
// swallow facial readability.
void ttsim_gouache_ramp(
	vec3 base_col,
	float brush_dab,
	float fold_dark,
	float face_protect,
	out vec3 out_shd,
	out vec3 out_mid,
	out vec3 out_lit
) {
	vec4 shade_tint = ttsim_mood_shade();
	vec4 lit_tint = ttsim_mood_lit();
	float shade_floor = ttsim_mood_shade_floor();

	vec3 mid = base_col * mix(0.94, 1.07, brush_dab);
	float lum = max(dot(mid, TTSIM_LUMA), 0.02);

	float shd_depth = mix(shade_floor, mix(shade_floor, 0.78, 0.72), face_protect);
	vec3 raw_shd = mid * shd_depth;
	vec3 shd_target = shade_tint.rgb * (lum * shd_depth * 1.38);
	float pull = shade_tint.a * mix(1.0, 0.45, face_protect);
	vec3 shd = mix(raw_shd, shd_target, clamp(pull, 0.0, 0.78));

	float lift = lit_tint.a;
	vec3 lit = mix(
		mid * (1.08 + lift * 0.42),
		mid * lit_tint.rgb * 1.18 + vec3(0.03) * lift,
		0.62
	);
	lit = ttsim_albedo_knee(lit, 1.03, 0.84);

	vec3 deep_ink = shd * 0.52;
	float fd = clamp(fold_dark, 0.0, 0.85);
	out_shd = mix(shd, deep_ink, fd);
	out_mid = mix(mid, shd * 0.76, fd);
	out_lit = mix(lit, mid * 0.88, clamp(fold_dark * 0.85, 0.0, 0.85));
}

// Warm hemoglobin 3-step matte gouache ramp for skin & faces:
// replaces cold blue-violet shadow pull with warm subsurface hemoglobin shading while preserving
// live PR #16 Season/Mood globals, lifting shadow floors on deep complexions (#6b412a), and
// shifting cool/fantasy sage complexions (#9bb4a0) cleanly toward warm olive instead of mud.
void ttsim_skin_gouache_ramp(
	vec3 base_col,
	float brush_dab,
	float face_protect,
	float face_shade_lift,
	float warm_mix,
	out vec3 out_shd,
	out vec3 out_mid,
	out vec3 out_lit
) {
	vec4 shade_tint = ttsim_mood_shade();
	vec4 lit_tint = ttsim_mood_lit();
	float shade_floor = ttsim_mood_shade_floor();

	vec3 mid = base_col * mix(0.965, 1.045, brush_dab);
	float lum = max(dot(mid, TTSIM_LUMA), 0.02);

	float deep_boost = smoothstep(0.22, 0.05, lum) * 0.10;
	float face_floor = mix(shade_floor, clamp(0.76 + deep_boost, 0.0, 0.86), face_shade_lift);
	float shd_depth = mix(shade_floor, face_floor, face_protect);
	vec3 raw_shd = mid * shd_depth;

	float cool_sage = clamp((mid.g - mid.r) * 3.8, 0.0, 1.0);
	vec3 hemo_mult = mix(vec3(0.94, 0.69, 0.62), vec3(0.88, 0.82, 0.72), cool_sage);
	vec3 warm_shift = mid * hemo_mult * (shd_depth * 1.17);

	vec3 mood_shd = shade_tint.rgb * (lum * shd_depth * 1.28);
	float mood_pull = shade_tint.a * mix(0.48, 0.18, face_protect);

	vec3 shd = mix(raw_shd, warm_shift, clamp(warm_mix, 0.0, 0.88));
	shd = mix(shd, mood_shd, clamp(mood_pull, 0.0, 0.36));

	float lift = lit_tint.a;
	vec3 lit = mix(
		mid * (1.06 + lift * 0.32),
		mid * lit_tint.rgb * 1.13 + vec3(0.022) * lift,
		0.54
	);
	lit = ttsim_albedo_knee(lit, 1.03, 0.86);

	out_shd = shd;
	out_mid = mid;
	out_lit = lit;
}

// Evaluates the 3-step matte gouache ramp for the directional key light + cast shadow +
// interior light pools + inline PainterAir aerial haze (skipped in isolated preview stages).
vec3 ttsim_gouache_eval_directional(
	vec3 n_vs,
	vec3 l_vs,
	float atten,
	vec3 shd,
	vec3 mid,
	vec3 lit,
	float wob,
	vec2 band_edges,
	float band_soft,
	float cast_amount,
	vec3 world_pos,
	mat4 inv_view,
	mat4 proj
) {
	float ndl = dot(n_vs, l_vs) + (wob - 0.5) * 0.14;
	float cast_mask = 1.0 - smoothstep(0.42, 0.58, atten + (wob - 0.5) * 0.16);
	vec3 col = mix(shd, mid, smoothstep(band_edges.x - band_soft, band_edges.x + band_soft, ndl));
	col = mix(col, lit, smoothstep(band_edges.y - band_soft, band_edges.y + band_soft, ndl));
	col = mix(shd, col, ttsim_mood_key_lit());
	col = mix(col, shd, cast_mask * cast_amount * ttsim_mood_cast_scale());

	if (ttsim_use_light_pool()) {
		vec3 n_ws = normalize((inv_view * vec4(n_vs, 0.0)).xyz);
		col = lp_room(lp_read(world_pos, n_ws), col);
	} else if (ttsim_use_outdoor_light_pool()) {
		vec3 n_ws = normalize((inv_view * vec4(n_vs, 0.0)).xyz);
		vec4 olp = lp_read_turned(world_pos, n_ws);
		col = lp_outdoor_lift(col, olp, world_pos.xz, max(mid, vec3(0.08)), 0.90);
	}
	if (!ttsim_is_preview_stage()) {
		col = painter_air_apply(col, world_pos, inv_view, proj);
	}
	return col;
}

// Legacy 3-band helpers kept for eye_living.gdshader & eye_tearline.gdshader.
vec3 ttsim_band_weights(float t, vec2 band_edges, float band_soft) {
	float b1 = smoothstep(band_edges.x - band_soft, band_edges.x + band_soft, t);
	float b2 = smoothstep(band_edges.y - band_soft, band_edges.y + band_soft, t);
	return vec3(1.0 - b1, b1 * (1.0 - b2), b2);
}

vec3 ttsim_shade_tint(
	vec3 albedo,
	vec3 warm_shade,
	vec3 cool_shade,
	float strength,
	float sat_floor
) {
	float mx = max(albedo.r, max(albedo.g, albedo.b));
	float sat = (mx - min(albedo.r, min(albedo.g, albedo.b))) / max(mx, 1e-3);
	float warm = clamp((albedo.r - albedo.b) / max(mx, 0.05), -1.0, 1.0);
	vec3 hue = mix(cool_shade, warm_shade, smoothstep(-0.25, 0.35, warm));
	float lum = dot(albedo, TTSIM_LUMA);
	return hue * lum * strength * mix(sat_floor, 1.0, sat);
}

void ttsim_pool_lighting(
	vec3 wp,
	vec3 normal_vs,
	vec3 view_vs,
	mat4 inv_view,
	out vec3 out_diff,
	out vec3 out_spec,
	out vec3 out_src_dir_ws,
	out vec3 out_lit_col,
	out float out_reach,
	out float out_toward,
	out float out_facing
) {
	vec3 wn = normalize((inv_view * vec4(normal_vs, 0.0)).xyz);
	vec4 lp = lp_read(wp, vec3(0.0, 1.0, 0.0));
	vec3 pool = lp_lin(lp.a > 0.0 ? lp.rgb : vec3(1.0));
	vec3 indigo = lp_lin(light_pool_shade.rgb);
	vec3 cool = indigo / max(indigo.b, max(indigo.r, max(indigo.g, 1e-4)));
	float up = smoothstep(-0.3, 0.8, wn.y);
	vec3 dim = TTSIM_POOL_DIM * mix(TTSIM_POOL_DIM_UP.x, TTSIM_POOL_DIM_UP.y, up)
		* mix(vec3(1.0), cool, TTSIM_POOL_DIM_COOL);
	float reach = smoothstep(TTSIM_POOL_REACH.x, TTSIM_POOL_REACH.y, lp.a);
	vec2 dir = lp_source_dir(wp.xz);
	vec3 src_ws = normalize(vec3(dir.x, TTSIM_POOL_SRC_UP, dir.y));
	float facing = dot(wn, src_ws);
	float toward = smoothstep(TTSIM_POOL_TERM.x, TTSIM_POOL_TERM.y, facing);
	vec3 lit_e = TTSIM_POOL_LIT * mix(vec3(1.0), pool, TTSIM_POOL_LIT_WARM);
	vec3 far_e = dim * TTSIM_POOL_FAR * mix(vec3(1.0), cool, TTSIM_POOL_FAR_COOL);
	vec3 lit_col = lp_lin(lp_lit_of(lp.a > 0.0 ? lp.rgb : vec3(1.0)));

	out_diff = mix(mix(dim, far_e, reach), lit_e, toward * reach);
	float rim = pow(1.0 - clamp(dot(normal_vs, view_vs), 0.0, 1.0), TTSIM_POOL_RIM_POWER);
	out_spec = indigo * TTSIM_POOL_FAR_SINK * (1.0 - toward) * reach
		+ lit_col * TTSIM_POOL_RIM * rim * smoothstep(0.0, 0.4, facing) * reach;
	out_src_dir_ws = src_ws;
	out_lit_col = lit_col;
	out_reach = reach;
	out_toward = toward;
	out_facing = facing;
}

#endif
