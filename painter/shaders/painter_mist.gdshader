// Painted life (card look-atmosphere; PainterLife): low mist ribbons over the low ground and the
// water. The spike's mist (tools/render_jobs/probes/atmo/atmo_mist.gdshader) as the owner liked
// it, ported as it is in life round 6: each MultiMesh instance is a flat plane a little above the
// low ground; a slow two-octave noise cut by soft edges makes a few broad drifting shapes, mixed
// toward a pale hour colour (mist_color). `amount` is the opacity, the sheet's per-hour mist-amount
// scaled so the morning matches the spike's 0.5. Nothing under a perspective camera (the eye view).
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float clock = 0.0;
uniform vec3 mist_color : source_color = vec3(0.92, 0.95, 1.0);
uniform float amount = 0.0;
uniform float scale = 0.18;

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
	// Nothing under a perspective camera (the eye view) or at no amount. Life round 7 moved this
	// cut from a POSITION write in vertex() to a discard here, so the vertex stage is the probe's
	// own; the round 7 hours and board were captured with it.
	if (PROJECTION_MATRIX[3][3] < 0.5 || amount <= 0.001) {
		discard;
	}
	vec2 uv = UV;
	float edge = smoothstep(0.0, 0.3, uv.x) * smoothstep(1.0, 0.7, uv.x);
	edge *= smoothstep(0.0, 0.45, uv.y) * smoothstep(1.0, 0.55, uv.y);
	vec2 q = v_world.xz * scale + vec2(clock * 0.06, clock * 0.015) + v_custom.x * 17.0;
	float n = vnoise(q) * 0.65 + vnoise(q * 2.3 - vec2(clock * 0.04, 0.0)) * 0.35;
	float breathe = 0.75 + 0.25 * sin(clock * 0.35 + v_custom.x * 6.2831);
	ALBEDO = mist_color;
	ALPHA = edge * smoothstep(0.3, 0.7, n) * amount * breathe;
}
