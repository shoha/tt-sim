shader_type spatial;
render_mode cull_back, depth_draw_opaque, specular_disabled, ambient_light_disabled;

// Production Strict Matte Gouache Warm-Hemoglobin Skin, Multi-Style 2D Face Atlas Array &
// Garment Cutout Shader for tt-sim (H4 Planar Tabletop Head):
//   - Strict matte gouache (ROUGHNESS = 1.0, SPECULAR = 0.0, METALLIC = 0.0): zero satin/wet glare
//   - Warm hemoglobin shadow shading + hue-adaptive 3-zone facial warmth (cheeks, nose bridge/tip,
//     forehead, chin, ears) tested across pale, peach, olive, Deep Brown (#6b412a), & Cool Sage (#9bb4a0)
//   - Shared 3-layer sampler2DArray face atlas & R/G/B mask (0=minimal_mini, 1=graphic_cel,
//     2=sculpted_iconic) with per-style H4 band tuning on ONE shared ShaderMaterial (+0 draw calls!)
//   - Exactly 10/16 instance uniforms total (slots 0..9; TokenGhost pins 14..15):
//     face_state.w packs mark_idx (0..16, max 31) + style_idx (0..2) * 32
//   - Preserves live PR #16 Season/Air globals, light pools, GM-hidden Bayer fade, and UV0 cutout

#include "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"

// Per-instance body & 2D face tint/expression/mark/style state (slots 5..9 -> 10/16 total).
instance uniform vec4 skin_color : source_color = vec4(0.88, 0.68, 0.53, 1.0);
instance uniform vec4 face_eye_color : source_color = vec4(0.18, 0.48, 0.88, 1.0);
instance uniform vec4 face_brow_color : source_color = vec4(0.28, 0.17, 0.11, 1.0);
// Packed 2D face state:
//   xy = atlas tile (col, row)
//   z  = arcane eye glow [0..1.5]
//   w  = packed mark_idx (0=none, 1..16, max 31) + face_style_index (0..2) * 32.0
instance uniform vec4 face_state = vec4(0.0, 0.0, 0.0, 0.0);
instance uniform vec4 face_mark_color : source_color = vec4(0.66, 0.27, 0.22, 1.0);

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap, repeat_enable;
uniform bool has_albedo_texture = false;
uniform bool stylized_shading = true;
uniform bool ttsim_painted = true;

group_uniforms face_atlas_2d;
uniform sampler2DArray face_atlas_tex : source_color, hint_default_transparent, filter_linear_mipmap, repeat_disable;
uniform sampler2DArray face_atlas_mask : hint_default_transparent, filter_linear_mipmap, repeat_disable;
uniform bool face_atlas_enabled = false;
uniform vec2 face_atlas_grid = vec2(4.0, 2.0);
uniform sampler2D face_marks_tex : source_color, hint_default_transparent, filter_linear_mipmap, repeat_disable;
uniform bool face_marks_enabled = false;
uniform vec2 face_marks_grid = vec2(4.0, 4.0);
uniform float face_mip_bias : hint_range(-1.5, 0.5) = -0.35;

group_uniforms head_landmarks;
uniform float uv2_eye_v = 0.3900;
uniform float uv2_nose_v = 0.6521;
uniform float uv2_mouth_v = 0.7970;
uniform float uv2_eye_u_left = 0.2831;

group_uniforms skin_detail;
uniform sampler2D face_detail_texture : source_color, hint_default_white, filter_linear_mipmap, repeat_disable;
uniform bool has_face_detail_texture = false;
uniform sampler2D cavity_ao_texture : hint_default_white, filter_linear_mipmap, repeat_disable;
uniform bool has_cavity_ao_texture = false;
uniform float cavity_ao_strength : hint_range(0.0, 1.0) = 0.34;

uniform vec3 warm_shadow_tint : source_color = vec3(0.82, 0.48, 0.42);
uniform vec3 sss_terminator_tint : source_color = vec3(0.95, 0.44, 0.30);

group_uniforms painted_look;
uniform float saturation : hint_range(0.6, 1.6) = 1.08;
uniform float knee : hint_range(0.4, 1.0) = 0.80;
uniform vec2 band_edges = vec2(0.07, 0.52);
uniform float band_soft : hint_range(0.02, 0.25) = 0.11;

