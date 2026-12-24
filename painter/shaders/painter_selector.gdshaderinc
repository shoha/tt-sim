// The painted look's SELECTOR light for the scatter tt-sim draws from GLBs (bushes, ferns,
// grass, flowers, rocks, deadwood; docs/history/painter_log.md "Surfaces"). The material is lit
// with
// the ambient off and ALBEDO white; light() takes N.L and the sun's ATTENUATION only to pick
// the sheet role's shade, middle or lit color, so everything reads tt-sim's one directional
// shadow map and the sheet's colors reach the screen as written. The GLB's texture gives the
// cutout (and, on a flower, which pixels are petals); none of its color is drawn.
//
// kind: 0 leaf mass (lit as one rounded form about the plant's middle), 1 grass (one flat tone,
// darker at the base, lit or shaded like the ground: no middle step), 2 solid (rock, wood, litter: its own normals, a noise-broken turn),
// 3 flower (stems and leaves in the grass ramp; its blooms one painted mark a head in the flower's
// own accent, see painter_flower_marks.gdshaderinc),
// 4 bush (a leaf mass in the painted crowns' hand: see bush_lobe()), 5 a wall's leaves (a structure's
// baked ivy: leaf dabs on the card's plane, see ivy_dab()).
// PainterSurfaces sets every uniform from the sheet (PainterTones.ramp and the sheet's numbers).
// Includers call selector_fragment() at the end of fragment() with the world position and
// normal, the instance origin and scale and the height fraction, and pack its outputs into the
// varyings f_sel (variant, mul, wob, frost), f_n_acc (n.xyz, accent) and f_lpw_ctr (wp.xyz,
// center) (a function other than fragment() may not write a varying).

#include "res://painter/shaders/painter_noise.gdshaderinc"
#include "res://painter/shaders/light_pool.gdshaderinc"
#include "res://painter/shaders/painter_air.gdshaderinc"

// Packed selector varyings (x variant, y mul, z wob, w frost) to stay well below Metal's
// 31-varying ceiling.
varying vec4 f_sel;
#ifndef SELECTOR_OWN_LIGHT
// Packed world position + bloom center share (xyz world pos, w center) and shading normal +
// bloom accent index (xyz normal, w accent; -1 none).
varying vec4 f_lpw_ctr;
varying vec4 f_n_acc;
#ifndef SELECTOR_SOLID
// The plant's foot (xyz, the instance's origin), where a bush reads the light pools once for the
// whole plant (lp_plant), and the height of its form's centre over it (w, meters): the bush's crown,
// whose normal turns it to the source. Set by the includer's fragment() as f_lpw_ctr is.
varying vec4 f_lpo;
#endif
#endif

uniform int kind = 0;
// The role's ramp, LINEAR: two variants of shade, middle and lit.
uniform vec3 c_shade0 = vec3(0.1, 0.1, 0.2);
uniform vec3 c_mid0 = vec3(0.3);
uniform vec3 c_lit0 = vec3(0.6);
uniform vec3 c_shade1 = vec3(0.1, 0.1, 0.2);
uniform vec3 c_mid1 = vec3(0.3);
uniform vec3 c_lit1 = vec3(0.6);
// Flower blooms: gold, rose, violet, white, red, blue (LINEAR; PainterFlowerHue.ROLES).
uniform vec3 accent[6];
// The surface's bloom (PainterFlowerHue.for_surface): its accent (-1: a stem or leaves), whether
// the whole surface is bloom cards drawn as dabs (else its petal pixels are found by color), the
// dab's box in UV (center, half extents: the texture's opaque box), and each vertex's card center
// and dab size, their crossed-twin flags and the carpet texel (PainterFlowerHue.centers, one texel
// per VERTEX_ID) for the marks.
uniform int petal_role = -1;
uniform bool petal_dab = false;
uniform vec4 dab_box = vec4(0.5, 0.5, 0.5, 0.5);
uniform sampler2D bloom_centers : filter_nearest, repeat_disable;
// The N.L where the shade, middle and lit steps meet (sheet tone-lo, tone-hi).
uniform float tone_lo = -0.08;
uniform float tone_hi = 0.48;
// Thinning in groups: an instance is drawn where a slow world noise at its foot is above
// 1 - keep, so what stays stands in fewer, larger groups (keep 1 = everything).
uniform float keep = 1.0;
uniform float keep_freq = 0.2;
// The frequency (1/m) of the slow field that steps a drift of blooms a little lighter or darker.
uniform float group_freq = 0.1;
// False for ground cover: grass and flowers receive the shade of trees and buildings but cast
// none of their own (they collapse in the shadow pass).
uniform bool casts_shadow = true;
// The height of the selector's mesh in its own units (a leaf mass turns about its middle).
uniform float selector_height = 1.0;
// How much darker a stone's or a log's foot is (PainterOcclusion: 0 off, the sheet's base-dark).
uniform float base_dark = 0.0;
// The mesh's half size in its own units (PainterSurfaces sets it from its AABB): a tuft's rim
// reads it.
uniform vec3 selector_extent = vec3(0.5);
// Snow on the plants (the sheet's crown-deposit, 0 but in winter): above 0 the snow law is on for
// leaf masses, bushes, ivy, rocks and logs (snow_on), and its amount is the share of a tuft's top
// under snow (tuft_dab's bury line and caps); and the snow's lit and shaded colors (the drift role
// on the ground's ramp, LINEAR), so a plant's snow is the snow it stands in.
uniform float frost = 0.0;
uniform vec3 c_frost_lit = vec3(0.9);
uniform vec3 c_frost_shd = vec3(0.5);
// A solid's rounded form (kind 2, card painter-ground-rocks): the height of its middle as a share
// of its own, how far a face's normal goes to the rounded one, and the shell it asks the shadow
// map from, as a share of its half size and at most so many meters.
const float SOLID_MID = 0.4;
const float SOLID_ROUND = 0.6;
const float SOLID_SHELL = 0.5;
const float SOLID_SHELL_MAX = 0.4;
// A solid's planes (solid_form()): the cells a unit of the octahedral map of directions holds (2.2:
// about twenty planes round a rock, eight or so in view), and the half size (m) under which a rock
// keeps its mesh's faces as its planes (from twice that the lattice's alone).
const float SOLID_PLANES = 2.2;
const float SOLID_PLANE_MIN = 0.6;
// A plane's value by how it faces the sun (card painter-rocks-forms): light from SOLID_LIGHT of
// N.L (within 45 degrees of the sun), half-light from the sheet's tone-hi, middle below. So a
// boulder that is lit all over still has a top and sides: at every sun height some plane faces the
// sun squarely and the ones beside it do not (its top is light from a sun 45 degrees up; at 0.8
// the top and the side flanks were one half-light at midday).
const float SOLID_LIGHT = 0.7;
const float SOLID_HALF_T = 0.7;
// Inside shade (the form's own, or a shadow cast on it) a plane that faces up (its normal's y from
// SOLID_UP) takes the sky's light: a step lighter and cooler, as a cliff's ledge does in the
// ground's shade (painter_ground SHADE_SKY). Two values at most, so a shaded boulder has a top.
const float SOLID_UP = 0.6;
const vec3 SOLID_SKY = vec3(1.16, 1.24, 1.40);
// The share of the mood's shade pull a solid's shade keeps (1: the ramp's shade as it is). The
// rest is the rock's own color at the shade's value, as the cliff stone's shade is. With the
// full pull a gray boulder's shade side was the most saturated mass of a frame, a violet louder
// than anything lit (card painter-ground-rocks). PainterPlantTone sets it from the sheet.
uniform float solid_pull = 1.0;

