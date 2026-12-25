shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, alpha_to_coverage, specular_disabled, ambient_light_disabled;

// Production Strict Matte Gouache Hair Cards, Beards, & Tabletop Eyebrows/Lashes Shader.
// Replaces glossy Kajiya-Kay highlights with stepped painted gouache ribbon bands, bind-space
// p_noise/be_cut brush clumps, subtle fwidth(NORMAL) crease ink, distance-adaptive alpha coverage,
// live PainterScene Season/Mood coupling, light pools, and inline painter_air_apply — while
// preserving GM-hidden Bayer hidden_fade, tip inertia, and supine collapse floor clamping.

#include "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"

uniform vec4 hair_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 root_color_tint : source_color = vec4(0.78, 0.71, 0.68, 1.0);
uniform vec4 tip_color_tint : source_color = vec4(1.12, 1.07, 0.99, 1.0);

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
uniform float fold_ink_strength : hint_range(0.0, 0.6) = 0.26;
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
// Packed matte hair ribbon state: x = enabled & lock AO [0..1], y = lock phase/grain [0..1], z = dry-brush cut.
varying vec3 f_ribbon;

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
	float lock_phase = 0.5;
	float strand_id = 0.5;
	if (has_hair_ao_id_tex) {
		vec3 flow_ao = texture(hair_ao_id_tex, UV).rgb;
		ao = flow_ao.r;
		lock_phase = flow_ao.g;
		strand_id = flow_ao.b;
	}
	float strand_var = mix(0.86, 1.15, strand_id);

	vec3 grad = vec3(1.0);
	if (use_root_tip_gradient) {
		grad = mix(root_color_tint.rgb, tip_color_tint.rgb, smoothstep(0.06, 0.88, UV.y));
	}
	vec3 card_tex = texture(hair_albedo_tex, UV).rgb;
	float card_lum = dot(card_tex, TTSIM_LUMA);
	vec3 card_alb = mix(vec3(1.0), card_tex, is_facial_hair_card ? 0.35 : 0.72);
	vec3 base_tint = use_vertex_color ? (COLOR.rgb * tint_0.rgb) : (hair_color.rgb * tint_0.rgb);
	vec3 col = base_tint * card_alb * grad * strand_var * mix(0.80, 1.0, ao);

	// Bind/UV-space gouache brushstroke clumps + subtle warm/cool lock-to-lock harmonic drift.
	float pn = mix(
		p_noise(vec3(UV * vec2(10.0, 3.6), 2.1)),
		p_noise(vec3(UV * vec2(20.0, 7.0), 5.3)),
		0.32
	);
	float streak = be_cut(vec2(UV.x * 14.0, UV.y * 4.0));
	float brush_mod = clamp(0.5 + (pn - 0.5) * 0.65 + streak * 0.18, 0.0, 1.0);

	vec3 n_flip = FRONT_FACING ? normalize(NORMAL) : -normalize(NORMAL);
	vec3 wn_frag = normalize((INV_VIEW_MATRIX * vec4(n_flip, 0.0)).xyz);
	float under_lock = is_facial_hair_card ? 0.0 : smoothstep(0.24, -0.55, wn_frag.y);
	if (!is_facial_hair_card) {
		float cshift = (strand_id - 0.5) * 0.14;
		col *= vec3(1.0 + cshift, 1.0 + cshift * 0.16, 1.0 - cshift * 0.85);
		col *= mix(vec3(1.0), vec3(0.80, 0.74, 0.77), under_lock * 0.46);
		float base_lum = max(dot(base_tint, TTSIM_LUMA), 0.010);
		float dark_hair = smoothstep(0.06, 0.012, base_lum);
		float ridge = smoothstep(0.60, 0.94, card_lum);
		vec3 dark_hue = max(col, vec3(0.012, 0.009, 0.008));
		col += (dark_hue * 0.42 + vec3(0.0045, 0.0032, 0.0026)) * dark_hair * ridge * (0.45 + 0.55 * pn);
	}

	float fold_ink = is_facial_hair_card
		? 0.0
		: smoothstep(0.20, 0.62, length(fwidth(n_flip))) * fold_ink_strength;
	float valley_ink = is_facial_hair_card
		? 0.0
		: (smoothstep(0.86, 0.58, card_lum) * 0.13 + (1.0 - ao) * 0.18 + under_lock * 0.10);

	float strand_sig = clamp(card_lum * 0.45 + lock_phase * 0.35 + pn * 0.20, 0.0, 1.0);
	f_ribbon = is_facial_hair_card ? vec3(0.0) : vec3(ao, strand_sig, streak);

	col = ttsim_albedo_knee(col, saturation, knee);
	float protect = is_facial_hair_card ? 0.52 : 0.14;
	vec3 s_col;
	vec3 m_col;
	vec3 l_col;
	ttsim_gouache_ramp(col, brush_mod, valley_ink + fold_ink, protect, s_col, m_col, l_col);
	f_shd = s_col;
	f_mid = m_col;
	f_lit = l_col;
	f_n = n_flip;
	f_wob = mix(pn, strand_sig, 0.45);

	ALBEDO = vec3(1.0);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
}

