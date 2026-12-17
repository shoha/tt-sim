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
// the strength, LP_STEP and LP_SOFT), times the surface's own
// value (LP_REF_V: a flagstone's joints stay darker than its stones). The directional key gives
// nothing where the pools are on. The middle is the palette's middle warmed toward the pool's
// colour (LP_MID_WARM), the lit step the palette's lit tinted by the pool (LP_LIT_TINT), the core
// the palette's core; a daylight pool (lp_cool: known by its colour) takes its own pale colour for
// the lit step and a paler one for the core, never the gold. A structure's face (lp_wall) adds its
// courses' value, and reads the pool as an arch up the face (lp_wall_read): its foot meets the
// floor's band and each band closes toward the top. One palette for every surface makes the room
// one place: floor, walls, rocks and plants share its indigo dark and its warm light.
// Light flows radially from its source: the field's pools are round (only a fire's breathes in a few
// broad lobes), and no reader here moves a step's edge, so on open floor a pool's steps are
// concentric soft rings, cut only where an occluder blocks the light.
// The field is read by hand, four texels eased by a smoothstep (lp_blend), so a step's outline is
// smooth at every zoom however coarse the field's texels are.
// Form: a side face reads the field LP_FRONT_M in front of itself, and its strength is scaled by
// how it faces the pool's source (the field's gradient points at it): a face toward the source
// takes the lit step, a face across it the middle, a face away the shade (LP_FACE). An upward face
// reads the field where it stands.
// A plant (a tree's crown and limbs, a bush: lp_plant) reads the field once for the whole plant, at
// its foot and on its side nearest the source, never where each leaf lies (the field is the floor's:
// read per leaf it drew the floor's rings across a canopy). Its form's normal (a crown mass's, never
// a leaf's) turns it to the source over a wide span, so a crown reads as one or two lit masses
// toward the source and a far side in the room's shade. Trees read it in their vertex stage, where
// the instance's transform (the tree's foot) is known; light() sees only the multimesh's own. A
// rock's plane takes its value from how it faces up (lp_rock). A token is not
// repainted: TokenToon keeps its own colours and takes only a lit side toward the source
// (lp_source_dir) and a far side sinking to the indigo. Water is not repainted either: its own painted
// surface is relit by the room (lp_water_light), with one broad soft highlight of the nearest source
// drawn out toward the viewer (lp_mirror), brightest in its own light strokes.
//
// Cost: with light_pool_on 0 one uniform branch; with pools, four texel fetches on an upward face,
// sixteen more on a face that leans (its read ahead and its gradient); a plant's read is twenty-four
// (six smooth reads), per vertex on a tree and per fragment on a bush.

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
// (smoothstep(0.13, 0.19) and (0.50, 0.56)), softened so the lit step reads as light falling off
// (0.045) and a pool's outer edge, against the room's dark, reads as soft as its inner steps (0.07;
// at 0.03 the forest's lantern pool read as a tan mat on indigo); the core starts at 0.8, a fifth
// of a linear fall's radius, so it shows as a small gold heart at every source.
const vec3 LP_STEP = vec3(0.16, 0.53, 0.80);
const vec3 LP_SOFT = vec3(0.07, 0.045, 0.05);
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
// its source (away keeps 0.4: at 0.1 a boulder's face turned from the torch fell to the shade step
// as one hard indigo blob inside its violet rim, and read as a hole).
const float LP_FRONT_M = 1.0;
const float LP_GRAD_M = 0.5;
const vec2 LP_FACE = vec2(0.4, 0.85);
// How much more of its value a structure's face shows than the floor: walls of the floor's value
// vanished into it.
const float LP_WALL_LIFT = 2.0;
// A structure face's step edges against the floor's (the same, so the arch on a wall shows the
// floor's nested steps; at 1.5 its gold heart read as one smooth spotlight dome), and the bounds of
// its course value: the key's
// value is lifted into the value scale's ceiling on a lit face, so the courses multiply the paint
// after it, not inside it.
const float LP_WALL_SOFT = 1.0;
// A wall face's arch (lp_wall_read): how far in front of the face its foot reads the field
// (meters: past the occluder's soft band, WALL_SOFT_M, so the foot meets the floor band beside
// it), how far along the wall away from the source its read moves per square meter of height,
// and how much strength it loses per meter of height. A read that does not change with height
// draws every band's end as a vertical line; this one closes each band toward the top, as a
// torch's light on a wall does.
const vec3 LP_WALL_ARCH = vec3(0.3, 0.7, 0.1);
// The half-span (meters) over which a wall face finds which way along it the source lies: wide, so
// a fire's breathing lobe or a texel's step does not flip the read toward the source, which raises
// the band's far end as a spike.
const float LP_WALL_GRAD_M = 1.5;
const vec2 LP_COURSE = vec2(0.45, 1.25);
// How far the core's value rises from the surface's toward full: the core is the source's own
// glow, not paint on the stone.
const float LP_CORE_GLOW = 0.75;
// A plant's strength scale on its side away from and toward its source (lp_plant): low enough
// away that a crown's far side falls to the room's shade even when its trunk stands in the pool, and
// above 1 toward it so the near side of a crown at a pool's middle strength takes the lit step. The
// source's assumed height above the plant's foot (meters; the field holds no height); the range the
// plant's value moves the paint over; its steps' edges against the floor's.
const vec2 LP_CROWN_TURN = vec2(0.2, 1.2);
const float LP_CROWN_SRC_Y = 1.5;
const vec2 LP_CROWN_VALUE = vec2(0.65, 1.05);
const float LP_CROWN_SOFT = 2.8;
// The span of a form's turn to its source (cosine) over which LP_CROWN_TURN is taken: wide, so the
// lit side and the far side meet in one broad soft turn across the crown.
const vec2 LP_CROWN_FACING = vec2(-0.7, 0.7);
// How far a form above the source turns down toward it: the drop per meter above it, and its most.
// Seen from above, a crown lit mostly from below shows only its middle step.
const vec2 LP_CROWN_DROP = vec2(0.15, 0.45);
// How far toward its source a plant reads the field (meters, about a crown's radius): the side of
// the plant nearest the light, which a crown overhanging a pool from outside it still reaches.
const float LP_PLANT_REACH = 1.5;
// The share of a plant's own chroma its paint keeps before pool-own-hue takes its hue: the night
// palettes paint foliage a deep blue, and at its full chroma a forest outside every pool read royal
// blue, louder than the room's indigo.
const float LP_PLANT_CHROMA = 0.4;
// A crown's value under its leaves and on its top: outside every pool a canopy read as one flat
// blue cut-out; a lighter top over a darker underside gives it a form in the dark.
const vec2 LP_CROWN_UP = vec2(0.7, 1.3);
// A rock plane's value (against LP_REF_V) on its sides and on its top.
const vec2 LP_ROCK_VALUE = vec2(0.8, 1.45);
// A token's contact shadow on the ground (painter_ground_body, PoolTokenShadows): an ellipse on its
// collision box, turned with its body, full inside x and gone by y in units of the box's half
// extents, and its tone in shade against the shadow's violet. Its centre moves LP_TOK_LEAN of the
// footprint radius (the box's smaller half extent) away from the brightest source: a quarter of
// the larger extent pulled Venusaur's shadow off the front feet nearest the hearth. Full inside 0.55
// and gone by 1.15 left the torch Venusaur's contact at luma 53 on a floor of 65, too faint; 0.8 and
// 1.6 hold it at 33.
const vec3 LP_TOK_CONTACT = vec3(0.8, 1.6, 0.6);
const float LP_TOK_LEAN = 0.15;
// The contact ellipse's scale for a small footprint: x below a footprint radius of y meters, full
// size above z. Eevee's box (half extents 0.24 by 0.26 m) is wider than its body; at x its contact
// is gone by 0.29 m from its centre, about 1.5 times the figure's width across.
const vec3 LP_TOK_SMALL = vec3(0.7, 0.3, 0.8);
// A token's cast shadow, from the contact's outer edge on: its half width in footprint radii at its
// root and at its tip; and over its length (0 at the contact's edge, 1 at its tip) where it comes
// in (x to y, overlapping the contact's falloff so the two join) and where it starts fading out (z,
// gone at the tip).
const vec2 LP_TOK_CAST_WIDTH = vec2(1.0, 0.75);
const vec3 LP_TOK_CAST_FADE = vec3(-0.3, 0.0, 0.3);
// How far both token shadows take the floor toward the violet, by the floor's own linear luminance:
// all the way below x, LP_TOK_DEPTH.z of the way above y. In a bright pool a full step made a small
// token's shadow the darkest mark in the pool (luma 72 on a floor of 130), a hole, not a shadow.
const vec3 LP_TOK_DEPTH = vec3(0.06, 0.2, 0.5);
// Both token shadows' violet: the room's shade tone moved this far toward the hue of the pool's own
// outer ring (lp_mid_of, a dusky rose-violet under a flame) at the shade's luminance, so a shadow
// reads as the pool's cool side and not as flat indigo.
const float LP_TOK_VIOLET = 0.6;
// Water (painter_water.gdshader, lp_water): the water keeps its own colours and the room's light is
// ADDED to it, as a reflection is, never multiplied in (blue water times an orange light is olive
// mud). Its body: its own colours a little cool (LP_WATER_SHADE), never darker than LP_WATER_FLOOR
// (linear luminance, so the deep middle never reads as a hole), lifted in value only (its hue kept)
// up to LP_WATER_LIFT times in a pool, whose steps' edges are LP_WATER_SOFT times the floor's.
const vec3 LP_WATER_SHADE = vec3(0.9, 0.95, 1.1);
const float LP_WATER_FLOOR = 0.045;
const float LP_WATER_LIFT = 1.5;
const float LP_WATER_SOFT = 2.0;
// The pool's warm light added in the water's own highlight shapes: its light strokes and a few broad
// soft sheen strokes drawn out toward the viewer (LP_WATER_SHEEN: across and along the view, cycles
// per meter, and the share of the light they take), at LP_WATER_ADD of a gold between the pool's lit
// and core colours.
const vec3 LP_WATER_SHEEN = vec3(2.2, 0.3, 0.8);
const float LP_WATER_ADD = 0.9;
// The nearest source's reflection: where the pool is brightest, its light drawn out on the water
// toward the viewer as one long tongue (the strongest of six reads up to LP_STREAK.x meters along the
// view, the farthest at LP_STREAK.y of its strength), at LP_STREAK.z of the pool's core colour. It
// comes in over pool strengths LP_STREAK_IN (only the bright heart of a pool reflects) and over water
// depths (meters) LP_STREAK_INSET, so it keeps clear of the shore; LP_STREAK_RIPPLE: how far (meters)
// its slow waves move it across the view, and their speed. LP_STREAK_DASH: its dashes' cycles per meter
// across and along the view, and the share it keeps between them.
const vec3 LP_STREAK = vec3(1.5, 0.6, 0.75);
const vec2 LP_STREAK_IN = vec2(0.25, 0.95);
const vec3 LP_STREAK_DASH = vec3(1.4, 4.5, 0.15);
const vec2 LP_STREAK_INSET = vec2(0.08, 0.35);
const vec2 LP_STREAK_RIPPLE = vec2(0.05, 1.2);
// The water depth (meters) past which it is opaque.
const float LP_WATER_OPAQUE = 0.05;

