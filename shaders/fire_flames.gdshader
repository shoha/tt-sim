shader_type spatial;
// The persistent fire's flames (FireField places them, FireLook draws them and binds the book):
// drawings baked by a small 2D fire simulation (tools/fire_sim/bake_fire_book.py, shipped as
// assets/fire/fire_book.res, FireBook). Each drawing grows out of the last: a lumpy emitter
// feeds a flame scalar that rises on its own heat, curls and burns down, so the tips stretch and
// tear off as pieces that rise, shrink and cool. Round 6 of the reference fit (spike-flipbook
// de7f3d16) shaped the book.
//
// A layer holds what the draw thresholds, not colors: R the flame field (0.5 at the edge), G
// the material's heat (baked from its age, the heat it carries from the inlet, a carried patch
// noise and, for old material, its depth inside its piece), B the sparks (short ovals along the
// flow), A a soft halo. The book's last layer, a tiling tear tile, is not read (the look has no
// tear; FireBook still validates it).
//
// The look is painted tongues (card look-fire round 3; the owner's pick, 2026-11-30): hand-drawn
// fire held on twos (the whole flame, its drawing, lean, lick and sparks change HOLD_RATE times a
// second). The book is read LOOK_BLUR mips coarser (broad columns, none of the small torn noise),
// FAR_BLUR more at the default zoom; the column is licked side to side the more the higher it
// reaches, and parted into two or three tongues that taper to points: cosine partings across the
// tile, drifting with the lick, cut deep high up (TONGUE_CUT_H; a squat mass whose top sits below
// that keeps a rounder top). Per pixel the edge is thresholded crisp at any size (by the field's own screen
// gradient) and the color banded on the heat in flat tones nested inside the outline (near the
// edge the material reads older, except at the foot, which keeps its heat): a cream heart, a gold
// body, an orange edge and small crimson tips (TONGUE_UP). Blended premultiplied: the halo is a
// tight painted rim (the baked halo's top only, with some cover, so it reads as paint laid round
// the flame rather than light over what stands behind), the orange and red bands glow a little
// and the sparks bloom under the screen glow. At night the body gets an orange over-bright the
// screen glow blooms into an aura; by day a lone fire's cream heart blooms less (DAY_CORE), a hot
// merged one as much as at night. The night gate sits below sunset's low sun, so sunset gets the
// day's look. The foot lifts the field near the bottom and feathers out along a round line, so no
// fire stands on a flat card edge. Depth melt against the scene's depth. The ground's part of the
// look (amber pools, dark char) is the Painted ground's burn_ground (painter_ground_body).
//
// The book holds sequences of a few emitter widths, sorted into classes (narrow tongue, medium,
// wide mass; class_first gives each class's first sequence). A fire picks its class by its width
// share (the plan's width over its height), and a sequence in the class, a start drawing, a
// mirror, a size and its own height, width, lean and partings by hashing its seed: the plan's
// per-fire seed (the map seed and the lattice point) in INSTANCE_CUSTOM.w, an integer hashed with
// integer arithmetic, so every GPU and every transform draws the same fire and neighbors are
// never one stamp. The quad keeps the tile's texels square (its width follows its height), is
// tightened to the sequence's baked bounds, split into rows (FireLook.ROW_CUTS) and leaned by
// moving them.
//
// Until FireLook binds the book, `drawings` is 0 and every quad collapses: nothing draws.
render_mode unshaded, blend_premul_alpha, depth_draw_never, depth_test_disabled, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;

#include "res://shaders/fire_noise.gdshaderinc"
#include "res://shaders/wind_global.gdshaderinc"

global uniform vec4 foliage_sun;
// The mood's flame core (PainterFireTint): rgb a LINEAR tone, a the share of it the cream heart
// takes over TONE_CREAM. 0 (every mood but a realm's, and Classic) draws the shader's own.
global uniform vec4 fire_flame_core;
uniform sampler2D depth_texture : hint_depth_texture, filter_linear;
// The book (FireLook binds it from FireBook): its layers, each sequence's bounds in the tile's UV
// (left, top, right, bottom), each class's first sequence and the drawings a sequence.
uniform sampler2DArray flipbook : filter_linear_mipmap, repeat_disable;
uniform vec4 seq_bounds[16];
uniform ivec4 class_first = ivec4(0, 3, 5, 8);
uniform int drawings = 0;
// The map's wind (FireLook.wind_for): a direction in world XZ times FireLook.WIND_LEAN. Its
// length is the lean; its direction gives way to the global wind's (flame_wind).
uniform vec2 wind = vec2(0.25, 0.0);

