shader_type spatial;
render_mode cull_back, specular_disabled, ambient_light_disabled;

/*
 * Painted structure with procgen's manner data (the hand-drawn manner, the Painted default)
 * =======================================================================================
 *
 * painter_structure.gdshader (A3b) with the strokes laid along each piece's own frame instead of
 * along the world. PainterMannerMesh writes per vertex the piece's (u, v) meters (UV2) and
 * [u_len, v_len, code, accent] (CUSTOM0; code 1 wall, 2 roof slope, 3 gable end, 4 beam or trim
 * box, 5 door leaf, 6 ridge, 7 thatch tooth, 8 flat roof, 0 no record: the A3b patterns; a
 * wall's course in meters in the code's fraction, a hip face's taper in the accent's whole
 * part). The prototype's stroke families (spike_built3), drawn from the piece frame:
 *   ruled lines just inside each face edge, at least about two pixels wide: the eave dark, the
 *   verges and the ridge pale (the prototype's ruled verge), a wall's corners dark;
 *   a plaster wall: broad dry-brush washes, lighter or darker, each its own length and height,
 *   over a slow drift of value across the wall;
 *   a stone wall: dry-brushed stones (p_stones), crisp and irregular, each its own tone, with a
 *   few dark joint strokes under the courses and beside the stones;
 *   a thatch slope: strokes down the slope with course lines; tiles, slates and shingles: dashes
 *   under each course;
 *   a beam (widened past its recipe width by the mesh): a broad stroke, a light and a dark line
 *   along it and a dark brush rim broken by the dry brush;
 *   a door: plank seams, a wandering grain, a brace stroke, darker at the head;
 *   a thatch tooth: strands and a darker tip.
 * A door or shutter takes the timber ramp, or the clay, turf or slate accent by its paint
 * (pick 3). Winter (`snow` above 0, the sheet's roof-snow, cards painter-roof-snow,
 * painter-buildings-fix and -fix2): a roof slope lies under a blanket mesh (code 10,
 * PainterMannerBlanket: thick in the middle, soft at the edges, its normals carry its shape)
 * painted as the shared snow layer (painter_snow.gdshaderinc, the street lots' and the props'
 * too): broad brush washes, swells and hollows, a soft light broken into dabs, a few soft gaps
 * along the ridge and a blue shade under the eave's lip (the code's fraction); a roof piece under
 * it hides its own marks whole, and a roof with no record wears the layer painted on its face.
 * The other snow strips (code 9, PainterMannerSnow: chimney cushions and collars, sill
 * pads, the lips and caps of a roof without a blanket) take the snow's ramp whole, lit by their
 * own normals, with a slightly darker foot and a blue underside. The light's wobble (and so a light edge or
 * a tree's shadow) follows each piece's strokes: along the courses on a wall, down the fall line
 * on a roof. Light, tones and the uniforms the sheet sets are the A3b shader's
 * (PainterBuildings._tone). Marks fade out with their pixel footprint (far views draw only the
 * wash).
 *
 * MANAGED BY: PainterMannerHost (painter/buildings/manner_host.gd).
 */

#include "res://painter/shaders/painter_noise.gdshaderinc"
#include "res://painter/shaders/light_pool.gdshaderinc"
#include "res://painter/shaders/painter_structure_common.gdshaderinc"
#include "res://painter/shaders/painter_snow.gdshaderinc"
#include "res://painter/shaders/painter_building_burn.gdshaderinc"
#include "res://painter/shaders/painter_air.gdshaderinc"
#include "res://painter/shaders/painter_cloud_shadow.gdshaderinc"

global uniform vec4 weather_surface;

uniform int pattern = 0;
uniform int pick = 0;
// How a board or log wall is drawn (no host sets it: the default 0 is the shipped look): 0 one dark
// line per board, 1 boards drawn like the stones (p_boards), 4 painted wood, color first: the
// boards of 1 at half their contrast under broad washes, honey in the sun, a warm umber-taupe shade
// under broad soft lilac glazes, an olive moss band at the foot. (2 and 3 retired.)
uniform int wood_manner = 0;
// Painted wood's palette (wood_manner 4): linear colors over their luminance (0.3, 0.55, 0.15), so
// a tone keeps its value and takes the color (round 3, the look critic's targets in sRGB): honey
// (190,155,105), straw and amber 8 degrees either side, an umber-taupe shade (135,115,98), a lilac
// glaze (140,126,146), olive moss (120,140,70). WOOD_LIFT lifts the sun, the middle and the shade
// tones (round 2 read dark beside the stone house). The middle tone has the sun's lift: a sunlit
// gable sits at the middle tone (round 3's read beige).
const vec3 WOOD_HONEY = vec3(1.447, 0.921, 0.396);
const vec3 WOOD_STRAW = vec3(1.328, 0.99, 0.377);
const vec3 WOOD_AMBER = vec3(1.63, 0.829, 0.361);
// (Round 4's shade, a lilac at half this chroma with a third of the boards honey-taupe, read as
// gray-lilac painted siding; round 5 makes the shade umber and the lilac a glaze.)
// (Round 6, the critic's measures: the stone's sun-to-shade step was 84 against the wood's 38, and
// the shade read greige. The shade is a warmer, darker umber (125,100,82); the lilac a darkening
// glaze, a multiply; the sun lifted to (212,175,118).)
const vec3 WOOD_UMBER = vec3(1.5, 0.86, 0.5);
const vec3 WOOD_GLAZE = vec3(0.82, 0.8, 0.95);
const vec3 WOOD_DARK = vec3(0.56, 0.51, 0.5);
const vec3 WOOD_DRIP = vec3(0.8, 0.77, 0.8);
const vec3 WOOD_SEAM = vec3(0.5, 0.4, 0.32);
// A board wall's seam weight at every joint (round 14; round 5's broken seams, two joints in five,
// were 1): soft in the shade, lighter in the sun, where since round 15 it is the joint's only line.
const float BOARD_SEAM = 0.6;
const vec3 WOOD_OLIVE = vec3(0.9, 1.25, 0.29);
const vec3 WOOD_LIFT = vec3(1.65, 1.65, 1.4);
uniform vec3 ramps[30];
// A roof's: the OKLab of each ramp's middle tone in the mood a recipe's paint is read in
// (PainterBuildings.paint_refs), what a roof piece with no record turns from to its own paint.
uniform vec3 paint_ref[5];
uniform float snow = 0.0;
uniform vec3 snow_ramp[3];
// False draws winter's roofs without their blanket meshes: every roof takes the shared layer
// painted on its face, as a roof with no record does (no host sets it: the default is the shipped look).
uniform bool snow_body = true;
// The snow body's calm paint (card snow-calm-cells, the owner's pick of spike 8's three: cells;
// owner: "too ripply-swirly", "less oil-slick like"). The body's plan is cut into jittered cells
// (`calm_cell` meters across the wind, longer along it), keyed to the asset's own plan point (v_ap)
// so they ride with it and run on over a ridge or round a cone. Each cell shifts the shared washes
// by its own constant (up to `calm_shift` meters along the eave, 0.45 of it up the slope), turns
// them by up to `calm_turn` radians and takes its own tone (`calm_cell_tone`), so a roof breaks into
// a few soft patches of brushwork that do not line up. Within `calm_edge` (of a cell) of an edge the
// two nearest cells' PAINT is cross-faded (blending their frames sheared the washes into thin
// straight creases, spike 8 round 2). `calm_wash` the washes' strength (1: as snow_paint lays them).
// Tuned from the owner's verdict settings (edge 0.3, turn 0.6, tone 0.35) toward calmer (card
// snow-calm-cells round 1, zoom 16 on the street and low sun): each cell's own tone with a narrow
// edge read as a flat angular plane, and neighbors' washes crossing steeply as crumpled paper;
// so a wider edge (0.5), a smaller tone step (0.22) and a smaller turn (0.4).
uniform float calm_cell = 2.2;
uniform float calm_shift = 1.8;
uniform float calm_edge = 0.5;
uniform float calm_turn = 0.4;
uniform float calm_cell_tone = 0.22;
uniform float calm_wash = 1.35;
uniform float tone_lo = -0.08;
uniform float tone_hi = 0.48;
// How much of the key's light the faces show (PainterScene.key_lit()): through the blue hour every
// face fades to its shade color, as the ground does. A flat face would cross the swinging key's
// terminator all at once and pop from shade to lit, so it shows none of the swing.
uniform float key_lit = 1.0;
uniform float cast_amount = 0.94;
uniform float patch_freq = 0.42;
uniform float patch_mix = 0.85;
uniform float dab_freq = 1.1;
uniform float dabs = 0.3;
uniform float dab_wall = 0.45;
uniform float marks = 1.0;
uniform float ink = 0.55;
uniform float contact = 0.4;
uniform float contact_m = 0.8;
uniform float eave = 0.35;

// Packed per-piece manner data (2 RGBA32F texels per piece, width 512, PainterMannerPieces):
//   texel 0: ((+/-)u_len, v_len, code + course_m, taper16 + accent_frac)
//   texel 1: (course_m, taper, frame_kind, wrap_u)
uniform sampler2D piece_tex : filter_nearest, repeat_disable;
instance uniform int piece_base = 0;
// Watercolor pigment pooling along wash boundaries and concave cavities (0.0 preserves strict
// parity with baseline houses; > 0 enables edge rim darkening and joint cavity pooling).
uniform float wash_rim = 0.0;
uniform float cavity_pool = 0.0;
// Multi-floor cutaway ceiling: pieces with floor_index strictly above cutaway_floor collapse in vertex.
uniform float cutaway_floor = 999.0;

// Two numbers (0..1) of the building, set per mesh instance by PainterMannerHost.building_seed, so
// a building's walls, roof, door and chimney agree and two houses of one kind do not.
instance uniform vec2 bld = vec2(0.5);
// How far the wind scoured a blanket's crest (snow_gap; 1 on the hand-drawn houses).
instance uniform float scour = 1.0;

// Packed varyings (12 user varyings total, 27/31 Metal slots — leaves 4 full vec4 varying slots
// free on macOS Metal):
//   v_wp_h:     xyz = world position, w = normalized height (COLOR.a)
//   v_wn_ledge: xyz = world normal, w = narrow level ledge width (CUSTOM1.x)
//   v_fuv:      xy = piece frame UVs (UV2), zw = recipe UVs (UV)
//   v_ap_mask:  xy = asset plan XZ (VERTEX.xz), z = cavity (or snow shade for code 10), w = wash_edge_sd
//   v_rec:      flat per-piece texel 0 fetched once per vertex from piece_tex ((+/-)u_len, v_len, code+course, taper16+acc)
//   v_tone:     flat tone ramp index
//   v_turn:     paint_turn for unrecorded/curved roofs (z == 0: none)
varying vec4 v_wp_h;
varying vec4 v_wn_ledge;
varying vec4 v_fuv;
varying vec4 v_ap_mask;
varying flat vec4 v_rec;
varying flat int v_tone;
varying flat vec4 v_turn;

// Fragment-to-light varyings (5 packed vec4s instead of 7 separate varyings):
//   f_nw:    xyz = shading normal, w = light wobble
//   f_shd_c: rgb = shade color, a = cast shadow edge half-width
//   f_mid_c: rgb = mid color, a = cast shadow shade share
//   f_lit_c: rgb = lit color, a = light-pool course factor (lp_wall)
//   f_tune:  xyzw = light step & cast shadow tuning
varying vec4 f_nw;
varying vec4 f_shd_c;
varying vec4 f_mid_c;
varying vec4 f_lit_c;
varying vec4 f_tune;

// A wall's share of the variant patches and of the dabs, and its light step's wobble (card
// painter-walls-round3, owner on the grimdark streets: "the walls are still splotchy"): a wall is a
// few broad soft tones, lit or not as a whole face, its weathering at the foot.
const float WALL_PATCHES = 0.55;
const float WALL_DABS = 0.45;
const float WALL_WOBBLE = 0.03;
// The wind in the plan (PainterSnowForms.WIND): the calm paint's cells run longer along it.
const vec2 CALM_WIND = vec2(0.8, 0.6);

// The calm paint. Cell `c`'s frame for slope frame point `f`: the washes turned by up to
// `calm_turn` radians and shifted (meters along the eave and up the slope); z the cell's tone
// (-1 darker to 1 lighter).
vec3 calm_cell_frame(vec2 c, vec2 f) {
	vec2 h = vec2(p_hash(vec3(c, 93.0)), p_hash(vec3(c, 94.0))) * 2.0 - 1.0;
	float a = (p_hash(vec3(c, 95.0)) * 2.0 - 1.0) * calm_turn;
	vec2 r = vec2(cos(a) * f.x - sin(a) * f.y, sin(a) * f.x + cos(a) * f.y);
	return vec3(r + calm_shift * h * vec2(1.0, 0.45), p_hash(vec3(c, 96.0)) * 2.0 - 1.0);
}

