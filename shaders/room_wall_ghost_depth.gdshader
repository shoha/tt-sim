// A room wall ghost's first pass (RoomView): writes the depth of the ghost's nearest surface and no
// colour, so its second pass (room_wall_ghost.gdshader, this material's next pass) blends only that
// surface: one see-through layer, with none of the quoins, caps and inner faces behind it showing
// through. The ghosts draw after the scene's other see-through things (RoomView sets their sorting
// offset), so a flame or mark behind a ghost is drawn before this depth is written.
shader_type spatial;
render_mode unshaded, cull_back, blend_mix, depth_draw_always;

#include "res://shaders/room_wall.gdshaderinc"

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
	if (side_state(mp, edge) >= 0.999) {
		discard;
	}
	ALBEDO = vec3(0.0);
	ALPHA = 0.0;
}