// Grayscale UV0 cutout mask: WHITE (>= cutout_threshold) hides covered skin.
uniform sampler2D cutout_mask : hint_default_black, filter_linear, repeat_disable;
uniform float cutout_threshold : hint_range(0.0, 1.0) = 0.5;
uniform bool cutout_enabled = true;

varying vec3 v_wp;
varying vec3 f_shd;
varying vec3 f_mid;
varying vec3 f_lit;
// Packed fragment->light state:
//   f_light_a: x = pn wobble, y = face_band_soft, z = face_cast_amount, w = sss_strength
//   f_light_b: xy = style band_edges, z = face_flag, w = face_grain_amt
varying vec4 f_light_a;
varying vec4 f_light_b;

// Hue- & luminance-adaptive 3-zone facial warmth anchored to H4's exact UV2 landmarks:
//   - Pale/peach -> lively rosy coral-peach cheek & nose warmth
//   - Deep Brown (#6b412a) -> rich warm plum-terracotta (zero chalky pink)
//   - Cool Sage (#9bb4a0) -> soft warm apricot-sage bloom (zero muddy orange)
vec3 ttsim_apply_3zone_warmth(
	vec3 skin_lin,
	vec2 uv2,
	float strength,
	float cheek_scale,
	float nose_scale
) {
	float edge_x = smoothstep(0.018, 0.14, uv2.x) * smoothstep(0.982, 0.86, uv2.x);
	float edge_y = smoothstep(0.018, 0.14, uv2.y) * smoothstep(0.982, 0.86, uv2.y);
	float env = edge_x * edge_y * strength;
	if (env <= 0.001) {
		return skin_lin;
	}

	float lum = max(dot(skin_lin, TTSIM_LUMA), 0.025);
	float cool_sage = clamp((skin_lin.g - skin_lin.r) * 3.8, 0.0, 1.0);

	vec3 human_rosy = mix(
		skin_lin * vec3(1.22, 0.69, 0.60),
		vec3(0.74, 0.18, 0.15) * clamp(lum * 1.72, 0.12, 1.12),
		0.36
	);
	vec3 sage_rosy = skin_lin * vec3(1.22, 0.86, 0.78) + vec3(0.035, 0.008, 0.004) * lum;
	vec3 rosy_target = mix(human_rosy, sage_rosy, cool_sage);
	vec3 sunlit_target = skin_lin * vec3(1.06, 1.03, 0.94) + vec3(0.014) * lum;

	// Cheek blush anchored cleanly below H4 eyes & beside the carved planar nose.
	float cheek_v = mix(uv2_eye_v, uv2_nose_v, 0.60);
	float cheek_u_l = clamp(uv2_eye_u_left - 0.045, 0.16, 0.30);
	float cheek_u_r = 1.0 - cheek_u_l;
	vec2 ch_rad = vec2(0.145, 0.095) * mix(1.0, 0.88, clamp(cheek_scale - 1.0, 0.0, 0.5));
	vec2 dl = (uv2 - vec2(cheek_u_l, cheek_v)) / ch_rad;
	vec2 dr = (uv2 - vec2(cheek_u_r, cheek_v)) / ch_rad;
	float ch_l = exp(-dot(dl, dl) * 1.35);
	float ch_r = exp(-dot(dr, dr) * 1.35);

	// Soft nose bridge & tip warmth anchored to H4's nose tip/base.
	vec2 dn = (uv2 - vec2(0.500, uv2_nose_v - 0.035)) / vec2(0.095, 0.070);
	float nose_w = exp(-dot(dn, dn) * 1.6);

	float blush_m = clamp(
		max(ch_l, ch_r) * 0.44 * cheek_scale + nose_w * 0.24 * nose_scale, 0.0, 0.66
	);
	vec3 col = mix(skin_lin, rosy_target, blush_m * env);

	// Sunlit upper forehead lift above brows.
	float fore_v = max(uv2_eye_v - 0.22, 0.12);
	vec2 df = (uv2 - vec2(0.500, fore_v)) / vec2(0.28, 0.13);
	col = mix(col, sunlit_target, exp(-dot(df, df)) * 0.32 * env);

	// Subtle warm chin-tip vitality below mouth.
	float chin_v = min(uv2_mouth_v + 0.115, 0.93);
	vec2 dc = (uv2 - vec2(0.500, chin_v)) / vec2(0.13, 0.068);
	col = mix(col, rosy_target, exp(-dot(dc, dc)) * 0.16 * env);

	return col;
}

