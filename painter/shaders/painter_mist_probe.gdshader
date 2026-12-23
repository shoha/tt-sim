// Painted life (card look-atmosphere; PainterLife mist_mode 0, life round 10): the spike's mist
// ribbons exactly (tools/render_jobs/probes/atmo/atmo_mist.gdshader, the look the owner liked),
// with the game's eye-view cut. Each MultiMesh instance is a flat plane a little above the low
// ground; a slow two-octave noise cut by soft edges makes a few broad drifting shapes, mixed toward
// the hour's lifted haze. `amount` is the spike's opacity (the sheet's mist-amount, scaled so the
// morning is its 0.5). Nothing under a perspective camera (the eye view).
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float clock = 0.0;
uniform vec3 mist_color : source_color = vec3(0.92, 0.95, 1.0);
uniform float amount = 0.0;
uniform float scale = 0.18;
// The edge on the banks (life round 11's B, the owner's pick; PainterLife EDGE_RISE and
// EDGE_FEATHER): the ribbon raised `rise` meters (its basis only turns about the vertical, so its
// own up is the world's), drawn `edge_spread` times as large so it reaches past the water, and
// faded out over `feather` meters of depth as the ground behind it comes up to meet it, so it
// spills onto the banks and thins where they rise. With feather 0 it is the probe's flat ribbon,
// which the bank cuts in a hard line.
uniform float rise = 0.5;
uniform float feather = 1.4;
uniform float edge_spread = 1.6;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;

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
	if (feather > 0.0) {
		VERTEX.xz *= edge_spread;
	}
	VERTEX.y += rise;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_custom = INSTANCE_CUSTOM;
}

void fragment() {
	bool persp = PROJECTION_MATRIX[3][3] < 0.5;
	float near_fade = 1.0;
	if (persp) {
		float view_dist = length(v_world - INV_VIEW_MATRIX[3].xyz);
		near_fade = smoothstep(1.5, 4.5, view_dist) * 0.75;
		if (near_fade < 0.002) {
			discard;
		}
	}
	vec2 uv = UV;
	float edge = smoothstep(0.0, 0.3, uv.x) * smoothstep(1.0, 0.7, uv.x);
	edge *= smoothstep(0.0, 0.45, uv.y) * smoothstep(1.0, 0.55, uv.y);
	vec2 q = v_world.xz * scale + vec2(clock * 0.06, clock * 0.015) + v_custom.x * 17.0;
	float n = vnoise(q) * 0.65 + vnoise(q * 2.3 - vec2(clock * 0.04, 0.0)) * 0.35;
	float breathe = 0.75 + 0.25 * sin(clock * 0.35 + v_custom.x * 6.2831);
	float bank = 1.0;
	if (feather > 0.0) {
		float depth = texture(depth_tex, SCREEN_UV).r;
		vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
		bank = smoothstep(0.0, feather, VERTEX.z - behind.z / behind.w);
	}
	ALBEDO = mist_color;
	ALPHA = edge * smoothstep(0.3, 0.7, n) * amount * breathe * bank * near_fade;
}
