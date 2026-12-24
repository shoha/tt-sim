shader_type spatial;
// The persistent fire's smoke (FireFieldSmoke places the columns and binds the book; design:
// docs/plans/2026-10-11-fire-features/design.md section 4 "Smoke"), drawn from the smoke book
// (FireSmokeBook, assets/fire/fire_smoke_book.res, baked once offline by
// tools/fire_sim/fire_smoke_book_bake.gdshader) instead of working the plume's lobes out per
// pixel. The book holds a closed loop of held frames of the upright plume per seed: its signed
// distance, a fake normal and a tone multiplier, not colors. The tones: luminous white with lilac
// shade by day, and by night each lobe a lavender top over an underside the fire lights. A realm's
// mood repaints the day smoke's two sides (fire_smoke_lit, fire_smoke_shade).
//
// Per pixel: two fetches, the column's frame and the next, cross-faded (the frames hold
// distances and normals, so the fade morphs the lobes up the column rather than dissolving
// them), read through a swell (rows of lobes drawn larger or smaller, the swell climbing with
// them), a narrower foot (so a column born inside a flame comes out of the tongue) and, in the
// lower third, each side lobe drawn wider and the waist between it and the next narrower (so the
// column there reads as lobes, not a smooth twisted rope); then the tone from the fake normal,
// the sun and the ambient (figure_ambient keying, the night gate), the opacity profile up the
// column and the amber glow at its foot. No depth read: the column is depth tested and its base
// fades by height, but nothing melts it softly into a canopy in front.
//
// Per instance (FireFieldSmoke.instance_buffer): the origin is the column's source and the
// basis's scale its unit; custom data is (phase, seed, life, 1): the loop's offset, the seed's
// pick and the seconds a lobe takes to climb the column. The quad is the book's upright frame
// (`domain`, in units), split into rows (FireLook's shared mesh) and leaned by moving each row
// down the wind. Until FireFieldSmoke binds the book, `frames` is 0 and every quad collapses:
// nothing draws.
//
// The wind (wind.md phase f): the column leans down the global wind (wind_global.gdshaderinc),
// by WindDrift.smoke_lean of its speed and of the gust field at the column's source, so a front
// passing leans it over and the lull after it stands it back up (the fronts take seconds; the
// column never wobbles). With the motion scale at 0 it leans as it did before the wind, down
// lean_dir (the map's own wind) by `lean`; between, the two blend.
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;

#include "res://shaders/wind_global.gdshaderinc"
#include "res://painter/shaders/painter_air.gdshaderinc"

global uniform vec4 foliage_sun;
global uniform vec3 figure_ambient;
// The mood's smoke (PainterFireTint): rgb a LINEAR tone, a the share of it the day smoke's lit
// and shade sides take over DAY_LIT and DAY_SHADE. 0 (every mood but a realm's, and Classic)
// draws the shader's own tones.
global uniform vec4 fire_smoke_lit;
global uniform vec4 fire_smoke_shade;
global uniform vec4 weather_surface;
uniform sampler2D depth_texture : hint_depth_texture, filter_linear;
uniform sampler2DArray smoke_book : filter_linear, repeat_disable;
uniform int frames = 0;
uniform int seeds = 2;
uniform vec2 lean_dir = vec2(1.0, 0.0);
uniform float rise = 3.4;
uniform float lean = 0.45;
uniform vec2 width = vec2(0.3, 0.64);
// The book's frame in the column's units (half width, foot, top; FireSmokeBook.DOMAIN).
uniform vec3 domain = vec3(1.8, -0.45, 4.15);