// The scale an instance at `origin` keeps: 0 when thinned away, else 1; 0 too in the shadow pass
// of ground cover.
float selector_keep(vec3 origin, bool shadow_pass) {
	if (shadow_pass && !casts_shadow) {
		return 0.0;
	}
	if (keep >= 0.999) {
		return 1.0;
	}
	float g = p_noise(vec3(origin.x * keep_freq, 2.0, origin.z * keep_freq) + 13.0);
	// The noise bunches round 0.5: stretched so `keep` is roughly the share kept.
	g = clamp((g - 0.5) * 1.8 + 0.5, 0.0, 1.0);
	return g < 1.0 - keep ? 0.0 : 1.0;
}

// A wide grass tuft's pitch crossfade (card painter-grass-mark; the sheet's grass-mark-pitch,
// PainterGrassMarks): below mark_pitch degrees of camera pitch the tuft draws its cards
// (painter_plant), above it its painted mark (painter_grass_mark); 0 marks at every pitch. Each tuft
// swaps at its own pitch within MARK_BAND degrees of it, so the change runs across the field rather
// than in one frame. `back` points from the tuft toward the eye.
uniform float mark_pitch = 0.0;
const float MARK_BAND = 5.0;

bool grass_mark_on(vec3 origin, vec3 back) {
	if (mark_pitch <= 0.0) {
		return true;
	}
	float band = (p_hash(floor(origin * 10.0) + vec3(7.0, 1.0, 3.0)) - 0.5) * 2.0 * MARK_BAND;
	return degrees(asin(clamp(back.y, 0.0, 1.0))) >= mark_pitch + band;
}

vec3 selector_pal(float tone, float variant) {
	float v = clamp(variant, 0.0, 1.0);
	float t = clamp(tone, 0.02, 0.98);
	vec3 s = mix(c_shade0, c_shade1, v);
	vec3 m = mix(c_mid0, c_mid1, v);
	vec3 l = mix(c_lit0, c_lit1, v);
#ifdef SELECTOR_SOLID
	// A solid's shade: solid_pull of the ramp's, the rest its own color at that value.
	vec3 own = m * (dot(s, vec3(0.3, 0.59, 0.11)) / max(dot(m, vec3(0.3, 0.59, 0.11)), 0.001));
	s = mix(own, s, solid_pull);
#endif
	return t < 0.5 ? mix(s, m, t * 2.0) : mix(m, l, t * 2.0 - 1.0);
}

