// The light pools as paint (docs/systems/painter.md "Light pools").
//
// LightPoolField (utils/light/light_pool_field.gd) rasters every placed light source into one map-wide
// field, bound as shader globals: light_pool_tex (rgb the pools' colour, largest channel 1; a the
// pool strength), light_pool_rect (xy the field's first corner in map XZ, zw one over its size in
// meters) and light_pool_on (0: no source, or the board is not under an enclosed mood). The room's
// palette comes from the enclosed mood's sheet row (PaintedLook publishes it): light_pool_shade,
// light_pool_mid, light_pool_lit and light_pool_core (sRGB), and in light_pool_shade.a the share of a
// surface's own hue the shade and middle steps keep (pool-own-hue). Every painted light() and
// TokenToon read it here.
//
// The model. Under pools a surface is repainted in the ROOM's palette, not lit from its own
// colours: the palette's step at the pool strength (shade, middle, lit, core, each a soft edge on
// the strength, LP_STEP and LP_SOFT, that slow warped waves make wander), times the surface's own
// value (LP_REF_V: a flagstone's joints stay darker than its stones). The directional key gives
// nothing where the pools are on. The middle is the palette's middle warmed toward the pool's
// colour (LP_MID_WARM), the lit step the palette's lit tinted by the pool (LP_LIT_TINT), the core
// the palette's core; a daylight pool (lp_cool: known by its colour) takes its own pale colour for
// the lit step and a paler one for the core, never the gold. A structure's face (lp_wall) adds its
// courses' value and softer, climbing steps. One palette for every surface makes the room one place: floor, walls, rocks
// and plants share its indigo dark and its warm light.
// The field is read by hand, four texels eased by a smoothstep (lp_blend), so a step's outline is
// smooth at every zoom however coarse the field's texels are.
// Form: a side face reads the field LP_FRONT_M in front of itself, and its strength is scaled by
// how it faces the pool's source (the field's gradient points at it): a face toward the source
// takes the lit step, a face across it the middle, a face away the shade (LP_FACE). An upward face
// reads the field where it stands.
// A crown or bush (lp_crown) and a token turn to the source the same way; a rock's plane takes its
// value from how it faces up (lp_rock). Water is deep indigo glass with a sheen toward the source
// and small sparse glints of the core (lp_glints).
//
// Cost: with light_pool_on 0 one uniform branch; with pools, four texel fetches on an upward face,
// sixteen more on a face that leans (its read ahead and its gradient), and eight sines inside a
// pool.

#ifndef LIGHT_POOL_INC
#define LIGHT_POOL_INC

global uniform sampler2D light_pool_tex : filter_linear, repeat_disable;
global uniform vec4 light_pool_rect;
global uniform float light_pool_on;
global uniform vec4 light_pool_shade;
global uniform vec4 light_pool_mid;
global uniform vec4 light_pool_lit;
global uniform vec4 light_pool_core;

