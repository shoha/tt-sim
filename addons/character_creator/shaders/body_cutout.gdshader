shader_type spatial;
render_mode cull_back, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Painterly Stylized PBR Skin & Garment Cutout Shader (Godot 4.7+ Mobile Metal + Forward+)
// Harmonized with tt-sim's Painted Look:
//   - 2K Cycles-baked Cavity AO + 3-zone facial warmth + zoned wet-lip/satin/velvet roughness
//   - Coral-peach wrapped-diffuse SSS + backlit ear/nose/lip translucency (skin_thickness_sss.png)
//   - Dual-lobe satin skin + glossy wet-lip specular, warm-rose / cool-violet miniature shade bounce
//   - Soft 3-band painterly ramp + Linear-safe albedo luminance knee, figure_ambient / ambient_override,
//     light_pool.gdshaderinc fire pools, and hidden_fade Bayer dither

#include "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"

uniform vec4 skin_color : source_color = vec4(0.84, 0.67, 0.55, 1.0);
uniform sampler2D albedo_texture : source_color, filter_linear_mipmap, repeat_enable;
uniform bool has_albedo_texture = false;
uniform float roughness_value : hint_range(0.0, 1.0) = 0.58;
uniform float metallic_value : hint_range(0.0, 1.0) = 0.0;
uniform bool stylized_shading = true;
uniform bool ttsim_painted = true;
uniform vec4 stylized_rim_color : source_color = vec4(1.0, 0.90, 0.78, 1.0);
uniform float stylized_rim_strength : hint_range(0.0, 1.0) = 0.18;

group_uniforms painted_look;
uniform float painted_shade_gain : hint_range(0.0, 1.0) = 0.30;
uniform float painted_mid_gain : hint_range(0.0, 1.2) = 0.65;
uniform float painted_lit_gain : hint_range(0.5, 1.5) = 0.85;
uniform vec2 painted_band_edges = vec2(0.18, 0.56);
uniform float painted_band_soft : hint_range(0.01, 0.4) = 0.14;
uniform float painted_saturation : hint_range(0.5, 1.8) = 1.10;
uniform float painted_knee : hint_range(0.3, 1.0) = 0.61;
uniform vec3 painted_warm_shade = vec3(0.56, 0.28, 0.74);
uniform vec3 painted_cool_shade = vec3(0.26, 0.26, 0.82);
uniform float painted_tint_strength : hint_range(0.0, 1.0) = 0.24;
uniform float painted_mid_tint : hint_range(0.0, 1.0) = 0.20;

// 2K BaseBody UV0 painterly 3-zone facial warmth/lips, Cycles cavity AO, zoned roughness, & MPFB2 SSS thickness
uniform sampler2D face_detail_texture : source_color, hint_default_white, filter_linear_mipmap, repeat_disable;
uniform bool has_face_detail_texture = false;
uniform sampler2D cavity_ao_texture : hint_default_white, filter_linear_mipmap, repeat_disable;
uniform bool has_cavity_ao_texture = false;
uniform float cavity_ao_strength : hint_range(0.0, 1.0) = 0.48;
uniform sampler2D face_roughness_texture : hint_default_white, filter_linear_mipmap, repeat_disable;
uniform bool has_face_roughness_texture = false;
uniform sampler2D skin_thickness_tex : hint_default_black, filter_linear_mipmap, repeat_disable;
uniform bool has_skin_thickness_tex = false;

// Cross-renderer coral-peach wrapped diffuse SSS + backlit ear/nose/lip translucency
uniform float sss_wrap : hint_range(0.0, 0.6) = 0.34;
uniform vec3 sss_tint : source_color = vec3(0.98, 0.38, 0.24);
uniform float sss_strength : hint_range(0.0, 0.7) = 0.34;
uniform float translucency_strength : hint_range(0.0, 1.0) = 0.45;
uniform float dual_lobe_ratio : hint_range(0.0, 1.0) = 0.32;
uniform float peach_fuzz_strength : hint_range(0.0, 0.4) = 0.08;
uniform vec3 warm_shadow_tint : source_color = vec3(0.84, 0.56, 0.52);

// Grayscale UV0 cutout mask: WHITE (>= cutout_threshold) hides covered skin.
uniform sampler2D cutout_mask : hint_default_black, filter_linear, repeat_disable;
uniform float cutout_threshold : hint_range(0.0, 1.0) = 0.5;
uniform bool cutout_enabled = true;

varying float v_thickness;
varying float v_lip_wetness;
varying float v_cavity_ao;
varying vec3 f_lpw;