// A bush (kind 4) is painted as a crown is (painter-trees-polish2: the leaf mass's shading read as
// lime faceted gumdrops on a low-poly GLB): one rounded form about its middle, broken into lobes
// that each turn as a dome of their own, so the tone steps run in scallops like a crown's lobed
// strokes and never along the mesh's flat faces, and an outline that breaks between the lobes. A
// lobe is a cell of a world Voronoi field BUSH_LOBE of the bush's height across (not under
// BUSH_LOBE_MIN meters), its center jittered inside the cell.
const float BUSH_LOBE = 0.34;
const float BUSH_LOBE_MIN = 0.14;
// How far a lobe's dome turns the form's normal at its edge (per lobe unit off its center).
const float BUSH_TILT = 1.1;
// The share of BUSH_TILT a bush keeps under the light pools.
const float BUSH_POOL_TILT = 0.25;
// How far round from the outline the lobes break it: |N.eye| under this between two lobes is not
// drawn, so the outline is a run of round bumps rather than the GLB's polygon.
const float BUSH_RIM = 0.4;
// The highest tone a bush's lobe keeps in a cast shadow (0.1 shade, 0.5 middle).
const float BUSH_CAST_T = 0.3;
// (painter-bushes: core's card-built bushes, Bush_BerryBush and Bush_Bush, are not drawn here but
// by the painted trees' host, as crown-only trees, PainterTreeBush; the envelope and its lobes that
// painter-trees-fix2 tried for them read as faceted artichokes and are gone.)
// A tuft's rim (grass and flowers): the share by which its outer blades darken toward its edge, and
// how far one tuft's value steps from its neighbors', so a field of tufts reads as rounded
// scallops, not one flat strip.
const float TUFT_RIM = 0.3;
const float TUFT_STEP = 0.15;
// A tuft in the painted hand (painter-plants-fix3: a winter tuft drew its card's toothed blades as
// flat straw shards under a ragged snow line, the worst thing in the winter frames). A wide tuft's
// card (TUFT_WIDE of its height across or more: meadow grass, not reeds) is cut not by its texture
// but by four round dabs laid as a mound, the middle ones high and the outer ones low, each card
// its own draw: the outline is their upper arcs, each dab turns from a darker foot to a lit top
// and takes its own value and variant. In winter the snow buries the tuft's foot under a scalloped
// line (TUFT_BURY of its height at full frost) and caps each dab's top in a crescent (TUFT_CAP of
// the dab at full frost), so the straw shows as scalloped bands between snow.
// Cost (painter-cost-stripes): the dabs are not laid or tested here. A card's layout is one of
// PainterTuftAtlas' TUFT_LAYERS layers (a texture array: the cut as a distance field, the dab's
// hash and the point's place in its dab), picked per card in the vertex stage; the fragment reads
// it in one fetch, in place of the texture's cut (a wide tuft never reads its texture). The dabs
// tested per fragment, from three flat vec4 varyings a card, cost 0.10 to 0.13 ms at the village's
// home view even with the test skipped at run time (the code's presence alone: GPU registers on a
// field of small overlapping cards), and fix3's loop of hashes and sines no more. (A trapezoid card
// round the mound clipped the outer dabs into pointed shards and saved nothing: gone.)
const float TUFT_WIDE = 0.7;
const float TUFT_BURY = 0.5;
const float TUFT_CAP = 0.8;
// PainterTuftAtlas.LAYERS and RANGE (a dab's place is stored as (x + RANGE) / (2 RANGE)).
const float TUFT_LAYERS = 16.0;
const float TUFT_RANGE = 1.5;
uniform sampler2DArray tuft_atlas : filter_linear_mipmap, repeat_disable;
// A village field's crop (PainterFields, card painter-fields): its cards keep their texture's
// blades, so a row reads as a standing crop, not the meadow's round dab mounds.
uniform bool tuft_blades = false;

// A tuft's half width in tuft heights (at most 2.5), and whether its cards are cut by dabs (a wide
// grass tuft; a flower keeps its petals).
float tuft_half_w() {
	return min(max(selector_extent.x, selector_extent.z) / max(selector_height, 0.01), 2.5);
}

bool tuft_wide() {
	return kind == 1 && !tuft_blades && tuft_half_w() >= TUFT_WIDE;
}

// The tuft card through the local `vertex` (before the sway) at `uv` (core's tuft card: UV.x
// across it, UV.y 0 at its top and 1 at its foot) for an instance at `origin`: x its layer in the
// atlas, y the tuft's seed. The layer follows the card's direction from the axis toward its
// UV.x = 0 end, which both ends of a card share (core's cards run through the axis and carry an up
// normal for ground lighting, so the card is told by its vertices): constant over a card.
vec2 tuft_card(vec3 vertex, vec2 uv, vec3 origin) {
	float seed = p_hash(floor(origin * 10.0) + vec3(3.0, 5.0, 11.0));
	vec2 end = vertex.xz * (uv.x < 0.5 ? 1.0 : -1.0);
	vec2 card = end / max(length(end), 1.0e-4);
	float turn = card.x * 2.1 + card.y * 3.3;
	return vec2(floor(fract(seed * 97.13 + turn * 0.159) * TUFT_LAYERS), seed);
}

