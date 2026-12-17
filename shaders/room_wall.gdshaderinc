// A drawn room's wall (RoomView, built by procgen's room wall generator): one material per surface
// kind, `tone` its own lit colour, the vertex colour its mass value (plinth, cap, quoins, posts).
// The masonry face carries its coursing from the generator's UVs in meters (u along the run, v up):
// large staggered blocks (1.0 to 1.5 x 0.5 m), each its own value, darker joints a clear step
// below the blocks, so a face reads as a few broad steps at tabletop zoom; plaster gets a slow
// wash. Unshaded: the key light's form is a fixed soft term from above.
//
// Under the light pools (an enclosed mood) a wall keeps three values apart in the room's shade, so
// it reads as built from the side and as a drawn line from above: the floor takes the palette's
// shade; a face takes WALL_FACE (the shade greyed, warmed and lifted a clear step) times its
// courses; a top (the cap at the cut) takes WALL_TOP, a pale band between the ink and the floor,
// and no pool light, since it stands above every source. A face takes each source's light as a soft
// dome (wall_dome): the field read just in front of the wall's foot, softened along the wall, then
// taken as a distance from the source with the height beside it, so the dome is brightest low at the
// wall's nearest point to the source and falls radially, along the wall and up it alike. The room's
// palette repaints the face inside the dome (lp_room_w) as it does the floor, and its brightest part
// is rolled off (WALL_KNEE) so a face beside a lamp stays a warm colour instead of white.
//
// The cutaway (docs/systems/rooms.md "The cutaway"). A run is drawn from two meshes, whole and the
// stub, and each fragment asks which side of the run it belongs to (side_state): `room_sides` holds,
// per run (two rows from `run_row` * 2), each side's ends (row 0: a.x, a.z, b.x, b.z in the mesh's
// frame) and how much it stands (row 1: r, 1 whole, 0 cut, between on its fade; g, 1 on a closed
// run). A side owns the wall nearest its line; within corner_m of a corner the side standing more
// owns it too, so a whole side keeps its whole corner and ends corner_m along the cut side, in one
// vertical plane. side_state is RoomCutaway.share_at on the GPU: change them together.
#ifndef ROOM_WALL_INC
#define ROOM_WALL_INC

#include "res://painter/shaders/light_pool.gdshaderinc"

uniform vec3 tone : source_color = vec3(0.55, 0.5, 0.45);
// 0 plain, 1 coursed masonry, 2 plaster wash, 3 wood grain.
uniform int pattern = 0;
// The world height of the walls' foot (the floor's base).
uniform float foot_y = 0.0;
// Every run's sides (see the header), shared by every wall material.
uniform sampler2D room_sides : filter_nearest, repeat_disable;
// This instance's run: its rows in room_sides, its count of sides, and the heights (mesh frame) of
// the stub's top and the whole wall's top.
instance uniform int run_row = 0;
instance uniform int side_count = 0;
instance uniform float cut_y = 0.0;
instance uniform float top_y = 3.0;

// A face in shade: the palette's shade (sRGB) this far toward its own grey, then scaled per channel
// (lifted a clear value step over the floor, its hue kept violet-indigo), then WALL_FACE_DESAT of
// the way to its own grey at the same value (its largest channel kept), which leaves about three
// quarters of its saturation: with a shade of #1E1C48 about #46406A rather than #3D3469, a little
// greyer; greyed further and warmed (#363045) the faces read a dusty mauve-grey.
const float WALL_FACE_GREY = 0.25;
const vec3 WALL_FACE_LIFT = vec3(2.0, 1.8, 1.7);
const float WALL_FACE_DESAT = 0.35;
// A top in shade: the palette's shade (sRGB) this far toward a pale lilac grey (about #6A678A).
const vec3 WALL_TOP_PALE = vec3(0.78, 0.76, 0.86);
const float WALL_TOP_MIX = 0.45;
// The dome: how far in front of the face its foot reads the field (meters, past the occluder's soft
// band), how far along the wall the read is softened either way (meters), and the field's fall per
// meter of height (a radius of 2.9 m). The field falls about linearly with distance from its source, so
// a dome is a ring of that fall about the source: the foot's distance in the field (1 - strength)
// and the height together. A torch 0.8 m from a plaster wall reads 0.92 at the foot (measured on the
// test tavern); a fixed fall of 0.12 per meter of height, subtracted, keeps the lit step (0.53) to
// the top of its 3 m wall over 4 m of it, a lit column the braces cut into upward wedges. Taken
// radially at 0.35 per meter, its lit step stops 1.3 m up, its core 0.5 m up and its outer ring
// 2.4 m up, a dome wider than it is tall; at 0.25 the lit step still reached about two thirds of
// the wall as a tall arch.
const vec3 WALL_DOME = vec3(0.4, 0.7, 0.35);
// The lit face's roll-off (linear): above x of its largest channel the rest is compressed to y of
// itself, so a stub a lamp stands against keeps its warm hue instead of blowing out to cream.
const vec2 WALL_KNEE = vec2(0.4, 0.3);
// How far along a cut side the whole side's corner reaches (meters): RoomCutaway.CORNER_M, set by
// RoomView, so the drawing and the hand's aim (LightFloor) share one rule.
uniform float corner_m = 0.55;
// A whole wall's end where it meets a cut side: the end face's value against the face in shade, and
// the width (meters) of the dark line along its edge on the faces beside it.
const float END_FACE = 0.78;
const float END_INK_M = 0.045;

