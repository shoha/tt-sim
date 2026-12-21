shader_type spatial;
render_mode cull_back, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Unified Opaque Living Stylized Eye Shader (Godot 4.7+ Mobile Metal + Forward+)
// Harmonized with tt-sim's Painted Look (Linear tonemap catchlight calibration, tabletop iris
// saturation boost, figure_ambient / ambient_override, light_pool.gdshaderinc, hidden_fade dither).
// Aligned with BaseBody Eyes mesh planar-front circular UV0:
//   center = (0.5, 0.5), v = 0 top, v = 1 bottom; COLOR.r = 0.0 (left eye), 1.0 (right eye).

#include "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"

uniform vec4 iris_color : source_color = vec4(0.24, 0.52, 0.78, 1.0);
uniform vec4 iris_inner_color : source_color = vec4(0.92, 0.74, 0.36, 1.0);
uniform vec4 limbal_color : source_color = vec4(0.05, 0.09, 0.16, 1.0);
uniform vec4 sclera_color : source_color = vec4(0.96, 0.93, 0.89, 1.0);
uniform vec4 caruncle_color : source_color = vec4(0.86, 0.48, 0.46, 1.0);
uniform vec4 lid_shadow_color : source_color = vec4(0.26, 0.19, 0.29, 1.0);

uniform sampler2D iris_detail_tex : source_color, hint_default_white, filter_linear_mipmap, repeat_disable;
uniform bool has_iris_detail_tex = false;

uniform vec2 gaze_offset = vec2(0.0, 0.0); // Driven by LivingIdleController (-0.03..+0.03)
uniform float iris_radius : hint_range(0.10, 0.35) = 0.215;
uniform float pupil_radius : hint_range(0.03, 0.15) = 0.092;
uniform float parallax_depth : hint_range(0.0, 0.08) = 0.036;
uniform float cornea_ior : hint_range(1.1, 1.5) = 1.376;

uniform float upper_lid_shadow_height : hint_range(0.0, 0.65) = 0.44;
uniform float upper_lid_shadow_strength : hint_range(0.0, 0.9) = 0.68;
uniform float caustic_strength : hint_range(0.0, 3.0) = 1.35;
uniform float catchlight_strength : hint_range(0.0, 3.0) = 1.35;
uniform float painted_iris_saturation : hint_range(0.8, 1.6) = 1.18;
uniform float painted_knee : hint_range(0.4, 1.0) = 0.66;
uniform bool stylized_shading = true;
uniform bool ttsim_painted = true;

varying vec2 v_iris_local;
varying float v_iris_gate;
varying float v_lid_shadow;
varying vec3 v_tangent_vs;
varying vec3 v_binormal_vs;
varying vec3 f_lpw;

