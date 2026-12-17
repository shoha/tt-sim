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
// A stub fragment in the Place tool's peek (room_wall.gdshaderinc's peek_open) is screened away on a
// 4x4 ordered dither, fully inside PEEK_R - PEEK_SOFT, so the ring is seen on the floor.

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
	if (part == 0 && peek_open(VERTEX, VIEW_MATRIX, PROJECTION_MATRIX) > peek_dither(FRAGCOORD.xy)) {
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
		ALBEDO = c;
	}
}
