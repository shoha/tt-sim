shader_type spatial;
render_mode cull_back, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Painterly Stylized PBR Skin & Garment Cutout Shader (Godot 4.8 Mobile Metal + Forward+)
// Features:
//   - 2K Cycles-baked Cavity AO + 3-zone facial warmth + zoned wet-lip/satin/velvet roughness
//   - Coral-peach wrapped-diffuse SSS + backlit ear/nose/lip translucency (skin_thickness_sss.png)
//   - Dual-lobe satin skin + glossy wet-lip specular, warm shadow bounce (zero dead gray clay!)
//   - Zero uncanny Voronoi skin pores!

uniform vec4 skin_color : source_color = vec4(0.84, 0.67, 0.55, 1.0);
uniform sampler2D albedo_texture : source_color, filter_linear_mipmap, repeat_enable;
uniform bool has_albedo_texture = false;
uniform float roughness_value : hint_range(0.0, 1.0) = 0.58;
uniform float metallic_value : hint_range(0.0, 1.0) = 0.0;
uniform bool stylized_shading = true;
uniform vec4 stylized_rim_color : source_color = vec4(1.0, 0.92, 0.84, 1.0);
uniform float stylized_rim_strength : hint_range(0.0, 1.0) = 0.16;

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

void fragment() {
	if (cutout_enabled) {
		float mask_val = texture(cutout_mask, UV).r;
		if (mask_val >= cutout_threshold) {
			discard;
		}
	}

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
		albedo *= mix(vec3(1.0), ao_tint, cavity_ao_strength);
	}
	v_cavity_ao = ao;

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
	if (stylized_shading) {
		float rim = pow(1.0 - ndotv, 3.0) * stylized_rim_strength;
		EMISSION = mix(albedo, stylized_rim_color.rgb, 0.45) * rim;
		// Keep satin face + glossy wet lips intact even in Stylized Painterly mode!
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

	if (stylized_shading) {
		// Painterly soft-ramped shading (Arcane / Overwatch smooth tonal step)
		float banded = smoothstep(0.12, 0.60, wrap_diff) * 0.52 + wrap_diff * 0.48;
		vec3 painterly_diff = mix(warm_shadow_tint * 0.12, vec3(1.0), banded);
		DIFFUSE_LIGHT += (painterly_diff + scatter + translucency) * ATTENUATION * LIGHT_COLOR / PI;
	} else {
		DIFFUSE_LIGHT += (warm_diff + scatter + translucency) * ATTENUATION * LIGHT_COLOR / PI;
	}

	// 3. Dual-lobe stylized skin specular + glossy wet lip zone
	vec3 h = normalize(l + v);
	float ndoth = max(dot(n, h), 0.0);
	float ndotv = max(dot(n, v), 0.0);
	float fresnel = 0.028 + 0.14 * pow(1.0 - ndotv, 4.0);

	float exp_broad = mix(8.0, 26.0, 1.0 - ROUGHNESS);
	float exp_tight = mix(48.0, 190.0, clamp(1.0 - ROUGHNESS + v_lip_wetness * 0.35, 0.0, 1.0));
	float lobe_broad = pow(ndoth, exp_broad) * (1.0 - ROUGHNESS) * 0.85;
	float lobe_tight = pow(ndoth, exp_tight) * (dual_lobe_ratio + v_lip_wetness * 1.55);

	float spec = (lobe_broad + lobe_tight) * fresnel * mix(0.65, 1.0, v_cavity_ao);
	SPECULAR_LIGHT += spec * max(ndotl, 0.0) * ATTENUATION * LIGHT_COLOR;
}