void light() {
	vec3 n = normalize(f_n);
	vec3 l = normalize(LIGHT);
	vec3 v = normalize(VIEW);

	if (LIGHT_IS_DIRECTIONAL) {
		vec3 col = ttsim_gouache_eval_directional(
			n, l, ATTENUATION,
			f_shd, f_mid, f_lit,
			f_wob, vec2(-0.06, 0.44), 0.10, is_facial_hair_card ? 0.35 : 0.72,
			v_wp, INV_VIEW_MATRIX, PROJECTION_MATRIX
		);
		if (f_ribbon.x > 0.01) {
			// Strictly matte dry-brush painted anisotropic gouache crown ribbon highlight
			// matching garment_painted.gdshader hair preset so cards & sculpted hairs unify 1:1.
			vec4 lit_tint = ttsim_mood_lit();
			vec3 h = normalize(l + v);
			vec3 wn = normalize((INV_VIEW_MATRIX * vec4(n, 0.0)).xyz);
			vec3 up_vs = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
			vec3 t_proj = up_vs - n * dot(up_vs, n);
			vec3 t_vs = length(t_proj) > 1e-4 ? normalize(t_proj) : normalize(cross(n, vec3(1.0, 0.0, 0.0)));
			float shift = (f_ribbon.y - 0.5) * 0.46 + f_ribbon.z * 0.14 - 0.14;
			vec3 t_shift = normalize(t_vs + n * shift);
			float tdoth = dot(t_shift, h);
			float aniso = sqrt(max(1.0 - tdoth * tdoth, 0.0));
			float crown_mask = smoothstep(-0.10, 0.46, wn.y);
			float sun_mask = smoothstep(0.05, 0.36, dot(n, l)) * ATTENUATION;
			float lock_break = smoothstep(0.30, 0.74, f_ribbon.y + f_ribbon.z * 0.28);
			float primary_rib = smoothstep(0.76, 0.88, aniso) * (1.0 - smoothstep(0.955, 0.998, aniso) * 0.28);
			float sec_rib = smoothstep(0.60, 0.74, aniso) * (1.0 - smoothstep(0.76, 0.86, aniso)) * 0.34;
			float rib_w = clamp((primary_rib + sec_rib) * crown_mask * sun_mask * lock_break * f_ribbon.x, 0.0, 1.0);
			float h_lum = max(dot(f_lit, TTSIM_LUMA), 0.012);
			float dark_scale = smoothstep(0.010, 0.12, h_lum);
			vec3 warm_hi = f_lit * mix(1.48, 1.24, dark_scale) + vec3(0.018, 0.013, 0.009) * mix(0.32, 1.0, dark_scale);
			vec3 rib_col = mix(warm_hi, lit_tint.rgb * mix(h_lum * 2.4 + 0.018, 0.95, dark_scale), 0.26);
			rib_col = ttsim_albedo_knee(rib_col, 1.06, 0.88);
			col = mix(col, rib_col, rib_w * mix(0.42, 0.52, dark_scale));
		}
		DIFFUSE_LIGHT += col;
	} else {
		float d = max(dot(n, l), 0.0) * ATTENUATION;
		DIFFUSE_LIGHT += f_mid * d * (LIGHT_COLOR / PI) * 0.55;
	}
}