// The strength at which each step is half taken (shade to middle, middle to lit, lit to core) and
// the half-width of its soft edge. The first two are the bands of the picture the owner approved
// (smoothstep(0.13, 0.19) and (0.50, 0.56)), the lit-to-middle edge softened so the lit step reads
// as light falling off, not poster paint; the core starts at 0.8, a fifth of a linear fall's radius,
// so it shows as a small gold heart at every source.
const vec3 LP_STEP = vec3(0.16, 0.53, 0.80);
const vec3 LP_SOFT = vec3(0.03, 0.07, 0.05);
// How far the wander moves a step's edge (in strength), and its two scales (1/m).
const float LP_WANDER = 0.09;
const vec2 LP_WANDER_F = vec2(0.9, 2.7);
// The core's own finer wander: its scale against the broad one's, and its reach in strength. The
// same for the middle wander every edge takes, and for the brush wander across a wall's face (its
// scale in 1/m along the wall and up it).
const vec2 LP_CORE_WANDER = vec2(3.2, 0.07);
const vec2 LP_EDGE_WANDER = vec2(2.2, 0.045);
const vec2 LP_WALL_BRUSH = vec2(2.4, 0.1);
// How far the middle moves toward the pool-tinted middle, and that tint's per-channel weights
// (a dusky rose-violet under a warm pool); how far the lit step takes the pool's colour; how far the
// core moves from the lit step to the palette's core.
const float LP_MID_WARM = 0.45;
const vec3 LP_MID_TINT = vec3(1.4, 1.05, 0.9);
const float LP_LIT_TINT = 0.8;
const float LP_CORE_MIX = 0.65;
// A daylight pool's lit step: its own colour this far toward the palette's middle (a cool
// blue-grey, not white), at this value; its core this far further toward white. A shaft at the
// palette lit's value read #deeafb on the floor, brighter than anything but the fire's core: daylight
// in a room is a pale patch below a flame's lit step, its stones' joints still showing.
const float LP_DAY_MID = 0.3;
const float LP_DAY_VALUE = 1.05;
const float LP_DAY_CORE = 0.15;
// The surface lit-tone luminance (linear) at which the palette takes its own value, the bounds of
// the value's scale, and how much of it a surface shows.
const float LP_REF_V = 0.125;
const vec2 LP_VALUE_RANGE = vec2(0.35, 1.45);
const float LP_VALUE = 0.8;
// The least value the lit step takes: on a dark ground by the east torch it read a greyed tan
// (#8d624c) where the hearth's floor reads a clean orange.
const float LP_LIT_MIN = 0.8;
// How far in front of itself a side face reads the field (meters), the step it takes to find the
// field's gradient (meters), and the strength scale of a side face facing away from and toward
// its source.
const float LP_FRONT_M = 1.0;
const float LP_GRAD_M = 0.5;
const vec2 LP_FACE = vec2(0.1, 0.85);
// How much more of its value a structure's face shows than the floor: walls of the floor's value
// vanished into it.
const float LP_WALL_LIFT = 2.0;
// A structure face's step edges against the floor's, and the bounds of its course value: the key's
// value is lifted into the value scale's ceiling on a lit face, so the courses multiply the paint
// after it, not inside it.
const float LP_WALL_SOFT = 3.5;
const vec2 LP_COURSE = vec2(0.45, 1.25);
// How far the core's value rises from the surface's toward full: the core is the source's own
// glow, not paint on the stone.
const float LP_CORE_GLOW = 0.75;
// A crown's strength scale on its side away from and toward its source, the source's assumed
// height (meters; the field holds no height), the range its leaves' value moves the paint over, and
// its steps' edges against the floor's.
const vec2 LP_CROWN_TURN = vec2(0.5, 1.35);
const float LP_CROWN_SRC_Y = 1.5;
const vec2 LP_CROWN_VALUE = vec2(0.65, 1.05);
const float LP_CROWN_SOFT = 2.0;
// A rock plane's value (against LP_REF_V) on its sides and on its top.
const vec2 LP_ROCK_VALUE = vec2(0.8, 1.45);

