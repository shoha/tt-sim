shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, alpha_to_coverage, specular_disabled, ambient_light_disabled;

// Production Strict Matte Gouache Hair Cards, Beards, & Tabletop Eyebrows/Lashes Shader.
// Replaces glossy Kajiya-Kay highlights with stepped painted gouache ribbon bands, bind-space
// p_noise/be_cut brush clumps, subtle fwidth(NORMAL) crease ink, distance-adaptive alpha coverage,
// live PainterScene Season/Mood coupling, light pools, and inline painter_air_apply — while
// preserving GM-hidden Bayer hidden_fade, tip inertia, and supine collapse floor clamping.

#include "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"

uniform vec4 hair_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 root_color_tint : source_color = vec4(0.82, 0.76, 0.72, 1.0);
uniform vec4 tip_color_tint : source_color = vec4(1.10, 1.06, 1.00, 1.0);

uniform sampler2D hair_albedo_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D hair_alpha_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D hair_ao_id_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool has_hair_ao_id_tex = false;

uniform float alpha_scissor_threshold : hint_range(0.05, 0.95) = 0.22;
uniform float alpha_aa_edge : hint_range(0.0, 0.6) = 0.26;
uniform float alpha_mip_boost : hint_range(0.0, 1.5) = 0.75;
uniform bool use_root_tip_gradient = true;
// True for bold tabletop eyebrows/eyelashes (extra face shadow protection & thicker alpha fill).
uniform bool is_facial_hair_card = false;
uniform float fold_ink_strength : hint_range(0.0, 0.6) = 0.16;
uniform bool use_vertex_color = false;

uniform bool stylized_shading = true;
uniform bool ttsim_painted = true;
// Per-instance dynamic motion & tint (slots 5..7 -> 8/16 total; matches garment_painted.gdshader).
instance uniform vec4 instance_inertia = vec4(0.0, 0.0, 0.0, 1.0);
instance uniform vec4 instance_floor_clamp = vec4(0.0, 0.004, 0.0, 0.0);
instance uniform vec4 tint_0 : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float inertia_tip_weight : hint_range(0.0, 1.0) = 0.0;

group_uniforms painted_look;
uniform float saturation : hint_range(0.6, 1.6) = 1.08;
uniform float knee : hint_range(0.4, 1.0) = 0.72;

varying vec3 v_wp;
varying vec3 f_shd;
varying vec3 f_mid;
varying vec3 f_lit;
varying vec3 f_n;
varying float f_wob;
varying float f_ribbon;

void vertex() {
	if (inertia_tip_weight > 0.001) {
		float tip_w = smoothstep(0.25, 0.95, UV.y) * inertia_tip_weight;
		vec3 clamped = clamp(instance_inertia.xyz, vec3(-0.024), vec3(0.024));
		VERTEX += clamped * (tip_w * tip_w);
	}
	float floor_clamp_weight = instance_floor_clamp.x;
	float floor_clamp_y = instance_floor_clamp.y;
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
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (ttsim_is_hidden_discard(FRAGCOORD.xy)) {
		discard;
	}

	float raw_alpha = texture(hair_alpha_tex, UV).r;
	float mip_level = clamp(length(fwidth(UV)) * 220.0, 0.0, 1.0);
	float boost = is_facial_hair_card ? (1.25 + mip_level * 1.15) : (1.08 + mip_level * alpha_mip_boost);
	float alpha = clamp(raw_alpha * boost, 0.0, 1.0);
	ALPHA = alpha;
	ALPHA_SCISSOR_THRESHOLD = is_facial_hair_card
		? mix(0.18, 0.12, mip_level)
		: mix(alpha_scissor_threshold, alpha_scissor_threshold * 0.72, mip_level);
	ALPHA_ANTIALIASING_EDGE = alpha_aa_edge;

	float ao = 1.0;
	float strand_var = 1.0;
	if (has_hair_ao_id_tex) {
		vec3 flow_ao = texture(hair_ao_id_tex, UV).rgb;
		ao = flow_ao.r;
		strand_var = mix(0.92, 1.08, flow_ao.b);
	}

	vec3 grad = vec3(1.0);
	if (use_root_tip_gradient) {
		grad = mix(root_color_tint.rgb, tip_color_tint.rgb, smoothstep(0.06, 0.90, UV.y));
	}
	vec3 card_alb = mix(vec3(1.0), texture(hair_albedo_tex, UV).rgb, is_facial_hair_card ? 0.35 : 0.65);
	vec3 base_tint = use_vertex_color ? (COLOR.rgb * tint_0.rgb) : (hair_color.rgb * tint_0.rgb);
	vec3 col = base_tint * card_alb * grad * strand_var * mix(0.80, 1.0, ao);

	// Bind/UV-space gouache brushstroke clumps + subtle clump crease ink.
	float pn = p_noise(vec3(UV * vec2(7.0, 3.5), 2.1));
	float streak = be_cut(vec2(UV.y * 4.5, UV.x * 10.0));
	float brush_mod = clamp(0.5 + (pn - 0.5) * 0.55 + streak * 0.14, 0.0, 1.0);

	vec3 n_flip = FRONT_FACING ? normalize(NORMAL) : -normalize(NORMAL);
	float fold_ink = is_facial_hair_card
		? 0.0
		: smoothstep(0.24, 0.68, length(fwidth(n_flip))) * fold_ink_strength;

	// Stepped AvatarKit-style painted gouache hair ribbon highlight across upper crown.
	f_ribbon = is_facial_hair_card
		? 0.0
		: (smoothstep(0.16, 0.24, UV.y) * (1.0 - smoothstep(0.38, 0.48, UV.y)) * ao);

	col = ttsim_albedo_knee(col, saturation, knee);
	float protect = is_facial_hair_card ? 0.52 : 0.10;
	vec3 s_col;
	vec3 m_col;
	vec3 l_col;
	ttsim_gouache_ramp(col, brush_mod, (1.0 - ao) * 0.18 + fold_ink, protect, s_col, m_col, l_col);
	f_shd = s_col;
	f_mid = m_col;
	f_lit = l_col;
	f_n = n_flip;
	f_wob = pn;

	ALBEDO = vec3(1.0);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
}

void light() {
	vec3 n = normalize(f_n);
	vec3 l = normalize(LIGHT);

	if (LIGHT_IS_DIRECTIONAL) {
		vec3 col = ttsim_gouache_eval_directional(
			n, l, ATTENUATION,
			f_shd, f_mid, f_lit,
			f_wob, vec2(-0.08, 0.44), 0.10, is_facial_hair_card ? 0.35 : 0.72,
			v_wp, INV_VIEW_MATRIX, PROJECTION_MATRIX
		);
		if (f_ribbon > 0.01) {
			vec4 lit_tint = ttsim_mood_lit();
			float sun_face = smoothstep(0.10, 0.45, dot(n, l)) * ATTENUATION;
			vec3 ribbon_col = mix(f_lit * 1.16, lit_tint.rgb * 0.96, 0.32);
			col = mix(col, ribbon_col, f_ribbon * sun_face * 0.32);
		}
		DIFFUSE_LIGHT += col;
	} else {
		float d = max(dot(n, l), 0.0) * ATTENUATION;
		DIFFUSE_LIGHT += f_mid * d * (LIGHT_COLOR / PI) * 0.55;
	}
}