// The dab of the tuft card point at `uv` (`card` tuft_card's): x 2 when a dab draws the point (the
// texture's cut is not read), 1 when the texture's cut does (a narrow tuft or a flower), 0 cut away;
// y its dab's hash, z its height in the dab (-1 the dab's foot, 1 its top; the body under the dabs
// lower), w the snow on it (0 none, 1 lit snow, 0.75 a cap's shaded lower rim). A texture-cut tuft
// takes the bury line and a top cap.
vec4 tuft_dab(vec2 uv, vec2 card) {
	float kept = 1.0;
	vec3 own = vec3(card.y, -TUFT_RANGE, 0.0);
	bool wide = tuft_wide();
	if (wide) {
		vec4 a = texture(tuft_atlas, vec3(uv, card.x));
		kept = a.r < 0.5 ? 0.0 : 2.0;
		own = vec3(a.g, a.ba * (2.0 * TUFT_RANGE) - TUFT_RANGE);
	}
	float snow = 0.0;
	if (frost > 0.0 && kept > 0.5) {
		// The point in tuft heights, x across from the card's middle, y up from its foot.
		vec2 p = vec2((uv.x - 0.5) * 2.0 * tuft_half_w(), 1.0 - uv.y);
		// The bury line's scallops (a parabola a period, as abs(sin(5 x)) drew them).
		float s = fract(p.x * 1.59 + card.y);
		if (p.y < TUFT_BURY * frost * (0.7 + 1.8 * s * (1.0 - s))) {
			snow = 1.0;
		} else if (wide) {
			// A dab's cap: a crescent over its top (the body's texels sit below every line).
			float top = sqrt(max(1.0 - own.z * own.z, 0.0));
			float line = top * (1.0 - TUFT_CAP * frost);
			snow = own.y > line ? (own.y > line + 0.15 * top ? 1.0 : -1.0) : 0.0;
		} else {
			float s2 = fract(p.x * 1.43 + card.y);
			snow = p.y > 1.0 - 0.3 * frost + 0.64 * s2 * (1.0 - s2) - 0.08 ? 1.0 : 0.0;
		}
	}
	return vec4(kept, own.x, own.y, snow);
}

// (A flower's bloom is painted by painter_flower_marks.gdshaderinc, included by painter_plant.)

// The bush's form center for an instance at `origin` of `scale`.
vec3 bush_mid(vec3 origin, float scale) {
	return origin + vec3(0.0, 0.5 * selector_height * scale, 0.0);
}

// The nearest lobe of the bush point `wp`: xyz the point's offset from the lobe's center across the
// form (in lobe units, its part along the form normal `n0` removed), w the lobe's hash. The nearest
// of the eight cells round the point (the cell's corner it is nearest), a cheap Voronoi.
vec4 bush_lobe(vec3 wp, vec3 origin, float scale, vec3 n0) {
	float cell = max(BUSH_LOBE * selector_height * scale, BUSH_LOBE_MIN);
	vec3 q = (wp - origin) / cell + fract(origin * 0.37) * 9.0;
	vec3 i = floor(q);
	vec3 side = step(0.5, q - i) * 2.0 - 1.0;
	vec3 best = vec3(0.0);
	float best_d = 1.0e9;
	float best_h = 0.0;
	for (int k = 0; k < 8; k++) {
		vec3 g = i + side * vec3(float(k & 1), float((k >> 1) & 1), float((k >> 2) & 1));
		vec3 o = vec3(p_hash(g + 3.1), p_hash(g + 17.3), p_hash(g + 41.7));
		vec3 d = q - (g + 0.2 + 0.6 * o);
		float dd = dot(d, d);
		if (dd < best_d) {
			best_d = dd;
			best = d;
			best_h = o.x;
		}
	}
	return vec4(best - n0 * dot(best, n0), best_h);
}

// Whether the bush point `wp` lies in a break of its outline, seen along `eye` (the unit vector
// toward the viewer: the camera, or the sun in the shadow pass, so the shadow's edge breaks too).
bool bush_cut(vec3 wp, vec3 origin, float scale, vec3 eye) {
	vec3 n0 = normalize(wp - bush_mid(origin, scale));
	float off = length(bush_lobe(wp, origin, scale, n0).xyz);
	return abs(dot(n0, eye)) < BUSH_RIM * smoothstep(0.25, 0.6, off);
}

// A wall's leaves (kind 5: a structure's baked ivy and window plants, card painter-roofs-ivy; as a
// solid they read as flat mid-green cut-outs at eye level): leaf dabs about IVY_DAB meters across
// laid on the card's own plane, each turned as a small dome by IVY_TILT, so its sunward rim takes
// the lit step and its far rim the middle or the shade, and darker toward its rim by IVY_TUCK where
// it tucks under its neighbors; each dab its own variant and value. Under IVY_FADE pixels a dab the
// dabs fade into the plain card (a far view keeps one soft mass).
const float IVY_DAB = 0.2;
const float IVY_TILT = 1.4;
const float IVY_TUCK = 0.38;
const float IVY_FADE = 6.0;

// The nearest leaf dab of a point at `q` (card-plane meters over IVY_DAB): xy its offset from the
// dab's center, z and w two hashes of the dab. The nearest of the four cells round the point (the
// cell's corner it is nearest), a cheap 2D Voronoi: eight hashes.
vec4 ivy_dab(vec2 q) {
	vec2 i = floor(q);
	vec2 side = step(0.5, q - i) * 2.0 - 1.0;
	vec2 best = vec2(0.0);
	float best_d = 1.0e9;
	vec2 best_h = vec2(0.0);
	for (int k = 0; k < 4; k++) {
		vec2 g = i + side * vec2(float(k & 1), float((k >> 1) & 1));
		vec2 o = vec2(p_hash(vec3(g, 3.1)), p_hash(vec3(g, 17.3)));
		vec2 d = q - (g + 0.15 + 0.7 * o);
		float dd = dot(d, d);
		if (dd < best_d) {
			best_d = dd;
			best = d;
			best_h = o;
		}
	}
	return vec4(best, best_h);
}

