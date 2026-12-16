// The light pools as paint (docs/systems/painter.md "Light pools").
//
// LightPoolField (utils/light/light_pool_field.gd) rasters every placed light source into one map-wide
// field, bound as shader globals: light_pool_tex (rgb the pools' colour, largest channel 1; a the
// pool strength), light_pool_rect (xy the field's first corner in map XZ, zw one over its size in
// meters) and light_pool_on (0: no source, or the board is not Painted). Every painted light() and
// TokenToon read it here.
//
// The model. A pool is painted, not lit: inside it a surface steps from the colour the key gave it
// to its own middle tone, then its lit tone, then a small bright core near the source, each step a
// soft edge on the pool's strength (LP_STEP, LP_SOFT) that a slow two-scale noise makes wander. Each
// step is the surface's own tone warmed toward the pool's colour (a re-hue at the tone's value, so
// a violet stone's lit face turns warm, not grey) and held a ratio above the key's colour (LP_OVER),
// so a pool always reads as more light than the key around it: on the dim key of an enclosed place
// and on a moonlit night alike. The lit step and the core also have a least value (LP_LIT_L,
// LP_CORE_L), so a pool on the darkest palette still reads as light.
// An upward face reads the field where it stands; a side face reads it LP_FRONT_M in front of
// itself, so a wall's face turned into a torch's room catches the light and its back does not.
// Water takes no steps: a faint warm sheen and small sparse glints (lp_glints), never a patch.
//
// Cost: with light_pool_on 0 one uniform branch; with pools, one or two fetches and two value
// noises a pixel.

#ifndef LIGHT_POOL_INC
#define LIGHT_POOL_INC

global uniform sampler2D light_pool_tex : filter_linear, repeat_disable;
global uniform vec4 light_pool_rect;
global uniform float light_pool_on;

// The strength at which each step begins (shade to middle, middle to lit, lit to core) and the
// half-width of its soft edge.
const vec3 LP_STEP = vec3(0.12, 0.42, 0.80);
const vec3 LP_SOFT = vec3(0.05, 0.08, 0.06);
// How far the noise moves a step's edge (in strength), and the noise's two scales (1/m).
const float LP_WANDER = 0.09;
const vec2 LP_WANDER_F = vec2(0.9, 2.7);
// How saturated the pool's colour is taken (0 white, 1 the source's colour in linear), and how much
// of it the middle, lit and core steps take.
const float LP_TINT = 0.85;
const vec3 LP_WARM = vec3(0.45, 0.85, 0.6);
// Each step's least value as a ratio of the key's colour under it.
const vec3 LP_OVER = vec3(1.2, 1.45, 1.8);
// The lit step's and the core's least luminance, and the most any step is raised to (linear):
// raised further, a warm lit step reads as cream and then white.
const float LP_LIT_L = 0.16;
const float LP_CORE_L = 0.34;
const float LP_MOST_L = 0.42;
// How far in front of itself a side face reads the field (meters).
const float LP_FRONT_M = 1.0;

float lp_luma(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

float lp_hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float lp_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(lp_hash(i), lp_hash(i + vec2(1.0, 0.0)), u.x),
		mix(lp_hash(i + vec2(0.0, 1.0)), lp_hash(i + vec2(1.0, 1.0)), u.x),
		u.y);
}

vec4 lp_fetch(vec2 xz) {
	vec2 uv = (xz - light_pool_rect.xy) * light_pool_rect.zw;
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		return vec4(0.0);
	}
	return textureLod(light_pool_tex, uv, 0.0);
}

