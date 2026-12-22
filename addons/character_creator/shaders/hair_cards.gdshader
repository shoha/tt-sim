shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, alpha_to_coverage;

// Stylized Painterly Alpha Hair-Card, Eyebrow & Eyelash Shader (Godot 4.7+ Mobile Metal + Forward+)
// Harmonized with tt-sim's Painted Look:
//   - Crisp MSAA Alpha-to-Coverage scissor anti-aliasing + distance coverage boost for tabletop zoom
//   - Dual-lobe shifted Kajiya-Kay stylized ribbon specular (primary cool sheen + secondary colored lobe)
//   - Soft 3-band painterly diffuse clamp + Linear albedo knee + violet shade bounce
//   - figure_ambient / ambient_override, light_pool.gdshaderinc fire pools, and hidden_fade Bayer dither

#include "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"

uniform vec4 hair_color : source_color = vec4(0.28, 0.16, 0.09, 1.0);
uniform vec4 root_color_tint : source_color = vec4(0.84, 0.78, 0.74, 1.0);
uniform vec4 tip_color_tint : source_color = vec4(1.12, 1.08, 1.02, 1.0);

uniform sampler2D hair_albedo_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D hair_alpha_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D hair_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool has_hair_normal_tex = false;
uniform sampler2D hair_ao_id_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool has_hair_ao_id_tex = false;

uniform float alpha_scissor_threshold : hint_range(0.05, 0.95) = 0.32;
uniform float alpha_aa_edge : hint_range(0.0, 0.6) = 0.32;
uniform float alpha_mip_boost : hint_range(0.0, 0.8) = 0.42;
uniform float normal_strength : hint_range(0.0, 1.5) = 0.55;
uniform float roughness_value : hint_range(0.1, 1.0) = 0.52;
uniform float specular_value : hint_range(0.0, 1.0) = 0.32;
uniform bool use_root_tip_gradient = true;

// Stylized Kajiya-Kay dual-lobe ribbon specular (tuned for silky painterly sheen, never chrome!)
uniform float primary_shift : hint_range(-0.6, 0.6) = -0.08;
uniform float primary_power : hint_range(8.0, 256.0) = 96.0;
uniform float primary_strength : hint_range(0.0, 2.0) = 0.14;

uniform float secondary_shift : hint_range(-0.6, 0.6) = 0.18;
uniform float secondary_power : hint_range(4.0, 128.0) = 28.0;
uniform float secondary_strength : hint_range(0.0, 2.0) = 0.20;

uniform float backlit_rim_strength : hint_range(0.0, 1.5) = 0.22;
uniform bool stylized_shading = true;
uniform bool ttsim_painted = true;
// Strictly clamped secondary hair-tip inertia offset (disabled on eyebrows & eyelashes).
instance uniform vec3 inertia_offset = vec3(0.0);
uniform float inertia_tip_weight : hint_range(0.0, 1.0) = 0.0;
// Smooth world-space ground-plane resting clamp for long hair during supine collapse.
instance uniform float floor_clamp_weight : hint_range(0.0, 1.0) = 0.0;
instance uniform float floor_clamp_y = 0.004;

group_uniforms painted_look;
uniform float painted_shade_gain : hint_range(0.0, 1.0) = 0.30;
uniform float painted_mid_gain : hint_range(0.0, 1.2) = 0.66;
uniform float painted_lit_gain : hint_range(0.5, 1.5) = 0.86;
uniform vec2 painted_band_edges = vec2(0.18, 0.56);
uniform float painted_band_soft : hint_range(0.01, 0.4) = 0.12;
uniform float painted_saturation : hint_range(0.5, 1.8) = 1.10;
uniform float painted_knee : hint_range(0.3, 1.0) = 0.64;
uniform vec3 painted_warm_shade = vec3(0.48, 0.24, 0.92);
uniform vec3 painted_cool_shade = vec3(0.16, 0.24, 0.92);
uniform float painted_tint_strength : hint_range(0.0, 1.0) = 0.30;
uniform float painted_mid_tint : hint_range(0.0, 1.0) = 0.20;
uniform vec3 painted_rim_color : source_color = vec3(1.0, 0.88, 0.66);
uniform float painted_rim_strength : hint_range(0.0, 0.6) = 0.12;

varying vec3 v_strand_tangent_vs;
varying vec3 v_card_normal_vs;
varying float v_shift;
varying float v_ao;
varying vec3 f_lpw;