// Snow on a plant or solid point whose lit normal is `n` (a leaf mass's form, a bush's lobe, a
// rock's or a log's form, an ivy dab) at world point `wp`: the snow law (card snow-one-law; it
// replaced frost_up, the crowns' binary frost line), so a boulder's cap and a bush's agree with a
// roof's and a bench's. The snow is on wherever the sheet's frost is (`frost`, winter). The cover,
// 0 to 1, soft at its edge, and negative where it lies on the law's rim (the cap's own edge and a
// rounded form's shoulder: light() keeps it part way to the shade, as a tuft cap's lower rim).
#include "res://painter/shaders/painter_snow_law.gdshaderinc"

float snow_on(vec3 n, vec3 wp) {
	vec3 law = snow_law(frost > 0.0 ? 1.0 : 0.0, n.y, wp, false);
	return law.z > 0.5 ? -law.x : law.x;
}

// The per-fragment choices light() reads: the normal it lights, the variant, the height shading,
// the wobble, (on a petal, else -1) the accent and whether snow lies there (1) or not (0). `wp` is
// the fragment's world position, `tex` the GLB texture's sample.
void selector_fragment(vec3 wp, vec3 wn, vec3 origin, float scale, float h, vec4 tex,
		out vec3 n, out float variant, out float mul, out float wob, out float petal,
		out float snow) {
	n = normalize(wn);
	// One variant per plant, in three steps, and a slow drift across the map.
	variant = floor(p_hash(floor(origin * 10.0)) * 3.0) * 0.5;
	variant = mix(variant, p_noise(origin * 0.12 + 40.0), 0.5);
	mul = 1.0;
	petal = -1.0;
	snow = 0.0;
	if (kind == 0) {
		// A leaf mass turns as one rounded form about its middle, not card by card.
		vec3 mid = origin + vec3(0.0, 0.45 * selector_height * scale, 0.0);
		n = normalize(mix(n * 0.25, normalize(wp - mid), 0.75));
		mul = mix(0.86, 1.0, smoothstep(0.0, 0.35, h));
		snow = frost > 0.0 ? snow_on(n, wp) : 0.0;
	} else if (kind == 4) {
		// A bush: its lobes' domes over the rounded form, each lobe a little its own color.
		vec3 n0 = normalize(wp - bush_mid(origin, scale));
		vec4 lobe = bush_lobe(wp, origin, scale, n0);
		// Under the light pools the lobes turn the form a quarter as far (BUSH_POOL_TILT): the pool's
		// steps cross every lobe dome's turn, and a lit bush read as leopard spots, not a lit cap, a
		// middle body and a shaded underside.
		float tilt = BUSH_TILT * (lp_is_enclosed() ? BUSH_POOL_TILT : 1.0);
		n = normalize(n0 + tilt * lobe.xyz);
		variant = mix(variant, lobe.w, 0.5);
		mul = mix(0.9, 1.0, smoothstep(0.0, 0.3, h));
		snow = frost > 0.0 ? snow_on(n, wp) : 0.0;
	} else if (kind == 1 || kind == 3) {
		n = vec3(0.0, 1.0, 0.0);
		// Darker at the base and toward the tuft's rim, and each tuft a step lighter or darker than
		// its neighbors, so a bed of tufts reads as rounded scallops, not one flat strip.
		float across = max(max(selector_extent.x, selector_extent.z) * scale, 0.02);
		float rim = smoothstep(0.2, 0.8, length((wp - origin).xz) / across);
		float own = mix(1.0 - TUFT_STEP, 1.0 + TUFT_STEP, p_hash(floor(origin * 10.0) + 23.0));
		mul = mix(0.74, 1.0, smoothstep(0.0, 0.55, h)) * (1.0 - TUFT_RIM * rim) * own;
		if (kind == 3 && petal_role >= 0 && (petal_dab || tex.g - max(tex.r, tex.b) < 0.02)) {
			// A bloom: the flower's own accent (PainterFlowerHue), a drift of them a little lighter
			// or darker by a slow field and each plant a step its own, so a meadow of one species is
			// never one flat color (the plant shader darkens a dab's foot).
			petal = float(petal_role);
			float drift = p_noise(vec3(origin.x * group_freq, 6.0, origin.z * group_freq) + 90.0);
			mul = mix(0.9, 1.06, drift) * mix(0.96, 1.04, p_hash(floor(origin * 10.0) + 23.0));
		}
		// Snow caps a tuft's top (painter_plant replaces this with tuft_dab()'s caps and bury line).
		snow = frost > 0.0 && h > 1.0 - 0.3 * frost ? 1.0 : 0.0;
	} else if (kind == 5) {
		// A wall's leaves: `wn` is the card's own face (painter_plant turns it to the viewer), the dabs
		// lie on its plane. Snow only on the dabs' upper rims.
		vec3 t1 = abs(n.y) > 0.95 ? vec3(1.0, 0.0, 0.0) : normalize(cross(vec3(0.0, 1.0, 0.0), n));
		vec3 t2 = cross(n, t1);
		vec4 dab = ivy_dab(vec2(dot(wp, t1), dot(wp, t2)) / IVY_DAB);
		float px = length(fwidth(wp));
		float near = 1.0 - smoothstep(IVY_DAB / IVY_FADE, IVY_DAB / (IVY_FADE * 0.5), px);
		n = normalize(n + IVY_TILT * near * (t1 * dab.x + t2 * dab.y));
		variant = mix(variant, dab.z, 0.6 * near);
		float rim = smoothstep(0.22, 0.55, length(dab.xy));
		mul = (1.0 - IVY_TUCK * near * rim) * mix(1.0, mix(0.9, 1.08, dab.w), near);
		snow = frost > 0.0 ? snow_on(n, wp) : 0.0;
	} else {
#ifdef SELECTOR_SOLID
		// painter_solid: solid_form() gives the normal, the plane and the plane's variant, and the
		// includer asks the snow from that normal.
		mul = mix(1.0 - base_dark, 1.0, smoothstep(0.0, 0.45, h));
#else
		// A rock or a log turns as one rounded form: the face's normal most of the way to the normal
		// of the spheroid its box holds, so a flat-faced boulder's shade is one curved shape, not a
		// polygon a face (its planes are solid_plane()'s, which only pick lit from middle). A low,
		// wide asset (a scatter of stones) has a flat spheroid, so each stone keeps its own sides.
		vec3 half_m = max(selector_extent * scale, vec3(0.02));
		float across = max(half_m.x, half_m.z);
		vec3 off = wp - (origin + vec3(0.0, SOLID_MID * selector_height * scale, 0.0));
		vec3 round_n = normalize(off / vec3(across * across, half_m.y * half_m.y, across * across));
		// Only the box's own surface is the one form: a point well inside the spheroid (a stone in
		// the middle of a scatter, a low step of a big rock) keeps its face.
		float on_form = smoothstep(0.5, 0.9, length(off / vec3(across, half_m.y, across)));
		n = normalize(mix(n, round_n, SOLID_ROUND * on_form));
		variant = mix(variant, p_noise(wp * 0.9 + 17.0), 0.5);
		// The law asks the rounded form's up, as a bush's (the rock's own 0.3 offset is gone).
		snow = frost > 0.0 ? snow_on(n, wp) : 0.0;
		// A stone or a log grows out of the ground: a step darker over its foot (PainterOcclusion).
		mul = mix(1.0 - base_dark, 1.0, smoothstep(0.0, 0.45, h));
#endif
	}
	wob = p_noise(wp * 1.7 + 5.0);
}

