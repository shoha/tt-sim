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
// The run's wall thickness (mesh frame, RoomPlan.THICKNESS), for the sill.
instance uniform float thick_m = 0.0;
// In the Place and Light tools' peek (room_wall.gdshaderinc's peek_open) a stub opens where the
// peek is more than half open, cut on one smooth contour with no dither (a screen-door cut left
// loose single pixels at 1280x720), and its back faces go wherever the peek reaches, so no dark
// inner face crosses the opening. In the opening the stub drops to a sill PEEK_SILL_M high, so the
// wall reads as dipping onto its own footing rather than opening onto the void under it: the outer
// face keeps its foot below that height, and where a line of sight entering the outer face higher
// up would come down on the wall's footprint before it leaves the inner face (thick_m), the face
// is drawn as the sill's top instead (the stub's top tone a step darker), so the footprint never
// shows; a line that leaves the inner face higher up goes on to the floor. Round the cut the stub
// darkens by PEEK_SHADE, a face turned from the light, never paler than its top.
const float PEEK_SILL_M = 0.08;
const float PEEK_SHADE = 0.18;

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
	vec3 n = normalize(wn);
	bool sill_top = false;
	if (po > 0.5 && FRONT_FACING) {
		float sc = length(MODEL_MATRIX[0].xyz);
		float h = wp.y - foot_y;
		bool lip = h <= PEEK_SILL_M * sc;
		if (!lip && thick_m > 0.0 && abs(n.y) < 0.5) {
			bool ortho = PROJECTION_MATRIX[3][3] > 0.5;
			vec3 ray = ortho ? -INV_VIEW_MATRIX[2].xyz : normalize(wp - CAMERA_POSITION_WORLD);
			float inward = dot(ray.xz, -normalize(n.xz));
			float drop = inward > 1.0e-3 ? thick_m * sc * max(-ray.y, 0.0) / inward : 1.0e9;
			sill_top = h - drop <= PEEK_SILL_M * sc;
		}
		if (!lip && !sill_top) {
			discard;
		}
	} else if (po > 0.5 || (po > 0.0 && !FRONT_FACING)) {
		discard;
	}
	if (!FRONT_FACING) {
		ALBEDO = wall_end_face(tone * COLOR.r * 0.72);
	} else if (sill_top) {
		ALBEDO = wall_albedo(wp, vec3(0.0, 1.0, 0.0), COLOR.r, UV) * (1.0 - PEEK_SHADE);
	} else {
		vec3 c = wall_albedo(wp, n, COLOR.r, UV);
		if (part == 1 && mp.y > cut_y) {
			float aa = fwidth(edge) + 1.0e-4;
			c *= mix(0.35, 1.0, smoothstep(END_INK_M - aa, END_INK_M + aa, edge));
		}
		ALBEDO = c * (1.0 - PEEK_SHADE * smoothstep(0.0, 0.5, po));
	}
}