void vertex() {
	if (inertia_tip_weight > 0.001) {
		float tip_w = smoothstep(0.25, 0.95, UV.y) * inertia_tip_weight;
		vec3 clamped = clamp(inertia_offset, vec3(-0.024), vec3(0.024));
		VERTEX += clamped * (tip_w * tip_w);
	}
	if (floor_clamp_weight > 0.001) {
		float world_y = (MODEL_MATRIX * vec4(VERTEX, 1.0)).y;
		float clamp_knee = 0.008;
		float y_rel = world_y - floor_clamp_y;
		if (y_rel < clamp_knee) {
			float target_y = floor_clamp_y + clamp_knee * exp(max((y_rel - clamp_knee) / clamp_knee, -20.0));
			float lift = (target_y - world_y) * floor_clamp_weight;
			VERTEX += inverse(mat3(MODEL_MATRIX)) * vec3(0.0, lift, 0.0);
		}
	}
}

float kajiya_kay_lobe(vec3 T, vec3 V, vec3 L, float power) {
	vec3 H = normalize(L + V);
	float dot_th = clamp(dot(T, H), -1.0, 1.0);
	float sin_th = sqrt(max(0.0, 1.0 - dot_th * dot_th));
	float dir_atten = smoothstep(-1.0, 0.0, dot_th);
	return dir_atten * pow(sin_th, power);
}

void fragment() {
	if (ttsim_is_hidden_discard(FRAGCOORD.xy)) {
		discard;
	}

	f_lpw = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;

	// Distance-aware alpha coverage boost prevents mipmap thinning at isometric tabletop zoom (msaa=0).
	float raw_alpha = texture(hair_alpha_tex, UV).r;
	float mip_level = clamp(length(fwidth(UV)) * 256.0, 0.0, 1.0);
	float alpha = clamp(raw_alpha * (1.0 + mip_level * alpha_mip_boost), 0.0, 1.0);
	ALPHA = alpha;
	ALPHA_SCISSOR_THRESHOLD = ttsim_painted
		? mix(alpha_scissor_threshold * 0.84, alpha_scissor_threshold * 0.78, mip_level)
		: alpha_scissor_threshold;
	ALPHA_ANTIALIASING_EDGE = ttsim_painted
		? max(alpha_aa_edge, mix(0.32, alpha_aa_edge, mip_level))
		: alpha_aa_edge;

	float ao = 1.0;
	float strand_var = 1.0;
	v_shift = 0.0;
	if (has_hair_ao_id_tex) {
		vec3 flow_ao = texture(hair_ao_id_tex, UV).rgb;
		ao = flow_ao.r;
		v_shift = (flow_ao.g - 0.5) * 0.45;
		strand_var = mix(0.92, 1.08, flow_ao.b);
	}
	v_ao = ao;

	vec3 grad = vec3(1.0);
	if (use_root_tip_gradient) {
		grad = mix(root_color_tint.rgb, tip_color_tint.rgb, smoothstep(0.05, 0.92, UV.y));
	}
	vec3 card_albedo = texture(hair_albedo_tex, UV).rgb;
	vec3 col = hair_color.rgb * card_albedo * grad * strand_var * mix(0.75, 1.0, ao);
	if (ttsim_painted) {
		col = ttsim_albedo_knee(col, painted_saturation, painted_knee);
	}
	ALBEDO = col;

	if (has_hair_normal_tex) {
		NORMAL_MAP = texture(hair_normal_tex, UV).rgb;
		NORMAL_MAP_DEPTH = normal_strength;
	}
	vec3 n_flip = FRONT_FACING ? NORMAL : -NORMAL;
	v_card_normal_vs = normalize(n_flip);
	v_strand_tangent_vs = normalize(BINORMAL);

	METALLIC = 0.0;
	ROUGHNESS = roughness_value;
	SPECULAR = specular_value;

	if (ttsim_painted) {
		float ndotv = clamp(abs(dot(v_card_normal_vs, normalize(VIEW))), 0.0, 1.0);
		float pale = clamp(dot(col, TTSIM_LUMA), 0.0, 1.0);
		float rim_keep = ttsim_use_light_pool() ? TTSIM_POOL_RIM_KEEP : 1.0;
		float rim = pow(1.0 - ndotv, 3.0) * painted_rim_strength * mix(1.0, 0.48, pale) * rim_keep;
		EMISSION = mix(painted_rim_color, col * 1.45, 0.50) * rim * ttsim_ambient_tint() * mix(0.7, 1.0, ao);
	}
}

