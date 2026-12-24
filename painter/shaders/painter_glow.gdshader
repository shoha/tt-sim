shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

#include "res://painter/shaders/painter_air.gdshaderinc"

global uniform vec4 foliage_sun;
global uniform vec4 light_pool_outdoor;

/*
 * Painted lantern halo (sun-driven dusk/night flickering warm gold steps, clean under
 * TONE_MAPPER_LINEAR without bloom, with PainterAir distance haze).
 *
 * MANAGED BY: PainterVillage (painter/painter_village.gd).
 */

uniform vec3 wash_color : source_color = vec3(1.0, 0.58, 0.2);
uniform vec3 mid_color : source_color = vec3(1.0, 0.72, 0.28);
uniform vec3 core_color : source_color = vec3(1.0, 0.90, 0.52);
uniform vec3 alphas = vec3(0.18, 0.38, 0.88);
uniform float reach : hint_range(0.5, 1.0) = 0.84;
uniform float mid_radius : hint_range(0.1, 0.9) = 0.5;
uniform float core_radius : hint_range(0.05, 0.6) = 0.22;
uniform float wander = 0.14;
uniform float soft = 0.1;
uniform float lift : hint_range(0.0, 1.0) = 0.5;
uniform float energy : hint_range(0.5, 3.0) = 1.0;

varying vec2 corner;
varying vec3 v_world;

void vertex() {
	vec3 center = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 right = normalize(INV_VIEW_MATRIX[0].xyz);
	vec3 up = normalize(INV_VIEW_MATRIX[1].xyz);
	vec3 toward = normalize(INV_VIEW_MATRIX[2].xyz);
	float half_size = UV2.x;
	vec3 world = center + toward * half_size * lift + (right * UV.x + up * UV.y) * half_size;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(world, 1.0);
	corner = UV;
	v_world = center;
}

void fragment() {
	float night_k = 1.0 - smoothstep(0.0, 0.40, clamp(foliage_sun.w, 0.0, 1.0));
	float fl = 1.0;
	if (light_pool_outdoor.y > 0.0001) {
		float t = light_pool_outdoor.z > 0.5 ? TIME : light_pool_outdoor.w;
		float phase = dot(v_world.xz, vec2(0.83, 1.37));
		fl = 1.0 + light_pool_outdoor.y * 1.4 * (0.65 * sin(t * 5.6 + phase) + 0.35 * sin(t * 9.1 - phase * 1.3));
	}
	float angle = atan(corner.y, corner.x);
	float w1 = sin(angle * 3.0 + 0.7) * 0.6 + sin(angle * 5.0 + 2.1) * 0.4;
	float w2 = sin(angle * 4.0 + 4.0) * 0.6 + sin(angle * 7.0 + 1.3) * 0.4;
	float d = length(corner) / max(fl, 0.85);
	float outer_r = (1.0 - wander * 0.5 + wander * 0.5 * w1) * reach;
	float wash = 1.0 - smoothstep(outer_r - soft * 2.0, outer_r, d);
	float mid = 1.0 - smoothstep(mid_radius * (1.0 + wander * w2) - soft, mid_radius * (1.0 + wander * w2), d);
	float core = 1.0 - smoothstep(core_radius * (1.0 + wander * w1 * 0.5) - soft * 0.6, core_radius * (1.0 + wander * w1 * 0.5), d);
	vec3 col = wash_color;
	float a = wash * alphas.x;
	col = mix(col, mid_color, mid);
	a = mix(a, alphas.y, mid);
	col = mix(col, core_color, core);
	a = mix(a, alphas.z, core);
	float vis = mix(0.06, 1.0, night_k);
	col = min(col * min(energy, 1.05) * fl, vec3(0.99));
	ALBEDO = painter_air_apply(col, v_world, INV_VIEW_MATRIX, PROJECTION_MATRIX);
	ALPHA = clamp(a * vis, 0.0, 1.0);
}
