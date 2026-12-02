// Painted life (card look-atmosphere, life round 1; PainterLife): low mist ribbons over the
// water. Each MultiMesh instance is a flat plane a little above the water's surface; a slow
// two-octave noise cut by soft edges makes a few broad shapes that slide down the wind and breathe.
// Mixed toward a light, chromatic hour colour (mist_color, lighter than the water) with the ribbon's
// shape as its alpha, like the spike the owner liked (life round 4): added light only ever read as a
// faint wash over the pond, while a mix lays a defined soft white-blue body that stays lighter than
// the water and never greys it. Nothing under a perspective camera (the eye view).
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

global uniform vec4 wind_dir;

uniform float clock = 0.0;
uniform vec3 mist_color : source_color = vec3(0.95, 0.92, 0.85);
uniform float amount = 0.0;
uniform float scale = 0.16;

varying vec3 v_world;
varying vec4 v_custom;

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = fract(sin(dot(i, vec2(127.1, 311.7))) * 43758.5453);
	float b = fract(sin(dot(i + vec2(1.0, 0.0), vec2(127.1, 311.7))) * 43758.5453);
	float c = fract(sin(dot(i + vec2(0.0, 1.0), vec2(127.1, 311.7))) * 43758.5453);
	float d = fract(sin(dot(i + vec2(1.0, 1.0), vec2(127.1, 311.7))) * 43758.5453);
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_custom = INSTANCE_CUSTOM;
	if (PROJECTION_MATRIX[3][3] < 0.5 || amount <= 0.001) {
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	}
}

void fragment() {
	vec2 uv = UV;
	// Round 5: a cross profile that only peaked on the centre line and a 0.3-0.7 noise cut left a
	// typical alpha near 0.1 (the ribbons drew above the water and after it, yet barely showed); a
	// broad body and a lower cut give each ribbon a soft core that reads over the pond.
	float edge = smoothstep(0.0, 0.3, uv.x) * smoothstep(1.0, 0.7, uv.x);
	edge *= smoothstep(0.0, 0.35, uv.y) * smoothstep(1.0, 0.65, uv.y);
	vec2 dir = length(wind_dir.xy) > 0.001 ? normalize(wind_dir.xy) : vec2(0.97, 0.24);
	vec2 q = v_world.xz * scale - dir * clock * 0.05 + v_custom.x * 17.0;
	float n = vnoise(q) * 0.65 + vnoise(q * 2.3 - dir.yx * clock * 0.04) * 0.35;
	float breathe = 0.8 + 0.2 * sin(clock * 0.3 + v_custom.x * 6.2831);
	ALBEDO = mist_color;
	ALPHA = edge * smoothstep(0.25, 0.6, n) * amount * breathe;
}