// Legacy UV0 fallback warmth for non-UV2 meshes when face_atlas_enabled is false.
vec3 ttsim_apply_skin_face_warmth(vec3 albedo, vec2 uv, float table_lod) {
	float u = uv.x;
	float dv = abs(uv.y - 0.5168);
	vec3 warm_blush = vec3(0.88, 0.34, 0.28);
	vec2 ch_p = vec2((u - 0.873) / 0.020, (dv - 0.048) / 0.022);
	float cheek_m = smoothstep(1.0, 0.0, length(ch_p));
	albedo = mix(albedo, mix(albedo, warm_blush, 0.62), cheek_m * (0.14 + 0.12 * table_lod));
	vec2 nt_p = vec2((u - 0.871) / 0.010, dv / 0.011);
	float nose_tip = smoothstep(1.0, 0.0, length(nt_p));
	albedo = mix(albedo, mix(albedo, warm_blush, 0.45), nose_tip * (0.10 + 0.08 * table_lod));
	return albedo;
}

void vertex() {
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (ttsim_is_hidden_discard(FRAGCOORD.xy)) {
		discard;
	}
	if (cutout_enabled && texture(cutout_mask, UV).r >= cutout_threshold) {
		discard;
	}

	vec3 albedo = skin_color.rgb;
	if (has_albedo_texture) {
		albedo *= texture(albedo_texture, UV).rgb;
	}

	float packed_w = max(floor(face_state.w + 0.5), 0.0);
	int mark_code = int(mod(packed_w, 32.0));
	int style_idx = clamp(int(floor(packed_w / 32.0)), 0, 2);

	// Per-style validated H4 tuning on one shared immutable ShaderMaterial:
	//   0 = minimal_mini (default), 1 = graphic_cel, 2 = sculpted_iconic
	float skin_warmth_strength = 0.74;
	float cheek_blush_scale = 1.05;
	float nose_blush_scale = 0.85;
	float warm_shadow_mix = 0.70;
	float face_band_soft = 0.20;
	float face_cast_amount = 0.13;
	vec2 style_band_edges = vec2(0.05, 0.50);
	float style_sat = 1.06;
	float style_knee = 0.80;
	float sss_strength = 0.082;
	float face_shade_lift = 0.74;
	float face_grain_amt = 0.24;
	if (style_idx == 1) {
		skin_warmth_strength = 0.78;
		cheek_blush_scale = 0.96;
		nose_blush_scale = 0.78;
		warm_shadow_mix = 0.76;
		face_band_soft = 0.14;
		face_cast_amount = 0.15;
		style_band_edges = vec2(0.08, 0.54);
		style_sat = 1.12;
		style_knee = 0.80;
		sss_strength = 0.072;
		face_shade_lift = 0.68;
		face_grain_amt = 0.18;
	} else if (style_idx == 2) {
		skin_warmth_strength = 0.68;
		cheek_blush_scale = 0.84;
		nose_blush_scale = 0.82;
		warm_shadow_mix = 0.74;
		face_band_soft = 0.19;
		face_cast_amount = 0.14;
		style_band_edges = vec2(0.05, 0.50);
		style_sat = 1.05;
		style_knee = 0.81;
		sss_strength = 0.080;
		face_shade_lift = 0.72;
		face_grain_amt = 0.22;
	}

	bool in_face_uv2 = face_atlas_enabled
		&& UV2.x > 0.01 && UV2.x < 0.99
		&& UV2.y > 0.01 && UV2.y < 0.99;

	// UV0 head & ear mask (morph- and animation-invariant on BaseBody UV0 island).
	float dv_head = abs(UV.y - 0.5168);
	float head_uv_mask = smoothstep(0.70, 0.76, UV.x) * (1.0 - smoothstep(0.165, 0.215, dv_head));
	float body_detail_weight = in_face_uv2 ? 0.0 : (1.0 - head_uv_mask);

	if (has_face_detail_texture && body_detail_weight > 0.01) {
		albedo *= mix(vec3(1.0), texture(face_detail_texture, UV).rgb, body_detail_weight);
	}
	if (has_cavity_ao_texture && body_detail_weight > 0.01) {
		float ao = texture(cavity_ao_texture, UV).r;
		vec3 ao_tint = mix(warm_shadow_tint, vec3(1.0), ao);
		albedo *= mix(vec3(1.0), ao_tint, cavity_ao_strength * body_detail_weight);
	}

	float uv2_feather = 0.0;
	if (in_face_uv2) {
		float fx = smoothstep(0.015, 0.13, UV2.x) * smoothstep(0.985, 0.87, UV2.x);
		float fy = smoothstep(0.015, 0.13, UV2.y) * smoothstep(0.985, 0.87, UV2.y);
		uv2_feather = fx * fy;
		albedo = ttsim_apply_3zone_warmth(
			albedo, UV2, skin_warmth_strength, cheek_blush_scale, nose_blush_scale
		);
	} else if (head_uv_mask > 0.05) {
		// Warm ear-rim vitality outside UV2 on BaseBody's UV0 ear islands (u~0.84, dv~0.144).
		vec2 de = vec2((UV.x - 0.840) / 0.046, (dv_head - 0.144) / 0.034);
		float ear_w = exp(-dot(de, de) * 1.45) * head_uv_mask;
		float cool_sage = clamp((albedo.g - albedo.r) * 3.8, 0.0, 1.0);
		vec3 ear_warm = albedo * mix(vec3(1.16, 0.78, 0.72), vec3(1.14, 0.92, 0.82), cool_sage);
		albedo = mix(albedo, ear_warm, ear_w * min(skin_warmth_strength, 1.0) * 0.42);
	}

	float face_art_alpha = 0.0;
	vec3 emit_col = vec3(0.0);

	if (in_face_uv2) {
		vec2 face_atlas_tile = face_state.xy;
		float face_arcane_glow = face_state.z;
		vec2 cell_uv = clamp(UV2, vec2(0.012), vec2(0.988));

		// Composite optional UV2 face detail mark (scars, freckles, blush, warpaint, bandage)
		// BEFORE face_atlas_2d and BEFORE ttsim_skin_gouache_ramp() so marks sit naturally under
		// eyes/brows and inherit live Season/Mood shadows, PainterAir, and hidden_fade.
		if (face_marks_enabled && mark_code > 0) {
			int mark_idx = clamp(mark_code - 1, 0, 15);
			vec2 mark_tile = vec2(float(mark_idx % 4), float(mark_idx / 4));
			vec2 mark_uv = (mark_tile + cell_uv) / max(face_marks_grid, vec2(1.0));
			vec4 mark_px = texture(face_marks_tex, mark_uv, face_mip_bias);
			albedo = mix(albedo, mark_px.rgb * face_mark_color.rgb, mark_px.a);
		}

		vec2 atlas_uv = (face_atlas_tile + cell_uv) / max(face_atlas_grid, vec2(1.0));
		vec3 array_uvw = vec3(atlas_uv, float(style_idx));
		vec4 face_px = texture(face_atlas_tex, array_uvw, face_mip_bias);
		vec3 mask_px = texture(face_atlas_mask, array_uvw, face_mip_bias).rgb;

		vec3 art_col = face_px.rgb;
		// R channel: tint neutral iris shading with recipe Eye Color.
		if (mask_px.r > 0.01) {
			float ilum = dot(face_eye_color.rgb, TTSIM_LUMA);
			vec3 eye_sat = max(mix(vec3(ilum), face_eye_color.rgb, 1.24), vec3(0.0));
			vec3 tinted_iris = art_col * eye_sat * 1.68;
			art_col = mix(art_col, tinted_iris, clamp(mask_px.r, 0.0, 1.0));
		}
		// G channel: tint gouache eyebrows with contrast-floored Hair/Brow Color.
		if (mask_px.g > 0.01) {
			vec3 tinted_brow = art_col * face_brow_color.rgb * 1.32;
			art_col = mix(art_col, tinted_brow, clamp(mask_px.g, 0.0, 1.0));
		}
		// B channel: radiant unlit arcane eye luminescence ONLY during cast_spell.
		if (mask_px.b > 0.01 && face_arcane_glow > 0.001) {
			vec3 glow_hue = max(face_eye_color.rgb, vec3(0.08)) + vec3(0.18, 0.22, 0.28) * 0.35;
			emit_col = glow_hue * mask_px.b * face_arcane_glow * max(face_px.a, 0.35) * 0.88;
		}

		albedo = mix(albedo, art_col, face_px.a);
		face_art_alpha = face_px.a;
	} else if (!face_atlas_enabled && head_uv_mask > 0.1) {
		float table_lod = clamp(length(fwidth(UV)) * 92.0, 0.0, 1.0);
		albedo = ttsim_apply_skin_face_warmth(albedo, UV, table_lod);
	}

	// Broad, organic low-frequency UV2 brushstroke wobble on faces so shadow edges curve
	// like hand-painted gouache washes instead of jagged polygon/texel edges.
	float pn_body = p_noise(vec3(UV * 10.0, 0.7));
	float pn_face = mix(
		p_noise(vec3(UV2 * 3.6, 0.7)),
		p_noise(vec3(UV2 * 7.5, 2.3)),
		0.30
	);
	float pn = in_face_uv2 ? mix(pn_body, pn_face, uv2_feather) : pn_body;
	float face_flag = max(uv2_feather, head_uv_mask * 0.65);
	float brush_mod = mix(
		mix(0.45, 0.56, smoothstep(0.25, 0.75, pn)),
		0.50,
		clamp(face_art_alpha + face_flag * 0.5, 0.0, 1.0)
	);

	float eff_sat = mix(saturation, style_sat, face_flag);
	float eff_knee = mix(knee, style_knee, face_flag);
	albedo = ttsim_albedo_knee(
		albedo, mix(eff_sat, 1.04, face_art_alpha), mix(eff_knee, 0.86, face_art_alpha)
	);
	float face_protect = mix(0.0, mix(0.56, 0.74, face_art_alpha), face_flag);

	vec3 s_col;
	vec3 m_col;
	vec3 l_col;
	ttsim_skin_gouache_ramp(
		albedo,
		brush_mod,
		face_protect,
		face_shade_lift,
		warm_shadow_mix * face_flag + 0.44 * (1.0 - face_flag),
		s_col,
		m_col,
		l_col
	);
	f_shd = s_col;
	f_mid = m_col;
	f_lit = l_col;
	f_light_a = vec4(pn, face_band_soft, face_cast_amount, sss_strength);
	f_light_b = vec4(style_band_edges, face_flag, face_grain_amt);

	ALBEDO = vec3(1.0);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
	EMISSION = emit_col;
}

