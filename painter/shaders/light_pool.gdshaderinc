// The light pools as paint (docs/systems/painter.md "Light pools").
//
// LightPoolField (utils/light/light_pool_field.gd) rasters every placed light source into one map-wide
// field, bound as shader globals: light_pool_tex (rgb the pools' colour, largest channel 1; a the
// pool strength), light_pool_rect (xy the field's first corner in map XZ, zw one over its size in
// meters) and light_pool_on (0: no source, or the board is not Painted). Every painted light() and
// TokenToon read it here.
//
// The model. A pool is painted, not lit: inside it a surface steps from the colour the key gave it
// to the pool's middle tone, then its lit tone, then a small core near the source, each step a soft
// edge on the pool's strength (LP_STEP, LP_SOFT) that slow warped waves make wander. The
// steps are a painter's ramp built from the pool's colour and the key's hue, not the surface's own
// tones darkened or lightened: the middle is the key's hue mixed toward the pool's colour squared
// (indigo to violet-rose under a warm light, never brown), the lit step is the pool's colour taken
// more saturated (orange), the core about the pool's own colour (gold). Each step has a value of its
// own (LP_L, about three times the one before: the key's #2c2c5a, #74487a, #dc8432, #f4b44c in
// sRGB under a warm torch), held a ratio above the key (LP_OVER) so a pool reads as more light than
// the key around it on a moonlit night too. The surface shows through in two ways: its lit tone's
// value scales the ramp a little (LP_REF_L, LP_DETAIL: a joint line stays darker than its stone),
// and a share of its own hue at the step's value (LP_OWN: a green leaf stays green-gold).
// The field is read by hand, four texels eased by a smoothstep (lp_blend), so a step's outline is
// smooth at every zoom however coarse the field's texels are.
// Form: a side face reads the field LP_FRONT_M in front of itself, and its strength is scaled by
// how it faces the pool's source (the field's gradient points at it): a face toward the source
// takes the lit step, a face across it the middle, a face away the key (LP_FACE). An upward face
// reads the field where it stands.
// Water takes no steps: a faint sheen of the middle tone and small sparse glints of the core's
// gold toward the source (lp_glints), never a patch. A crown takes only a soft warm lift (lp_glow).
//
// Cost: with light_pool_on 0 one uniform branch; with pools, four texel fetches on an upward face,
// sixteen more on a face that leans (its read ahead and its gradient), and eight sines inside a
// pool.

#ifndef LIGHT_POOL_INC
#define LIGHT_POOL_INC

global uniform sampler2D light_pool_tex : filter_linear, repeat_disable;
global uniform vec4 light_pool_rect;
global uniform float light_pool_on;

// The strength at which each step begins (shade to middle, middle to lit, lit to core) and the
// half-width of its soft edge.
const vec3 LP_STEP = vec3(0.12, 0.42, 0.78);
// The middle-to-lit edge is the narrowest: a wide blend of the rose and the orange reads salmon.
const vec3 LP_SOFT = vec3(0.05, 0.035, 0.06);
// How far the wander moves a step's edge (in strength), and its two scales (1/m).
const float LP_WANDER = 0.09;
const vec2 LP_WANDER_F = vec2(0.9, 2.7);
// Each step's luminance (linear) on a surface of the reference value: the middle, lit and core
// steps of the warm torch's ramp (#74487a, #dc8432, #f6b864).
const vec3 LP_L = vec3(0.09, 0.30, 0.52);
// How much brighter the lit step grows from its outer edge to the core's, so a pool's lit step
// reads as light falling off, not a flat coat of orange.
const float LP_LIT_GROW = 0.3;
// Each step's least luminance as a ratio of the key's under it.
const vec3 LP_OVER = vec3(1.3, 1.8, 2.4);
// How far the middle's hue moves from the pool's colour squared toward the key's hue.
const float LP_ROSE = 0.62;
// How far the middle's hue is greyed: at full chroma it reads as a magenta line along a wall's
// foot, where a brighter key holds it high.
const float LP_MID_GREY = 0.25;
// The lit step's and the core's saturation, as powers of the pool's linear colour (above 1 more
// saturated than the pool's colour).
const float LP_LIT_SAT = 1.25;
const float LP_CORE_SAT = 1.1;
// The surface's lit-tone luminance at which the ramp takes its own values, how strongly the
// surface's value scales it (a power) and the bounds of that scale: a wider scale prints a paved
// floor's stones into the pool as blocks.
const float LP_REF_L = 0.06;
const float LP_DETAIL = 0.3;
const vec2 LP_DETAIL_RANGE = vec2(0.88, 1.12);
// The share of the surface's own hue in each step: more turns a pale flagstone's orange to tan.
const float LP_OWN = 0.05;
// The largest channel a step may reach: a step past it is scaled down whole, so a bright core
// keeps its gold instead of clipping toward cream.
const float LP_MOST = 0.95;
// How far in front of itself a side face reads the field (meters), the step it takes to find the
// field's gradient (meters), and the strength scale of a side face facing away from and toward
// its source.
const float LP_FRONT_M = 1.0;
const float LP_GRAD_M = 0.5;
const vec2 LP_FACE = vec2(0.1, 0.85);
// How much warm lift a crown takes at the pool's core.
const float LP_GLOW = 0.55;

