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
// wall's nearest point to the source and falls radially, along the wall and up it alike. The room's palette repaints the face inside the dome
// (lp_room_w) as it does the floor.
shader_type spatial;
render_mode unshaded, cull_back;

#include "res://painter/shaders/light_pool.gdshaderinc"

uniform vec3 tone : source_color = vec3(0.55, 0.5, 0.45);
// 0 plain, 1 coursed masonry, 2 plaster wash, 3 wood grain.
uniform int pattern = 0;
// The world height of the walls' foot (the floor's base).
uniform float foot_y = 0.0;
// Meters this wall instance is sunk (see vertex()).
instance uniform float sink = 0.0;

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

void vertex() {
	// A whole wall on its way to or from the stub (RoomView) is drawn this many meters sunk into the
	// floor; its coursing is read at the height it stands at, so the rows meet the stub's own when
	// it lands.
	VERTEX.y -= sink;
	UV.y -= sink;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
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

void fragment() {
	vec3 n = normalize(wn);
	float value = COLOR.r;
	float sun = 0.72 + 0.38 * max(dot(n, normalize(vec3(0.4, 0.8, 0.3))), 0.0);
	vec3 key = tone * value * sun;
	float course = course_value(UV);
	if (light_pool_on <= 0.0) {
		ALBEDO = key * course;
	} else {
		vec3 shade = light_pool_shade.rgb;
		vec3 lifted = mix(shade, vec3(lp_luma(shade)), WALL_FACE_GREY) * WALL_FACE_LIFT;
		vec3 greyer = mix(lifted, vec3(lp_luma(lifted)), WALL_FACE_DESAT);
		greyer *= max(lifted.r, max(lifted.g, lifted.b)) / max(max(greyer.r, max(greyer.g, greyer.b)), 1e-4);
		vec3 face_shade = lp_lin(greyer);
		vec3 top_shade = lp_lin(mix(shade, WALL_TOP_PALE, WALL_TOP_MIX));
		vec4 lp = wall_dome(wp, n, max(wp.y - foot_y, 0.0));
		vec3 paint = lp_room_w(lp, key * LP_WALL_LIFT, LP_WALL_SOFT);
		float lit = lp_bands_w(lp.a, LP_WALL_SOFT).x;
		vec3 face = mix(face_shade, paint, lit) * clamp(course, LP_COURSE.x, LP_COURSE.y);
		ALBEDO = mix(face, top_shade, smoothstep(0.6, 0.8, n.y));
	}
}