#ifdef SELECTOR_SOLID
// A solid's form and the plane its point lies on (painter_solid defines SELECTOR_SOLID; cards
// painter-ground-rocks, painter-rocks-forms). A boulder lit by its rounded form alone was a smooth
// egg in two values, and lit by its mesh's faces its tone steps ran in stair steps along the
// triangles. So the form (the return value: the face's normal most of the way to the normal of
// the spheroid its box holds) decides only what is in SHADE, one firm curve, and every other value
// is decided a plane at a time (`plane`): the directions round the rock are cut into about twenty
// cells and every point of a cell is lit as the cell's one direction. The cells are a jittered
// Voronoi lattice on the octahedral map of the form's directions, turned by the rock's own angle
// (`turn`: its cosine and sine), four cells and four hashes a pixel (the first lattice was cut in
// space: eight cells, twenty-four hashes). The planes are larger than the mesh's triangles and
// their borders are the lattice's, smooth on the form. A plane is chosen by the point's DIRECTION
// from the rock's middle alone, never by its distance from it: mixed in by how near the point lay
// to the box's spheroid, a flat face that dips inside the spheroid showed that distance's contours,
// a round disc with two soft rims (one a tone step) across the planes of a boulder's lit front
// (card painter-rocks-forms-merge-ready, named by switch). Only the form's normal still keeps a
// point's face inside the spheroid (a stone in a scatter, a low step of a big rock), and a small
// rock keeps its mesh's faces as its planes (a stone is two or three of them). `variant` takes a
// step of the plane's own, so a plane is one flat color.
varying vec3 f_plane;

vec2 solid_sign(vec2 v) {
	return vec2(v.x >= 0.0 ? 1.0 : -1.0, v.y >= 0.0 ? 1.0 : -1.0);
}

