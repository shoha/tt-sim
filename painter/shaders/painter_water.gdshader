shader_type spatial;
// The cost spike's exact reductions are on (card painter-water-cost-spike): comment these out for the
// unreduced shader. The marker line after the defines is where the probe injects its own.
#define ABL_CONSTOPT
#define RED_A
#define RED_B
#define RED_C
#define RED_D
#define RED_E
#define RED_F
#define RED_G
#define RED_I
// Card painter-water-perf: RED_J value noises with an integer coordinate on one axis drawn from the
// lower-dimension lattice, no stroke layer past the footprint limit, no glint layer where no cell can
// reflect the sun, no slope gradient on the field (all pixel-identical); RED_K the wash's slow noise
// per vertex on the field (within 1/255).
#define RED_J
#define RED_K
#define RED_M
//ABL_DEFS
render_mode blend_mix, depth_draw_opaque, cull_back, specular_disabled, ambient_light_disabled;

/*
 * Painted water (the authored water, a Blender plane and the river ribbon under the Painted look)
 * ==========================================================================================
 *
 * Water the way a painter lays it: ONE luminous wash per body with a few bold, soft-edged accent
 * strokes on it; nothing fine, nothing gray (card painter-water,
 * docs/history/painter_log.md "Water",
 * the research report docs/research/2026-11-15-painted-water/report.md, candidate C1).
 *
 *   The wash. The vertical water column over the bed (the depth buffer's world position against
 *   this surface's, so it does not change with the camera) picks one of three sheet colors,
 *   shallow, mid and deep, in bands that are about 60 percent posterized and whose edges wander by
 *   one slow noise. The wash is a real alpha (blend_mix lerps against the opaque painted ground
 *   under it): thin in the shallows, so a ford reads as a gravel bar under a wash, solid in the
 *   deep. No screen texture is read.
 *   The strokes. Two layers of short brush dabs in WORLD space (stroke_layer): a lighter, sky-tinted
 *   value and a darker deep value, on a jittered lattice of 2.4 m cells (one stroke per cell at
 *   most, so most of the water is plain wash). Each stroke is laid from its tail to its head,
 *   holds, and recedes from the tail, then the cell draws another elsewhere (a painter's boil):
 *   the seed changes only when the envelope is 0, so nothing pops, nothing scrolls and nothing
 *   swims when the camera orbits. On a river each lies along the flow and drifts downstream while
 *   it lives (a second or two, so none shears); on still water they calm: half as many,
 *   longer, almost parallel to the wind and drifting gently with it, the dark layer thinned.
 *   The whites, all brush marks: a ragged lap ribbon along the waterline with a few detached
 *   dashes outside it (in the iso-depth frame of the depth buffer), dashes on fast shallow water
 *   (riffles), a wrap round rocks and wading tokens (Classic's depth-slope detector, thresholded),
 *   and for a wading token two or three broken arcs that step outward in visible steps and a
 *   teardrop of dashes downstream.
 *   The field surface (card painter-water-field-painted, WaterFieldMesh): a vertex with
 *   CUSTOM1.y == FIELD_FLAG belongs to the ONE surface of a WaterField and carries its own depth,
 *   white-water energy, signed shore distance and steep share (CUSTOM0), so the wash, the shoreline
 *   and the lap read the model's fields instead of the depth buffer, and a fall is drawn by the same
 *   code as the river: steep surface turns the white into streaks running down, energy whitens the
 *   brink, the face and the foot as one shape. The water column is divided by the view ray's
 *   vertical share (the path through the water, not the plumb depth under it), so a pond reads as
 *   deep at an oblique view as it does from above. Any other vertex (a Blender plane, the exit
 *   ribbon) takes the depth-buffer path unchanged.
 *   Frames on the field (card painter-water-frames). Every pattern is in the WORLD frame and what
 *   moves is carried by ONE velocity, the flow map's vector (the filtered flow of all the water
 *   together: zero in a pond and where two flows cancel, which is simply still water): the strokes
 *   and glints drift by it, the flat's white is two world copies cross-faded in time along it. No
 *   term multiplies a direction by a map position, and no coordinate of one frame is blended with
 *   another's, so nothing can seam where strokes join, cross, close a ring or enter a pond. The
 *   one exception is a fall's zone (its face, brink and foot, card painter-water-frames-finish):
 *   there every term is the approved fall's own, unchanged, in the owning stroke's arc and
 *   lateral coordinate with the old world fallback, and the zone's weight cross-fades the two
 *   blob patterns (the fall's and the world's), never a coordinate.
 *   The glints. A third lattice of short bright ticks, kept only where a stroke's own small tilt
 *   would reflect the sun toward the camera (the sun is the foliage_sun global): a ragged column
 *   toward the sun, gold at dusk, silver under the moon. Placed, not computed from a normal.
 *   Winter ice. Slow water (a pond) freezes to one pale lid in the sheet's ice color with two
 *   broad soft shapes on it, a patch of clearer blue ice and a whiter drift (slow noises, meters
 *   across); a river freezes only at its rim; open water is punched round each wading token, so a
 *   token never stands on ice.
 *
 * Classic's uniforms that Motion keys and the network drive (wave_speed, flow_strength,
 * foam_strength, the disturbance points, the flow map, the skirt fade) keep their names; the
 * colors are the sheet's, under p_ names, so apply_water_settings() (which pushes water_color,
 * shore_color, foam_color by name) cannot fight the sheet. PainterWater swaps this shader onto the
 * shared water material and restores Classic's on release.
 *
 * The water is lit only as a SELECTOR, like the painted ground: light() reads the sun's
 * attenuation and writes the wash (and its strokes) lit or in a cast shadow's color; foam and
 * glints are emission, so white water stays white in a shadow.
 *
 * Water Quality Low (water_quality_skip_fine_detail) drops the second stroke layer, the glints
 * and the ice's patches and drifts.
 */

#include "res://painter/shaders/painter_noise.gdshaderinc"
#include "res://painter/shaders/light_pool.gdshaderinc"
#include "res://shaders/skirt_fade.gdshaderinc"
#include "res://shaders/wind_global.gdshaderinc"

// ---- Classic's names (Motion keys, the network, the level's water settings) ----------------
uniform float wave_speed : hint_range(0.0, 5.0) = 0.6;
uniform float flow_strength : hint_range(0.0, 2.0) = 1.0;
uniform float foam_strength : hint_range(0.0, 2.0) = 1.0;
uniform float shore_fade_depth : hint_range(0.0, 0.3) = 0.04;
uniform float shore_ground_gate : hint_range(0.0, 1.0) = 1.0;
uniform float foam_edge_sensitivity : hint_range(0.1, 6.0) = 1.5;
uniform float disturbance_ripple_radius : hint_range(0.1, 5.0) = 1.2;
uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec4 water_disturbance_points[8];
uniform sampler2D water_flow_map : hint_default_black, filter_linear, repeat_disable;
instance uniform bool water_flow_present = false;
instance uniform bool water_skirt_fade = false;
uniform int skirt_seed = 0;
// True once a river leaves the map (SkirtExits.ribbon_material): skirt_half_extent is then the map's.
uniform bool p_exit = false;
global uniform bool water_quality_skip_fine_detail;
global uniform vec4 foliage_sun;

// ---- The sheet's (PainterWater), LINEAR ------------------------------------------------------
uniform vec3 p_shallow = vec3(0.35, 0.8, 0.75);
uniform vec3 p_mid = vec3(0.15, 0.5, 0.7);
uniform vec3 p_deep = vec3(0.05, 0.2, 0.55);
uniform vec3 p_lit = vec3(0.5, 0.8, 0.9);
uniform vec3 p_shade = vec3(0.04, 0.15, 0.4);
uniform vec3 p_foam = vec3(0.95, 0.98, 0.98);
uniform vec3 p_glint = vec3(1.0, 0.95, 0.7);
uniform vec3 p_ice = vec3(0.8, 0.85, 0.95);
uniform vec3 p_sky = vec3(0.7, 0.85, 0.95);
// What a cast shadow does to the wash: its color times this.
uniform vec3 p_shade_mul = vec3(0.6, 0.65, 0.85);
// The share of the lattice cells that hold a stroke, the stroke length (m), the boil's period (s),
// how much of the sun's side glints, the wash's deepest alpha, the shore ribbon's width (m), how
// far the still water freezes (0 none, 1 all).
uniform float p_strokes = 0.5;
uniform float p_stroke_len = 1.5;
uniform float p_boil = 3.2;
uniform float p_glints = 0.8;
uniform float p_opacity = 0.92;
uniform float p_foam_w = 0.22;
uniform float p_ice_amt = 0.0;
// The pixel footprints (meters) between which the strokes fade out: the wash carries a far view.
uniform vec2 p_px = vec2(0.045, 0.12);

// ---- The painted body (card water-painted-body; owner, board item 51: "Round 3 is better: use it") --
// Still water on the field outside a fall's zone is a painted body sitting in the ground: no lap
// ribbon (white only where energy breaks or a wrap fires), thin water is the bed (p_bed) under a
// glaze and the blue builds with depth; on wide water a flat light turquoise shallow band, then one
// step into the blue body, and a crisp waterline. The tap that finds the water's half-width looks
// BODY_PROBE_M inward.
uniform vec3 p_bed = vec3(0.58, 0.46, 0.22);
const float BODY_PROBE_M = 1.6;
// Wide water: the light shallow band's inner edge (m from the shore, base and noise share), its
// color's tint over mix(p_shallow, p_mid, 0.3) and its alpha, and the waterline's alpha step (m of
// shore distance, plus a pixel and a half).
const vec2 BODY_RIM_M = vec2(0.1, 0.3);
const vec3 BODY_RIM_TINT = vec3(1.0);
const float BODY_RIM_ALPHA = 0.82;
const float BODY_EDGE_M = 0.035;

// ---- Shade spike (card painter-water-shade-spike) ------------------------------------------------
// shade_opt bits: 1 the field's depth/energy/shore/steep read per fragment from textures (bicubic),
// 2 ONE clock (p_clock, integrated by PainterWater) and the drop-aware flow coordinate drive every
// motion, 4 a depth-aware tint floor for pools and a softer foot.
#ifdef ABL_CONSTOPT
const int shade_opt = 7;
#else
uniform int shade_opt = 7;
#endif
uniform float p_clock = 0.0;
uniform sampler2D fld_a : filter_linear, repeat_disable, hint_default_black;
uniform sampler2D fld_b : filter_linear, repeat_disable, hint_default_black;
uniform vec2 fld_origin = vec2(0.0);
uniform vec2 fld_inv_step = vec2(4.0);
uniform vec2 fld_dim = vec2(1.0);
// New water arriving (card terraform-p3-arrival, PainterWaterArrival): per field sample, r the
// rise it starts with (m) and g the p_clock its rise starts at, read only while arr_on: per
// fragment (the depth drawn, and the arriving water's edge), and per vertex where water stood
// before (its surface rises from the old level).
uniform bool arr_on = false;
// The p_clock every rise has finished by (PainterWaterArrival.end_t): past it nothing is fetched.
uniform float arr_end = 0.0;
uniform sampler2D fld_arr : filter_nearest, repeat_disable, hint_default_black;
// A new fall pouring in (PainterFallLanding, card fall-pour): within fl_r of the fall's record (fl_xz),
// above the foot (fl_bot), the curtain draws nothing below a ragged front at height fl_front that runs
// from the lip down past the foot, and white at the front's leading edge; the pool's white (near
// fl_bot) blooms out from fl_foot as fl_bloom goes 0 to 1, and so does its water (card fall-form:
// shown at once it stood detached below the bare face, cut by a hard level line).
uniform bool fl_on = false;
uniform vec2 fl_xz = vec2(0.0);
uniform vec2 fl_foot = vec2(0.0);
uniform float fl_r = 4.0;
uniform float fl_bot = 0.0;
uniform float fl_front = -1000.0;
uniform float fl_bloom = 1.0;
// PainterWaterArrival.RISE_S: one sample's rise (smoothstep in time).
const float ARR_RISE_S = 0.3;
// PainterWaterArrival.EDGE_M: the arriving water fades in as its rising level comes from this far
// under the bed (m) up to it, so its edge is drawn per pixel where the level meets the bed.
const float ARR_EDGE_M = 0.03;
// While this much (m) is still to rise, the wash's bands are drawn soft: the deepening behind the
// front is a gradient, not a hard-edged disc growing (round 3's lens).
const float ARR_SOFT_M = 0.08;
// The water's one clock: the engine's TIME for the old look, p_clock under option 2.
float wt() {
	return (shade_opt & 2) != 0 ? p_clock : TIME;
}

// The rise still to come at one arrival texel (PainterWaterArrival.left_of, the same formula).
float arr_left(ivec2 at) {
	vec2 arr = texelFetch(fld_arr, clamp(at, ivec2(0), textureSize(fld_arr, 0) - 1), 0).rg;
	float k = clamp((p_clock - arr.y) / ARR_RISE_S, 0.0, 1.0);
	return arr.x * (1.0 - k * k * (3.0 - 2.0 * k));
}

// The rise still to come at map position `mp`: the four samples round it, each's own left on the
// clock, blended bilinearly (PainterWaterArrival.left_at). Per fragment, so the arriving water's
// edge follows the depth and not the mesh's triangles.
float arr_remaining(vec2 mp) {
	vec2 g = (mp - fld_origin) * fld_inv_step;
	vec2 b = floor(g);
	vec2 f = g - b;
	ivec2 i = ivec2(b);
	float top = mix(arr_left(i), arr_left(i + ivec2(1, 0)), f.x);
	float bottom = mix(arr_left(i + ivec2(0, 1)), arr_left(i + ivec2(1, 1)), f.x);
	return mix(top, bottom, f.y);
}


// Attribution switches (render-job probe water_field.gd `defs`): FRZ_<term> holds the clock of
// one stepped (held) term at FRZ_CLOCK, so a pair of captures straddling a step shows the step
// of the terms left running alone. BITE the lap's reach, DAB the outer dabs (and a fall zone's
// band), WRAP the wrap's break, BLOB the seeds of the flat's two blob copies, STROKE the stroke
// lattice's per-cell cycle index.
// ABL_<term> zeroes one term alone, so a capture with it against one without shows what that term
// draws (card painter-water-edges: a mark's cause is what a switch proves, never its name). The
// whites: NORIBBON the lap, NODASH the outer dabs, NOLAP both and the riffles, NOEDGE the wrap,
// NORINGCOV a token's arcs, NOWAKE a token's wake (NORINGS the token loop whole), NOWHITE the
// energy's white. The pale terms: NOPOOLFLOOR the pool's deep floor, NOFILMA the thin water's
// alpha floor, NOFILMW and NOBANKW the film and bank shares, NOVEIL the plunge's milky wash,
// NOSMOOTH the lap's smoothed distance (the exact one instead), NOSTEEP the lap's steep-bank
// softening. Four put back what card painter-water-edges removed: WAKEBANDS the wake's stretched
// noise dashes, LAPNOTCH the lap's start cut on the broken distance, NOROOM narrow water's full
// rim, POOLRULED the pool floor's rim on the plain shore distance, POOLSLOT the plunge pool's wash
// on the carved bed's raw depth (the dark wedge below a fall, card painter-water-wash).
const float FRZ_CLOCK = 9.99;
#ifdef FRZ_BITE
#define WT_BITE FRZ_CLOCK
#else
#define WT_BITE wt()
#endif
#ifdef FRZ_DAB
#define WT_DAB FRZ_CLOCK
#else
#define WT_DAB wt()
#endif
#ifdef FRZ_WRAP
#define WT_WRAP FRZ_CLOCK
#else
#define WT_WRAP wt()
#endif
#ifdef FRZ_BLOB
#define WT_BLOB FRZ_CLOCK
#else
#define WT_BLOB wt()
#endif