varying vec3 mp;
varying vec3 wp;
varying vec3 wn;

// The Place tool's peek (BrushTool.PEEK_PARAM, PlaceBrush.stub_look 2): xyz the world point of a
// ring hidden behind a stub, w how open the wall stands in front of it (0 closed). A fragment nearer
// the camera than that point and within PEEK_R of the line of sight to it (view space, so a
// perspective and an orthographic camera alike) opens: the stub is screened away (room_wall.gdshader)
// and the ghost above it thinned (room_wall_ghost.gdshader), so the ring is seen on the floor.
global uniform vec4 room_peek;
const float PEEK_R = 0.75;
const float PEEK_SOFT = 0.3;

// The 4x4 ordered-dither threshold (0..1) at screen pixel `p`.
float peek_dither(vec2 p) {
	ivec2 i = ivec2(mod(p, 4.0));
	int b[16] = int[](0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5);
	return (float(b[i.y * 4 + i.x]) + 0.5) / 16.0;
}

// How open the wall stands at view-space point `v` (0 closed, 1 open; see room_peek).
float peek_open(vec3 v, mat4 view, mat4 proj) {
	if (room_peek.w <= 0.0) {
		return 0.0;
	}
	vec3 pv = (view * vec4(room_peek.xyz, 1.0)).xyz;
	bool ortho = proj[3][3] > 0.5;
	vec3 dir = ortho ? vec3(0.0, 0.0, -1.0) : normalize(pv);
	vec3 base = ortho ? vec3(pv.xy, 0.0) : vec3(0.0);
	float along = dot(v - base, dir);
	if (along > dot(pv - base, dir) - 0.05) {
		return 0.0;
	}
	float off = length((v - base) - dir * along);
	return room_peek.w * (1.0 - smoothstep(PEEK_R - PEEK_SOFT, PEEK_R, off));
}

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
		float v = 0.8 + 0.4 * h21(cell);
		return mix(0.55, v, smoothstep(0.025, 0.055 + aa, joint));
	}
	if (pattern == 2) {
		return 0.94 + 0.1 * sin(uv.x * 1.3 + 2.0 * sin(uv.y * 0.9)) * sin(uv.y * 1.7 + uv.x * 0.4);
	}
	if (pattern == 3) {
		return 0.9 + 0.15 * sin(uv.x * 9.0 + 3.0 * sin(uv.y * 2.0));
	}
	return 1.0;
}

float side_stands(int i) {
	return texelFetch(room_sides, ivec2(i, run_row * 2 + 1), 0).r;
}

