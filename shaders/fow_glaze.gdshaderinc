// Per-floor open-sky interior light pools (`interior_mask` gating) and GPU-rasterized painterly
// Fog of War ink-wash / parchment memory glaze.
//
// Keeps user varying count untouched (reads world position from caller's existing varyings) and
// reuses `painter/shaders/light_pool.gdshaderinc`'s room palette steps (`lp_room_to`, `lp_cool`).
#ifndef FOW_GLAZE_INC
#define FOW_GLAZE_INC

#include "res://painter/shaders/light_pool.gdshaderinc"

// Per-floor light pool stack (RGBA8 Texture2DArray, layer = floor_index) and per-floor interior
// mask stack (L8 Texture2DArray, layer = floor_index: 1 indoor, 0 outdoor / slab opening).
uniform sampler2DArray floor_light_pools : filter_linear, repeat_disable;
uniform sampler2DArray floor_interior_masks : filter_linear, repeat_disable;
uniform vec4 floor_pool_rect = vec4(-16.0, -16.0, 0.03125, 0.03125);
uniform float floor_pool_on = 0.0;
uniform int floor_layer_count = 2;

// Per-floor GPU-rasterized FoW textures (from FowField SubViewports: white = visible/explored).
uniform sampler2D fow_vis_f0 : filter_linear, repeat_disable;
uniform sampler2D fow_exp_f0 : filter_linear, repeat_disable;
uniform sampler2D fow_vis_f1 : filter_linear, repeat_disable;
uniform sampler2D fow_exp_f1 : filter_linear, repeat_disable;
uniform vec4 fow_rect = vec4(-16.0, -16.0, 0.03125, 0.03125);
uniform float fow_on = 0.0;

// Painterly FoW ink-wash & parchment tones (linear).
const vec3 FOW_UNEXPLORED_INK = vec3(0.018, 0.017, 0.027);
const vec3 FOW_MEMORY_TINT = vec3(0.46, 0.44, 0.54);
const vec3 FOW_PARCHMENT_WASH = vec3(0.11, 0.10, 0.14);

float fow_hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

float fow_vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = fow_hash(i);
	float b = fow_hash(i + vec2(1.0, 0.0));
	float c = fow_hash(i + vec2(0.0, 1.0));
	float d = fow_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

vec2 flp_uv(vec2 xz) {
	return (xz - floor_pool_rect.xy) * floor_pool_rect.zw;
}

bool flp_inside(vec2 uv) {
	return uv.x >= 0.0 && uv.y >= 0.0 && uv.x <= 1.0 && uv.y <= 1.0;
}