// p_noise at a point with one integer coordinate is a lower-dimension noise: the third axis's mix has
// weight 0 and returns its first layer. These return the same values (the same hashes, the same
// arithmetic) with half or a quarter of the hashes. wn_xy: z an integer; wn_xz: y an integer;
// wn_x: y and z integers.
#ifdef RED_J
float wn_xy(vec2 q, float z) {
	return p_n2(q, z);
}


float wn_xz(vec2 q, float y) {
	vec2 i = floor(q);
	vec2 f = fract(q);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(p_hash(vec3(i.x, y, i.y)), p_hash(vec3(i.x + 1.0, y, i.y)), f.x),
		mix(p_hash(vec3(i.x, y, i.y + 1.0)), p_hash(vec3(i.x + 1.0, y, i.y + 1.0)), f.x),
		f.y
	);
}


float wn_x(float x, float y, float z) {
	float i = floor(x);
	float f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(p_hash(vec3(i, y, z)), p_hash(vec3(i + 1.0, y, z)), f);
}
#else
float wn_xy(vec2 q, float z) {
	return p_noise(vec3(q, z));
}


float wn_xz(vec2 q, float y) {
	return p_noise(vec3(q.x, y, q.y));
}


float wn_x(float x, float y, float z) {
	return p_noise(vec3(x, y, z));
}
#endif


// A held drawing that no two places re-draw together (card painter-water-shore). A value noise
// (0..1, one cell per unit of q, four corner hashes as wn_xz) whose lattice corners each keep a
// value for most of one unit of `u` (the clock times the term's rate), then ease to their next
// over the last LIVE_FADE of it, each corner at a phase of its own: a stretch of shore changes
// in its own time and softly, and no frame re-draws a whole shoreline. A corner's values are a
// triangle wave of an irrational walk (its own start, its own stride of LIVE_STRIDE.x to x + y
// a step): uniform in 0..1 and independent from corner to corner, so one frame is the value
// noise it replaces; a step is at most twice the stride (a re-seed could jump the whole range),
// and no second hash is needed for the value a corner eases to.
// The corner's hash is an INTEGER hash, on purpose. The four cells round a corner each compute
// it in their own inlined copy of the code, and the float hash (p_hash) differs between copies
// in its last bits (about 5e-4 after its own amplification): unseen in a noise that uses the
// hash as the value, but a phase, a start and a stride taken from it multiply the difference,
// and the card's first builds drew it as straight steps along the lattice's rows (up to 12
// levels with the stride from the hash, growing with the clock; 2 levels with a constant
// stride and the start at 7 times the hash; f3_t). Integer arithmetic is the same in every copy.
// What stood here re-seeded the whole noise on a clock step (`salt + floor(u)`): every bank's
// white changed in the same frame (3 % of f1_o's pixels, by up to 89 levels, every 2 s).
const float LIVE_FADE = 0.35;
const vec2 LIVE_STRIDE = vec2(0.15, 0.08);

float wn_live_corner(ivec2 c, uint salt, float u) {
	uint x = (uint(c.x) * 2654435761u) ^ (uint(c.y) * 2246822519u) ^ (salt * 3266489917u);
	x ^= x >> 15u;
	x *= 739982445u;
	x ^= x >> 12u;
	x *= 695872825u;
	x ^= x >> 15u;
	// Three numbers of the one hash: the phase (low 16 bits), the start (high 16), the stride
	// (the middle 8).
	float t = u + float(x & 65535u) / 65536.0;
	float k = floor(t);
	float ease = smoothstep(1.0 - LIVE_FADE, 1.0, t - k);
	float stride = LIVE_STRIDE.x + LIVE_STRIDE.y * float((x >> 12u) & 255u) / 256.0;
	return abs(fract(float(x >> 16u) / 65536.0 + (k + ease) * stride) * 2.0 - 1.0);
}


float wn_live(vec2 q, uint salt, float u) {
	vec2 fl = floor(q);
	ivec2 i = ivec2(fl);
	vec2 f = q - fl;
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(wn_live_corner(i, salt, u), wn_live_corner(i + ivec2(1, 0), salt, u), f.x),
		mix(wn_live_corner(i + ivec2(0, 1), salt, u), wn_live_corner(i + ivec2(1, 1), salt, u), f.x),
		f.y
	);
}


// B-spline bicubic of `t` at texel-space point `tc` (texel i's center at i + 0.5): four bilinear
// fetches. Smooth (C2) through the field's kinks, so a contour of it has no grid stairs.
vec4 fld_cubic(sampler2D t, vec2 tc) {
	vec2 c = tc - 0.5;
	vec2 b = floor(c);
	vec2 f = c - b;
	vec2 f2 = f * f;
	vec2 f3 = f2 * f;
	vec2 w0 = (1.0 - 3.0 * f + 3.0 * f2 - f3) / 6.0;
	vec2 w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0;
	vec2 w2 = (1.0 + 3.0 * f + 3.0 * f2 - 3.0 * f3) / 6.0;
	vec2 w3 = f3 / 6.0;
	vec2 s0 = w0 + w1;
	vec2 s1 = w2 + w3;
	vec2 p0 = (b - 0.5 + w1 / s0) / fld_dim;
	vec2 p1 = (b + 1.5 + w3 / s1) / fld_dim;
	return s0.y * (s0.x * texture(t, vec2(p0.x, p0.y)) + s1.x * texture(t, vec2(p1.x, p0.y)))
		+ s1.y * (s0.x * texture(t, vec2(p0.x, p1.y)) + s1.x * texture(t, vec2(p1.x, p1.y)));
}

// The foot rule (cards painter-water-foot-spike, -foot2, -foot3): the meters of face above the foot
// the rules reach, the veil's reach below the foot (m: short, so a calm pool of blue shows at the foot
// at every zoom), the longest tongue of white below it (m), the seconds a tongue's length takes to
// drift, and the depth the pool floor follows (column per meter of depth).
const float FOOT_FACE_M = 1.4;
const float FOOT_VEIL_M = 1.5;
const float FOOT_TONGUE_M = 0.35;
const float FOOT_DRIFT_S = 9.0;
// The tongues' noise frequency across the flow (per meter) and the most white the floor holds: under
// one, so the blobs' pattern mottles it and the pool's blue shows between the tongues.
const float FOOT_TONGUE_FREQ = 1.6;
const float FOOT_FILL_MAX = 0.7;
const float POOL_DEPTH_K = 9.0;
// A fall's own frame (its zone, below): the drop's share in the world fallback of the arc, and the
// speed (arc meters per second) its white travels along the owning stroke's arc.
const float FLOW_DROP_K = 0.5;
const float FLOW_C = 1.1;
// The flat's white is carried by the flow map's velocity times this (0.8 m per second at the flow
// map's full speed), handing over between its two phases every CARRY_PERIOD_S seconds: slow enough
// that a patch is seen to travel between two looks half a second apart, not to change shape.
const float FLOW_CARRY = 0.8 / 0.6;
const float CARRY_PERIOD_S = 4.0;
// A fall's zone, in the foot coordinate (card painter-water-frames-finish): from FALL_UP_M above the
// foot (the face and the brink: a low fall's brink ends 3.8 above its foot, the coordinate being
// stretched by the drop) to FALL_DOWN_M below it (the veil's reach), fading to the flat's world
// frame over FALL_FADE_M either side. Inside it every term is the approved fall's, unchanged.
const float FALL_UP_M = 6.0;
const float FALL_DOWN_M = 1.5;
const float FALL_FADE_M = 1.0;
// The share of its white the flat keeps inside a fall's foot range but outside its zone (the
// plunge pool past the veil, the reach above a brink): the foot rule's calm pool. Whole, the world
// pattern stood there as one fixed slab of white wherever the fall's leftover energy was high.
const float POOL_WHITE_K = 0.55;
// Under option 4: pool tint floor (a column, m) where the shore is far and the water has body.
const float POOL_COLUMN_M = 1.0;
// The plunge pool's heart (card painter-water-wash): below a fall's foot the wash reads the pool's
// body (the floor) plus a heart keyed to the distance from the banks, not the carved bed's raw
// depth. The heart comes on between PLUNGE_HEART_LO_M and _HI_M from the shore and between
// _D0_M and _D1_M of depth, and adds PLUNGE_HEART_COLUMN_M of column; the plunge share is whole
// PLUNGE_IN_M (foot coordinate) below the foot, and the heart fades out over PLUNGE_HEART_END of
// the foot coordinate, before the coordinate's range ends (WaterFieldStroke.FOOT_RANGE_M of arc,
// never under 4 in the coordinate: it is the arc over a share of one or less).
const float PLUNGE_HEART_LO_M = 0.4;
const float PLUNGE_HEART_HI_M = 1.3;
const float PLUNGE_HEART_D0_M = 0.15;
const float PLUNGE_HEART_D1_M = 0.6;
const float PLUNGE_HEART_COLUMN_M = 0.6;
const float PLUNGE_IN_M = 0.4;
const vec2 PLUNGE_HEART_END = vec2(2.8, 4.0);
const float FOAM_EDGE_SOFT = 0.1;

varying vec3 world_pos;
varying vec2 v_mp;
varying vec3 f_lit;
varying vec3 f_shd;
// The field channels (WaterFieldMesh): depth, energy, shore distance, steep; river share, flag.
varying vec4 v_f0;
varying vec4 v_f1;
// The field's marks (WaterFieldMarks, CUSTOM2), each its own continuous channel: y the film share,
// z the bank-spill share. They replace the enum of CUSTOM1.w, which interpolated through its own
// middle values along every border. Neither is read by the white at the water's edge: on the
// field that white is one function of the shore distance (v_f0.z / fld_a.b), the distance to the
// waterline of all the water together, so it opens where water meets water with no rule for it.
varying vec4 v_f2;
// The wrap (the depth-slope white round a rock or a token standing in the water) fires on the
// field only where the scene behind the surface stands this far (m, from and to) above the
// field's own ground: a bare bank is the lap's edge, not a second white line along it.
const float WRAP_LIFT_LO = 0.06;
const float WRAP_LIFT_HI = 0.16;
// Card river-dome: the field knows its ground only on its grid, so where that ground is steep the
// bilinear read at the hit lies up to a cell's change of it off the real rock: the lift threshold
// rises by WRAP_STEEP_K times the ground's change over one cell there. Without it a fall's curtain
// drew a dashed white hairline down its side, the wrap firing on the gorge wall behind it.
const float WRAP_STEEP_K = 1.5;
varying flat float v_rings;
varying float v_wob;
// The white water: how much the energy whitens, the blob size (m).
uniform float p_white = 1.0;
uniform float p_blob_m = 0.9;
// Card river-curtain: ONE face look from the geometry. Where the surface runs steeply (the field's
// curtain share: its own slope, or its height over the lower ground beside it, WaterField.hang_share)
// the face's white is the curtain's whatever the energy says, from the first frame a sheet hangs over
// a drop; the energy (a fall's record) only adds the brink and the foot. 0 is the old look (A/B only:
// TT_CURTAIN_OLD=1).
uniform float p_face_geo = 1.0;
// Card river-box: the lap keeps off a facet that stands up, fading out as the facet's normal tilts
// from LAP_UP_HI to LAP_UP_LO of vertical (a curtain's side wall).
const float LAP_UP_LO = 0.35;
const float LAP_UP_HI = 0.7;
// The share of the energy a geometric face keeps (the old face 0.62).
const float FACE_KEEP_GEO = 0.85;
// A geometric face's body: how far its wash turns to aerated water (the lit tone toward the foam by
// FACE_BODY_FOAM) and the opacity it holds at least.
const float FACE_BODY_FOAM = 0.55;
const float FACE_BODY_TINT = 0.6;
const float FACE_BODY_A = 0.88;
// Card river-milk: the milky body and the wider white are the FORMING face's look (no glassy box
// while the record is young); as the fall's energy comes up with its record the face relaxes,
// continuously, toward the settled look: luminous blue-teal water between bold white columns. The
// settle weight is the field's energy on the face (fa.y, before the shore fade) from FACE_SETTLE_LO
// to FACE_SETTLE_HI; a settled face keeps FACE_BODY_SETTLED of the body and FACE_KEEP_SETTLED of
// the energy (the old face 0.62), and its body turns from the milky tone to a luminous teal (the lit
// tone toward the shallow one by FACE_TEAL_SHALLOW): bright water between the columns, neither milk
// nor the cliff showing gray through glass.
const float FACE_SETTLE_LO = 0.35;
const float FACE_SETTLE_HI = 0.9;
const float FACE_BODY_SETTLED = 0.5;
const float FACE_KEEP_SETTLED = 0.62;
const float FACE_TEAL_SHALLOW = 0.4;
// Live water (card water-tiles-build, WaterGrid): a tile of a held Water stroke's water drawn with
// this material. wg_on per instance (only the grid's tiles); wg_layers the derive's kind 7 layer
// per tile (R the level, G the depth), wg_tiles_x the derive's tiles across. The vertex stands at
// its level; a fragment is dropped where dry or where the field (fld_a) already holds water, so
// the grid only leads the painted field at the stroke's tip.
instance uniform bool wg_on = false;
uniform sampler2DArray wg_layers : filter_nearest, repeat_disable;
uniform int wg_tiles_x = 1;
varying float v_wg_depth;
const float FIELD_FLAG = -7.0;
// The least vertical share of the view ray the water column is divided by (an eye-level view
// reads three times the plumb depth, not more).
const float VIEW_SHARE_MIN = 0.3;
// The white water's energy is raised to this power; the widest pixel footprint (m) its edge softens
// over (an eye-level view must not haze the whole pool). A river's ramp into a lower pond keeps a
// fifth of its white in the field itself (WaterField.RAMP_KEEP).
const float ENERGY_POWER = 1.3;
const float COVER_PX_MAX = 0.04;
// The half width of the white's edge in pattern units, on the flat and on a fall's face: crisp
// enough that a foot's blobs read as shapes, not ghost rings.
const float FOAM_EDGE = 0.05;
const float FACE_EDGE = 0.055;
// The field's shore ribbon wobble (m), and the alpha a film of a few centimeters keeps (a film is
// water over the dug bed, not a ghost of it: the share of the deepest alpha).
const float LAP_WOBBLE_M = 0.16;
// How far (m) the steep bank's smoothed waterline samples the shore distance on each side.
const float LAP_SMOOTH_M = 0.4;
// The rim's room: the shore distance (m) at which water has its full rim (the half-width of a pool
// 1.6 m across), how far (m) towards the open water the one extra tap looks for it (past
// ROOM_FULL_M, so a straight shore always finds it), the least share of the rim a puddle keeps, and
// the width (m) of full white the rim never thins below: a firm white waterline, whatever the room.
const float ROOM_FULL_M = 0.8;
const float ROOM_FAR_M = 0.9;
const float ROOM_MIN = 0.2;
const float RIM_FLOOR_M = 0.035;
// The pool floor's rim: the floor comes on over POOL_RIM_M of shore distance, a distance stretched
// by a slow noise (POOL_RIM_FREQ cells per meter) between POOL_RIM_LO and POOL_RIM_LO + POOL_RIM_VAR
// times, so the pale shallows are lobes of uneven width; read within POOL_RIM_FAR_M of the shore.
const float POOL_RIM_M = 0.3;
const float POOL_RIM_FREQ = 1.5;
const float POOL_RIM_LO = 0.8;
const float POOL_RIM_VAR = 1.3;
const float POOL_RIM_FAR_M = 0.4;
// The outer dabs of a gentle shore: the noise's cells per meter along the shore (a dab is about half
// a cell to a cell and a half long), the half-width (m) of the widest dab, the noise level a dab
// starts at (the higher, the fewer and shorter) and how far out it lies, in lap widths.
const float DAB_FREQ = 1.6;
const float DAB_HALF_M = 0.05;
const float DAB_THR = 0.65;
const float DAB_OUT = 1.75;
const float FILM_ALPHA = 0.8;
const float FILM_COLUMN_M = 0.5;