// The calm paint's cells at asset plan point `plan`: the nearest cell (`c1`), the second nearest
// (`c2`) and the second's share (0 inside a cell, 0.5 on the edge). A 3x3 search: the jitter (0.7
// of a cell) puts a nearer point outside a 2x2 block, and a 2x2 block's switch at a cell's middle
// would draw a straight seam.
float calm_cells(vec2 plan, out vec2 c1, out vec2 c2) {
	vec2 q = vec2(dot(plan, CALM_WIND) * 0.6, dot(plan, vec2(-CALM_WIND.y, CALM_WIND.x))) / calm_cell;
	vec2 i = floor(q);
	vec2 fq = fract(q);
	float d1 = 9.0;
	float d2 = 9.0;
	c1 = i;
	c2 = i;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 o = vec2(float(x), float(y));
			vec2 c = i + o;
			vec2 jit = vec2(p_hash(vec3(c, 91.0)), p_hash(vec3(c, 92.0)));
			vec2 dv = o + 0.15 + 0.7 * jit - fq;
			float d = dot(dv, dv);
			if (d < d1) {
				d2 = d1;
				c2 = c1;
				d1 = d;
				c1 = c;
			} else if (d < d2) {
				d2 = d;
				c2 = c;
			}
		}
	}
	return 0.5 * (1.0 - smoothstep(0.0, calm_edge, sqrt(d2) - sqrt(d1)));
}

// The snow body's paint (snow_paint's x, y, z, w) at asset plan point `plan`, slope frame point
// `f`, `broad` as snow_paint's: the shared paint in the nearest cell's frame, cross-faded with the
// second's only inside the edge band (where the second's share passes 1 %: below it the paint's
// step is a few thousandths of a tone), then the washes strengthened and the two cells' tones laid
// on, cross-faded everywhere (one hash).
vec4 calm_paint(vec2 plan, vec2 f, float broad) {
	vec2 c1;
	vec2 c2;
	float k = calm_cells(plan, c1, c2);
	vec3 f1 = calm_cell_frame(c1, f);
	vec4 sp = snow_paint(f1.xy, broad);
	if (k > 0.01) {
		sp = mix(sp, snow_paint(calm_cell_frame(c2, f).xy, broad), k);
	}
	float tone = mix(f1.z, p_hash(vec3(c2, 96.0)) * 2.0 - 1.0, k);
	sp.xy *= calm_wash;
	sp.x += max(-tone, 0.0) * calm_cell_tone;
	sp.y += max(tone, 0.0) * calm_cell_tone * 1.5;
	return sp;
}

void vertex() {
	int floor_idx = int(floor(CUSTOM0.w + 0.01));
	if (float(floor_idx) > cutaway_floor) {
		// Cull cutaway upper-floor triangles in vertex stage (zero fragment discard / early-Z penalty).
		VERTEX = vec3(0.0);
	}
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wn = normalize(mat3(MODEL_MATRIX) * NORMAL);
	v_wp_h = vec4(wp, COLOR.a);
	v_wn_ledge = vec4(wn, CUSTOM1.x);
	v_tone = tone_of(pick, COLOR.rgb);
	if (pick == 3 && v_tone <= 1) {
		// A door or shutter's paint, by building: timber, the clay's red, the slate's blue or the
		// turf's green (the palette's own roles), so a street of one house kind has doors of several
		// colors. A wall's shutters and its door share the building's pick.
		v_tone = bld.x < 0.3 ? 0 : (bld.x < 0.58 ? 1 : (bld.x < 0.8 ? 3 : 2));
	} else if (pick == 2 && v_tone != 0) {
		// A wooden roof (a stone house's): slate, shingle or, now and then, a turfed one.
		v_tone = bld.y < 0.4 ? 1 : (bld.y < 0.82 ? 2 : 3);
	} else if (pick == 8) {
		// The snow's own material (card painter-look-roofs-winter): a blanket carries its roof's
		// paint in COLOR.rgb and the roof's kind in COLOR.a (eighths: 1 tile, 2 wood, 3 thatch, 4
		// slate, 5 shingle, 6 turf; a strip or cap keeps white, 8), so the snow can take the tone of
		// the roof under it: tinted by roof type and cut away to its ramp. The picks agree with the
		// roof piece's own (a wooden roof's slate, shingle or turf by building).
		int rk = int(COLOR.a * 8.0 + 0.5);
		v_tone = rk == 1 ? roof_tone(COLOR.rgb, false) : (rk == 2 ? roof_tone(COLOR.rgb, true) : (rk == 3 ? 4 : (rk >= 4 && rk <= 6 ? rk - 3 : 0)));
		if (rk == 2 && v_tone != 0) {
			v_tone = bld.y < 0.4 ? 1 : (bld.y < 0.82 ? 2 : 3);
		}
	}
	v_fuv = vec4(UV2, UV);
	int pid = int(floor(CUSTOM0.x + 0.5));
	bool curved_paint = fract(CUSTOM0.w + 0.01) > 0.25;
	v_ap_mask = vec4(VERTEX.xz, CUSTOM0.y, CUSTOM0.z);
	v_rec = vec4(0.0, 0.0, 0.0, 0.5);
	if (pid > 0) {
		// Fetch per-piece record once per vertex (~35x fewer fetches than per-fragment on Metal TBDR).
		int t0 = (pid + piece_base) * 2;
		ivec2 tc = ivec2(t0 & 511, t0 >> 9);
		ivec2 tsz = textureSize(piece_tex, 0);
		if (t0 >= 0 && tc.x < tsz.x && tc.y < tsz.y) {
			v_rec = texelFetch(piece_tex, tc, 0);
		}
	}
	v_turn = vec4(1.0, 0.0, 0.0, 1.0);
	if (pattern >= 5 && pick <= 2 && (pid == 0 || curved_paint)) {
		// A roof piece with no record or a round/Taper/profile roof: its color follows the
		// recipe's roof paint (paint_turn).
		vec3 lab = paint_lab(COLOR.rgb);
		bool gray = paint_gray(lab, pick);
		if (pick > 0 && !gray) {
			v_tone = paint_roof_tone(lab);
		} else if (pick == 0 && pattern == 6 && !gray) {
			v_tone = paint_slate_tone(lab);
		}
		v_turn = paint_turn(lab, paint_ref[v_tone], gray);
	}
}

// (p_n2 and p_wash, the 2D stroke noise and the broad washes, live in painter_noise.gdshaderinc:
// the shared roof snow paints with them too.)

float p_line(float x, float w) {
	float f = fract(x);
	float d = min(f, 1.0 - f);
	float detail = 1.0 - smoothstep(0.25, 0.6, fwidth(x));
	return (1.0 - smoothstep(w * 0.5, w, d)) * detail;
}

// A band `w` meters wide centered `at` meters along x.
float p_band(float x, float at, float w) {
	return 1.0 - smoothstep(w * 0.35, w * 0.5, abs(x - at));
}

// Short strokes along x in rows `row` meters high: cells about `cell` meters long (each row its
// own length, 0.6 to 1.5 times), `share` of them drawn, each its own width (0.6 to 1.3 times
// `width`) and place in the row, tapered and dry. Returns (dark, light) for the cell's own value.
vec2 p_strokes(vec2 f, float row, float cell, float share, float width, float dark_share, float seed) {
	float r = f.y / row;
	float ri = floor(r);
	float len = cell * mix(0.6, 1.5, p_hash(vec3(ri, seed, 2.0)));
	float x = f.x / len + p_hash(vec3(ri, seed, 1.0)) * 7.0;
	float ci = floor(x);
	float h = p_hash(vec3(ri, ci, seed));
	float h2 = p_hash(vec3(ci, ri, seed + 4.0));
	float fx = fract(x);
	float fy = fract(r) - (h2 - 0.5) * 0.3;
	float w = width * mix(0.6, 1.3, h2);
	float body = smoothstep(0.0, 0.18, fx) * (1.0 - smoothstep(0.72, 1.0, fx));
	body *= 1.0 - smoothstep(w * 0.3, w * 0.5, abs(fy - 0.5));
	float dry = smoothstep(0.25, 0.45, p_n2(vec2(f.x * 7.0, ri * 3.1), seed));
	float on = step(1.0 - share, h) * body * mix(0.35, 1.0, dry);
	float is_dark = step(h, 1.0 - share + share * dark_share);
	return vec2(on * is_dark, on * (1.0 - is_dark));
}

// Seamless 360-degree wrapped roof strokes for conical/cylindrical pieces.
vec2 p_strokes_wrap(vec2 f, float row, float cell, float share, float width, float dark_share, float seed, float wrap_ul) {
	float wul = max(wrap_ul, 0.1);
	float r = f.y / row;
	float ri = floor(r);
	float raw_len = cell * mix(0.6, 1.5, p_hash(vec3(ri, seed, 2.0)));
	float n_cols = max(round(wul / max(raw_len, 0.05)), 4.0);
	float len = wul / n_cols;
	float x = f.x / len + floor(p_hash(vec3(ri, seed, 1.0)) * n_cols);
	float ci = mod(floor(x), n_cols);
	float h = p_hash(vec3(ri, ci, seed));
	float h2 = p_hash(vec3(ci, ri, seed + 4.0));
	float fx = fract(x);
	float fy = fract(r) - (h2 - 0.5) * 0.3;
	float w = width * mix(0.6, 1.3, h2);
	float body = smoothstep(0.0, 0.18, fx) * (1.0 - smoothstep(0.72, 1.0, fx));
	body *= 1.0 - smoothstep(w * 0.3, w * 0.5, abs(fy - 0.5));
	float dry = smoothstep(0.25, 0.45, p_n2(vec2(mod(f.x, wul) * 7.0, ri * 3.1), seed));
	float on = step(1.0 - share, h) * body * mix(0.35, 1.0, dry);
	float is_dark = step(h, 1.0 - share + share * dark_share);
	return vec2(on * is_dark, on * (1.0 - is_dark));
}

// Dry-brushed stones on a wall frame `f` (meters) in courses `cr` high (`fw` a meter's pixel
// footprint): per course its own stone length (1.4 to 2.4 courses) and offset; per stone a crisp
// shape (each side its own inset, the edge broken by the drag of a dry brush along the course)
// and a tone of its own: about a third darker, a quarter lighter, the rest the wall's. A dark
// joint stroke runs under some stretches of a course and beside some stones. Returns (dark,
// light, a value shift for the stone).
vec3 p_stones(vec2 f, float cr, float fw, float seed) {
	float r = f.y / cr;
	float ri = floor(r);
	float len = cr * mix(1.4, 2.4, p_hash(vec3(ri, seed, 3.0)));
	float x = f.x / len + p_hash(vec3(ri, seed, 1.0)) * 5.0;
	float ci = floor(x);
	float h = p_hash(vec3(ri, ci, seed + 2.0));
	float h2 = p_hash(vec3(ci, ri, seed + 4.0));
	vec2 q = vec2(fract(x) * len, fract(r) * cr);
	float drag = p_n2(vec2(f.x * 4.0, f.y * 18.0), seed);
	float l = 0.02 + 0.06 * h2;
	float rt = 0.02 + 0.06 * fract(h2 * 7.3);
	float b = 0.015 + 0.035 * fract(h * 5.1);
	float t = 0.015 + 0.035 * fract(h * 9.7);
	float edge = min(min(q.x - l, len - rt - q.x), min(q.y - b, cr - t - q.y)) + (drag - 0.5) * 0.05;
	float inside = smoothstep(0.0, max(fw * 1.2, 0.006), edge);
	float dry = mix(0.45, 1.0, smoothstep(0.3, 0.6, drag));
	float dk = inside * dry * smoothstep(0.6, 0.66, h) * mix(0.35, 0.72, fract(h * 13.1));
	float lt = inside * dry * (1.0 - smoothstep(0.26, 0.32, h)) * mix(0.35, 0.65, fract(h * 17.3));
	float jw = max(0.02, fw * 1.6);
	float under = (1.0 - smoothstep(jw * 0.5, jw, q.y)) * step(0.6, p_n2(vec2(f.x * 0.9, ri), seed + 8.0));
	float beside = (1.0 - smoothstep(jw * 0.5, jw, q.x)) * step(0.72, h2);
	float joint = max(under, beside) * mix(0.55, 1.0, drag);
	return vec3(dk + joint * 0.55, lt, (fract(h * 3.7) - 0.5) * inside);
}

