shader_type spatial;
render_mode cull_back, depth_draw_opaque, specular_disabled, ambient_light_disabled;

// Production Strict Matte Gouache Skin, 2D Painted Face Atlas & Garment Cutout Shader for tt-sim.
//   - Strict matte gouache (ROUGHNESS = 1.0, SPECULAR = 0.0, METALLIC = 0.0): zero satin/wet glare
//   - Composites the 4x2 2048x1024 RGBA 2D gouache/ink face atlas + R/G/B tint mask on UV2
//     BEFORE lighting so eyes, brows, and expressions inherit live Season/Mood shade & lit bands,
//     light pools, inline painter_air_apply, brushwork, and GM-hidden Bayer hidden_fade
//   - Subtle unlit arcane eye luminescence (mask.b) active ONLY when face_arcane_glow > 0.0
//   - Preserves UV0 garment cutout_mask and clean fallback for non-UV2 legacy meshes

#include "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"

// Per-instance body & 2D face tint/expression/mark state (slots 5..9 -> 10/16 total).
instance uniform vec4 skin_color : source_color = vec4(0.88, 0.68, 0.53, 1.0);
instance uniform vec4 face_eye_color : source_color = vec4(0.18, 0.48, 0.88, 1.0);
instance uniform vec4 face_brow_color : source_color = vec4(0.28, 0.17, 0.11, 1.0);
// Packed 2D face state: xy = atlas tile (col, row), z = arcane eye glow [0..1.5], w = face mark index (0=none, 1..8).
instance uniform vec4 face_state = vec4(0.0, 0.0, 0.0, 0.0);
instance uniform vec4 face_mark_color : source_color = vec4(0.66, 0.27, 0.22, 1.0);

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap, repeat_enable;
uniform bool has_albedo_texture = false;
uniform bool stylized_shading = true;
uniform bool ttsim_painted = true;

group_uniforms face_atlas_2d;
uniform sampler2D face_atlas_tex : source_color, hint_default_transparent, filter_linear_mipmap, repeat_disable;
uniform sampler2D face_atlas_mask : hint_default_transparent, filter_linear_mipmap, repeat_disable;
uniform bool face_atlas_enabled = false;
uniform vec2 face_atlas_grid = vec2(4.0, 2.0);
uniform sampler2D face_marks_tex : source_color, hint_default_transparent, filter_linear_mipmap, repeat_disable;
uniform bool face_marks_enabled = false;
uniform vec2 face_marks_grid = vec2(4.0, 2.0);
uniform float face_mip_bias : hint_range(-1.5, 0.5) = -0.35;

