shader_type spatial;
// Unified V2 painterly gouache smoke shader (FireSmokeField: serves both persistent campfires +
// wildfires AND transient FireSweep / StructureBurn event billows in ONE batched MultiMesh).
//   - Multi-lobe gouache cloud billow silhouette x smooth UV border fade (0% quad-edge clip!).
//   - Soft depth_texture proximity melt around tree canopies, roofs, and cliffs.
//   - Day/night hemisphere shading: warm-white lit tops / lilac-slate shadows by day (honoring
//     PainterFireTint realm globals); strong orange-amber upward fire bounce on undersides fading
//     to deep indigo-violet crowns at night!
//   - Gentle translucent campfire smoke (`density < 0.65`) and rain -> thicker pale steam
//     (`weather_surface.x`), plus painter_air_apply atmospheric recession.
//   - 3 user varyings (<= 6 budget, 18/31 Metal slots on mobile & forward_plus).
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;

#include "res://shaders/fire_noise.gdshaderinc"
#include "res://shaders/wind_global.gdshaderinc"
#include "res://painter/shaders/painter_air.gdshaderinc"

global uniform vec4 foliage_sun;
global uniform vec3 figure_ambient;
global uniform vec4 fire_smoke_lit;
global uniform vec4 fire_smoke_shade;
global uniform vec4 weather_surface;
uniform sampler2D depth_texture : hint_depth_texture, filter_linear;
uniform vec2 lean_dir = vec2(1.0, 0.0);
uniform float rise = 3.4;
uniform float lean = 0.45;

const vec2 NIGHT_GATE = vec2(0.05, 0.35);
const float DEPTH_MELT_M = 0.65;
const float SMOKE_LEAN_CALM = 0.45;
const float SMOKE_LEAN_STORM = 0.95;
const float SMOKE_GUST = 0.5;
const float SMOKE_GUST_REST = 0.4;
const float SMOKE_LEAN_MAX = 1.25;

// Day gouache palette (warm-white lit upper crown, lilac-slate shadow underside).
const vec3 DAY_LIT = vec3(0.88, 0.83, 0.78);
const vec3 DAY_SHADE = vec3(0.42, 0.45, 0.60);
const vec3 STEAM_DAY_LIT = vec3(0.92, 0.94, 0.97);
const vec3 STEAM_DAY_SHADE = vec3(0.62, 0.67, 0.76);
// Night gouache palette: strong orange-amber fire-lit underside fading to deep indigo crown!
const vec3 NIGHT_FIRE_UNDER = vec3(0.94, 0.34, 0.045);
const vec3 NIGHT_CROWN_LIT = vec3(0.22, 0.20, 0.36);
const vec3 NIGHT_CROWN_SHADE = vec3(0.10, 0.09, 0.20);
const vec3 STEAM_NIGHT_LIT = vec3(0.34, 0.36, 0.48);
const vec3 STEAM_NIGHT_SHADE = vec3(0.18, 0.20, 0.30);

// 3 user varyings total (<= 6 ceiling -> 18/31 Metal slots):
varying vec2 v_uv;
// (age 0..1, seed 0..1, density 0..1, is_event 0 or 1)
varying flat vec4 v_meta;
varying vec3 v_world;