void fragment() {
	if (ttsim_is_hidden_discard(FRAGCOORD.xy)) {
		discard;
	}
	if (cutout_enabled) {
		float mask_val = texture(cutout_mask, UV).r;
		if (mask_val >= cutout_threshold) {
			discard;
		}
	}

	f_lpw = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;

	vec3 albedo = skin_color.rgb;
	if (has_albedo_texture) {
		albedo *= texture(albedo_texture, UV).rgb;
	}
	if (has_face_detail_texture) {
		// skin_3zone_albedo.png encodes painterly 3-zone warmth + lips + subtle warm cavity shading
		albedo *= texture(face_detail_texture, UV).rgb;
	}

	float ao = 1.0;
	if (has_cavity_ao_texture) {
		ao = texture(cavity_ao_texture, UV).r;
		// Warm-tinted painterly cavity AO (nostrils, eyelids, ear concha, philtrum — never muddy gray!)
		vec3 ao_tint = mix(warm_shadow_tint, vec3(1.0), ao);
		float eff_ao_strength = ttsim_painted ? min(cavity_ao_strength * 1.18, 0.72) : cavity_ao_strength;
		albedo *= mix(vec3(1.0), ao_tint, eff_ao_strength);
	}
	v_cavity_ao = ao;

	if (ttsim_painted) {
		// Hue-preserving luminance knee keeps pale skin luminous and rosy under Linear tonemap.
		albedo = ttsim_albedo_knee(albedo, painted_saturation, painted_knee);
	}

	float rough = roughness_value;
	if (has_face_roughness_texture) {
		rough = texture(face_roughness_texture, UV).r;
	}

	v_thickness = has_skin_thickness_tex ? texture(skin_thickness_tex, UV).r : 0.0;
	// Wet glossy lips detected from zoned roughness map (lips sit around 0.24..0.34)
	v_lip_wetness = 1.0 - smoothstep(0.28, 0.42, rough);

	ALBEDO = albedo;
	SPECULAR = mix(0.32, 0.65, v_lip_wetness);

	float ndotv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	if (ttsim_painted) {
		vec3 amb_tint = ttsim_ambient_tint();
		float pale = clamp(dot(albedo, TTSIM_LUMA), 0.0, 1.0);
		float rim_keep = ttsim_use_light_pool() ? TTSIM_POOL_RIM_KEEP : 1.0;
		float rim = pow(1.0 - ndotv, 3.0) * stylized_rim_strength * mix(1.0, 0.48, pale) * rim_keep;
		EMISSION = mix(albedo * 1.25, stylized_rim_color.rgb, 0.50) * rim * amb_tint;
		// Keep satin face + glossy wet lips intact in tt-sim Painted Look!
		ROUGHNESS = mix(clamp(rough * 1.06, 0.46, 0.78), clamp(rough, 0.22, 0.34), v_lip_wetness);
		METALLIC = metallic_value * 0.08;
	} else if (stylized_shading) {
		float rim = pow(1.0 - ndotv, 3.0) * stylized_rim_strength;
		EMISSION = mix(albedo, stylized_rim_color.rgb, 0.45) * rim;
		ROUGHNESS = mix(clamp(rough * 1.05, 0.42, 0.78), clamp(rough, 0.20, 0.34), v_lip_wetness);
		METALLIC = metallic_value * 0.10;
	} else {
		float fuzz = pow(1.0 - ndotv, 3.4) * peach_fuzz_strength;
		EMISSION = mix(albedo, vec3(1.0, 0.88, 0.80), 0.35) * fuzz * 0.35;
		ROUGHNESS = clamp(rough, 0.22, 0.74);
		METALLIC = metallic_value;
	}
}