vec3 solid_form(vec3 wp, vec3 wn, vec3 origin, float scale, vec2 turn, out vec3 plane,
		inout float variant) {
	vec3 half_m = max(selector_extent * scale, vec3(0.02));
	float across = max(half_m.x, half_m.z);
	vec3 off = wp - (origin + vec3(0.0, SOLID_MID * selector_height * scale, 0.0));
	vec3 round_n = normalize(off / vec3(across * across, half_m.y * half_m.y, across * across));
	// Only the box's own surface is the one form: a point well inside the spheroid keeps its face.
	float on_form = smoothstep(0.5, 0.9, length(off / vec3(across, half_m.y, across)));
	vec3 form_n = normalize(mix(normalize(wn), round_n, SOLID_ROUND * on_form));
	// A small rock's planes are its mesh's own faces, not the rounded form's normal: with that one
	// a stone's light and half-light met along the form's curves.
	plane = normalize(wn);
	// The rock's size alone (one number a rock): every tone step on its lit side is a plane's border.
	float big = smoothstep(SOLID_PLANE_MIN, 2.0 * SOLID_PLANE_MIN, max(across, half_m.y));
	if (big > 0.0) {
		// The direction on the octahedral map (the up pole its middle, the down pole its corners).
		vec3 d = vec3(turn.x * round_n.x - turn.y * round_n.z, round_n.y,
			turn.y * round_n.x + turn.x * round_n.z);
		d /= abs(d.x) + abs(d.y) + abs(d.z);
		vec2 uv = d.y >= 0.0 ? d.xz : (1.0 - abs(d.zx)) * solid_sign(d.xz);
		vec2 shift = fract(origin.xz * 0.37) * 9.0;
		vec2 q = uv * SOLID_PLANES + shift;
		vec2 i = floor(q);
		vec2 side = step(0.5, q - i) * 2.0 - 1.0;
		vec2 best = q;
		float best_d = 1.0e9;
		float best_h = 0.0;
		for (int k = 0; k < 4; k++) {
			vec2 g = i + side * vec2(float(k & 1), float((k >> 1) & 1));
			float h = p_hash(vec3(g, 3.1));
			vec2 c = g + 0.2 + 0.6 * vec2(h, fract(h * 57.31));
			vec2 e = q - c;
			float dd = dot(e, e);
			if (dd < best_d) {
				best_d = dd;
				best = c;
				best_h = h;
			}
		}
		// The cell's own direction, turned back.
		vec2 cuv = clamp((best - shift) / SOLID_PLANES, vec2(-1.0), vec2(1.0));
		vec3 c3 = vec3(cuv.x, 1.0 - abs(cuv.x) - abs(cuv.y), cuv.y);
		if (c3.y < 0.0) {
			c3.xz = (1.0 - abs(c3.zx)) * solid_sign(c3.xz);
		}
		c3 = normalize(c3);
		c3 = vec3(turn.x * c3.x + turn.y * c3.z, c3.y, turn.x * c3.z - turn.y * c3.x);
		plane = normalize(mix(plane, c3, big));
		variant = mix(variant, best_h, 0.5 * step(0.5, big));
	}
	return form_n;
}
#endif

// How much of the key's light the plant shows (PainterScene.key_lit(), card look-dusk-night): 0
// through the blue hour, where the whole plant takes its shade and nothing says where the key stands.
uniform float key_lit = 1.0;