group_uniforms skin_detail;
uniform sampler2D face_detail_texture : source_color, hint_default_white, filter_linear_mipmap, repeat_disable;
uniform bool has_face_detail_texture = false;
uniform sampler2D cavity_ao_texture : hint_default_white, filter_linear_mipmap, repeat_disable;
uniform bool has_cavity_ao_texture = false;
uniform float cavity_ao_strength : hint_range(0.0, 1.0) = 0.34;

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

	bool in_face_uv2 = face_atlas_enabled
		&& UV2.x > 0.01 && UV2.x < 0.99
		&& UV2.y > 0.01 && UV2.y < 0.99;

	if (has_face_detail_texture && !in_face_uv2) {
		albedo *= texture(face_detail_texture, UV).rgb;
	}

	if (has_cavity_ao_texture && !in_face_uv2) {
		float ao = texture(cavity_ao_texture, UV).r;
		vec3 ao_tint = mix(warm_shadow_tint, vec3(1.0), ao);
		albedo *= mix(vec3(1.0), ao_tint, cavity_ao_strength);
	}

	float face_art_alpha = 0.0;
	vec3 emit_col = vec3(0.0);
	bool on_face = in_face_uv2;

	if (in_face_uv2) {
		vec2 face_atlas_tile = face_state.xy;
		float face_arcane_glow = face_state.z;
		// Pad inside tile cell to prevent any mipmap bleed from neighboring tiles.
		vec2 cell_uv = clamp(UV2, vec2(0.015), vec2(0.985));

		// Composite optional UV2 face detail mark (scars, freckles, blush, warpaint, bandage)
		// BEFORE face_atlas_2d and BEFORE ttsim_gouache_ramp() so marks sit naturally under
		// eyes/brows and inherit live Season/Mood shadows, PainterAir, and hidden_fade.
		if (face_marks_enabled && face_state.w > 0.5) {
			int mark_idx = clamp(int(round(face_state.w)) - 1, 0, 7);
			vec2 mark_tile = vec2(float(mark_idx % 4), float(mark_idx / 4));
			vec2 mark_uv = (mark_tile + cell_uv) / max(face_marks_grid, vec2(1.0));
			vec4 mark_px = texture(face_marks_tex, mark_uv, face_mip_bias);
			albedo = mix(albedo, mark_px.rgb * face_mark_color.rgb, mark_px.a);
		}

		vec2 atlas_uv = (face_atlas_tile + cell_uv) / max(face_atlas_grid, vec2(1.0));
		vec4 face_px = texture(face_atlas_tex, atlas_uv, face_mip_bias);
		vec3 mask_px = texture(face_atlas_mask, atlas_uv, face_mip_bias).rgb;

		vec3 art_col = face_px.rgb;
		// R channel: tint grayscale painterly iris shading with recipe Eye Color.
		if (mask_px.r > 0.01) {
			float ilum = dot(face_eye_color.rgb, TTSIM_LUMA);
			vec3 eye_sat = max(mix(vec3(ilum), face_eye_color.rgb, 1.24), vec3(0.0));
			vec3 tinted_iris = art_col * eye_sat * 1.65;
			art_col = mix(art_col, tinted_iris, clamp(mask_px.r, 0.0, 1.0));
		}
		// G channel: tint gouache eyebrows with contrast-floored Hair/Brow Color.
		if (mask_px.g > 0.01) {
			vec3 tinted_brow = art_col * face_brow_color.rgb * 1.30;
			art_col = mix(art_col, tinted_brow, clamp(mask_px.g, 0.0, 1.0));
		}
		// B channel: subtle unlit arcane eye luminescence ONLY during cast_spell.
		if (mask_px.b > 0.01 && face_arcane_glow > 0.001) {
			emit_col = face_eye_color.rgb * mask_px.b * face_arcane_glow * face_px.a * 0.52;
		}

		// Blend 2D painted face over matte gouache skin BEFORE lighting so it obeys Season/Air.
		albedo = mix(albedo, art_col, face_px.a);
		face_art_alpha = face_px.a;
	} else if (!face_atlas_enabled) {
		float table_lod = clamp(length(fwidth(UV)) * 92.0, 0.0, 1.0);
		float u = UV.x;
		float dv = abs(UV.y - 0.5168);
		bool on_face_island = (u > 0.775 && u < 0.960 && dv < 0.095);
		on_face = on_face_island;
		if (on_face_island) {
			albedo = ttsim_apply_skin_face_warmth(albedo, UV, table_lod);
		}
	}

	f_is_face = on_face ? 1.0 : 0.0;

	// Gentle UV-space gouache paint variation; calm grain over crisp 2D face ink lines.
	float pn = p_noise(vec3(UV * 10.0, 0.7));
	float brush_mod = mix(mix(0.44, 0.58, smoothstep(0.25, 0.75, pn)), 0.50, face_art_alpha);

	albedo = ttsim_albedo_knee(
		albedo, mix(saturation, 1.04, face_art_alpha), mix(knee, 0.85, face_art_alpha)
	);
	float face_protect = on_face ? mix(0.40, 0.62, face_art_alpha) : 0.0;
	vec3 s_col;
	vec3 m_col;
	vec3 l_col;
	ttsim_gouache_ramp(albedo, brush_mod, 0.0, face_protect, s_col, m_col, l_col);
	f_shd = s_col;
	f_mid = m_col;
	f_lit = l_col;
	f_wob = pn;

	ALBEDO = vec3(1.0);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
	EMISSION = emit_col;
}

void light() {
	vec3 n = normalize(NORMAL);
	vec3 l = normalize(LIGHT);

	if (LIGHT_IS_DIRECTIONAL) {
		float ndl = dot(n, l);
		vec3 col = ttsim_gouache_eval_directional(
			n, l, ATTENUATION,
			f_shd, f_mid, f_lit,
			f_wob, band_edges, band_soft, f_is_face > 0.5 ? 0.38 : 0.72,
			v_wp, INV_VIEW_MATRIX, PROJECTION_MATRIX
		);
		// Thin warm coral-peach gouache subsurface terminator blush at the shadow edge.
		float term = exp(-pow((ndl - 0.06) / 0.20, 2.0)) * ATTENUATION;
		col += sss_terminator_tint * term * (f_is_face > 0.5 ? 0.032 : 0.055);
		DIFFUSE_LIGHT += col;
	} else {
		float d = max(dot(n, l), 0.0) * ATTENUATION;
		DIFFUSE_LIGHT += f_mid * d * (LIGHT_COLOR / PI) * 0.65;
	}
}