// How much the wall at mesh point `p` stands (1 whole, 0 cut), and in `edge` how far it lies from
// the plane a whole corner ends in on the cut side (meters; large away from such an end).
float side_state(vec3 p, out float edge) {
	edge = 1.0e3;
	if (side_count <= 0) {
		return 1.0;
	}
	float best = 1.0e9;
	int bi = 0;
	float bt = 0.0;
	float blen = 1.0;
	for (int i = 0; i < side_count; i++) {
		vec4 s = texelFetch(room_sides, ivec2(i, run_row * 2), 0);
		vec2 ab = s.zw - s.xy;
		float len = max(length(ab), 1.0e-4);
		float t = dot(p.xz - s.xy, ab) / len;
		float d = distance(p.xz, s.xy + ab * clamp(t / len, 0.0, 1.0));
		if (d < best) {
			best = d;
			bi = i;
			bt = t;
			blen = len;
		}
	}
	bool closed = texelFetch(room_sides, ivec2(0, run_row * 2 + 1), 0).g > 0.5;
	float st = side_stands(bi);
	if (bt < corner_m && (closed || bi > 0)) {
		float o = side_stands((bi + side_count - 1) % side_count);
		if (o > st) {
			st = o;
			edge = corner_m - bt;
		}
	}
	if (blen - bt < corner_m && (closed || bi < side_count - 1)) {
		float o = side_stands((bi + 1) % side_count);
		if (o > st) {
			st = o;
			edge = corner_m - (blen - bt);
		}
	}
	return st;
}

// The face in shade (linear) under the light pools.
vec3 wall_face_shade() {
	vec3 shade = light_pool_shade.rgb;
	vec3 lifted = mix(shade, vec3(lp_luma(shade)), WALL_FACE_GREY) * WALL_FACE_LIFT;
	vec3 greyer = mix(lifted, vec3(lp_luma(lifted)), WALL_FACE_DESAT);
	greyer *= max(lifted.r, max(lifted.g, lifted.b)) / max(max(greyer.r, max(greyer.g, greyer.b)), 1e-4);
	return lp_lin(greyer);
}

// The pools on a side face at world `p` with world normal `n`, `h` meters above the wall's foot, as
// a soft dome: the field just in front of the foot, softened along the wall, its strength falling
// with height as it does with distance (WALL_DOME). rgb the pools' colour (largest channel 1), a the
// strength.
vec4 wall_dome(vec3 p, vec3 n, float h) {
	vec2 dir = normalize(n.xz + vec2(1.0e-5));
	vec2 along = vec2(-dir.y, dir.x);
	vec2 foot = p.xz + dir * WALL_DOME.x;
	vec4 f = lp_fetch_smooth(foot) * 0.5;
	f += lp_fetch_smooth(foot + along * WALL_DOME.y) * 0.25;
	f += lp_fetch_smooth(foot - along * WALL_DOME.y) * 0.25;
	float s = 1.0 - length(vec2(1.0 - f.a, h * WALL_DOME.z));
	if (s <= 0.002) {
		return vec4(0.0);
	}
	return vec4(f.rgb / max(max(f.r, max(f.g, f.b)), 1e-4), clamp(s, 0.0, 1.0));
}

// The wall's colour (linear) at world `p` with world normal `n` and vertex value `value`.
vec3 wall_albedo(vec3 p, vec3 n, float value, vec2 uv) {
	float sun = 0.72 + 0.38 * max(dot(n, normalize(vec3(0.4, 0.8, 0.3))), 0.0);
	vec3 key = tone * value * sun;
	float course = course_value(uv);
	if (light_pool_on <= 0.0) {
		return key * course;
	}
	vec3 shade = light_pool_shade.rgb;
	vec3 face_shade = wall_face_shade();
	vec3 top_shade = lp_lin(mix(shade, WALL_TOP_PALE, WALL_TOP_MIX));
	vec4 lp = wall_dome(p, n, max(p.y - foot_y, 0.0));
	vec3 paint = lp_room_w(lp, key * LP_WALL_LIFT, LP_WALL_SOFT);
	float top = max(paint.r, max(paint.g, paint.b));
	if (top > WALL_KNEE.x) {
		paint *= (WALL_KNEE.x + (top - WALL_KNEE.x) * WALL_KNEE.y) / top;
	}
	float lit = lp_bands_w(lp.a, LP_WALL_SOFT).x;
	vec3 face = mix(face_shade, paint, lit) * clamp(course, LP_COURSE.x, LP_COURSE.y);
	return mix(face, top_shade, smoothstep(0.6, 0.8, n.y));
}

// The end face a whole wall shows where it meets a cut side: its back faces seen through the cut,
// drawn flat in the face's shade, a step darker.
vec3 wall_end_face(vec3 fallback) {
	if (light_pool_on <= 0.0) {
		return fallback * END_FACE;
	}
	return wall_face_shade() * END_FACE;
}

#endif