// Seamless 360-degree wrapped stones on cylindrical tower walls (circumference `wrap_ul`).
// Samples course wander on a periodic circle so there is zero vertical seam jump at 0 / wrap_ul.
vec3 p_stones_wrap(vec2 f, float cr, float fw, float seed, float wrap_ul, float acc) {
	float wul = max(wrap_ul, 0.1);
	float ang = f.x / wul * 6.2831853;
	float cw = p_n2(vec2(cos(ang), sin(ang)) * (wul * 0.1) + vec2(acc * 3.0, 0.0), 14.0);
	f.y += (cw - 0.5) * cr * 0.4;
	float r = f.y / cr;
	float ri = floor(r);
	float raw_len = cr * mix(1.4, 2.4, p_hash(vec3(ri, seed, 3.0)));
	float n_stones = max(round(wul / max(raw_len, 0.05)), 4.0);
	float len = wul / n_stones;
	float x = f.x / len + floor(p_hash(vec3(ri, seed, 1.0)) * n_stones) + 0.5 * mod(ri, 2.0);
	float ci = mod(floor(x), n_stones);
	float fx_noise = mod(f.x, wul);
	float h = p_hash(vec3(ri, ci, seed + 2.0));
	float h2 = p_hash(vec3(ci, ri, seed + 4.0));
	vec2 q = vec2(fract(x) * len, fract(r) * cr);
	float drag = p_n2(vec2(fx_noise * 4.0, f.y * 18.0), seed);
	float l = 0.02 + 0.06 * h2;
	float rt = 0.02 + 0.06 * fract(h2 * 7.3);
	float b = 0.015 + 0.035 * fract(h * 5.1);
	float t = 0.015 + 0.035 * fract(h * 9.7);
	float edge = min(min(q.x - l, len - rt - q.x), min(q.y - b, cr - t - q.y)) + (drag - 0.5) * 0.05;
	float inside = smoothstep(0.0, max(fw * 1.2, 0.006), edge);
	float dry = mix(0.45, 1.0, smoothstep(0.3, 0.6, drag));
	float dk = inside * dry * smoothstep(0.6, 0.66, h) * mix(0.35, 0.72, fract(h * 13.1));
	float lt = inside * dry * (1.0 - smoothstep(0.26, 0.32, h)) * mix(0.35, 0.65, fract(h * 17.3));
	float jw = max(0.02, fw * 1.6);
	float under = (1.0 - smoothstep(jw * 0.5, jw, q.y)) * step(0.6, p_n2(vec2(fx_noise * 0.9, ri), seed + 8.0));
	float beside = (1.0 - smoothstep(jw * 0.5, jw, q.x)) * step(0.72, h2);
	float joint = max(under, beside) * mix(0.55, 1.0, drag);
	return vec3(dk + joint * 0.55, lt, (fract(h * 3.7) - 0.5) * inside);
}

// The corner stones of a stone wall frame `f` (`ul` its length, courses `cr` high): from each
// corner a long stone, then a short one, course by course (0.52 and 0.3 m, each its own length),
// paler than the wall, each with a dark joint at its inner end and under it, its edge broken by
// the dry brush (card painter-buildings-fix4: the stone house's corners read ruled). Returns
// (dark, light, a value shift, the share that is corner stone).
vec4 p_quoin(vec2 f, float cr, float ul, float fw, float seed) {
	float r = f.y / cr;
	float ri = floor(r);
	float h = p_hash(vec3(ri, seed, 21.0));
	float len = (mod(ri, 2.0) < 1.0 ? 0.52 : 0.3) * mix(0.8, 1.2, h);
	float cd = min(f.x, ul - f.x);
	float drag = p_n2(vec2(f.x * 4.0, f.y * 18.0), seed + 5.0);
	float w = max(fw * 1.2, 0.006);
	float in_q = 1.0 - smoothstep(len - w, len, cd + (drag - 0.5) * 0.05);
	float qy = fract(r) * cr;
	float jw = max(0.02, fw * 1.6);
	float beside = (1.0 - smoothstep(jw * 0.5, jw, abs(cd + (drag - 0.5) * 0.05 - len)));
	float under = (1.0 - smoothstep(jw * 0.5, jw, qy)) * (1.0 - smoothstep(len, len + 0.06, cd));
	float dry = mix(0.5, 1.0, smoothstep(0.3, 0.6, drag));
	return vec4(max(beside, under) * 0.6 * dry, in_q * 0.32 * dry, (fract(h * 5.3) - 0.5) * 0.5, in_q);
}

// Boards drawn like the stones (wood_manner 1 and 4; card look-wood-walls: the board cottage read
// thin beside the stone house). On a board frame `g` (x along the boards, y across them, meters)
// boards about `cr` wide, each its own width (a joint wanders up to a sixth of a board either way),
// tone and value: about a third darker, a quarter lighter, at `tone` of that (painted wood's boards
// are half as contrasted: board after board read as a barcode). A lapped joint: a lit catch along
// the proud board's edge and a dark shadow line under it on the next, both broken; a butt joint
// across half the boards, each at its own height; a few broad, sparse grain strokes along the
// boards. `logs` 1 draws painted logs: each log's height wanders a quarter either way (round 5's
// courses read metronomic) and no butt joints cross them. `whole` 1 draws no joint of its own (no
// shadow line, catch or butt joint): a painted board wall's seams are one whole line the caller draws
// on both faces. Returns (dark, light, the board's value shift, the position up the board).
vec4 p_boards(vec2 g, float cr, float fw, float seed, float tone, float logs, float whole) {
	float t = g.y / cr;
	float k = floor(t + 0.5);
	float jit = 0.34 + 0.16 * logs;
	float bk = k + (p_hash(vec3(k, seed, 31.0)) - 0.5) * jit;
	float bi = t < bk ? k - 1.0 : k;
	float d = (t - bk) * cr;
	float h = p_hash(vec3(bi, seed, 33.0));
	float h2 = p_hash(vec3(bi, seed, 35.0));
	float drag = p_n2(vec2(g.x * 3.0, g.y * 14.0), seed);
	float dry = mix(0.55, 1.0, smoothstep(0.3, 0.6, drag));
	float jw = max(0.018, fw * 1.5);
	float brk = step(0.25, p_n2(vec2(g.x * 0.8, k), seed + 3.0));
	float bl = mix(1.3, 2.6, h2);
	float by = fract(g.x / bl + h * 3.0) * bl;
	float butt = (1.0 - smoothstep(jw * 0.5, jw, by)) * step(0.5, h2) * step(0.05, abs(d)) * (1.0 - logs) * (1.0 - whole);
	vec2 gs = p_strokes(g, cr * 0.5, 1.4, 0.3, 0.4, 0.6, seed + 7.0);
	float dk = (smoothstep(0.62, 0.68, h) * mix(0.3, 0.6, fract(h * 13.1)) * dry + gs.x * 0.35) * tone + butt * 0.5;
	float lt = ((1.0 - smoothstep(0.24, 0.3, h)) * mix(0.3, 0.55, fract(h * 17.3)) * dry + gs.y * 0.25) * tone;
	float z = fract(h * 3.7) - 0.5;
	float lit_edge = (1.0 - smoothstep(jw * 0.6, jw * 1.3, -d)) * step(d, 0.0) * brk;
	float shade = (1.0 - smoothstep(jw * 0.5, jw * 1.6, d + (drag - 0.5) * 0.01)) * step(0.0, d);
	// (A log's own gap line draws its joint: the lapped board's shadow and catch would band it.)
	// The shadow line is whole and of one weight from foot to eave (round 14, the owner: "some of the
	// plank seams are cut off"; its strength broke with `brk` along the board); the catch still breaks.
	// Round 15: on a painted board wall neither (`whole`): in the sun the catch, on beside the shadow
	// line in a quarter of the board and off in the rest, and the line's dragged edge read as dashes.
	dk += shade * 0.55 * (1.0 - 0.8 * logs) * (1.0 - whole);
	lt += lit_edge * 0.45 * (1.0 - 0.8 * logs) * (1.0 - whole);
	// How far up its board the point is, 0 at the joint below to 1 at the joint above (a log's
	// round profile).
	float b0 = bi + (p_hash(vec3(bi, seed, 31.0)) - 0.5) * jit;
	float b1 = bi + 1.0 + (p_hash(vec3(bi + 1.0, seed, 31.0)) - 0.5) * jit;
	return vec4(dk, lt, z, clamp((t - b0) / max(b1 - b0, 0.01), 0.0, 1.0));
}

// Painted logs over procgen's round logs (round 13; the owner: "bring the shape of the logs through
// the walls"): the facets light each log, so the paint follows the geometry's courses instead of its
// own. `u` is the place in the course (UV y, 0 at the lower joint, 1 at the upper) and `cr` the
// geometry's course (the record's log_course), so a log's center g.y + (0.5 - u) cr stands still
// along it and names the log. Each log its own value shift, smooth in that center (a hash would
// flicker where the facets' place is not quite linear in height), and a few broad grain strokes.
// Returns as p_boards.
vec4 p_logs(vec2 g, float cr, float u, float seed, float tone) {
	vec2 gs = p_strokes(g, cr * 0.5, 1.4, 0.3, 0.4, 0.6, seed + 7.0);
	float c = (g.y + (0.5 - u) * cr) / cr;
	float z = 0.5 * (0.6 * sin(c * 2.39996 + seed) + 0.4 * sin(c * 5.0832 + seed * 1.7));
	return vec4(gs.x * 0.35 * tone, gs.y * 0.25 * tone, z, u);
}

