shader_type spatial;
render_mode cull_back, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Hand-Painted Tabletop Miniature Garment & Plinth Shader for tt-sim's Painted Look.
// Combines TokenToon's 3-band painterly ramp, violet/indigo shade tint, Linear-safe albedo knee,
// warm tabletop rim, figure_ambient / ambient_override, light_pool.gdshaderinc fire pools, and
// hidden_fade Bayer dither WHILE preserving fabric weave normals, satin leather sheen, gleaming
// steel/gold metallic highlights, and glossy visor/gem jewel reflections.

#include "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"

uniform vec4 albedo_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_albedo_tex = false;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_normal_tex = false;
uniform float normal_scale : hint_range(0.0, 2.0) = 0.25;
uniform sampler2D roughness_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_roughness_tex = false;
uniform vec3 uv1_scale = vec3(1.0, 1.0, 1.0);
uniform vec3 uv1_offset = vec3(0.0, 0.0, 0.0);

uniform float roughness_value : hint_range(0.04, 1.0) = 0.85;
uniform float metallic_value : hint_range(0.0, 1.0) = 0.0;
uniform float specular_value : hint_range(0.0, 1.0) = 0.35;
// Extra specular emphasis per material family (0.12 cloth, 0.50 satin leather, 1.25 brushed steel/gold).
uniform float spec_strength : hint_range(0.0, 2.5) = 0.25;
// Jewel / sci-fi visor glass mode (high-gloss Fresnel + subtle luminous inner jewel glow).
uniform float glass_mode : hint_range(0.0, 1.0) = 0.0;

uniform bool stylized_shading = true;
uniform bool ttsim_painted = true;
// Strictly clamped secondary hem inertia offset (nonzero only on flowing cloaks/robes/skirts).
instance uniform vec3 inertia_offset = vec3(0.0);
// Smooth world-space ground-plane resting clamp for flowing garments during supine collapse.
// Declared before inertia_hem_scale so instance uniform indices match hair_cards.gdshader on
// mixed-shader meshes (e.g. hair_ponytail's hair cards + cloth hair tie).
instance uniform float floor_clamp_weight : hint_range(0.0, 1.0) = 0.0;
instance uniform float floor_clamp_y = 0.004;
// Scales hem band height from character hip_ratio (0.0 damps hem sway during downed clips).
instance uniform float inertia_hem_scale = 1.0;
uniform float inertia_hem_weight : hint_range(0.0, 1.0) = 0.0;

group_uniforms painted_look;
uniform float shade_gain : hint_range(0.0, 1.0) = 0.30;
uniform float mid_gain : hint_range(0.0, 1.2) = 0.66;
uniform float lit_gain : hint_range(0.5, 1.5) = 0.88;
uniform vec2 band_edges = vec2(0.18, 0.56);
uniform float band_soft : hint_range(0.01, 0.4) = 0.10;
uniform float wrap : hint_range(0.0, 1.0) = 0.32;
uniform float saturation : hint_range(0.5, 1.8) = 1.12;
uniform float knee : hint_range(0.3, 1.0) = 0.64;
uniform vec3 warm_shade = vec3(0.50, 0.24, 0.94);
uniform vec3 cool_shade = vec3(0.14, 0.24, 0.92);
uniform float tint_strength : hint_range(0.0, 1.0) = 0.36;
uniform float mid_tint : hint_range(0.0, 1.0) = 0.22;
uniform vec3 rim_color : source_color = vec3(1.0, 0.86, 0.62);
uniform float rim_power : hint_range(0.5, 8.0) = 3.0;
uniform float rim_strength : hint_range(0.0, 1.5) = 0.24;
uniform float rim_tint : hint_range(0.0, 1.0) = 0.48;

varying vec3 f_lpw;
varying float v_metal;
varying float v_rough;
varying float v_glass;
varying vec3 v_base_albedo;