const float LOOP_ROWS = 6.0;
const float ROWS = 5.0;
const vec2 NIGHT_GATE = vec2(0.1, 0.35);
const vec2 DUSK_KEY = vec2(0.06, 0.3);
// The least share of the lean shown across the screen, whichever way the wind blows against the
// view (0.6 once pushed a column sideways even when the wind blew away from the camera).
const float LEAN_SCREEN = 0.2;
const float LEAN_EASE = 1.5;
const float SIDE_SOFT = 0.15;
const float WIDEN_EASE = 0.75;
const float BASE_PAD = 0.45;
const float EDGE_SOFT = 0.3;
const float EDGE_OUT = 0.3;
const vec3 GLOW = vec3(0.7, 0.14, 0.0);
const vec2 GLOW_FROM = vec2(-0.05, 0.4);
const vec2 GLOW_TO = vec2(0.18, 0.55);
const float GLOW_BELOW = 0.6;
const float DAY_GLOW = 0.3;
const vec3 CROWN_LIT_NIGHT = vec3(0.28, 0.26, 0.43);
const vec3 CROWN_SHADE_NIGHT = vec3(0.15, 0.13, 0.25);
const vec3 CROWN_LIT_DUSK = vec3(0.26, 0.38, 0.66);
const vec3 CROWN_SHADE_DUSK = vec3(0.15, 0.2, 0.36);
const vec2 TO_ROSE = vec2(0.15, 0.42);
const vec2 TO_CROWN = vec2(0.55, 0.85);
// By day: white lobes with lilac-blue shade, a little of the fire's warmth near the foot.
const vec3 DAY_LIT = vec3(0.86, 0.81, 0.76);
const vec3 DAY_SHADE = vec3(0.44, 0.47, 0.62);
const vec3 DAY_FOOT = vec3(0.36, 0.18, 0.06);
const vec2 TERMINATOR = vec2(-0.2, 0.35);
// The foot's opacity (opaque, so the column comes out of the flame rather than over it), where
// the column turns wholly dense, and the opacity (night, day).
const float FOOT_OPACITY = 0.9;
const vec2 TO_DENSE = vec2(-0.25, 0.45);
const vec2 OPACITY = vec2(0.97, 0.98);
const vec2 CROWN_FADE = vec2(0.82, 1.15);
const float EDGE_THIN = 0.25;
const vec2 SD_RANGE = vec2(-0.5, 1.0);
const vec2 TONE_RANGE = vec2(0.75, 1.15);
// The book's rows (as the bake lays them: ROWS rows up `rise`, the first ROW_FROM up; its left
// lobes centered half a row after its right ones) and the two periods (rows) of the size swell,
// out of step so no two neighboring rows repeat.
const float ROW_FROM = 1.0;
const vec2 VARY_ROWS = vec2(2.3, 3.7);
// How much the rows of lobes swell and shrink against each other, from where (units up), and how
// much narrower the foot is drawn than the book's, up to FOOT_PINCH_TO.
const float VARY = 0.13;
const vec2 VARY_FROM = vec2(0.1, 0.7);
const float FOOT_PINCH = 1.45;
const vec2 FOOT_PINCH_TO = vec2(-0.25, 0.6);
// The lower third's lobes: each side lobe drawn LOBE_SWELL wider at its center and the waist
// after it as much narrower, from about one lobe above the flame (LOBE_FROM) and gone by
// LOBE_TO (units up), where the swell above takes over. Kept gentle: the outline moves while the
// baked shading does not, so 0.22 cut the edge into small sharp folds (crumpled paper).
const float LOBE_SWELL = 0.12;
const vec2 LOBE_FROM = vec2(0.15, 0.4);
const vec2 LOBE_TO = vec2(1.2, 2.0);
// At night: a lavender top per lobe (the crown's at the end) over an underside the fire lights;
// how far up the fire still lights the undersides (share of the rise), the least it does at the
// crown, how far round a lobe the underside reaches (its normal's downward share), and the foot
// that glows wholly.
const vec3 NIGHT_UNDER = vec3(0.46, 0.16, 0.02);
const vec3 NIGHT_TOP = vec3(0.28, 0.24, 0.42);
const vec3 NIGHT_TOP_SHADE = vec3(0.15, 0.13, 0.25);
const vec2 UNDER_REACH = vec2(0.3, 0.95);
const float UNDER_CROWN = 0.4;
const vec2 UNDER_SIDE = vec2(-0.25, 0.35);
const vec2 UNDER_FOOT = vec2(0.02, 0.16);
// WindDrift's smoke constants (test_wind_drift.gd keeps them equal).
const float SMOKE_LEAN_CALM = 0.45;
const float SMOKE_LEAN_STORM = 0.95;
const float SMOKE_GUST = 0.5;
const float SMOKE_GUST_REST = 0.4;
const float SMOKE_LEAN_MAX = 1.25;

