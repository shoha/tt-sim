shader_type sky;

// Studio photography cyclorama + high-dynamic-range softbox reflection panels.
// In AT_CUBEMAP_PASS (IBL & metallic reflections), bright softboxes provide crisp
// studio highlights for steel, gold, cornea catchlights, and glass.
// In the camera background pass, a calm dark slate gradient keeps the silhouette clean.

uniform vec3 bg_zenith : source_color = vec3(0.06, 0.075, 0.105);
uniform vec3 bg_horizon : source_color = vec3(0.14, 0.165, 0.21);
uniform vec3 bg_ground : source_color = vec3(0.05, 0.058, 0.078);

uniform vec3 key_box_color : source_color = vec3(1.0, 0.94, 0.85);
uniform float key_box_energy = 5.2;

uniform vec3 fill_box_color : source_color = vec3(0.76, 0.87, 1.0);
uniform float fill_box_energy = 2.4;

uniform vec3 rim_box_color : source_color = vec3(0.92, 0.96, 1.0);
uniform float rim_box_energy = 5.6;

float softbox_panel(vec3 dir, vec3 center_dir, vec2 half_size, float softness) {
	vec3 c = normalize(center_dir);
	float d = dot(dir, c);
	if (d <= 0.1) {
		return 0.0;
	}
	vec3 up_ref = abs(c.y) > 0.92 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
	vec3 right = normalize(cross(up_ref, c));
	vec3 up = cross(c, right);
	// Project onto tangent plane of the panel
	vec2 p = vec2(dot(dir, right), dot(dir, up)) / max(d, 0.15);
	vec2 q = abs(p) - half_size;
	float dist = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0);
	return 1.0 - smoothstep(-softness, softness, dist);
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float h = dir.y;

	// Clean dark slate studio cyclorama gradient
	vec3 col;
	if (h >= 0.0) {
		col = mix(bg_horizon, bg_zenith, pow(clamp(h, 0.0, 1.0), 0.65));
	} else {
		col = mix(bg_horizon * 0.82, bg_ground, pow(clamp(-h, 0.0, 1.0), 0.55));
	}

	if (AT_CUBEMAP_PASS) {
		// Warm 3/4 upper-right key softbox
		float key_mask = softbox_panel(dir, vec3(0.58, 0.55, 0.60), vec2(0.36, 0.26), 0.07);
		// Cool left fill softbox
		float fill_mask = softbox_panel(dir, vec3(-0.74, 0.28, 0.60), vec2(0.34, 0.30), 0.10);
		// Crisp overhead / rear rim strip softbox
		float rim_mask = softbox_panel(dir, vec3(-0.18, 0.78, -0.60), vec2(0.52, 0.15), 0.06);
		// Secondary side accent strip for lively armor curvature reflections
		float accent_mask = softbox_panel(dir, vec3(0.86, 0.12, -0.48), vec2(0.14, 0.42), 0.06);
		// R2-P2-1: Crisp front-3/4 portrait catchlight softbox + secondary fill glint for unmistakable lively eye catchlights
		float catchlight_mask = softbox_panel(dir, vec3(0.24, 0.30, 0.92), vec2(0.16, 0.12), 0.020);
		float glint_fill_mask = softbox_panel(dir, vec3(-0.32, 0.20, 0.92), vec2(0.08, 0.07), 0.020);

		col += key_box_color * key_box_energy * key_mask;
		col += fill_box_color * fill_box_energy * fill_mask;
		col += rim_box_color * rim_box_energy * rim_mask;
		col += fill_box_color * (fill_box_energy * 0.85) * accent_mask;
		col += vec3(1.0, 0.99, 0.96) * 20.0 * catchlight_mask;
		col += vec3(0.92, 0.96, 1.0) * 9.0 * glint_fill_mask;

		// Soft warm floor bounce so lower metal bevels have natural grounding
		float floor_bounce = smoothstep(0.05, -0.65, h);
		col += vec3(0.14, 0.13, 0.12) * floor_bounce;
	} else {
		// Subtle studio radial vignette behind the character for visual depth
		float subtle_glow = exp(-pow(h - 0.08, 2.0) * 6.0) * 0.04;
		col += vec3(0.75, 0.82, 0.92) * subtle_glow;
	}

	COLOR = col;
}
