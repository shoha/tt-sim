shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, specular_schlick_ggx;

// Glossy wet translucent lower-lid tear-line meniscus shader (Mobile Metal + Forward+)
// Harmonized with tt-sim's Painted Look (Linear-safe wet glint, light_pool response, hidden_fade).

#include "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"

uniform vec4 tint_color : source_color = vec4(1.0, 0.95, 0.93, 1.0);
uniform float base_opacity : hint_range(0.0, 0.6) = 0.16;
uniform float glint_strength : hint_range(0.0, 4.0) = 1.45;
uniform bool ttsim_painted = true;

varying vec3 v_normal_vs;
varying vec3 f_lpw;

void fragment() {
	if (ttsim_is_hidden_discard(FRAGCOORD.xy)) {
		discard;
	}

	f_lpw = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 n = normalize(FRONT_FACING ? NORMAL : -NORMAL);
	v_normal_vs = n;
	vec3 v = normalize(VIEW);
	float fresnel = pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 3.0);

	// Feather smoothly along the vertical strip edges so it merges seamlessly with lower lid
	float edge_fade = sin(clamp(UV.y, 0.0, 1.0) * PI);
	float corner_fade = smoothstep(0.0, 0.14, UV.x) * (1.0 - smoothstep(0.86, 1.0, UV.x));
	float mask = edge_fade * corner_fade;

	vec3 tint = tint_color.rgb * (ttsim_painted ? mix(vec3(0.55), ttsim_ambient_tint(), 0.45) : vec3(1.0));
	ALBEDO = tint;
	ALPHA = clamp((base_opacity + fresnel * 0.28) * mask, 0.0, 0.48);
	METALLIC = 0.0;
	ROUGHNESS = 0.04;
	SPECULAR = 1.0;
}

void light() {
	vec3 n = normalize(v_normal_vs);
	vec3 v = normalize(VIEW);

	if (ttsim_painted && LIGHT_IS_DIRECTIONAL && ttsim_use_light_pool()) {
		vec4 lp = lp_read(f_lpw, vec3(0.0, 1.0, 0.0));
		float reach = smoothstep(TTSIM_POOL_REACH.x, TTSIM_POOL_REACH.y, lp.a);
		vec2 dir = lp_source_dir(f_lpw.xz);
		vec3 src_ws = normalize(vec3(dir.x, TTSIM_POOL_SRC_UP, dir.y));
		vec3 pool_l_vs = normalize((VIEW_MATRIX * vec4(src_ws, 0.0)).xyz);
		vec3 ph = normalize(pool_l_vs + v);
		float p_ndotl = max(dot(n, pool_l_vs), 0.0);
		float p_ndoth = max(dot(n, ph), 0.0);
		float wet = pow(p_ndoth, 240.0) * 3.5 * glint_strength + pow(p_ndoth, 40.0) * 0.25;
		vec3 fire_col = lp_lin(lp_lit_of(lp.a > 0.0 ? lp.rgb : vec3(1.0)));
		SPECULAR_LIGHT += fire_col * p_ndotl * (wet / (1.0 + wet * 0.45)) * reach;
	} else {
		vec3 l = normalize(LIGHT);
		vec3 h = normalize(l + v);
		float ndotl = max(dot(n, l), 0.0);
		float ndoth = max(dot(n, h), 0.0);
		float wet_glint = pow(ndoth, 280.0) * 4.2 * glint_strength + pow(ndoth, 40.0) * 0.30;
		if (ttsim_painted) {
			wet_glint = wet_glint / (1.0 + wet_glint * 0.42);
		}
		SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * ndotl * wet_glint;
	}
}
