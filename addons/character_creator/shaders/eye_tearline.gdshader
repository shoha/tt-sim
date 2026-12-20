shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, specular_schlick_ggx;

// Glossy wet translucent lower-lid tear-line meniscus shader (Mobile Metal + Forward+)

uniform vec4 tint_color : source_color = vec4(1.0, 0.95, 0.93, 1.0);
uniform float base_opacity : hint_range(0.0, 0.6) = 0.16;
uniform float glint_strength : hint_range(0.0, 4.0) = 1.85;

varying vec3 v_normal_vs;

void fragment() {
	vec3 n = normalize(FRONT_FACING ? NORMAL : -NORMAL);
	v_normal_vs = n;
	vec3 v = normalize(VIEW);
	float fresnel = pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 3.0);

	// Feather smoothly along the vertical strip edges so it merges seamlessly with lower lid
	float edge_fade = sin(clamp(UV.y, 0.0, 1.0) * PI);
	float corner_fade = smoothstep(0.0, 0.14, UV.x) * (1.0 - smoothstep(0.86, 1.0, UV.x));
	float mask = edge_fade * corner_fade;

	ALBEDO = tint_color.rgb;
	ALPHA = clamp((base_opacity + fresnel * 0.28) * mask, 0.0, 0.52);
	METALLIC = 0.0;
	ROUGHNESS = 0.04;
	SPECULAR = 1.0;
}

void light() {
	vec3 n = normalize(v_normal_vs);
	vec3 l = normalize(LIGHT);
	vec3 v = normalize(VIEW);
	vec3 h = normalize(l + v);
	float ndotl = max(dot(n, l), 0.0);
	float ndoth = max(dot(n, h), 0.0);
	float wet_glint = pow(ndoth, 280.0) * 5.0 * glint_strength + pow(ndoth, 40.0) * 0.35;
	SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * ndotl * wet_glint;
}
