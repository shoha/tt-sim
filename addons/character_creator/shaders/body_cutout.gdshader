shader_type spatial;
render_mode cull_back, depth_draw_opaque, specular_disabled, ambient_light_disabled;

// Production Strict Matte Gouache Skin & Garment Cutout Shader for tt-sim.
//   - Strict matte gouache (ROUGHNESS = 1.0, SPECULAR = 0.0, METALLIC = 0.0): zero satin/wet glare
//   - Warm sunlit gouache skin tones + gentle modular face blush/nose/lip warmth (kept clean for
//     Ticket 37's UV2 2D painted face atlas integration) + coral terminator blush
//   - Live PainterScene Season/Mood shade & lit coupling + light pools + inline painter_air_apply
//   - Preserves UV0 garment cutout_mask and GM-hidden Bayer hidden_fade

#include "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"

uniform vec4 skin_color : source_color = vec4(0.88, 0.68, 0.53, 1.0);
uniform sampler2D albedo_texture : source_color, filter_linear_mipmap, repeat_enable;
uniform bool has_albedo_texture = false;
uniform bool stylized_shading = true;
uniform bool ttsim_painted = true;

uniform sampler2D face_detail_texture : source_color, hint_default_white, filter_linear_mipmap, repeat_disable;
uniform bool has_face_detail_texture = false;
uniform sampler2D cavity_ao_texture : hint_default_white, filter_linear_mipmap, repeat_disable;
uniform bool has_cavity_ao_texture = false;
uniform float cavity_ao_strength : hint_range(0.0, 1.0) = 0.42;

uniform vec3 warm_shadow_tint : source_color = vec3(0.82, 0.48, 0.42);
uniform vec3 sss_terminator_tint : source_color = vec3(0.95, 0.42, 0.28);

group_uniforms painted_look;
uniform float saturation : hint_range(0.6, 1.6) = 1.08;
uniform float knee : hint_range(0.4, 1.0) = 0.78;
uniform vec2 band_edges = vec2(0.05, 0.50);
uniform float band_soft : hint_range(0.02, 0.25) = 0.11;

// Grayscale UV0 cutout mask: WHITE (>= cutout_threshold) hides covered skin.
uniform sampler2D cutout_mask : hint_default_black, filter_linear, repeat_disable;
uniform float cutout_threshold : hint_range(0.0, 1.0) = 0.5;
uniform bool cutout_enabled = true;

varying vec3 v_wp;
varying vec3 f_shd;
varying vec3 f_mid;
varying vec3 f_lit;
varying float f_wob;
varying float f_is_face;

// Modular UV0 gouache facial warmth (cheek blush, warm nose tip, under-nose shadow, upper lash
// framing, terracotta lips) calibrated for BaseBody UV0 front-face landmarks.
vec3 ttsim_apply_skin_face_warmth(vec3 albedo, vec2 uv, float table_lod) {
	float u = uv.x;
	float dv = abs(uv.y - 0.5168);
	vec3 ink_umber = vec3(0.11, 0.055, 0.075);
	vec3 warm_blush = vec3(0.88, 0.34, 0.28);
	vec3 lip_terra = mix(albedo * vec3(0.86, 0.54, 0.50), vec3(0.76, 0.30, 0.28), 0.52);

	// 1. Rosy gouache cheek blush.
	vec2 ch_p = vec2((u - 0.873) / 0.020, (dv - 0.048) / 0.022);
	float cheek_m = smoothstep(1.0, 0.0, length(ch_p));
	albedo = mix(albedo, mix(albedo, warm_blush, 0.62), cheek_m * (0.14 + 0.12 * table_lod));

	// 2. Warm sunlit nose tip + subtle under-nose shadow wedge.
	vec2 nt_p = vec2((u - 0.871) / 0.010, dv / 0.011);
	float nose_tip = smoothstep(1.0, 0.0, length(nt_p));
	albedo = mix(albedo, mix(albedo, warm_blush, 0.45), nose_tip * (0.10 + 0.08 * table_lod));

	vec2 un_p = vec2((u - 0.884) / 0.0085, dv / 0.0125);
	float under_nose = smoothstep(1.0, 0.15, length(un_p));
	albedo = mix(albedo, albedo * vec3(0.62, 0.44, 0.44), under_nose * (0.18 + 0.22 * table_lod));

	// 3. Dark-umber upper-lash eyeliner arc thickening cleanly at tabletop ortho zoom.
	float lash_thick = mix(0.0038, 0.0082, table_lod);
	float lash_arch = 0.8375 - 0.0040 * cos(clamp((dv - 0.0335) / 0.010, -1.0, 1.0) * 1.57);
	float lash_u = 1.0 - smoothstep(lash_thick * 0.35, lash_thick, abs(u - lash_arch));
	float lash_v = 1.0 - smoothstep(0.0085, 0.0130, abs(dv - 0.0338));
	albedo = mix(albedo, ink_umber, lash_u * lash_v * clamp(0.42 + 0.44 * table_lod, 0.0, 0.88));

	// 4. Soft brow-ridge warmth.
	vec2 br_p = vec2((u - 0.822) / 0.0085, (dv - 0.033) / 0.017);
	float brow_shd = smoothstep(1.0, 0.15, length(br_p));
	albedo = mix(albedo, albedo * vec3(0.76, 0.62, 0.62), brow_shd * (0.14 + 0.18 * table_lod));

	// 5. Warm terracotta gouache lips & crisp mouth-part crease.
	vec2 lip_p = vec2((u - 0.909) / mix(0.0075, 0.0105, table_lod), dv / 0.0175);
	float lip_m = smoothstep(1.0, 0.15, length(lip_p));
	albedo = mix(albedo, lip_terra, lip_m * (0.34 + 0.22 * table_lod));

	float mouth_h = mix(0.0020, 0.0044, table_lod);
	float mouth_u = 1.0 - smoothstep(mouth_h * 0.3, mouth_h, abs(u - 0.9090));
	float mouth_v = 1.0 - smoothstep(0.011, 0.0165, dv);
	albedo = mix(albedo, vec3(0.20, 0.08, 0.10), mouth_u * mouth_v * (0.42 + 0.36 * table_lod));
	return albedo;
}

