shader_type spatial;
// The persistent fire's smoke in the PALL look (card look-smoke; FireFieldSmoke.Look.PALL, a debug
// setting until the owner picks): a painted cloud bank over a fire, fed by a column of smoke out of
// its tallest flame, worked out per pixel from a feeder and a handful of round lobes instead of read
// from the smoke book. A few bold, soft-edged, opaque masses with a lit side, a cool shaded side and
// a belly the fire lights, rather than a translucent lobed column.
//
// Per instance (FireFieldSmoke.instance_buffer): the origin is the source (inside the tallest
// flame) and the basis's diagonal its unit; custom data is (phase, seed, life, kind). A bank (kind
// 1) draws its feeder, a tapered column `feed` tall bending a little down the wind at its top, with
// bulges climbing it every FEED_S seconds, and `lobes` lobes: each one point of the bank's loop
// (its age runs 0..1 in `life` seconds, the lobes spread evenly over it), born at the feeder's top,
// it climbs `rise` (eased by rise_ease) and drifts `run` and the wind's lean down the wind (eased by
// drift_ease), swaying across it, swelling from SWELL of its radius and shrinking away at the end of
// its life; each new lobe draws a new size. A feeder (kind 2) is another fire folded into the bank:
// it draws only its column, from its own flame up and over to the bank's belly, an offset (metres)
// the basis carries in its otherwise empty column 1 x and z and column 2 y. The vertex shader works
// every point out once per instance in true 3D and sizes the quad to their bounds; the fragment
// shader joins them into one silhouette with a smooth union (no darker seams where parts overlap),
// breaks its edge with a slow wobble and tones it from the union's normals.
//
// The clock is held at `hold_fps` (drawings a second, as the flames hold theirs) unless 0. Until
// FireFieldSmoke binds the smoke book `frames` is 0 and every quad collapses, so the fire's effects
// arrive together whichever look is in force.
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;

#include "res://shaders/wind_global.gdshaderinc"

global uniform vec4 foliage_sun;
global uniform vec3 figure_ambient;
uniform int frames = 0;
uniform vec2 lean_dir = vec2(1.0, 0.0);
uniform float lean = 0.45;
uniform int lobes = 6;
// The feeder's height to the bank's belly and its radius at the foot and the top (units).
uniform float feed = 1.6;
uniform vec2 feed_width = vec2(0.14, 0.3);
uniform float rise = 0.5;
uniform float run = 1.4;
uniform float rise_ease = 0.6;
uniform float drift_ease = 1.1;
uniform vec2 radius = vec2(0.3, 0.62);
uniform float sway = 0.25;
uniform float hold_fps = 10.0;
// Opacity (night, day), and how far up a lobe's life the fire lights its belly.
uniform vec2 opacity = vec2(0.95, 0.97);
uniform float belly = 0.35;
// The union's blend and the soft edge, in each part's own radius.
uniform float blend = 0.3;
uniform float edge = 0.18;

const int MAX_LOBES = 6;
// Each lobe's own size and its seeded offset up and across (in its radius), so the union's outline
// is a run of uneven caps rather than a straight tangent along the path.
const vec2 SIZE_VARY = vec2(0.6, 1.4);
const float JITTER = 0.35;
// How dark the creases between joined parts and the lobes' undersides go (toward the shaded tone);
// and at night how far the fire lights every belly.
const float CREASE = 0.3;
const vec2 UNDERSIDE = vec2(-0.6, 0.2);
const float NIGHT_BELLY = 0.8;
const float FADE_IN = 0.06;
const vec2 FADE_OUT = vec2(0.86, 1.0);
// A lobe shrinks to SHRINK_TO of its size over the end of its life, rather than turning glassy.
const vec2 SHRINK = vec2(0.6, 1.0);
const float SHRINK_TO = 0.3;
const float SWELL = 0.5;
const float GROW_EASE = 0.6;
const float BREAK = 0.07;
const float PAD = 1.4;
// The feeder: the seconds a bulge takes to climb it, how many are on it at once and how much they
// swell it; how far its top bends down the wind (of its height times the lean), its knee's height
// (share of the top's) and how far over the knee already is (share of the top's offset).
const float FEED_S = 2.5;
const float FEED_BULGES = 1.6;
const float FEED_SWELL = 0.25;
const float FEED_BEND = 0.3;
const vec2 FEED_KNEE = vec2(0.6, 0.15);
// The feeder's age along it, for its tone: the fire lights all of it.
const float FEED_AGE = 0.15;
const vec2 NIGHT_GATE = vec2(0.1, 0.35);
const vec2 DUSK_KEY = vec2(0.06, 0.3);
// A wide terminator: each lobe turns from lit to shade over a soft painted gradient, not a hard
// band (round 2a's narrow one striped a bank of overlapping lobes).
const vec2 TERMINATOR = vec2(-0.3, 0.35);
const vec3 DAY_LIT = vec3(0.9, 0.86, 0.79);
const vec3 DAY_SHADE = vec3(0.46, 0.48, 0.64);
const vec3 DAY_WARM = vec3(0.92, 0.62, 0.42);
const float DAY_WARMTH = 0.35;
const vec3 NIGHT_LIT = vec3(0.11, 0.12, 0.22);
const vec3 NIGHT_SHADE = vec3(0.035, 0.04, 0.09);
const vec3 NIGHT_WARM = vec3(0.6, 0.22, 0.03);
const vec3 DUSK_LIT = vec3(0.3, 0.27, 0.54);
const vec3 DUSK_SHADE = vec3(0.12, 0.1, 0.24);
const vec3 GLOW = vec3(0.5, 0.14, 0.0);
const float DAY_GLOW = 0.2;
const float EDGE_LIT = 0.25;
// WindDrift's smoke constants, as in fire_smoke_book.gdshader.
const float SMOKE_LEAN_CALM = 0.45;
const float SMOKE_LEAN_STORM = 0.95;
const float SMOKE_GUST = 0.5;
const float SMOKE_GUST_REST = 0.4;
const float SMOKE_LEAN_MAX = 1.25;