void fragment() {
	if (ttsim_is_hidden_discard(FRAGCOORD.xy)) {
		discard;
	}

	f_lpw = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;

	vec3 n = normalize(NORMAL);
	vec3 t = normalize(TANGENT - n * dot(TANGENT, n));
	vec3 b = cross(n, t);
	b *= (dot(b, BINORMAL) < 0.0) ? -1.0 : 1.0;
	v_tangent_vs = t;
	v_binormal_vs = b;

	// 1. Tangent-space view refraction through convex cornea (IOR 1.376)
	vec3 v = normalize(VIEW);
	vec3 v_ts = vec3(dot(v, t), dot(v, b), dot(v, n));
	vec3 ray = refract(-v_ts, vec3(0.0, 0.0, 1.0), 1.0 / cornea_ior);

	vec2 center = vec2(0.5, 0.5) + gaze_offset;
	vec2 p = UV - center;
	float r = length(p);

	// Iris boundary mask with soft painterly limbal feather
	float iris_mask = 1.0 - smoothstep(iris_radius - 0.012, iris_radius + 0.008, r);
	float depth_fade = 1.0 - smoothstep(iris_radius * 0.42, iris_radius, r);
	vec2 parallax_uv = UV + ray.xy * parallax_depth * depth_fade / max(-ray.z, 0.25);

	vec2 ip = parallax_uv - center;
	float ir = length(ip);
	float ir_norm = clamp(ir / max(iris_radius, 0.001), 0.0, 1.0);
	float ang = atan(ip.y, ip.x);

	// 2. Stylized luminous painterly iris (darker upper half, glowing lower bowl, crisp limbal ring)
	float pupil_mask = 1.0 - smoothstep(pupil_radius - 0.007, pupil_radius + 0.006, ir);
	float collarette = exp(-pow((ir_norm - 0.45) / 0.14, 2.0));
	float limbal = smoothstep(0.74, 1.0, ir_norm);
	float lower_glow = smoothstep(-0.35, 0.85, ip.y / max(iris_radius, 0.001));

	// Painterly radial iris fibers (stylized, clean, luminous)
	float fibers = 0.50
		+ 0.16 * sin(ang * 22.0 + ir_norm * 5.0)
		+ 0.11 * cos(ang * 41.0 - ir_norm * 6.5)
		+ 0.06 * sin(ang * 63.0 + 1.1);

	vec3 iris_base = iris_color.rgb;
	if (ttsim_painted) {
		// Gentle saturation lift keeps iris hues crisp and expressive at tabletop zoom.
		float ilum = dot(iris_base, TTSIM_LUMA);
		iris_base = max(mix(vec3(ilum), iris_base, painted_iris_saturation), vec3(0.0));
	}

	// Harmonize limbal ring and collarette with user-chosen iris_color
	vec3 harmonic_limbal = mix(limbal_color.rgb, iris_base * 0.14, 0.45);
	vec3 harmonic_inner = mix(iris_inner_color.rgb, iris_base * 1.25 + vec3(0.12, 0.09, 0.02), 0.45);

	vec3 iris_col = iris_base * mix(0.56, 1.24, lower_glow) * mix(0.84, 1.18, fibers);
	iris_col = mix(iris_col, harmonic_inner, collarette * 0.34);
	if (has_iris_detail_tex) {
		vec2 tex_uv = clamp(ip / (iris_radius * 2.0) + vec2(0.5), vec2(0.0), vec2(1.0));
		vec3 detail = texture(iris_detail_tex, tex_uv).rgb;
		iris_col *= mix(vec3(1.0), detail * 1.25, 0.55);
	}
	iris_col = mix(iris_col, harmonic_limbal, limbal * 0.90);
	// Crisp deep velvet-black pupil (zero washed-out gray fog!)
	iris_col = mix(iris_col, vec3(0.010, 0.010, 0.018), pupil_mask);

	// 3. Warm ivory sclera with soft orbital corner warmth & nasal caruncle blush
	float edge_dist = smoothstep(0.24, 0.48, length(UV - vec2(0.5)));
	float nasal_u = (COLOR.r < 0.5) ? (1.0 - UV.x) : UV.x;
	float caruncle_mask = smoothstep(0.70, 0.94, nasal_u) * (1.0 - smoothstep(0.08, 0.30, abs(UV.y - 0.52)));
	vec3 scl_col = sclera_color.rgb;
	scl_col = mix(scl_col, scl_col * vec3(0.95, 0.86, 0.83), edge_dist * 0.50);
	scl_col = mix(scl_col, caruncle_color.rgb, caruncle_mask * 0.54);

	vec3 base_col = mix(scl_col, iris_col, iris_mask);

	// 4. Bold arched upper-eyelid ambient shadow crescent across top ~30% of visible eye
	float arch_curve = 0.048 * pow((UV.x - 0.5) * 2.0, 2.0);
	float shadow_band = 1.0 - smoothstep(
		upper_lid_shadow_height - 0.13 + arch_curve,
		upper_lid_shadow_height + 0.04 + arch_curve,
		UV.y
	);
	v_lid_shadow = shadow_band * upper_lid_shadow_strength;
	base_col = mix(base_col, base_col * lid_shadow_color.rgb, v_lid_shadow);

	if (ttsim_painted) {
		// Linear-safe sclera luminance knee keeps whites warm ivory without chalk clipping.
		base_col = ttsim_albedo_knee(base_col, 1.0, painted_knee);
	}

	// 5. Crisp multi-point catchlights calibrated for Linear tonemap & room mood
	vec2 cl_uv = (UV - center) / max(iris_radius, 0.001);
	float key_cl = 1.0 - smoothstep(0.16, 0.27, length((cl_uv - vec2(-0.36, -0.30)) * vec2(0.85, 1.15)));
	float sub_cl = 1.0 - smoothstep(0.06, 0.11, length(cl_uv - vec2(-0.14, -0.48)));
	float rim_cl = 1.0 - smoothstep(0.06, 0.13, length(cl_uv - vec2(0.40, 0.36)));
	float cl_shape = (key_cl * 1.00 + sub_cl * 0.45 + rim_cl * 0.55) * iris_mask;

	vec3 amb_tint = ttsim_ambient_tint();
	vec3 cl_tint = vec3(1.0, 0.99, 0.96);
	float cl_scale = 0.62;
	if (ttsim_painted) {
		if (ttsim_use_light_pool()) {
			vec4 lp = lp_read(f_lpw, vec3(0.0, 1.0, 0.0));
			float reach = smoothstep(TTSIM_POOL_REACH.x, TTSIM_POOL_REACH.y, lp.a);
			vec3 fire_tint = lp_lin(lp_lit_of(lp.a > 0.0 ? lp.rgb : vec3(1.0)));
			cl_tint = mix(vec3(0.80, 0.84, 1.0), mix(vec3(1.0, 0.96, 0.88), fire_tint, 0.55), reach);
			cl_scale *= mix(0.26, 0.88, reach);
		} else {
			cl_tint *= mix(vec3(0.55), amb_tint, 0.45);
		}
	}
	vec3 catchlight = cl_tint * cl_shape * catchlight_strength * cl_scale;

	// Subtle luminous stylized iris self-glow on the lower bowl (rich jewel depth, never neon!)
	float lower_luma = lower_glow * (1.0 - pupil_mask) * iris_mask * (1.0 - v_lid_shadow);
	vec3 iris_vitality = iris_col * lower_luma * (stylized_shading ? 0.06 : 0.03)
		* (ttsim_painted ? mix(vec3(0.45), amb_tint, 0.55) : vec3(1.0));

	ALBEDO = base_col;
	EMISSION = catchlight + iris_vitality;
	METALLIC = 0.0;
	ROUGHNESS = mix(0.16, 0.03, iris_mask);
	SPECULAR = 0.92;

	v_iris_local = ip / max(iris_radius, 0.001);
	v_iris_gate = iris_mask * (1.0 - pupil_mask);
}