void vertex() {
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (ttsim_is_hidden_discard(FRAGCOORD.xy)) {
		discard;
	}
	if (cutout_enabled) {
		if (texture(cutout_mask, UV).r >= cutout_threshold) {
			discard;
		}
	}

	vec3 albedo = skin_color.rgb;
	if (has_albedo_texture) {
		albedo *= texture(albedo_texture, UV).rgb;
	}
	if (has_face_detail_texture) {
		albedo *= texture(face_detail_texture, UV).rgb;
	}

	if (has_cavity_ao_texture) {
		float ao = texture(cavity_ao_texture, UV).r;
		vec3 ao_tint = mix(warm_shadow_tint, vec3(1.0), ao);
		albedo *= mix(vec3(1.0), ao_tint, cavity_ao_strength);
	}

	float table_lod = clamp(length(fwidth(UV)) * 92.0, 0.0, 1.0);
	float u = UV.x;
	float dv = abs(UV.y - 0.5168);
	bool on_face_island = (u > 0.775 && u < 0.960 && dv < 0.095);
	f_is_face = on_face_island ? 1.0 : 0.0;

	if (on_face_island) {
		albedo = ttsim_apply_skin_face_warmth(albedo, UV, table_lod);
	}

	// Gentle UV-space gouache paint variation keeping skin smooth and warm.
	float pn = p_noise(vec3(UV * 10.0, 0.7));
	float brush_mod = mix(0.44, 0.58, smoothstep(0.25, 0.75, pn));

	albedo = ttsim_albedo_knee(albedo, saturation, knee);
	vec3 s_col;
	vec3 m_col;
	vec3 l_col;
	ttsim_gouache_ramp(albedo, brush_mod, 0.0, on_face_island ? 0.42 : 0.0, s_col, m_col, l_col);
	f_shd = s_col;
	f_mid = m_col;
	f_lit = l_col;
	f_wob = pn;

	ALBEDO = vec3(1.0);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
}

void light() {
	vec3 n = normalize(NORMAL);
	vec3 l = normalize(LIGHT);

	if (LIGHT_IS_DIRECTIONAL) {
		float ndl = dot(n, l);
		vec3 col = ttsim_gouache_eval_directional(
			n, l, ATTENUATION,
			f_shd, f_mid, f_lit,
			f_wob, band_edges, band_soft, f_is_face > 0.5 ? 0.45 : 0.72,
			v_wp, INV_VIEW_MATRIX, PROJECTION_MATRIX
		);
		// Thin warm coral-peach gouache subsurface terminator blush at the shadow edge.
		float term = exp(-pow((ndl - 0.06) / 0.20, 2.0)) * ATTENUATION;
		col += sss_terminator_tint * term * 0.055;
		DIFFUSE_LIGHT += col;
	} else {
		float d = max(dot(n, l), 0.0) * ATTENUATION;
		DIFFUSE_LIGHT += f_mid * d * (LIGHT_COLOR / PI) * 0.65;
	}
}
