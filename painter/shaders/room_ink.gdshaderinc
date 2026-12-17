// The enclosed floor's rock top drawn as a drawn dungeon map (docs/systems/rooms.md "The look").
// room_cut (a shader global, set by RoomView from RoomPlan.floor_span()): x the rock's top (world Y:
// the floor's base plus its ceiling), y the cut (world Y; the ground above it is flattened onto
// it), z on (> 0), w unused. Ground at or above the lower of the two is ink: flat near-black
// violet, a firm black line where the ground drops into a room, a corridor or a cave, and a band
// of short hatch strokes just inside the line. The distance to the drop is found from the derive's
// heights (ground_grid.gdshaderinc grid_h) on three rings of eight reads, and the ink's own edge
// follows the derive's bilinear height, so a rim is a smooth line rather than the mesh's
// triangles. Without the displaced grid the ink is flat. Needs ground_grid.gdshaderinc first.
#ifndef ROOM_INK_INC
#define ROOM_INK_INC

global uniform vec4 room_cut;

// Linear colours (emitted, unlit): the ink about sRGB (22, 21, 28), the line black, the hatch
// strokes about sRGB (52, 50, 62).
const vec3 INK_COL = vec3(0.0080, 0.0074, 0.0115);
const vec3 INK_LINE = vec3(0.0006, 0.0005, 0.0010);
const vec3 INK_HATCH = vec3(0.034, 0.032, 0.048);
// The band under the ink's height a pixel of the drawn mesh may be ink in: the top of a rock face.
const float INK_RIM_M = 0.25;
// The line's width from the drop and the hatch band's outer edge, meters.
const float INK_LINE_M = 0.30;
const float INK_BAND_M = 0.95;
// The drop that counts as the rock's edge, meters below the ink's height.
const float INK_DROP_M = 0.45;

// The world height the ink starts at, or a very large number when off.
float ink_y() {
	return room_cut.z > 0.0 ? min(room_cut.x, room_cut.y) : 1.0e9;
}

// The flattened world height of a vertex at world height `wy` (the cut).
float ink_clamp(float wy) {
	return room_cut.z > 0.0 ? min(wy, room_cut.y) : wy;
}

// Meters from map point `xz` to the nearest derive sample lower than `y` - INK_DROP_M (up to
// INK_BAND_M + 0.1; more when none is that near).
float ink_drop_dist(vec2 xz, float y) {
	if (!ground_grid) {
		return 1.0e3;
	}
	float best = 1.0e3;
	for (int ring = 0; ring < 3; ring++) {
		float r = ring == 0 ? 0.22 : (ring == 1 ? 0.5 : 0.9);
		for (int k = 0; k < 8; k++) {
			float a = float(k) * 0.7853982 + float(ring) * 0.39;
			vec2 q = xz + vec2(cos(a), sin(a)) * r;
			ivec2 g = ivec2(round((q - grid_origin) / grid_step));
			if (grid_h(g) < y - INK_DROP_M) {
				best = min(best, r);
			}
		}
		if (best < 1.0e2) {
			break;
		}
	}
	return best;
}

// The derive's height at map point `xz`, bilinear over its samples. Without the displaced grid, a
// very large number (the mesh decides).
float ink_h(vec2 xz) {
	if (!ground_grid) {
		return 1.0e9;
	}
	vec2 u = (xz - grid_origin) / grid_step;
	ivec2 g = ivec2(floor(u));
	vec2 f = u - floor(u);
	float a = mix(grid_h(g), grid_h(g + ivec2(1, 0)), f.x);
	float b = mix(grid_h(g + ivec2(0, 1)), grid_h(g + ivec2(1, 1)), f.x);
	return mix(a, b, f.y);
}

float ink_hash(vec2 c) {
	return fract(sin(dot(c, vec2(12.9898, 78.233))) * 43758.5453);
}

// The ink's colour at map point `xz` whose ground stands at world `wy`, and in `a` how much of it
// shows (0: the ground's own colour). `steep` is the ground's slope (1 - n.y).
vec3 ink_at(vec2 xz, float wy, float steep, out float a) {
	a = 0.0;
	float y = ink_y();
	if (wy < y - INK_RIM_M) {
		return vec3(0.0);
	}
	if (ink_h(xz) < y - 0.06) {
		// The top band of a rock face, just under the rim: part of the line.
		a = step(0.5, steep);
		return INK_LINE;
	}
	a = 1.0;
	float d = ink_drop_dist(xz, y);
	if (d < INK_LINE_M) {
		return INK_LINE;
	}
	if (d < INK_BAND_M) {
		// Short strokes across the band, a third of them dropped, fading toward its inner edge.
		vec2 r = vec2(xz.x + xz.y, xz.x - xz.y) * 0.7071;
		float u = r.x * 7.0;
		float cell = floor(u);
		float along = floor(r.y * 2.2 + ink_hash(vec2(cell, 3.0)) * 4.0);
		float on = step(fract(u), 0.32) * step(0.33, ink_hash(vec2(cell, along)));
		float fade = 1.0 - smoothstep(INK_BAND_M * 0.55, INK_BAND_M, d);
		return mix(INK_COL, INK_HATCH, on * fade * 0.85);
	}
	return INK_COL;
}
#endif
