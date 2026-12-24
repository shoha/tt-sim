shader_type spatial;
render_mode cull_back, depth_draw_opaque, specular_disabled, ambient_light_disabled;

// Production Strict Matte Gouache Garment, Painted-NMM Armor, & Plinth Shader for tt-sim.
// Matches tt-sim's painter_prop & AvatarKit visual grammar:
//   - Strict matte gouache (ROUGHNESS = 1.0, SPECULAR = 0.0, METALLIC = 0.0) -> zero sky-IBL glare
//   - Hand-painted Non-Metallic Metal (NMM) stepped cool-sky + warm-sunlight bands via nmm_metalness
//   - UV-anchored p_noise tonal dabs + be_cut dry-brush grain (swim-free on animated Mixamo rigs)
//   - Subtle warm-umber/indigo fwidth(NORMAL) crease/fold ink + silhouette contour + foot grounding
//   - Live PainterScene Season/Mood shade & lit coupling + light pools + inline painter_air_apply
//   - Preserves GM-hidden Bayer hidden_fade, hem inertia, and supine collapse floor clamping

#include "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"

uniform vec4 albedo_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
// Selects which per-instance surface tint slot (0..2, or -1 to use albedo_color directly).
uniform int tint_slot : hint_range(-1, 2) = 0;
uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_albedo_tex = false;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_normal_tex = false;
uniform float normal_scale : hint_range(0.0, 2.0) = 0.06;
uniform vec3 uv1_scale = vec3(1.0, 1.0, 1.0);
uniform vec3 uv1_offset = vec3(0.0, 0.0, 0.0);

// Hand-painted Non-Metallic Metal intensity: 0.0 cloth, ~0.16 leather, 0.80..0.88 steel/gold/brass.
uniform float nmm_metalness : hint_range(0.0, 1.0) = 0.0;
// Matte painted gem / sci-fi visor glint mode (zero sky mirror).
uniform float glass_mode : hint_range(0.0, 1.0) = 0.0;
uniform float fold_ink_strength : hint_range(0.0, 0.8) = 0.28;
uniform float brush_strength : hint_range(0.0, 0.5) = 0.16;
uniform float foot_dark_strength : hint_range(0.0, 0.5) = 0.18;
// Merged board-token garment/prop path: COLOR.rgb = linear albedo tint, COLOR.a = nmm_metalness,
// UV2.x = material preset index (0..8), UV2.y = hem sway weight (> 0) or -1.0 rigid-prop floor clamp sentinel.
uniform bool use_merged_attributes = false;
uniform sampler2DArray merged_albedo_array : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray merged_normal_array : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

uniform bool stylized_shading = true;
uniform bool ttsim_painted = true;
// Per-instance dynamic motion & surface tints (slots 5..9 -> 10/16 total).
// Slots 5..7 match hair_cards.gdshader identically for mixed-shader meshes (e.g. hair_ponytail).
// instance_inertia: xyz = clamped hem/tip inertia offset (m), w = inertia_hem_scale.
instance uniform vec4 instance_inertia = vec4(0.0, 0.0, 0.0, 1.0);
// instance_floor_clamp: x = floor_clamp_weight [0..1], y = floor_clamp_y (world m).
instance uniform vec4 instance_floor_clamp = vec4(0.0, 0.004, 0.0, 0.0);
// Per-surface instance tints (multiplied with material albedo_color; default white for plinths).
instance uniform vec4 tint_0 : source_color = vec4(1.0, 1.0, 1.0, 1.0);
instance uniform vec4 tint_1 : source_color = vec4(1.0, 1.0, 1.0, 1.0);
instance uniform vec4 tint_2 : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float inertia_hem_weight : hint_range(0.0, 1.0) = 0.0;

group_uniforms painted_look;
uniform vec2 band_edges = vec2(0.06, 0.50);
uniform float band_soft : hint_range(0.02, 0.25) = 0.07;
uniform float saturation : hint_range(0.6, 1.6) = 1.08;
uniform float knee : hint_range(0.4, 1.0) = 0.72;

varying vec3 v_wp;
varying float v_local_y;
varying vec3 f_shd;
varying vec3 f_mid;
varying vec3 f_lit;
// Packed per-fragment scalar state for light(): x = wob, y = brush, z = nmm, w = glass_mode.
varying vec4 f_props;

