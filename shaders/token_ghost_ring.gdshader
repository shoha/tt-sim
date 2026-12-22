shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, blend_mix, shadows_disabled;

/*
 * Token ghost fallback ground ring (TokenGhost Option D, drawn by TokenMarkers)
 * ============================================================================
 *
 * One MultiMeshInstance3D draws an unoccludable double-stroke painted ground ring around every
 * occluded token on Low/Lowest graphics tiers or overflow past BUDGET_TOKENS (16): 2 tris/token,
 * zero skinning, 1 draw call total.
 *   COLOR.rgb           = bright inner ring tint
 *   COLOR.a             = opacity
 *   INSTANCE_CUSTOM.rgb = dark outer ink tint (passed via varying from vertex)
 */

varying vec3 v_outer_ink;

void vertex() {
	v_outer_ink = INSTANCE_CUSTOM.rgb;
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float aa = max(fwidth(r) * 1.4, 0.018);
	float ink_mask = smoothstep(0.64 - aa, 0.64 + aa, r) * (1.0 - smoothstep(0.94 - aa, 0.94 + aa, r));
	float core_mask = smoothstep(0.71 - aa, 0.71 + aa, r) * (1.0 - smoothstep(0.87 - aa, 0.87 + aa, r));
	if (ink_mask <= 0.01) {
		discard;
	}
	ALBEDO = mix(v_outer_ink, COLOR.rgb, core_mask);
	ALPHA = ink_mask * COLOR.a;
}
