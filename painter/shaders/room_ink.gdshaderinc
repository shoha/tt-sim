// The enclosed floor's rock top drawn as a drawn dungeon map (docs/systems/rooms.md "The look").
// room_cut (a shader global, set by RoomView from RoomPlan.floor_span()): x the rock's top (world Y:
// the floor's base plus its ceiling), y the cut (world Y; the ground above it is flattened onto
// it), z on (> 0), w unused. Ground at or above the lower of the two is ink: flat near-black
// violet, a firm black line where the ground drops into a room, a corridor or a cave, and short
// hatch strokes beyond the line, each running straight out from the edge (a cliff's hachures).
// The cap, its line and its strokes are decided in map meters from the derive's bilinear height
// (ground_grid.gdshaderinc grid_h), never from the mesh's facets or a screen axis; only how far
// down a rock face the ink reaches is the drawn mesh's height (a face's pixels share one map
// point, so a map read would draw it in vertical teeth). The edge's direction is the sum of the
// directions to the low samples on a ring of twelve, and the distance to the drop is found by
// marching along it and interpolating where the height crosses the drop, so the line, the band and
// the strokes are the same in meters at every camera angle and zoom, and a rim (a cave's too) is
// one smooth contour. Without the displaced grid the ink is flat. Needs ground_grid.gdshaderinc
// first.
#ifndef ROOM_INK_INC
#define ROOM_INK_INC

global uniform vec4 room_cut;

// Linear colours (emitted, unlit): the ink about sRGB (22, 21, 28), the line black, the hatch
// strokes about sRGB (48, 45, 62), a step lighter than the cap that reads at home zoom (at
// (36, 34, 46) they read about 8% over the cap, too faint to see there).
const vec3 INK_COL = vec3(0.0080, 0.0074, 0.0115);
const vec3 INK_LINE = vec3(0.0006, 0.0005, 0.0010);
const vec3 INK_HATCH = vec3(0.0256, 0.0221, 0.0434);
// The band under the ink's height a pixel of the drawn mesh may be ink in: the top of a rock face.
const float INK_RIM_M = 0.25;
// The block's dark side (painter_ground_body): the board's rim the rock fill leaves (RoomGround.RIM_M),
// how far in from the edge an outward face still counts as the block's side (the probe found the side
// face at 14.5-14.74 m on a 15.24 m half extent), and how much darker than the top's ink it draws.
const float BOARD_RIM_M = 0.5;
const float SIDE_REACH_M = 1.5;
const float SIDE_DARK = 0.55;
// The line's width from the drop, and the hatch: the strokes' spacing along the edge, their share
// of it, their shortest and longest reach from the line (each stroke its own), all meters.
const float INK_LINE_M = 0.30;
const vec4 INK_STROKE = vec4(0.42, 0.42, 0.2, 0.45);
// The ring the edge's direction is read on and the march's step (eight steps: its reach is the
// ring's), meters.
const float INK_RING_M = 1.0;
const float INK_MARCH_M = 0.125;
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

// The drop nearest map point `xz` (whose derive height `h0` is the ink's): x meters to where the
// derive's bilinear height falls below `y` - INK_DROP_M, yz the map direction toward it (unit).
// x is 1e3 when no drop lies within INK_RING_M. The direction is the sum of the directions to the
// ring's low samples, so along a straight edge it is the edge's normal and does not change; the
// distance is a march along it with the crossing interpolated, so it is continuous in meters.
vec3 ink_drop(vec2 xz, float y, float h0) {
	float thr = y - INK_DROP_M;
	vec2 n = vec2(0.0);
	for (int k = 0; k < 12; k++) {
		float a = float(k) * 0.5235988;
		vec2 dir = vec2(cos(a), sin(a));
		ivec2 g = ivec2(round((xz + dir * INK_RING_M - grid_origin) / grid_step));
		if (grid_h(g) < thr) {
			n += dir;
		}
	}
	if (dot(n, n) < 1.0e-4) {
		return vec3(1.0e3, 0.0, 0.0);
	}
	n = normalize(n);
	float hp = h0;
	for (int i = 1; i <= 8; i++) {
		float t = float(i) * INK_MARCH_M;
		float h = ink_h(xz + n * t);
		if (h < thr) {
			float f = clamp((hp - thr) / max(hp - h, 1.0e-4), 0.0, 1.0);
			return vec3(t - INK_MARCH_M + f * INK_MARCH_M, n);
		}
		hp = h;
	}
	return vec3(1.0e3, n);
}

// The ink's colour at map point `xz` whose drawn ground stands at world `wy`, and in `a` how much
// of it shows (0: the ground's own colour). Drawn ground within INK_RIM_M under the ink's height
// whose derive height is under the ink's less 0.06 m is the top of a rock face, drawn as the line;
// above that it is the cap, with the line within INK_LINE_M of the drop and the hachure strokes beyond:
// one per INK_STROKE.x meters along the edge, straight out from it, each of its own length,
// tapering to its tip.
vec3 ink_at(vec2 xz, float wy, out float a) {
	a = 0.0;
	float y = ink_y();
	if (wy < y - INK_RIM_M) {
		return vec3(0.0);
	}
	a = 1.0;
	if (!ground_grid) {
		return INK_COL;
	}
	float h = ink_h(xz);
	if (h < y - 0.06) {
		return INK_LINE;
	}
	vec3 dr = ink_drop(xz, y, h);
	float d = dr.x;
	if (d < INK_LINE_M) {
		return INK_LINE;
	}
	if (d > INK_LINE_M + INK_STROKE.w) {
		return INK_COL;
	}
	float s = dot(xz, vec2(-dr.z, dr.y)) / INK_STROKE.x;
	float cell = floor(s);
	float reach = mix(INK_STROKE.z, INK_STROKE.w, ink_hash(vec2(cell, 7.0)));
	float t = (d - INK_LINE_M) / reach;
	float half_w = INK_STROKE.y * 0.5 * (1.0 - 0.6 * t);
	float across = abs(fract(s) - 0.5);
	float aa = fwidth(s) + 1.0e-4;
	float on = (1.0 - smoothstep(half_w - aa, half_w + aa, across)) * step(t, 1.0);
	return mix(INK_COL, INK_HATCH, on);
}
#endif
