// A drawn room's floor where its surface differs from the ground's (RoomView): plates (a jittered
// cell grid in world XZ, one flat value a piece, a darker seam) or boards (planks along X, each its
// own value and length, dark seams), in the surface's stated tone (its paint block), repainted by
// the light pools in the room's palette (lp_paint). Unshaded: under pools the palette is the light.
shader_type spatial;
render_mode unshaded, cull_disabled;

#include "res://painter/shaders/light_pool.gdshaderinc"

uniform vec3 tone : source_color = vec3(0.36, 0.33, 0.30);
// 0 plates, 1 boards.
uniform int pattern = 0;
// A plate's size, or a board's width (meters).
uniform float plate_m = 0.9;

varying vec3 wp;

float h21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

// x the piece's variant (-0.5 to 0.5), y the seam (0 on a piece, 1 in the gap).
vec2 plates(vec2 q) {
	vec2 warp = vec2(sin(q.y * 0.7 + 1.3 * sin(q.x * 0.5)), sin(q.x * 0.6 + 1.1 * sin(q.y * 0.45)));
	vec2 g = q / plate_m + warp * 0.18;
	vec2 c0 = floor(g);
	float f1 = 9.0;
	float f2 = 9.0;
	vec2 id = c0;
	for (int dy = -1; dy <= 1; dy++) {
		for (int dx = -1; dx <= 1; dx++) {
			vec2 c = c0 + vec2(float(dx), float(dy));
			vec2 o = vec2(h21(c + 41.0), h21(c + 43.0));
			float d = length(g - c - 0.5 - (o - 0.5) * 0.75);
			if (d < f1) {
				f2 = f1;
				f1 = d;
				id = c;
			} else if (d < f2) {
				f2 = d;
			}
		}
	}
	float aa = fwidth(f2 - f1);
	return vec2(h21(id + 47.0) - 0.5, 1.0 - smoothstep(0.07, 0.13 + aa, f2 - f1));
}

vec2 boards(vec2 q) {
	float w = plate_m * 0.45;
	float row = floor(q.y / w);
	float len = 1.6 + 0.8 * h21(vec2(row, 3.0));
	float u = q.x / len + h21(vec2(row, 7.0));
	vec2 id = vec2(floor(u), row);
	float fy = fract(q.y / w) * w;
	float fx = fract(u) * len;
	float seam = min(min(fy, w - fy), min(fx, len - fx) * 1.6);
	float aa = fwidth(seam) + 1e-4;
	return vec2(h21(id + 11.0) - 0.5, 1.0 - smoothstep(0.01, 0.025 + aa, seam));
}

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 pl = pattern == 1 ? boards(wp.xz) : plates(wp.xz);
	vec3 own = tone * (1.0 + pl.x * 0.35) * mix(1.0, 0.45, pl.y);
	vec4 lp = lp_read(wp, vec3(0.0, 1.0, 0.0));
	ALBEDO = lp_paint(own * 0.6, lp, own);
}