float lp_luma(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

vec3 lp_lin(vec3 c) {
	return pow(max(c, vec3(0.0)), vec3(2.2));
}

float lp_hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

// The edge's wander at map `xz` (0 to 1): two scales of warped sine waves (LP_WANDER_F, 1/m) at
// slants to the map's axes. A value noise thresholded by a step prints its square cells into the
// outline as a stair along the diagonals; warped waves have no grid.
float lp_wander(vec2 xz) {
	vec2 a = xz * LP_WANDER_F.x;
	vec2 b = mat2(vec2(0.83, 0.56), vec2(-0.56, 0.83)) * xz * LP_WANDER_F.y;
	float w = 0.30 * sin(a.x + 1.7 * sin(a.y * 0.8 + 0.6));
	w += 0.22 * sin(a.y * 1.1 + 1.5 * sin(a.x * 0.9 + 2.1));
	w += 0.12 * sin(b.x + 1.2 * sin(b.y + 4.0));
	w += 0.08 * sin(b.y * 1.3 + 1.1 * sin(b.x * 0.7 + 1.3));
	return clamp(0.5 + w * 0.7, 0.0, 1.0);
}

vec2 lp_uv(vec2 xz) {
	return (xz - light_pool_rect.xy) * light_pool_rect.zw;
}

bool lp_inside(vec2 uv) {
	return uv.x >= 0.0 && uv.y >= 0.0 && uv.x <= 1.0 && uv.y <= 1.0;
}

// The field's four texels around map `xz`, blended by `f` (bilinear) or by `f` eased with a
// smoothstep (`eased`), fetched by hand so the blend can be eased: a bilinear read's outline
// kinks at every texel edge.
vec4 lp_blend(vec2 xz, bool eased) {
	vec2 uv = lp_uv(xz);
	if (!lp_inside(uv)) {
		return vec4(0.0);
	}
	ivec2 sz = textureSize(light_pool_tex, 0);
	vec2 p = uv * vec2(sz) - 0.5;
	vec2 i = floor(p);
	vec2 f = p - i;
	if (eased) {
		f = f * f * (3.0 - 2.0 * f);
	}
	ivec2 q = ivec2(i);
	ivec2 hi = sz - 1;
	vec4 a = texelFetch(light_pool_tex, clamp(q, ivec2(0), hi), 0);
	vec4 b = texelFetch(light_pool_tex, clamp(q + ivec2(1, 0), ivec2(0), hi), 0);
	vec4 c = texelFetch(light_pool_tex, clamp(q + ivec2(0, 1), ivec2(0), hi), 0);
	vec4 d = texelFetch(light_pool_tex, clamp(q + ivec2(1, 1), ivec2(0), hi), 0);
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// The field at map `xz`, bilinear: the gradient's taps.
vec4 lp_fetch(vec2 xz) {
	return lp_blend(xz, false);
}

// The field at map `xz`, smooth across texels: a step's outline curves at every zoom.
vec4 lp_fetch_smooth(vec2 xz) {
	return lp_blend(xz, true);
}

// The pool at a surface at world `wp` with world normal `n`: rgb the pools' colour (sRGB, largest
// channel 1), a its strength with the edge's wander and, with `turn`, the face's turn to its
// source. `rise` slants the wander up the face (meters of map per meter of height), so on a wall a
// step's end leans and wanders instead of standing as a vertical cut. vec4(0) with no pools or
// outside every pool.
vec4 lp_read_form(vec3 wp, vec3 n, bool turn, float rise) {
	if (light_pool_on <= 0.0) {
		return vec4(0.0);
	}
	vec3 nn = normalize(n);
	float up = smoothstep(0.3, 0.8, nn.y);
	float side = length(nn.xz);
	vec2 dir = side > 0.01 ? nn.xz / side : vec2(0.0);
	vec2 at = wp.xz + dir * LP_FRONT_M;
	vec4 own = lp_fetch_smooth(wp.xz);
	vec4 ahead = up < 1.0 && side > 0.01 ? lp_fetch_smooth(at) : own;
	float s = mix(ahead.a, own.a, up);
	if (s <= 0.002) {
		return vec4(0.0);
	}
	if (turn && side > 0.2) {
		// The field rises toward its source: a face that leans is scaled by how it turns to it,
		// fully once it leans past about 45 degrees, so a rock's sloped facets split into planes.
		float c0 = lp_fetch(at).a;
		vec2 g = vec2(lp_fetch(at + vec2(LP_GRAD_M, 0.0)).a - c0, lp_fetch(at + vec2(0.0, LP_GRAD_M)).a - c0);
		float gl = length(g);
		float facing = mix(1.0, dot(dir, g / max(gl, 1e-4)), smoothstep(0.01, 0.05, gl));
		float turn = mix(LP_FACE.x, LP_FACE.y, smoothstep(-0.4, 0.7, facing));
		s *= mix(1.0, turn, smoothstep(0.2, 0.7, side));
	}
	vec3 c = own.rgb * own.a * up + ahead.rgb * ahead.a * (1.0 - up);
	c /= max(max(c.r, max(c.g, c.b)), 1e-4);
	vec2 wx = wp.xz + vec2(0.6, -0.8) * wp.y * rise;
	float w = lp_wander(wx);
	// A finer wander near the source only: the broad waves are longer than a core is wide, so alone
	// they leave it a smooth oval.
	float fine = (lp_wander(wx * LP_CORE_WANDER.x + vec2(17.0, 5.0)) - 0.5) * 2.0 * LP_CORE_WANDER.y;
	// A middle wander along every edge: where a pool falls slowly (a low fire's broad pool) the
	// broad waves alone leave the field's few angular lobes as straight runs.
	float mid_w = (lp_wander(wx * LP_EDGE_WANDER.x + vec2(5.0, 13.0)) - 0.5) * 2.0 * LP_EDGE_WANDER.y;
	float on = smoothstep(0.0, 0.1, s);
	s += ((w - 0.5) * 2.0 * LP_WANDER + mid_w) * on + fine * smoothstep(0.6, 0.78, s);
	if (rise > 0.0) {
		// On a wall the read does not change with height, so a band's end stood as a vertical line:
		// a brush wander across the face, along the wall and up it, makes the end lean and wander.
		vec2 face = vec2(dot(wp.xz, vec2(-dir.y, dir.x)), wp.y);
		s += (lp_wander(face * LP_WALL_BRUSH.x + vec2(7.0, 3.0)) - 0.5) * 2.0 * LP_WALL_BRUSH.y * on;
	}
	return vec4(c, clamp(s, 0.0, 1.0));
}

// The pool at a surface (lp_read_form) as the ground, a prop or water reads it: by the field in
// front of the face, no turn.
vec4 lp_read(vec3 wp, vec3 n) {
	return lp_read_form(wp, n, false, 0.0);
}

// The pool at a rock's plane or a token's face (lp_read_form): turned to the source, so a rock's
// facets read as planes and a token has a lit and a far side.
vec4 lp_read_turned(vec3 wp, vec3 n) {
	return lp_read_form(wp, n, true, 0.0);
}

// The pool's step weights (x middle, y lit, z core) at strength `s`, each edge LP_SOFT times
// `widen` wide.
vec3 lp_bands_w(float s, float widen) {
	return smoothstep(LP_STEP - LP_SOFT * widen, LP_STEP + LP_SOFT * widen, vec3(s));
}

// The pool's step weights at strength `s` (lp_bands_w at the floor's edges).
vec3 lp_bands(float s) {
	return lp_bands_w(s, 1.0);
}

// How cool a pool of colour `t` is (0 a warm flame, 1 daylight): its blue over its red. The field
// carries each source's colour, not its kind, so a shaft is known by its colour.
float lp_cool(vec3 t) {
	return smoothstep(0.0, 0.2, t.b - t.r);
}

// `c` at luminance 1 (hue and saturation kept).
vec3 lp_unit(vec3 c) {
	return c / max(lp_luma(c), 1e-4);
}

// The palette's middle under a pool of colour `t` (sRGB, largest channel 1), sRGB.
vec3 lp_mid_of(vec3 t) {
	vec3 tint = mix(LP_MID_TINT, vec3(1.0), lp_cool(t));
	return mix(light_pool_mid.rgb, light_pool_mid.rgb * t * tint, LP_MID_WARM);
}

// The palette's lit step under a pool of colour `t`, sRGB. A flame's tints the palette's warm lit
// step; daylight's is its own colour moved toward the palette's middle (LP_DAY_MID) at LP_DAY_VALUE,
// a cool blue-grey, so a shaft reads as daylight and never as a cream lamp or a white slab.
vec3 lp_lit_of(vec3 t) {
	vec3 flame = light_pool_lit.rgb * mix(vec3(1.0), t, LP_LIT_TINT);
	vec3 day = mix(t, light_pool_mid.rgb, LP_DAY_MID) * LP_DAY_VALUE;
	return mix(flame, day, lp_cool(t));
}

// The palette's core under a pool of colour `t`, sRGB: a flame's gold heart, or daylight's lit step
// a little paler (LP_DAY_CORE toward white); daylight has no gold.
vec3 lp_core_of(vec3 t) {
	vec3 lit = lp_lit_of(t);
	vec3 flame = mix(lit, light_pool_core.rgb, LP_CORE_MIX);
	return mix(flame, mix(lit, vec3(1.0), LP_DAY_CORE), lp_cool(t));
}

// How the surface's own lit tone `own` (linear) scales the palette: its value against LP_REF_V.
float lp_value(vec3 own) {
	return mix(1.0, clamp(lp_luma(own) / LP_REF_V, LP_VALUE_RANGE.x, LP_VALUE_RANGE.y), LP_VALUE);
}

// A palette step `p` (linear) with the share light_pool_shade.a of the surface `own`'s hue at its
// value (the shade and middle steps only: a honey floor stays honey in the dark of its room).
vec3 lp_own_hue(vec3 p, vec3 own) {
	return mix(p, lp_unit(own) * lp_luma(p), light_pool_shade.a);
}

// The room's paint at pool `lp` (lp_read's) on a surface whose own lit tone is `own` (linear):
// the palette's step at the pool's strength times the surface's value (the core nearer full
// value: LP_CORE_GLOW), its steps' edges `widen` times the floor's. Linear.
vec3 lp_room_w(vec4 lp, vec3 own, float widen) {
	vec3 b = lp_bands_w(lp.a, widen);
	vec3 t = lp.rgb;
	float v = lp_value(own);
	vec3 shd = lp_own_hue(lp_lin(light_pool_shade.rgb), own);
	vec3 mid = lp_own_hue(lp_lin(lp_mid_of(t)), own);
	vec3 c = mix(shd, mid, b.x) * v;
	c = mix(c, lp_lin(lp_lit_of(t)) * max(v, LP_LIT_MIN), b.y);
	// The core's value never passes the palette's own (above it the gold washes to cream), and
	// daylight's core does not glow.
	float glow = mix(min(v, 1.0), 1.0, LP_CORE_GLOW * (1.0 - lp_cool(t)));
	return mix(c, lp_lin(lp_core_of(t)) * glow, b.z);
}

// The room's paint (lp_room_w) at the floor's edges.
vec3 lp_room(vec4 lp, vec3 own) {
	return lp_room_w(lp, own, 1.0);
}

// What a structure's face shows: `key` (its colour from the key light) with no pools, else the
// room's paint at the key's value lifted by LP_WALL_LIFT (the face keeps its form), times
// `course`, the face's own texture value over its plain tone (its courses and joints), so the
// masonry reads as a few soft value steps inside a pool as a flagstone does on the floor. Its steps'
// edges are LP_WALL_SOFT times the floor's and their wander climbs the face, so a lit band fades
// along the wall with the field.
vec3 lp_wall(vec3 key, float course, vec3 wp, vec3 n) {
	if (light_pool_on <= 0.0) {
		return key;
	}
	vec4 lp = lp_read_form(wp, n, false, 1.0);
	return lp_room_w(lp, key * LP_WALL_LIFT, LP_WALL_SOFT) * clamp(course, LP_COURSE.x, LP_COURSE.y);
}

// What a painted surface shows: `key` (its colour from the key light) with no pools, else the
// room's paint (lp_room) for its own lit tone `own`; the key gives nothing under pools.
vec3 lp_paint(vec3 key, vec4 lp, vec3 own) {
	return light_pool_on > 0.0 ? lp_room(lp, own) : key;
}

// A crown or bush at world `wp` with world normal `n` and own colour `own` (linear) under pools:
// the palette's steps, as the floor takes them, at the pool's strength scaled by how the leaves turn
// to the source (LP_CROWN_TURN), so the side toward a lantern is orange and gold and the far side
// falls through the violet-rose middle to indigo. The source is up the field's gradient and
// LP_CROWN_SRC_Y meters up, so a crown above a lamp is lit from below. The leaves' value moves the
// paint only a little (LP_CROWN_VALUE): a leaf green is far darker than stone, and by its value the
// whole crown sat in the shade step's floor as muddy taupe. Its steps are LP_CROWN_SOFT times the
// floor's, so a canopy shows broad masses, never the pool's rings as blotches.
vec3 lp_crown(vec3 wp, vec3 n, vec3 own) {
	vec4 lp = lp_read(wp, vec3(0.0, 1.0, 0.0));
	float c0 = lp_fetch(wp.xz).a;
	vec2 g = vec2(lp_fetch(wp.xz + vec2(LP_GRAD_M, 0.0)).a - c0, lp_fetch(wp.xz + vec2(0.0, LP_GRAD_M)).a - c0);
	float gl = length(g);
	vec2 dir = g / max(gl, 1e-4) * smoothstep(0.005, 0.03, gl);
	vec3 to_src = normalize(vec3(dir.x, clamp((LP_CROWN_SRC_Y - wp.y) * 0.4, -0.9, 0.5), dir.y));
	float facing = dot(normalize(n), to_src);
	float s = clamp(lp.a * mix(LP_CROWN_TURN.x, LP_CROWN_TURN.y, smoothstep(-0.5, 0.6, facing)), 0.0, 1.0);
	float v = mix(LP_CROWN_VALUE.x, LP_CROWN_VALUE.y, smoothstep(0.0, 0.2, lp_luma(own)));
	return lp_room_w(vec4(lp.rgb, s), lp_unit(own) * LP_REF_V * v, LP_CROWN_SOFT);
}

// A rock's plane at world `wp` with plane normal `plane` and own lit colour `own` (linear) under
// pools: the palette's steps at the pool turned to its source (lp_read_turned), so a facet toward
// the source is lit, one across it the middle and one away the shade. Its value is the plane's,
// not the stone's (LP_ROCK_VALUE: sides, then tops), so a rock outside every pool still shows a
// lighter top over darker sides and never reads as a hole.
vec3 lp_rock(vec3 wp, vec3 plane, vec3 own) {
	vec4 lp = lp_read_turned(wp, plane);
	float v = mix(LP_ROCK_VALUE.x, LP_ROCK_VALUE.y, smoothstep(0.45, 0.8, plane.y));
	return lp_room_w(lp, lp_unit(own) * LP_REF_V * v, 1.0);
}

// Glints of a pool on water at world `xz` (0 to 1): small bright marks in a 0.5 m lattice, almost
// none at the pool's rim and gathering toward its source, each a short dash along x that slowly
// swells and fades on its own phase (`t` seconds). Antialiased by the pixel's footprint.
float lp_glints(vec2 xz, float s, float t) {
	if (s <= 0.0) {
		return 0.0;
	}
	vec2 p = xz * 2.0;
	vec2 i = floor(p);
	vec2 f = fract(p);
	float h = lp_hash(i);
	float present = step(h, 0.02 + 0.4 * s * s);
	vec2 at = vec2(lp_hash(i + 17.0), lp_hash(i + 31.0)) * 0.6 + 0.2;
	float r = length((f - at) * vec2(0.45, 1.6));
	float swell = 0.5 + 0.5 * sin(t * 1.3 + h * 60.0);
	float rad = mix(0.08, 0.16, swell);
	float aa = max(fwidth(r), 1e-4);
	return (1.0 - smoothstep(rad - aa, rad + aa, r)) * present * smoothstep(0.25, 0.5, s);
}
#endif