void vertex() {
	float unit = length(MODEL_MATRIX[0].xyz);
	vec3 born = MODEL_MATRIX[3].xyz;
	// INSTANCE_CUSTOM layout:
	//   Persistent plume lane (w >= 0): (phase, seed, life_s, density)
	//   Transient event lane  (w <  0): (seed, -density, age_01, -1.0)
	bool is_event = INSTANCE_CUSTOM.w < -0.5;
	float seed = is_event ? INSTANCE_CUSTOM.x : INSTANCE_CUSTOM.y;
	float density = is_event ? clamp(-INSTANCE_CUSTOM.y, 0.1, 1.0) : clamp(INSTANCE_CUSTOM.w, 0.1, 1.0);
	float rain = clamp(weather_surface.x, 0.0, 1.0);

	float age = 0.0;
	vec3 center_world = born;
	float billow_r = unit;
	if (is_event) {
		age = clamp(INSTANCE_CUSTOM.z, 0.0, 1.0);
		billow_r = unit * (0.75 + 0.85 * age);
	} else {
		float life = max(INSTANCE_CUSTOM.z, 2.0) * (1.0 - 0.18 * rain);
		age = fract(TIME / life + INSTANCE_CUSTOM.x);
		float motion = wind_motion();
		float gust = motion > 0.0 ? wind_global_gust(born.xz) : SMOKE_GUST_REST;
		float base_lean = mix(SMOKE_LEAN_CALM, SMOKE_LEAN_STORM, wind_strength01());
		float wind_lean = min(
			base_lean * (1.0 + SMOKE_GUST * wind_gust.x * (gust - SMOKE_GUST_REST)),
			SMOKE_LEAN_MAX
		);
		vec2 mixed = mix(lean_dir, wind_dir.xy, motion);
		vec2 dir = dot(mixed, mixed) > 1e-6 ? normalize(mixed) : wind_dir.xy;
		float climb = pow(age, 0.88) * rise * unit * (1.0 + 0.22 * rain);
		float drift = pow(age, 1.35) * mix(lean, wind_lean, motion) * rise * unit;
		float swirl_a = age * 4.5 + seed * 6.283;
		vec2 perp = vec2(-dir.y, dir.x);
		vec2 wobble = perp * sin(swirl_a) * (0.28 * unit * age);
		center_world = born + vec3(dir.x * drift + wobble.x, climb, dir.y * drift + wobble.y);
		// Billows start narrow inside the flame tongue and expand smoothly into puffy crowns.
		float scale_k = mix(0.45, 1.65, pow(age, 0.7)) * mix(0.72, 1.15, density);
		billow_r = unit * scale_k * (1.0 + 0.22 * rain);
	}

	vec3 up_view = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	vec2 up_screen = length(up_view.xy) > 1e-4 ? normalize(up_view.xy) : vec2(0.0, 1.0);
	vec2 right = vec2(up_screen.y, -up_screen.x);
	// Gentle billow spin so neighboring plumes never read as cloned stamps.
	float spin = (seed - 0.5) * 2.4 + age * (seed > 0.5 ? 0.55 : -0.55);
	float cs = cos(spin);
	float sn = sin(spin);
	vec2 local = VERTEX.xy;
	vec2 rot = vec2(local.x * cs - local.y * sn, local.x * sn + local.y * cs);
	vec3 center_view = (VIEW_MATRIX * vec4(center_world, 1.0)).xyz;
	vec3 placed = center_view + vec3((right * rot.x + up_screen * rot.y) * (billow_r * 2.0), 0.0);

	v_uv = local + 0.5;
	v_meta = vec4(age, seed, density, is_event ? 1.0 : 0.0);
	v_world = (INV_VIEW_MATRIX * vec4(placed, 1.0)).xyz;
	VERTEX = unit > 1e-4 ? placed : vec3(0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float age = v_meta.x;
	float seed = v_meta.y;
	float density = v_meta.z;
	float rain = clamp(weather_surface.x, 0.0, 1.0);
	vec2 p = v_uv * 2.0 - 1.0;

	// Smooth UV border fade GUARANTEES 0% rectangular quad-clipping from any angle!
	float border = smoothstep(0.0, 0.14, v_uv.x)
		* smoothstep(1.0, 0.86, v_uv.x)
		* smoothstep(0.0, 0.14, v_uv.y)
		* smoothstep(1.0, 0.86, v_uv.y);
	if (border <= 0.002) {
		discard;
	}

	// Multi-lobe painterly gouache billow SDF (5 overlapping soft lobes swirled by noise).
	float swirl = fire_noise(p * 1.9 + vec2(seed * 13.7, -age * 1.8));
	float fine = fire_noise(p * 3.8 + vec2(seed * 29.1 + 4.3, age * 2.4));
	vec2 q = p + vec2(swirl - 0.5, fine - 0.5) * 0.24;
	float d = length(q) - 0.54;
	// 4 surrounding puff lobes at deterministic angles around the billow center.
	for (int k = 0; k < 4; k++) {
		float a = float(k) * 1.570796 + seed * 6.283 + age * 0.4;
		vec2 c = vec2(cos(a), sin(a)) * 0.28;
		float r = 0.34 + 0.08 * sin(float(k) * 2.3 + seed * 9.0);
		d = min(d, length(q - c) - r);
	}
	// Aging erodes the outer puff lobes cleanly into painted wisps.
	float erode = smoothstep(0.55, 1.0, age) * 0.38;
	float mask = (1.0 - smoothstep(-0.18, 0.14, d + erode + (fine - 0.5) * 0.16)) * border;
	if (mask <= 0.004) {
		discard;
	}

	// Analytic hemisphere billow normal rotated back into view XY by the vertex spin angle
	// (0 new varyings!) so sunlit upper crowns and orange fire-lit undersides always stay upright.
	float spin = (seed - 0.5) * 2.4 + age * (seed > 0.5 ? 0.55 : -0.55);
	float cs = cos(spin);
	float sn = sin(spin);
	vec2 nxy_local = clamp(q * 1.25, vec2(-0.92), vec2(0.92));
	vec2 nxy = vec2(nxy_local.x * cs - nxy_local.y * sn, nxy_local.x * sn + nxy_local.y * cs);
	float nz = sqrt(max(0.04, 1.0 - dot(nxy, nxy)));
	vec3 view_n = normalize(vec3(nxy, nz));
	vec3 world_n = normalize(mat3(INV_VIEW_MATRIX) * view_n);

	float night = 1.0 - smoothstep(NIGHT_GATE.x, NIGHT_GATE.y, foliage_sun.w);
	vec3 key = normalize(vec3(foliage_sun.x, max(foliage_sun.y, 0.32), foliage_sun.z));
	float lit = smoothstep(-0.22, 0.38, dot(world_n, key) + (swirl - 0.5) * 0.25);

	// Day tones (honoring PainterFireTint realm overrides) + rain -> pale steam shift.
	vec3 day_lit = mix(DAY_LIT, fire_smoke_lit.rgb, fire_smoke_lit.a);
	vec3 day_shd = mix(DAY_SHADE, fire_smoke_shade.rgb, fire_smoke_shade.a);
	day_lit = mix(day_lit, STEAM_DAY_LIT, rain * 0.85);
	day_shd = mix(day_shd, STEAM_DAY_SHADE, rain * 0.85);
	vec3 day_col = mix(day_shd, day_lit, lit);
	// Subtle warm hearth glow near the base by day.
	day_col += vec3(0.28, 0.11, 0.02) * (1.0 - smoothstep(0.0, 0.42, age)) * (1.0 - rain * 0.6);

	// Night tones: deep indigo-violet crown + strong orange-amber fire-lit lower undersides!
	vec3 n_lit = mix(NIGHT_CROWN_LIT, STEAM_NIGHT_LIT, rain * 0.75);
	vec3 n_shd = mix(NIGHT_CROWN_SHADE, STEAM_NIGHT_SHADE, rain * 0.75);
	vec3 night_col = mix(n_shd, n_lit, lit);
	float under_face = smoothstep(-0.25, 0.55, -world_n.y + (0.35 - age * 0.4));
	float fire_reach = (1.0 - smoothstep(0.05, 0.78, age)) * mix(0.65, 1.0, density) * (1.0 - rain * 0.45);
	vec3 fire_bounce = NIGHT_FIRE_UNDER * (0.35 + 0.85 * under_face) * fire_reach;
	night_col = mix(night_col, fire_bounce + night_col * 0.35, clamp(under_face * fire_reach * 1.15, 0.0, 0.92));

	vec3 col = mix(day_col, night_col, night) * (0.90 + 0.16 * swirl);
	col = painter_air_apply(col, v_world, INV_VIEW_MATRIX, PROJECTION_MATRIX);

	// Soft lifecycle fade-in / fade-out + campfire wispiness + rain steam boost.
	float life_fade = smoothstep(0.0, 0.14, age) * (1.0 - smoothstep(0.62, 1.0, age));
	float opacity = mix(0.38, 0.84, density) * (1.0 + 0.25 * rain);

	// Soft depth proximity melt against canopies, roofs, and ground.
	float depth_tex = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth_tex, 1.0);
	behind.xyz /= behind.w;
	float melt = smoothstep(0.0, DEPTH_MELT_M, VERTEX.z - behind.z);

	float alpha = clamp(mask * life_fade * opacity * melt, 0.0, 0.94);
	// Add gentle emissive fire-lit underglow at night so undersides read luminous under linear tonemap.
	vec3 under_em = NIGHT_FIRE_UNDER * (0.28 * under_face * fire_reach * night * alpha);
	ALBEDO = col * alpha + under_em;
	ALPHA = alpha;
}