// The wash: the column thresholds (m) between the bands, how hard the bands are posterized (the
// rest is a soft ramp), the share of the deepest alpha the shallow and mid bands keep.
const float BAND_1 = 0.2;
const float BAND_2 = 0.85;
const float POSTERIZE = 0.6;
const float ALPHA_SHALLOW = 0.5;
const float ALPHA_MID = 0.8;
// The stroke lattice: its turn (radians), the cell (m) of the strokes and of the glints.
const float LATTICE_C = 0.9004;
const float LATTICE_S = 0.4350;
const float CELL = 2.4;
const float GLINT_CELL = 0.9;
// Calm water (flow_k 0, a pond or a lake; card painter-water-still): the share of the river's stroke
// share it keeps, the jitter (radians, the whole spread about the wind), the length factor, the
// thickness factor (broader, so a long stroke reads as a soft swell, not a streak of rain), the drift
// along the wind (m/s), the dark layer's share and strength, and the glints' share. A stroke's reach stays inside
// the 2 x 2 cells stroke_layer looks at: half-length plus drift under 0.8 of a cell (layer A 1.67 of
// 1.92 m, layer B 2.03 of 2.17).
const float CALM_SHARE = 0.4;
const float CALM_JITTER = 0.45;
const float CALM_LEN = 1.45;
const float CALM_THICK = 1.35;
const float CALM_DRIFT = 0.06;
const float CALM_DARK_SHARE = 0.35;
const float CALM_DARK_K = 0.55;
const float CALM_GLINTS = 0.6;
// The frozen lid's shapes: the clear-ice patches' noise frequency (per m) and threshold, the drifts',
// the soft edge (noise units), how far a patch turns toward the lit water's blue and how far a drift
// lifts toward white.
const float ICE_CLEAR_F = 0.21;
const float ICE_CLEAR_LO = 0.5;
const float ICE_DRIFT_F = 0.33;
const float ICE_DRIFT_LO = 0.56;
const float ICE_SOFT = 0.18;
const float ICE_CLEAR_TINT = 0.4;
const float ICE_DRIFT_LIFT = 0.45;
// Below this decoded magnitude a flow texel is still water; above the valid maximum it is an
// unbound sampler (water.gdshader).
const float FLOW_DEAD_ZONE = 0.02;
const float FLOW_MAX_VALID = 1.1;
const float FLOW_SPEED_UNITS_PER_SEC = 0.6;
// Token wake (water.gdshader): the downstream half of a token's region is compressed this much.
const float WAKE_STRETCH = 2.0;
// The wake's streaks: how many lanes, a lane's width as a share of the token's region at the token
// and at the wake's end (the lanes fan), a streak's lives per second, its greatest half-width as a
// share of the lane, its soft edge (the same share) and its greatest cover.
const float WAKE_LANES = 3.0;
const float WAKE_FAN_NEAR = 0.28;
const float WAKE_FAN_FAR = 0.6;
const float WAKE_RATE = 0.37;
const float WAKE_WIDTH = 0.45;
const float WAKE_SOFT = 0.4;
const float WAKE_PEAK = 0.85;
// Rock foam (the depth-slope detector) only where the near side of the jump reaches the surface.
const float EDGE_FOAM_REACH = 0.3;
// ... and not where the far side of the jump is an opaque object IN FRONT of the surface (a canopy or
// trunk over a river): the water beside its silhouette sees a quad that straddles the object, the
// clamped near side reads 0 and the wrap drew a white outline round it. A rock or a token that pokes
// through the surface is at most a few pixels nearer than the surface beside its waterline; an
// occluder nearer than this (meters of view depth, or three pixels' footprint when larger) loses the
// wrap, fully at three times it.
const float EDGE_FRONT_MIN_M = 0.12;
// The arcs round a token: how many, how many steps an expansion takes, the cycle (s).
const int RING_COUNT = 3;
const float RING_STEPS = 7.0;
const float RING_CYCLE_S = 2.1;
// The arcs of tokens near each other merge (a smooth minimum of the distances, m: the bridge
// between two tokens s apart forms at s / 2 - ln 2 * RING_MERGE_M), and the reach past the ring
// within which a token still adds to the minimum (m).
const float RING_MERGE_M = 0.12;
const float RING_MERGE_REACH = 0.6;


vec2 rot2(vec2 v, float c, float s) {
	return vec2(c * v.x - s * v.y, s * v.x + c * v.y);
}


vec4 cell_rand(vec2 c, float seed) {
	vec2 a = c + seed;
	return vec4(
		be_hash(a),
		be_hash(a + vec2(17.13, 5.71)),
		be_hash(a + vec2(3.37, 29.9)),
		be_hash(a + vec2(41.7, 13.1))
	);
}


// World-XZ flow at this fragment (water.gdshader's water_flow, term for term). Zero without a map.
vec2 water_flow(vec2 uv, mat4 model) {
	if (!water_flow_present) {
		return vec2(0.0);
	}
	vec2 f = texture(water_flow_map, uv).rg * 2.0 - 1.0;
	float speed = length(f);
	if (speed <= FLOW_DEAD_ZONE || speed > FLOW_MAX_VALID) {
		return vec2(0.0);
	}
	vec3 local_dir = vec3(f.x, 0.0, -f.y) / speed;
	vec2 world_dir = (model * vec4(local_dir, 0.0)).xz;
	float world_len = length(world_dir);
	if (world_len <= 0.0001) {
		return vec2(0.0);
	}
	return world_dir / world_len * speed * flow_strength * FLOW_SPEED_UNITS_PER_SEC;
}


// View-space position of the opaque scene behind the water at screen `uv`.
vec3 water_scene_view(vec2 uv, mat4 inv_projection) {
	float depth_raw = texture(depth_tex, uv).r;
	vec3 ndc = vec3(uv * 2.0 - 1.0, depth_raw);
	vec4 view = inv_projection * vec4(ndc, 1.0);
	return view.xyz / view.w;
}


// One layer of brush strokes at world point `p`: x the coverage (0..1), y the id of the stroke
// that covers it (for the caller's own hashes). A stroke is one lattice cell's: a jittered center,
// an angle of `dir` turned by up to `jitter` radians, laid tail to head, held and receded tail
// first over `boil` seconds, then the cell draws another (the seed changes at envelope 0). `flow`
// carries a living stroke downstream. `tilt_gate` (the reflected view direction) is non-zero for
// the glints: a cell's stroke is kept only where its own small tilt reflects the sun to the eye.
// 2 x 2 cells are looked at, chosen by the pixel's quadrant; the center range, the length and the
// drift keep every stroke inside its cell's reach (half the cell).
vec2 stroke_layer(
	vec2 p, vec2 dir, float jitter, vec2 flow, float seed, float cell, float density,
	float len, float half_thick, float boil, float px, vec3 tilt_gate
) {
#ifdef RED_J
	// Past the footprint limit the result is multiplied by 0 below: no cell is looked at.
	if (px >= p_px.y) {
		return vec2(0.0);
	}
#endif
	vec2 l = rot2(p, LATTICE_C, -LATTICE_S) / cell;
	vec2 b = floor(l);
	vec2 f = l - b;
	vec2 o = vec2(f.x < 0.5 ? -1.0 : 0.0, f.y < 0.5 ? -1.0 : 0.0);
	float best = 0.0;
	float best_id = 0.0;
	float soft = 0.035 + px * 1.5;
	for (int j = 0; j < 2; j++) {
		for (int i = 0; i < 2; i++) {
			vec2 c = b + o + vec2(float(i), float(j));
#ifdef RED_D
			// The same hashes as cell_rand, the density test first: a cell that draws nothing costs two.
			vec2 ha = c + seed;
			float hcx = be_hash(ha);
			float cyc = wt() / boil + hcx;
			float idx = floor(cyc);
			float ph = cyc - idx;
#ifdef FRZ_STROKE
			idx = floor(FRZ_CLOCK / boil + hcx);
#endif
			vec2 hb = (c + vec2(idx * 13.7, idx * 5.3)) + (seed + 3.0);
			float hrx = be_hash(hb);
			if (hrx >= density) {
				continue;
			}
			vec4 hc = vec4(hcx, be_hash(ha + vec2(17.13, 5.71)), be_hash(ha + vec2(3.37, 29.9)), be_hash(ha + vec2(41.7, 13.1)));
			vec4 hr = vec4(hrx, be_hash(hb + vec2(17.13, 5.71)), be_hash(hb + vec2(3.37, 29.9)), be_hash(hb + vec2(41.7, 13.1)));
#else
			vec4 hc = cell_rand(c, seed);
			float cyc = wt() / boil + hc.x;
			float idx = floor(cyc);
			float ph = cyc - idx;
			vec4 hr = cell_rand(c + vec2(idx * 13.7, idx * 5.3), seed + 3.0);
			if (hr.x >= density) {
				continue;
			}
#endif
			vec2 cw = rot2((c + 0.3 + 0.4 * hr.yz) * cell, LATTICE_C, LATTICE_S);
			cw += flow * ph * boil * 0.8;
			float ang = (hr.w - 0.5) * jitter;
			vec2 d = rot2(dir, cos(ang), sin(ang));
			vec2 rel = p - cw;
			float u = dot(rel, d);
			float v = dot(rel, vec2(-d.y, d.x));
			float stroke_len = len * (0.6 + 0.8 * hc.y);
			float hw = half_thick * (0.7 + 0.6 * hc.z);
			float half_len = 0.5 * stroke_len;
			if (abs(v) > hw * 1.6 || abs(u) > half_len + 0.1) {
				continue;
			}
			if (tilt_gate.y != 0.0 || tilt_gate.x != 0.0 || tilt_gate.z != 0.0) {
				// A glint: this cell's tilt (a small fixed random turn of the surface) must reflect
				// the sun toward the eye. tilt_gate is the eye's reflected direction.
				vec3 sun = normalize(foliage_sun.xyz);
				vec3 r = normalize(tilt_gate + vec3(hc.y - 0.5, 0.0, hc.z - 0.5) * 1.0);
				if (smoothstep(0.82, 0.97, dot(r, sun)) < hr.z) {
					continue;
				}
			}
			float grow = smoothstep(0.0, 0.3, ph);
			float recede = smoothstep(0.62, 1.0, ph);
			float a0 = -half_len + stroke_len * recede;
			float b0 = -half_len + stroke_len * grow;
			float seg = b0 - a0;
			if (seg <= 0.03) {
				continue;
			}
			float t = clamp((u - a0) / seg, 0.0, 1.0);
			float lens = 1.0 - 0.8 * (2.0 * t - 1.0) * (2.0 * t - 1.0);
			float hwu = hw * lens * min(1.0, seg / (stroke_len * 0.5));
			// The bitten edge: bristle bands along the stroke bite the sides and the ends.
			float bite = be_cut(vec2(u * 1.1 + hc.w * 40.0, v * 1.3)) * 0.4 * hw;
			float e_across = hwu + bite - abs(v);
			float e_along = min(u - a0, b0 - u) + bite * 1.5;
			float cov = smoothstep(0.0, soft, min(e_across, e_along));
			if (cov > best) {
				best = cov;
				best_id = c.x * 7.0 + c.y * 131.0 + idx;
			}
		}
	}
	// Past the footprint limit a stroke is under a few pixels: the wash carries the view.
	best *= 1.0 - smoothstep(p_px.x, p_px.y, px);
	return vec2(best, best_id);
}


void vertex() {
	// Water that stood here before rises from its old level to its own, from its start on the water
	// clock (a rise under its depth: the old surface stood over the bed). New water's surface stands
	// at its level: the fragment draws it only as it comes (arr_remaining). The field's tiles stand
	// at the map origin, so VERTEX.xz is the sample's map position.
	if (arr_on && p_clock < arr_end && CUSTOM1.y < FIELD_FLAG + 0.5) {
		ivec2 at = ivec2(round((VERTEX.xz - fld_origin) * fld_inv_step));
		if (texelFetch(fld_arr, at, 0).r < CUSTOM0.x) {
			VERTEX.y -= arr_left(at);
		}
	}
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_mp = VERTEX.xz;
	v_f0 = CUSTOM0;
	v_f1 = CUSTOM1;
	v_f2 = CUSTOM2;
	v_wg_depth = 1.0;
	if (wg_on) {
		// A live stroke's water tile (WaterGrid): the vertex stands at its layer's level; no custom
		// data, so it takes the depth-buffer path, as a plane does.
		ivec2 s = ivec2(UV + 0.5);
		int t = int(UV2.x + 0.5);
		ivec2 tile = ivec2(t % max(wg_tiles_x, 1), t / max(wg_tiles_x, 1));
		ivec2 local = clamp(s - tile * 64 + 1, ivec2(0), ivec2(65));
		vec2 lv = texelFetch(wg_layers, ivec3(local, t), 0).rg;
		VERTEX.y = lv.r;
		NORMAL = vec3(0.0, 1.0, 0.0);
		v_wg_depth = lv.g;
		UV = vec2(0.5);
		world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
		v_mp = VERTEX.xz;
	}
#ifdef RED_K
	v_wob = 1.0;
	if (CUSTOM1.y < FIELD_FLAG + 0.5) {
		v_wob = 0.7 + 0.6 * p_noise(vec3(world_pos.x * 0.16, wt() * 0.03, world_pos.z * 0.16));
	}
#endif
#ifdef RED_I
	// Any token disturbance active (a uniform array: read per vertex, not per fragment).
	float any_pt = 0.0;
	for (int i = 0; i < 8; i++) {
		any_pt = max(any_pt, step(0.5, water_disturbance_points[i].w));
	}
	v_rings = any_pt;
#endif
}