// The depth melt: how far behind the scene a flame fades out, and how far in front it is whole.
const float PROXIMITY_FADE = 0.35;
const float OCCLUDE_TOLERANCE = 0.25;
// The book's drawings a second (12 drawings a second, a drawing's own rate jittered a little),
// and the times a second the whole flame changes (on twos at 24: each held 1 / HOLD_RATE s).
const float DRAWING_RATE = 12.0;
const float RATE_JITTER = 0.08;
const float HOLD_RATE = 12.0;
// The tile's height in flame heights, and the width shares a medium and a wide mass start at
// (the stragglers, below 0.8, take the small lively flames; the fires, 0.9-1.1, and the blaze's
// flames, 1.05, the masses).
const float ROOM = 2.1;
const vec2 CLASS_SHARE = vec2(0.8, 1.0);
// How far a flame stands toward the camera (meters, and a share of its half width), so it draws
// over the ground it stands in.
const float TOWARD_CAMERA_M = 0.12;
const float TOWARD_CAMERA = 0.25;
// Each fire's size range (a share of its plan size).
const vec2 SIZE_JITTER = vec2(0.87, 1.13);
// Each fire's height, width and lean jitter (shares of its height; a hot blaze fire takes them
// whole, any other half).
const vec3 SHAPE_JITTER = vec3(0.25, 0.18, 0.15);
// The tile's height in texels (the drawing's texels a pixel) and its width over its height (96 x
// 128 texels).
const float BOOK_TEXELS = 128.0;
const float TILE_ASPECT = 0.75;
// The extra mips the book is read coarser everywhere; the drawing's texels a pixel over which
// the draw turns to its far form (zoom 8 is about 0.2-0.6, the default zoom 0.8-1.5), where it is
// read up to FAR_BLUR mips coarser still.
const float LOOK_BLUR = 1.6;
const vec2 FAR_AT = vec2(0.5, 1.0);
const float FAR_BLUR = 1.5;
// The night gate on foliage_sun.w (the sun's weight: about 0.01 at the sunset preset's low sun,
// 0 at night).
const vec2 NIGHT_GATE = vec2(0.002, 0.008);
// The bed temperature at a flame's foot rides in its kind's fraction, scaled by this
// (FireLook.FOOT_SHARE).
const float FOOT_SHARE = 0.99;
// The foot's soft fade (flame heights) so the drawing never ends on a straight cut; it reaches
// higher toward the tile's sides (FOOT_CURVE), so the foot fades as one round bottom; and the
// field lifted by up to FOOT_LIFT over the bottom FOOT_LIFT_H (the foot's corners round off).
const float FOOT_SOFT = 0.2;
const float FOOT_CURVE = 2.5;
const float FOOT_LIFT = 0.18;
const float FOOT_LIFT_H = 0.3;
// The foot's heat over which a fire counts as a hot, merged one.
const vec2 HOT_FROM = vec2(0.35, 0.95);
// The lean: its least share of the wind's when the wind blows along the view, and the most
// (squared rows) a row moves.
const float LEAN_MIN = 0.65;
const float LEAN_REACH = 1.4;
const float SIDE_SOFT = 0.15;
// The lick: its sway (tile UV at one flame height, growing with the height squared), its waves a
// flame height and its rate (radians a second).
const float TONGUE_SWAY = 0.045;
const float TONGUE_K = 3.0;
const float TONGUE_RATE = 6.5;
// The partings: their frequency across the tile (radians), the field they cut at their deepest
// over the taper all of the top loses, and the heights (flame heights) the cut grows over.
const float TONGUE_SPLIT = 30.0;
const float TONGUE_CUT = 0.5;
const float TONGUE_TAPER = 0.1;
const vec2 TONGUE_CUT_H = vec2(0.25, 1.2);
// The tips' heat (crimson high up), the heights it grows over, and the foot's band (flame heights)
// below which the tones do not nest (the foot keeps its heat).
const float TONGUE_UP = 0.28;
const vec2 TONGUE_UP_H = vec2(0.5, 1.3);
const vec2 TONGUE_FOOT_H = vec2(0.08, 0.45);
// The heat's weight, the color stops (cream to gold, gold to amber, amber to orange, orange to
// crimson), the bands' least blend and how much softer they blend far, and the edge push (heat
// units added at the outline, over that much field).
const float LOOK_HEAT = 0.6;
const vec4 LOOK_STOPS = vec4(0.02, 0.09, 0.19, 0.3);
const float LOOK_BLEED = 0.012;
const float LOOK_FAR_SOFT = 0.012;
const vec2 LOOK_RIM = vec2(0.22, 0.5);
// Linear colors: the tones, saturated so the bodies do not read pastel after the tonemap.
const vec3 TONE_CREAM = vec3(1.0, 0.88, 0.55);
const vec3 TONE_GOLD = vec3(1.0, 0.6, 0.07);
const vec3 TONE_AMBER = vec3(1.0, 0.34, 0.02);
const vec3 TONE_ORANGE = vec3(0.98, 0.2, 0.02);
const vec3 TONE_CRIMSON = vec3(0.7, 0.025, 0.05);
// The over-brights the screen glow blooms: the cream heart's (by day a lone fire's takes DAY_CORE
// of it), the body's at night and the orange and red bands' (tips, pieces), each in its tint; the
// sparks'.
const vec3 HOT_GLOW = vec3(1.0, 0.32, 0.05);
const vec3 EMBER_TINT = vec3(1.0, 0.22, 0.02);
const float CORE_GLOW = 0.2;
const float DAY_CORE = 0.2;
const float BODY_NIGHT_GLOW = 0.075;
const float EMBER_GLOW = 0.07;
const float SPARK_GLOW = 1.2;
// The painted rim: the baked halo's cut (so the quad's edge never shows), the part of what is
// left it keeps (its top), its cover, its share by day and at night, and its color.
const float HALO_CUT = 0.08;
const vec3 HALO_RIM = vec3(0.45, 0.8, 0.65);
const float HALO_DAY = 0.5;
const float HALO_NIGHT = 0.85;
const vec3 HALO_COLOR = vec3(1.0, 0.42, 0.05);
const vec3 SPARK_WHITE = vec3(1.0, 0.95, 0.72);
const vec3 SPARK_GOLD = vec3(1.0, 0.6, 0.16);
// The book's own sparks are bound to the body: white-gold only where the field (with its tongue
// cuts) reaches SPARK_TIE of the outline; a spark out in the air is a flame-colored ember, amber
// near the body and crimson by SPARK_COOL_H flame heights, SPARK_AIR of its strength (so its
// drawn oval is smaller) and gone over SPARK_FADE_H. The book puts an airborne spark in 22 to 47
// of each sequence's 48 drawings, up to 22 of the 32 rows of its LOOK_BLUR mip above the body's
// top; drawn white-gold and bloomed, it read as a white dash hanging over a hearth.
const vec2 SPARK_TIE = vec2(-0.2, 0.0);
const float SPARK_AIR = 0.6;
const vec2 SPARK_COOL_H = vec2(0.5, 1.3);
const vec2 SPARK_FADE_H = vec2(1.1, 1.7);
const float KIND_SPARK = 1.0;
// A spark's rise and drift (meters) over its life, and its lives a second.
const float SPARK_RISE_M = 1.8;
const float SPARK_RATE = 0.45;
const float SPARK_DRIFT_M = 0.45;
// The picks hashed from a fire's seed.
const uint PICK_SEQUENCE = 1u;
const uint PICK_PHASE = 2u;
const uint PICK_MIRROR = 3u;
const uint PICK_PARTING = 4u;
const uint PICK_SIZE = 5u;
const uint PICK_TALL = 6u;
const uint PICK_WIDE = 7u;
const uint PICK_TILT = 8u;
const uint PICK_HOTNESS = 9u;

