// Painted life (card look-atmosphere; PainterLife): low morning mist over the low ground and the
// water. Each MultiMesh instance is a flat plane a little above the water; a slow warped noise
// inside a soft ellipse makes a few wispy drifting patches. Life round 9 (the look critic): the
// mist is light ADDED to the frame in a cool white (mixed toward the warm haze, as the spike did, it
// read as a lilac sheen over the blue water), it drifts at a third of the spike's pace, and it
// feathers out where the ground rises through its plane (the depth gap), so it spills a little onto
// the banks instead of stopping at the waterline. `amount` is the sheet's per-hour mist-amount
// (scaled so the morning is the spike's 0.5). Nothing under a perspective camera (the eye view).
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform float clock = 0.0;
uniform vec3 mist_color : source_color = vec3(0.74, 0.86, 1.0);
uniform float amount = 0.0;
uniform float scale = 0.18;
// The light a patch adds at full cover and amount 1 (life round 9).
uniform float glow = 0.35;
// The drift's pace against the spike's (the critic measured the game about 3x the probe's).
uniform float pace = 0.33;
// Metres of view depth over which the mist fades where the ground comes up to its plane.
uniform float feather = 1.0;

varying vec3 v_world;
varying vec4 v_custom;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash(i);
	float b = hash(i + vec2(1.0, 0.0));
	float c = hash(i + vec2(0.0, 1.0));
	float d = hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_custom = INSTANCE_CUSTOM;
}

void fragment() {
	if (PROJECTION_MATRIX[3][3] < 0.5 || amount <= 0.001) {
		discard;
	}
	float t = clock * pace;
	// A soft ellipse over the plane, so the overlapping planes make rounded patches, not bands.
	float edge = 1.0 - smoothstep(0.2, 1.0, length((UV - 0.5) * 2.0));
	// Warped two-octave noise with a fine third: wisps rather than smooth blobs.
	vec2 p = v_world.xz * scale + v_custom.x * 17.0;
	vec2 warp = vec2(vnoise(p * 0.6 + vec2(t * 0.05, 0.0)), vnoise(p * 0.6 + vec2(4.7, t * 0.03)));
	vec2 q = p + (warp - 0.5) * 1.4 + vec2(t * 0.06, t * 0.015);
	float n = vnoise(q) * 0.6 + vnoise(q * 2.3 - vec2(t * 0.04, 0.0)) * 0.3 + vnoise(q * 5.3) * 0.1;
	float wisp = smoothstep(0.35, 0.8, n);
	float breathe = 0.75 + 0.25 * sin(t * 0.35 + v_custom.x * 6.2831);
	// The opaque scene's depth behind the plane: where the bank rises through it, fade out.
	float depth = texture(depth_tex, SCREEN_UV).r;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	float gap = VERTEX.z - behind.z / behind.w;
	float soft = smoothstep(0.0, feather, gap);
	ALBEDO = mist_color;
	ALPHA = edge * wisp * soft * breathe * amount * glow;
}
