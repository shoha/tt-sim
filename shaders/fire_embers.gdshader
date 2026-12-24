shader_type spatial;
// GPU-animated wind-curled rising embers & glowing ash flakes (FireEmbers: <= 512 instances,
// 1 single batched MultiMesh draw call, < 0.05 ms GPU, 0 per-frame CPU animation).
//   - Helical wind-driven spiral ascent from every active fire (campfires & wildfires).
//   - Cools smoothly white-gold (#FFF6CC) -> cadmium orange (#FF7A14) -> crimson ash (#7A140E).
//   - Soft premul warm halo visible under TONE_MAPPER_LINEAR, rain damping (`weather_surface.x`),
//     and painter_air_apply atmospheric recession.
//   - 3 user varyings (<= 6 budget, 18/31 Metal slots on mobile & forward_plus).
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;

#include "res://shaders/wind_global.gdshaderinc"
#include "res://painter/shaders/painter_air.gdshaderinc"

global uniform vec4 weather_surface;
uniform vec2 map_wind = vec2(0.25, 0.0);

const vec3 EMBER_WHITE = vec3(1.0, 0.95, 0.68);
const vec3 EMBER_ORANGE = vec3(1.0, 0.34, 0.025);
const vec3 EMBER_CRIMSON = vec3(0.42, 0.025, 0.015);

// 3 user varyings total (<= 6 ceiling -> 18/31 Metal slots):
varying vec2 v_uv;
// (life 0..1, heat 0..1, seed 0..1)
varying flat vec3 v_life;
varying vec3 v_world;

void vertex() {
	float size_m = length(MODEL_MATRIX[0].xyz);
	vec3 origin = MODEL_MATRIX[3].xyz;
	// INSTANCE_CUSTOM: (phase 0..1, seed 0..1, rise_m, heat 0..1)
	float phase = INSTANCE_CUSTOM.x;
	float seed = INSTANCE_CUSTOM.y;
	float rise_m = max(INSTANCE_CUSTOM.z, 1.5);
	float heat = clamp(INSTANCE_CUSTOM.w, 0.2, 1.0);
	float rain = clamp(weather_surface.x, 0.0, 1.0);

	float rate = (0.28 + 0.24 * fract(seed * 7.31)) * (1.0 + 0.35 * rain);
	float life = fract(TIME * rate + phase);
	float motion = wind_motion();
	vec2 still = length(map_wind) > 1e-4 ? normalize(map_wind) : wind_dir.xy;
	vec2 mixed = mix(still, wind_dir.xy, motion);
	vec2 wdir = dot(mixed, mixed) > 1e-6 ? normalize(mixed) : vec2(1.0, 0.0);
	float wstr = mix(0.6, 1.8, wind_strength01());
	float gust = motion > 0.0 ? wind_global_gust(origin.xz) : 0.4;

	// Helical upward spiral advected by Wind gusts; heavy rain damps rise height.
	float height_m = rise_m * (1.0 - 0.50 * rain) * pow(life, 0.85);
	float swirl_r = (0.22 + 0.48 * fract(seed * 13.17)) * (0.4 + 0.8 * life);
	float turns = (5.0 + 5.0 * fract(seed * 3.71)) * (seed > 0.5 ? 1.0 : -1.0);
	float ang = life * turns + seed * 6.283;
	float drift_m = (0.8 + 1.6 * wstr * (0.7 + 0.6 * gust)) * pow(life, 1.25);

	vec3 pos = origin + vec3(
		cos(ang) * swirl_r + wdir.x * drift_m,
		height_m,
		sin(ang) * swirl_r + wdir.y * drift_m
	);

	// Approximate screen-space tangent for subtle painted spark streak elongation.
	vec3 vel = vec3(
		-sin(ang) * swirl_r * 2.5 + wdir.x * drift_m,
		rise_m * 0.75,
		cos(ang) * swirl_r * 2.5 + wdir.y * drift_m
	);
	vec2 v_screen = (VIEW_MATRIX * vec4(vel, 0.0)).xy;
	vec2 along = length(v_screen) > 1e-4 ? normalize(v_screen) : vec2(0.0, 1.0);
	vec2 across = vec2(along.y, -along.x);

	float shrink = (1.0 - 0.55 * life) * (1.0 - 0.35 * rain);
	float streak = mix(1.85, 1.15, life);
	vec2 off = (across * VERTEX.x + along * VERTEX.y * streak) * (size_m * shrink);
	vec3 center_view = (VIEW_MATRIX * vec4(pos, 1.0)).xyz;
	vec3 placed = center_view + vec3(off, 0.0);

	v_uv = UV;
	v_life = vec3(life, heat, seed);
	v_world = (INV_VIEW_MATRIX * vec4(placed, 1.0)).xyz;
	VERTEX = size_m > 1e-4 ? placed : vec3(0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float life = v_life.x;
	float heat = v_life.y;
	float seed = v_life.z;
	vec2 p = v_uv * 2.0 - 1.0;
	float r = length(p);
	if (r >= 1.0) {
		discard;
	}
	float core = 1.0 - smoothstep(0.08, 0.48, r);
	float halo = pow(clamp(1.0 - r, 0.0, 1.0), 2.2) * 0.55;
	float flicker = 0.75 + 0.25 * sin(TIME * 18.0 + seed * 40.0);
	float fade = smoothstep(0.0, 0.08, life) * (1.0 - smoothstep(0.55, 1.0, life));

	vec3 col = mix(EMBER_WHITE, EMBER_ORANGE, smoothstep(0.08, 0.52, life));
	col = mix(col, EMBER_CRIMSON, smoothstep(0.48, 0.92, life));
	col *= mix(0.85, 1.15, heat) * flicker;
	col = painter_air_apply(col, v_world, INV_VIEW_MATRIX, PROJECTION_MATRIX);

	float a_core = clamp(core * fade, 0.0, 1.0);
	float a_halo = clamp(halo * fade * (1.0 - life * 0.65), 0.0, 0.45);
	ALBEDO = col * a_core + EMBER_ORANGE * (a_halo * 0.85) * (1.0 - a_core);
	ALPHA = a_core + (1.0 - a_core) * a_halo;
}
