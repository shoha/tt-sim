// A drawn room's wall (RoomView, built by procgen's room wall generator): one material per surface
// kind, `tone` its own lit colour, the vertex colour its mass value (plinth, cap, quoins, posts).
// The masonry face carries its coursing from the generator's UVs in meters (u along the run, v up):
// large staggered blocks (1.0 to 1.5 x 0.5 m), each its own value, soft darker joints, so a face
// reads as a few broad steps at tabletop zoom; plaster gets a slow wash. Under the light pools the
// room's palette repaints the face (lp_wall, read as an arch up from the wall's foot at `foot_y`),
// the courses multiplying it. Unshaded: the key light's form is a fixed soft term from above.
shader_type spatial;
render_mode unshaded, cull_back;

#include "res://painter/shaders/light_pool.gdshaderinc"

uniform vec3 tone : source_color = vec3(0.55, 0.5, 0.45);
// 0 plain, 1 coursed masonry, 2 plaster wash, 3 wood grain.
uniform int pattern = 0;
// The world height of the walls' foot (the floor's base).
uniform float foot_y = 0.0;

varying vec3 wp;
varying vec3 wn;

float h21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float course_value(vec2 uv) {
	if (pattern == 1) {
		float row = floor(uv.y / 0.5);
		float len = 1.0 + 0.5 * h21(vec2(row, 1.0));
		float u = uv.x / len + h21(vec2(row, 2.0));
		vec2 cell = vec2(floor(u), row);
		vec2 f = vec2(fract(u) * len, fract(uv.y / 0.5) * 0.5);
		float joint = min(min(f.x, len - f.x), min(f.y, 0.5 - f.y));
		float aa = fwidth(joint) + 1e-4;
		float v = 0.8 + 0.42 * h21(cell);
		return mix(0.7, v, smoothstep(0.015, 0.04 + aa, joint));
	}
	if (pattern == 2) {
		return 0.94 + 0.1 * sin(uv.x * 1.3 + 2.0 * sin(uv.y * 0.9)) * sin(uv.y * 1.7 + uv.x * 0.4);
	}
	if (pattern == 3) {
		return 0.9 + 0.15 * sin(uv.x * 9.0 + 3.0 * sin(uv.y * 2.0));
	}
	return 1.0;
}

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 n = normalize(wn);
	float value = COLOR.r;
	float sun = 0.72 + 0.38 * max(dot(n, normalize(vec3(0.4, 0.8, 0.3))), 0.0);
	vec3 key = tone * value * sun;
	float course = course_value(UV);
	ALBEDO = lp_wall(key, course, wp, n, max(wp.y - foot_y, 0.0));
	if (light_pool_on <= 0.0) {
		ALBEDO *= course;
	}
}
