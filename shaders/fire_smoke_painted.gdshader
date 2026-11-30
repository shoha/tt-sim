shader_type spatial;
// The persistent fire's smoke in the painted looks (card look-smoke; FireFieldSmoke.Look BILLOWS
// and PALL, a debug setting until the owner picks), worked out per pixel from a handful of round
// lobes instead of read from the smoke book: a few bold, soft-edged masses with a lit side, a cool
// shaded side and a belly the fire lights, rather than a translucent lobed column.
//
// Per instance (FireFieldSmoke.instance_buffer): the origin is the source and the basis's scale
// its unit; custom data is (phase, seed, life, 1). Each of `lobes` lobes is one point of the
// site's loop (its age runs 0..1 in `life` seconds, the lobes spread evenly over it): born `lift`
// over the source, it climbs `rise` (eased by rise_ease, so a pall climbs fast and then levels),
// drifts `run` plus the wind's lean down the wind (eased by drift_ease), sways across it, swells
// from SWELL of its radius and fades in and out at the ends of its life. The vertex shader works
// every lobe out once per instance, in true 3D (so a lean toward or away from the camera
// foreshortens as it should), and sizes the quad to their bounds; the fragment shader joins them
// into one silhouette with a smooth union (no darker seams where lobes overlap), breaks its edge
// with a slow wobble and tones it from the union's sphere normals.
//
// The clock is held at `hold_fps` (drawings a second, as the flames hold theirs) unless 0. Until
// FireFieldSmoke binds the smoke book `frames` is 0 and every quad collapses, so the fire's
// effects arrive together whichever look is in force.
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;

#include "res://shaders/wind_global.gdshaderinc"

global uniform vec4 foliage_sun;
global uniform vec3 figure_ambient;
uniform int frames = 0;
uniform vec2 lean_dir = vec2(1.0, 0.0);
uniform float lean = 0.45;
uniform int lobes = 6;
uniform float lift = 0.0;
uniform float rise = 3.0;
uniform float run = 0.2;
uniform float rise_ease = 0.75;
uniform float drift_ease = 1.5;
uniform vec2 radius = vec2(0.38, 1.0);
uniform float sway = 0.2;
uniform float hold_fps = 12.0;
// Opacity (night, day), and how far up a lobe's life the fire lights its belly.
uniform vec2 opacity = vec2(0.95, 0.9);
uniform float belly = 0.45;
// The union's blend and the soft edge, in the lobes' mean radius: a small blend keeps each lobe's
// round cap in the silhouette and its own lit side (billows); a wide one melts them into one sack.
uniform float blend = 0.3;
uniform float edge = 0.06;

const int MAX_LOBES = 8;
// Each lobe's own size and its seeded offset up and across (in its radius), so the union's
// outline is a run of uneven caps rather than a straight tangent along the path.
const vec2 SIZE_VARY = vec2(0.7, 1.3);
const float JITTER = 0.35;
// How dark the creases between joined lobes and the lobes' undersides go (toward the shaded tone),
// the painted separation between billows; and at night how far the fire lights every belly.
const float CREASE = 0.55;
const vec2 UNDERSIDE = vec2(-0.35, 0.15);
const float NIGHT_BELLY = 0.6;
const float FADE_IN = 0.12;
const float FADE_OUT = 0.6;
const float SWELL = 0.45;
const float GROW_EASE = 0.6;
const float BREAK = 0.08;
const float PAD = 1.35;
const vec2 NIGHT_GATE = vec2(0.1, 0.35);
const vec2 DUSK_KEY = vec2(0.06, 0.3);
const vec2 TERMINATOR = vec2(-0.05, 0.12);
const vec3 DAY_LIT = vec3(0.88, 0.84, 0.77);
const vec3 DAY_SHADE = vec3(0.4, 0.43, 0.6);
const vec3 DAY_WARM = vec3(0.92, 0.58, 0.38);
const vec3 NIGHT_LIT = vec3(0.11, 0.12, 0.22);
const vec3 NIGHT_SHADE = vec3(0.035, 0.04, 0.09);
const vec3 NIGHT_WARM = vec3(0.7, 0.2, 0.07);
const vec3 DUSK_LIT = vec3(0.24, 0.22, 0.4);
const vec3 DUSK_SHADE = vec3(0.07, 0.06, 0.15);
const vec3 GLOW = vec3(0.5, 0.12, 0.0);
const float DAY_GLOW = 0.25;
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
varying flat vec4 v_l6;
varying flat vec4 v_l7;
// The lobes' mean radius (view units) and the site's seed.
varying flat vec2 v_r;
// The point on screen from the source (view units).
varying vec2 v_s;