// Two-phase flow advection of a value-noise blob field (no stretching, no endless scroll): each
// phase lasts `period` seconds and travels `gain` times the flow.
float flow_blobs_t(vec2 p, vec2 flow, float scale, float seed, float period, float gain) {
	float ta = fract(wt() / period);
	float tb = fract(wt() / period + 0.5);
	vec2 qa = (p - flow * ta * period * gain) / scale;
	vec2 qb = (p - flow * tb * period * gain) / scale;
	float na = p_noise(vec3(qa.x, seed + floor(WT_BLOB / period) * 3.1, qa.y));
	float nb = p_noise(vec3(qb.x, seed + 1.7 + floor(WT_BLOB / period + 0.5) * 3.1, qb.y));
	float wa = 1.0 - abs(2.0 * ta - 1.0);
	// The phases hand over by shrinking and growing, the larger of the two (a linear mix of two
	// fields read as translucent discs wherever the thresholded white crossed the handover).
	return max(na * (0.65 + 0.35 * wa), nb * (0.65 + 0.35 * (1.0 - wa)));
}


// A fall's blobs, along its stroke's arc: the timing the approved falls were drawn with.
float flow_blobs(vec2 p, vec2 flow, float scale, float seed) {
	return flow_blobs_t(p, flow, scale, seed, 2.4, 1.3);
}


