shader_type spatial;
render_mode unshaded, depth_test_inverted, depth_draw_never, cull_back, blend_mix, shadows_disabled;
// Skips ground and ground-cover pixels AND Pass 1's union silhouette mask (all stencil == 1),
// and writes 1 so overlapping submeshes never overdraw the outer stroke.
stencil_mode read, write, compare_not_equal, 1;

/*
 * Token ghost — Architecture A2 (2-Pass Stencil Union Outline, depth_test_inverted)
 * =================================================================================
 *
 * Draws ONE crisp double-stroke outline around only the outer silhouette of the occluded part of
 * a token (no fill, no interior part edges, hardware Early-Z / TBDR HSR preserved):
 *   1. Pass 1 (`token_ghost_mark.gdshader`, priority 7): writes stencil 1 across the token's
 *      un-extruded union silhouette with depth_test_disabled + depth_draw_never.
 *   2. Pass 2 (this shader, priority 8): extrudes vertices outward along NORMAL by (line_px +
 *      inner_px) * width_scale in 1080p-scaled screen pixels, runs depth_test_inverted so only
 *      pixels behind an occluder pass, skips stencil == 1 (both Pass 1's union body AND the
 *      ground / meadow grass GROUND_STENCIL = 1), and writes stencil 1 to prevent self-overdraw.
 *
 * One single shared ShaderMaterial serves every token via 2 instance uniforms pinned to slots
 * 14..15 so overlays never collide with base mesh shaders (avatar_figure 0..2, token_toon 0,
 * body_cutout 0..8, garment_painted 0..9, hair_cards 0..7).
 */

uniform float line_px : hint_range(0.0, 8.0) = 1.5;
uniform float inner_px : hint_range(0.0, 8.0) = 2.7;
uniform float line_alpha : hint_range(0.0, 1.0) = 0.95;
// Small view-space Z bias toward camera (meters) preventing equal-depth self-edge hits under
// depth_test_inverted (<= in reverse-Z) on unoccluded silhouette pixels including MSAA 4x.
uniform float depth_bias_m : hint_range(0.0, 0.3) = 0.04;

// Per-instance stroke colors & width multiplier pinned to slots 14..15:
//   ghost_line_color.rgb = dark outer ink, ghost_line_color.a = width_scale (1.0 or 1.35)
//   ghost_line_inner.rgb = bright inner tint
instance uniform vec4 ghost_line_color : source_color, instance_index(14) = vec4(0.08, 0.14, 0.22, 1.0);
instance uniform vec4 ghost_line_inner : source_color, instance_index(15) = vec4(0.75, 0.85, 1.0, 1.0);

// Eye view range fade (EyeCanopy.ghost_weight): w = map scale, 0 outside eye view.
global uniform vec4 canopy_eye;
const float GHOST_START = 30.0;
const float GHOST_END = 50.0;

void vertex() {
	float width_scale = max(ghost_line_color.a, 0.25);
	float scale = max(VIEWPORT_SIZE.y / 1080.0, 0.25);
	float width = (line_px + inner_px) * width_scale * scale;
	vec3 view_pos = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec4 clip = PROJECTION_MATRIX * vec4(view_pos, 1.0);
	vec4 clip_b = PROJECTION_MATRIX * vec4(view_pos.xy, view_pos.z + depth_bias_m, 1.0);
	clip.z = clip_b.z * (clip.w / max(clip_b.w, 1e-5));
	vec3 view_normal = normalize(MODELVIEW_NORMAL_MATRIX * NORMAL);
	vec2 dir = (PROJECTION_MATRIX * vec4(view_normal, 0.0)).xy;
	if (dot(dir, dir) > 1e-8) {
		clip.xy += normalize(dir) * (2.0 * width / VIEWPORT_SIZE) * clip.w;
	}
	POSITION = clip;
}

void fragment() {
	float fade = 1.0;
	if (canopy_eye.w > 0.0 && PROJECTION_MATRIX[3][3] < 0.5) {
		fade = 1.0 - smoothstep(GHOST_START * canopy_eye.w, GHOST_END * canopy_eye.w, length(VERTEX));
		if (fade <= 0.01) {
			discard;
		}
	}
	float width_scale = max(ghost_line_color.a, 0.25);
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float gradient = length(vec2(dFdx(facing), dFdy(facing)));
	float scale = max(VIEWPORT_SIZE.y / 1080.0, 0.25);
	float outer_w = line_px * width_scale;
	// On flat or low-curvature proxy facets where dFdx(facing) vanishes, keep the bright inner
	// stroke readable rather than collapsing the entire band into the dark outer ink.
	float d = gradient < 1e-4 ? (facing > 0.20 ? outer_w + 1.0 : 0.0) : 0.5 * facing / gradient / scale;
	float aa = 0.6;
	float in_outer = 1.0 - smoothstep(outer_w - aa, outer_w + aa, d);
	ALBEDO = mix(ghost_line_inner.rgb, ghost_line_color.rgb, in_outer);
	ALPHA = line_alpha * fade;
}