void vertex() {
	if (inertia_hem_weight > 0.001 && inertia_hem_scale > 0.001) {
		float hem_scale = clamp(inertia_hem_scale, 0.35, 1.35);
		float hem_w = smoothstep(0.85 * hem_scale, 0.18 * hem_scale, VERTEX.y) * inertia_hem_weight;
		vec3 clamped = clamp(inertia_offset, vec3(-0.024), vec3(0.024));
		float mag = length(clamped);
		VERTEX += clamped * (hem_w * hem_w) + NORMAL * (mag * 0.18 * hem_w);
	}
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
}

float painted_spec_lobe(vec3 n, vec3 l, vec3 v, float rough, float metal, float glass) {
	vec3 h = normalize(l + v);
	float ndoth = max(dot(n, h), 0.0);
	float ndotv = max(dot(n, v), 0.0);
	float f0 = mix(0.04, 0.72, metal);
	f0 = mix(f0, 0.14, glass);
	float fresnel = f0 + (1.0 - f0) * pow(1.0 - ndotv, 4.0);

	float gloss = clamp(1.0 - rough, 0.0, 1.0);
	float exp_broad = mix(8.0, 42.0, gloss * gloss);
	float exp_tight = mix(36.0, 220.0, gloss);

	float broad = pow(ndoth, exp_broad) * mix(0.12, 0.78, gloss);
	float tight = pow(ndoth, exp_tight) * mix(0.08, 1.45, max(metal, glass));
	// Soft Linear-safe compression on sharp metallic glints so gold/steel gleam without chalk clipping.
	float raw = (broad + tight) * fresnel;
	return raw / (1.0 + raw * 0.70);
}

