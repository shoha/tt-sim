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
// Hand-painted matte gouache sculpted hair & beard preset (directional strands + broken crown ribbon).
uniform float hair_mode : hint_range(0.0, 1.0) = 0.0;
uniform float fold_ink_strength : hint_range(0.0, 0.8) = 0.28;
uniform float brush_strength : hint_range(0.0, 0.5) = 0.16;
uniform float foot_dark_strength : hint_range(0.0, 0.5) = 0.18;
// Merged board-token garment/prop/hair path: COLOR.rgb = linear albedo tint, COLOR.a = nmm_metalness,
// UV2.x = material preset index (0..9, where 8=hair, 9=visor_glass),
// UV2.y = hem sway weight (> 0) or -1.0 rigid-prop floor clamp sentinel.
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
// Packed per-fragment hair state: x = eff_hair [0..1], y = directional strand signal [0..1].
varying vec2 f_hair;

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
	float eff_hair = hair_mode;
	float eff_fold_ink = fold_ink_strength;
	float eff_foot_dark = foot_dark_strength;
	float hair_tex_lum = 0.85;

	if (use_merged_attributes) {
		int pidx = clamp(int(round(UV2.x)), 0, 9);
		vec2 uvs = vec2(8.5);
		float nsc = 0.06;
		if (pidx == 0) {
			uvs = vec2(8.5);
			nsc = 0.06;
			eff_fold_ink = 0.26;
		} else if (pidx == 1) {
			uvs = vec2(14.0);
			nsc = 0.06;
			eff_fold_ink = 0.28;
		} else if (pidx == 2) {
			uvs = vec2(6.0);
			nsc = 0.08;
			eff_fold_ink = 0.28;
		} else if (pidx == 3) {
			uvs = vec2(7.5);
			nsc = 0.06;
			eff_fold_ink = 0.30;
		} else if (pidx == 4) {
			uvs = vec2(8.0);
			nsc = 0.06;
			eff_fold_ink = 0.28;
		} else if (pidx == 5) {
			uvs = vec2(8.5);
			nsc = 0.08;
			eff_fold_ink = 0.28;
		} else if (pidx == 6) {
			uvs = vec2(3.5);
			nsc = 0.07;
			eff_fold_ink = 0.28;
		} else if (pidx == 7) {
			uvs = vec2(6.5);
			nsc = 0.08;
			eff_fold_ink = 0.28;
		} else if (pidx == 8) {
			uvs = vec2(1.9, 1.35);
			nsc = 0.14;
			eff_fold_ink = 0.26;
			eff_foot_dark = 0.0;
		} else {
			uvs = vec2(1.0);
			nsc = 0.0;
			eff_fold_ink = 0.20;
		}
		eff_nmm = COLOR.a;
		eff_hair = pidx == 8 ? 1.0 : 0.0;
		eff_glass = pidx == 9 ? 1.0 : 0.0;
		col = COLOR.rgb * tint_0.rgb;
		if (pidx < 9) {
			vec3 uvw = vec3(UV * uvs, float(pidx));
			vec3 tcol = texture(merged_albedo_array, uvw).rgb;
			float tex_blend = pidx == 8 ? 0.64 : 0.38;
			hair_tex_lum = dot(tcol, TTSIM_LUMA);
			col *= mix(vec3(1.0), tcol, tex_blend);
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
			vec3 tcol = texture(albedo_tex, uv).rgb;
			float tex_blend = eff_hair > 0.5 ? 0.64 : 0.38;
			hair_tex_lum = dot(tcol, TTSIM_LUMA);
			col *= mix(vec3(1.0), tcol, tex_blend);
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
	float hair_strand_sig = 0.5;
	float hair_valley_ink = 0.0;

	if (eff_hair > 0.5) {
		// Broad painterly directional strand grain + soft coily/afro gouache dab texture.
		float h_dir = p_noise(vec3(UV * vec2(9.0, 2.8), 3.1));
		float h_curl = p_noise(vec3(UV * vec2(6.5, 6.5), 6.4));
		float h_bristle = be_cut(vec2(UV.x * 11.0, UV.y * 3.2));
		float base_lum = max(dot(col, TTSIM_LUMA), 0.010);

		// Root-to-tip & under-lock painterly value + harmonic warmth shift:
		// richer deeper roots/under-locks -> sunlit mid-locks -> gently warmed tips.
		vec3 wn_frag = normalize((INV_VIEW_MATRIX * vec4(normalize(NORMAL), 0.0)).xyz);
		float under_lock = smoothstep(0.22, -0.55, wn_frag.y);
		float tip_t = smoothstep(0.26, 0.92, UV.y);
		vec3 root_tone = vec3(0.84, 0.77, 0.74);
		vec3 tip_tone = vec3(1.10, 1.04, 0.95);
		col *= mix(root_tone, tip_tone, tip_t);
		col *= mix(vec3(1.0), vec3(0.80, 0.74, 0.77), under_lock * 0.50);

		// Subtle lock-to-lock warm/cool chromatic brushwork so hair reads rich and soft.
		float chroma_shift = (h_dir - 0.5) * 0.14;
		col *= vec3(1.0 + chroma_shift, 1.0 + chroma_shift * 0.16, 1.0 - chroma_shift * 0.85);

		// Hue-faithful dark-hair velvet relief (keeps obsidian/espresso genuinely dark, never frosted gray!).
		float dark_hair = smoothstep(0.06, 0.012, base_lum);
		float ridge = smoothstep(0.60, 0.94, hair_tex_lum);
		vec3 dark_hue = max(col, vec3(0.012, 0.009, 0.008));
		col += (dark_hue * 0.42 + vec3(0.0045, 0.0032, 0.0026)) * dark_hair * ridge * (0.45 + 0.55 * h_curl);

		hair_strand_sig = clamp(
			hair_tex_lum * 0.50 + h_dir * 0.30 + h_curl * 0.20 + h_bristle * 0.10,
			0.0,
			1.0
		);
		brush_mod = clamp(0.5 + (hair_strand_sig - 0.5) * 0.72 + h_bristle * 0.16, 0.0, 1.0);
		// Gentle warm-dark lock-clump separation without dark corduroy grooves.
		hair_valley_ink = smoothstep(0.86, 0.58, hair_tex_lum) * 0.12 + under_lock * 0.12;
		streak = h_bristle;
		pn = mix(pn, hair_strand_sig, 0.55);
	}

	// Subtle warm-umber/indigo crease & fold ink from screen-space normal turn.
	float fold_ink = smoothstep(0.20, 0.64, length(fwidth(NORMAL))) * eff_fold_ink;
	// Subtle dark silhouette edge contour on garments & armor (no glowing white rim).
	float ndotv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float sil_ink = pow(1.0 - ndotv, 4.2) * (0.20 + 0.10 * eff_nmm);
	// Grounding base darkening over bottom 0.14 m of boots & hems so feet seat onto grass/snow.
	float foot_dark = (1.0 - smoothstep(0.0, 0.14, v_local_y)) * eff_foot_dark;

	col = ttsim_albedo_knee(col, saturation, knee);
	vec3 s_col;
	vec3 m_col;
	vec3 l_col;
	ttsim_gouache_ramp(
		col,
		brush_mod,
		fold_ink + hair_valley_ink + sil_ink * 0.65 + foot_dark,
		eff_hair * 0.14,
		s_col,
		m_col,
		l_col
	);

	// Deepen shadow band on painted NMM steel/gold so forged bevels separate cleanly.
	if (eff_nmm > 0.05) {
		s_col = mix(s_col, s_col * vec3(0.70, 0.74, 0.88), eff_nmm * 0.55);
	}
	f_shd = s_col;
	f_mid = m_col;
	f_lit = l_col;
	f_props = vec4(pn, streak, eff_nmm, eff_glass);
	f_hair = vec2(eff_hair, hair_strand_sig);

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
		} else if (f_hair.x > 0.5) {
			// Strictly matte dry-brush painted gouache crown ribbon highlight (Wind Waker / Fire Emblem):
			// anisotropic vertical-strand shifted band broken organically across individual locks.
			vec4 lit_tint = ttsim_mood_lit();
			vec3 h = normalize(l + v);
			vec3 wn = normalize((INV_VIEW_MATRIX * vec4(n, 0.0)).xyz);
			vec3 up_vs = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
			vec3 t_proj = up_vs - n * dot(up_vs, n);
			vec3 t_vs = length(t_proj) > 1e-4 ? normalize(t_proj) : normalize(cross(n, vec3(1.0, 0.0, 0.0)));
			float shift = (f_hair.y - 0.5) * 0.44 + f_brush * 0.14 - 0.14;
			vec3 t_shift = normalize(t_vs + n * shift);
			float tdoth = dot(t_shift, h);
			float aniso = sqrt(max(1.0 - tdoth * tdoth, 0.0));
			float crown_mask = smoothstep(-0.10, 0.46, wn.y);
			float sun_mask = smoothstep(0.05, 0.36, dot(n, l)) * ATTENUATION;
			float lock_break = smoothstep(0.32, 0.74, f_hair.y + f_brush * 0.28);
			float primary_rib = smoothstep(0.76, 0.88, aniso) * (1.0 - smoothstep(0.955, 0.998, aniso) * 0.28);
			float sec_rib = smoothstep(0.60, 0.74, aniso) * (1.0 - smoothstep(0.76, 0.86, aniso)) * 0.34;
			float rib_w = clamp((primary_rib + sec_rib) * crown_mask * sun_mask * lock_break, 0.0, 1.0);
			float h_lum = max(dot(f_lit, TTSIM_LUMA), 0.012);
			// Luminance-scaled warm sunlit crown ribbon: luminous cream-gold on blonde/chestnut/auburn,
			// rich warm cocoa/plum velvet sheen on dark/ebony hair (zero frosty gray wash!).
			float dark_scale = smoothstep(0.010, 0.12, h_lum);
			vec3 warm_hi = f_lit * mix(1.48, 1.24, dark_scale) + vec3(0.018, 0.013, 0.009) * mix(0.32, 1.0, dark_scale);
			vec3 rib_col = mix(warm_hi, lit_tint.rgb * mix(h_lum * 2.4 + 0.018, 0.95, dark_scale), 0.26);
			rib_col = ttsim_albedo_knee(rib_col, 1.06, 0.88);
			col = mix(col, rib_col, rib_w * mix(0.42, 0.52, dark_scale));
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
