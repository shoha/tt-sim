// A room wall's ghost (room_wall.gdshaderinc holds the look and the cutaway's side lookup): the
// whole mesh above the stub's top where its side is cut, drawn see-through, so the room's shape
// still reads over the floor the cut opens. A side on its fade draws here between the ghost and
// solid (side_state's share), in place; at 1 the solid draw takes it over. It is the second pass of
// room_wall_ghost_depth.gdshader, which wrote the depth of the ghost's nearest surface, so only that
// surface blends; it is blended over what is behind it, so tokens, pieces, flames and marks behind
// it stay drawn, and anything solid in front of it covers it. It casts no shadow (RoomView) and
// nothing picks it.
//
// The ghost is the whole wall as faint glass: its own coursed albedo at GHOST_ALPHA everywhere, so a
// lamp pool or a token behind it is veiled only a little, and its top (the cap and a band under it,
// the room's outline seen from above) at GHOST_TOP_ALPHA, darkened GHOST_TOP_INK of the way toward
// the ink so the outline reads over a lit floor. There is one look and nothing selects among looks.
shader_type spatial;
render_mode unshaded, cull_back, blend_mix, depth_draw_never;

#include "res://shaders/room_wall.gdshaderinc"

// The fill's opacity.
const float GHOST_ALPHA = 0.10;
// The top's opacity.
const float GHOST_TOP_ALPHA = 0.30;
// How far the top is darkened toward GHOST_INK.
const float GHOST_TOP_INK = 0.45;
// The ink the top darkens toward (linear; room_ink.gdshaderinc's INK_COL).
const vec3 GHOST_INK = vec3(0.0080, 0.0074, 0.0115);
// The band under the top that draws as the top (meters).
const float GHOST_TOP_M = 0.08;

void vertex() {
	mp = VERTEX;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	if (mp.y < cut_y + 0.005) {
		discard;
	}
	float edge;
	float st = side_state(mp, edge);
	if (st >= 0.999) {
		discard;
	}
	vec3 n = normalize(wn);
	vec3 c = wall_albedo(wp, n, COLOR.r, UV);
	float top = max(smoothstep(0.6, 0.8, n.y), step(top_y - GHOST_TOP_M, mp.y));
	vec3 g = mix(c, mix(c, GHOST_INK, GHOST_TOP_INK), top);
	float a = mix(GHOST_ALPHA, GHOST_TOP_ALPHA, top);
	ALBEDO = mix(g, c, st);
	ALPHA = mix(a, 1.0, st);
	// In the Place tool's peek the ghost thins to a tenth over the stub's opening, feathered in the
	// blend (no cut), so the ring behind it reads clearly.
	ALPHA *= 1.0 - 0.9 * smoothstep(0.0, 0.5, peek_open(VERTEX, VIEW_MATRIX, PROJECTION_MATRIX));
}