// Each lobe: its centre on screen from the source (view units), its radius, and its age and
// opacity packed as floor(age * 63) + opacity * 0.99.
varying flat vec4 v_l0;
varying flat vec4 v_l1;
varying flat vec4 v_l2;
varying flat vec4 v_l3;
varying flat vec4 v_l4;
varying flat vec4 v_l5;
// The feeder: its knee and top on screen from the source, then its radius at the foot and the top,
// the bulges' phase and the site's seed.
varying flat vec4 v_f;
varying flat vec4 v_fr;
// The point on screen from the source (view units).
varying vec2 v_s;

void vertex() {
	float unit = length(MODEL_MATRIX[0].xyz);
	vec3 born = MODEL_MATRIX[3].xyz;
	bool bank = INSTANCE_CUSTOM.w < 1.5;
	float time = hold_fps > 0.0 ? floor(TIME * hold_fps) / hold_fps : TIME;
	float clock = time / max(INSTANCE_CUSTOM.z, 1.0) + INSTANCE_CUSTOM.x;
	// The wind's lean, as the book's column takes it (WindDrift.smoke_lean).
	float motion = wind_motion();
	float gust = motion > 0.0 ? wind_global_gust(born.xz) : SMOKE_GUST_REST;
	float base = mix(SMOKE_LEAN_CALM, SMOKE_LEAN_STORM, wind_strength01());
	float wind_lean = min(base * (1.0 + SMOKE_GUST * wind_gust.x * (gust - SMOKE_GUST_REST)), SMOKE_LEAN_MAX);
	vec2 mixed = mix(lean_dir, wind_dir.xy, motion);
	vec2 dir = dot(mixed, mixed) > 1e-6 ? normalize(mixed) : wind_dir.xy;
	float bend = mix(lean, wind_lean, motion);
	vec3 down = vec3(dir.x, 0.0, dir.y);
	vec3 across = vec3(-dir.y, 0.0, dir.x);
	mat3 view = mat3(VIEW_MATRIX);
	vec3 src = (VIEW_MATRIX * vec4(born, 1.0)).xyz;
	vec3 up_view = view * vec3(0.0, 1.0, 0.0);
	float up_len = max(length(up_view.xy), 0.2);
	vec2 up_screen = length(up_view.xy) > 1e-4 ? normalize(up_view.xy) : vec2(0.0, 1.0);
	vec2 right = vec2(up_screen.y, -up_screen.x);
	// The feeder: up to the bank's belly (its own: `feed` straight up; a folded fire's: the
	// basis's offset), the top bent down the wind, the knee mostly straight up.
	vec3 to_belly = vec3(MODEL_MATRIX[1].x, MODEL_MATRIX[2].y, MODEL_MATRIX[1].z);
	vec3 top_at = bank ? vec3(0.0, feed * unit, 0.0) : to_belly;
	top_at += down * bend * feed * FEED_BEND * unit;
	vec3 knee_at = vec3(top_at.x * FEED_KNEE.y, top_at.y * FEED_KNEE.x, top_at.z * FEED_KNEE.y);
	vec2 knee = (view * knee_at).xy;
	vec2 top = (view * top_at).xy;
	float r_top = feed_width.y * unit * (1.0 + FEED_SWELL);
	vec2 lo = vec2(1e5);
	vec2 hi = vec2(-1e5);
	vec2 points[3] = vec2[3](vec2(0.0), knee, top);
	for (int j = 0; j < 3; j++) {
		vec2 q = vec2(dot(points[j], right), dot(points[j], up_screen) / up_len);
		vec2 ext = vec2(r_top, r_top / up_len) * PAD;
		lo = min(lo, q - ext);
		hi = max(hi, q + ext);
	}
	int count = clamp(lobes, 1, MAX_LOBES);
	vec4 l[MAX_LOBES];
	for (int i = 0; i < MAX_LOBES; i++) {
		float cycle = clock + float(i) / float(count);
		float age = fract(cycle);
		float seed = fract(INSTANCE_CUSTOM.y * 13.7 + float(i) * 0.618034 + floor(cycle) * 0.381966);
		float h = rise * pow(age, rise_ease);
		float d = run * (0.6 + bend) * pow(age, drift_ease);
		float alpha = smoothstep(0.0, FADE_IN, age) * (1.0 - smoothstep(FADE_OUT.x, FADE_OUT.y, age));
		alpha = bank && i < count ? alpha : 0.0;
		float r = mix(radius.x, radius.y, pow(age, GROW_EASE)) * mix(SWELL, 1.0, smoothstep(0.0, 0.25, age));
		r *= mix(SIZE_VARY.x, SIZE_VARY.y, seed) * mix(1.0, SHRINK_TO, smoothstep(SHRINK.x, SHRINK.y, age));
		float seed2 = fract(seed * 7.13 + 0.37);
		float side = (sway * sin(6.2832 * (age * 0.9 + seed)) + JITTER * (seed2 - 0.5)) * r;
		float up = JITTER * (fract(seed2 * 5.71 + 0.11) - 0.5) * r * smoothstep(0.05, 0.3, age);
		vec3 at = top_at + (vec3(0.0, h + up, 0.0) + down * d + across * side) * unit;
		vec2 s = (view * at).xy;
		r *= unit;
		l[i] = vec4(s, r, floor(age * 63.0) + clamp(alpha, 0.0, 1.0) * 0.99);
		if (alpha > 0.0) {
			// Bounds in the quad's own frame: across the screen, and up the world's up axis.
			vec2 q = vec2(dot(s, right), dot(s, up_screen) / up_len);
			vec2 ext = vec2(r, r / up_len) * PAD;
			lo = min(lo, q - ext);
			hi = max(hi, q + ext);
		}
	}
	v_l0 = l[0];
	v_l1 = l[1];
	v_l2 = l[2];
	v_l3 = l[3];
	v_l4 = l[4];
	v_l5 = l[5];
	v_f = vec4(knee, top);
	v_fr = vec4(feed_width * unit, fract(time / FEED_S + INSTANCE_CUSTOM.y * 3.1), INSTANCE_CUSTOM.y);
	vec2 local = VERTEX.xy + 0.5;
	vec2 q = mix(lo, hi, local);
	vec3 placed = src + vec3(right, 0.0) * q.x + up_view * q.y;
	v_s = placed.xy - src.xy;
	// No book bound yet: every corner on one point, so nothing is drawn.
	VERTEX = frames > 0 ? placed : vec3(0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

// Joins one part (its distance di, normal ni, opacity alpha, age age, radius r) into the union so far
// (distance d, normal n, opacity a, age t, radius lr, crease c) with a smooth minimum of blend k,
// carrying the rest across the blend; the crease is where two parts meet inside the silhouette.
void join_part(float di, vec3 ni, float alpha, float age, float r, float k, inout float d, inout vec3 n, inout float a, inout float t, inout float lr, inout float c) {
	float h = clamp(0.5 + 0.5 * (di - d) / k, 0.0, 1.0);
	c = max(c * h, 4.0 * h * (1.0 - h) * min(alpha, a));
	d = mix(di, d, h) - k * h * (1.0 - h);
	n = mix(ni, n, h);
	a = mix(alpha, a, h);
	t = mix(age, t, h);
	lr = mix(r, lr, h);
}

void join_lobe(vec4 l, vec2 s, inout float d, inout vec3 n, inout float a, inout float t, inout float lr, inout float c) {
	float alpha = fract(l.w) / 0.99;
	if (alpha <= 0.0) {
		return;
	}
	float r = max(l.z, 1e-4);
	vec2 q = (s - l.xy) / r;
	vec3 ni = vec3(q, sqrt(max(0.0, 1.0 - dot(q, q))));
	join_part((length(q) - 1.0) * r, ni, alpha, floor(l.w) / 63.0, r, max(blend, 0.01) * r, d, n, a, t, lr, c);
}

// One straight run of the feeder, from `a` to `b`, `from` to `to` of the way up it.
void join_feed(vec2 a, vec2 b, float from, float to, vec2 s, inout float d, inout vec3 n, inout float a_, inout float t, inout float lr, inout float c) {
	vec2 ab = b - a;
	float h = clamp(dot(s - a, ab) / max(dot(ab, ab), 1e-8), 0.0, 1.0);
	float along = mix(from, to, h);
	float bulge = 0.5 + 0.5 * sin(6.2832 * (along * FEED_BULGES - v_fr.z));
	float r = max(mix(v_fr.x, v_fr.y, along) * (1.0 + FEED_SWELL * bulge), 1e-4);
	vec2 q = (s - (a + ab * h)) / r;
	vec3 ni = vec3(q, sqrt(max(0.0, 1.0 - dot(q, q))));
	join_part((length(q) - 1.0) * r, ni, 1.0, along * FEED_AGE, r, max(blend, 0.01) * r, d, n, a_, t, lr, c);
}

void fragment() {
	float d = 1e3;
	vec3 n = vec3(0.0, 0.0, 1.0);
	float a = 0.0;
	float t = 0.0;
	float lr = v_fr.y;
	float c = 0.0;
	vec2 s = v_s;
	float knee_share = FEED_KNEE.x;
	join_feed(vec2(0.0), v_f.xy, 0.0, knee_share, s, d, n, a, t, lr, c);
	join_feed(v_f.xy, v_f.zw, knee_share, 1.0, s, d, n, a, t, lr, c);
	join_lobe(v_l0, s, d, n, a, t, lr, c);
	join_lobe(v_l1, s, d, n, a, t, lr, c);
	join_lobe(v_l2, s, d, n, a, t, lr, c);
	join_lobe(v_l3, s, d, n, a, t, lr, c);
	join_lobe(v_l4, s, d, n, a, t, lr, c);
	join_lobe(v_l5, s, d, n, a, t, lr, c);
	// A slow break-up of the edge, in the parts' own size, so the silhouette is never a clean circle.
	vec2 b = s / max(lr, 1e-3);
	float tm = TIME * 0.35 + v_fr.w * 6.2832;
	d += BREAK * lr * (sin(b.x * 2.3 + tm) * sin(b.y * 1.9 - tm * 0.8) + 0.5 * sin((b.x + b.y) * 4.1 - tm * 1.3));
	float cover = 1.0 - smoothstep(-edge * lr, edge * lr * 0.4, d);
	if (cover * a <= 0.002) {
		discard;
	}
	vec3 view_n = normalize(vec3(n.xy, max(n.z, 0.0)) + vec3(0.0, 0.0, 1e-3));
	vec3 world_n = mat3(INV_VIEW_MATRIX) * view_n;
	float night = 1.0 - smoothstep(NIGHT_GATE.x, NIGHT_GATE.y, foliage_sun.w);
	float dusk = smoothstep(DUSK_KEY.x, DUSK_KEY.y, dot(figure_ambient, vec3(0.2126, 0.7152, 0.0722)));
	vec3 key = normalize(vec3(foliage_sun.x, 0.35, foliage_sun.z) + vec3(0.0, 1e-3, 0.0));
	float lit = smoothstep(TERMINATOR.x, TERMINATOR.y, dot(world_n, key));
	// Lit caps, shaded bellies and creases: the painted billow's three values.
	lit = min(lit, smoothstep(UNDERSIDE.x, UNDERSIDE.y, world_n.y)) * (1.0 - CREASE * c);
	float below = smoothstep(-0.25, 0.6, -world_n.y);
	float fire = 1.0 - smoothstep(0.0, max(belly, 1e-3), t);
	float warm = fire * mix(0.35, 1.0, below);
	vec3 day = mix(mix(DAY_SHADE, DAY_LIT, lit), DAY_WARM, warm * DAY_WARMTH);
	vec3 night_lit = mix(NIGHT_LIT, DUSK_LIT, dusk);
	vec3 dark = mix(mix(NIGHT_SHADE, DUSK_SHADE, dusk), night_lit, lit);
	dark = mix(dark, NIGHT_WARM, max(warm, below * NIGHT_BELLY * (1.0 - t * 0.6)));
	vec3 tone = mix(day, dark, night);
	tone += EDGE_LIT * pow(1.0 - view_n.z, 3.0) * lit * mix(DAY_LIT, night_lit, night);
	float alpha = clamp(cover * a * mix(opacity.y, opacity.x, night), 0.0, 1.0);
	float glow = fire * below * mix(DAY_GLOW, 1.0, night) * alpha;
	ALBEDO = tone * alpha + GLOW * glow;
	ALPHA = alpha;
}