void light() {
	vec3 N = normalize(v_card_normal_vs);
	vec3 T_base = normalize(v_strand_tangent_vs);
	vec3 L = normalize(LIGHT);
	vec3 V = normalize(VIEW);

	if (ttsim_painted && LIGHT_IS_DIRECTIONAL && ttsim_use_light_pool()) {
		vec3 p_diff;
		vec3 p_spec;
		vec3 src_ws;
		vec3 lit_col;
		float reach;
		float toward;
		float facing;
		ttsim_pool_lighting(
			f_lpw, N, V, INV_VIEW_MATRIX,
			p_diff, p_spec, src_ws, lit_col, reach, toward, facing
		);
		DIFFUSE_LIGHT += p_diff * mix(0.74, 1.0, v_ao);
		SPECULAR_LIGHT += p_spec * mix(0.75, 1.0, v_ao);

		// Warm firelight Kajiya-Kay ribbon sheen toward the hearth.
		vec3 pool_l_vs = normalize((VIEW_MATRIX * vec4(src_ws, 0.0)).xyz);
		vec3 T1 = normalize(T_base + N * (primary_shift + v_shift));
		vec3 T2 = normalize(T_base + N * (secondary_shift + v_shift));
		float s1 = kajiya_kay_lobe(T1, V, pool_l_vs, primary_power) * primary_strength;
		float s2 = kajiya_kay_lobe(T2, V, pool_l_vs, secondary_power) * secondary_strength;
		SPECULAR_LIGHT += lit_col * (vec3(1.0, 0.94, 0.84) * s1 + ALBEDO * s2 * 1.30)
			* v_ao * reach * 0.95;
	} else {
		// Soft wrapped stylized hair diffuse (avoids harsh flat-card black backfaces)
		float wrap_n = clamp((dot(N, L) + 0.45) / 1.45, 0.0, 1.0);
		float fiber_diff = sqrt(max(0.0, 1.0 - pow(dot(T_base, L), 2.0)));
		float diff = mix(wrap_n, fiber_diff, 0.42);

		// Dual-lobe shifted Kajiya-Kay ribbon highlights
		vec3 T1 = normalize(T_base + N * (primary_shift + v_shift));
		vec3 T2 = normalize(T_base + N * (secondary_shift + v_shift));
		float spec1 = kajiya_kay_lobe(T1, V, L, primary_power) * primary_strength;
		float spec2 = kajiya_kay_lobe(T2, V, L, secondary_power) * secondary_strength;

		// Backlit translucent hair rim glow
		float rim = pow(1.0 - abs(dot(N, V)), 2.8) * pow(clamp(dot(V, -L), 0.0, 1.0), 1.8) * backlit_rim_strength;

		vec3 light_energy = LIGHT_COLOR / PI;
		vec3 primary_tint = mix(vec3(1.0, 0.96, 0.90), ALBEDO * 1.85 + vec3(0.08), 0.58);

		if (ttsim_painted) {
			float t = diff * ATTENUATION;
			vec3 bw = ttsim_band_weights(t, painted_band_edges, painted_band_soft);
			float band_val = painted_shade_gain * bw.x + painted_mid_gain * bw.y + painted_lit_gain * bw.z;
			float hair_diff = mix(t * painted_lit_gain + painted_shade_gain * 0.40 * (1.0 - t), band_val, 0.80);
			DIFFUSE_LIGHT += light_energy * (hair_diff + rim * ATTENUATION * 0.85) * mix(0.74, 1.0, v_ao);

			vec3 shade_t = ttsim_shade_tint(
				ALBEDO,
				painted_warm_shade,
				painted_cool_shade,
				painted_tint_strength,
				0.28
			);
			SPECULAR_LIGHT += light_energy * shade_t * (bw.x + painted_mid_tint * bw.y) * mix(0.75, 1.0, v_ao);
			vec3 kk = (primary_tint * spec1 + ALBEDO * spec2 * 1.30) * 0.85;
			SPECULAR_LIGHT += light_energy * ATTENUATION * kk * v_ao;
		} else {
			if (stylized_shading) {
				diff = smoothstep(0.10, 0.72, diff) * 0.65 + diff * 0.35;
			}
			vec3 incident = light_energy * ATTENUATION;
			DIFFUSE_LIGHT += incident * (diff + rim) * mix(0.72, 1.0, v_ao);
			SPECULAR_LIGHT += incident * (primary_tint * spec1 + ALBEDO * spec2 * 1.35) * v_ao;
		}
	}
}