float lp_luma(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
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

// The pool at a surface at world `wp` with world normal `n`: rgb the pools' colour (linear,
// largest channel 1), a its strength with the edge's wander and the face's turn to its source.
// vec4(0) with no pools.
vec4 lp_read(vec3 wp, vec3 n) {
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
	if (side > 0.2) {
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
	float w = lp_wander(wp.xz);
	s = clamp(s + (w - 0.5) * 2.0 * LP_WANDER * smoothstep(0.0, 0.1, s), 0.0, 1.0);
	return vec4(pow(c, vec3(2.2)), s);
}

// `c` re-hued toward `tint` at its own luminance, by `k`.
vec3 lp_warm(vec3 c, vec3 tint, float k) {
	vec3 t = tint * lp_luma(c) / max(lp_luma(tint), 1e-4);
	return mix(c, t, k);
}

// `c` at luminance 1 (hue and saturation kept).
vec3 lp_unit(vec3 c) {
	return c / max(lp_luma(c), 1e-4);
}

// The ramp's hues (luminance 1) for a pool of colour `t` (linear, largest 1) over a key `key`:
// the middle (toward the key's hue: violet-rose under a warm light on indigo), the lit step
// (more saturated) and the core (paler).
vec3 lp_mid_hue(vec3 t, vec3 key) {
	vec3 kh = key / max(max(key.r, max(key.g, key.b)), 1e-4);
	vec3 h = mix(t * t, kh, LP_ROSE);
	return lp_unit(mix(h, vec3(lp_luma(h)), LP_MID_GREY));
}

vec3 lp_lit_hue(vec3 t) {
	return lp_unit(pow(t, vec3(LP_LIT_SAT)));
}

vec3 lp_core_hue(vec3 t) {
	return lp_unit(pow(t, vec3(LP_CORE_SAT)));
}

// One step of the ramp: `hue` (luminance 1) at luminance `l` (at least `least`), with LP_OWN of
// the surface tone `own`'s hue, half desaturated, at that value; never past LP_MOST in a channel.
vec3 lp_tone(vec3 hue, float l, float least, vec3 own) {
	float v = max(l, least);
	vec3 o = lp_unit(mix(own, vec3(lp_luma(own)), 0.5));
	vec3 c = mix(hue * v, o * v, LP_OWN);
	return c / max(1.0, max(c.r, max(c.g, c.b)) / LP_MOST);
}

// The pool's step weights (x middle, y lit, z core) at strength `s`: TokenToon's bands.
vec3 lp_bands(float s) {
	return smoothstep(LP_STEP - LP_SOFT, LP_STEP + LP_SOFT, vec3(s));
}

// The pool's three steps over a surface whose key gave it `key`, with its own middle and lit tones
// (all linear). `lp` is lp_read()'s.
vec3 lp_paint(vec3 key, vec4 lp, vec3 mid, vec3 lit) {
	if (lp.a <= 0.0) {
		return key;
	}
	float s = lp.a;
	vec3 t = lp.rgb;
	float kl = lp_luma(key);
	vec3 b = lp_bands(s);
	float d = clamp(pow(max(lp_luma(lit), 1e-4) / LP_REF_L, LP_DETAIL), LP_DETAIL_RANGE.x, LP_DETAIL_RANGE.y);
	vec3 m = lp_tone(lp_mid_hue(t, key), LP_L.x * d, kl * LP_OVER.x, mid);
	vec3 l = lp_tone(lp_lit_hue(t), LP_L.y * d, kl * LP_OVER.y, lit);
	// Inside the lit step the light still grows a little toward the source.
	l *= 1.0 + LP_LIT_GROW * smoothstep(LP_STEP.y, LP_STEP.z, s);
	vec3 core = lp_tone(lp_core_hue(t), LP_L.z * d, kl * LP_OVER.z, lit);
	vec3 c = mix(key, m, b.x);
	c = mix(c, l, b.y);
	c = mix(c, core, b.z);
	// A key already brighter than the steps (a sunlit face by day) keeps its value, only warmed.
	return lp_luma(c) < kl ? lp_warm(key, t, 0.3 * b.y) : c;
}

// A soft warm lift for a crown over a pool: no steps, so a canopy never shows the pool's rings as
// blotches; it brightens toward the lit step's hue as the pool strengthens.
vec3 lp_glow(vec3 key, vec4 lp) {
	if (lp.a <= 0.0) {
		return key;
	}
	float g = smoothstep(LP_STEP.x, LP_STEP.z + 0.2, lp.a) * LP_GLOW;
	vec3 warm = lp_warm(key, lp_lit_hue(lp.rgb), 0.6) * 1.8;
	return mix(key, warm, g);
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