void light() {
	vec3 n = normalize(NORMAL);
	vec3 l = normalize(LIGHT);
	float pn = f_light_a.x;
	float face_band_soft = f_light_a.y;
	float face_cast_amount = f_light_a.z;
	float sss_strength = f_light_a.w;
	vec2 eff_edges = mix(band_edges, f_light_b.xy, f_light_b.z);
	float face_flag = f_light_b.z;
	float face_grain_amt = f_light_b.w;

	if (LIGHT_IS_DIRECTIONAL) {
		float wob = mix(pn, 0.5 + (pn - 0.5) * face_grain_amt, face_flag);
		float bsoft = mix(band_soft, face_band_soft, face_flag);
		float cast_amt = mix(0.68, face_cast_amount, face_flag);
		vec3 col = ttsim_gouache_eval_directional(
			n, l, ATTENUATION,
			f_shd, f_mid, f_lit,
			wob, eff_edges, bsoft, cast_amt,
			v_wp, INV_VIEW_MATRIX, PROJECTION_MATRIX
		);
		float ndl = dot(n, l);
		float term = exp(-pow((ndl - 0.08) / 0.26, 2.0)) * mix(0.45, 1.0, ATTENUATION);
		// Warm subsurface terminator glow adapted so deep brown & cool sage glow harmoniously.
		vec3 sss_col = mix(sss_terminator_tint, f_mid * 1.25 + vec3(0.12, 0.05, 0.03), 0.35);
		col += sss_col * term * mix(0.050, sss_strength, face_flag);
		DIFFUSE_LIGHT += col;
	} else {
		float d = max(dot(n, l), 0.0) * ATTENUATION;
		DIFFUSE_LIGHT += f_mid * d * (LIGHT_COLOR / PI) * 0.65;
	}
}