void fragment() {
	ALBEDO = vec3(1.0);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
	vec3 n = normalize(v_wn_ledge.xyz);
	vec3 wp = v_wp_h.xyz;
	float v_h = v_wp_h.w;
	float v_ledge = v_wn_ledge.w;
	vec2 v_ap = v_ap_mask.xy;
	vec2 v_bld = bld;
	if (building_break(wp, clamp(v_h, 0.0, 1.0))) {
		discard;
	}
	vec4 rec0 = v_rec;
	int code = int(floor(rec0.z + 0.01));
	float course_m = fract(rec0.z + 0.01) - 0.01;
	float taper = floor(rec0.w) / 16.0;
	float acc = fract(rec0.w);
	bool wrap_u = rec0.x < 0.0;
	vec2 f = v_fuv.xy;
	float ul = abs(rec0.x);
	float vl = rec0.y;
	bool on_course = code == 1 || code == 3;
	bool on_slope = code == 2 || code == 8;
	// The dabs' noise and the light's wobble. A piece with a record draws them from its own frame,
	// stretched along its strokes (along the courses on a wall, down the fall line on a roof), so
	// a dab is a brushed patch and a light edge or a tree's shadow breaks into brush marks, never
	// a round blot or a smear; two noises there, so a dab never carries a ring of light (card
	// painter-buildings-fix). A piece with none keeps A3b's one 3D noise for both.
	float bn;
	float wob;
	if (code > 0) {
		vec2 k = on_course ? vec2(0.8, 3.5) : (on_slope ? vec2(0.45, 0.9) : vec2(1.1));
		bn = p_n2(f * k + acc * 13.0, 33.0);
		wob = bn;
		if (on_course || on_slope) {
			// On a roof slope, patches laid along the courses (streaks down the fall line read as
			// gray smears in a tree shadow's penumbra, card painter-buildings-fix2).
			wob = p_n2(f * (on_course ? vec2(1.2, 6.0) : vec2(1.0, 2.2)) + acc * 5.0, 35.0);
			bn += on_slope ? (wob - 0.5) * 0.25 : 0.0;
		}
	} else {
		bn = p_noise(wp * dab_freq + 33.0);
		wob = bn;
	}
	float pn = mix(p_noise(wp * patch_freq + 7.0), bn, 0.3);
	float variant = mix(0.5, smoothstep(0.36, 0.64, pn), patch_mix);
	float dark = 0.0;
	float light = 0.0;
	// How much of the leaf ramp (ramps 6 to 11 of a stone or slate material) lies over the tone:
	// moss climbing a wall from its foot, lichen dabs on stones and slates (card painter-look-houses).
	float moss = 0.0;
	// A slate roof (a tile roof whose paint picks slate too) is laid slate by slate and wears a
	// ridge cap of the clay's ramp (card painter-look-houses2): `cap` the share of the ridge cap,
	// `warm` the share of slates weathered to the shingle's brown; a chimney (pick 6 and 7)
	// takes the stone's ramp (slot 0) or the clay's (slot 12), `pale` the share of its collar.
	bool slate = code == 2 && (pattern == 6 || ((pattern == 5 || pattern == 7) && v_tone == 1));
	float cap = 0.0;
	float warm = 0.0;
	float mauve = 0.0;
	float pale = 0.0;
	// A stone's own shift (the p_stones value, -0.5 to 0.5, where the stones are drawn): it also
	// turns the stone's color, warm or cool (card painter-look-houses3: a flat khaki-gray wall).
	float stone_z = 0.0;
	// A board's (or band's) own shift where wood_manner draws them, and how far its sun side is
	// weathered to silver.
	float wood_z = 0.0;
	// Painted wood (wood_manner 4): the boards' own dark and light, which its shade drops, and a seam
	// or log gap's warm dark line (0 to 1).
	vec3 wood_ridge = vec3(0.0);
	// Painted wood's accents (round 6): a patch over two to four boards (-1 to 1), a dark umber board
	// (0 to 1), a drip streak under the eave (0 to 1), and a log's underside band, which its sun eases.
	vec4 wood_paint = vec4(0.0);
	float wood_silver = 0.0;
	// Painted wood's (wood_manner 4) moss-green foot.
	float wood_moss = 0.0;
	int chim_base = 0;
	if (code == 4 && pick >= 6) {
		chim_base = (pick == 7 && ul < 0.5) || (pick == 6 && v_bld.x < 0.42) ? 12 : 0;
	}
	float dab = (pattern >= 5 ? 1.0 : dab_wall * WALL_DABS) * dabs;
	// A roof's dabs are a few subtle brushed patches (blotches read as stains); a slate's fewer. A
	// roof with no record (a round or Taper roof: one broad mass) takes half its variant patches and
	// half its dabs as well (card painter-roofs-ivy: they read blotchy).
	bool loose_roof = code == 0 && pattern >= 5;
	variant = mix(0.5, variant, loose_roof ? 0.5 : (pattern < 5 ? WALL_PATCHES : 1.0));
	float dab_hi = on_slope ? 0.68 : 0.62;
	float dab_lit = on_slope || loose_roof ? 0.5 : 1.0;
	// (A roof's dark dabs are halved, card painter-look-houses3: soft dark blotches read as damp stains.)
	dark += smoothstep(dab_hi, dab_hi + 0.1, bn) * dab * (pattern == 6 ? 0.35 : (on_slope ? 0.5 : 1.0)) * dab_lit;
	light += (1.0 - smoothstep(0.28, 0.38, bn)) * dab * 0.8 * dab_lit;
	vec2 flat_n = n.xz;
	float flat_len = length(flat_n);
	vec2 down = flat_len > 0.02 ? flat_n / flat_len : vec2(0.0, 1.0);
	vec2 across = vec2(-down.y, down.x);
	float up = n.y;
	// The face's own up (its flat normal from the position's derivatives, taken outside every
	// branch), which the snow law asks on a face with no roof: a trim board's smoothed normals tilt
	// up along its whole side, and asked with them the law laid a white stripe down a door jamb
	// (card snow-one-law round 1).
	vec3 face_n = normalize(cross(dFdx(wp), dFdy(wp)));
	float face_up = dot(face_n, n) < 0.0 ? -face_n.y : face_n.y;
	float u = dot(wp.xz, across);
	float h = clamp(v_h, 0.0, 1.0);
	// A meter's pixel footprint on the piece: fine marks fade from 4 cm a pixel, broad ones from
	// 8 cm, the ruled lines from 16 cm; past 30 cm no stroke is drawn at all (far views).
	float fw = length(fwidth(f));
	float detail = 1.0 - smoothstep(0.04, 0.09, fw);
	float broad = 1.0 - smoothstep(0.08, 0.16, fw);
	bool roofy = pattern >= 5;
	if (code > 0) {
		bool flat_roof = code == 8;
		bool wall = code == 1 || code == 3 || (flat_roof && pattern < 5);
		bool face = code == 1 || code == 3 || flat_roof;
		bool roof = code == 2 || (flat_roof && pattern >= 5);
		if (code == 2) {
			dark += eave * (1.0 - smoothstep(0.0, 0.16, h));
			light += 0.35 * smoothstep(0.82, 1.0, h);
			if (slate) {
				// A slate roof is one painted mass (card painter-look-houses3: a grid of tiles each
				// recolored, with a dash on every one, read as a quilt). A broad sweep across the
				// plane carries the color, light to dark and blue to mauve like the clay roofs'
				// orange to crimson; the slates are only suggested: every row a touch of its own
				// value (a stretch of rows, not confetti), each slate barely, a row's foot in
				// soft shade along some of its length, a few slab joints, no mark repeated.
				float sweep = p_n2(f * vec2(0.2, 0.3) + acc * 9.0, 90.0);
				float sweep2 = p_n2(f * vec2(0.5, 0.7) + acc * 5.0, 96.0);
				float blk = 1.0 - smoothstep(0.1, 0.3, fw / 0.26);
				float sr = (f.y + 0.1) / 0.26;
				float rowi = floor(sr);
				float rown = p_hash(vec3(rowi, 5.0, 3.0));
				float sc = f.x / 0.36 + 0.5 * mod(rowi, 2.0) + rown * 0.5;
				float sid = p_hash(vec3(rowi, floor(sc), 17.0 + acc * 9.0));
				variant = clamp(mix(variant, smoothstep(0.22, 0.78, sweep), 0.65) + (rown - 0.5) * 0.16 * blk + (sid - 0.5) * 0.1 * blk, 0.0, 1.0);
				// The sweep: a lit, slightly green-teal end to a deep mauve-blue one (the slate's own
				// ramp has little spread, so value and the clay's rose carry it).
				float sv = smoothstep(0.2, 0.8, sweep);
				light += (1.0 - sv) * 0.5 + smoothstep(0.62, 0.8, sweep2) * 0.1;
				dark += sv * 0.42;
				mauve = smoothstep(0.45, 0.85, sweep) * 0.32;
				// Lichen in a broad patch or two, most along the lower half, and a warm weathered
				// patch of the shingle's brown (a picked roof only) as one wash, not slate by slate.
				moss = smoothstep(0.6, 0.76, p_n2(f * vec2(0.35, 1.1) + acc * 9.0, 64.0)) * 0.24 * (1.0 - 0.6 * h);
				warm = smoothstep(0.7, 0.84, p_n2(f * vec2(0.4, 0.6) + acc * 7.0, 97.0)) * 0.3 * (pick > 0 ? 1.0 : 0.0);
				float rowvis = smoothstep(0.35, 0.62, p_n2(vec2(f.x * 0.45, rowi), 95.0));
				dark += smoothstep(0.76, 1.0, fract(sr)) * 0.17 * blk * rowvis
					+ p_line(sc, 0.06) * step(0.8, sid) * 0.14 * blk;
				light += (1.0 - smoothstep(0.0, 0.12, fract(sr))) * 0.16 * blk * rowvis;
				// The ridge cap: a roll along the ridge (0.27 m down each slope, its lower edge
				// wandering and soft), cut in 0.6 m lengths, a soft shade under it.
				float dr = vl - f.y;
				float edge = 0.4 + (p_n2(vec2(f.x * 2.4, acc * 5.0), 73.0) - 0.5) * 0.14;
				cap = (1.0 - smoothstep(edge - 0.06, edge + 0.05, dr)) * step(0.02, dr);
				dark += p_band(dr, edge + 0.06, 0.12) * 0.3 * step(0.02, dr) + cap * p_line(f.x / 0.6, 0.05) * 0.22;
				light += cap * (1.0 - smoothstep(0.0, 0.09, abs(dr - 0.07))) * 0.3;
			}
		}
		if (code == 1 || code == 3) {
			// The foot's contact shade, its top edge wandering (a hand-drawn base line).
			float hm = h * 16.0;
			float reach = contact_m * (0.55 + 0.9 * p_n2(vec2(f.x * 0.9, acc * 4.0), 12.0));
			dark += contact * (1.0 - smoothstep(reach * 0.25, reach, hm));
			if (pattern == 1) {
				// Moss climbs the stone from its foot in ragged tongues, with a few lichen dabs
				// higher up, so a stone wall has a colored base and a hand of its own.
				float mn = p_n2(vec2(f.x * 1.7, acc * 6.0), 61.0);
				float climb = 0.22 + 0.55 * mn;
				float tongue = 0.55 + 0.45 * smoothstep(0.35, 0.62, p_n2(f * vec2(5.0, 9.0) + acc * 3.0, 62.0));
				// (small, broken dabs on single stones: a broad one read as a green ink blot)
				float lichen = smoothstep(0.78, 0.9, p_n2(f * vec2(5.5, 7.5) + acc * 7.0, 63.0))
					* smoothstep(0.3, 0.6, p_n2(f * vec2(21.0, 27.0), 65.0)) * 0.45;
				moss = max((1.0 - smoothstep(climb * 0.4, climb, hm)) * tongue, lichen * step(0.3, hm));
			} else if ((pattern == 2 || pattern == 3) && wood_manner == 4) {
				// Painted wood: an olive band of moss along the foot, about 30 cm with a ragged top, and a
				// few dabs on the lower boards like the stone's lichen (a color over the board's, not the
				// leaf ramp a wood material lacks; round 2's tide climbed too thin to show).
				float top = 0.3 + (p_n2(vec2(f.x * 2.2, acc * 6.0), 61.0) - 0.5) * 0.26;
				float foot_band = 1.0 - smoothstep(top - 0.06, top + 0.02, hm);
				float spots = smoothstep(0.74, 0.84, p_n2(f * vec2(3.5, 5.0) + acc * 3.0, 62.0));
				wood_moss = max(foot_band, spots * 0.8 * (1.0 - smoothstep(0.6, 1.1, hm)));
			}
		}
		float cr = course_m > 0.05 ? course_m : (pattern == 2 ? 0.3 : (pattern == 3 ? 0.24 : 0.34));
		float block = 0.0;
		if (wall && pattern == 1) {
			// Stone, dry-brushed (p_stones): fades when a course is under about three pixels.
			// Cylindrical walls (`wrap_u`) sample course wander periodically inside p_stones_wrap
			// with zero corner quoins, keeping planar stone walls bit-identical to baseline.
			vec3 st;
			if (wrap_u) {
				st = p_stones_wrap(f, cr, fw, 3.0 + acc * 17.0, ul, acc);
			} else {
				vec2 fs = vec2(f.x, f.y + (p_n2(vec2(f.x * 0.6, acc * 3.0), 14.0) - 0.5) * cr * 0.4);
				st = p_stones(fs, cr, fw, 3.0 + acc * 17.0);
				if (code == 1) {
					vec4 q = p_quoin(fs, cr, ul, fw, 5.0 + acc * 11.0);
					st = vec3(st.x * (1.0 - q.w) + q.x, mix(st.y, q.y, q.w), mix(st.z, q.z, q.w));
				}
			}
			block = 1.0 - smoothstep(0.15, 0.35, fw / cr);
			// Where the stones are drawn, they carry the wall's light and dark: the wall's dabs
			// (laid along the courses) read as long pale bands at eye level, so they give way to
			// the stones' own (card painter-buildings-fix3).
			dark += (st.x - smoothstep(dab_hi, dab_hi + 0.1, bn) * dab) * block;
			light += (st.y - (1.0 - smoothstep(0.28, 0.38, bn)) * dab * 0.8) * block;
			variant = clamp(variant + st.z * 0.9 * block, 0.0, 1.0);
			stone_z = st.z * block;
			// A tree's dappled light breaks along the stones: each stone moves the cast edge its
			// own way (pale ovals of light on the wall read as glare, card painter-buildings-fix2).
			wob = mix(wob, 0.5 + st.z * 1.4, block);
		}
		if (wall && (pattern == 2 || pattern == 3) && wood_manner > 0) {
			// Boards and logs drawn (wood_manner; card look-wood-walls), the board frame along the
			// boards: a log wall's courses run along the wall, a board wall's boards up it.
			vec2 g = pattern == 2 ? f : f.yx;
			// (Painted wood's boards at half the contrast, its logs less: the washes carry it.)
			bool painted = wood_manner == 4;
			float logs = painted && pattern == 2 ? 1.0 : 0.0;
			// (Round 7: painted logs at 0.3, a whole darker log read as a stripe.)
			// (Round 15: a painted board wall's joints only the whole seam below, sun and shade alike.)
			float whole = painted && pattern == 3 ? 1.0 : 0.0;
			vec4 bd = p_boards(g, cr, fw, 3.0 + acc * 17.0, painted ? (pattern == 3 ? 0.4 : 0.3) : 1.0, logs, whole);
			// (Round 13: a round log's facets carry their place in the course; a piece without it, a
			// ledge or an older mesh, keeps the painted courses.)
			bool round_log = logs > 0.5 && fwidth(v_fuv.w) > 1e-6;
			bd = round_log ? p_logs(g, cr, clamp(v_fuv.w, 0.0, 1.0), 3.0 + acc * 17.0, 0.3) : bd;
			// (No corner board on a log wall or cylindrical wall.)
			if (code == 1 && logs < 0.5 && !wrap_u) {
				// Corner boards, as stone has quoins: a board 14 cm wide up each corner, paler,
				// a dark line at its inner edge.
				float cd = min(f.x, ul - f.x) + (p_n2(vec2(f.y * 3.0, acc), 15.0) - 0.5) * 0.01;
				float cb = 1.0 - smoothstep(0.13, 0.14, cd);
				float inner = (1.0 - smoothstep(0.01, 0.025, abs(cd - 0.145))) * (1.0 - cb);
				bd = vec4(bd.x * (1.0 - cb) + inner * 0.55, mix(bd.y, 0.3, cb), mix(bd.z, 0.2, cb), bd.w);
			}
			block = 1.0 - smoothstep(0.15, 0.35, fw / cr);
			dark += (bd.x - smoothstep(dab_hi, dab_hi + 0.1, bn) * dab) * block;
			light += (bd.y - (1.0 - smoothstep(0.28, 0.38, bn)) * dab * 0.8) * block;
			variant = clamp(variant + bd.z * (painted ? 0.35 : 0.8) * block, 0.0, 1.0);
			wood_z = bd.z * block;
			if (painted) {
				// A painted wall's shade drops the boards' own dark and light (round 4's shaded board
				// walls read as corrugated siding, a ridge on every board) and keeps a few broken seams,
				// about two joints in five, as a confident warm dark line.
				float sjw = max(0.018, fw * 1.5);
				float sgap = min(bd.w, 1.0 - bd.w) * cr;
				float sj = floor(g.y / cr + 0.5);
				float seam = step(0.6, p_hash(vec3(sj, acc, 41.0))) * step(0.3, p_n2(vec2(g.x * 0.7, sj), 43.0));
				float seam_w = 1.0 - smoothstep(sjw * 0.5, sjw * 1.2, sgap);
				// Round 14 (the owner, board 158: "some of the plank seams are cut off"): a board wall's
				// seams every joint, whole from foot to eave and of one soft weight; round 5's two in
				// five, each broken along its length by a noise, started and stopped partway up.
				if (pattern == 3) {
					seam = BOARD_SEAM;
					seam_w = 1.0 - smoothstep(sjw * 0.3, sjw * 1.4, sgap);
				}
				wood_ridge = vec3(bd.x, bd.y, seam * seam_w) * block;
				// The stone house's block-scale patches (round 6, the critic's Lsd16): a patch of two to
				// four boards a meter or so long, lighter and warmer or darker and cooler, its sides on the
				// joints (sampled at the board's middle). About one board in ten dark umber over part of
				// its length, and soft drip streaks down from the eave.
				float bc = g.y + (0.5 - bd.w) * cr;
				float bid = floor(bc / cr);
				float pn = p_n2(vec2(bc * 1.1, g.x * 0.75) + acc * 13.0, 93.0);
				wood_paint.x = (smoothstep(0.3, 0.7, pn) - 0.5) * 2.0 * block;
				float un = smoothstep(0.35, 0.6, p_n2(vec2(g.x * 0.6, bid * 0.37), 97.0));
				wood_paint.y = step(0.88, p_hash(vec3(bid, acc, 47.0))) * un * block;
				float drop = 0.45 + 0.9 * p_n2(vec2(f.x * 1.7, acc * 5.0), 96.0);
				float sn = smoothstep(0.6, 0.76, p_n2(vec2(f.x * 7.0, f.y * 0.45) + acc * 5.0, 95.0));
				wood_paint.z = sn * (1.0 - smoothstep(0.05, drop, vl - f.y));
			}
			if (painted && pattern == 2) {
				// Round logs (pattern 2; round 4 drew them on the board walls, pattern 3, which read as
				// corrugation, and its log cabin as planks): a darker underside band, about a quarter of
				// each log, the crown catching the light, and a dark warm gap between two logs.
				// Round 7 (the owner: the darker bands too prominent): the log's form by soft light, not
				// stripes. The underside a gentle shade that fades up the log (round 6's 0.7 band over a
				// quarter of it read as a dark stripe per log), the crown a soft lift, and the gap a thin,
				// soft line; the dark umber logs at a third. Round 8 (procgen's flush log walls, crossed
				// log ends at the corners): underside, crown and gap at two thirds, sunlit gap-to-crown
				// measured 24 on the cabin's lit gable against the critic's 12-18.
				// Round 13 (procgen's round logs, faceted in geometry): the facets give the light, so on
				// a round log the paint keeps only a gentle tone across it (underside 0.06, crown 0.04),
				// a softer joint line and its dark umber logs chosen per real log.
				float u = bd.w;
				float gap = min(u, 1.0 - u) * cr;
				float ljw = max(0.014, fw * 1.1);
				float rl = round_log ? 1.0 : 0.0;
				wood_paint.w = (1.0 - smoothstep(0.0, mix(0.42, 0.5, rl), u)) * mix(0.2, 0.06, rl) * block;
				dark += wood_paint.w;
				// (Each log's crown its own brightness, round 6: equal crowns read as corrugation.)
				light += smoothstep(0.45, 0.75, u) * (1.0 - smoothstep(0.85, 1.0, u)) * mix(0.13, 0.04, rl) * (1.0 + 0.8 * bd.z) * block;
				wood_ridge.z = max(wood_ridge.z * 0.5, (1.0 - smoothstep(ljw * 0.3, ljw * 1.5, gap)) * mix(0.4, 0.3, rl) * block);
				wood_paint.y = mix(wood_paint.y, smoothstep(0.34, 0.4, bd.z) * block, rl) * 0.35;
			}
			// Darker at the foot (splash and damp), silvered up the wall where the weather takes it.
			float up_share = clamp(f.y / max(vl, 1.0), 0.0, 1.0);
			dark += (1.0 - smoothstep(0.0, 0.7, f.y)) * 0.22;
			wood_silver = smoothstep(0.3, 1.0, up_share) * mix(0.35, 0.75, p_n2(f * vec2(0.35, 0.5) + acc * 5.0, 47.0));
			// (Painted wood keeps its honey in the sun: its few silver boards are its own.)
			wood_silver *= painted ? 0.0 : 1.0;
			// (Painted wood's boards barely move the light: at 1.8 a sixth of the boards in full sun
			// fell into the cast shade, a barcode of honey and lilac boards; round 3.)
			wob = mix(wob, 0.5 + bd.z * (painted ? 0.8 : 1.4), block);
		}
		if (fw < 0.3) {
			if (face || code == 2) {
				// The ruled line just inside each edge (a hip face's sides follow its taper),
				// wobbling and broken, never under about three pixels wide or inset less than
				// three.
				// A slate roof's trim is bolder: its verge and ridge lines wider.
				float lw = max(0.03, fw * 1.4);
				float inset = max(0.07, fw * 3.0);
				// Up close a finer wander too, so an edge read at eye level is drawn, not ruled.
				float wob = (p_n2(f * 1.4, acc * 9.0) - 0.5) * 0.06
					+ (p_n2(f * 4.5, acc * 9.0 + 3.0) - 0.5) * 0.05 * detail;
				float dx = wrap_u ? 999.0 : min(f.x - taper * f.y, ul - taper * f.y - f.x) / sqrt(1.0 + taper * taper);
				float dy0 = f.y;
				float dy1 = vl - f.y;
				float de = min(dx, min(dy0, dy1));
				float line = 1.0 - smoothstep(lw, lw + max(0.012, fw), abs(de - inset - wob));
				line *= step(0.2, p_n2(vec2((f.x + f.y) * 1.1, acc * 5.0), 2.0));
				line *= 1.0 - smoothstep(0.16, 0.3, fw);
				float at_low = step(dy0, min(dx, dy1));
				float at_high = step(dy1, min(dx, dy0));
				float at_side = 1.0 - at_low - at_high;
				if (code == 2) {
					dark += line * 0.9 * at_low;
					light += line * (0.75 * at_high + 0.6 * at_side) * (slate ? 0.7 : 1.0);
				} else if (code == 3) {
					light += line * 0.55 * (1.0 - at_low);
					dark += line * 0.5 * at_low;
				} else {
					// (A painted log wall has no ruled corner line: its logs run through the corner.)
					bool log_wall = pattern == 2 && wood_manner == 4;
					dark += line * 0.45 * (log_wall ? 1.0 - at_side : 1.0);
				}
			}
			if (wall) {
				if (pattern == 1) {
					// Stone: one broad dry stroke along a course here and there (the stones and
					// their joints are p_stones'), only where the stones are not drawn: a light
					// one read as a pale band along the course (card painter-buildings-fix3).
					vec2 m = p_wash(f, cr, cr * 3.0, 0.3, 0.22, 0.5, 11.0 + acc * 9.0);
					dark += m.x * 0.3 * broad * (1.0 - block * 0.5);
					light += m.y * 0.3 * broad * (1.0 - block);
				} else if ((pattern == 2 || pattern == 3) && wood_manner == 0) {
					vec2 g = pattern == 2 ? f : f.yx;
					dark += p_line(g.y / cr, 0.12) * step(0.3, p_n2(vec2(g.x * 0.9, floor(g.y / cr)), 4.0)) * 0.55;
				} else {
					// Plaster: broad dry-brush washes, lighter or darker, each its own size, over
					// a slow drift of value across the wall (a stretch lighter, the next darker).
					vec2 m = p_wash(f, 0.85, 2.0, 0.5, 0.26, 0.45, 3.0 + acc * 9.0);
					dark += m.x * 0.4 * broad;
					light += m.y * 0.36 * broad;
					float drift = p_n2(f * vec2(0.45, 0.6) + acc * 7.0, 37.0);
					dark += smoothstep(0.55, 0.8, drift) * 0.22 * broad;
					light += (1.0 - smoothstep(0.2, 0.45, drift)) * 0.2 * broad;
				}
			} else if (roof) {
				if (pattern == 8) {
					vec2 m = p_strokes(f.yx, 0.075, 0.8, 0.42, 0.7, 0.45, 5.0);
					dark += m.x * 0.45 * detail;
					light += m.y * 0.4 * detail;
					for (int c = 1; c <= 3; c++) {
						float at = vl * 0.25 * float(c) + (p_n2(vec2(f.x * 0.8, float(c)), 6.0) - 0.5) * 0.2;
						float band = p_band(f.y, at, 0.06) * step(0.25, p_n2(vec2(f.x * 1.2, float(c)), 8.0));
						dark += band * 0.5 * detail;
					}
				} else if (pattern == 9) {
					vec2 m = wrap_u ? p_strokes_wrap(f, 0.25, 0.35, 0.35, 0.8, 0.5, 9.0, ul) : p_strokes(f, 0.25, 0.35, 0.35, 0.8, 0.5, 9.0);
					dark += m.x * 0.35 * detail;
					light += m.y * 0.35 * detail;
				} else if (pattern == 6) {
					// Slate: a few long thin ruled dashes, each its own length and place.
					vec2 m = wrap_u ? p_strokes_wrap(f + vec2(0.0, 0.2), 0.48, 1.7, 0.28, 0.16, 0.85, 7.0, ul) : p_strokes(f + vec2(0.0, 0.2), 0.48, 1.7, 0.28, 0.16, 0.85, 7.0);
					dark += m.x * 0.6 * broad;
					light += m.y * 0.4 * broad;
				} else if (!slate) {
					float course = pattern == 5 ? 0.42 : 0.26;
					vec2 m = wrap_u ? p_strokes_wrap(f + vec2(0.0, course * 0.35), course, 0.45, 0.55, 0.22, 0.82, 7.0, ul) : p_strokes(f + vec2(0.0, course * 0.35), course, 0.45, 0.55, 0.22, 0.82, 7.0);
					dark += m.x * 0.6 * detail;
					light += m.y * 0.45 * detail;
				}
			}
			if (code == 4 && pick >= 6) {
				// A chimney (card painter-look-houses2: pale untextured boxes). Its stack (pick 6; the
				// record's u runs up it, so f.x is the height above its foot) is brick or stone by
				// where it stands (its cap and pots stand within a meter of it), laid in staggered
				// bricks by world height, a pale collar a hand below its crown, soot under the cap and
				// a dark foot where it meets the roof; its pots are terracotta, its cap pale stone.
				bool stack = pick == 6;
				float side = 1.0 - smoothstep(0.5, 0.8, abs(n.y));
				float crh = 0.17;
				float row = wp.y / crh;
				float ri = floor(row);
				float bc = dot(wp.xz, vec2(-n.z, n.x)) / 0.36 + 0.5 * mod(ri, 2.0);
				float bid = p_hash(vec3(ri, floor(bc), 31.0 + acc * 7.0));
				float bk = (1.0 - smoothstep(0.1, 0.3, fw / crh)) * side;
				variant = clamp(variant + (bid - 0.5) * 0.9 * bk, 0.0, 1.0);
				dark += (p_line(row, 0.1) * 0.32 + p_line(bc, 0.07) * 0.25 + step(0.86, bid) * 0.15) * bk;
				light += step(bid, 0.12) * 0.2 * bk;
				if (stack && ul > 0.01) {
					float tm = ul - f.x;
					pale = p_band(tm, 0.2, 0.12) * step(0.02, tm);
					dark += p_band(tm, 0.11, 0.05) * 0.45 + (1.0 - smoothstep(0.0, 0.1, tm)) * 0.3
						+ (1.0 - smoothstep(0.0, 0.25, f.x)) * 0.3;
				}
			} else if (code == 4 || code == 6) {
				// A beam: one broad stroke, a light and a dark line along it, and a dark brush
				// rim where the mesh widened it, dragged dry so it breaks.
				float across_b = vl > 0.0 ? f.y / vl : 0.5;
				light += p_band(across_b, 0.66, 0.22) * 0.45 * smoothstep(0.1, 0.3, p_n2(vec2(f.x * 1.5, acc * 7.0), 1.0));
				dark += p_band(across_b, 0.3, 0.2) * 0.4;
				float rim = min(across_b, 1.0 - across_b) + (p_n2(vec2(f.x * 2.6, acc * 3.0), 9.0) - 0.5) * 0.14;
				// Up close a finer wander on the rim and a lighter, wandering outer lip, so the
				// edge the eye follows is the brushed one, not the mesh's straight one (card
				// painter-buildings-fix3: beams read ruler straight at eye level).
				float side = across_b < 0.5 ? 1.0 : 2.0;
				float fine = (p_n2(vec2(f.x * 7.0, side * 5.0 + acc * 3.0), 10.0) - 0.5) * detail;
				// and a slower, wider one (card painter-buildings-fix4: still near straight at eye
				// level): the rim's inner edge, the one the eye follows, swings across a quarter of
				// the beam every half meter or so.
				float slow = (p_n2(vec2(f.x * 2.2, side * 7.0 + acc * 5.0), 12.0) - 0.5) * detail;
				rim += fine * 0.16 + slow * 0.32;
				float lip = (code == 4 ? detail : 0.0)
					* (1.0 - smoothstep(0.0, 0.04 + 0.14 * (fine + slow + 0.5), min(across_b, 1.0 - across_b)));
				dark += (1.0 - smoothstep(0.04, 0.17, rim)) * 0.7 * (code == 4 ? 1.0 : 0.0) * (1.0 - lip);
				light += lip * 0.7;
			} else if (code == 5) {
				// A door: plank seams, a wandering grain, one brace stroke, a darker head.
				float x = f.y + sin(f.x * 4.0 + acc * 20.0) * 0.012;
				dark += p_line(f.y / 0.16, 0.12) * 0.5;
				dark += p_line(x / 0.045, 0.18) * 0.22 * detail;
				float diag = ul > 0.0 && vl > 0.0 ? f.y / vl - f.x / ul : 1.0;
				dark += p_band(diag, 0.0, 0.07) * 0.35 * step(0.3, p_n2(vec2(f.x * 3.0, acc), 3.0));
				dark += smoothstep(0.7, 1.0, ul > 0.0 ? f.x / ul : 0.0) * 0.3;
			} else if (code == 7) {
				// A thatch tooth: strands down it, a darker tip.
				// (Under snow the tip is not darkened: a dark ragged row read as bunting.)
				dark += p_line(f.x / 0.05, 0.3) * 0.4
					+ smoothstep(-0.05, -0.25, f.y) * 0.3 * (1.0 - clamp(snow, 0.0, 1.0));
			}
		}
		if (code == 4 || code == 6) {
			variant = clamp(variant + (acc - 0.5) * 0.6, 0.0, 1.0);
		}
		roofy = roof || code == 6 || code == 7;
	} else {
		// No record: the A3b patterns, unchanged.
		if (pattern >= 5) {
			float tiled = smoothstep(0.25, 0.5, up);
			dark += eave * (1.0 - smoothstep(0.0, 0.16, h));
			light += 0.35 * smoothstep(0.82, 1.0, h) * tiled;
		} else {
			float hm = h * 16.0;
			dark += contact * (1.0 - smoothstep(0.0, contact_m, hm)) * (1.0 - smoothstep(0.6, 0.9, abs(up)));
			if (pattern == 1) {
				float r = wp.y / 0.34;
				float row = floor(r);
				float c = u / 0.62 + 0.5 * mod(row, 2.0) + p_hash(vec3(row, 3.0, 1.0)) * 0.3;
				float blk = p_hash(vec3(row, floor(c), 7.0));
				variant = clamp(variant + (blk - 0.5) * 0.8, 0.0, 1.0);
				dark += max(p_line(r, 0.1), p_line(c, 0.06)) * 0.4;
			}
		}
	}
	bool strip = code == 9;
	if (!strip) {
		dark += smoothstep(0.2, 0.6, length(fwidth(NORMAL))) * ink;
	}
	float cover = 0.0;
	float hide = 0.85;
	float snow_dark = 0.0;
	float snow_light = 0.0;
	float soft = 0.01;
	float swell = 0.0;
	float snow_mark = 0.0;
	// The painted layer's rounded underside on a roof with no record (snow_roll's y).
	float snow_under = 0.0;
	// 1 where the snow law laid the layer (a face with no record), whose shade faces the sky.
	float law_laid = 0.0;
	if (snow > 0.0) {
		// The shared layer's frame on a face with no record (taken here, outside the branches on
		// the piece's code: it reads screen derivatives) and how broad a meter is on it.
		vec4 fr = snow_frame(wp, n, h);
		float fbroad = 1.0 - smoothstep(0.08, 0.16, length(fwidth(fr.xy)));
		// (A roof piece steeper than the law sheds at has no blanket, PainterMannerSnow.ROOF_UP_MIN:
		// it asks the law below, which leaves it bare, card snow-steep-roofs.)
		if (code == 10 || (snow_body && code > 0 && roofy && code != 7 && up >= SNOW_SHED_LO)) {
			// The blanket (code 10, PainterMannerBlanket), or a roof piece under it (its own
			// marks hidden whole: dashes through the snow read as dirt, cards
			// painter-buildings-fix and -fix2): all snow, with broad brush washes, lighter or
			// bluer, laid along the eave, the light turning softly along them; a blanket's shade
			// (the code's fraction) darkens it to blue under the eave's lip. Under them the mass
			// (card painter-buildings-fix3: the middle read flat white): broad soft strokes down
			// the fall line, a hollow blue-white and a swell warm-white, their edges dragged dry,
			// low, so the blanket reads modeled at home zoom without a pattern.
			// For snow blankets (code 10), per-vertex shade rides directly in v_ap_mask.z.
			float under = code == 10 ? clamp(v_ap_mask.z, 0.0, 1.0) : 0.0;
			cover = 1.0;
			hide = 1.0;
			// Roof color through the snow (cards painter-look-houses3 and -roofs-winter: every roof
			// one white slab): the blanket carries its roof's tone (v_tone, from the snow mesh's
			// vertex color), so where the wind scoured the crest it is drawn in that roof's own
			// ramp. Only there (card painter-roof-snow 2026-11-18, owner: "much patchier"): the
			// shared layer's few short soft gaps along the ridge (snow_gap); the verge stretches,
			// eave strokes, flecks and the veil of thin snow are gone. The roof piece under the
			// blanket stays plain snow.
			// The layer's frame: the slope's own meters, offset per piece by its accent.
			vec2 sf = f + acc * 13.0;
			if (code == 10 && under < 0.05 && up > 0.3) {
				cover = 1.0 - snow_gap(sf, vl - f.y) * step(0.0, vl - f.y) * scour;
			}
			// The shared paint (broad washes, swells and hollows wider along the eave than down the
			// slope, and the dabs that break the light's turn, painter_snow.gdshaderinc) in the calm
			// paint's cells (calm_paint), so a roof is a few soft patches of tone, not one sheet of
			// washes. (The crest gaps and the bare roof's stroke rows keep the slope's own frame.)
			vec4 sp = calm_paint(v_ap, sf, broad);
			swell = sp.w * (1.0 - under);
			vec2 sm = snow_marks(cover, sp, under, 0.0);
			snow_dark = sm.x;
			snow_light = sm.y;
			if (code == 10 && cover < 0.95) {
				// The bare roof's own marks, short dark and light strokes along the eave (the rows of
				// tile, shingle or straw), so a tongue is a painted stretch of roof, not a flat tone.
				vec2 mk = p_strokes(f, 0.2, 0.85, 0.8, 0.6, 0.55, 130.0);
				snow_dark += (1.0 - cover) * mk.x * (v_tone == 1 ? 0.3 : 0.5) * broad;
				snow_mark = (1.0 - cover) * mk.y * 0.4 * broad;
			}
			// (Where the snow is off, the bare roof takes a lift of light: a patch in the blue shade
			// read as a dark olive hole.)
			snow_light = snow_light * cover + (1.0 - cover) * 0.5 + snow_mark;
			swell *= cover;
			// The blanket's rounded shape would read as soft airbrushed gradients, so its light and
			// shade are cut into the layer's broad brush dabs (the wobble shifts where the light
			// turns). (The dry-brush grain of fine streaks is gone, card painter-roof-snow: softer.)
			wob = mix(wob, sp.z, cover);
			// A blanket's light turns over a narrow step (card painter-look-roofs-winter2: a wide one,
			// 0.15, read as a glossy airbrushed sheen, measured); its shape's light and shade break
			// along the dabs above instead.
			soft = 0.06;
		} else if (strip || (snow_body && code == 6)) {
			// A strip (or the ridge beam under a cap): all snow, a slightly darker foot where it
			// sits and a blue underside under a lip's nose.
			cover = 1.0;
			hide = 1.0;
			soft = 0.06;
			snow_dark = strip
				? 0.15 * (1.0 - smoothstep(0.0, 0.6, f.y)) + 0.55 * smoothstep(1.8, 3.0, f.y)
				: 0.0;
		} else if (snow_body && code == 7) {
			// A thatch tooth under the eave's snow (card painter-look-houses: the bare teeth read
			// as a dark row of bunting): the lip's snow runs down its top and breaks into ragged
			// dabs toward the tip, so the eave reads as thatch carrying snow.
			float rag = p_n2(vec2(f.x * 11.0, 4.0), 51.0);
			// The teeth are short stubs under snow (ragged lengths), not dangling points.
			if (f.y < -(0.09 + 0.1 * rag)) {
				discard;
			}
			cover = clamp(1.0 - smoothstep(-0.03, -0.08 - rag * 0.06, f.y), 0.0, 1.0);
			cover = max(cover, 0.5 * smoothstep(0.3, 0.7, rag));
			hide = 0.6;
			soft = 0.06;
		} else if (roofy || snow_hold(snow, face_up) > 0.0) {
			// Every face left with no record: a round or Taper roof, any roof while snow_body is
			// off, a sill, a step, a chimney's top. The shared layer painted on its face
			// (painter_snow.gdshaderinc, as the street lots' A3b roofs), its frame from the face and
			// h, its body in its rolled shading normal. Where it lies is the snow law (card
			// snow-one-law): a roof sheds it above 60 degrees (card snow-steep-roofs: a spire's
			// painted cap read as a smudge), so a spire reads clean in its own color and a bell
			// roof's flatter flare keeps a few broad soft shapes; any other face takes the law's
			// broad shapes and its rim, and none on a level face narrower than a ledge (snow_ledge: a
			// shutter's batten tops, card snow-one-law round 4).
			vec3 law = snow_law(snow, roofy ? up : face_up, wp, roofy);
			cover = law.x * (roofy ? 1.0 - snow_gap(fr.xy, fr.w) : snow_ledge(v_ledge));
			hide = roofy ? 1.0 : hide;
			vec4 sp = snow_paint(fr.xy, fbroad);
			vec3 roll = roofy
				? snow_roll(fr.z, fr.w, fr.xy)
				: snow_roll(SNOW_FAR, SNOW_FAR, fr.xy);
			roll.y = max(roll.y, law.z);
			vec2 sm = snow_marks(cover, sp, roll.y, roll.z);
			snow_dark = sm.x;
			snow_light = sm.y;
			snow_under = roll.y;
			law_laid = 1.0;
			swell = sp.w * cover;
			wob = mix(wob, sp.z, cover);
			soft = mix(0.01, 0.06, cover);
			n = normalize(n + vec3(down.x, 0.0, down.y) * roll.x * cover);
		}
	}
	if (wash_rim + cavity_pool > 0.001 && code > 0 && code != 9 && code != 10) {
		// Watercolor pigment pooling along wash boundaries (`v_ap_mask.w`) and concave cavities
		// (`v_ap_mask.z`), modulated by existing patch noise `pn` to keep Metal SIMD register
		// pressure below the occupancy cliff.
		float rim = (1.0 - smoothstep(0.02, 0.14 + 0.16 * pn, v_ap_mask.w)) * wash_rim;
		float cav = v_ap_mask.z * cavity_pool * (0.75 + 0.5 * bn);
		dark += (rim * 0.32 + cav * 0.38) * (1.0 - cover);
	}
	dark = clamp(dark * marks * (1.0 - cover * hide) + snow_dark, 0.0, 0.85);
	light = clamp(light * marks * (1.0 - cover * hide) + snow_light, 0.0, 0.8);
	// Each building's own value: its stone lighter or darker, its straw bleached or russet, its
	// tiles a shade apart.
	variant = clamp(variant + (v_bld.y - 0.5) * (pattern == 1 || pattern == 8 ? 0.5 : (pattern == 5 ? 0.2 : 0.0)), 0.0, 1.0);
	int base = (pick >= 6 && pick != 8) ? chim_base : v_tone * 6;
	vec3 shd = mix(ramps[base], ramps[base + 3], variant);
	vec3 mid = mix(ramps[base + 1], ramps[base + 4], variant);
	vec3 lit = mix(ramps[base + 2], ramps[base + 5], variant);
	if (v_turn.z > 0.0) {
		// A round or Taper roof in its recipe's own color (v_turn, from its paint).
		shd = paint_turned(shd, v_turn);
		mid = paint_turned(mid, v_turn);
		lit = paint_turned(lit, v_turn);
	}
	if (pale > 0.0) {
		// A brick stack's collar is the stone's ramp (slot 0); a stone stack's is lighter.
		int pb = chim_base == 12 ? 0 : 12;
		float pm = chim_base == 12 ? pale : 0.0;
		shd = mix(shd, mix(ramps[pb], ramps[pb + 3], variant), pm);
		mid = mix(mid, mix(ramps[pb + 1], ramps[pb + 4], variant), pm);
		lit = mix(lit, mix(ramps[pb + 2], ramps[pb + 5], variant), pm);
		light = min(light + pale * (chim_base == 12 ? 0.0 : 0.5), 0.8);
	}
	if (cap > 0.0 || warm > 0.0 || mauve > 0.0) {
		// The ridge cap in the clay's ramp (slot 0 of a picked roof, 12 of a plain slate roof's),
		// the weathered slates in the shingle's (slot 12 of a picked roof).
		// (One variant along the whole ridge, and only 0.7 of the clay laid over the slate, so the
		// roll is a warm soft accent of the roof's own color, not a hard red stripe.)
		float cv = max(cap * 0.75, mauve) * (1.0 - cover);
		int cb = pick > 0 ? 0 : 12;
		shd = mix(shd, mix(ramps[cb], ramps[cb + 3], 0.5), cv);
		mid = mix(mid, mix(ramps[cb + 1], ramps[cb + 4], 0.5), cv);
		lit = mix(lit, mix(ramps[cb + 2], ramps[cb + 5], 0.5), cv);
		float wv = warm * (1.0 - cover) * (1.0 - cap);
		shd = mix(shd, mix(ramps[12], ramps[15], variant), wv);
		mid = mix(mid, mix(ramps[13], ramps[16], variant), wv);
		lit = mix(lit, mix(ramps[14], ramps[17], variant), wv);
	}
	if (moss > 0.0) {
		float m = moss * (1.0 - cover);
		// A stone or slate material keeps the leaf's ramp in slots 6 to 11; a picked roof's moss is
		// its own turf tone (the pick's fourth ramp).
		int mb = pick > 0 ? 18 : 6;
		shd = mix(shd, mix(ramps[mb], ramps[mb + 3], variant), m);
		mid = mix(mid, mix(ramps[mb + 1], ramps[mb + 4], variant), m);
		lit = mix(lit, mix(ramps[mb + 2], ramps[mb + 5], variant), m);
	}
	vec3 snow_tint = vec3(1.0);
	float lay = cover;
	if (code == 10) {
		// The snow takes its roof's tone: a warm cast over clay, thatch and shingle, a cool one over
		// slate and turf.
		snow_tint = v_tone == 0 ? vec3(1.015, 0.985, 0.955) : (v_tone == 1 ? vec3(0.97, 0.99, 1.035) : (v_tone == 2 ? vec3(1.01, 0.985, 0.95) : (v_tone == 3 ? vec3(0.98, 1.01, 0.97) : vec3(1.02, 1.0, 0.93))));
		// Where the roof shows, the winter ramps are lifted a little so a bare stroke is a color
		// and not a dark slab: the straw (a pale cream) to gold, the slate to a clearer blue, the
		// shingle's brown warmer.
		vec3 bare_tint = v_tone == 4 ? vec3(1.14, 1.04, 0.7) : (v_tone == 1 ? vec3(1.2, 1.42, 1.85) : (v_tone == 2 ? vec3(1.12, 1.08, 1.0) : vec3(1.0)));
		shd *= bare_tint;
		mid *= bare_tint;
		lit *= bare_tint;
	}
	shd = mix(shd, snow_ramp[0] * snow_tint, lay);
	mid = mix(mid, snow_ramp[1] * snow_tint, lay);
	lit = mix(lit, snow_ramp[2] * snow_tint, lay);
	// A stone wall in the shade keeps its stones apart (card painter-look-houses3: winter's shaded
	// stone was one flat khaki-gray): deeper joints, and the paler stones lift further.
	float stony = pattern == 1 && on_course ? 1.0 : 0.0;
	vec3 deep = shd * (0.82 - 0.1 * stony);
	vec3 f_shd = mix(mix(shd, deep, dark), mid, light * (0.5 + 0.3 * stony));
	vec3 f_mid = mix(mix(mid, shd, dark), lit, light * 0.6);
	vec3 f_lit = mix(mix(lit, mid, dark), lit * 1.06, light);
	float course = lp_luma(f_lit) / max(lp_luma(lit), 1e-4);
	// Swells of snow and the sunlit stone are warm: a stone wall's light side leans to straw.
	f_lit = snow_warm(f_lit, swell);
	f_lit = mix(f_lit, f_lit * vec3(1.06, 1.0, 0.86), pattern == 1 && on_course ? 0.7 : 0.0);
	float bk = v_bld.x * 2.0 - 1.0;
	if (pattern == 1 && on_course) {
		// Stone has color (card painter-look-houses3: gray khaki blocks): each stone leans warm
		// sandstone or cool blue-violet, broad washes lean whole stretches, and each building its
		// own way; the sun side warm, the shade cool.
		float sk = p_n2(f * vec2(0.3, 0.45) + acc * 7.0, 83.0);
		float z = clamp(stone_z * 2.0 + (smoothstep(0.45, 0.7, sk) - (1.0 - smoothstep(0.25, 0.5, sk))) * 0.8 + bk * 0.5, -1.2, 1.2);
		f_lit *= vec3(1.0 + 0.08 * z, 1.0 + 0.01 * z, 1.0 - 0.12 * z);
		f_mid *= vec3(1.0 + 0.07 * z, 1.0, 1.0 - 0.1 * z);
		f_shd *= vec3(0.94 + 0.07 * z, 1.0, 1.2 - 0.08 * z);
		if (snow > 0.0) {
			// Winter's stone was the dullest surface (card painter-look-roofs-winter): the low sun
			// lays warm sandstone on its lit faces, and the shade under the snow's blue sky goes
			// blue-violet, so the wall reads as lit stone and not a gray-blue board.
			f_lit *= vec3(1.14, 1.04, 0.84);
			f_mid *= vec3(1.1, 1.01, 0.88);
			f_shd *= vec3(0.9, 0.93, 1.3);
		}
	} else if ((pattern == 2 || pattern == 3) && on_course && wood_manner == 4) {
		// Painted wood (D; card look-wood-walls rounds 3 and 4): color first. Each tone keeps only its
		// value (its luminance) and takes its color from a small palette (WOOD_*): in the sun (the lit
		// and the middle tones) every board in the honey family, straw to amber within about 8
		// degrees, the stretch of wall choosing more than the board; in the shade a soft lilac, over
		// a third of the boards (warm stretches first, then the board) a muted honey-taupe. Every
		// color of a tone has one luminance, so the boards differ in hue and not in value (round 2's
		// sun read as a barcode of honey and silver). One value wash 1 to 2 m across the boards over
		// both, like the stone's mottling, so the rhythm is the wall's and not board after board; an
		// olive moss foot.
		float c2 = 1.0 - cover;
		vec3 yw = vec3(0.3, 0.55, 0.15);
		float sk = p_n2(f * vec2(0.3, 0.45) + acc * 7.0, 83.0);
		float hz = clamp((sk - 0.5) * 2.4 + wood_z * 0.6 + bk * 0.3, -1.0, 1.0);
		vec3 sun_c = hz > 0.0 ? mix(WOOD_HONEY, WOOD_AMBER, hz) : mix(WOOD_HONEY, WOOD_STRAW, -hz);
		// Board walls (pattern 3) lean straw gold and their brightest strokes lose a quarter of their
		// color (round 4's sunlit gables, kept); logs keep the plain honey family.
		// (Round 3's 35% straw and up to 37% white read as pale painted planks; round 2's none as varnish.)
		// (Round 6: with the sun lifted, round 4's white at 0.04 to 0.14 read pale cream, not honey.)
		vec3 log_c = mix(mix(sun_c, WOOD_STRAW, 0.2), vec3(1.0), 0.04 * clamp(light, 0.0, 1.0));
		sun_c = pattern == 3 ? log_c : sun_c;
		// The shade (round 5): the boards' own dark and light dropped, so no ridge on every board; a
		// warm umber-taupe at the stone's shade value under a soft lilac glaze in broad patches of
		// several boards (the stone house's soft block patches), never per board and never at the foot.
		f_shd = mix(mix(shd, deep, dark - wood_ridge.x), mid, (light - wood_ridge.y) * 0.5);
		// (A log's underside at half in the sun: round 5's sunlit gable read as stripes.)
		f_mid = mix(mix(mid, shd, dark - wood_paint.w * 0.5), lit, light * 0.6);
		f_lit = mix(mix(lit, mid, dark - wood_paint.w * 0.5), lit * 1.06, light);
		float glaze = smoothstep(0.38, 0.62, p_n2(f * vec2(0.55, 0.45) + acc * 11.0, 91.0)) * smoothstep(0.4, 1.0, f.y);
		// (Logs warmer still and half glazed: round 6's log shade read taupe beside today's brown.)
		float lg = pattern == 2 ? 1.0 : 0.0;
		// Round 13 (the owner: the board walls' "shadows side is too splotchy"): a board wall's shade
		// one calm, even warm umber: an even trace of the lilac in place of its patches, no block
		// patches or dark boards, and its one broad value wash at a third. The sun keeps them all.
		float calm = pattern == 3 ? 1.0 : 0.0;
		glaze = mix(glaze, 0.2, calm);
		vec3 shade_c = WOOD_UMBER * mix(vec3(1.0), vec3(1.06, 1.0, 0.86), lg) * mix(vec3(1.0), WOOD_GLAZE, glaze * (1.0 - 0.5 * lg));
		float wash = 1.0 + (p_n2(f * vec2(0.6, 0.7) + acc * 3.0, 88.0) - 0.5) * 0.45;
		// (The shade's washes at about half the sun's, near 6% of value over three to six boards.)
		float wash_s = 1.0 + (wash - 1.0) * mix(0.55, 0.2, calm);
		// The patches: lighter ones warmer, darker ones cooler, at full strength in the shade and half
		// in the sun.
		float pz = wood_paint.x;
		vec3 patch_s = vec3(1.0 + 0.3 * pz) * vec3(1.0 + 0.05 * pz, 1.0, 1.0 - 0.06 * pz);
		vec3 patch_l = mix(vec3(1.0), patch_s, 0.5);
		vec3 new_lit = dot(f_lit, yw) * sun_c * (WOOD_LIFT.x * wash) * patch_l;
		vec3 new_mid = dot(f_mid, yw) * sun_c * (WOOD_LIFT.y * wash) * patch_l;
		vec3 new_shd = dot(f_shd, yw) * shade_c * (WOOD_LIFT.z * wash_s) * mix(patch_s, vec3(1.0), calm);
		// The accents: a few dark umber boards, softer in the sun, and drip streaks under the eave.
		vec3 acc_l = mix(vec3(1.0), mix(vec3(1.0), WOOD_DARK, 0.65), wood_paint.y) * mix(vec3(1.0), WOOD_DRIP, wood_paint.z * 0.6);
		vec3 acc_s = mix(vec3(1.0), WOOD_DARK, wood_paint.y * (1.0 - calm)) * mix(vec3(1.0), WOOD_DRIP, wood_paint.z * (1.0 - 0.5 * calm));
		new_lit *= acc_l;
		new_mid *= acc_l;
		new_shd *= acc_s;
		// A few seams and every log's gap a warm dark line; a board's seams faint in the sun, a log's
		// gap softer there (round 5's sunlit logs read as corrugation). Round 15: a board wall's sun seam
		// is this one line too (p_boards draws none there). Round 16 (the critic's P3: with the dashes gone
		// the saltbox's sunlit end read near flat honey): nine tenths of the shade's, 0.405 (was 0.34).
		float sm = wood_ridge.z * (pattern == 2 ? 0.85 : 0.75);
		float sun_sm = sm * (pattern == 2 ? 0.55 : 0.9);
		new_lit *= mix(vec3(1.0), WOOD_SEAM, sun_sm);
		new_mid *= mix(vec3(1.0), WOOD_SEAM, sun_sm);
		new_shd *= mix(vec3(1.0), WOOD_SEAM, sm);
		// (At 0.42 the olive over the lilac read as straw, not moss.)
		float wm = wood_moss * 0.65;
		new_lit = mix(new_lit, dot(new_lit, yw) * 0.9 * WOOD_OLIVE, wm);
		new_mid = mix(new_mid, dot(new_mid, yw) * 0.9 * WOOD_OLIVE, wm);
		new_shd = mix(new_shd, dot(new_shd, yw) * 0.9 * WOOD_OLIVE, wm);
		f_lit = mix(f_lit, new_lit, c2);
		f_mid = mix(f_mid, new_mid, c2);
		f_shd = mix(f_shd, new_shd, c2);
		// A log end (round 9; procgen's crossed log ends stand past the wall's face, f.x outside
		// it): its top facet calmer (the critic's +22 luma over the brightest crown read as hot hex
		// tops), its end grain one broad warm pale disc (its UVs 0.5 at the heart), no rings.
		float past = max(-f.x, f.x - ul);
		if (code == 1 && pattern == 2 && past > 0.004) {
			float top = smoothstep(0.55, 0.85, normalize(v_wn_ledge.xyz).y);
			// The end grain: f.x stands still across it, so it alone has no run along the wall.
			float cap = 1.0 - smoothstep(0.08, 0.25, fwidth(f.x) / max(fwidth(f.y), 1e-5));
			float rr = length(v_fuv.zw * 2.0 - 1.0);
			float disc = (1.0 - smoothstep(0.25, 0.95, rr)) * cap * (1.0 - top);
			// (Round 13: four or five soft growth rings, gone where they would be under five pixels.)
			float rings = (0.5 + 0.5 * cos(rr * 28.0)) * (1.0 - smoothstep(0.08, 0.2, fwidth(rr) * 4.5)) * (1.0 - smoothstep(0.85, 1.0, rr)) * cap * (1.0 - top);
			// (Round 11: top x0.87 -> x0.80, the tops 195 and 201 against a lit crown of 186.)
			vec3 end_k = mix(vec3(1.0), vec3(1.13, 1.09, 0.98), disc) * mix(vec3(1.0), vec3(0.9, 0.87, 0.84), rings * 0.6) * mix(1.0, 0.80, top);
			f_lit *= end_k;
			f_mid *= end_k;
			f_shd *= end_k;
		}
	} else if ((pattern == 2 || pattern == 3) && on_course && wood_manner > 0) {
		// Wood has color too (card look-wood-walls): each board leans honey or gray and each
		// building its own way; the sun side weathers to silver up the wall (wood_silver), the
		// shade leans cool.
		float z = clamp(wood_z * 2.0 + bk * 0.4, -1.2, 1.2);
		f_lit *= vec3(1.0 + 0.06 * z, 1.0 + 0.01 * z, 1.0 - 0.1 * z);
		f_mid *= vec3(1.0 + 0.05 * z, 1.0, 1.0 - 0.08 * z);
		f_shd *= vec3(0.96, 0.98, 1.08);
		vec3 gray = vec3(0.3, 0.55, 0.15);
		f_lit = mix(f_lit, vec3(dot(f_lit, gray)) * vec3(1.03, 1.04, 1.09) * 1.12, wood_silver * (1.0 - cover));
		f_mid = mix(f_mid, vec3(dot(f_mid, gray)) * vec3(0.99, 1.0, 1.06) * 1.05, wood_silver * 0.6 * (1.0 - cover));
	} else if (slate) {
		// Slate is luminous, not gray: its sun side warm, its body and shade a bluer violet.
		float sc2 = 1.0 - cover;
		f_lit *= mix(vec3(1.0), vec3(1.08, 1.04, 0.96), sc2);
		f_mid *= mix(vec3(1.0), vec3(0.97, 0.98, 1.1), sc2);
		f_shd *= mix(vec3(1.0), vec3(0.95, 0.95, 1.14), sc2);
	} else if (pattern == 8) {
		// Straw: golden to silvery gray by building, the snow's cover left alone.
		float tc = 1.0 - cover;
		float tk = v_bld.y * 2.0 - 1.0;
		vec3 straw = vec3(1.0 + 0.08 * tk, 1.0 + 0.01 * tk, 1.0 - 0.2 * tk);
		f_lit *= mix(vec3(1.0), straw, tc);
		f_mid *= mix(vec3(1.0), straw, tc);
		f_shd *= mix(vec3(1.0), straw, tc);
	}
	if (pattern == 0 && on_course) {
		// Plaster (card painter-look-houses2: a flat lilac-gray): its sun side leans warm and its
		// shade cool, and a few broad washes push each further, a stretch warm as if the light lay
		// on it, the next cool and blue, a color change across the wall, not a value one.
		float tw = p_n2(f * vec2(0.26, 0.38) + acc * 11.0, 81.0);
		float wm = smoothstep(0.46, 0.72, tw);
		float cl = 1.0 - smoothstep(0.26, 0.52, tw);
		f_lit *= mix(vec3(1.03, 0.995, 0.93), vec3(1.08, 0.985, 0.78), wm);
		f_mid *= mix(mix(vec3(1.0), vec3(1.1, 0.985, 0.82), wm), vec3(0.95, 0.985, 1.06), cl);
		f_shd *= mix(mix(vec3(1.0), vec3(1.16, 0.95, 0.78), wm), vec3(0.88, 0.95, 1.12), cl);
		// Each building's plaster leans its own way, pale and cool to straw and peach.
		vec3 plaster = vec3(1.04 + 0.04 * bk, 1.0, 0.95 - 0.1 * bk);
		f_lit *= plaster;
		f_mid *= plaster * vec3(1.03, 1.0, 0.96);
		// (A wall in shade was a cool gray-pink next to the sunlit cream: its shade leans peach.)
		f_shd *= plaster * vec3(1.08, 1.0, 0.9);
		// The ground's warm bounce lights the foot of the wall (a peach glow in the shade), the sky
		// the upper wall's cool.
		float bounce = 1.0 - smoothstep(0.0, 0.18, h);
		f_shd *= mix(vec3(1.0), vec3(1.14, 0.97, 0.82), bounce);
		f_mid *= mix(vec3(1.0), vec3(1.06, 0.99, 0.9), bounce);
	} else if (pick >= 6 && pick != 8) {
		// A chimney's sun side is warm and its shade cool, the split the stone wall has.
		if (chim_base == 12 && pale < 0.5) {
			// A brick stack keeps its red in the sun: the clay's lit step is a pale cream, so the
			// sunlit face takes the body tone, brightened (card painter-look-houses3: every chimney
			// a pale box).
			f_lit = mix(f_lit, f_mid * vec3(1.14, 1.06, 1.0), 0.7);
		}
		f_lit *= vec3(1.05 + 0.05 * bk, 1.0, 0.89 - 0.06 * bk);
		f_shd *= vec3(0.93, 0.97, 1.07);
	}
	if (code == 10) {
		// Snow facing the sky is never the deep shade blue (snow_sky_shade): a blanket's top in the
		// roof's own shade takes some of the mid tone, its lip's front and underside stay blue.
		float sky = clamp(n.y, 0.0, 1.0) * (1.0 - clamp(v_ap_mask.z, 0.0, 1.0));
		f_shd = snow_sky_shade(f_shd, f_mid, sky);
	} else if (law_laid > 0.0 && cover > 0.0) {
		f_shd = mix(f_shd, snow_sky_shade(f_shd, f_mid, clamp(up, 0.0, 1.0) * (1.0 - snow_under)), cover);
	}
	// A varying cannot be an inout argument: burn and wet-bank darkening work on local copies.
	vec3 burn_shd = f_shd;
	vec3 burn_mid = f_mid;
	vec3 burn_lit = f_lit;
	wet_bank_apply(wp, n, burn_shd, burn_mid, burn_lit);
	// Live weather surface response (0 new varyings, 0 new texture fetches): subtle rain darkening
	// and dynamic snow dusting on upward-facing roofs/ledges even outside Winter.
	if (!lp_is_enclosed()) {
		float w_rain = clamp(weather_surface.x, 0.0, 1.0);
		if (w_rain > 0.001) {
			float rk = w_rain * (0.45 + 0.55 * clamp(n.y, 0.0, 1.0)) * 0.22;
			vec3 wm = mix(vec3(1.0), vec3(0.76, 0.80, 0.88), rk);
			burn_shd *= wm;
			burn_mid *= wm;
			burn_lit *= wm;
		}
		float w_snow = clamp(weather_surface.y, 0.0, 1.0);
		if (w_snow > 0.001 && code != 10) {
			float dust = w_snow * smoothstep(0.45, 0.82, n.y + (wob - 0.5) * 0.16) * 0.78 * (1.0 - cover);
			burn_shd = mix(burn_shd, snow_ramp[0], dust);
			burn_mid = mix(burn_mid, snow_ramp[1], dust);
			burn_lit = mix(burn_lit, snow_ramp[2], dust);
		}
	}
	EMISSION = building_burn(wp, clamp(v_h, 0.0, 1.0), burn_shd, burn_mid, burn_lit);
	f_shd = burn_shd;
	f_mid = burn_mid;
	f_lit = burn_lit;
	// A board wall's lap step (the narrow face between a proud board and the next, under a pixel at
	// table zoom) carries the wall's normal from the recipe (procgen's _board_step), so it lights as the
	// face and the seam alone draws the joint; a window's reveal keeps its own normal and its shade.
	f_nw = vec4(n, wob);
	bool paint_slope = on_slope && cover < 0.5;
	// A tree's shadow on a painted roof is a soft tint with a ragged edge, not a crisp dark shape (card
	// painter-look-houses2: camouflage blotches on the brown roof and the thatch); on a wall a little
	// softer than before.
	vec3 f_cast = vec3(paint_slope ? 0.2 : (on_course ? 0.09 : 0.05), paint_slope ? 0.55 : 1.0, course);
	f_shd_c = vec4(f_shd, f_cast.x);
	f_mid_c = vec4(f_mid, f_cast.y);
	f_lit_c = vec4(f_lit, f_cast.z);
	// A wall's light step turns a little softer and barely wobbles (WALL_WOBBLE), so a face at the
	// step is one even blend and not tan patches over brown (card painter-walls-round3).
	bool wall_face = on_course && !roofy;
	f_tune = vec4(
		paint_slope ? 0.025 : (wall_face ? max(soft, 0.03) : soft),
		on_course ? 0.7 : (on_slope ? 0.45 : (code == 10 ? 0.5 : 0.2)),
		paint_slope ? 0.06 : (code == 10 ? 0.32 : (wall_face ? WALL_WOBBLE : mix(0.12, 0.32, roofy && code == 0 ? cover : 0.0))),
		on_slope || code == 10 ? 0.3 : 0.5);
}