// (A grass mark lights its own form: painter_grass_mark defines SELECTOR_OWN_LIGHT and its light().)
#ifndef SELECTOR_OWN_LIGHT
void light() {
	if (LIGHT_IS_DIRECTIONAL) {
		vec3 lw = normalize((INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
		vec3 f_n = f_n_acc.xyz;
		float f_accent = f_n_acc.w;
		vec3 f_lpw = f_lpw_ctr.xyz;
		float f_center = f_lpw_ctr.w;
		float f_variant = f_sel.x;
		float f_mul = f_sel.y;
		float f_wob = f_sel.z;
		float f_frost = f_sel.w;
		float cast = 1.0 - smoothstep(0.45, 0.55, ATTENUATION + (f_wob - 0.5) * 0.2);
		float nl = dot(normalize(f_n), lw);
		// (A rock or a log, kind 2, is shaded by its form alone: it asks the shadow map from a shell
		// around itself, painter_solid's fragment(), so `cast` is what other things throw on it.)
		float x = nl + (f_wob - 0.5) * 0.3;
#ifdef SELECTOR_SOLID
		// The form's turn is the shade's one edge; on its sunward side each plane is light,
		// half-light or middle by how it faces the sun.
		vec3 plane = normalize(f_plane);
		float xp = dot(plane, lw);
		float sunward = smoothstep(tone_lo - 0.01, tone_lo + 0.01, x);
		float t = 0.1 + sunward * (0.4
			+ (SOLID_HALF_T - 0.5) * smoothstep(tone_hi - 0.01, tone_hi + 0.01, xp)
			+ (0.9 - SOLID_HALF_T) * smoothstep(SOLID_LIGHT - 0.01, SOLID_LIGHT + 0.01, xp));
#else
		float t = 0.1 + 0.4 * smoothstep(tone_lo - 0.01, tone_lo + 0.01, x)
			+ 0.4 * smoothstep(tone_hi - 0.01, tone_hi + 0.01, x);
#endif
		if (kind == 1 || kind == 3) {
			// Ground cover lights like the ground it stands on (painter_ground's light()): lit unless
			// a cast shadow or a sun at the horizon, never a middle step for a low sun, so a lawn
			// at a dusk sun is one family with the lit ground beside it.
			t = 0.1 + 0.8 * smoothstep(0.02, 0.1, lw.y + (f_wob - 0.5) * 0.1);
		}
		vec3 col = selector_pal(t, f_variant + (t - 0.45) * 0.3);
		// In a cast shadow a bush's lobes keep a half step toward the sun (as a crown's strokes keep
		// crown-cast): one flat shade read as a smooth dark lump (painter-trees-polish3).
#ifdef SELECTOR_SOLID
		// A rock's shade is the same two values in its own shade and in a shadow cast on it: the
		// shade color, and the sky's step on the planes that face up, so the planes that read in
		// the light read in the shade too and the mass has a top (card painter-rocks-forms; the
		// bushes' half step toward the sun, which it took before, lit a shadowed rock from a sun it
		// could not see).
		vec3 shd = selector_pal(0.1, f_variant)
			* mix(vec3(1.0), SOLID_SKY, smoothstep(SOLID_UP - 0.01, SOLID_UP + 0.01, plane.y));
		col = mix(shd, col, sunward);
#else
		// A rock keeps the same half step: its planes still read inside a tree's shadow, where one
		// flat shade was a cut-out silhouette (card painter-ground-rocks).
		vec3 shd = selector_pal(kind == 4 || kind == 2 ? min(t, BUSH_CAST_T) : 0.1, f_variant);
#endif
		if (f_accent > -0.5) {
			vec3 a = accent[int(f_accent + 0.5)];
			float lr = dot(shd, vec3(0.3, 0.59, 0.11))
				/ max(dot(selector_pal(0.9, f_variant), vec3(0.3, 0.59, 0.11)), 0.001);
			col = a;
			shd = mix(a * lr, shd, 0.4);
			if (f_center > 0.0) {
				// A flower's middle: the mood's gold, or an orange between its gold and red on a gold
				// bloom, so it follows the sheet's tones through every mood.
				vec3 cc = f_accent < 0.5 ? mix(accent[0], accent[4], 0.65) : accent[0];
				col = mix(col, cc, f_center);
				shd = mix(shd, cc * lr, f_center);
			}
		}
		float mul = f_mul;
		float frost_cover = abs(f_frost);
		if (frost_cover > 0.0) {
			// Snow takes the snow's own two steps (lit by the same law as the plant's tone), laid over
			// the plant's or the rock's color by the snow law's soft cover; its rim (a tuft cap's lower
			// rim, a rounded cap's shoulder: f_frost negative) stays part way to the shade, so the cap
			// reads as a form.
			vec3 s_col = mix(c_frost_shd, c_frost_lit, smoothstep(0.3, 0.7, t) * (f_frost > 0.0 ? 1.0 : 0.55));
			col = mix(col, s_col, frost_cover);
			shd = mix(shd, c_frost_shd, frost_cover);
			mul = mix(mul, 1.0, frost_cover);
		}
		vec3 key_c = mix(shd, mix(col, shd, cast * 0.94), key_lit) * mul;
#ifdef PAINTER_PLANT_BACKLIGHT
		if (kind != 2 && !lp_is_enclosed()) {
			float back = pow(max(dot(-VIEW, LIGHT), 0.0), 3.0);
			float sun_k = key_lit * clamp(foliage_sun.w, 0.0, 1.0) * (1.0 - cast * 0.75) * smoothstep(0.02, 0.18, lw.y);
			key_c *= vec3(1.0) + vec3(0.16, 0.14, 0.06) * (back * sun_k);
		}
#endif
		// Mode 1 (enclosed): full room repaint; Mode 2 (open-sky dusk/night): additive warm lift.
#ifdef SELECTOR_SOLID
		vec3 out_col = key_c;
		if (lp_is_enclosed()) {
			out_col = lp_rock(f_lpw, plane, selector_pal(0.9, f_variant));
		} else if (lp_is_outdoor()) {
			out_col = lp_outdoor_lift(key_c, lp_read_turned(f_lpw, plane), f_lpw.xz, selector_pal(0.9, f_variant), 0.9);
		}
		DIFFUSE_LIGHT += painter_air_apply(out_col, f_lpw, INV_VIEW_MATRIX, PROJECTION_MATRIX);
#else
		vec3 out_col;
		if (lp_is_enclosed() && kind != 1 && kind != 3) {
			vec3 fn = normalize(f_n);
			vec3 crown = f_lpw - f_lpo.xyz - vec3(0.0, f_lpo.w, 0.0) + vec3(0.0, 0.0001, 0.0);
			out_col = lp_plant_paint(lp_plant(f_lpo.xyz, f_lpw, kind == 5 ? fn : crown), selector_pal(0.9, f_variant), fn.y) * mul;
		} else if (lp_is_outdoor() && kind != 1 && kind != 3) {
			vec3 fn = normalize(f_n);
			vec3 crown = f_lpw - f_lpo.xyz - vec3(0.0, f_lpo.w, 0.0) + vec3(0.0, 0.0001, 0.0);
			out_col = lp_outdoor_lift(key_c, lp_plant(f_lpo.xyz, f_lpw, kind == 5 ? fn : crown), f_lpw.xz, key_c, 0.85);
		} else {
			out_col = lp_paint_at(key_c, lp_read(f_lpw, vec3(0.0, 1.0, 0.0)), key_c, f_lpw.xz);
		}
		DIFFUSE_LIGHT += painter_air_apply(out_col, f_lpw, INV_VIEW_MATRIX, PROJECTION_MATRIX);
#endif
	}
}
#endif
