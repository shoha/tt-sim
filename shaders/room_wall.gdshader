// A room wall's solid draw (room_wall.gdshaderinc holds the look and the cutaway's side lookup).
// One run draws its stub mesh and its whole mesh with this shader: the whole mesh where its side
// stands whole, the stub where it does not, so the two meet in one plane at each step and never
// overlap. Both sides of each triangle are drawn: a whole wall's back faces show only through the
// plane its corner ends in, flat in the end face's colour (wall_end_face), so the end reads as a
// closed built end; a dark line runs along that edge on the faces beside it.
shader_type spatial;
render_mode unshaded, cull_disabled;

#include "res://shaders/room_wall.gdshaderinc"

// 0 the stub mesh, 1 the whole mesh.
instance uniform int part = 0;
// In the Place tool's peek (room_wall.gdshaderinc's peek_open) a stub opens where the peek is more
// than half open, cut on one smooth contour with no dither (a screen-door cut left loose single
// pixels at 1280x720), and its back faces go wherever the peek reaches, so no dark inner face
// crosses the opening; round the cut the stub pales toward PEEK_RIM, a soft rim that feathers the
// opening into the wall.

void vertex() {
	mp = VERTEX;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	float edge;
	float st = side_state(mp, edge);
	bool whole = st >= 0.999;
	if ((part == 1) != whole) {
		discard;
	}
	float po = part == 0 ? peek_open(VERTEX, VIEW_MATRIX, PROJECTION_MATRIX) : 0.0;
	if (po > 0.5 || (po > 0.0 && !FRONT_FACING)) {
		discard;
	}
	vec3 n = normalize(wn);
	if (!FRONT_FACING) {
		ALBEDO = wall_end_face(tone * COLOR.r * 0.72);
	} else {
		vec3 c = wall_albedo(wp, n, COLOR.r, UV);
		if (part == 1 && mp.y > cut_y) {
			float aa = fwidth(edge) + 1.0e-4;
			c *= mix(0.35, 1.0, smoothstep(END_INK_M - aa, END_INK_M + aa, edge));
		}
		ALBEDO = mix(c, PEEK_RIM, 0.55 * smoothstep(0.0, 0.5, po));
	}
}