void light() {
	if (LIGHT_IS_DIRECTIONAL) {
		vec3 lw = normalize((INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
		vec3 f_n = f_nw.xyz;
		float f_wob = f_nw.w;
		vec3 f_shd = f_shd_c.rgb;
		vec3 f_mid = f_mid_c.rgb;
		vec3 f_lit = f_lit_c.rgb;
		vec3 f_cast = vec3(f_shd_c.a, f_mid_c.a, f_lit_c.a);
		float cast = 1.0 - smoothstep(f_tune.w - f_cast.x, f_tune.w + f_cast.x, ATTENUATION + (f_wob - 0.5) * f_tune.y);
		float x = dot(normalize(f_n), lw) + (f_wob - 0.5) * f_tune.z;
		vec3 col = mix(f_shd, f_mid, smoothstep(tone_lo - f_tune.x, tone_lo + f_tune.x, x));
		col = mix(col, f_lit, smoothstep(tone_hi - f_tune.x, tone_hi + f_tune.x, x));
		col = mix(f_shd, col, key_lit);
		// (A roof's cast tint is also patchy inside: the brush wobble thins it in places.)
		float dapple = f_cast.y < 0.9 ? mix(0.6, 1.0, smoothstep(0.2, 0.8, f_wob)) : 1.0;
		vec3 open = col;
		col = mix(col, f_shd, cast * cast_amount * f_cast.y * dapple);
		if (!lp_is_enclosed() && key_lit > 0.01) {
			float cs = cloud_shadow_factor(v_wp_h.xz);
			if (cs > 0.0) {
				col = mix(col, f_shd, cs * (1.0 - cast * 0.8) * key_lit);
			}
		}
		// Mode 1 (enclosed): full room repaint arch; Mode 2 (open-sky dusk/night): warm additive lift.
		float foot_h = clamp(v_wp_h.w, 0.0, 1.0) * 16.0;
		vec3 out_col = col;
		if (lp_is_enclosed()) {
			out_col = lp_wall(open, f_cast.z, v_wp_h.xyz, f_n, foot_h);
		} else {
			float w_rain = clamp(weather_surface.x, 0.0, 1.0);
			if (w_rain > 0.001) {
				vec3 n_ws = normalize(f_n);
				vec3 v_ws = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
				float fres = pow(1.0 - clamp(dot(n_ws, v_ws), 0.0, 1.0), 3.0);
				out_col += vec3(0.14, 0.17, 0.24) * (fres * 0.22 * w_rain * smoothstep(0.30, 0.85, n_ws.y));
			}
			if (lp_is_outdoor()) {
				out_col = lp_wall(out_col, f_cast.z, v_wp_h.xyz, f_n, foot_h);
			}
			float w_flash = clamp(weather_surface.z, 0.0, 1.0);
			if (w_flash > 0.001) {
				out_col += (f_lit * 0.40 + vec3(0.10, 0.13, 0.20)) * (w_flash * 0.26 * smoothstep(0.0, 0.8, normalize(f_n).y));
			}
		}
		DIFFUSE_LIGHT += painter_air_apply(out_col, v_wp_h.xyz, INV_VIEW_MATRIX, PROJECTION_MATRIX);
	}
}