void fragment() {
	if (ttsim_is_hidden_discard(FRAGCOORD.xy)) {
		discard;
	}

	f_lpw = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 uv = UV * uv1_scale.xy + uv1_offset.xy;

	vec3 col = albedo_color.rgb;
	if (use_albedo_tex) {
		col *= texture(albedo_tex, uv).rgb;
	}

	float rough = roughness_value;
	if (use_roughness_tex) {
		rough *= texture(roughness_tex, uv).r;
	}
	rough = clamp(rough, 0.05, 0.98);

	if (use_normal_tex) {
		NORMAL_MAP = texture(normal_tex, uv).rgb;
		// Keep tactile fabric weave, pebbled leather, and brushed steel grain clear without noisy chatter.
		NORMAL_MAP_DEPTH = normal_scale * (ttsim_painted ? 0.78 : (stylized_shading ? 0.65 : 1.0));
	}

	float metal = clamp(metallic_value, 0.0, 1.0);
	float glass = clamp(glass_mode, 0.0, 1.0);

	if (ttsim_painted) {
		// Slightly higher knee on gleaming metals/jewels so bright steel & gold stay lively without washout.
		float eff_knee = mix(knee, 0.70, max(metal * 0.65, glass));
		float eff_sat = mix(saturation, saturation * 1.04, glass);
		col = ttsim_albedo_knee(col, eff_sat, eff_knee);
	}

	v_metal = metal;
	v_rough = rough;
	v_glass = glass;
	v_base_albedo = col;

	ALBEDO = col;
	// Keep real sky/softbox IBL reflection on metals & glass while preventing washout under Linear tonemap.
	METALLIC = ttsim_painted ? (metal * 0.52) : metal;
	ROUGHNESS = ttsim_painted ? mix(max(rough, 0.58), clamp(rough, 0.20, 0.44), max(metal, glass)) : rough;
	SPECULAR = specular_value;

	vec3 amb_tint = ttsim_ambient_tint();
	float ndotv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float rim = pow(1.0 - ndotv, rim_power);
	float pale = clamp(dot(col, TTSIM_LUMA), 0.0, 1.0);
	float rim_keep = ttsim_use_light_pool() ? TTSIM_POOL_RIM_KEEP : 1.0;

	if (ttsim_painted) {
		vec3 rim_col = mix(rim_color, col * 1.45, rim_tint);
		vec3 emit = rim_col * rim * rim_strength * mix(1.0, 0.45, pale) * rim_keep * amb_tint;
		// Subtle jewel inner glow on circlet gem / sci-fi visor so accents read at tabletop distance.
		emit += col * glass * 0.24 * amb_tint * mix(1.0, 0.55, 1.0 - rim_keep);
		EMISSION = emit;
	} else if (stylized_shading) {
		EMISSION = mix(rim_color, col * 1.3, rim_tint) * rim * rim_strength * 0.65;
	} else {
		EMISSION = col * glass * 0.14;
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
		float diff_weight = mix(1.0, 0.62, v_metal);
		DIFFUSE_LIGHT += p_diff * diff_weight;
		SPECULAR_LIGHT += p_spec * mix(1.0, 0.72, v_metal);

		// Metallic armor, satin leather, and jewels catch warm firelight specular toward the hearth!
		vec3 pool_l_vs = normalize((VIEW_MATRIX * vec4(src_ws, 0.0)).xyz);
		float p_ndotl = max(dot(n, pool_l_vs), 0.0);
		float p_lobe = painted_spec_lobe(n, pool_l_vs, v, v_rough, v_metal, v_glass);
		vec3 spec_col = mix(vec3(1.0), v_base_albedo * 1.28 + vec3(0.08), v_metal);
		SPECULAR_LIGHT += lit_col * spec_col * p_lobe * spec_strength * p_ndotl * reach * 1.35;
	} else if (ttsim_painted) {
		// 3-band painterly ramp matching TokenToon (slightly punchier band contrast on metals).
		float w = mix(wrap, wrap * 0.68, v_metal);
		float t = clamp((dot(n, l) + w) / (1.0 + w), 0.0, 1.0) * ATTENUATION;
		vec3 light_energy = LIGHT_COLOR / PI;
		vec3 bw = ttsim_band_weights(t, band_edges, band_soft);
		float s_gain = mix(shade_gain, shade_gain * 0.78, v_metal);
		float m_gain = mix(mid_gain, mid_gain * 0.92, v_metal);
		float l_gain = mix(lit_gain, lit_gain * 1.05, v_metal);
		float band_val = s_gain * bw.x + m_gain * bw.y + l_gain * bw.z;
		// Keep painted diffuse value present on metals too so plate never looks black in flat sky.
		float diff_share = mix(1.0, 0.58, v_metal) * (1.0 - v_glass * 0.45);
		DIFFUSE_LIGHT += light_energy * band_val * diff_share;

		// Per-fragment violet/indigo painterly shade bounce.
		vec3 shade_t = ttsim_shade_tint(
			v_base_albedo,
			warm_shade,
			cool_shade,
			tint_strength * mix(1.0, 0.78, v_metal),
			0.25
		);
		SPECULAR_LIGHT += light_energy * shade_t * (bw.x + mid_tint * bw.y);

		// Tactile satin leather + gleaming hand-painted steel/gold + jewel glass specular.
		float ndotl = max(dot(n, l), 0.0);
		float lobe = painted_spec_lobe(n, l, v, v_rough, v_metal, v_glass);
		// On metals, step the specular slightly so highlights read like crisp hand-painted NMM strokes.
		float painted_lobe = mix(lobe, smoothstep(0.05, 0.45, lobe) * 0.42 + lobe * 0.68, v_metal * 0.65);
		vec3 spec_col = mix(vec3(1.0, 0.98, 0.94), v_base_albedo * 1.32 + vec3(0.08), v_metal);
		SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * ndotl * spec_col * painted_lobe * spec_strength;
	} else {
		float ndotl = max(dot(n, l), 0.0);
		float wrap_d = clamp((dot(n, l) + 0.20) / 1.20, 0.0, 1.0);
		float d = stylized_shading ? (smoothstep(0.14, 0.62, wrap_d) * 0.60 + wrap_d * 0.40) : ndotl;
		DIFFUSE_LIGHT += LIGHT_COLOR / PI * d * ATTENUATION * (1.0 - v_metal * 0.65);
		float lobe = painted_spec_lobe(n, l, v, v_rough, v_metal, v_glass);
		vec3 spec_col = mix(vec3(1.0), v_base_albedo * 1.2 + vec3(0.06), v_metal);
		SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * ndotl * spec_col * lobe * spec_strength;
	}
}