void light() {
	vec3 n = normalize(NORMAL);
	vec3 l = normalize(LIGHT);
	vec3 v = normalize(VIEW);
	float shadow_atten = mix(1.0, 0.44, v_lid_shadow);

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
		vec3 pool_l_vs = normalize((VIEW_MATRIX * vec4(src_ws, 0.0)).xyz);
		vec2 light_xy = vec2(dot(pool_l_vs, v_tangent_vs), dot(pool_l_vs, v_binormal_vs));
		vec2 caustic_delta = v_iris_local + normalize(light_xy + vec2(0.0001)) * 0.52;
		float caustic_spot = exp(-5.2 * dot(caustic_delta, caustic_delta));
		float caustic = caustic_strength * v_iris_gate * caustic_spot
			* clamp(length(light_xy) * 1.45, 0.28, 1.0) * reach;
		DIFFUSE_LIGHT += p_diff * shadow_atten + lit_col * caustic * 0.85;

		vec3 ph = normalize(pool_l_vs + v);
		float p_ndotl = max(dot(n, pool_l_vs), 0.0);
		float p_ndoth = max(dot(n, ph), 0.0);
		float p_glint = (pow(p_ndoth, 280.0) * 3.8 + pow(p_ndoth, 48.0) * 0.28) * p_ndotl * reach;
		SPECULAR_LIGHT += p_spec * 0.55 + lit_col * (p_glint / (1.0 + p_glint * 0.40)) * shadow_atten;
	} else {
		float ndotl = max(dot(n, l), 0.0);

		// Soft wrapped diffuse for sclera + iris
		float wrap = clamp((dot(n, l) + 0.28) / 1.28, 0.0, 1.0);

		// Opposite-side warm subsurface iris caustic glow:
		// Light entering from +light_xy refracts across the cornea and illuminates the -light_xy iris bowl!
		vec2 light_xy = vec2(dot(l, v_tangent_vs), dot(l, v_binormal_vs));
		vec2 caustic_delta = v_iris_local + normalize(light_xy + vec2(0.0001)) * 0.52;
		float caustic_spot = exp(-5.2 * dot(caustic_delta, caustic_delta));
		float caustic = caustic_strength * v_iris_gate * caustic_spot * clamp(length(light_xy) * 1.45, 0.28, 1.0);
		vec3 warm_caustic = vec3(1.12, 0.96, 0.80) * caustic;

		vec3 incoming = LIGHT_COLOR * ATTENUATION / PI;
		if (ttsim_painted) {
			float eye_diff = mix(0.36, 0.92, smoothstep(0.08, 0.65, wrap * ATTENUATION)) * shadow_atten;
			DIFFUSE_LIGHT += (LIGHT_COLOR / PI) * eye_diff + incoming * warm_caustic * 0.88;
		} else {
			DIFFUSE_LIGHT += incoming * (vec3(wrap * shadow_atten) + warm_caustic * 0.95);
		}

		// Sharp wet corneal specular glint (Linear-safe compression prevents blown-out eye white)
		vec3 h = normalize(l + v);
		float ndoth = max(dot(n, h), 0.0);
		float vdoth = clamp(dot(v, h), 0.0, 1.0);
		float fresnel = mix(0.04, 1.0, pow(1.0 - vdoth, 5.0));
		float glint_sharp = pow(ndoth, 360.0) * (ttsim_painted ? 4.8 : 7.5);
		float glint_broad = pow(ndoth, 48.0) * 0.32;
		float glint = fresnel * (glint_sharp + glint_broad);
		if (ttsim_painted) {
			glint = glint / (1.0 + glint * 0.38);
		}
		SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * ndotl * glint * shadow_atten;
	}
}