void vertex() {
	float unit = length(MODEL_MATRIX[0].xyz);
	vec3 born = MODEL_MATRIX[3].xyz;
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
	vec3 src = (VIEW_MATRIX * vec4(born, 1.0)).xyz;
	vec3 up_view = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	float up_len = max(length(up_view.xy), 0.2);
	vec2 up_screen = length(up_view.xy) > 1e-4 ? normalize(up_view.xy) : vec2(0.0, 1.0);
	vec2 right = vec2(up_screen.y, -up_screen.x);
	int count = clamp(lobes, 1, MAX_LOBES);
	vec4 l[MAX_LOBES];
	vec2 lo = vec2(1e5);
	vec2 hi = vec2(-1e5);
	float r_sum = 0.0;
	float shown = 0.0;
	for (int i = 0; i < MAX_LOBES; i++) {
		float age = fract(clock + float(i) / float(count));
		float seed = fract(INSTANCE_CUSTOM.y * 13.7 + float(i) * 0.618034);
		float h = lift + rise * pow(age, rise_ease);
		float d = (run + bend * rise) * pow(age, drift_ease);
		float alpha = smoothstep(0.0, FADE_IN, age) * (1.0 - smoothstep(FADE_OUT, 1.0, age));
		alpha = i < count ? alpha : 0.0;
		float r = mix(radius.x, radius.y, pow(age, GROW_EASE)) * mix(SWELL, 1.0, smoothstep(0.0, 0.3, age));
		r *= mix(SIZE_VARY.x, SIZE_VARY.y, seed) * mix(0.75, 1.0, alpha);
		float seed2 = fract(seed * 7.13 + 0.37);
		float side = (sway * sin(6.2832 * (age * 0.9 + seed)) + JITTER * (seed2 - 0.5)) * r;
		float up = JITTER * (fract(seed2 * 5.71 + 0.11) - 0.5) * r * smoothstep(0.05, 0.3, age);
		vec3 at = born + (vec3(0.0, h + up, 0.0) + down * d + across * side) * unit;
		vec2 s = (VIEW_MATRIX * vec4(at, 1.0)).xy - src.xy;
		r *= unit;
		l[i] = vec4(s, r, floor(age * 63.0) + clamp(alpha, 0.0, 1.0) * 0.99);
		if (alpha > 0.0) {
			// Bounds in the quad's own frame: across the screen, and up the world's up axis.
			vec2 q = vec2(dot(s, right), dot(s, up_screen) / up_len);
			vec2 ext = vec2(r, r / up_len) * PAD;
			lo = min(lo, q - ext);
			hi = max(hi, q + ext);
			r_sum += r;
			shown += 1.0;
		}
	}
	v_l0 = l[0];
	v_l1 = l[1];
	v_l2 = l[2];
	v_l3 = l[3];
	v_l4 = l[4];
	v_l5 = l[5];
	v_l6 = l[6];
	v_l7 = l[7];
	v_r = vec2(r_sum / max(shown, 1.0), INSTANCE_CUSTOM.y);
	vec2 local = VERTEX.xy + 0.5;
	vec2 q = mix(lo, hi, local);
	vec3 placed = src + vec3(right, 0.0) * q.x + up_view * q.y;
	v_s = placed.xy - src.xy;
	// No book bound yet, or no lobe showing: every corner on one point, so nothing is drawn.
	VERTEX = frames > 0 && shown > 0.0 ? placed : vec3(0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

// Joins lobe `l` into the union so far (distance d, normal n, opacity a, age t, crease c) with a
// smooth minimum of blend k, carrying the normal, opacity and age across the blend; the crease is
// where two lobes meet inside the silhouette (both near, the blend at its middle).
void join(vec4 l, vec2 s, float k, inout float d, inout vec3 n, inout float a, inout float t, inout float c) {
	float alpha = fract(l.w) / 0.99;
	if (alpha <= 0.0) {
		return;
	}
	float r = max(l.z, 1e-4);
	vec2 q = (s - l.xy) / r;
	float di = (length(q) - 1.0) * r;
	vec3 ni = vec3(q, sqrt(max(0.0, 1.0 - dot(q, q))));
	float h = clamp(0.5 + 0.5 * (di - d) / k, 0.0, 1.0);
	c = max(c * h, 4.0 * h * (1.0 - h) * min(alpha, a));
	d = mix(di, d, h) - k * h * (1.0 - h);
	n = mix(ni, n, h);
	a = mix(alpha, a, h);
	t = mix(floor(l.w) / 63.0, t, h);
}

void fragment() {
	float rm = max(v_r.x, 1e-3);
	float k = max(blend, 0.01) * rm;
	float d = 1e3;
	vec3 n = vec3(0.0, 0.0, 1.0);
	float a = 0.0;
	float t = 0.0;
	float c = 0.0;
	join(v_l0, v_s, k, d, n, a, t, c);
	join(v_l1, v_s, k, d, n, a, t, c);
	join(v_l2, v_s, k, d, n, a, t, c);
	join(v_l3, v_s, k, d, n, a, t, c);
	join(v_l4, v_s, k, d, n, a, t, c);
	join(v_l5, v_s, k, d, n, a, t, c);
	join(v_l6, v_s, k, d, n, a, t, c);
	join(v_l7, v_s, k, d, n, a, t, c);
	// A slow break-up of the edge, in the lobes' own size, so the silhouette is never a clean circle.
	vec2 b = v_s / rm;
	float tm = TIME * 0.35 + v_r.y * 6.2832;
	d += BREAK * rm * (sin(b.x * 2.3 + tm) * sin(b.y * 1.9 - tm * 0.8) + 0.5 * sin((b.x + b.y) * 4.1 - tm * 1.3));
	float cover = 1.0 - smoothstep(-edge * rm, edge * rm * 0.4, d);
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
	vec3 day = mix(mix(DAY_SHADE, DAY_LIT, lit), DAY_WARM, warm * 0.55);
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
