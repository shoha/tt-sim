shader_type spatial;
render_mode unshaded, depth_test_inverted, depth_draw_never, cull_disabled, blend_mix, shadows_disabled;
// Skips visible ground and ground-cover pixels (GROUND_STENCIL = 1) so the ring draws only
// through real occluders (walls, tree trunks, canopies) and never over open ground or avatars.
stencil_mode read, compare_not_equal, 1;

/*
 * Token ghost fallback ground ring (TokenGhost Option D, drawn by TokenMarkers)
 * ============================================================================
 *
 * One MultiMeshInstance3D draws a subtle muted storybook chalk ground ring behind deeply
 * occluded tokens on Low/Lowest graphics tiers or overflow past BUDGET_TOKENS (16): 2 tris/token,
 * zero skinning, 1 draw call total. Uses depth_test_inverted + stencil_mode read != 1 so rings
 * never paint over visible avatars, open ground, or foreground trunks.
 *   COLOR.rgb           = muted warm inner chalk tint
 *   COLOR.a             = opacity (0.55 scaled by pin alpha)
 *   INSTANCE_CUSTOM.rgb = soft dark outer ink tint (passed via varying from vertex)
 */

varying vec3 v_outer_ink;

void vertex() {
	v_outer_ink = INSTANCE_CUSTOM.rgb;
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float aa = max(fwidth(r) * 1.4, 0.014);
	float ink_mask = smoothstep(0.80 - aa, 0.80 + aa, r) * (1.0 - smoothstep(0.94 - aa, 0.94 + aa, r));
	float core_mask = smoothstep(0.835 - aa, 0.835 + aa, r) * (1.0 - smoothstep(0.905 - aa, 0.905 + aa, r));
	if (ink_mask <= 0.01) {
		discard;
	}
	ALBEDO = mix(v_outer_ink, COLOR.rgb, core_mask);
	ALPHA = ink_mask * COLOR.a;
}