void vertex() {
	float inertia_hem_scale = instance_inertia.w;
	float eff_hem_weight = use_merged_attributes ? max(UV2.y, 0.0) : inertia_hem_weight;
	if (eff_hem_weight > 0.001 && inertia_hem_scale > 0.001) {
		float hem_scale = clamp(inertia_hem_scale, 0.35, 1.35);
		float hem_w = smoothstep(0.85 * hem_scale, 0.18 * hem_scale, VERTEX.y) * eff_hem_weight;
		vec3 clamped = clamp(instance_inertia.xyz, vec3(-0.024), vec3(0.024));
		float mag = length(clamped);
		VERTEX += clamped * (hem_w * hem_w) + NORMAL * (mag * 0.18 * hem_w);
	}
	float floor_clamp_weight = instance_floor_clamp.x;
	float floor_clamp_y = instance_floor_clamp.y;
	bool allow_floor_clamp = !use_merged_attributes || (abs(UV2.y) > 0.001);
	if (floor_clamp_weight > 0.001 && allow_floor_clamp) {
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
	v_local_y = VERTEX.y;
}

void fragment() {
	if (ttsim_is_hidden_discard(FRAGCOORD.xy)) {
		discard;
	}

	vec3 col;
	float eff_nmm = nmm_metalness;
	float eff_glass = glass_mode;
	float eff_fold_ink = fold_ink_strength;

	if (use_merged_attributes) {
		int pidx = clamp(int(round(UV2.x)), 0, 8);
		float uvs = 8.5;
		float nsc = 0.06;
		if (pidx == 0) {
			uvs = 8.5;
			nsc = 0.06;
			eff_fold_ink = 0.26;
		} else if (pidx == 1) {
			uvs = 14.0;
			nsc = 0.06;
			eff_fold_ink = 0.28;
		} else if (pidx == 2) {
			uvs = 6.0;
			nsc = 0.08;
			eff_fold_ink = 0.28;
		} else if (pidx == 3) {
			uvs = 7.5;
			nsc = 0.06;
			eff_fold_ink = 0.30;
		} else if (pidx == 4) {
			uvs = 8.0;
			nsc = 0.06;
			eff_fold_ink = 0.28;
		} else if (pidx == 5) {
			uvs = 8.5;
			nsc = 0.08;
			eff_fold_ink = 0.28;
		} else if (pidx == 6) {
			uvs = 3.5;
			nsc = 0.07;
			eff_fold_ink = 0.28;
		} else if (pidx == 7) {
			uvs = 6.5;
			nsc = 0.08;
			eff_fold_ink = 0.28;
		} else {
			uvs = 1.0;
			nsc = 0.0;
			eff_fold_ink = 0.20;
		}
		eff_nmm = COLOR.a;
		eff_glass = pidx == 8 ? 1.0 : 0.0;
		col = COLOR.rgb * tint_0.rgb;
		if (pidx < 8) {
			vec3 uvw = vec3(UV * uvs, float(pidx));
			vec3 tcol = texture(merged_albedo_array, uvw).rgb;
			col *= mix(vec3(1.0), tcol, 0.38);
			if (nsc > 0.005) {
				NORMAL_MAP = texture(merged_normal_array, uvw).rgb;
				NORMAL_MAP_DEPTH = nsc;
			}
		}
	} else {
		vec2 uv = UV * uv1_scale.xy + uv1_offset.xy;
		vec3 inst_tint = tint_slot < 0 ? vec3(1.0) : (tint_slot == 0 ? tint_0.rgb : (tint_slot == 1 ? tint_1.rgb : tint_2.rgb));
		col = albedo_color.rgb * inst_tint;
		if (use_albedo_tex) {
			// Blend micro-weave softly so fabric reads as broad gouache, never noisy PBR grain.
			vec3 tcol = texture(albedo_tex, uv).rgb;
			col *= mix(vec3(1.0), tcol, 0.38);
		}
		if (use_normal_tex && normal_scale > 0.005) {
			NORMAL_MAP = texture(normal_tex, uv).rgb;
			NORMAL_MAP_DEPTH = normal_scale;
		}
	}

	// Bind/UV-space broad gouache tonal dabs + directional dry-brush streaks (swim-free on rigs).
	float pn = mix(p_noise(vec3(UV * 6.5, 1.3)), p_noise(vec3(UV * 15.0, 4.7)), 0.35);
	float dab = smoothstep(0.28, 0.72, pn);
	float streak = be_cut(vec2(UV.x * 5.5, UV.y * 14.0));
	float brush_mod = clamp(0.5 + (dab - 0.5) * 0.65 + streak * brush_strength, 0.0, 1.0);

	// Subtle warm-umber/indigo crease & fold ink from screen-space normal turn.
	float fold_ink = smoothstep(0.20, 0.64, length(fwidth(NORMAL))) * eff_fold_ink;
	// Subtle dark silhouette edge contour on garments & armor (no glowing white rim).
	float ndotv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float sil_ink = pow(1.0 - ndotv, 4.2) * (0.20 + 0.10 * eff_nmm);
	// Grounding base darkening over bottom 0.14 m of boots & hems so feet seat onto grass/snow.
	float foot_dark = (1.0 - smoothstep(0.0, 0.14, v_local_y)) * foot_dark_strength;

	col = ttsim_albedo_knee(col, saturation, knee);
	vec3 s_col;
	vec3 m_col;
	vec3 l_col;
	ttsim_gouache_ramp(col, brush_mod, fold_ink + sil_ink * 0.65 + foot_dark, 0.0, s_col, m_col, l_col);

	// Deepen shadow band on painted NMM steel/gold so forged bevels separate cleanly.
	if (eff_nmm > 0.05) {
		s_col = mix(s_col, s_col * vec3(0.70, 0.74, 0.88), eff_nmm * 0.55);
	}
	f_shd = s_col;
	f_mid = m_col;
	f_lit = l_col;
	f_props = vec4(pn, streak, eff_nmm, eff_glass);

	// ALBEDO = white; light() writes exact Linear matte gouache tones matching painter_prop.
	ALBEDO = vec3(1.0);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
	EMISSION = col * eff_glass * 0.18;
}

void light() {
	vec3 n = normalize(NORMAL);
	vec3 l = normalize(LIGHT);
	vec3 v = normalize(VIEW);
	float f_wob = f_props.x;
	float f_brush = f_props.y;
	float eff_nmm = f_props.z;
	float eff_glass = f_props.w;

	if (LIGHT_IS_DIRECTIONAL) {
		vec3 col = ttsim_gouache_eval_directional(
			n, l, ATTENUATION,
			f_shd, f_mid, f_lit,
			f_wob, band_edges, band_soft, 0.82,
			v_wp, INV_VIEW_MATRIX, PROJECTION_MATRIX
		);

		// Painted Non-Metallic Metal (NMM): stepped cool-sky mid-band + crisp warm brush highlight.
		if (eff_nmm > 0.05) {
			vec4 lit_tint = ttsim_mood_lit();
			vec3 h = normalize(l + v);
			float ndoth = max(dot(n, h), 0.0);
			float ndotl = max(dot(n, l), 0.0);

			vec3 wn = normalize((INV_VIEW_MATRIX * vec4(n, 0.0)).xyz);
			float sky_band = smoothstep(0.32, 0.78, wn.y) * (1.0 - smoothstep(0.60, 0.80, ndoth));
			vec3 cool_sky = mix(f_mid, f_lit * vec3(0.92, 0.96, 1.08), 0.35);
			col = mix(col, cool_sky, sky_band * eff_nmm * 0.36);

			float stroke_edge = ndoth + f_brush * 0.045;
			float nmm_hi = smoothstep(0.66, 0.76, stroke_edge) * smoothstep(0.05, 0.25, ndotl) * ATTENUATION;
			float nmm_core = smoothstep(0.84, 0.90, stroke_edge) * smoothstep(0.10, 0.30, ndotl) * ATTENUATION;
			vec3 hi_col = mix(f_lit * 1.18, lit_tint.rgb * 0.92, 0.45);
			vec3 core_col = mix(vec3(0.96, 0.93, 0.84), lit_tint.rgb * 0.98, 0.35);
			col = mix(col, hi_col, nmm_hi * eff_nmm * 0.58);
			col = mix(col, core_col, nmm_core * eff_nmm * 0.52);
		} else if (eff_glass > 0.2) {
			vec3 h = normalize(l + v);
			float gem_hi = smoothstep(0.84, 0.90, max(dot(n, h), 0.0)) * ATTENUATION;
			col = mix(col, vec3(0.98, 0.96, 0.90), gem_hi * eff_glass * 0.65);
		}

		DIFFUSE_LIGHT += col;
	} else {
		float d = max(dot(n, l), 0.0) * ATTENUATION;
		DIFFUSE_LIGHT += f_mid * d * (LIGHT_COLOR / PI) * 0.65;
	}
}
