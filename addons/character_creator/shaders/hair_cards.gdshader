shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, alpha_to_coverage;

// Stylized Painterly Alpha Hair-Card, Eyebrow & Eyelash Shader (Godot 4.8 Mobile Metal + Forward+)
// Features:
//   - Crisp MSAA Alpha-to-Coverage scissor anti-aliasing (ZERO sandy ALPHA_HASH_SCALE static noise!)
//   - Distance-aware mipmap coverage boost (zero balding at distance)
//   - Dual-lobe shifted Kajiya-Kay stylized ribbon specular (primary cool sheen + secondary colored lobe)
//   - Root-to-tip AO darkening, per-strand tonal variation, backlit rim, double-sided normal flip

uniform vec4 hair_color : source_color = vec4(0.28, 0.16, 0.09, 1.0);
uniform vec4 root_color_tint : source_color = vec4(0.84, 0.78, 0.74, 1.0);
uniform vec4 tip_color_tint : source_color = vec4(1.12, 1.08, 1.02, 1.0);

uniform sampler2D hair_albedo_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D hair_alpha_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D hair_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool has_hair_normal_tex = false;
uniform sampler2D hair_ao_id_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool has_hair_ao_id_tex = false;

uniform float alpha_scissor_threshold : hint_range(0.05, 0.95) = 0.38;
uniform float alpha_aa_edge : hint_range(0.0, 0.6) = 0.22;
uniform float alpha_mip_boost : hint_range(0.0, 0.8) = 0.28;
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

varying vec3 v_strand_tangent_vs;
varying vec3 v_card_normal_vs;
varying float v_shift;
varying float v_ao;

float kajiya_kay_lobe(vec3 T, vec3 V, vec3 L, float power) {
	vec3 H = normalize(L + V);
	float dot_th = clamp(dot(T, H), -1.0, 1.0);
	float sin_th = sqrt(max(0.0, 1.0 - dot_th * dot_th));
	float dir_atten = smoothstep(-1.0, 0.0, dot_th);
	return dir_atten * pow(sin_th, power);
}

void fragment() {
	// Distance-aware alpha coverage boost prevents mipmap thinning on fine strands
	float raw_alpha = texture(hair_alpha_tex, UV).r;
	float mip_level = clamp(length(fwidth(UV)) * 256.0, 0.0, 1.0);
	float alpha = clamp(raw_alpha * (1.0 + mip_level * alpha_mip_boost), 0.0, 1.0);
	ALPHA = alpha;
	ALPHA_SCISSOR_THRESHOLD = alpha_scissor_threshold;
	ALPHA_ANTIALIASING_EDGE = alpha_aa_edge;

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
	ALBEDO = hair_color.rgb * card_albedo * grad * strand_var * mix(0.75, 1.0, ao);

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
}

void light() {
	vec3 N = normalize(v_card_normal_vs);
	vec3 T_base = normalize(v_strand_tangent_vs);
	vec3 L = normalize(LIGHT);
	vec3 V = normalize(VIEW);

	// Soft wrapped stylized hair diffuse (avoids harsh flat-card black backfaces)
	float wrap_n = clamp((dot(N, L) + 0.45) / 1.45, 0.0, 1.0);
	float fiber_diff = sqrt(max(0.0, 1.0 - pow(dot(T_base, L), 2.0)));
	float diff = mix(wrap_n, fiber_diff, 0.42);
	if (stylized_shading) {
		diff = smoothstep(0.10, 0.72, diff) * 0.65 + diff * 0.35;
	}

	// Dual-lobe shifted Kajiya-Kay ribbon highlights
	vec3 T1 = normalize(T_base + N * (primary_shift + v_shift));
	vec3 T2 = normalize(T_base + N * (secondary_shift + v_shift));
	float spec1 = kajiya_kay_lobe(T1, V, L, primary_power) * primary_strength;
	float spec2 = kajiya_kay_lobe(T2, V, L, secondary_power) * secondary_strength;

	// Backlit translucent hair rim glow
	float rim = pow(1.0 - abs(dot(N, V)), 2.8) * pow(clamp(dot(V, -L), 0.0, 1.0), 1.8) * backlit_rim_strength;

	vec3 incident = LIGHT_COLOR * ATTENUATION / PI;
	DIFFUSE_LIGHT += incident * (diff + rim) * mix(0.72, 1.0, v_ao);
	vec3 primary_tint = mix(vec3(1.0, 0.96, 0.90), ALBEDO * 1.85 + vec3(0.08), 0.58);
	SPECULAR_LIGHT += incident * (primary_tint * spec1 + ALBEDO * spec2 * 1.35) * v_ao;
}
