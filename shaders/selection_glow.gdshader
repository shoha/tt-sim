shader_type spatial;
render_mode unshaded, cull_front, depth_test_disabled, depth_draw_never, fog_disabled;

/*
 * Selection Glow Shader (Depth-Projected Terrain-Conforming Decal Ring)
 * =====================================================================
 *
 * Projects a soft painterly selection contour ring + inner glow directly onto
 * visible terrain, slopes, ramps, and stairs via hint_depth_texture world
 * reconstruction inside a compact BoxMesh decal volume centered at the token's
 * base (SelectionGlowRenderer). Renders identically on Forward Mobile (Metal)
 * and Forward+ with zero flat-quad clipping.
 */

uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;

// Glow color with alpha for intensity control
uniform vec4 glow_color : source_color = vec4(1.0, 0.8, 0.2, 0.8);
// Falloff controls how quickly the inner glow fades (higher = tighter glow)
uniform float falloff : hint_range(0.5, 5.0) = 2.0;
// Pulse animation speed (0 to disable)
uniform float pulse_speed : hint_range(0.0, 5.0) = 1.5;
// Pulse intensity variation (0 to 1)
uniform float pulse_amount : hint_range(0.0, 1.0) = 0.3;
// Emission energy multiplier for brightness
uniform float emission_energy : hint_range(0.0, 5.0) = 1.25;

varying vec3 v_center;
varying vec2 v_extents;

void vertex() {
	v_center = MODEL_MATRIX[3].xyz;
	// BoxMesh size is (2, 2, 2), so basis column lengths equal world half-extents (radius, half_h).
	v_extents = vec2(
		max(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[2].xyz)),
		length(MODEL_MATRIX[1].xyz)
	);
}

void fragment() {
	// Reject sky/void pixels (reversed-Z: far plane = 0.0).
	float raw_depth = texture(depth_texture, SCREEN_UV).r;
	if (raw_depth < 0.0001) {
		discard;
	}
	vec4 clip_pos = vec4(SCREEN_UV * 2.0 - 1.0, raw_depth, 1.0);
	vec4 view_pos = INV_PROJECTION_MATRIX * clip_pos;
	view_pos /= view_pos.w;
	vec3 world_pos = (INV_VIEW_MATRIX * view_pos).xyz;

	vec3 rel = world_pos - v_center;
	float radius = max(v_extents.x, 0.05);
	float half_h = max(v_extents.y, 0.15);
	float dist = length(rel.xz) / radius;
	if (dist > 1.0 || rel.y < -half_h || rel.y > half_h) {
		discard;
	}

	// Keep the token's own center legs/plinth clean while wrapping smoothly up slopes & stairs
	// around the outer selection ring.
	float up_cap = mix(0.10, half_h * 0.88, smoothstep(0.32, 0.72, dist));
	float fade_up = 1.0 - smoothstep(up_cap * 0.55, up_cap, max(rel.y, 0.0));
	float fade_down = 1.0 - smoothstep(half_h * 0.60, half_h, max(-rel.y, 0.0));
	float v_fade = fade_up * fade_down;
	if (v_fade <= 0.002) {
		discard;
	}

	// Soft inner aura + crisp-yet-painterly outer contour ring hugging the conformed surface.
	float inner = (1.0 - smoothstep(0.0, 0.96, pow(dist, falloff))) * 0.42;
	float ring = (1.0 - smoothstep(0.035, 0.13, abs(dist - 0.80))) * 0.92;
	float shape = clamp(max(inner, ring), 0.0, 1.0) * v_fade;

	float pulse = 1.0;
	if (pulse_speed > 0.0) {
		pulse = 1.0 - pulse_amount + pulse_amount * (0.5 + 0.5 * sin(TIME * pulse_speed));
	}
	float intensity = shape * pulse;

	vec3 col = glow_color.rgb * clamp(emission_energy, 0.5, 1.6);
	ALBEDO = col;
	ALPHA = clamp(intensity * glow_color.a, 0.0, 1.0);
}