// The pool at a surface at world `wp` with world normal `n`: rgb its colour (linear, largest
// channel 1), a its strength with the edge's wander. vec4(0) with no pools.
vec4 lp_read(vec3 wp, vec3 n) {
	if (light_pool_on <= 0.0) {
		return vec4(0.0);
	}
	vec3 nn = normalize(n);
	float up = smoothstep(0.3, 0.8, nn.y);
	vec4 own = lp_fetch(wp.xz);
	vec4 ahead = own;
	float side = length(nn.xz);
	if (up < 1.0 && side > 0.01) {
		ahead = lp_fetch(wp.xz + nn.xz / side * LP_FRONT_M);
	}
	float s = mix(ahead.a, own.a, up);
	if (s <= 0.0) {
		return vec4(0.0);
	}
	vec3 c = own.rgb * own.a * up + ahead.rgb * ahead.a * (1.0 - up);
	c /= max(max(c.r, max(c.g, c.b)), 1e-4);
	float w = lp_noise(wp.xz * LP_WANDER_F.x) * 0.65 + lp_noise(wp.xz * LP_WANDER_F.y + 7.3) * 0.35;
	s = clamp(s + (w - 0.5) * 2.0 * LP_WANDER * smoothstep(0.0, 0.1, s), 0.0, 1.0);
	// Linear, and LP_TINT of the way from white: a saturated orange in linear is near pure red.
	return vec4(mix(vec3(1.0), pow(c, vec3(2.2)), LP_TINT), s);
}

// `c` re-hued toward `tint` at its own luminance, by `k`.
vec3 lp_warm(vec3 c, vec3 tint, float k) {
	vec3 t = tint * lp_luma(c) / max(lp_luma(tint), 1e-4);
	return mix(c, t, k);
}

// `c` raised (hue kept, at most six times) to a luminance of at least `least`, never past
// LP_MOST_L by the raise.
vec3 lp_least(vec3 c, float least) {
	float l = max(lp_luma(c), 1e-4);
	return c * clamp(min(least, LP_MOST_L) / l, 1.0, 6.0);
}

// The pool's three steps over a surface whose key gave it `key`, with its own middle and lit tones
// (all linear). `lp` is lp_read()'s.
vec3 lp_paint(vec3 key, vec4 lp, vec3 mid, vec3 lit) {
	if (lp.a <= 0.0) {
		return key;
	}
	float s = lp.a;
	vec3 tint = lp.rgb;
	float kl = lp_luma(key);
	vec3 b = smoothstep(LP_STEP - LP_SOFT, LP_STEP + LP_SOFT, vec3(s));
	vec3 m = lp_least(lp_warm(mid, tint, LP_WARM.x), kl * LP_OVER.x);
	vec3 l = lp_least(lp_warm(lit, tint, LP_WARM.y), max(LP_LIT_L, kl * LP_OVER.y));
	// Inside the lit step the light still grows a little toward the source.
	l *= 1.0 + 0.2 * smoothstep(LP_STEP.y, LP_STEP.z, s);
	vec3 pale = mix(lit, vec3(lp_luma(lit)), 0.5);
	vec3 core = lp_least(lp_warm(pale, tint, LP_WARM.z), max(LP_CORE_L, kl * LP_OVER.z));
	vec3 c = mix(key, m, b.x);
	c = mix(c, l, b.y);
	c = mix(c, core, b.z);
	// A key already brighter than the steps (a sunlit face by day) keeps its value, only warmed.
	return lp_luma(c) < kl ? lp_warm(key, tint, 0.3 * b.y) : c;
}

// The pool's step weights (x middle, y lit, z core) at strength `s`: TokenToon's bands.
vec3 lp_bands(float s) {
	return smoothstep(LP_STEP - LP_SOFT, LP_STEP + LP_SOFT, vec3(s));
}

// Glints of a pool on water at world `xz` (0 to 1): small bright marks in a 0.5 m lattice, a few
// at the pool's rim and more toward its source, each a short dash along x that slowly swells and
// fades on its own phase (`t` seconds). Antialiased by the pixel's footprint.
float lp_glints(vec2 xz, float s, float t) {
	if (s <= 0.0) {
		return 0.0;
	}
	vec2 p = xz * 2.0;
	vec2 i = floor(p);
	vec2 f = fract(p);
	float h = lp_hash(i);
	float present = step(h, 0.06 + 0.3 * s);
	vec2 at = vec2(lp_hash(i + 17.0), lp_hash(i + 31.0)) * 0.6 + 0.2;
	float r = length((f - at) * vec2(0.45, 1.6));
	float swell = 0.5 + 0.5 * sin(t * 1.3 + h * 60.0);
	float rad = mix(0.08, 0.16, swell);
	float aa = max(fwidth(r), 1e-4);
	return (1.0 - smoothstep(rad - aa, rad + aa, r)) * present * smoothstep(0.1, 0.3, s);
}
#endif