// (kind, spark life, hot, the fire's parting phase)
varying flat vec4 f_state;
// (hotness, the lick's phase, layer)
varying flat vec3 f_bands;
// The tile's UV (unmirrored), or a spark's quad UV.
varying vec2 f_uv;

// The wind the flames lean on: `wind`'s length (FireLook.WIND_LEAN) along the global wind
// (wind.md phase f, so the flames lean the way their smoke does), along the map's own `wind`
// when the motion scale is 0 (WindDrift.smoke_dir_at).
vec2 flame_wind() {
	vec2 still = length(wind) > 1e-4 ? normalize(wind) : wind_dir.xy;
	vec2 mixed = mix(still, wind_dir.xy, wind_motion());
	vec2 dir = dot(mixed, mixed) > 1e-6 ? normalize(mixed) : wind_dir.xy;
	return dir * length(wind);
}

// PCG's integer hash.
uint fire_pcg(uint v) {
	uint state = v * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return (word >> 22u) ^ word;
}

// Pick `k` (0..1) of the fire whose seed is `fire`, in integer arithmetic.
float fire_pick(uint fire, uint k) {
	return float(fire_pcg(fire ^ fire_pcg(k)) >> 8u) * (1.0 / 16777216.0);
}

void vertex() {
	float kind = floor(INSTANCE_CUSTOM.z + 1e-4);
	float foot = clamp((INSTANCE_CUSTOM.z - kind) / FOOT_SHARE, 0.0, 1.0);
	float seed = fract(INSTANCE_CUSTOM.x);
	uint fire = uint(INSTANCE_CUSTOM.w + 0.5);
	float w = length(MODEL_MATRIX[0].xyz);
	float h = length(MODEL_MATRIX[1].xyz);
	float grow = 1.0;
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec2 up = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xy;
	up = length(up) > 1e-4 ? normalize(up) : vec2(0.0, 1.0);
	vec2 right = vec2(up.y, -up.x);
	vec2 local = VERTEX.xy + 0.5;
	vec3 center = (VIEW_MATRIX * vec4(origin, 1.0)).xyz;
	vec3 bands = vec3(0.0);
	float hot = 0.0;
	float clock = 0.0;
	float parting = 0.0;
	vec2 offset;
	// On twos: every clock the flame reads holds for 1 / HOLD_RATE s.
	float now = floor(TIME * HOLD_RATE) / HOLD_RATE;
	if (abs(kind - KIND_SPARK) < 0.5) {
		float life = fract(now * SPARK_RATE * (0.7 + 0.6 * fract(seed * 7.1)) + seed * 5.0);
		clock = life;
		vec2 drift = flame_wind() / max(length(wind), 1e-4) * SPARK_DRIFT_M;
		vec3 rise = vec3(drift.x, 0.0, drift.y) * life;
		rise.y = life * SPARK_RISE_M;
		center = (VIEW_MATRIX * vec4(origin + rise, 1.0)).xyz;
		center.xy += right * sin(life * 9.0 + seed * 20.0) * 0.08;
		grow *= 1.0 - 0.5 * life;
		offset = (right * VERTEX.x + up * VERTEX.y) * w;
		f_uv = UV;
	} else {
		vec2 blown = flame_wind();
		vec2 wind_view = (VIEW_MATRIX * vec4(blown.x, 0.0, blown.y, 0.0)).xy;
		float across = dot(wind_view, right) / max(length(wind_view), 1e-4);
		float gust = fire_noise(origin.xz * 0.22 - blown * now * 2.4);
		// A soft sign, so a wind veering through the view axis swings the flames over.
		float side = clamp(across / SIDE_SOFT, -1.0, 1.0);
		float lean_m = side * mix(LEAN_MIN, 1.0, abs(across)) * length(blown) * h;
		lean_m *= (0.85 + 0.3 * gust) * (0.9 + 0.2 * fract(seed * 29.3));
		parting = fire_pick(fire, PICK_PARTING);
		grow *= mix(SIZE_JITTER.x, SIZE_JITTER.y, fire_pick(fire, PICK_SIZE));
		// Each fire's own height, width and lean (a blaze row of one height and lean reads as a
		// comb), the most on a hot blaze fire.
		hot = smoothstep(HOT_FROM.x, HOT_FROM.y, foot);
		vec3 jit = SHAPE_JITTER * mix(0.5, 1.0, hot);
		float tall = 1.0 + jit.x * (2.0 * fire_pick(fire, PICK_TALL) - 1.0);
		float wide = 1.0 + jit.y * (2.0 * fire_pick(fire, PICK_WIDE) - 1.0);
		float tilt = jit.z * (2.0 * fire_pick(fire, PICK_TILT) - 1.0) * h;
		float rate = DRAWING_RATE * (1.0 + RATE_JITTER * (2.0 * fract(seed * 13.7) - 1.0));
		float frame = now * rate + seed * 17.0;
		float drawing = floor(frame);
		drawing += floor(fire_pick(fire, PICK_PHASE) * float(drawings));
		// The class by the plan's width share (a straggler's single flame is narrow, a fire's
		// mass wide), a sequence in it by the seed.
		float share = w / max(h, 1e-3);
		int klass = share < CLASS_SHARE.x ? 0 : (share < CLASS_SHARE.y ? 1 : 2);
		int first = class_first[klass];
		int count = max(class_first[klass + 1] - first, 1);
		int pick = first + min(int(fire_pick(fire, PICK_SEQUENCE) * float(count)), count - 1);
		int d = int(mod(drawing, float(max(drawings, 1))));
		float layer = float(pick * drawings + d);
		bool mirrored = fire_pick(fire, PICK_MIRROR) < 0.5;
		vec4 b = seq_bounds[pick];
		vec2 span = mirrored ? vec2(1.0 - b.z, 1.0 - b.x) : b.xz;
		float uv_y = mix(b.w, b.y, local.y);
		float v = (1.0 - uv_y) * ROOM;
		float u = mix(span.x, span.y, local.x);
		f_uv = vec2(mirrored ? 1.0 - u : u, uv_y);
		// Square texels: the tile is TILE_ASPECT as wide as it is tall.
		float tile_w = TILE_ASPECT * ROOM * h;
		offset = right * ((u - 0.5) * tile_w * wide + (lean_m + tilt) * min(v * v, LEAN_REACH));
		offset += up * v * h * tall;
		float hotness = mix(-0.04, 0.04, fire_pick(fire, PICK_HOTNESS)) - 0.05 * hot;
		// The lick's phase, held with the rest.
		bands = vec3(hotness, now * TONGUE_RATE + parting * 6.283, layer);
	}
	f_state = vec4(kind, clock, hot, parting);
	f_bands = bands;
	vec3 at = center + vec3(offset * grow, TOWARD_CAMERA_M + TOWARD_CAMERA * 0.5 * w);
	// No book bound yet: every corner on one point, so nothing is drawn.
	VERTEX = drawings > 0 ? at : vec3(0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	vec3 color;
	float shape;
	vec3 glow = vec3(0.0);
	float cover = 0.0;
	if (abs(f_state.x - KIND_SPARK) < 0.5) {
		float r = length(f_uv * 2.0 - 1.0);
		float life = f_state.y;
		shape = (1.0 - smoothstep(0.25, 1.0, r)) * (1.0 - smoothstep(0.55, 0.95, life));
		color = mix(SPARK_WHITE, SPARK_GOLD, smoothstep(0.0, 0.6, r));
		color = mix(color, EMBER_TINT, smoothstep(0.3, 0.9, life));
	} else {
		// The drawing's texels a pixel; past FAR_AT.x the book is read up to FAR_BLUR mips coarser.
		float rho = max(length(dFdx(f_uv)), length(dFdy(f_uv))) * BOOK_TEXELS;
		float far = smoothstep(FAR_AT.x, FAR_AT.y, rho);
		float v = (1.0 - f_uv.y) * ROOM;
		// The column licked side to side, the more the higher it reaches.
		float sway = TONGUE_SWAY * v * v * sin(v * TONGUE_K - f_bands.y);
		vec2 tongue_uv = f_uv + vec2(sway, 0.0);
		vec4 book = texture(flipbook, vec3(tongue_uv, f_bands.z), FAR_BLUR * far + LOOK_BLUR);
		float inside = book.r - 0.5;
		// The foot: the field lifts near the bottom.
		float lift = 1.0 - smoothstep(0.0, FOOT_LIFT_H, v);
		inside -= FOOT_LIFT * lift * lift;
		// The top parted into two or three tongues that taper to points, the partings drifting
		// with the lick.
		float parting = cos(
			(tongue_uv.x - 0.5) * TONGUE_SPLIT + f_state.w * 6.283 + 0.8 * sin(f_bands.y * 0.43)
		);
		float high = smoothstep(TONGUE_CUT_H.x, TONGUE_CUT_H.y, v);
		inside -= high * (TONGUE_TAPER + TONGUE_CUT * (0.5 + 0.5 * parting));
		float px = max(fwidth(inside), 1e-4);
		float across = 2.0 * f_uv.x - 1.0;
		float foot_soft = FOOT_SOFT * (1.0 + FOOT_CURVE * across * across);
		shape = smoothstep(-px, px, inside) * smoothstep(0.0, foot_soft, v);
		float spark = min(book.b * (1.0 + 0.6 * FAR_BLUR * far), 1.0);
		float night = 1.0 - smoothstep(NIGHT_GATE.x, NIGHT_GATE.y, foliage_sun.w);
		// The painted rim: only the top of the baked halo, the few texels hugging the outline.
		float halo = clamp((book.a - HALO_CUT) / (1.0 - HALO_CUT), 0.0, 1.0);
		halo = smoothstep(HALO_RIM.x, HALO_RIM.y, halo) * mix(HALO_DAY, HALO_NIGHT, night);
		cover = halo * HALO_RIM.z;
		if (shape <= 0.0 && spark <= 0.004 && halo <= 0.002) {
			discard;
		}
		// The heat, per fire a little hotter or cooler; nested inside the outline above the foot
		// (near the edge the material reads older), the tips crimson.
		float e = book.g * LOOK_HEAT + f_bands.x;
		float above_foot = smoothstep(TONGUE_FOOT_H.x, TONGUE_FOOT_H.y, v);
		e += LOOK_RIM.x * (1.0 - smoothstep(0.0, LOOK_RIM.y, inside)) * above_foot;
		e += TONGUE_UP * smoothstep(TONGUE_UP_H.x, TONGUE_UP_H.y, v);
		// Far, the bands blend softly (crisp band edges along the streaks read as strands at the
		// default zoom); the outline stays crisp. The bands crisp at the pixel's own scale.
		float bleed = max(LOOK_BLEED + LOOK_FAR_SOFT * far, fwidth(e));
		vec4 s = LOOK_STOPS;
		vec3 cream = mix(TONE_CREAM, fire_flame_core.rgb, fire_flame_core.a);
		color = mix(cream, TONE_GOLD, smoothstep(s.x - bleed, s.x + bleed, e));
		color = mix(color, TONE_AMBER, smoothstep(s.y - bleed, s.y + bleed, e));
		color = mix(color, TONE_ORANGE, smoothstep(s.z - bleed, s.z + bleed, e));
		float hot_red = smoothstep(s.w - bleed, s.w + bleed, e);
		color = mix(color, TONE_CRIMSON, hot_red);
		// Only the cream heart blooms; the orange and red glow a little. By day a lone fire's heart
		// blooms less, a hot, merged fire keeps it. At night the body gets an orange over-bright for
		// the aura.
		float core_glow = mix(DAY_CORE, 1.0, max(night, f_state.z));
		float core_zone = 1.0 - smoothstep(0.0, s.x, e);
		color += HOT_GLOW * CORE_GLOW * core_glow * core_zone;
		float body_zone = 1.0 - smoothstep(s.y, s.z, e);
		color += HOT_GLOW * BODY_NIGHT_GLOW * night * body_zone;
		float ember = smoothstep(s.z - bleed, s.z + bleed, e) * (1.0 - 0.5 * hot_red);
		color += EMBER_TINT * EMBER_GLOW * ember;
		// Sparks at the outline: white-gold, bright enough to bloom. Out in the air: a smaller
		// amber-to-crimson ember with no bloom, gone high up, so no white piece stands apart.
		float tied = smoothstep(SPARK_TIE.x, SPARK_TIE.y, inside);
		spark *= mix(SPARK_AIR * (1.0 - smoothstep(SPARK_FADE_H.x, SPARK_FADE_H.y, v)), 1.0, tied);
		vec3 spark_color = mix(SPARK_GOLD, SPARK_WHITE, smoothstep(0.4, 0.9, spark));
		spark_color *= 1.0 + SPARK_GLOW * smoothstep(0.3, 0.8, spark);
		vec3 ember_color = mix(TONE_AMBER, TONE_CRIMSON, smoothstep(SPARK_COOL_H.x, SPARK_COOL_H.y, v));
		spark_color = mix(ember_color, spark_color, tied);
		color = mix(color, spark_color, spark * (1.0 - shape));
		shape = max(shape, smoothstep(0.05, 0.5, spark));
		glow = HALO_COLOR * halo;
	}
	float depth_tex = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth_tex, 1.0);
	behind.xyz /= behind.w;
	float melt = smoothstep(-OCCLUDE_TOLERANCE, PROXIMITY_FADE, VERTEX.z - behind.z);
	float alpha = clamp(shape, 0.0, 1.0) * melt;
	ALBEDO = color * alpha + glow * (1.0 - alpha) * melt;
	// The painted rim covers part of what lies behind it.
	ALPHA = alpha + (1.0 - alpha) * cover * melt;
}
