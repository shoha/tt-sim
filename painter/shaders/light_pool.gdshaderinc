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
// Water takes no steps: a sheen of the palette's middle and small sparse glints of its core toward
// the source (lp_glints). A crown takes the palette's shade by its value and a soft warm lift from
// below, no steps (lp_glow).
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
// How far the middle moves toward the pool-tinted middle, and that tint's per-channel weights
// (a dusky rose-violet under a warm pool); how far the lit step takes the pool's colour; how far the
// core moves from the lit step to the palette's core.
const float LP_MID_WARM = 0.45;
const vec3 LP_MID_TINT = vec3(1.4, 1.05, 0.9);
const float LP_LIT_TINT = 0.8;
const float LP_CORE_MIX = 0.65;
// A daylight pool's lit step: its own colour this far toward white; its core this far further.
const float LP_DAY_PALE = 0.45;
const float LP_DAY_CORE = 0.35;
// The surface lit-tone luminance (linear) at which the palette takes its own value, the bounds of
// the value's scale, and how much of it a surface shows.
const float LP_REF_V = 0.125;
const vec2 LP_VALUE_RANGE = vec2(0.35, 1.45);
const float LP_VALUE = 0.8;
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
const float LP_WALL_SOFT = 2.5;
const vec2 LP_COURSE = vec2(0.45, 1.25);
// How far the core's value rises from the surface's toward full: the core is the source's own
// glow, not paint on the stone.
const float LP_CORE_GLOW = 0.75;
// How much warm lift a crown takes at the pool's core.
const float LP_GLOW = 0.55;
// How far a crown's shade moves to the palette's middle inside a pool, before its warm lift.
const float LP_GLOW_MID = 0.8;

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
	float w = lp_wander(wp.xz + vec2(0.6, -0.8) * wp.y * rise);
	s = clamp(s + (w - 0.5) * 2.0 * LP_WANDER * smoothstep(0.0, 0.1, s), 0.0, 1.0);
	return vec4(c, s);
}

// The pool at a surface (lp_read_form) as a token or the ground reads it: by the field in front of
// the face, no turn.
vec4 lp_read(vec3 wp, vec3 n) {
	return lp_read_form(wp, n, false, 0.0);
}

// The pool at a rock's plane (lp_read_form): turned to the source, so its facets read as planes.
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
// step; daylight's is its own pale colour (LP_DAY_PALE of the way to white) at the lit step's
// value, so a shaft reads as cool daylight, not as a cream lamp.
vec3 lp_lit_of(vec3 t) {
	vec3 flame = light_pool_lit.rgb * mix(vec3(1.0), t, LP_LIT_TINT);
	vec3 day = lp_unit(mix(t, vec3(1.0), LP_DAY_PALE)) * lp_luma(light_pool_lit.rgb);
	return mix(flame, day, lp_cool(t));
}

// The palette's core under a pool of colour `t`, sRGB: a flame's gold heart, or daylight's lit step
// paler still (LP_DAY_CORE toward white); daylight has no gold.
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
	vec3 c = mix(shd, mid, b.x);
	c = mix(c, lp_lin(lp_lit_of(t)), b.y) * v;
	return mix(c, lp_lin(lp_core_of(t)) * mix(v, 1.0, LP_CORE_GLOW), b.z);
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

// A crown of own colour `own` (linear) under pools: the room's shade by its value, with a soft
// warm lift toward the palette's lit step as the pool strengthens, fullest on the crown's
// underside (`under`, 0 to 1); no steps, so a canopy never shows the pool's rings as blotches.
vec3 lp_glow(vec4 lp, vec3 own, float under) {
	float v = lp_value(own);
	vec3 base = lp_room(vec4(lp.rgb, 0.0), own);
	float side = mix(0.55, 1.0, under);
	// The shade passes through the palette's dusky middle before the warm lift: straight from indigo
	// to the lit step the mix is a muddy olive.
	vec3 mid = lp_lin(lp_mid_of(lp.rgb)) * v;
	base = mix(base, mid, smoothstep(LP_STEP.x - 0.1, LP_STEP.y, lp.a) * LP_GLOW_MID * side);
	float g = smoothstep(LP_STEP.x, LP_STEP.z + 0.2, lp.a) * LP_GLOW * side;
	vec3 warm = lp_lin(lp_lit_of(lp.rgb)) * v * 0.8;
	return mix(base, warm, g);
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
