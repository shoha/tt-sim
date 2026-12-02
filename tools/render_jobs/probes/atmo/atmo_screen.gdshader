// Spike (look-atmosphere): one full-screen pass for the screen-side atmosphere directions.
// Painted depth bands (2): the further a pixel lies from the camera, the more it is pulled toward
// a pale cool air colour. Light with body (3): the whole frame screen-lifted toward the sky
// colour (darks gain the most: shadows filled with skylight), and a warm wash on the sun's side.
// A quad in front of the camera draws it; probes/atmo.gd sets every uniform.
//
// Round 2: no screen read. A hint_screen_texture copy is taken before the transparent pass, so a
// quad that wrote it back erased the painted water (round 1). The pass is now one premultiplied
// blend over the frame: dst * (1 - a)(1 - l)(1 - w) + the air, lift and wash colours.
shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, blend_premul_alpha, fog_disabled, shadows_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;

// Depth bands: view depth near_d is untouched, far_d takes the full amount.
uniform vec3 air_color : source_color = vec3(0.8, 0.88, 0.97);
uniform float near_d = 10.0;
uniform float far_d = 40.0;
uniform float air_amount = 0.0;
uniform float air_desat = 0.0;
uniform float air_soften = 0.0;
// Light with body: a screen lift toward lift_color, a warm wash toward the sun.
uniform vec3 lift_color : source_color = vec3(0.55, 0.7, 0.95);
uniform float lift_amount = 0.0;
uniform vec3 warm_color : source_color = vec3(1.0, 0.85, 0.6);
uniform float warm_amount = 0.0;
uniform vec2 sun_screen = vec2(1.0, 0.0);

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float depth = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	view.xyz /= view.w;
	float dist = -view.z;
	float t = clamp((dist - near_d) / max(far_d - near_d, 0.001), 0.0, 1.0);
	t = t * t * (3.0 - 2.0 * t);
	float a = air_amount * t;
	vec3 lift = lift_color * lift_amount;
	float l = dot(lift, vec3(0.2126, 0.7152, 0.0722));
	vec2 p = vec2(SCREEN_UV.x * 2.0 - 1.0, 1.0 - SCREEN_UV.y * 2.0);
	float g = clamp(dot(p, sun_screen) * 0.5 + 0.5, 0.0, 1.0);
	vec3 wash = warm_color * warm_amount * g * g;
	float w = dot(wash, vec3(0.2126, 0.7152, 0.0722));
	ALBEDO = (air_color * a * (1.0 - l) + lift) * (1.0 - w) + wash;
	ALPHA = 1.0 - (1.0 - a) * (1.0 - l) * (1.0 - w);
}