void fragment() {
	if (wg_on) {
		// A live stroke's tile: dry here, or the painted field draws this sample already.
		ivec2 at = ivec2(round((v_mp - fld_origin) * fld_inv_step));
		ivec2 dim = textureSize(fld_a, 0);
		bool drawn = all(greaterThanEqual(at, ivec2(0))) && all(lessThan(at, dim))
			&& texelFetch(fld_a, at, 0).r > 0.0;
		if (v_wg_depth <= 0.003 || drawn) {
			discard;
		}
	}
	vec2 p = world_pos.xz;
	float world_units_per_pixel = length(fwidth(p)) + 0.0001;
	bool fine = !water_quality_skip_fine_detail;

	// ---- Flow -------------------------------------------------------------------------------
	vec2 flow_ws = water_flow(UV, MODEL_MATRIX);
	float flow_speed = length(flow_ws);
	vec2 wind_flat = wind_dir.xy;
	wind_flat = dot(wind_flat, wind_flat) > 0.0001 ? normalize(wind_flat) : vec2(1.0, 0.0);
	float flow_k = smoothstep(FLOW_DEAD_ZONE, 0.1, flow_speed);
	// The lie of a brush stroke: the wind on still water, the flow map's direction on a river, a
	// blend between. It is only ever used relative to a mark's own center (a stroke's cell, a
	// token), never times a map position. Where the flow opposes the wind the blend cancels and
	// has no direction: dir_k is how well it is defined, and a stroke shrinks to nothing with it
	// instead of flipping across a contour.
	vec2 dir_raw = mix(wind_flat, flow_speed > 0.0 ? flow_ws / flow_speed : wind_flat, flow_k);
	vec2 dir = dot(dir_raw, dir_raw) > 1e-8 ? normalize(dir_raw) : wind_flat;
	vec2 across_dir = vec2(-dir.y, dir.x);
	float dir_k = smoothstep(0.05, 0.45, length(dir_raw));
	// A fall's own frame (cards painter-water-frames, -finish): the owning stroke's arc (uf) and
	// signed lateral coordinate (across_u), read only inside a fall's zone (fz: 1 on a face, at its
	// brink and over its foot, 0 on the flat) and there in the approved fall's own terms, unchanged:
	// blended by the stroke's weight (has_u) with the world projection on the flow's direction and
	// the drop. Everything outside the zone is in the world frame and reads none of the three.
	float across_u = dot(p, across_dir);
	float uf = dot(p, dir) - FLOW_DROP_K * world_pos.y;
	float has_u = 0.0;
	float fz = 0.0;
	// 1 where the field holds a foot coordinate at all (within its range of a fall's foot).
	float foot_near = 0.0;

	// ---- The bed under the water --------------------------------------------------------------
#ifdef ABL_NODEPTH
	float bed_raw = 5.0;
	float bed_depth = 5.0;
	float ground_like = 1.0;
	float column_raw = 1.0;
#else
	float water_surface_depth = -VERTEX.z;
	vec3 scene_view = water_scene_view(SCREEN_UV, INV_PROJECTION_MATRIX);
	// Negative where the scene is nearer than the surface: an opaque object in front of the water.
	float bed_raw = -scene_view.z - water_surface_depth;
	float bed_depth = max(bed_raw, 0.0);
	float ground_like = 1.0;
#ifdef RED_A
	// The field surface reads its own column and takes no part of the ground test: skip both.
	bool fieldv0 = v_f1.y < FIELD_FLAG + 0.5;
	float column_raw = 0.0;
	if (!fieldv0) {
		if (shore_ground_gate > 0.0) {
			vec3 scene_normal = cross(dFdx(scene_view), dFdy(scene_view));
			vec3 up_view = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
			float upness = abs(dot(normalize(scene_normal + vec3(1e-6)), up_view));
			ground_like = mix(1.0, smoothstep(0.35, 0.65, upness), shore_ground_gate);
		}
		vec3 bed_world = (INV_VIEW_MATRIX * vec4(scene_view, 1.0)).xyz;
		column_raw = max(world_pos.y - bed_world.y, 0.0);
	}
#else
	if (shore_ground_gate > 0.0) {
		vec3 scene_normal = cross(dFdx(scene_view), dFdy(scene_view));
		vec3 up_view = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
		float upness = abs(dot(normalize(scene_normal + vec3(1e-6)), up_view));
		ground_like = mix(1.0, smoothstep(0.35, 0.65, upness), shore_ground_gate);
	}
	vec3 bed_world = (INV_VIEW_MATRIX * vec4(scene_view, 1.0)).xyz;
	float column_raw = max(world_pos.y - bed_world.y, 0.0);
#endif
#endif
	bool fieldv = v_f1.y < FIELD_FLAG + 0.5;
// The field's channels at this fragment: per vertex (the old way) or bicubic from the textures (S1).
vec4 fa = v_f0;
#ifndef ABL_NOFETCH
if (fieldv) {
	vec2 tc = (v_mp - fld_origin) * fld_inv_step + 0.5;
	if ((shade_opt & 1) != 0) {
		fa = fld_cubic(fld_a, tc);
	}
}
#endif
	// Arriving water: its depth over the bed is what has come so far, per pixel (0 still to come
	// everywhere else). Where that is under the bed nothing is drawn (arr_a, at the end): the edge
	// of new water is where its rising level meets the bed, and travels with the front.
	float arr_rem = 0.0;
	if (arr_on && p_clock < arr_end && fieldv) {
		arr_rem = arr_remaining(v_mp);
	}
	fa.x -= arr_rem;
	// Receding water (a drop, arr_rem under 0: card fall-recede) fades out by the same edge as its
	// shown depth sinks under the bed; water that stays wet never reaches it.
	float arr_a = arr_rem != 0.0 ? smoothstep(-ARR_EDGE_M, 0.0, fa.x) : 1.0;
	float posterize = POSTERIZE * (1.0 - smoothstep(0.0, ARR_SOFT_M, arr_rem));
	// ---- Foot rule (card painter-water-foot-spike) -----------------------------------------------
	// fd: the signed arc distance to the fall's foot (negative on the face, positive in the plunge
	// pool), foot_v 1 where the field holds one. ONE coordinate shared by the face and the pool, so
	// no rule ends on a line: the rules below are smooth functions of it.
	// The stroke frame's texel (fld_b) is fetched once: here for the foot, and the fall's white
	// below reuses it.
	vec4 fb_held = vec4(0.0);
	bool fb_have = false;
	float fd = 9.0;
	float foot_in = 0.0;
	float foot_w = 0.0;
	// The mesh flags the vertices within the foot's range (CUSTOM1.z): the fetch is made only there,
	// whatever the energy, so the plunge pool of a fall into a pond (no energy of its own) has a foot.
	if (fieldv && v_f1.z > 0.02) {
		vec4 fbf = texture(fld_b, ((v_mp - fld_origin) * fld_inv_step + 0.5) / fld_dim);
		fb_held = fbf;
		fb_have = true;
		across_u = mix(across_u, v_f1.x, smoothstep(0.2, 0.9, fbf.g));
		float foot_v = smoothstep(0.2, 0.9, fbf.a);
		fd = fbf.b / max(fbf.a, 0.001);
		// The fall's zone: whole wherever a foot rule can draw (the foot's weight above nothing),
		// from the brink to the veil's end, and faded out along the foot coordinate past both.
		foot_near = smoothstep(0.05, 0.2, fbf.a);
		fz = foot_near
			* (1.0 - smoothstep(FALL_DOWN_M, FALL_DOWN_M + FALL_FADE_M, fd))
			* smoothstep(-FALL_UP_M - FALL_FADE_M, -FALL_UP_M, fd);
		// The white floor is whole 0.3 m above the foot (a lower face of broken water, not a glass
		// window with columns reaching the foot): the foot's last stretch holds no column edge to step
		// across. The line it starts on is broken by a slow noise across the flow (a straight band
		// reads as a slab).
		float fd_in = fd + (wn_x(across_u * 1.3, 3.0, 8.0) - 0.5) * 0.5;
		foot_in = smoothstep(-FOOT_FACE_M, -0.2, fd_in) * foot_v;
		// The veil reaches FOOT_VEIL_M below the foot and fades over all of it (the squared smoothstep:
		// a soft tail, no edge to cross).
		float veil_t = 1.0 - smoothstep(-0.2, FOOT_VEIL_M, fd);
		foot_w = foot_in * veil_t * veil_t * (3.0 - 2.0 * veil_t);
	}
	float curtain = 0.0;
	float path_k = 1.0;
	if (fieldv) {
		// The model's own plumb column at this point of the surface, whatever the camera sees; the
		// wash reads it along the view ray (the path through the water): a plumb column of a
		// pond's meter is a meter of water from above and several from the side.
		column_raw = max(fa.x, 0.0);
		ground_like = 1.0;
		curtain = smoothstep(0.05, 0.9, fa.w);
		// A face is a fall's whatever the foot coordinate's range.
		fz = max(fz, smoothstep(0.0, 0.05, curtain));
		vec3 view_world = (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz;
		path_k = 1.0 / clamp(abs(view_world.y), VIEW_SHARE_MIN, 1.0);
		// A film (the marks' film share: water the dug bed no longer holds, a map error WaterField
		// reports as an event) draws as mid-depth water, not as the few centimeters it is: the
		// shallow band drew a pale teal glaze across a plunge pool.
		float film = clamp(v_f2.y, 0.0, 1.0);
#ifdef ABL_NOFILMW
		film = 0.0;
#endif
		column_raw = mix(column_raw, max(column_raw, FILM_COLUMN_M / path_k), film);
	}
	// Anything that is not ground under the water (a reed blade, a token's leg) reads as deep.
	float column = mix(1.0, column_raw * path_k, ground_like);
	// A curtain's column is the drop under it: it reads as the river's mid glass, not the deep.
	column = mix(column, 0.55, curtain);
if (fieldv && (shade_opt & 4) != 0) {
	// A pool (water with body, far from every bank) reads deep like main's: the pale shallow band
	// belongs to the rim, not to the middle of a 0.3 m pool.
	// A narrow pool (a stream's lower pool, a meter across) has no middle 0.5 m from every bank: the
	// floor engages from a rim of a few centimeters, so it reads deep like the wide ones.
	// The floor comes on with the shore distance, and the wash posterizes the column: on a distance
	// taken as it is the pale rim ended on a contour of the shore distance, a ruled band of one
	// width along every straight shore, a pale block with square corners where a swell of the lap
	// ended it (card painter-water-edges). The distance is stretched by a slow noise fixed in the
	// world, so the shallows are lobes of uneven width that hold still like a bed does. A fall's
	// zone keeps the plain distance (the approved falls); ABL_POOLRULED puts it back everywhere.
	float rim_z = fa.z;
#ifndef ABL_POOLRULED
	if (fa.z < POOL_RIM_FAR_M) {
		rim_z *= mix(POOL_RIM_LO + POOL_RIM_VAR * wn_xz(p * POOL_RIM_FREQ, 13.0), 1.0, fz);
	}
#endif
	float pool_k = smoothstep(0.04, POOL_RIM_M, rim_z) * smoothstep(0.02, 0.08, fa.x) * (1.0 - curtain);
	// The floor follows the water's own depth (a column per meter of depth past the first 6 cm, up to
	// the pool's): a 0.17 m stream pool already reads deep, a lip's few centimeters stay shallow, so
	// the floor does not step the lip and thin water by a bank keeps its pale rim.
#ifndef ABL_NOPOOLFLOOR
	column = max(column, min(max(fa.x - 0.06, 0.0) * POOL_DEPTH_K, POOL_COLUMN_M) * pool_k);
#endif
#ifndef ABL_POOLSLOT
	// Below a fall the carve digs a slot that shallows to the next lip: its raw depth put the deep
	// band over the bed as a dark wedge narrowing downstream (card painter-water-wash; the depth
	// along st_o's pool runs 1.25 m at the foot to 0.2 m at the next lip, and the wedge was its
	// 0.75 m contour). There the wash reads one body (the floor) and a soft heart away from the
	// banks, so the pool is one luminous water with a deeper middle, whatever the dig's shape.
	float plunge = foot_near * smoothstep(0.0, PLUNGE_IN_M, fd) * pool_k;
	float heart = smoothstep(PLUNGE_HEART_LO_M, PLUNGE_HEART_HI_M, fa.z)
		* smoothstep(PLUNGE_HEART_D0_M, PLUNGE_HEART_D1_M, fa.x)
		* (1.0 - smoothstep(PLUNGE_HEART_END.x, PLUNGE_HEART_END.y, fd));
	float body = min(max(fa.x - 0.06, 0.0) * POOL_DEPTH_K, POOL_COLUMN_M);
	column = mix(column, body + PLUNGE_HEART_COLUMN_M * heart, plunge);
#endif
}
	// Where a river leaves the map the terrain's bed and the channel patch's meet in a crease: the low
	// column there drew a row of white dabs (the depth-slope wrap), a vertical strip of ice rim and a
	// dip in the wash's alpha across the river (painter-edges2). The shore effects keyed to a shallow
	// column fade out towards the map's edge, on either side (p_exit: set with the river's ribbon,
	// SkirtExits.ribbon_material). The ramp is long (0.3 to 2.2 m): over a meter it read as a step where
	// the bank foam and the pale shallows thicken as the fade begins (painter-water-edge3).
	float edge_band = 1.0;
	if (p_exit) {
		float edge_sd = max(abs(p.x) - skirt_half_extent.x, abs(p.y) - skirt_half_extent.y);
		edge_band = smoothstep(0.3, 2.2, abs(edge_sd));
	}

	// ---- The wash -----------------------------------------------------------------------------
#ifdef ABL_NOWOB
	float wob = 1.0;
#else
#ifdef RED_K
	// The field's mesh carries it per vertex (a 6 m noise on a 0.25 m grid: the interpolation is
	// within 1e-3 of the noise); every other surface takes it per fragment.
	float wob = fieldv ? v_wob : 0.7 + 0.6 * p_noise(vec3(p.x * 0.16, wt() * 0.03, p.y * 0.16));
#else
	float wob = 0.7 + 0.6 * p_noise(vec3(p.x * 0.16, wt() * 0.03, p.y * 0.16));
#endif
#endif
	float s = column / wob;
	float m1 = mix(smoothstep(BAND_1 - 0.04, BAND_1 + 0.04, s), smoothstep(BAND_1 - 0.3, BAND_1 + 0.3, s), 1.0 - posterize);
	float m2 = mix(smoothstep(BAND_2 - 0.06, BAND_2 + 0.06, s), smoothstep(BAND_2 - 0.5, BAND_2 + 0.5, s), 1.0 - posterize);
	vec3 wash = mix(mix(p_shallow, p_mid, m1), p_deep, m2);
	float wash_a = mix(mix(ALPHA_SHALLOW, ALPHA_MID, m1), 1.0, m2) * p_opacity;
	// A flat sky tint rising with the angle off the vertical: the water is not a mirror.
	vec3 up_v = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	float graze = pow(1.0 - clamp(dot(up_v, VIEW), 0.0, 1.0), 3.0);
	wash = mix(wash, p_sky, graze * 0.55);
	// The wash fades in over the first centimeters: a wet edge, not a plane ending on the shore.
	float shoreline = shore_fade_depth > 0.0 ? smoothstep(0.0, shore_fade_depth * 0.8, column) : 1.0;
	if (fieldv) {
		// The waterline is the depth's zero contour: fade over its first centimeters of horizontal
		// distance too, so a steep bank does not end the wash on a hard line.
		shoreline = min(smoothstep(0.0, 0.05, fa.x), smoothstep(0.0, 0.14, fa.z));
#ifndef ABL_NOFILMA
		wash_a = max(wash_a, p_opacity * FILM_ALPHA * (1.0 - smoothstep(0.045, 0.1, fa.x)));
#endif
		// The thin water a bank sheds (the marks' bank share, WaterField's spill beyond the channel)
		// draws from a few centimeters' depth: it read as a pale shelf standing out from the bank.
		float bank_spill = clamp(v_f2.z, 0.0, 1.0);
#ifdef ABL_NOBANKW
		bank_spill = 0.0;
#endif
		shoreline = min(shoreline, mix(1.0, smoothstep(0.05, 0.22, fa.x), bank_spill));
		shoreline = max(shoreline, curtain);
	}
#ifdef DBG_BODY
	// The debug view's channels (DBG_BODY below); black where the body's block does not run.
	vec3 dbg_body = vec3(0.0);
#endif
	// The painted body (a fall's zone keeps its own wash).
	if (fieldv && fz < 1.0) {
		float keep = fz;
		float d0 = max(fa.z, 0.0);
		// The water's half-width within 1.6 m of a shore: the shore's outward direction (down the
		// shore distance's gradient, two taps), then one tap BODY_PROBE_M inward, which reads
		// d + BODY_PROBE_M on wide water and falls back past a narrow body's middle.
		vec2 tcb = (v_mp - fld_origin) * fld_inv_step + 0.5;
		float half_w = 9.0;
		if (fa.z < 1.6) {
			vec2 rb = 0.5 * fld_inv_step;
			float zx = texture(fld_a, (tcb + vec2(rb.x, 0.0)) / fld_dim).b;
			float zz = texture(fld_a, (tcb + vec2(0.0, rb.y)) / fld_dim).b;
			vec2 g = vec2(zx - fa.z, zz - fa.z);
			float gl = length(g);
			if (gl > 1e-4) {
				vec2 out_d = -g / gl;
				float d_in = texture(fld_a, (tcb - out_d * BODY_PROBE_M * fld_inv_step) / fld_dim).b;
				half_w = 0.5 * (d0 + BODY_PROBE_M + min(d_in, d0 + BODY_PROBE_M));
			}
		}
		// The body: on wide water (a pond, a broad river) a light turquoise shallow band is its own
		// shape, from the waterline to a wandering BODY_RIM_M (sooner where the bed drops past about
		// 0.12 m), then one step into the mid and deep body, one luminous water; a narrow stream or a
		// ford keeps today's bands (its gravel under a thin wash).
		float px_a = world_units_per_pixel;
		float wide_w = smoothstep(0.9, 1.6, half_w);
		float r_in = BODY_RIM_M.x + BODY_RIM_M.y * wn_xz(p * 0.8, 29.0);
		float rim_e = 0.025 + px_a;
		float in_body = max(smoothstep(r_in - rim_e, r_in + rim_e, d0), smoothstep(0.1, 0.14, fa.x));
		float wide = wide_w * in_body;
		float s_a = max(s, (BAND_1 + 0.12) * wide);
		float m1a = mix(smoothstep(BAND_1 - 0.04, BAND_1 + 0.04, s_a), smoothstep(BAND_1 - 0.3, BAND_1 + 0.3, s_a), 1.0 - posterize);
		float m2a = mix(smoothstep(BAND_2 - 0.06, BAND_2 + 0.06, s_a), smoothstep(BAND_2 - 0.5, BAND_2 + 0.5, s_a), 1.0 - posterize);
		vec3 body_c = mix(mix(mix(p_shallow, p_mid, m1a), p_deep, m2a), p_sky, graze * 0.55);
		float body_a = max(mix(mix(ALPHA_SHALLOW, ALPHA_MID, m1a), 1.0, m2a) * p_opacity, wash_a * (1.0 - wide));
		// Narrow water: the bed under clear water, the warm sand at the waterline under a light glaze,
		// then a turquoise over the first centimeters, then today's bands by the column (with its pool
		// floor) or at the latest 0.12 to 0.35 m from the shore (round 2, unchanged).
		float sz = d0 * (0.7 + 0.6 * wn_xz(p * 0.8, 29.0));
		float thin = smoothstep(0.0, 0.08, column);
		vec3 wash_b = mix(p_bed, mix(p_shallow, p_mid, 0.35), thin);
		float wash_ab = mix(0.4, 0.55, thin) * p_opacity;
		float deep_t = max(smoothstep(0.06, 0.2, column), smoothstep(0.12, 0.35, sz));
		wash_b = mix(wash_b, body_c, deep_t);
		wash_ab = mix(wash_ab, body_a, deep_t);
		// Wide water: the shallow band is one flat light turquoise at near-solid alpha (round 2's
		// sand-to-turquoise ramp under a half glaze read as a pale haze blurring into the beach), and
		// the waterline is a short step on the shore distance alone (the depth's 5 cm fade spread over
		// 0.2 m of a low beach): the water meets the sand on a resolved edge.
		wash_b = mix(wash_b, mix(BODY_RIM_TINT * mix(p_shallow, p_mid, 0.3), body_c, in_body), wide_w);
		wash_ab = mix(wash_ab, mix(BODY_RIM_ALPHA * p_opacity, body_a, in_body), wide_w);
		shoreline = mix(shoreline, smoothstep(0.0, BODY_EDGE_M + 1.5 * px_a, fa.z), wide_w * (1.0 - keep));
		// (The probe's far-bank reflection band, read from the drawn bank's height and the screen's
		// color, showed on no shore of the test maps and cost a screen copy: removed, board item 51.)
#ifdef DBG_BODY
		dbg_body = vec3(wide_w, in_body, clamp(half_w / 3.0, 0.0, 1.0));
#endif
		wash = mix(wash_b, wash, keep);
		wash_a = mix(wash_ab, wash_a, keep);
	}
	wash_a *= mix(1.0, shoreline, ground_like * edge_band);

	// ---- Tokens: arcs, the wake and the open water they punch in ice -------------------------------
	float ring_cov = 0.0;
	float wake_cov = 0.0;
	float open_water = 1.0;
	float ring_r = max(disturbance_ripple_radius, 0.3);
	// The tokens' arcs are drawn once, round all of them: each token adds exp(-d / RING_MERGE_M) and
	// its direction (weighted alike), and the arcs are contours of the smooth minimum of the
	// distances, -RING_MERGE_M * log(sum). One token alone draws as before (the sum of one term is
	// its own distance and direction); tokens closer than about two radii share one set of arcs, a
	// soft peanut round the pair or the group, instead of three rings each crossing the others'
	// (card painter-water-rings; ABL_RINGSTACK puts each token's own rings back).
	float ring_e = 0.0;
	vec2 ring_dir = vec2(0.0);
#ifdef ABL_NORINGS
	for (int i = 0; i < 0; i++) {
#elif defined(RED_I)
	for (int i = 0; i < (v_rings > 0.5 ? 8 : 0); i++) {
#else
	for (int i = 0; i < 8; i++) {
#endif
		if (water_disturbance_points[i].w < 0.5) {
			continue;
		}
		vec2 to_point = p - water_disturbance_points[i].xy;
		float dist = length(to_point);
		float along = 0.0;
		float across = dot(to_point, across_dir);
		float sdist = dist;
		if (flow_speed > 0.0) {
			along = dot(to_point, dir);
			float stretched = along > 0.0 ? along / (1.0 + WAKE_STRETCH * flow_speed) : along;
			sdist = length(vec2(stretched, across));
		}
		open_water *= smoothstep(0.45, 0.95, sdist);
#ifndef ABL_RINGSTACK
		if (sdist < ring_r + RING_MERGE_REACH) {
			float e = exp(-sdist / RING_MERGE_M);
			ring_e += e;
			ring_dir += e * to_point / max(dist, 1e-4);
		}
#endif
		if (sdist > ring_r) {
			continue;
		}
#ifdef ABL_RINGSTACK
		float ang = atan(to_point.y, to_point.x);
		for (int k = 0; k < RING_COUNT; k++) {
			float cyc = wt() / RING_CYCLE_S + float(k) / float(RING_COUNT);
			float ph = fract(cyc);
			float stepped = floor(ph * RING_STEPS) / RING_STEPS;
			float rr = mix(0.3, ring_r, stepped);
			// Broken: a gap pattern by angle that changes with each expansion. The pattern is read
			// round a circle of the noise (the direction, not the angle): on the angle it had a seam
			// where atan wraps, a straight line from the token against the world's x axis that cut
			// every arc crossing it square (card painter-water-edges-2; ABL_RINGSEAM puts it back).
#ifdef ABL_RINGSEAM
			float gap = be_n2(vec2(ang * 1.7 + float(k) * 9.1, floor(cyc) * 3.7 + float(k)));
#else
			float gap = be_n2(to_point / max(dist, 1e-4) * 1.7 + vec2(float(k) * 9.1, floor(cyc) * 3.7 + float(k)));
#endif
			float arc = smoothstep(0.32, 0.45, gap);
			float body = 1.0 - smoothstep(0.035, 0.07 + world_units_per_pixel, abs(sdist - rr));
			ring_cov = max(ring_cov, body * arc * (1.0 - stepped));
		}
#endif
		if (flow_speed > 0.0 && along > 0.0) {
			// The wake downstream, in the flow's frame: WAKE_LANES soft streaks, each a lens that
			// tapers to a point at both ends, in lanes that fan out from the thing's sides. A streak
			// is drawn, not cut out of a noise: its half-width is a parabola along the lane (a point
			// at each end), it drifts downstream over its life and fades in and out, so it has no end
			// face and no parallel sides; the lanes' lives are a third of a cycle apart, so two stand
			// at any time. What stood here was a thresholded noise stretched 4:1 along the flow
			// (cells 0.17 m across, 0.7 m long: longer than the teardrop, so each dash kept one width
			// from end to end) whose pulse was hashed per 0.2 m column: pale bars with straight
			// parallel sides, a rectangle each (card painter-water-edges; ABL_WAKEBANDS puts it back).
			float start = smoothstep(0.0, 0.3, along * flow_speed);
#ifdef ABL_WAKEBANDS
			float lobe = (1.0 - smoothstep(0.0, ring_r, sdist)) * start;
			float pulse = 0.5 + 0.5 * sin(wt() * 2.3 + be_n2(vec2(floor(across * 5.0), 3.0)) * 6.28);
			float dash = smoothstep(0.55, 0.7, be_n2(vec2(across * 6.0, along * 1.4)) * pulse + 0.15);
			wake_cov = max(wake_cov, lobe * dash);
#else
			float wake_t = along / (ring_r * (1.0 + WAKE_STRETCH * flow_speed));
			float lane = across / (ring_r * (WAKE_FAN_NEAR + (WAKE_FAN_FAR - WAKE_FAN_NEAR) * wake_t));
			float lane_id = clamp(floor(lane + 0.5), -1.0, 1.0);
			float lane_f = min(2.0 * abs(lane - lane_id), 1.0);
			float ridge = 1.0 - lane_f * lane_f;
			float lane_h = p_hash(vec3(lane_id, float(i), 7.0));
			float life = fract(wt() * WAKE_RATE + (lane_id + 1.0) / WAKE_LANES + lane_h * 0.2);
			float along_k = (wake_t - mix(0.22, 0.7, life)) / (0.2 + 0.12 * lane_h);
			float half_w = WAKE_WIDTH * max(1.0 - along_k * along_k, 0.0);
			float streak = smoothstep(1.0 - half_w, 1.0 - half_w + WAKE_SOFT, ridge);
			// The streak comes and goes by its cover, at its full shape: thinned by its life as
			// well, a young or dying streak was a hairline down the lane's middle.
			streak *= WAKE_PEAK * smoothstep(0.0, 0.6, sin(life * 3.14159));
			wake_cov = max(wake_cov, streak * start * (1.0 - smoothstep(0.6, 1.0, sdist / ring_r)));
#endif
		}
	}
	if (ring_e > 0.0) {
		float sdist = -RING_MERGE_M * log(ring_e);
		// The direction is the weighted mean, not normalized: where two tokens' pulls cancel (the
		// saddle between them) it shrinks towards the noise's center instead of jumping, so the gap
		// pattern stays continuous across the join.
		vec2 gap_dir = ring_dir / ring_e;
		for (int k = 0; k < (sdist < ring_r ? RING_COUNT : 0); k++) {
			float cyc = wt() / RING_CYCLE_S + float(k) / float(RING_COUNT);
			float ph = fract(cyc);
			float stepped = floor(ph * RING_STEPS) / RING_STEPS;
			float rr = mix(0.3, ring_r, stepped);
			// Broken: a gap pattern round a circle of the noise (the direction, not the angle: on
			// the angle it had a seam where atan wraps, card painter-water-edges-2) that changes with
			// each expansion.
			float gap = be_n2(gap_dir * 1.7 + vec2(float(k) * 9.1, floor(cyc) * 3.7 + float(k)));
			float arc = smoothstep(0.32, 0.45, gap);
			float body = 1.0 - smoothstep(0.035, 0.07 + world_units_per_pixel, abs(sdist - rr));
			ring_cov = max(ring_cov, body * arc * (1.0 - stepped));
		}
	}
#ifdef ABL_NORINGCOV
	ring_cov = 0.0;
#endif
#ifdef ABL_NOWAKE
	wake_cov = 0.0;
#endif

	// ---- Ice --------------------------------------------------------------------------------
	float ice_k = 0.0;
	// The lid's two soft shapes (card painter-water-still): where the snow thins to clear ice, and a
	// drift. What stood here was a Voronoi crack network (1.9 m cells, gated by a 2.5 m noise over
	// about half the lid): every cell's edge drew, so a frozen pond read as a polygon wireframe.
	float ice_clear = 0.0;
	float ice_drift = 0.0;
#ifdef ABL_NOICE
	if (false) {
#else
	if (p_ice_amt > 0.001) {
#endif
		float still = 1.0 - smoothstep(0.03, 0.12, flow_speed);
		float rim = (1.0 - smoothstep(0.12, 0.5, column)) * edge_band;
		float want = p_ice_amt * max(still, rim * 0.9);
		float edge_noise = (wn_xz(p * 0.7, 1.0) - 0.5) * 0.3;
		ice_k = smoothstep(0.35, 0.55, want + edge_noise) * open_water;
		if (fine && ice_k > 0.01) {
			ice_clear = smoothstep(ICE_CLEAR_LO, ICE_CLEAR_LO + ICE_SOFT, wn_xz(p * ICE_CLEAR_F, 5.0));
			ice_drift = smoothstep(ICE_DRIFT_LO, ICE_DRIFT_LO + ICE_SOFT, wn_xz(p * ICE_DRIFT_F, 9.0));
		}
	}

	// ---- Strokes ----------------------------------------------------------------------------
	vec3 ice_col = mix(p_ice, mix(p_ice, p_lit, ICE_CLEAR_TINT), ice_clear);
	ice_col = mix(ice_col, p_foam, ice_drift * ICE_DRIFT_LIFT);
	vec3 x = mix(wash, ice_col, ice_k);
	float a = mix(wash_a, 0.96, ice_k);
	float live = (1.0 - ice_k) * smoothstep(0.08, 0.4, column) * (1.0 - curtain);
	float px = world_units_per_pixel;
	// Still water calms (card painter-water-still): fewer, longer strokes laid almost parallel to the
	// wind, drifting gently with it, and the dark layer thinned. It took 1.9 times the river's share
	// at up to 32 degrees off the wind, two layers, light and dark: nearly every 2.4 m cell held a
	// dash, and a lake read as confetti. Moving water (flow_k 1) is unchanged.
	float calm = 1.0 - flow_k;
	float jitter = mix(CALM_JITTER, 0.4, flow_k);
	float share = p_strokes * mix(1.0, CALM_SHARE, calm);
	vec2 stroke_flow = flow_ws + wind_flat * (CALM_DRIFT * calm);
	float thick = mix(1.0, CALM_THICK, calm);
	// Where nothing of a stroke shows (live 0: the wet edge, a fall's face) no layer is looked at.
#ifdef RED_E
	bool live_on = live > 0.0;
#else
	bool live_on = true;
#endif
	vec2 la = vec2(0.0);
	// A stroke shortens to nothing where the flow map's direction is a blend that cancels (two
	// rivers meeting head on), so no stroke is drawn along a direction that does not exist. Inside
	// a fall's zone the strokes are the approved fall's, unchanged.
	float len_in = p_stroke_len * mix(dir_k, 1.0, fz) * mix(1.0, CALM_LEN, calm);
#ifndef ABL_NOSTROKE_A
	if (live_on) {
		la = stroke_layer(p, dir, jitter, stroke_flow, 1.0, CELL, share, len_in, 0.11 * thick, p_boil, px, vec3(0.0));
	}
#endif
	x = mix(x, p_lit, la.x * live);
	a = max(a, la.x * live * 0.9);
#ifdef ABL_NOSTROKE_B
	if (false) {
#else
	if (fine && live_on) {
#endif
		vec2 lb = stroke_layer(
			p, dir, jitter, stroke_flow, 9.0, CELL * 1.13, share * mix(0.8, CALM_DARK_SHARE, calm), len_in * 1.2,
			0.13 * thick, p_boil * 1.3, px, vec3(0.0)
		);
		float lbk = lb.x * live * mix(1.0, CALM_DARK_K, calm);
		x = mix(x, p_shade, lbk * 0.85);
		a = max(a, lbk * 0.95);
	}
	// The plunge's wash: aerated water, a milky glaze over the lower face and the pool below the foot,
	// strongest at the foot and gone by FOOT_VEIL_M, the same coordinate the glass color uses. It
	// tints and thickens the water but never covers it: the pool's blue stays under it.
#ifndef ABL_NOVEIL
	x = mix(x, mix(p_lit, p_foam, 0.4), foot_w * 0.24);
	a = max(a, foot_w * 0.48);
#endif
	// Card river-curtain: a face is aerated water by its geometry (the curtain share), a milky body
	// under its white columns, so water hanging over a drop never reads as clear glass with the cliff
	// showing through it, however deep it stands there (a forming fall's sheet stood a meter off its
	// face: a glassy box with white outlines for 0.2 s).
	float face_settle = smoothstep(FACE_SETTLE_LO, FACE_SETTLE_HI, clamp(fa.y * p_white, 0.0, 1.0));
	float face_body = curtain * p_face_geo * mix(1.0, FACE_BODY_SETTLED, face_settle);
	// (card river-milk: the forming face milky, the settled one luminous teal; see FACE_SETTLE_*)
	vec3 face_tone = mix(mix(p_lit, p_foam, FACE_BODY_FOAM), mix(p_lit, p_shallow, FACE_TEAL_SHALLOW), face_settle);
	x = mix(x, face_tone, face_body * FACE_BODY_TINT);
	a = max(a, face_body * FACE_BODY_A);

	// ---- Whites -----------------------------------------------------------------------------
	float foam_k = clamp(foam_strength, 0.5, 1.5);
	// The lap ribbon, in the iso-depth frame: the gradient of the column in world XZ points
	// toward the deeper water; the horizontal distance from the shore is the column over its slope.
	vec2 dpx = dFdx(p);
	vec2 dpy = dFdy(p);
	float det = dpx.x * dpy.y - dpx.y * dpy.x;
	vec2 grad = vec2(0.0);
#ifdef RED_J
	// The field takes its slope and distance from its textures below: no gradient of the column.
	if (!fieldv && abs(det) > 1e-9) {
#else
	if (abs(det) > 1e-9) {
#endif
		float dcx = dFdx(column_raw);
		float dcy = dFdy(column_raw);
		grad = vec2(dcx * dpy.y - dcy * dpx.y, dcy * dpx.x - dcx * dpy.x) / det;
	}
	float slope = max(length(grad), 0.06);
	float d_h = column_raw / slope;
	float shore_foam = 0.0;
	float d_wob = 0.0;
	// Far from the waterline (past the widest reach of the lap and of the outer dashes, wobble and
	// pixel footprint included) a field fragment has no shore white: its noises are not read.
#ifdef RED_B
	if (!fieldv || fa.z <= p_foam_w * 1.6 + 0.14 + world_units_per_pixel + LAP_WOBBLE_M * 0.5) {
#else
	if (true) {
#endif
	if (fieldv) {
		// The true horizontal distance to the contour, smooth across triangles, and the bank's mean
		// slope from it (depth over that distance: smooth too, where the triangle's own gradient
		// jumps from one to the next).
		// The contour follows the 0.25 m grid: a slow wobble in it breaks the straight, square runs
		// of the ribbon into brush-edged ones.
		d_wob = (wn_xz(p * 3.0, 6.0) - 0.5) * LAP_WOBBLE_M;
		d_h = max(fa.z + d_wob, 0.0);
		slope = clamp(max(fa.x, 0.0) / max(fa.z, 0.03), 0.06, 3.0);
	}
	float lap_w = p_foam_w * (0.8 + 0.25 * sin(wt() * 1.1 + wn_xz(p * 0.3, 2.0) * 6.28));
	// The lap's reach: a held drawing, each 0.4 m of shore re-drawn in its own time (wn_live).
	float bite_n = wn_live(p * 2.6, 31u, WT_BITE * 0.5);
	float thr = lap_w * (0.4 + 0.75 * bite_n);
	// On a steep bank the gradient (and so d_h) jumps from one mesh triangle to the next: the lap's
	// edge softens there, so it reads as a brushed edge and not a row of crisp triangles.
	float steep = smoothstep(0.5, 1.3, slope);
	// What the room rule below reads: the exact distance with the wobble, the gradient of the
	// smoothed distance (towards the open water) and the largest distance within the taps' reach.
	float d_exact = d_h;
	vec2 lap_in = vec2(0.0);
	float room = ROOM_FULL_M;
	vec2 tc_lap = vec2(0.0);
	if (fieldv) {
		// The smoothed waterline beside the exact one: the signed shore distance averaged over a cross of
		// taps LAP_SMOOTH_M out. Exact on a straight bank, it rounds a ledge's corner and drops a thin
		// shelf's finger (the average goes negative there: no lap, the water still fades by its depth),
		// so the lap is a brushed band and not the claws of a ledge's own contour. The exact distance
		// still drives the wash, the fade and the pool floor.
		vec2 tcs = (v_mp - fld_origin) * fld_inv_step + 0.5;
		vec2 r = LAP_SMOOTH_M * fld_inv_step;
		vec4 t0 = texture(fld_a, (tcs + vec2(r.x, 0.0)) / fld_dim);
		vec4 t1 = texture(fld_a, (tcs - vec2(r.x, 0.0)) / fld_dim);
		vec4 t2 = texture(fld_a, (tcs + vec2(0.0, r.y)) / fld_dim);
		vec4 t3 = texture(fld_a, (tcs - vec2(0.0, r.y)) / fld_dim);
		float zs = 0.25 * (t0.b + t1.b + t2.b + t3.b);
#ifndef ABL_NOSMOOTH
		d_h = zs + (d_h - fa.z);
#endif
		tc_lap = tcs;
		lap_in = vec2(t0.b - t1.b, t2.b - t3.b);
		room = max(max(fa.z, max(t0.b, t1.b)), max(t2.b, t3.b));
	}
#ifdef ABL_NOSTEEP
	steep = 0.0;
#endif
	// The foam's width and softness follow the bank's slope smoothly (it came from a steep/flat
	// switch): a steep bank's grid-wide steps of waterline are brushed out, not drawn as blocks.
	// With the exact waterline a steep bank's lap follows the terrain's triangles: a wider soft edge
	// and a larger, slower break of the distance, so the lap is a brushed band, not a zigzag line.
	float lap_soft = 0.03 + 0.32 * steep;
	float d_lap = d_h;
	float steep_n = (wn_xz(p * 1.3, 9.0) - 0.5) * 0.5 * steep;
	d_h += steep_n;
	// The lap starts at the waterline (the smoothed one), whatever the steep bank's break does to
	// its outer edge. The start was cut on the broken distance too: where the break pushed that
	// under zero (up to 0.25 m into the water) the lap stopped on a hard 3 cm edge and left a notch
	// of bare thin water between the straight waterline and itself, a pale block with square
	// corners that held still while the lap moved round it (card painter-water-edges). A fall's
	// zone keeps the old cut (the approved falls); ABL_LAPNOTCH puts it back everywhere.
#ifdef ABL_LAPNOTCH
	float d_start = d_h;
#else
	float d_start = mix(d_lap, d_h, fz);
#endif
	float lap = (1.0 - smoothstep(thr - 0.03 - lap_soft, thr + 0.02 + lap_soft, d_h)) * smoothstep(0.0, 0.03, d_start + 0.02);
	// The rim follows the room there is (card painter-water-edges). The lap's full width (its reach,
	// a steep bank's soft edge and break, on a distance the smoothing lowers where the far bank is
	// inside its taps) is over half a meter: a pool a meter across was white from bank to bank. So
	// where the water is narrow the whole rim scales with its half-width: the reach, the soft edge
	// and the break times room_k, and the distance goes back to the exact one. The room is the
	// largest shore distance found from here: at the fragment, at the smoothing's four taps, and at
	// ONE more tap ROOM_FAR_M towards the open water (along the smoothed distance's gradient), read
	// only by a fragment that draws some lap and has not found ROOM_FULL_M already. An open shore
	// finds its own distance plus ROOM_FAR_M there, so room_k is exactly 1 and it draws as before;
	// a fall's zone keeps its rim (the approved falls). ABL_NOROOM switches the rule off.
	float room_k = 1.0;
#ifndef ABL_NOROOM
	if (fieldv && lap > 0.0 && fz < 1.0 && room < ROOM_FULL_M) {
		float gl = length(lap_in);
		if (gl > 1e-4) {
			vec2 tcf = tc_lap + lap_in / gl * ROOM_FAR_M * fld_inv_step;
			room = max(room, texture(fld_a, tcf / fld_dim).b);
		}
		room_k = mix(clamp(room / ROOM_FULL_M, ROOM_MIN, 1.0), 1.0, fz);
		if (room_k < 1.0) {
			// The rim never thins below a firm line: full white over the first RIM_FLOOR_M from the
			// waterline (less where the water itself is narrower than that leaves blue in), gone that
			// far again beyond, and the steep bank's soft edge and break shrink with the square of the
			// room. Scaled alone, at ROOM_MIN the reach was a centimeter or two inside a soft edge
			// that began behind the waterline: the lap never reached full white, a pale halo and not
			// a waterline. The floor comes in below a room share of 1, so the rule stays continuous.
			float thr_r = thr * room_k;
			float room_k2 = room_k * room_k;
			float soft_r = 0.03 + 0.32 * steep * room_k2;
			// (Mixed in, not a max against a floor scaled towards zero: the scaled reach's inner edge
			// is negative on a steep bank, and a floor of any size, however small, cut it to zero the
			// moment the rule engaged: a ruled line across a stream where a fall's zone ends.)
			float lo_r = thr_r - 0.03 - soft_r;
			lo_r = mix(lo_r, max(lo_r, min(RIM_FLOOR_M, room * 0.4)), 1.0 - smoothstep(0.6, 1.0, room_k));
			float hi_r = max(thr_r + 0.02 + soft_r, lo_r + RIM_FLOOR_M);
			float d_r = mix(d_exact, d_lap, room_k);
#ifdef ABL_LAPNOTCH
			float start_r = d_r + steep_n * room_k2;
#else
			float start_r = mix(d_r, d_r + steep_n * room_k2, fz);
#endif
			d_r += steep_n * room_k2;
			lap = (1.0 - smoothstep(lo_r, hi_r, d_r)) * smoothstep(0.0, 0.03, start_r + 0.02);
		}
	}
#endif
#ifdef ABL_NORIBBON
	lap = 0.0;
#endif
	// The outer dabs: beyond the lap, on a gently sloped shore only (gate from a slope of 0.25, gone
	// by 0.7: on a steep bank they broke into glitter triangles, cards painter-edges and
	// painter-water-edge3), a few slender strokes lying ALONG the shoreline, each widest in its
	// middle and tapering to a point at both ends, most of the shore between them empty. The noise
	// is the stroke's HALF-WIDTH, not a cut: a dab swells and thins along the iso-distance line it
	// lies on (the smoothed distance without the lap's wobble, which made a slender stroke a
	// squiggle), so it has no end face. What stood here was a band 0.4 m wide at a fixed distance,
	// cut along the shore by a thresholded noise on the world's axes: soft white rectangles and
	// pills on every gentle pond bank (the "square white blocks", card painter-water-lap-2). The
	// noise's lattice is turned off the world axes; each cell of it is re-drawn in its own time on
	// the dashes' 0.4 Hz (wn_live), so a stroke swells and thins where it lies and no two together.
	// A stroke stands only where the rim beside it is thin: beside a thick stretch of the lap it
	// read as a doubled rim line.
	float dash_gate = 1.0 - smoothstep(0.25, 0.7, slope);
	float d_dab = fieldv ? d_h - d_wob : d_h;
	float dab_n = wn_live(vec2(p.x * 0.82 + p.y * 0.57, p.y * 0.82 - p.x * 0.57) * DAB_FREQ, 34u, WT_DAB * 0.4);
	float dab_w = DAB_HALF_M * max(dab_n - DAB_THR, 0.0) / (1.0 - DAB_THR);
	float dashes = (1.0 - smoothstep(dab_w * 0.4, dab_w + world_units_per_pixel, abs(d_dab - lap_w * DAB_OUT)))
		* smoothstep(0.0, 0.012, dab_w) * dash_gate * (1.0 - smoothstep(0.6, 0.85, bite_n));
	if (fz > 0.0) {
		// Inside a fall's zone the shore white is as it was (the approved falls): the old band, by
		// the zone's share. Only there is its noise read (re-drawn place by place like the dabs').
		float outer = lap_w * 1.5;
		float dash_n = wn_live(p * 3.1, 37u, WT_DAB * 0.4);
		float band = (1.0 - smoothstep(0.03, 0.2 + world_units_per_pixel, abs(d_h - outer))) * smoothstep(0.6, 0.76, dash_n) * dash_gate;
		dashes = mix(dashes, band, fz);
	}
#ifdef ABL_NODASH
	dashes = 0.0;
#endif
	// On the field this is the whole rule: the lap is a function of the shore distance alone. That
	// distance is to the waterline of all the water together (WaterField.shore), so a stream's
	// mouth in a pond, a join and a crossing have no shore across them and the lap opens there by
	// itself, turns each land corner as one line and runs on along a neck's banks. The cuts that
	// stood here (the ramp flag of one sample, then a bank share and a fade by the distance to a
	// mouth line) each drew their own border: a stepped ring, ticks, a neck with no lap.
	shore_foam = max(lap, dashes) * ground_like * smoothstep(0.0, 0.01, column_raw + 0.004);
	if (fieldv) {
		// The thin sheet a bank sheds hides its wash under 0.22 m (the bank share, above): its own
		// waterline is never seen, so it draws no lap either. Beside a chute that waterline lay out on
		// the grass and the lap drew a white curl round a lobe of bank (card chute-foam).
		shore_foam *= mix(1.0, smoothstep(0.05, 0.22, fa.x), clamp(v_f2.z, 0.0, 1.0));
	}
	}
	// Riffles: dense short dashes along the flow on fast, shallow water.
	// The field draws its riffles from its own energy: the baked flow map's swirls in a pool would draw
	// contour lines here.
	float rapid = fieldv ? 0.0 : smoothstep(0.18, 0.4, flow_speed) * (1.0 - smoothstep(0.25, 0.7, column));
	if (rapid > 0.0) {
		vec2 st = vec2(dot(p, dir) * 1.1, dot(p, across_dir) * 6.5);
		float pulse = 0.5 + 0.5 * sin(wt() * 1.7 + be_n2(st * 0.6 + 7.0) * 6.28);
		float dash = smoothstep(0.58, 0.68, be_n2(st) * (0.55 + 0.45 * pulse) + 0.18);
		shore_foam = max(shore_foam, dash * rapid);
	}
#ifdef ABL_NOLAP
	shore_foam = 0.0;
#endif
	// The painted body: no lap ribbon on the field outside a fall's zone.
	if (fieldv) {
		shore_foam *= fz;
	}
	// The wrap round rocks and tokens: Classic's depth-slope detector, thresholded to a soft mask.
	float depth_jump = fwidth(bed_depth);
	float depth_slope = depth_jump / world_units_per_pixel;
	float edge_foam = smoothstep(foam_edge_sensitivity, foam_edge_sensitivity * 3.0, depth_slope);
	float side_x = mod(floor(FRAGCOORD.x), 2.0) < 0.5 ? 1.0 : -1.0;
	float side_y = mod(floor(FRAGCOORD.y), 2.0) < 0.5 ? 1.0 : -1.0;
	float near_side = min(
		bed_depth,
		min(bed_depth + side_x * dFdx(bed_depth), bed_depth + side_y * dFdy(bed_depth))
	);
	edge_foam *= 1.0 - smoothstep(EDGE_FOAM_REACH * 0.5, EDGE_FOAM_REACH, max(near_side, 0.0));
	// How far in front of the surface the nearest object of this fragment's quad is (0 when none).
	// The derivatives are taken by every fragment of the quad; only a fragment with a wrap pays the rest.
	float raw_dx = dFdx(bed_raw);
	float raw_dy = dFdy(bed_raw);
	if (edge_foam > 0.0) {
		float front_gap = max(-min(bed_raw, min(bed_raw + side_x * raw_dx, bed_raw + side_y * raw_dy)), 0.0);
		float front_lo = max(EDGE_FRONT_MIN_M, 3.0 * world_units_per_pixel);
		edge_foam *= 1.0 - smoothstep(front_lo, front_lo * 3.0, front_gap);
	}
#ifndef ABL_NODEPTH
#ifndef ABL_NOLIFT
	if (fieldv && edge_foam > 0.0) {
		// On the field the wrap is for what the field does not know (a rock, a token, a reed): the
		// scene point behind this fragment against the field's own bed at that point (its depth
		// texture, read where the view ray lands). A carved bank is the field's bed, so it has no
		// lift and no wrap: the bank's edge is the lap's, drawn once. (The depth slope alone fired
		// on the bed's own silhouette: a crisp hairline along a straight bank and a tick past each
		// land corner.)
		vec3 hit = (INV_VIEW_MATRIX * vec4(scene_view, 1.0)).xyz;
		vec2 tch = (hit.xz - p + v_mp - fld_origin) * fld_inv_step + 0.5;
		float lift = texture(fld_a, tch / fld_dim).r - (world_pos.y - hit.y);
		// The ground's change over a cell there (central differences, two cells apart).
		float gx = texture(fld_a, (tch + vec2(1.0, 0.0)) / fld_dim).r - texture(fld_a, (tch - vec2(1.0, 0.0)) / fld_dim).r;
		float gz = texture(fld_a, (tch + vec2(0.0, 1.0)) / fld_dim).r - texture(fld_a, (tch - vec2(0.0, 1.0)) / fld_dim).r;
		float bed_err = WRAP_STEEP_K * 0.5 * length(vec2(gx, gz));
		edge_foam *= smoothstep(WRAP_LIFT_LO + bed_err, WRAP_LIFT_HI + bed_err, lift);
	}
#endif
#endif
#ifdef RED_C
	// No depth jump, no wrap: the noise only breaks an edge that is there.
	if (edge_foam > 0.0) {
		float wrap_n = wn_live(p * 5.0, 38u, WT_WRAP * 0.6);
		edge_foam = smoothstep(0.3, 0.5, edge_foam * (0.45 + wrap_n));
	}
#else
	float wrap_n = wn_live(p * 5.0, 38u, WT_WRAP * 0.6);
	edge_foam = smoothstep(0.3, 0.5, edge_foam * (0.45 + wrap_n));
#endif
#ifdef ABL_NOEDGE
	edge_foam = 0.0;
#endif
	edge_foam *= edge_band;
	shore_foam *= edge_band;
	// Card river-box: the lap is a ribbon on lying water. A face has none (its walls are a hanging
	// sheet's edge, not a shore: the lap drew thin white outlines round a forming fall's sheet and a
	// pale line down a curtain's side wall), and neither has any facet of the mesh that stands up
	// (the side wall's own curtain share is under 1; LAP_UP_* on the facet's normal, taken from the
	// surface's screen derivatives). Under the old face look (p_face_geo 0) the lap is as it was.
	vec3 facet_n = cross(dFdx(world_pos), dFdy(world_pos));
	float facet_up = abs(facet_n.y) / max(length(facet_n), 1e-8);
	if (fieldv) {
		float lap_keep = (1.0 - curtain) * smoothstep(LAP_UP_LO, LAP_UP_HI, facet_up);
		shore_foam *= mix(1.0, lap_keep, p_face_geo);
	}
	float foam = clamp(max(max(shore_foam, edge_foam), max(ring_cov, wake_cov)) * foam_k, 0.0, 1.0);
	if (fieldv) {
		// White water from the field's energy, ONE shape over a riffle, an inflow, a brink, a face
		// and a foot: bold soft blobs carried by the flow on the flat, long streaks running down a
		// steep surface, thresholded by the energy (full white where it is 1).
		// The energy's middle is pulled down (a power): a fall's foot foam keeps its bold patches
		// near the fall and thins quickly, and a plunge pool is calm a meter or two away. A river's
		// ramp into a lower pond (CUSTOM1.w) is a slope, not a fall: it keeps a fifth of its white.
		float e_raw = fa.y;
		// The slope-white of a thin shelf at a bank's waterline (the exact waterline reaches the ledge
		// the 0.25 m grid used to cut off) is not a fall: it fades over the first 0.35 m from the shore.
		e_raw *= smoothstep(0.04, 0.35, max(fa.z, 0.0));
		float en = pow(clamp(e_raw * p_white, 0.0, 1.0), ENERGY_POWER);
		// A fall's pool outside its zone stays calm: the flat's blobs pass through it, they do not
		// fill it (inside the zone the weight is 1: the fall's own white, unchanged).
		en *= mix(1.0, POOL_WHITE_K, foot_near * (1.0 - fz));
		// A face is white water by its geometry alone (see p_face_geo): not faded by the shore distance,
		// since a hanging sheet's walls are its edge.
		en = max(en, curtain * p_face_geo);
		// On the face the white thins to streaks; the brink and the foot keep it full. The geometric face
		// keeps more (FACE_KEEP_GEO): broad white columns with blue between from its first frame, where
		// the old one drew thin streaks over glass until the foot's white floor came with the record.
		float face_keep = mix(FACE_KEEP_GEO, FACE_KEEP_SETTLED, face_settle);
		float en_c = mix(en, en * mix(0.62, face_keep, p_face_geo), curtain);
		// A white floor on the lower face: the sheet breaks into foam towards the foot, and its reach
		// below the foot is a tongue length that varies smoothly across the flow (a value noise, not a
		// hash per column: a hash steps between columns and its edge ends in cusps) and drifts on the
		// master clock, so the white ends in rounded tongues of different lengths that are never fixed
		// in place. The edge is wide: the white thins into the veil, it does not end on a line.
		float fill = 0.0;
		if (foot_in > 0.0) {
			float cu = across_u;
			cu += (wn_xy(vec2(cu * 0.5, uf * 0.45), 4.0) - 0.5) * 0.6;
			float hn = wn_xy(vec2(cu * FOOT_TONGUE_FREQ, wt() / FOOT_DRIFT_S), 7.0);
			float hk = clamp((hn - 0.5) * 1.9 + 0.5, 0.0, 1.0);
			float tip = 0.05 + FOOT_TONGUE_M * hk;
			fill = foot_in * (1.0 - smoothstep(tip - 0.3, tip + 0.35 + 0.3 * hk, fd));
		}
		float en_e = en_c;
		en_c = max(en_c, fill * FOOT_FILL_MAX);
		// Under the floor (the cover below) nothing is white: the noises are not read there, which is
		// most of a pond and a river.
#ifdef ABL_NOWHITE
		if (false) {
#else
		if (en_c > 0.08 || foot_w > 0.03) {
#endif
			bool one_clock = (shade_opt & 2) != 0;
			// The stroke's frame is read only inside a fall's zone (a foot's range has fetched it
			// already; a face past that range fetches it here); flat white never reads it.
			if (one_clock && fz > 0.0) {
				vec4 fb = fb_held;
				if (!fb_have) {
					fb = texture(fld_b, ((v_mp - fld_origin) * fld_inv_step + 0.5) / fld_dim);
				}
				has_u = smoothstep(0.2, 0.9, fb.g);
				uf = mix(uf, fb.r / max(fb.g, 0.001), has_u);
			}
			across_u = mix(dot(p, across_dir), v_f1.x, has_u);
			float c_face = (shade_opt & 4) != 0 ? smoothstep(0.1, 0.5, curtain) : curtain;
			// The pattern is mix(blob, streak, c_face) then mixed with the tongues by the curtain: a
			// term whose weight is 0 is not evaluated (RED_F; the weights 0 and 1 are exact).
#ifdef RED_F
			bool need_blob = c_face < 1.0;
			bool need_streak = c_face > 0.0 && curtain < 1.0;
#else
			bool need_blob = true;
			bool need_streak = true;
#endif
			float blob = 0.0;
			if (need_blob) {
				// Inside a fall's zone: the fall's own blobs, along its stroke's arc (the approved
				// falls' terms, unchanged).
				if (fz > 0.0) {
					vec2 bq = one_clock ? vec2(uf, across_u) : p;
					vec2 bf = one_clock ? vec2(FLOW_C * has_u, 0.0) : flow_ws;
					blob = flow_blobs(bq, bf, p_blob_m, 11.0) * 0.7 + flow_blobs(bq, bf, p_blob_m * 0.45, 23.0) * 0.3;
				}
				// The flat's white is in the WORLD frame, carried by the flow map's velocity (two
				// phases cross-faded): the map-wide filtered flow of all the water, still in a pond
				// and where two flows cancel. No stroke's coordinate is read, so a join, a crossing,
				// a ring's closure and a mouth have no frame to meet another at: the mean of two
				// strokes' arcs there drew the white as a thin squiggle. A pond's white boils in
				// place. The two PATTERNS cross-fade by the zone's weight; no coordinate is blended.
				if (fz < 1.0) {
					vec2 carry = flow_ws * FLOW_CARRY;
					float blob_w = flow_blobs_t(p, carry, p_blob_m, 11.0, CARRY_PERIOD_S, 1.0) * 0.7
						+ flow_blobs_t(p, carry, p_blob_m * 0.45, 23.0, CARRY_PERIOD_S, 1.0) * 0.3;
					blob = mix(blob_w, blob, fz);
				}
			}
		// Stretched linearly about its mean, so the energy's threshold cuts organic shapes, not its
		// own isolines (the raw noise sits near 0.5 and drew straight bands across the channel). A
		// smoothstep stretch saturated a third of it at 1, and any trace of energy lit those plateaus
		// whole (ponds plastered with blobs).
		blob = clamp((blob - 0.5) * 1.7 + 0.5, 0.0, 1.0);
#ifdef ABL_NOBLOB
		blob = 0.5;
#endif
		vec2 st = vec2(across_u * 3.2, world_pos.y * 0.45 + wt() * 1.6);
			if (one_clock) {
				st.y = uf * 0.45 - wt() * 0.64;
			}
		float streak = 0.0;
		if (need_streak) {
			streak = wn_xy(st, 5.0) * 0.75 + wn_xy(st * vec2(2.3, 1.7), 9.0) * 0.25;
		}
		streak = clamp((streak - 0.5) * 1.7 + 0.5, 0.0, 1.0);
#ifdef ABL_NOSTREAK
		streak = 0.5;
#endif
		// Option 4: the flat's blobs give way to the face's streaks early (a face's cloud discs read as
			// translucent bubbles on the glass).
			float pattern = mix(blob, streak, c_face);
		float edge_w = mix((shade_opt & 4) != 0 ? FOAM_EDGE_SOFT : FOAM_EDGE, FACE_EDGE, curtain);
#ifdef ABL_NOTONGUE
		if (false) {
#else
		if (curtain > 0.01) {
#endif
			// Tongues, in the fall's own frame (the owning stroke's lateral coordinate and arc: a
			// direction taken per fragment, the surface's or the flow map's, turned dot(p, d) into a
			// maze of lines). About 0.28 m columns, each its own width and white for its own length,
			// blue between; the columns bend gently so the sheet is not a comb.
			float u_f = across_u;
			float v_f = one_clock ? uf : dot(p, dir);
			u_f += (wn_xy(vec2(u_f * 0.5, v_f * 0.45), 4.0) - 0.5) * 0.6;
			float c_u = u_f * 3.6;
			float id = floor(c_u);
			float f_u = fract(c_u);
			vec2 hh = vec2(be_hash(vec2(id, 3.7)), be_hash(vec2(id, 8.3)));
			float gap = 0.03 + 0.4 * hh.y;
			float across = smoothstep(gap, gap + 0.14, f_u) * (1.0 - smoothstep(1.0 - gap - 0.14, 1.0 - gap, f_u));
			float run = wn_xz(vec2(id * 1.7, v_f * 0.35 - wt() * 0.5), 2.0);
			pattern = mix(pattern, across * (0.35 + 0.65 * hh.x) * (0.5 + 1.0 * run), curtain);
		}
		// The columns' gaps fill with white as they near the foot.
		pattern = mix(pattern, 1.0, fill * 0.4);
		// White where the pattern stands over 1 - energy: all of it at 1, rare bold blobs at 0.3,
		// none under a floor. Where the foot's white floor stands its edge is a wide gradient (the
		// white fades out, it does not end).
		// The veil's reach keeps it soft too: the foot's last blobs melt into the pool, they do not end
		// on a crisp edge.
		edge_w = max(edge_w, 0.3 * smoothstep(0.0, 0.5, max(fill, foot_w * 0.8)));
			// The brink's white (the flat water above a fall's face, still glass: a soft line at the edge)
			// has a wide gradient edge too, so it reads as mist on the glass, not as a drawn shape.
			// By the foot's own weight (1 wherever the field holds a foot, so a fall is unchanged):
			// the coordinate is whole from the first fragment that fetches it, and at the end of a
			// cleared seam's gap that drew the mist's start as a straight pale line on a sample row.
#ifdef ABL_BRINKLINE
			edge_w = max(edge_w, 0.3 * (1.0 - smoothstep(-2.0, -1.0, fd)) * (1.0 - smoothstep(0.05, 0.6, curtain)));
#else
			edge_w = max(edge_w, 0.3 * (1.0 - smoothstep(-2.0, -1.0, fd)) * (1.0 - smoothstep(0.05, 0.6, curtain)) * foot_near);
#endif
		float cover = smoothstep(1.0 - en_c - edge_w, 1.0 - en_c + edge_w + min(px, COVER_PX_MAX) * 2.0, pattern);
		// The floor of the energy under which nothing is white; the foot's fade is read down to a few
		// percent (a gradual thinning into mottled mist, not a cut).
		cover *= smoothstep(0.08 * (1.0 - smoothstep(0.0, 0.3, foot_w)), 0.2, en_c);
		// The white the floor adds thins out by the floor's own fade (a smooth ramp over its whole
		// reach, where the threshold above would cut it in a tenth of it): translucent white tongues
		// over the pool's blue, not a slab with an edge. The field's own energy keeps its blobs.
		cover *= mix(1.0, max(smoothstep(0.0, 0.9, fill), smoothstep(0.1, 0.5, en_e)), foot_in);
		foam = max(foam, cover * smoothstep(0.0, 0.02, column_raw + curtain));
		}
	}
	foam *= 1.0 - ice_k * 0.85 * (1.0 - open_water);
	float fl_show = 1.0;
	if (fl_on) {
		// A new fall pouring in (see the fl_ uniforms): on the face nothing below the ragged front and
		// a white head just above it; in the pool the ring opening out from the foot.
		float fl_in = 1.0 - smoothstep(fl_r, fl_r + 1.0, length(world_pos.xz - fl_xz));
		float fl_n = (wn_xz(world_pos.xz * 1.7, 5.0) - 0.5) * 0.5;
		float fl_y = world_pos.y + fl_n;
		float fl_face = smoothstep(fl_front - 0.1, fl_front + 0.1, fl_y);
		float fl_head = fl_face * (1.0 - smoothstep(fl_front + 0.2, fl_front + 0.55, fl_y));
		float fl_ring = fl_bloom * (fl_r + 0.5);
		float fl_pool = (1.0 - smoothstep(fl_ring - 0.8, fl_ring, length(world_pos.xz - fl_foot) + fl_n)) * step(0.001, fl_bloom);
		float fl_low = 1.0 - smoothstep(fl_bot + 0.15, fl_bot + 0.5, world_pos.y);
		float fl_curtain = fl_in * (1.0 - fl_low);
		foam = mix(foam, max(foam, fl_head) * fl_face, fl_curtain);
		foam *= mix(1.0, fl_pool, fl_in * fl_low);
		// The pool fills as the pour arrives (card fall-form): its water opens out with the ring
		// instead of standing ready below the bare face, so the fall forms as one event.
		fl_show = 1.0 - fl_curtain * (1.0 - fl_face) - fl_in * fl_low * (1.0 - fl_pool);
	}
	a = max(a, foam * 0.96);

	// ---- Glints: ticks on the sun's side ------------------------------------------------------
	float glint = 0.0;
#ifdef ABL_NOGLINT
	if (false) {
#else
	if (fine && p_glints > 0.01 && ice_k < 0.5 && live_on) {
#endif
		vec3 view_dir = -(INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz;
		vec3 reflected = normalize(vec3(view_dir.x, -view_dir.y, view_dir.z));
		vec2 perp = normalize(vec2(-reflected.z, reflected.x) + vec2(1e-4, 0.0));
		vec2 lg = vec2(0.0);
		// Calm water keeps fewer glints (card painter-water-still): a few soft sparks, not a scatter.
		float glint_share = p_glints * mix(1.0, CALM_GLINTS, calm);
#ifdef RED_M
		// A cell's tilt turns the reflected direction by at most asin(0.7071) = 45 degrees and the sun's
		// cone ends at acos(0.82) = 34.9 degrees: past 80 degrees from the sun no cell draws.
		if (dot(reflected, normalize(foliage_sun.xyz)) >= 0.17) {
			lg = stroke_layer(p, perp, 0.4, flow_ws, 21.0, GLINT_CELL, glint_share, 0.34, 0.035, 1.4, px, reflected);
		}
#else
		lg = stroke_layer(p, perp, 0.4, flow_ws, 21.0, GLINT_CELL, glint_share, 0.34, 0.035, 1.4, px, reflected);
#endif
		glint = lg.x * live;
		a = max(a, glint);
	}

	// Cast shadows step the wash (and its strokes) into its shade color; foam and glints are lit.
	if (fieldv && (shade_opt & 8) != 0) {
		// S4, the hybrid: main's curtain (the fall mesh, legacy shader) draws the steep faces.
		float hide = smoothstep(0.45, 0.65, fa.w);
		a *= 1.0 - hide;
		foam *= 1.0 - hide;
		glint *= 1.0 - hide;
	}
	// Arriving water draws nothing, white or wash, where its level has not reached the bed yet.
	a *= arr_a * fl_show;
	glint *= fl_show;
	float emit_k = clamp(max(foam, glint), 0.0, 1.0);
	vec3 emit_col = mix(p_foam, p_glint, glint * step(foam, glint));
	f_lit = x;
	f_shd = x * p_shade_mul;
	ALBEDO = vec3(1.0 - emit_k);
	EMISSION = emit_col * emit_k;
	if (light_pool_on > 0.0) {
		// Under the light pools (light_pool.gdshaderinc) water is a dark glass, opaque past its first
		// centimeters (the wash's own alpha let the floor show through, and the pond read as floor),
		// edged by a thin soft rim line in the room's middle, lit toward a source. The foam and the
		// water's own glints take no part: in the water's palette they drew a teal ring.
		vec4 lp = lp_read(world_pos, vec3(0.0, 1.0, 0.0));
		float rim = smoothstep(LP_WATER_RIM.x, LP_WATER_RIM.y, column) * (1.0 - smoothstep(LP_WATER_RIM.z, LP_WATER_RIM.w, column));
		rim *= arr_a * fl_show;
		ALBEDO = vec3(1.0 - rim);
		EMISSION = lp_lin(lp_mid_of(lp.rgb)) * mix(0.35, 1.0, lp_bands(lp.a).y) * rim;
		a = max(a, smoothstep(0.0, LP_WATER_RIM.y, column) * arr_a * fl_show);
	}
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
	ALPHA = clamp(a, 0.0, 1.0);
#ifdef DBG_FALL
	// What the fall's zone is fed: red the zone, green the energy, blue the foot coordinate's
	// contours (one band per unit, dark where the field holds none).
	ALBEDO = vec3(0.0);
	EMISSION = vec3(fz, clamp(fa.y, 0.0, 1.0), fd < 8.5 ? fract(fd) : 0.0);
	ALPHA = 1.0;
#endif
#ifdef DBG_DATA
	// The field's data under the wash, over the sample grid (card painter-water-fielddata): red the
	// curtain share, green the depth the wash reads (a third of a meter is full), blue the
	// surface's height in 0.2 m saw teeth; a dark line on every row and column of samples.
	if (fieldv) {
		vec2 gs = (v_mp - fld_origin) * fld_inv_step;
		vec2 gl = abs(fract(gs + 0.5) - 0.5);
		float line = smoothstep(0.03, 0.07, min(gl.x, gl.y));
		ALBEDO = vec3(0.0);
		EMISSION = vec3(curtain, clamp(fa.x * 3.0, 0.0, 1.0), fract(world_pos.y * 5.0)) * (0.35 + 0.65 * line);
		ALPHA = 1.0;
	}
#endif
#ifdef DBG_LAP
	// What the lap is fed: red the distance it thresholds (d_h, four bands a meter, dark where
	// negative), green the bank's slope share, blue the lap itself; the sample grid's lines over it.
	if (fieldv) {
		vec2 gs2 = (v_mp - fld_origin) * fld_inv_step;
		vec2 gl2 = abs(fract(gs2 + 0.5) - 0.5);
		float line2 = smoothstep(0.03, 0.07, min(gl2.x, gl2.y));
		ALBEDO = vec3(0.0);
		EMISSION = vec3(d_h > 0.0 ? 0.3 + 0.7 * fract(d_h * 4.0) : 0.0, smoothstep(0.5, 1.3, slope), shore_foam) * (0.35 + 0.65 * line2);
		ALPHA = 1.0;
	}
#endif
#ifdef DBG_BODY
	// What the painted body is fed (card water-painted-body): red the wide-water share (half-width
	// 0.9 to 1.6 m), green past the shallow band's inner edge, blue the half-width (3 m is full);
	// black in a fall's zone.
	if (fieldv) {
		ALBEDO = vec3(0.0);
		EMISSION = dbg_body;
		ALPHA = 1.0;
	}
#endif

	// Past the map edge (the river ribbon): the skirt's fade, lit water * a + backdrop * (1 - a),
	// its fog times a (water.gdshader's block, exactly: the wash only changes what `lit` is).
	if (water_skirt_fade) {
		float skirt_a = skirt_alpha_seeded(world_pos.xz, skirt_seed);
		if (skirt_backdrop_mode == 2) {
			ALPHA *= skirt_a;
		} else {
			vec4 fog = skirt_fog_at(VERTEX, INV_VIEW_MATRIX);
			float f = min(fog.a, 0.95);
			float keep = skirt_a * (1.0 - f * skirt_a) / (1.0 - f);
			ALBEDO *= keep;
			vec3 backdrop = skirt_backdrop_color(INV_VIEW_MATRIX);
			EMISSION = EMISSION * keep + max(
				(1.0 - skirt_a) * (backdrop * (1.0 - f * skirt_a) - fog.rgb * f) / (1.0 - f),
				vec3(0.0)
			);
		}
	}
}


void light() {
#ifdef ABL_NOLIGHT
	DIFFUSE_LIGHT += f_lit;
#else
	if (LIGHT_IS_DIRECTIONAL) {
		float cast = 1.0 - smoothstep(0.44, 0.56, ATTENUATION);
		vec3 wc = mix(f_lit, f_shd, cast);
		// Under the light pools (light_pool.gdshaderinc) water is still, dark glass: the room's step
		// at the pool's strength, with the floor's edges, at LP_WATER_VALUE of the floor's value, so
		// in every band it is a clear step below the floor beside it (deep indigo in shade, a deep
		// warm tone in a pool), with small crisp glints of the palette's core toward a source. The
		// water's own colour, and its cast shadow, take no part.
		if (light_pool_on > 0.0) {
			vec4 lp = lp_read(world_pos, vec3(0.0, 1.0, 0.0));
			vec3 b = lp_bands(lp.a);
			wc = mix(lp_lin(light_pool_shade.rgb), lp_lin(lp_mid_of(lp.rgb)), b.x);
			wc = mix(wc, lp_lin(lp_lit_of(lp.rgb)), b.y) * LP_WATER_VALUE;
			// The mirror holds the nearest light (lp_sheen): a broad soft shape in its colour, its
			// lit step at the source's end falling to the violet-rose middle toward the viewer.
			vec2 view = normalize(-INV_VIEW_MATRIX[2].xz + vec2(1e-5));
			float sheen = lp_sheen(world_pos.xz, lp.a, view);
			vec3 sheen_c = mix(lp_lin(lp_mid_of(lp.rgb)), lp_lin(lp_lit_of(lp.rgb)), smoothstep(0.25, 0.6, lp.a));
			wc = mix(wc, sheen_c * 0.8, sheen);
			wc = mix(wc, lp_lin(lp_core_of(lp.rgb)), lp_glints(world_pos.xz, lp.a, TIME));
		}
		DIFFUSE_LIGHT += wc;
	}
#endif
}