float lp_luma(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

vec3 lp_lin(vec3 c) {
	return pow(max(c, vec3(0.0)), vec3(2.2));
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
// channel 1), a its strength and, with `turn`, the face's turn to its
// source. vec4(0) with no pools or outside every pool.
vec4 lp_read_form(vec3 wp, vec3 n, bool turn) {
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
	return vec4(c, clamp(s, 0.0, 1.0));
}

// The pool at a surface (lp_read_form) as the ground, a prop or water reads it: by the field in
// front of the face, no turn.
vec4 lp_read(vec3 wp, vec3 n) {
	return lp_read_form(wp, n, false);
}

// The pool at a rock's plane or a token's face (lp_read_form): turned to the source, so a rock's
// facets read as planes and a token has a lit and a far side.
vec4 lp_read_turned(vec3 wp, vec3 n) {
	return lp_read_form(wp, n, true);
}

// The pool on a wall's face at world `wp` with world normal `n`, `h` meters above the wall's foot.
// The foot reads the field just in front of the face (LP_WALL_ARCH.x), where the floor beside it
// reads it, so a wall band's foot meets the floor band. Higher up the read moves along the wall
// away from the source (by the square of the height) and loses strength, so every band closes
// toward the top as an arch, never a vertical edge. A face that leans up reads as lp_read does.
vec4 lp_wall_read(vec3 wp, vec3 n, float h) {
	vec3 nn = normalize(n);
	float side = length(nn.xz);
	if (light_pool_on <= 0.0 || side < 0.5) {
		return lp_read(wp, n);
	}
	vec2 dir = nn.xz / side;
	vec2 along = vec2(-dir.y, dir.x);
	vec2 foot = wp.xz + dir * LP_WALL_ARCH.x;
	// The field's slope along the wall (strength per meter), positive toward the source's side, over
	// LP_WALL_GRAD_M either way.
	float ga = (lp_fetch(foot + along * LP_WALL_GRAD_M).a - lp_fetch(foot - along * LP_WALL_GRAD_M).a) / (2.0 * LP_WALL_GRAD_M);
	float away = -clamp(ga / 0.03, -1.0, 1.0);
	vec4 f = lp_fetch_smooth(foot + along * away * h * h * LP_WALL_ARCH.y);
	float s = f.a - h * LP_WALL_ARCH.z * smoothstep(0.0, 0.1, f.a);
	if (s <= 0.002) {
		return vec4(0.0);
	}
	return vec4(f.rgb / max(max(f.r, max(f.g, f.b)), 1e-4), clamp(s, 0.0, 1.0));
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
// masonry reads as a few soft value steps inside a pool as a flagstone does on the floor. The pool
// is read as an arch up the face (lp_wall_read; `h` meters above the wall's foot), its steps'
// edges LP_WALL_SOFT times the floor's.
vec3 lp_wall(vec3 key, float course, vec3 wp, vec3 n, float h) {
	if (light_pool_on <= 0.0) {
		return key;
	}
	vec4 lp = lp_wall_read(wp, n, h);
	return lp_room_w(lp, key * LP_WALL_LIFT, LP_WALL_SOFT) * clamp(course, LP_COURSE.x, LP_COURSE.y);
}

// What a painted surface shows: `key` (its colour from the key light) with no pools, else the
// room's paint (lp_room) for its own lit tone `own`; the key gives nothing under pools.
vec3 lp_paint(vec3 key, vec4 lp, vec3 own) {
	return light_pool_on > 0.0 ? lp_room(lp, own) : key;
}

// The map direction from `xz` toward the nearest pool's source: up the field's gradient, unit, fading
// to zero where the field is flat (outside every pool, or at a source's heart).
vec2 lp_source_dir(vec2 xz) {
	float c0 = lp_fetch(xz).a;
	vec2 g = vec2(lp_fetch(xz + vec2(LP_GRAD_M, 0.0)).a - c0, lp_fetch(xz + vec2(0.0, LP_GRAD_M)).a - c0);
	float gl = length(g);
	return g / max(gl, 1e-4) * smoothstep(0.005, 0.03, gl);
}

// The pool at a plant (a tree's crown and limbs, a bush) whose foot stands at map `base`, read once
// for the whole plant and never where each leaf lies: rgb the pool's colour (largest channel 1), a
// its strength on the plant's side nearest the source (LP_PLANT_REACH toward it, or at the foot if
// that is stronger). `dir` is the map direction toward the source, unit, zero where the field is
// flat: the field's slope across LP_PLANT_REACH either side of the foot, so a plant whose foot stands
// just outside a pool still finds the pool its crown overhangs, and a fire's lobes do not turn it.
// vec4(0) outside every pool.
vec4 lp_plant_pool(vec2 base, out vec2 dir) {
	dir = vec2(0.0);
	if (light_pool_on <= 0.0) {
		return vec4(0.0);
	}
	float r = LP_PLANT_REACH;
	vec2 g = vec2(
		lp_fetch_smooth(base + vec2(r, 0.0)).a - lp_fetch_smooth(base - vec2(r, 0.0)).a,
		lp_fetch_smooth(base + vec2(0.0, r)).a - lp_fetch_smooth(base - vec2(0.0, r)).a
	);
	float gl = length(g);
	dir = g / max(gl, 1e-4) * smoothstep(0.01, 0.06, gl);
	vec4 own = lp_fetch_smooth(base);
	vec4 near = lp_fetch_smooth(base + dir * r);
	vec4 f = near.a > own.a ? near : own;
	if (f.a <= 0.002) {
		return vec4(0.0);
	}
	return vec4(f.rgb / max(max(f.r, max(f.g, f.b)), 1e-4), clamp(f.a, 0.0, 1.0));
}

// A plant's pool at a point `wp` of its form with form normal `n` (world), the plant's foot at world
// `base`: the plant's pool (lp_plant_pool) with its strength scaled by how the form turns to the
// source (LP_CROWN_TURN over LP_CROWN_FACING). The source is up the field's slope and LP_CROWN_SRC_Y
// meters above the foot, the field holding no height; a point above it turns down toward it by
// LP_CROWN_DROP. `n` is a form's normal (a crown mass's, a clump's, a limb's), never a leaf's, so a
// crown splits into one or two lit masses toward the source and a far side in the room's shade.
vec4 lp_plant(vec3 base, vec3 wp, vec3 n) {
	vec2 dir;
	vec4 pool = lp_plant_pool(base.xz, dir);
	if (pool.a <= 0.0) {
		return vec4(0.0);
	}
	float dy = clamp((base.y + LP_CROWN_SRC_Y - wp.y) * LP_CROWN_DROP.x, -LP_CROWN_DROP.y, 0.5);
	vec3 to_src = normalize(vec3(dir.x, dy, dir.y) + vec3(0.0, 1e-3, 0.0));
	float facing = dot(normalize(n), to_src);
	float turn = mix(LP_CROWN_TURN.x, LP_CROWN_TURN.y, smoothstep(LP_CROWN_FACING.x, LP_CROWN_FACING.y, facing));
	return vec4(pool.rgb, clamp(pool.a * turn, 0.0, 1.0));
}

// The room's paint on a plant under pools: the palette's steps at pool `lp` (lp_plant's), as the
// floor takes them, on its own colour `own` (linear; pool-own-hue keeps its share of the hue in the
// shade and middle steps), `up` the form normal's height (-1 its underside, 1 its top). The plant's
// value moves the paint only a little (LP_CROWN_VALUE): a leaf green is far darker than stone, and
// by its value the whole crown sat in the shade step's floor as muddy taupe. A lighter top over a
// darker underside (LP_CROWN_UP) gives a crown a form in the dark. Its steps are LP_CROWN_SOFT times
// the floor's, so a canopy shows broad soft masses. Linear.
vec3 lp_plant_paint(vec4 lp, vec3 own, float up) {
	float ys = smoothstep(-0.6, 0.6, up) * 2.0 - 1.0;
	float l = lp_luma(own);
	float v = mix(LP_CROWN_VALUE.x, LP_CROWN_VALUE.y, smoothstep(0.0, 0.2, l));
	v *= mix(LP_CROWN_UP.x, LP_CROWN_UP.y, ys * 0.5 + 0.5);
	vec3 hue = mix(vec3(l), own, LP_PLANT_CHROMA);
	return lp_room_w(lp, lp_unit(hue) * LP_REF_V * v, LP_CROWN_SOFT);
}

// A rock's plane at world `wp` with plane normal `plane` and own lit colour `own` (linear) under
// pools: the palette's steps at the pool turned to its source (lp_read_turned), so a facet toward
// the source is lit, one across it the middle and one away the shade. Its value is the plane's,
// not the stone's (LP_ROCK_VALUE: sides, then tops), so a rock outside every pool still shows a
// lighter top over darker sides and never reads as a hole.
vec3 lp_rock(vec3 wp, vec3 plane, vec3 own) {
	vec4 lp = lp_read_turned(wp, plane);
	// A plane that faces up reads the field LP_FRONT_M toward the source as well, and takes the
	// stronger: read where it stands, a boulder's top at a pool's edge fell into the shade step while
	// its sides took the middle, and the top read as a hole.
	float top = smoothstep(0.45, 0.8, plane.y);
	if (top > 0.0 && light_pool_on > 0.0) {
		vec4 f = lp_fetch_smooth(wp.xz + lp_source_dir(wp.xz) * LP_FRONT_M);
		float st = f.a * LP_FACE.y * top;
		if (st > lp.a) {
			lp = vec4(f.rgb / max(max(f.r, max(f.g, f.b)), 1e-4), clamp(st, 0.0, 1.0));
		}
	}
	float v = mix(LP_ROCK_VALUE.x, LP_ROCK_VALUE.y, smoothstep(0.45, 0.8, plane.y));
	return lp_room_w(lp, lp_unit(own) * LP_REF_V * v, 1.0);
}

// Smooth value noise at `q` (one unit a cell), 0 to 1.
float lp_vnoise(vec2 q) {
	vec2 i = floor(q);
	vec2 f = fract(q);
	f = f * f * (3.0 - 2.0 * f);
	vec2 k = vec2(127.1, 311.7);
	float a = fract(sin(dot(i, k)) * 43758.5453);
	float b = fract(sin(dot(i + vec2(1.0, 0.0), k)) * 43758.5453);
	float c = fract(sin(dot(i + vec2(0.0, 1.0), k)) * 43758.5453);
	float d = fract(sin(dot(i + vec2(1.0, 1.0), k)) * 43758.5453);
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// Water at world `xz` under pool `lp` (lp_read's), its own linear colour `own` and its light strokes'
// share `strokes`, seen along the map direction `view` (unit, away from the camera), at `t` seconds:
// `body`, the water's colour (linear), and `add`, the light laid on it (linear). The body is
// its own colour, cool, held above LP_WATER_FLOOR and lifted in value in a pool. On it the pool's
// warm gold is added in the water's highlight shapes (its light strokes and sheen strokes drawn out
// toward the viewer), and the nearest source's reflection as one tongue of the pool's bright heart
// drawn out toward the viewer (LP_STREAK), its core colour, rippling gently.
// `inset` (0 to 1) keeps the streak and sheen off the shore. A painted reflection: never a ring, never
// a darkening.
void lp_water(vec2 xz, vec4 lp, vec3 own, float strokes, vec2 view, float t, float inset, out vec3 body, out vec3 add) {
	vec3 b = lp_bands_w(lp.a, LP_WATER_SOFT);
	vec3 c = own * LP_WATER_SHADE;
	c *= max(1.0, LP_WATER_FLOOR / max(lp_luma(c), 1e-4));
	body = c * mix(1.0, LP_WATER_LIFT, b.x);
	vec3 tint = lp.rgb / max(max(lp.r, max(lp.g, lp.b)), 1e-4);
	vec2 across = vec2(-view.y, view.x);
	vec2 sq = vec2(dot(xz, across) * LP_WATER_SHEEN.x, dot(xz, view) * LP_WATER_SHEEN.y + t * 0.04);
	float sheen = smoothstep(0.6, 0.82, lp_vnoise(sq + vec2(17.0, 3.0))) * LP_WATER_SHEEN.z * inset;
	vec3 gold = lp_lin(mix(lp_lit_of(tint), lp_core_of(tint), 0.6));
	add = gold * b.x * max(sheen, strokes) * LP_WATER_ADD;
	float wob = LP_STREAK_RIPPLE.x * sin(dot(xz, view) * 4.0 - t * LP_STREAK_RIPPLE.y);
	vec2 q = xz + across * wob;
	float best = 0.0;
	for (int k = 0; k < 6; k++) {
		float f = float(k) / 5.0;
		best = max(best, lp_fetch_smooth(q + view * LP_STREAK.x * f).a * mix(1.0, LP_STREAK.y, f));
	}
	// Broken into soft dashes across the view (the water's ripples catching the light), never one slab.
	float dash = lp_vnoise(vec2(dot(xz, across) * LP_STREAK_DASH.x, dot(xz, view) * LP_STREAK_DASH.y + t * 0.3));
	float streak = smoothstep(LP_STREAK_IN.x, LP_STREAK_IN.y, best) * inset * mix(LP_STREAK_DASH.z, 1.0, smoothstep(0.3, 0.7, dash));
	add += lp_lin(lp_core_of(tint)) * streak * LP_STREAK.z;
}
#endif