// Smoothstep-eased 4-tap lookup on `floor_light_pools` strictly within layer `floor_idx`
// (guarantees zero cross-floor light bleed).
vec4 flp_sample_smooth(vec2 xz, int floor_idx) {
	if (floor_pool_on <= 0.5 || floor_layer_count <= 0) {
		return vec4(0.0);
	}
	vec2 uv = flp_uv(xz);
	if (!flp_inside(uv)) {
		return vec4(0.0);
	}
	ivec3 sz3 = textureSize(floor_light_pools, 0);
	if (sz3.x <= 0 || sz3.y <= 0 || sz3.z <= 0) {
		return vec4(0.0);
	}
	int max_layer = min(floor_layer_count, sz3.z) - 1;
	int layer = clamp(floor_idx, 0, max_layer);
	ivec2 sz = sz3.xy;
	vec2 p = uv * vec2(sz) - 0.5;
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	ivec2 q = ivec2(i);
	ivec2 hi = sz - ivec2(1);
	vec4 a = texelFetch(floor_light_pools, ivec3(clamp(q, ivec2(0), hi), layer), 0);
	vec4 b = texelFetch(floor_light_pools, ivec3(clamp(q + ivec2(1, 0), ivec2(0), hi), layer), 0);
	vec4 c = texelFetch(floor_light_pools, ivec3(clamp(q + ivec2(0, 1), ivec2(0), hi), layer), 0);
	vec4 d = texelFetch(floor_light_pools, ivec3(clamp(q + ivec2(1, 1), ivec2(0), hi), layer), 0);
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// Interior mask on `floor_idx` (0 = outdoor / atrium opening, 1 = enclosed indoor room).
float flp_interior_mask(vec2 xz, int floor_idx) {
	if (floor_pool_on <= 0.5 || floor_layer_count <= 0) {
		return 0.0;
	}
	vec2 uv = flp_uv(xz);
	if (!flp_inside(uv)) {
		return 0.0;
	}
	ivec3 sz3 = textureSize(floor_interior_masks, 0);
	if (sz3.x <= 0 || sz3.y <= 0 || sz3.z <= 0) {
		return 0.0;
	}
	int max_layer = min(floor_layer_count, sz3.z) - 1;
	int layer = clamp(floor_idx, 0, max_layer);
	return texture(floor_interior_masks, vec3(uv, float(layer))).r;
}

// Floor surface lighting under open-sky summer mood gated by `interior_mask`:
// outdoor pixels keep `sunlit_col` untouched; indoor pixels take floor `floor_idx`'s isolated
// light pools (hearth, lamps, and automatic exterior window daylight shafts).
vec3 flp_shade_floor(vec3 sunlit_col, vec3 own_lit, vec2 xz, int floor_idx, float indoor_flag) {
	if (floor_pool_on <= 0.5 || indoor_flag <= 0.001) {
		return sunlit_col;
	}
	float mask = flp_interior_mask(xz, floor_idx) * indoor_flag;
	if (mask <= 0.001) {
		return sunlit_col;
	}
	vec4 lp = flp_sample_smooth(xz, floor_idx);
	vec3 shade_hue = lp_unit(lp_lin(light_pool_shade.rgb)) * lp_luma(own_lit);
	vec3 own = mix(own_lit, shade_hue, 0.55);
	vec3 room_col = lp_room_to(lp, own, 1.0, LP_FLOOR_VALUE_MAX);
	return mix(sunlit_col, room_col, mask);
}

// Wall face lighting dome on floor `floor_idx`: reads 0.38m in front of the wall's foot and falls
// off radially with height `h` above `foot_y`, matching RoomView's dome aesthetic.
vec3 flp_shade_wall(vec3 sunlit_col, vec3 own_lit, vec3 wp, vec3 n, float h, int floor_idx) {
	if (floor_pool_on <= 0.5) {
		return sunlit_col;
	}
	vec2 dir = normalize(n.xz + vec2(1e-5));
	vec2 along = vec2(-dir.y, dir.x);
	vec2 foot = wp.xz + dir * 0.38;
	float mask = flp_interior_mask(foot, floor_idx);
	if (mask <= 0.01) {
		return sunlit_col;
	}
	vec4 f = flp_sample_smooth(foot, floor_idx) * 0.5;
	f += flp_sample_smooth(foot + along * 0.65, floor_idx) * 0.25;
	f += flp_sample_smooth(foot - along * 0.65, floor_idx) * 0.25;
	float s = clamp(1.0 - length(vec2(1.0 - f.a, h * 0.34)), 0.0, 1.0);
	vec3 rgb = f.rgb / max(max(f.r, max(f.g, f.b)), 1e-4);
	vec4 lp = vec4(rgb, s);
	vec3 room_col = lp_room_w(lp, own_lit * LP_WALL_LIFT, LP_WALL_SOFT);
	// Soft knee roll-off so warm lamps next to plaster walls keep saturated warmth.
	float hi = max(room_col.r, max(room_col.g, room_col.b));
	if (hi > 0.42) {
		room_col *= (0.42 + (hi - 0.42) * 0.32) / hi;
	}
	return mix(sunlit_col, room_col, mask);
}

// Samples GPU-rasterized FoW `(visible, explored)` on `floor_idx` with subtle 5-tap softening.
vec2 fow_sample(vec2 xz, int floor_idx) {
	vec2 uv = (xz - fow_rect.xy) * fow_rect.zw;
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		return vec2(0.0);
	}
	float v = 0.0;
	float e = 0.0;
	if (floor_idx <= 0) {
		vec2 px = 1.0 / max(vec2(textureSize(fow_vis_f0, 0)), vec2(1.0));
		v = texture(fow_vis_f0, uv).r * 0.5
			+ texture(fow_vis_f0, uv + vec2(px.x, 0.0)).r * 0.125
			+ texture(fow_vis_f0, uv - vec2(px.x, 0.0)).r * 0.125
			+ texture(fow_vis_f0, uv + vec2(0.0, px.y)).r * 0.125
			+ texture(fow_vis_f0, uv - vec2(0.0, px.y)).r * 0.125;
		e = texture(fow_exp_f0, uv).r * 0.5
			+ texture(fow_exp_f0, uv + vec2(px.x, 0.0)).r * 0.125
			+ texture(fow_exp_f0, uv - vec2(px.x, 0.0)).r * 0.125
			+ texture(fow_exp_f0, uv + vec2(0.0, px.y)).r * 0.125
			+ texture(fow_exp_f0, uv - vec2(0.0, px.y)).r * 0.125;
	} else {
		vec2 px = 1.0 / max(vec2(textureSize(fow_vis_f1, 0)), vec2(1.0));
		v = texture(fow_vis_f1, uv).r * 0.5
			+ texture(fow_vis_f1, uv + vec2(px.x, 0.0)).r * 0.125
			+ texture(fow_vis_f1, uv - vec2(px.x, 0.0)).r * 0.125
			+ texture(fow_vis_f1, uv + vec2(0.0, px.y)).r * 0.125
			+ texture(fow_vis_f1, uv - vec2(0.0, px.y)).r * 0.125;
		e = texture(fow_exp_f1, uv).r * 0.5
			+ texture(fow_exp_f1, uv + vec2(px.x, 0.0)).r * 0.125
			+ texture(fow_exp_f1, uv - vec2(px.x, 0.0)).r * 0.125
			+ texture(fow_exp_f1, uv + vec2(0.0, px.y)).r * 0.125
			+ texture(fow_exp_f1, uv - vec2(0.0, px.y)).r * 0.125;
	}
	return vec2(v, max(v, e));
}

// Applies painterly ink-wash / parchment memory Fog of War glaze over `col`.
vec3 fow_apply_glaze(vec3 col, vec2 xz, int floor_idx) {
	if (fow_on <= 0.5) {
		return col;
	}
	vec2 ve = fow_sample(xz, floor_idx);
	float brush = fow_vnoise(xz * 2.4) * 0.16 - 0.08;
	float vis = smoothstep(0.28 + brush, 0.72 + brush, ve.x);
	float exp_m = smoothstep(0.22 + brush, 0.68 + brush, ve.y);
	// Explored-but-not-visible: desaturated parchment-indigo watercolor memory glaze.
	float luma = lp_luma(col);
	float tooth = 0.92 + 0.16 * fow_vnoise(xz * 6.5);
	vec3 memory = mix(col * 0.35, vec3(luma) * FOW_MEMORY_TINT + FOW_PARCHMENT_WASH * 0.35, 0.78) * tooth;
	// Unexplored: deep painterly ink-wash with soft dry-brush paper grain.
	vec3 ink = FOW_UNEXPLORED_INK * (0.88 + 0.24 * fow_vnoise(xz * 3.8));
	vec3 known = mix(memory, col, vis);
	return mix(ink, known, exp_m);
}

#endif
