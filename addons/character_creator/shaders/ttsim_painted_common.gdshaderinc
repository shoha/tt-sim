// Shared painterly harmonization helpers for MPFB2 characters inside tt-sim's Painted Look.
// Mirrors shaders/token_toon.gdshader, shaders/avatar_figure.gdshaderinc, and
// painter/shaders/light_pool.gdshaderinc so skin, eyes, hair, garments, and miniature plinths
// share one Linear-tonemap-safe 3-band lighting grammar, global figure_ambient + per-instance
// ambient_override, interior fire-pool response, and GM-hidden Bayer dither.

#ifndef TTSIM_PAINTED_COMMON_INC
#define TTSIM_PAINTED_COMMON_INC

#include "res://painter/shaders/light_pool.gdshaderinc"

// Published by LevelEnvironmentManager (sRGB-encoded ambient_light_color * ambient_light_energy).
global uniform vec3 figure_ambient;
// Viewport pixel height over 1080p for resolution-consistent Bayer dither cells.
global uniform float world_px_scale;

// Per-instance GM-hidden Bayer dither (0.0 opaque .. 0.5 GM-hidden .. 1.0 invisible).
instance uniform float hidden_fade = 0.0;
// Per-instance ambient override for Creator Preview / Thumbnails:
// rgb = ambient color * energy, a = override blend weight (0.0 = board figure_ambient, 1.0 = override).
instance uniform vec4 ambient_override = vec4(0.0);

const vec3 TTSIM_LUMA = vec3(0.2126, 0.7152, 0.0722);

// Token light-pool constants matching shaders/token_toon.gdshader (calibrated for character skin & metal).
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

// Effective scene ambient (blending figure_ambient -> ambient_override.rgb by ambient_override.a).
vec3 ttsim_effective_ambient() {
	float w = clamp(ambient_override.a, 0.0, 1.0);
	return max(mix(figure_ambient, ambient_override.rgb, w), vec3(1e-4));
}

// True when board light pools apply to this instance (suppressed in isolated preview stages
// where ambient_override.a >= 0.5 so an open tavern/dungeon never repaints Creator previews).
bool ttsim_use_light_pool() {
	return light_pool_on > 0.0 && ambient_override.a < 0.5;
}

// Soft ambient hue + level tint for unlit painterly rim/fill terms so miniatures track
// Summer, Dusk, and Enclosed moods without washing warm skin out to cold gray.
vec3 ttsim_ambient_tint() {
	vec3 a = ttsim_effective_ambient();
	float lum = max(dot(a, TTSIM_LUMA), 1e-4);
	vec3 hue = a / lum;
	float level = clamp(lum / 0.42, 0.24, 1.15);
	return mix(vec3(1.0), hue, 0.35) * mix(1.0, level, 0.72);
}

// Hue-preserving albedo saturation + soft luminance knee matching token_toon.gdshader so pale
// skin, silver hair, and bright cloth never clip to chalk white under PainterScene Linear tonemap.
vec3 ttsim_albedo_knee(vec3 c, float sat, float knee) {
	float lum = dot(c, TTSIM_LUMA);
	vec3 col = max(mix(vec3(lum), c, sat), vec3(0.0));
	float l = max(dot(col, TTSIM_LUMA), 1e-4);
	float kneed = l <= knee ? l : knee + (1.0 - knee) * (1.0 - exp(-(l - knee) / (1.0 - knee)));
	return col * (kneed / l);
}

// Three soft painterly band weights: x = shade, y = mid, z = lit.
vec3 ttsim_band_weights(float t, vec2 band_edges, float band_soft) {
	float b1 = smoothstep(band_edges.x - band_soft, band_edges.x + band_soft, t);
	float b2 = smoothstep(band_edges.y - band_soft, band_edges.y + band_soft, t);
	return vec3(1.0 - b1, b1 * (1.0 - b2), b2);
}

// Per-fragment painterly shade bounce (violet for warm albedos, deep indigo for cool albedos),
// added in SPECULAR_LIGHT so cool shade reaches warm colors whose blue channel is near zero.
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

// Interior fire-pool response for character tokens under enclosed moods (light_pool_on > 0.0).
// Outputs diffuse energy, additive far-side indigo sink + warm fire rim, plus pool light vector
// (world space), pool lit color (linear), reach, and facing for stylized specular/SSS/caustics.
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
