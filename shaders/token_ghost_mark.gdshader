shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_back, blend_mix, shadows_disabled;
// Marks every pixel covered by the token's un-extruded union silhouette with TokenGhost.GROUND_STENCIL
// (1) while keeping hardware Early-Z / TBDR HSR and the scene depth buffer intact.
stencil_mode write, compare_always, 1;

void fragment() {
	ALBEDO = vec3(0.0);
	ALPHA = 0.0;
}
