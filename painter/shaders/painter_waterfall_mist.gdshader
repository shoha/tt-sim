shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;

/*
 * Detached ballistic waterfall mist shader
 * ========================================
 *
 * Uses `depth_draw_never` so stacked elevated water layers never depth-clip behind mist quads,
 * with soft 3-lobe painterly puffs driven on `p_clock` and analytical radial fade (zero raw
 * `hint_depth_texture` MSAA edge halos).
 *
 * Varying count: 3 varyings (seed, v_uv, mist_phase).
 */

#include "res://painter/shaders/painter_noise.gdshaderinc"

global uniform bool water_quality_skip_fine_detail;

uniform float mist_alpha : hint_range(0.0, 1.0) = 0.45;
uniform vec3 p_foam = vec3(0.95, 0.98, 0.98);
uniform vec3 p_sky = vec3(0.70, 0.85, 0.95);
uniform float p_clock = 0.0;

const float MIST_RISE_M = 0.65;
const float MIST_CYCLE_S = 4.0;
const float MIST_GROW = 1.35;
const float MIST_SWAY_M = 0.14;
const vec3 MIST_LOBE_RADII = vec3(0.55, 0.48, 0.42);
const float MIST_LOBE_SOFT = 0.9;
const float MIST_WARP = 0.22;

varying float seed;
varying vec2 v_uv;
varying float mist_phase;


void vertex() {
	seed = COLOR.b;
	v_uv = UV;
	float cycle = fract(p_clock / MIST_CYCLE_S + COLOR.b);
	mist_phase = cycle;
	float sway = sin(cycle * TAU + COLOR.b * TAU) * MIST_SWAY_M;
	vec2 off = UV2 * mix(1.0, MIST_GROW, cycle);
	VERTEX.y += cycle * MIST_RISE_M;
	VERTEX += INV_VIEW_MATRIX[0].xyz * (off.x + sway) + INV_VIEW_MATRIX[1].xyz * off.y;
}


void fragment() {
	if (water_quality_skip_fine_detail) {
		discard;
	}
	vec2 q = v_uv * 2.0 - 1.0;
	float angle = seed * TAU;
	vec2 axis = vec2(cos(angle), sin(angle));
	float spread = 0.30 + 0.08 * mist_phase;
	vec2 wp = q * 1.7 + seed * 9.0;
	vec2 w = q + MIST_WARP * (vec2(be_n2(wp), be_n2(wp + vec2(5.2, 1.3))) - 0.5) * 2.0;
	vec2 c0 = axis * spread + vec2(0.0, -0.05);
	vec2 c1 = -axis * spread * 0.9 + vec2(0.0, 0.05);
	vec2 c2 = vec2(axis.y, -axis.x) * spread * 0.5 + vec2(0.0, 0.25);
	vec3 inner = MIST_LOBE_RADII * (1.0 - MIST_LOBE_SOFT);
	float l0 = 1.0 - smoothstep(inner.x, MIST_LOBE_RADII.x, length(w - c0));
	float l1 = 1.0 - smoothstep(inner.y, MIST_LOBE_RADII.y, length(w - c1));
	float l2 = 1.0 - smoothstep(inner.z, MIST_LOBE_RADII.z, length(w - c2));
	float cloud = l0 + l1 + l2;
	float body = smoothstep(0.0, 1.6, cloud);
	body *= body;
	float core = smoothstep(0.9, 1.7, cloud);
	float life = sin(mist_phase * PI);
	float alpha = body * life * mist_alpha;
	if (alpha < 0.004) {
		discard;
	}
	ALBEDO = mix(p_sky, p_foam, 0.55 + 0.45 * core);
	ALPHA = clamp(alpha, 0.0, 1.0);
}