// (frame a, frame b, their blend, the rows climbed so far) as layers.
varying flat vec4 v_frames;
varying flat vec2 v_up;
// The book's own scroll at this moment (rows; the bake's `scroll`), so the lower third's lobe
// swell sits on the baked lobes.
varying flat float v_scroll;
// The book's UV, and the point in the column's frame (units; x across the upright column).
varying vec2 v_uv;
varying vec2 v_p;
varying vec3 v_world;

float half_at(float y) {
	return mix(width.x, width.y, pow(clamp(y / rise, 0.0, 1.0), WIDEN_EASE));
}

void vertex() {
	float unit = length(MODEL_MATRIX[0].xyz);
	vec3 born = MODEL_MATRIX[3].xyz;
	float clock = TIME / max(INSTANCE_CUSTOM.z, 1.0) + INSTANCE_CUSTOM.x;
	vec3 up_view = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	vec2 up_screen = length(up_view.xy) > 1e-4 ? normalize(up_view.xy) : vec2(0.0, 1.0);
	vec2 right = vec2(up_screen.y, -up_screen.x);
	// The wind's lean (WindDrift.smoke_lean, smoke_dir_at and smoke_lean_at).
	float motion = wind_motion();
	float gust = motion > 0.0 ? wind_global_gust(born.xz) : SMOKE_GUST_REST;
	float base = mix(SMOKE_LEAN_CALM, SMOKE_LEAN_STORM, wind_strength01());
	float wind_lean = min(base * (1.0 + SMOKE_GUST * wind_gust.x * (gust - SMOKE_GUST_REST)), SMOKE_LEAN_MAX);
	vec2 mixed = mix(lean_dir, wind_dir.xy, motion);
	vec2 dir = dot(mixed, mixed) > 1e-6 ? normalize(mixed) : wind_dir.xy;
	vec3 lean_view = (VIEW_MATRIX * vec4(dir.x, 0.0, dir.y, 0.0)).xyz;
	float across = dot(lean_view.xy, right);
	// A soft sign, so a wind veering through the view axis swings the column over rather than
	// flipping it from one side to the other.
	float side = clamp(across / SIDE_SOFT, -1.0, 1.0);
	float lean_x = side * max(abs(across), LEAN_SCREEN) * mix(lean, wind_lean, motion) * rise;
	// The column's frame: which seed's loop, which frame of it.
	int count = max(frames, 1);
	int k = int(fract(INSTANCE_CUSTOM.y * 7.31) * float(seeds));
	float at = fract(clock / (LOOP_ROWS / ROWS)) * float(count);
	float a = floor(at);
	float b = mod(a + 1.0, float(count));
	v_frames = vec4(float(k * count) + a, float(k * count) + b, at - a, clock * ROWS + INSTANCE_CUSTOM.y * 5.0);
	// The bake's scroll for seed k at this point of the loop (its clock times ROWS plus the seed's
	// offset), between the two frames shown.
	v_scroll = at / float(count) * LOOP_ROWS + fract(float(k) * 0.618034 + 0.31) * 17.0;
	v_up = up_screen;
	vec2 local = VERTEX.xy + 0.5;
	vec2 p = vec2(mix(-domain.x, domain.x, local.x), mix(domain.y, domain.z, local.y));
	v_p = p;
	v_uv = vec2(local.x, 1.0 - local.y);
	float lean_at = lean_x * pow(clamp(p.y / rise, 0.0, 1.0), LEAN_EASE);
	vec3 axis_x = vec3(right, 0.0) * unit;
	vec3 axis_y = up_view * unit;
	vec3 placed = (VIEW_MATRIX * vec4(born, 1.0)).xyz + axis_x * (p.x + lean_at) + axis_y * p.y;
	v_world = (INV_VIEW_MATRIX * vec4(placed, 1.0)).xyz;
	// No book bound yet: every corner on one point, so nothing is drawn.
	VERTEX = frames > 0 ? placed : vec3(0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	vec2 p = v_p;
	// The swell: the book read lower or higher by a wave in the lobes' own rows (row_of in the
	// bake), so a row where the wave climbs is drawn magnified and its lobes wider too; the rows
	// climbed (v_frames.w) carry the wave up with the lobes.
	float y = max(p.y, 0.0);
	float rows_up = log(1.0 + rise / ROW_FROM);
	float row = log(1.0 + y / ROW_FROM) / rows_up * ROWS;
	float u = row - v_frames.w;
	float spacing = (ROW_FROM + y) * rows_up / ROWS;
	vec2 w = 6.2832 / VARY_ROWS;
	float wave = 0.6 * sin(u * w.x) + 0.4 * sin(u * w.y + 1.7);
	float slope = 0.6 * w.x * cos(u * w.x) + 0.4 * w.y * cos(u * w.y + 1.7);
	float body = VARY * smoothstep(VARY_FROM.x, VARY_FROM.y, p.y);
	float magnify = 1.0 / max(1.0 - body * slope, 0.35);
	float pinch = mix(FOOT_PINCH, 1.0, smoothstep(FOOT_PINCH_TO.x, FOOT_PINCH_TO.y, p.y));
	// The lower third's lobes: the bake centers its right lobes on whole rows of its scroll and its
	// left ones half a row on, so each side swells at its own lobes and narrows at the waists.
	float lobe_at = row - v_scroll - (p.x < 0.0 ? 0.5 : 0.0);
	float lower = smoothstep(LOBE_FROM.x, LOBE_FROM.y, p.y) * (1.0 - smoothstep(LOBE_TO.x, LOBE_TO.y, p.y));
	float lobes = 1.0 + LOBE_SWELL * lower * cos(6.2832 * lobe_at);
	vec2 q = vec2(p.x * pinch / (magnify * lobes), p.y - body * spacing * wave);
	vec2 uv = vec2((q.x + domain.x) / (2.0 * domain.x), 1.0 - (q.y - domain.y) / (domain.z - domain.y));
	vec4 s = texture(smoke_book, vec3(uv, v_frames.x));
	if (v_frames.z > 0.0) {
		s = mix(s, texture(smoke_book, vec3(uv, v_frames.y)), v_frames.z);
	}
	float sd = mix(SD_RANGE.x, SD_RANGE.y, s.r);
	float t = clamp(p.y / rise, 0.0, 1.0);
	float soft = EDGE_SOFT * half_at(p.y);
	// Smooth UV border fade eliminates the 90-degree rectangular UV-clamp clip bug!
	float border_fade = smoothstep(0.0, 0.08, uv.x)
		* smoothstep(1.0, 0.92, uv.x)
		* smoothstep(0.0, 0.08, uv.y)
		* smoothstep(1.0, 0.92, uv.y);
	float cover = smoothstep(-soft * EDGE_OUT, soft * (1.0 - EDGE_OUT), sd) * border_fade;
	if (cover <= 0.0) {
		discard;
	}
	vec2 nxy = s.gb * 2.0 - 1.0;
	vec3 n = vec3(nxy, sqrt(max(0.0, 1.0 - dot(nxy, nxy))));
	n = length(n) > 1e-4 ? normalize(n) : vec3(0.0, 0.0, 1.0);
	vec2 right = vec2(v_up.y, -v_up.x);
	vec3 view_n = normalize(vec3(right * n.x + v_up * n.y, n.z));
	vec3 world_n = mat3(INV_VIEW_MATRIX) * view_n;
	float below = smoothstep(-0.5, 0.7, -world_n.y);
	float night = 1.0 - smoothstep(NIGHT_GATE.x, NIGHT_GATE.y, foliage_sun.w);
	float dusk = smoothstep(DUSK_KEY.x, DUSK_KEY.y, dot(figure_ambient, vec3(0.2126, 0.7152, 0.0722)));
	vec3 key = normalize(vec3(foliage_sun.x, 0.35, foliage_sun.z) + vec3(0.0, 1e-3, 0.0));
	float lit = smoothstep(TERMINATOR.x, TERMINATOR.y, dot(world_n, key));
	float to_rose = smoothstep(TO_ROSE.x, TO_ROSE.y, t);
	float to_crown = smoothstep(TO_CROWN.x, TO_CROWN.y, t);
	vec3 crown_lit = mix(CROWN_LIT_NIGHT, CROWN_LIT_DUSK, dusk);
	vec3 crown_shade = mix(CROWN_SHADE_NIGHT, CROWN_SHADE_DUSK, dusk);
	vec3 crown = mix(crown_shade, crown_lit, lit);
	// Each lobe at night: a lavender top (the crown's at the end) over an underside the fire
	// lights, strongest low down, and the foot wholly fire-lit.
	float under = smoothstep(UNDER_SIDE.x, UNDER_SIDE.y, -world_n.y);
	float reach = mix(UNDER_CROWN, 1.0, 1.0 - smoothstep(UNDER_REACH.x, UNDER_REACH.y, t));
	vec3 at_night = mix(mix(NIGHT_TOP_SHADE, NIGHT_TOP, lit), crown, to_crown);
	at_night = mix(at_night, NIGHT_UNDER, max(under * reach, 1.0 - smoothstep(UNDER_FOOT.x, UNDER_FOOT.y, t)));
	vec3 day_shade = mix(DAY_SHADE, fire_smoke_shade.rgb, fire_smoke_shade.a);
	vec3 day_lit = mix(DAY_LIT, fire_smoke_lit.rgb, fire_smoke_lit.a);
	float rain = clamp(weather_surface.x, 0.0, 1.0);
	day_lit = mix(day_lit, vec3(0.92, 0.94, 0.97), rain * 0.8);
	day_shade = mix(day_shade, vec3(0.60, 0.65, 0.75), rain * 0.8);
	vec3 by_day = mix(day_shade, day_lit, lit) + DAY_FOOT * (1.0 - to_rose) * 0.5;
	vec3 tone = mix(by_day, at_night, night) * mix(TONE_RANGE.x, TONE_RANGE.y, s.a);
	tone = painter_air_apply(tone, v_world, INV_VIEW_MATRIX, PROJECTION_MATRIX);
	float profile = mix(FOOT_OPACITY, 1.0, smoothstep(TO_DENSE.x, TO_DENSE.y, p.y))
		* mix(OPACITY.y, OPACITY.x, night)
		* (1.0 - smoothstep(CROWN_FADE.x, CROWN_FADE.y, p.y / rise))
		* smoothstep(-BASE_PAD, 0.15, p.y);
	float rim = 1.0 - smoothstep(0.0, soft * 1.5, sd);
	float density = cover * mix(1.0, mix(1.0 - EDGE_THIN, 1.0, n.z), rim);
	// Soft depth proximity melt around canopies and roofs.
	float depth_tex = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth_tex, 1.0);
	behind.xyz /= behind.w;
	float melt = smoothstep(0.0, 0.6, VERTEX.z - behind.z);
	float alpha = clamp(density * profile * melt, 0.0, 1.0);
	float glow = smoothstep(GLOW_FROM.x, GLOW_FROM.y, p.y) * (1.0 - smoothstep(GLOW_TO.x, GLOW_TO.y, t));
	glow *= mix(1.0 - GLOW_BELOW, 1.0, below) * mix(DAY_GLOW, 1.0, night) * density * melt;
	ALBEDO = tone * alpha + GLOW * glow;
	ALPHA = alpha;
}