void light() {
	vec3 n = normalize(NORMAL);
	vec3 l = normalize(LIGHT);
	vec3 v = normalize(VIEW);

	if (ttsim_painted && LIGHT_IS_DIRECTIONAL && ttsim_use_light_pool()) {
		vec3 p_diff;
		vec3 p_spec;
		vec3 src_ws;
		vec3 lit_col;
		float reach;
		float toward;
		float facing;
		ttsim_pool_lighting(
			f_lpw, n, v, INV_VIEW_MATRIX,
			p_diff, p_spec, src_ws, lit_col, reach, toward, facing
		);
		// Warm coral subsurface scatter along the firelight terminator on cheeks, nose, and ears.
		float fire_term = toward * (1.0 - toward) * 4.0;
		vec3 fire_sss = sss_tint * fire_term * sss_strength * 0.32 * reach;
		DIFFUSE_LIGHT += p_diff * 0.90 + fire_sss;
		SPECULAR_LIGHT += p_spec * 0.76;

		// Soft firelight satin cheek + wet lip specular toward the hearth.
		vec3 pool_l_vs = normalize((VIEW_MATRIX * vec4(src_ws, 0.0)).xyz);
		vec3 ph = normalize(pool_l_vs + v);
		float p_ndotl = max(dot(n, pool_l_vs), 0.0);
		float p_ndoth = max(dot(n, ph), 0.0);
		float p_fres = 0.028 + 0.12 * pow(1.0 - max(dot(n, v), 0.0), 4.0);
		float p_spec_lobe = pow(p_ndoth, mix(14.0, 96.0, v_lip_wetness))
			* (0.28 + v_lip_wetness * 1.15) * p_fres;
		SPECULAR_LIGHT += lit_col * p_spec_lobe * p_ndotl * reach * mix(0.65, 1.0, v_cavity_ao);
	} else {
		float ndotl = dot(n, l);

		// 1. Coral-peach wrapped diffuse + warm subsurface terminator scatter
		float wrap_diff = clamp((ndotl + sss_wrap) / (1.0 + sss_wrap), 0.0, 1.0);
		float terminator = smoothstep(-sss_wrap, 0.16, ndotl) * (1.0 - smoothstep(0.06, 0.56, ndotl));
		vec3 scatter = sss_tint * terminator * sss_strength;

		// Warm shadow bounce so shaded cheeks/jaw never turn dead cold gray
		vec3 warm_diff = mix(warm_shadow_tint * 0.14, vec3(1.0), wrap_diff);

		// 2. Backlit ear/nose/lip translucency (Mobile Metal + Forward+ safe)
		float back_dot = pow(clamp(dot(v, -l + n * 0.35), 0.0, 1.0), 3.0);
		vec3 translucency = sss_tint * back_dot * v_thickness * translucency_strength;

		vec3 light_energy = LIGHT_COLOR / PI;

		if (ttsim_painted) {
			// Soft 3-band painterly skin ramp harmonized with TokenToon (cast shadow folded cleanly).
			float t = wrap_diff * ATTENUATION;
			vec3 bw = ttsim_band_weights(t, painted_band_edges, painted_band_soft);
			float band_val = painted_shade_gain * bw.x + painted_mid_gain * bw.y + painted_lit_gain * bw.z;
			// Blend 78% 3-band + 22% continuous wrap so noses and cheeks stay velvety, never harsh blocks.
			float skin_diff = mix(t * painted_lit_gain + painted_shade_gain * 0.42 * (1.0 - t), band_val, 0.78);
			vec3 warm_lift = mix(warm_shadow_tint * 0.10, vec3(0.0), bw.y + bw.z);
			DIFFUSE_LIGHT += light_energy * (vec3(skin_diff) + warm_lift + (scatter * 0.80 + translucency * 0.85) * ATTENUATION);

			// Subtle warm-rose / cool-violet miniature shade bounce matching TokenToon without greying skin.
			vec3 shade_t = ttsim_shade_tint(
				ALBEDO,
				painted_warm_shade,
				painted_cool_shade,
				painted_tint_strength,
				0.35
			);
			SPECULAR_LIGHT += light_energy * shade_t * (bw.x + painted_mid_tint * bw.y);
		} else if (stylized_shading) {
			// Painterly soft-ramped shading (Arcane / Overwatch smooth tonal step)
			float banded = smoothstep(0.12, 0.60, wrap_diff) * 0.52 + wrap_diff * 0.48;
			vec3 painterly_diff = mix(warm_shadow_tint * 0.12, vec3(1.0), banded);
			DIFFUSE_LIGHT += (painterly_diff + scatter + translucency) * ATTENUATION * light_energy;
		} else {
			DIFFUSE_LIGHT += (warm_diff + scatter + translucency) * ATTENUATION * light_energy;
		}

		// 3. Dual-lobe stylized skin specular + glossy wet lip zone (Linear-tonemap-safe ceiling)
		vec3 h = normalize(l + v);
		float ndoth = max(dot(n, h), 0.0);
		float ndotv = max(dot(n, v), 0.0);
		float fresnel = 0.028 + 0.14 * pow(1.0 - ndotv, 4.0);

		float exp_broad = mix(8.0, 26.0, 1.0 - ROUGHNESS);
		float exp_tight = mix(48.0, 190.0, clamp(1.0 - ROUGHNESS + v_lip_wetness * 0.35, 0.0, 1.0));
		float lobe_broad = pow(ndoth, exp_broad) * (1.0 - ROUGHNESS) * 0.85;
		float lobe_tight = pow(ndoth, exp_tight) * (dual_lobe_ratio + v_lip_wetness * 1.55);

		float spec = (lobe_broad + lobe_tight) * fresnel * mix(0.65, 1.0, v_cavity_ao);
		if (ttsim_painted) {
			spec = (spec * 0.72) / (1.0 + spec * 0.35);
		}
		SPECULAR_LIGHT += spec * max(ndotl, 0.0) * ATTENUATION * LIGHT_COLOR;
	}
}
