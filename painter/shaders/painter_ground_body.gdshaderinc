/*
 * Painted ground (the authored terrain's chunks and skirt under the Painted look)
 * ==============================================================================
 *
 * The body of two shaders (card painter-terrain-dabs-split): painter_ground.gdshader, the chunks'
 * and the skirt's, and painter_ground_dab.gdshader, the small stones' dabs' (PainterDabs), which
 * defines PAINTER_DAB first. Everything inside `#ifdef PAINTER_DAB` is the dab's and is not in
 * the ground's shader at all: the ground pays nothing for the dabs, and its pixels are main's by
 * construction. The dab's material takes every ground parameter the ground's does
 * (PainterSurfaces.siblings(); test_painter_ground_siblings pins it), so a dab's pixel is the
 * ground at that place plus its seam.
 *
 * tt-sim's terrain in the painter's ground manner (the prototype's, ported from the painter spike;
 * docs/history/painter_log.md "Surfaces"). Two things are on screen:
 *   the BLOCK-IN: flat shapes, five close steps of a role's two variants from two low-frequency
 *   noises (neighboring steps differ by a tenth of the variants' range, so a zone varies in
 *   chroma and value without spots);
 *   the MARKS: brush marks over most of the ground. Each is ONE flat color, asked once where its
 *   middle lies: the role there (a mark that straddles the path's edge is all path or all meadow,
 *   so the edge is made of brush marks) and a neighboring tone of that role.
 * A mark's outline is a brush alpha (PainterBrushes: layers round, dry, flat), drawn in to a
 * point at both ends and stretched about 2 to 1 along `stroke_dir`, the camera's right, so every
 * mark lies level on screen. A mark is found per pixel from a hashed cell grid in the strokes'
 * frame (two brick-offset layers of 1.3 x 0.55 m cells, and a layer of small marks only in drift
 * and litter zones), which follows the terrain and needs no nodes. A mark whose pixel footprint
 * passes `mark_px` fades out (each at its own limit), and past the upper limit the search is
 * skipped: the far ground is the flat block-in.
 * Roles (GroundRoles.ROLES): meadow 0, floor 1, path 2, rock 3, shore 4. PainterSurfaces
 * makes the zone map from the terrain material's own maps (r meadow share, g path, b rock,
 * a shore) and the role ramps from the sheet. The material is lit only as a SELECTOR: light()
 * reads the sun's ATTENUATION and N.L and writes the role's lit or shade color, with the
 * shadow's step wiggled a little by a brush streak (`cut`), never moved off its caster.
 *
 * MANAGED BY: PainterSurfaces (painter/painter_surfaces.gd), as the chunks', the skirt's and the
 * dabs' material_override.
 */

#include "res://painter/shaders/painter_noise.gdshaderinc"
#include "res://painter/shaders/light_pool.gdshaderinc"
// The persistent ground fire's bake and constants (fire.md "The ground"): the terrain's fire_present,
// fire_sim_map and fire_sim_rect are mirrored onto this material (FireLook.mirror_glow).
#include "res://shaders/fire_glow.gdshaderinc"
// The displaced grid's inputs (GroundGrid; off for the chunks, the skirt and the dabs).
#include "res://shaders/ground_grid.gdshaderinc"

#ifndef PAINTER_BAKE_OUT
#include "res://painter/shaders/painter_air.gdshaderinc"
#include "res://painter/shaders/painter_cloud_shadow.gdshaderinc"
#endif

// The token ghost's ground mark (TokenGhost.GROUND_STENCIL, ghost-feet 2026-11-23): the painted
// ground and its dabs write stencil 1 where they are the nearest surface, and token_ghost.gdshader
// draws no line there, so a hillside in front of a token's feet never outlines them.
#ifndef PAINTER_BAKE_OUT
stencil_mode write, compare_always, 1;
#endif

#if defined(PAINTER_CLIPMAP) || defined(PAINTER_BAKE_OUT)
// Painted ground clipmap packing: linear RGB scaled by 1/PCLIP_HDR before RGBA8 sRGB output so
// bright snow, cliff lips and earth shelves never clip.
const float PCLIP_HDR = 1.5;
#endif
#ifdef PAINTER_BAKE_OUT
uniform int bake_pass = 0;
#endif
#ifdef PAINTER_CLIPMAP
uniform sampler2D clip_a0 : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D clip_a1 : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D clip_a2 : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D clip_a3 : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D clip_a4 : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D clip_a5 : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D clip_a6 : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D clip_b0 : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D clip_b1 : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D clip_b2 : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D clip_b3 : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D clip_b4 : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D clip_b5 : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D clip_b6 : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 clip_valid[7];
uniform vec4 clip_info[7];
uniform vec4 clip_hole = vec4(1.0e9, 1.0e9, -1.0e9, -1.0e9);
uniform float clip_d0 = 200.0;
uniform float clip_lod_bias = 0.0;
uniform float clip_blend_from = 0.7;
uniform float clip_steep_cos = 0.72;
uniform float clip_near = 0.5;
uniform int clip_top = 0;
const float PCLIP_FULL = 0.5;
#endif

// Per role two variants (cool dark, warm light) of the lit and the shade color, LINEAR.
#ifndef PAINTER_CLIP_ONLY
uniform vec3 g_lit[18];
uniform vec3 g_shd[18];
#endif
uniform vec3 litter_col = vec3(0.5, 0.4, 0.15);
#ifndef PAINTER_CLIP_ONLY
uniform vec3 drift_col = vec3(0.8, 0.8, 0.4);
uniform float drift = 0.3;
uniform float litter = 0.3;
uniform float patches = 1.0;
// The share of stroke cells that hold a mark at a zone edge, and how far they thin elsewhere.
uniform float marks = 1.0;
uniform float mark_thin = 0.25;
// The pixel footprints (meters) between which the marks fade out, each at its own limit.
uniform vec2 mark_px = vec2(0.06, 0.16);
#endif
// The cast shadow step's wiggle (attenuation units) by the brush streak.
uniform float cut_amp = 0.0;
// How much of the key's light the ground shows (PainterScene.key_lit(), card look-dusk-night): 1 by
// day and night, 0 through the blue hour, where every plane takes the shade tone and no cast
// shadow or terminator says where the key stands while it changes sides.
uniform float key_lit = 1.0;
#ifndef PAINTER_CLIP_ONLY
// The path surfaces (PainterGroundPaths): per slot two variants of the lit and the shade color
// (LINEAR) and a pattern (GroundRoles.PATH_KINDS: 0 dirt, 1 cobble, 2 plates, 3 tiles,
// 4 gravel, 5 planks); the slot map (R8, the slot index, 255 none) or, with no map, the one slot
// the map paints (-1: the path role's own tone, the dirt pattern).
uniform vec3 p_lit[16];
uniform vec3 p_shd[16];
uniform int p_kind[8];
// Per slot, how much finer than its kind's own size the pattern is drawn (GroundRoles.path_zoom: a
// surface's stated scale_m); 0 (unset) reads as 1.
uniform float p_zoom[8];
uniform int path_only = -1;
uniform sampler2D path_map : hint_default_black, filter_nearest, repeat_disable;
uniform bool path_map_present = false;
#endif
// The cliff stone: the value step of the lit lip at a cliff's top edge (and the dark at its foot),
// and the strength of the faces' strata bands (drawn only where no shading field paints the face as
// planes).
uniform float cliff_edge = 0.0;
#ifndef PAINTER_CLIP_ONLY
uniform float cliff_strata = 0.0;
// The polish (PainterGroundPaths): the lip's snow cap (the meadow's snow), the foot's share of the
// way to its shade color, the lip's gold tint; a path under snow dusted at its edges.
uniform float cliff_snow = 0.0;
uniform float cliff_foot = 0.0;
// A cliff face's lit color this share of the way to its shade (a middle value under the lit top).
uniform float cliff_face = 0.0;
#endif
uniform float cliff_warm = 0.0;
#ifndef PAINTER_CLIP_ONLY
uniform float path_dust = 0.0;
// The meadow's gold and moss swathes (PainterMeadowSwathes): gold's two variants then moss's, lit
// and shade; the field's gold and moss thresholds, whether any is drawn and the most of its tone a
// swathe takes (swathe-mix); the map's seed (the field's offset, the gold and the moss edge's shift).
uniform vec3 sw_lit[4];
uniform vec3 sw_shd[4];
uniform vec4 sw_k = vec4(1.0, 0.0, 0.0, 1.0);
uniform vec4 sw_seed = vec4(0.0);
#endif
// A stone's seam: how much darker the gap between cobbles, plates, tiles and boards is.
const float SEAM_DARK = 0.38;
// The indoor floors' patterns (path_pattern), in meters: an ashlar course and the unit its blocks
// are two or three of (1.2 and 1.8 m by 0.6 m: bold dressed blocks, not brick paving at the home
// view), a slab's length and width and a chequer tile's side. GroundRoles.PATH_KIND_SIZE holds
// each kind's size as these give it, which a stated scale_m redraws the pattern over (p_zoom).
const float ASHLAR_COURSE = 0.6;
const float ASHLAR_UNIT = 0.6;
const vec2 SLAB_SIZE = vec2(2.4, 1.2);
const float CHEQUER_SIZE = 0.6;
// Earth's bedrock shelves (path_pattern kind 8). The slow field's frequency in pattern units (at the
// cave floor's scale_m 4.5 the pattern is drawn at 3/4.5 of its size, so 0.34 is a lattice of about
// 4.4 m: shelves 3 to 6 m across), read once per facet cell (EARTH_FACET pattern units, about 2 m),
// so a shelf's outline runs along the cells' straight sides and turns at their corners. The field
// level below which a cell is hollow (about a third of the floor), and the soft edge's half width,
// the lit lip's and the dark step's widths (pattern units). The value steps on the stated tone, in
// linear light: a shelf (sRGB (114,79,53) -> about (150,110,75) before its greying), a hollow (about
// (85,60,42)), the lip on a shelf edge that faces EARTH_SUN (about (175,135,100)) and the step just
// below an edge, darker than the hollow; the washes meet in log space. EARTH_SUN points toward the
// afternoon sun in the map's plane; EARTH_SHELF_GREY is how far a shelf's tone is pulled to its
// own luminance, so the shelf reads as stone (about (140,112,88)), not sand.
const float EARTH_SHELF_FREQ = 0.34;
const float EARTH_FACET = 1.35;
const float EARTH_SHELF_AT = 0.48;
const float EARTH_SHELF_EDGE = 0.05;
const float EARTH_LIP_W = 0.2;
const float EARTH_STEP_W = 0.22;
const float EARTH_SHELF_LIT = 1.8;
const float EARTH_HOLLOW = 0.53;
const float EARTH_LIP = 3.2;
const float EARTH_STEP = 0.3;
const vec2 EARTH_SUN = vec2(0.6, -0.8);
const float EARTH_SHELF_GREY = 0.4;
// A path under snow (path_dust): the trodden track's packed snow, the ground's snow times these
// (linear). Warmer and grayer, not bluer (card painter-winter-path, owner: a bluer, darker track
// matched the snow's own cast shadows, the same hue, and read as more shade): lit a warm gray-beige
// (on screen the lit snow (224,242,251) -> about (202,190,168); 0.84 0.64 0.50 gave (219,206,188),
// a pale sand that hardly read), shade a warm gray under the blue shadow, so in shade it stays
// warm against the blue around it. Then the glimpse noise's level above which its earth shows.
const vec3 TRACK_LIT = vec3(0.70, 0.53, 0.39);
const vec3 TRACK_SHD = vec3(1.08, 0.74, 0.44);
const float EARTH_AT = 0.69;
// The strata bands' height (m) on a cliff face.
const float STRATA_H = 0.6;
// The rock's planes (card look-cliffs; owner, board item 52: "A: painted planes in the rock"): the
// plane cells (m: across, up, across), so a face of a few meters holds a few planes, none a third
// of a wall (round 2's 3.8 x 3.4 m cells merged into one flat mass on the gorge); the most a cell's
// plane yaws off the face and tips up off it (radians: 35 and 15 degrees); the brush warp of the
// cells' borders, a slow one that bends them and a quicker one that breaks them (m: soft noise,
// not square chips, which read as digital stair-steps); and the reach (m) of the wall-scale read:
// the field's taps this far either side, so a terraced riser is one wall, not a band per step.
const vec3 FACET_CELL = vec3(3.0, 2.4, 3.0);
const float FACET_YAW = 0.61;
const float FACET_TIP = 0.26;
const float FACET_WARP = 0.5;
const float FACET_WARP2 = 0.2;
const float WALL_R = 0.8;
// How far out along its normal steep rock reads the sun's shadow (m; fragment(), card look-grazing):
// enough to step off the false self-shadow a grazed flute draws (0.03 left a lit line), little
// enough that a canopy's shadow still runs down the wall (0.3, the caster's push_m, slid it off).
const float ROCK_LOOKUP_M = 0.06;
// How much more a plane faces the sun than its face (N.L) for its lit value to step up; how far it
// turns round the vertical from the sun's side (the change in its heading's cosine to the sun's)
// for its half tone; and how far toward it for a shade plane's rose under a low sun.
const float PLANE_STEP = 0.06;
const float PLANE_HALF_AT = 0.1;
const float PLANE_ROSE_AT = 0.05;
// The planes' color, multipliers on the rock's lit color: a lit plane between ochre and cream, a
// plane turned toward the sun a step brighter. One turned from it is a half tone, a warm, deeper
// sienna of its own color (PLANE_HALF), its value HALF_VARY lighter or darker per plane so two
// turned neighbors never merge into one flat mass (round 2's one value made a third of a gorge
// wall one cell). The owner chose these colors (board item 55, 2026-11-30: "Round 2's colors with
// round 3's soft edges"): round 1 mixed the ochre toward the violet, a gray-mauve ("weird dark
// blotches", "dark facets with the outlines"), and round 3 tilted the half tone toward a lilac. A
// plane turned from the sun is the shade's violet-blue; in shade a rose for a plane turned toward a
// low sun, the warm bounce at a face's foot (cut at a low sun, where it was a salmon stripe along
// the foot); then the scree's warm pale gravel.
const vec3 PLANE_OCHRE = vec3(1.16, 0.96, 0.72);
const vec3 PLANE_CREAM = vec3(1.22, 1.12, 0.92);
const vec3 PLANE_BRIGHT = vec3(1.14, 1.1, 1.0);
const vec3 PLANE_HALF = vec3(0.82, 0.70, 0.62);
const float HALF_VARY = 0.15;
const vec3 PLANE_VIOLET = vec3(0.90, 0.90, 1.22);
const vec3 FOOT_BOUNCE = vec3(1.30, 1.06, 0.80);
const vec3 SHADE_ROSE = vec3(1.28, 1.04, 0.9);
const float SCREE_LIFT = 1.06;
// The earth bank (card look-banks; owner's study P5): the cut and the fill a graded path made paint
// as warm earth with grass tongues hanging from the lip, not as rock. Where a path moved the ground
// is data (bank_map, PainterBankMap: the path's grade, read past a half); BANK_W: the field's raw
// steep share at and past which a face stays rock even there (a cliff beside a path; the cut banks
// measured 0.3 to 0.5); BANK_WARP: the share of the brush's wobble a bank's edges take; BANK_P: the
// height period (m) of the fall-line read (fragment()); BANK_TILT: the gradient of the one plane a
// bank is lit as (the field's read rounds a bank a meter or two tall into a tube, lit along its top
// and shaded below: round 2's upper bank read as a log lying on the grass). The color: the earth
// role's lit a little quieter (BANK_QUIET), its shade the lit hue at the shade's value half way
// (BANK_KEEP) and turned red-violet (BANK_TINT) by day, so the shade is warm and colored, never a
// gray; at dusk (bank_warm 0) the rock's mauve shade, the lit BANK_DUSK of the way to its gray. The
// tongues:
// their noise's frequency (1/m), the noise level they start at (only its peaks, so they come singly
// with clean lip between), their longest reach down the bank (m) and what every reach is cut short
// by (so a tongue starts from nothing, and a barely risen peak draws none: it was a lone speck). BANK_BAND (m): how far down the fall line from the lip the dark
// band under it reaches, and BANK_LIP that band; BANK_FOOT_Z: the concavity (1/m) of the foot, and
// BANK_FOOT its cooler step.
const float BANK_W = 0.65;
const float BANK_P = 4.0;
const float BANK_TILT = 0.9;
const float BANK_QUIET = 0.08;
const float BANK_KEEP = 0.5;
const vec3 BANK_TINT = vec3(1.03, 0.9, 1.08);
const float BANK_DUSK = 0.3;
const float TONGUE_FREQ = 1.6;
const float TONGUE_AT = 0.55;
const float TONGUE_LEN = 0.9;
const float TONGUE_MIN = 0.12;
// Half the thinnest bank (m, down its fall line) drawn as earth (fragment()).
const float BANK_THIN = 0.4;
// The role under which a tap up or down a bank's fall line counts as grass (the tongues, the thin
// bank): under the bank's own edge (0.3), so a face whose role hovers a little past 0.3 is not cut
// through by its own wander (polish).
const float BANK_GRASS = 0.22;
// The band under the lip: its mean reach down the fall line (m), stretched 0.2 to 2 times along the
// lip by a fall-line noise and broken at a bristle's scale (BANK_BAND_N, m), and its color.
const float BANK_BAND = 0.15;
const float BANK_BAND_N = 0.06;
const vec3 BANK_LIP = vec3(0.8, 0.72, 0.79);
const float BANK_FOOT_Z = 0.45;
const vec3 BANK_FOOT = vec3(0.86, 0.88, 0.96);
const float BANK_WARP = 0.3;
// The terminator (light()): ground facing the sun under this share of what level ground does is
// shade by its form.
const float TURN_REL = 0.1;
// And ground within about four degrees of edge-on to the sun (N.L under this) is shade whatever
// the sun's height: there the shadow map cannot be trusted (the pushed back-face caster and the
// soft filter stipple it). At a low sun this is the larger of the two (0.4 of level ground's light
// at elevation 10); at midday TURN_REL is, so only ground turned from the sun is shade (card
// painter-ground-rocks: at 0.4 for every hour a bank the midday sun reaches was a shade mass).
const float TURN_NL = 0.07;
// The form's light by its aspect (card look-relief): a landform's side that faces the sun steps up
// and warmer, its side turned away falls toward its shade color, as two broad masses. The normal is
// the LANDFORM's (GroundFormMap, one fetch: the slope of the heights low-passed to about 4 m texels
// and to about 12 m, read a texel either side), where a hollow a bush wide or a bank's edge is not
// seen: RELIEF_FINE of the fine slope (a bank, a riser) and the rest the coarse one, so a whole hill's
// side is one plane. The shading field's own gradient averaged over taps a few meters away (the
// card's direction A, and the first relief, terraform-p3-shore-and-rock part b) drew a ghost of every
// small steep feature at each tap's offset: the dark ovals on a sand flat, the bands beside a gorge
// rim and the dusk wedge. On a face steeper than about RELIEF_STEEP (1 - N.y: a riser, a gorge wall)
// the pixel's own normal takes over where the landform falls the same way, graded over RELIEF_OWN_W
// of slope so the turn onto the face is soft; a hollow the landform does not see keeps the
// landform's. The aspect is the normal's horizontal part along the sun's bearing (the sine of the
// slope where it faces the sun), graded from RELIEF_T0 to RELIEF_T1. By bearing, not by N.L against
// level ground's: under a high sun every steep face has less light than level ground, so both walls
// of a gorge went to the half-tone. Wobbled by the brush (RELIEF_EDGE): broad light, not a cut-out.
// Round 2 (the critic's round 1: too timid on grass, gone at dusk, a gray cut-out shade): the lit
// side's step is carried in HUE (RELIEF_WARM, orange-gold RELIEF_WARM_LOW at a low sun) with its
// value lift pinned (RELIEF_LIFT: a lit hill glows rather than washes out); the turned side's
// color goes RELIEF_HUE of the way to the shade's own, cooled toward blue-violet (RELIEF_COOL), its
// chroma raised by RELIEF_SAT (a plain mix of the two grayed a tan rock to dusty mauve; the shade's
// whole hue lifted turned a grass slope cyan), at a value RELIEF_HALF of the way from the lit one;
// and the strength grows as the sun drops (low: 0 above about 50 degrees, 1 under about 15), where
// the form also shows inside the shade: a steep face turned well away goes lavender (RELIEF_LAV,
// from RELIEF_DEEP in the aspect; RELIEF_DEEP_FLAT of it on gentle ground, where a lavender grass
// read gray), one nearer side-on to the sun keeps a warm rose glow (RELIEF_GLOW), so a gorge wall
// in a dusk shade keeps its planes.
// Round 3 (the critic's round 2: too weak on grass and banks at home zoom, the dusk gorge one sheet):
// on ground that is not rock (1 - f_rock: grass, a grassy bank, a shore) the steps grow by
// RELIEF_GAIN near to RELIEF_GAIN_FAR at home zoom (the orthographic view's height from RELIEF_FAR_H.x
// to .y meters), by RELIEF_GAIN_LOW of that at a low sun (the dusk gold shoulder stays one shape): the
// lit side's hue and lift, and the turned side's step to a cooler, bluer green (RELIEF_COOL_GREEN)
// RELIEF_HALF_GREEN of the way down, so a hill side is a golden-green plane against a blue-green one.
// The gain holds only where the ground's own normal falls as the landform's does (RELIEF_AGREE, the
// share of the landform's slope the field shows along it): the low pass of a river or a pond reaches
// the flat grass beside it, where the gain drew soft dark smudges (the first look round). Where the
// fine landform is steeper than the coarse (a bank of a meter or two) the fine weighs up to
// RELIEF_FINE_BANK. Inside the shade a steep face is one of three firm planes by how far it turns
// (RELIEF_PLANE, edges RELIEF_PLANE_W in the aspect): a rose glow side-on to a low sun, the deep tone,
// and that a step darker (RELIEF_LAV_V), so a dusk wall that is all turned from the sun still shows
// its facets (a graded value read as one sheet); under a high sun the deep tone on rock is a burnt
// sienna (RELIEF_SIENNA: a lilac noon shade read as another, dusty material) and on gentle ground a
// deep teal-green (RELIEF_TEAL) at all hours. The dusk lift on rock is held to an amber-gold
// (RELIEF_WARM_AMBER: the orange read as a filter on a sand face).
// Card look-relief-polish (artifacts only): gentle ground takes the turned side's steps only where its
// own slope follows the landform's (RELIEF_FOLLOW, the share along the landform's fall; the lit step is
// never gated); bare ground (rock, or red over green in its lit color, RELIEF_BARE) takes rock's
// family (the sienna noon half-tone, no teal at noon, and on a crest the amber dusk lift); in the sun
// the relief takes the place of the cliff's lit lip.
const float RELIEF_FINE = 0.5;
const float RELIEF_FINE_BANK = 0.75;
const float RELIEF_T0 = 0.01;
const float RELIEF_T1 = 0.06;
const vec2 RELIEF_FAR_H = vec2(9.5, 13.5);
const float RELIEF_GAIN = 0.4;
const float RELIEF_GAIN_FAR = 1.0;
const float RELIEF_GAIN_LOW = 0.35;
const vec2 RELIEF_AGREE = vec2(0.25, 0.7);
const vec3 RELIEF_COOL_GREEN = vec3(0.9, 0.98, 1.16);
const float RELIEF_HALF_GREEN = 0.72;
const vec3 RELIEF_WARM_AMBER = vec3(1.16, 1.05, 0.7);
const vec2 RELIEF_PLANE = vec2(0.37, 0.61);
const float RELIEF_PLANE_W = 0.03;
const vec3 RELIEF_SIENNA = vec3(1.12, 0.92, 0.8);
const vec3 RELIEF_TEAL = vec3(0.86, 1.0, 1.1);
// How far an enclosed floor's own hue moves to the room's shade hue under the light pools (its
// value kept), so its shade and middle steps keep the room's indigo.
const float ROOM_FLOOR_OWN_SHADE = 0.7;
const float RELIEF_EDGE = 0.03;
const float RELIEF_STEEP = 0.1;
const float RELIEF_OWN_W = 0.2;
const vec2 RELIEF_LOW_Y = vec2(0.26, 0.77);
const vec3 RELIEF_WARM = vec3(1.22, 1.06, 0.72);
const vec3 RELIEF_WARM_LOW = vec3(1.3, 1.0, 0.66);
const float RELIEF_LIFT = 0.1;
const float RELIEF_LIFT_LOW = 0.16;
const vec3 RELIEF_COOL = vec3(0.96, 0.97, 1.08);
const float RELIEF_HUE = 0.55;
const float RELIEF_SAT = 1.3;
const float RELIEF_HALF = 0.5;
const float RELIEF_HALF_LOW = 0.6;
const vec2 RELIEF_DEEP = vec2(0.15, 0.3);
const float RELIEF_DEEP_NOON = 0.6;
const float RELIEF_DEEP_FLAT = 0.45;
const vec3 RELIEF_LAV = vec3(0.95, 0.88, 1.22);
const vec2 RELIEF_LAV_V = vec2(0.92, 0.66);
const vec3 RELIEF_GLOW = vec3(1.2, 1.03, 0.9);
const vec2 RELIEF_FOLLOW = vec2(0.1, 0.45);
const vec2 RELIEF_BARE = vec2(0.02, 0.12);
// The shore's steps (the bold probe): a washed band where the wet line is past SHORE_WASH_AT (about
// 0.7 m from the water; the wet band darkens the strip nearest the water after it), and the rest in
// broad lobes (SHORE_LOBE_FREQ, 1/m) of bleached and of golden sand. Only on the water's own shore
// (the dressing's shore channel, which ends where the bank rises), fading out on a slope steeper
// than SHORE_STEEP. The golden lobe lifts red over blue, never darkens: at 0.86 / 0.8 / 0.7 it read
// as gray-brown dirt on the flats (round 4's critic).
const float SHORE_WASH_AT = 0.02;
const vec3 SHORE_WASH = vec3(1.18, 1.15, 1.08);
const vec3 SHORE_BLEACH = vec3(1.08, 1.06, 1.0);
const vec3 SHORE_WARM = vec3(1.03, 0.97, 0.86);
const float SHORE_LOBE_FREQ = 0.4;
const float SHORE_STEEP = 0.2;
// The slope (1 - n.y) over which a held stroke's wet band leaves a steep face (card river-sketch8).
const vec2 HELD_FACE_DRY = vec2(0.3, 0.45);
// A held Water stroke's give-way strength (live_water_hide.gdshaderinc; the dab variant includes it).
#ifndef PAINTER_DAB
global uniform vec4 live_water_b;
#endif
// Shade on up-facing ground: the raw steepness (the field's a) under which ground faces up, and
// what the sky does to its shade color (linear).
const float UP_STEEP = 0.3;
const vec3 SHADE_SKY = vec3(1.10, 1.18, 1.34);
// The field convexity (1/m) past which a rim takes its lit lip and a foot its dark one.
const float LIP_CURV = 0.55;
// The brush edge of every shape the ground's form makes (the rock role, the lip, the foot, the
// terminator): the field is read at the pixel's map point moved by a noise of this frequency
// (1/m: a wobble about half a meter long, a mark's width) and this reach (m, end to end; along the
// ground, so it shrinks on a face).
const float EDGE_FREQ = 1.9;
const float EDGE_REACH = 0.5;
// The wet band: the wet line's value that the band's edge sits at (low, so the band is wide), and
// what it does to a color (linear): darker and warm, one confident umber wet line on the land, and
// under the water itself (wet 1) only half as dark, so the bed under the water's glaze stays warm
// sand (card water-painted-body: a cool tint on tan earth read as a gray ring, and a dark bed
// muddied the shallows).
const float WET_EDGE = 0.3;
const vec3 WET_TINT_LAND = vec3(0.6, 0.52, 0.4);
const vec3 WET_TINT_BED = vec3(0.82, 0.74, 0.6);
uniform vec2 stroke_dir = vec2(1.0, 0.0);
#ifndef PAINTER_CLIP_ONLY
uniform sampler2DArray brushes : filter_linear_mipmap, repeat_disable;
uniform bool brushes_present = false;
#endif
// The skirt ring round the map: it melts into `foot_col` (the far ground) past the map's edge.
uniform bool skirt = false;
#ifndef PAINTER_CLIP_ONLY
uniform vec3 foot_col = vec3(0.4, 0.6, 0.4);
#endif
uniform vec2 half_extent = vec2(30.0);

uniform bool world_frame = false;
#ifndef PAINTER_CLIP_ONLY
uniform sampler2D zone_map : hint_default_black, filter_linear, repeat_disable;
uniform bool zone_present = false;
uniform float base_meadow = 1.0;
// A GLB map's own ground (card painter-glb-parity; PainterGlbMap): the map frame is the world's XZ
// (the mesh's UV is its texture's), and the zone is read from the mesh's baked albedo by its color
// (glb_zone): uv = glb_uv * xz + glb_uv_b, the planar mapping fitted from the mesh's vertices.
uniform bool glb_zone = false;
uniform sampler2D glb_albedo : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;
uniform vec4 glb_uv = vec4(1.0, 0.0, 0.0, 1.0);
uniform vec2 glb_uv_b = vec2(0.0);
uniform vec3 glb_tint = vec3(1.0);
// The texels per meter of the baked albedo (for the color read's mip level).
uniform float glb_texels_per_m = 8.0;
// The scorched ground's share (role 8, `char`: the scar a fire event leaves, the ash surface it
// stamps), present only when the document names one (PainterSurfaces.char_image). A different thing
// from role 6, `ash`, a burnt biome's own ground (zone2_map).
uniform sampler2D char_map : hint_default_black, filter_linear, repeat_disable;
uniform bool char_present = false;
// The biome zone map (card painter-coverage): r dry (savanna straw), g ash (burnt forest), b earth
// (badlands), roles 5, 6 and 7; absent for a map with none of those biomes.
uniform sampler2D zone2_map : hint_default_black, filter_linear, repeat_disable;
uniform bool zone2_present = false;
uniform sampler2DArray grid_zn : hint_default_black, filter_linear, repeat_disable;
uniform bool grid_zn_on = false;
uniform sampler2DArray grid_zc : hint_default_black, filter_linear, repeat_disable;
uniform bool grid_zc_on = false;
uniform sampler2DArray grid_z2 : hint_default_black, filter_linear, repeat_disable;
uniform bool grid_z2_on = false;
// The held bank's debug switch (card bank-lime; 0 in play): 1 drops the wet dressing's held term from
// the shore role (zone_shore reads the zone map alone), 3 paints that held term red over the ground,
// so a capture shows where the held sand lands against what the eye reads as sand.
uniform int debug_bank = 0;

// The shore's value steps (card terraform-p3-shore-and-rock, its bold probe): 1 paints the shore as
// a few values (a washed pale band by the water, then broad lobes of bleached and of warm sand), 0
// as the one tone of its role; between and past, a weaker or a stronger step (the look rounds' A/B).
// Round 3 judged 1 too timid to read at zoom 9 and 2 the warm lobes reading as dirt: 1.5.
uniform float shore_steps = 1.5;
#endif
// Shared across all live ground variants (including PAINTER_CLIP_ONLY) for wet-band dressing and
// live shadow-faded shallow bed caustics without adding any Metal varyings.
uniform sampler2D water_weights : hint_default_black, filter_linear, repeat_disable;
uniform bool water_present = false;
uniform sampler2DArray grid_wd : hint_default_black, filter_linear, repeat_disable;
uniform bool grid_wd_on = false;
#ifndef PAINTER_BAKE_OUT
global uniform bool water_quality_skip_fine_detail;
#endif
// Maps continuous document sample `s` (sample centers at integers, clamped to the document grid)
// into a GroundGrid document-rate Texture2DArray layer (GRID_DOC_TILE + 2 apron).
vec2 grid_doc_uv(vec2 s, ivec3 size, out int layer) {
	int tx = max(grid_tiles_x, 1);
	int ty = max(size.z / tx, 1);
	vec2 doc_max = max(vec2((grid_size - 1) / 2), vec2(0.0));
	vec2 cs = clamp(s, vec2(0.0), doc_max);
	ivec2 t = clamp(ivec2(floor(cs / float(GRID_DOC_TILE))), ivec2(0), ivec2(tx - 1, ty - 1));
	vec2 local = cs - vec2(t) * float(GRID_DOC_TILE) + 1.0;
	layer = clamp(t.y * tx + t.x, 0, max(size.z - 1, 0));
	return (local + 0.5) / vec2(size.xy);
}
// The wet dressing at document sample `s` (continuous, sample centers at integers) from grid_wd.
vec4 grid_wd_at(vec2 s) {
	int layer;
	vec2 uv = grid_doc_uv(s, textureSize(grid_wd, 0), layer);
	return textureLod(grid_wd, vec3(uv, float(layer)), 0.0);
}
#ifndef PAINTER_CLIP_ONLY
vec4 grid_zn_at(vec2 s) {
	int layer;
	vec2 uv = grid_doc_uv(s, textureSize(grid_zn, 0), layer);
	return textureLod(grid_zn, vec3(uv, float(layer)), 0.0);
}
float grid_zc_at(vec2 s) {
	int layer;
	vec2 uv = grid_doc_uv(s, textureSize(grid_zc, 0), layer);
	return textureLod(grid_zc, vec3(uv, float(layer)), 0.0).r;
}
vec3 grid_z2_at(vec2 s) {
	int layer;
	vec2 uv = grid_doc_uv(s, textureSize(grid_z2, 0), layer);
	return textureLod(grid_z2, vec3(uv, float(layer)), 0.0).rgb;
}
#endif
// The form's light by its aspect (card look-relief; light()): 1 on, 0 off, and the steps' strength
// between and past. On by default since look-relief read it from the landform map (form_map) in
// place of averaged field taps, whose ghosts were the dark ovals, the bands and the dusk wedge.
uniform float relief_on = 1.0;
// Authoring-only zero-CPU live contour & slope overlay (0 off, 1 contours, 2 slope tint, 3 both).
// Always 0 in Playing mode, reset on teardown, excluded from PAINTER_BAKE_OUT, 0 new varyings.
uniform int contour_overlay_mode = 0;
uniform float contour_step_m = 1.5;
// The share of the lit step's warm hue that a sun-facing slope of grass takes under a high sun (card
// bank-lime). The full warm multiply (RELIEF_WARM: red up, blue down) swung the lime meadow's hue
// toward lemon on every sunlit bank (OKLab h 119 to 107, chroma up); a share of it keeps the grass's
// own hue and lifts its value. Bare ground and a low sun keep the whole warm, the plateau's golden
// dusk. 1 is the look before the card: for A/B looks, never set by the game.
uniform float relief_warm_green = 0.25;
// The landform map (GroundFormMap, bound by PainterGroundField beside the shading field): the slope
// of the heights low-passed to about 4 m texels (rg) and to about 12 m (ba), over the same square of
// the map as shade_map. Absent for a GLB map's ground, which then keeps no aspect light.
uniform sampler2D form_map : hint_default_black, filter_linear, repeat_disable;
uniform bool form_present = false;
uniform vec2 layer_grid_origin = vec2(0.0);
uniform vec2 layer_grid_step = vec2(0.25);

// The share of the wet dressing drawn at map point `xz`: 1, except under a pouring fall's carve
// that its water has not reached (grid_reveal, card river-snapground), which stays dry.
float grid_wd_reveal(vec2 xz) {
	if (!gr_on) {
		return 1.0;
	}
	vec2 cv = grid_carve(xz);
	ivec2 g = ivec2(round((xz - grid_origin) / grid_step));
	return grid_reveal(xz, cv.x > -1.0e8 ? cv.x : grid_h(g));
}
// The shading field (GroundShadeField, on the zone map's grid): the authored terrain is lit from
// it, not from the mesh's normal (card painter-ground-robust). The skirt reads the same texture
// (card painter-terrain-edge): past the map's edge the read clamps to the border's texel, which is
// the form the skirt's mesh carries outward, and skirt_keep() fades it as the mesh falls to the
// floor, so a form's shade does not know where the map ends. Absent for a GLB map's ground, which
// keeps the mesh's normal.
uniform sampler2D shade_map : hint_default_black, filter_linear, repeat_disable;
uniform sampler2D shade_pre : hint_default_black, filter_linear, repeat_disable;
uniform sampler2DArray grid_shd : hint_default_black, filter_linear, repeat_disable;
uniform bool grid_shd_on = false;
uniform bool shade_present = false;
// Where a graded path moved the ground (PainterBankMap, on the zone map's grid): read only by ground
// that would be rock, which is earth where it reads past a half (the earth bank, fragment()). Absent
// on a map with no graded path. bank_warm: the banks' warm color by the sun's height, 1 by day and 0
// at dusk (PainterBankMap.warmth()).
uniform sampler2D bank_map : hint_default_black, filter_linear, repeat_disable;
uniform bool bank_present = false;
uniform float bank_warm = 1.0;
// The distance (m) over which the skirt's mesh eases the border's heights down to the map floor
// (AuthoredTerrain.SKIRT_FADE_M, TerrainMeshBuilder.skirt_height).
uniform float skirt_fall = 24.0;
// Meters past the map's edge within which the border's form is still drawn on the skirt
// (fragment(): a form ends as a painter would end it, not where the mesh's fall does).
const float SKIRT_END_M = 3.5;
// The frequency (1/m, along the border) of the noise that distance varies by, 0.6 to 1.4 times.
const float SKIRT_END_FREQ = 0.9;
// Meters along the border within which a steep face counts as the border's form for the cast
// shadow's end (fragment()).
const float SKIRT_NEAR_M = 0.8;

// Contact occlusion (PainterOcclusion): the footprint field (r a pool under crowns, bushes, rocks and
// houses, g a seam at their feet, b and a the height of a stone's foot: contact_at()), its origin
// and texel size, the pool's and seam's strength, the
// deeper shade's value (z) and soil share (w), its tint, and the tokens' feet discs (x, z, radius,
// foot y) with their strengths (x the seam's, y the pool's).
uniform sampler2D occ_map : hint_default_black, filter_linear, repeat_disable;
uniform bool occ_present = false;
uniform vec2 occ_origin = vec2(0.0);
uniform float occ_step = 0.5;
uniform vec4 occ_k = vec4(0.0, 0.0, 0.8, 0.3);
uniform vec4 occ_tint = vec4(0.9, 1.0, 0.96, 0.35);
#ifdef PAINTER_DAB
// A small stone's dab is a patch of the terrain's triangles drawn with this body under PAINTER_DAB
// (PainterSites, PainterDabs). Every vertex of a patch carries CUSTOM3 (x over 1: a dab; y what
// the value loses there; z unused; w its stone's slot in dab_lobes plus one).
// The stone's outline (PainterSites.outline: the center of its foot, the foot's mean radius, the
// stone's radius, then the cosine and sine parts of the radius's harmonics 1 to 3 round the
// center) is three RGBA32F texels of dab_lobes, DAB_ROW stones a row (PainterDabs.ROW), read
// where they are needed. (When the dabs were drawn with the ground's own shader, the ground paid
// for their code on every pixel: three flat vec4 varyings cost the torture map's wide view 0.05
// to 0.07 ms with no dab drawn, and the fragment's dab branch about 0.1 ms; card
// painter-terrain-dabs-cost.)
// dab_value() is the mark's value at a map point, positive inside: the stone's measured foot
// DAB_SLIVER wider, joined by a smooth union (no cusp where they meet) to the same foot DAB_CAST
// as wide moved DAB_SHOW stone radii (DAB_SHOW_LOW more under a level sun) away from the sun. So
// about a third of a stone shows on the shaded side and a sliver elsewhere, whatever the stone's
// size or the ground's slope (the PainterSites constants of the same names: keep each pair
// equal), and nothing is rebuilt when the sun turns. Inside, contact_at() gives the pixel the
// seam's tone and the pool's; outside it is the ground the patch covers.
// A patch is coplanar with the ground and is drawn at the ground's depth, moved toward the eye
// along the pixel's own ray: DAB_TIE_M to win the tie with the ground, and up to 2.5 times
// DAB_ORDER_M more by its value (one unit of DAB_BAND_M), so of two patches that overlap the depth
// test keeps the one with the higher value. Its pixels land where the ground's do: nothing that
// hugs the ground is hidden, and outside the mark a patch's pixel is the ground's.
const float DAB_SLIVER = 0.05;
const float DAB_SHOW = 0.6;
const float DAB_SHOW_LOW = 0.15;
const float DAB_CAST = 0.85;
const float DAB_ROUND = 0.3;
// The stone's radii one unit of the value is: the seam's noise moves the edge by 0.15 units.
const float DAB_EDGE = 0.3;
const float DAB_TIE_M = 0.0005;
const float DAB_ORDER_M = 0.001;
const float DAB_BAND_M = 0.3;
uniform highp sampler2D dab_lobes : filter_nearest, repeat_disable;
const int DAB_ROW = 256;
// A held Water stroke's water (live_dab_keep): the dab of a body the finished scatter drops goes with it.
#include "res://shaders/live_water_hide.gdshaderinc"
// A long body's outline (a log) carries half the line its foot is a strip round in its third
// texel's z and w: its foot is the distance from that line. A body wholly in shade has no mark of
// its own: the owner judged "Fine: the cast shadow grounds them" (card painter-terrain-contact; a
// contact line in shade, tried as a switch, drew nothing visible and went with card
// painter-terrain-dabcost).
// A dab's slot plus one, and what its value loses (the patch past a ledge).
varying flat float v_site;
varying float v_loss;
#endif
uniform vec4 tok[32];
uniform int tok_n = 0;
uniform vec2 tok_k = vec2(0.0);
// Under the light pools (PoolTokenShadows): each token's cast shadow (xy its length past the
// contact in map XZ meters, w its strength), its body (xy its x axis, zw its box's half extents),
// and how dark its contact shadow (x) and its cast shadow (y) are.
uniform vec4 tok_cast[32];
uniform vec4 tok_body[32];
uniform vec2 tok_pool = vec2(0.0);
// Spatial 2 m tile index grid for O(1) token shadow lookup (up to 255 tokens, PainterOcclusion):
// tok_grid RGBA8 stores up to 8 1-based token indices per tile across 2 adjacent texels (width
// 2 * gw, 0 = empty; texel 1 is fetched only when texel 0's 4th slot is occupied); tok_data is
// 3 x N RGBA32F (col 0 = tok, col 1 = tok_cast, col 2 = tok_body). Falls back to tok[32] when off.
uniform sampler2D tok_grid : hint_default_black, filter_nearest, repeat_disable;
uniform highp sampler2D tok_data : hint_default_black, filter_nearest, repeat_disable;
uniform vec2 tok_grid_origin = vec2(0.0);
uniform float tok_grid_inv_step = 0.5;
uniform bool tok_grid_present = false;
// Under the open sky, the strength of the soft cool mark a token's body sits on (the sheet's
// token-seat): a shadowless mood sets it, a mood with cast shadows leaves it 0.
uniform float tok_seat = 0.0;
// The seat's edge on the token's collision box (the box's own units: full to x, gone at y) and the
// ground's tone under it at full strength (a step darker, a little cooler).
const vec2 TOK_SEAT_EDGE = vec2(0.75, 1.5);
const vec3 TOK_SEAT_TONE = vec3(0.68, 0.72, 0.84);
// The sun (tt-sim's foliage_sun global: the direction toward it and its weight): the seam at a foot
// leans to the side the shadow falls (card painter-tree-ground).
global uniform vec4 foliage_sun;
// Live weather surface response (WeatherRenderer): x = rain_wetness, y = snow_dust,
// z = lightning_flash, w = reserved. 0 new Metal varyings and 0 pre-pass NORMAL/ROUGHNESS writes.
global uniform vec4 weather_surface;
#include "res://painter/shaders/room_ink.gdshaderinc"
// How far below the shade color the pool goes, and the seam's weight on sunlit ground (its full
// weight is in the shade).
const float SHADE_DEEP = 0.8;
const float SEAM_LIT = 0.6;
// Meters the seam's center moves away from the sun.
const float SEAM_LEAN_M = 0.3;
varying vec3 v_n;
varying float v_wy;
varying vec2 v_xz;
#ifndef PAINTER_CLIP_ONLY
varying float f_glb_lod;
#endif
// Packed contact + shadow-edge varyings (x pool, y core, z tok, w cut) and shade-edge + form
// varyings (x brush noise, y pstep, z rock, w cliff lip) to stay well under Metal's 31-varying
// limit even on the dab variant.
varying vec4 f_occ;
varying vec3 f_lit;
varying vec3 f_shd;
varying vec4 f_edge;
varying vec3 f_n;
// The form for light()'s aspect: xy the landform's gradient, z how far a steep face takes its own
// normal over it (0 in a small hollow).
varying vec3 f_form;

// The village fields' soil and crop rows (PainterFields).
#ifndef PAINTER_CLIP_ONLY
#include "res://painter/shaders/painter_field.gdshaderinc"
#endif

// The painted ground fire (V2 compact RG8 fire_state: R = active fire intensity, G = char
// progression from dried straw -> glowing coal crust -> cooling ash -> blackened char).
// Zero new Metal varyings: procedural coal plates and glowing fissures use existing p_noise().
const vec3 BURN_STRAW = vec3(0.5, 0.38, 0.14);
const vec3 BURN_SHADE = vec3(0.62, 0.6, 0.68);
const float BURN_CHAR_REF = 0.25;
const float BURN_CHAR_FLOOR = 0.12;
const vec3 BURN_CHAR_TINT = vec3(1.0, 0.85, 0.75);
const vec3 BURN_COAL_DARK = vec3(0.032, 0.022, 0.017);
const vec3 BURN_COAL_WARM = vec3(0.095, 0.056, 0.034);
const vec3 BURN_ASH_TONE = vec3(0.24, 0.225, 0.215);
const vec3 BURN_BLACKENED = vec3(0.018, 0.014, 0.013);
// Stepped gouache ember ramp (linear emission): deep crimson fringe, molten orange crust, and hot
// gold-amber only inside glowing fissures between dark charred coal plates.
const vec3 BURN_POOL_OUTER = vec3(0.32, 0.038, 0.008);
const vec3 BURN_POOL_MID = vec3(0.68, 0.155, 0.016);
const vec3 BURN_POOL_HEART = vec3(0.95, 0.36, 0.038);

// The persistent & event fire at map point `xz`, reading the compact RG8 fire_state texture
// (`fire_sim_map`: R = active fire intensity, G = char progression) with world-space p_noise()
// breakup: ragged scorch edge, dried straw -> coal crust -> ash -> blackened char, and pulsing
// glowing fissures between dark coal-plate islands (never solid flat orange blobs). One fetch
// where nothing burns.
vec3 burn_ground(vec2 xz, vec3 p, float clock, inout vec3 lit, inout vec3 shd) {
	vec2 st = (xz - fire_sim_rect.xy) / fire_sim_rect.zw;
	if (st.x < 0.0 || st.y < 0.0 || st.x > 1.0 || st.y > 1.0) {
		return vec3(0.0);
	}
	vec2 fs = texture(fire_sim_map, st).rg;
	float fire_i = fs.r;
	float char_p = fs.g;
	if (fire_i <= 0.004 && char_p <= 0.004) {
		return vec3(0.0);
	}
	float edge_n = p_noise(p * 0.65 + vec3(13.7, 0.0, 29.3));
	float brush = p_noise(p * 2.1 + 31.0);
	float coal_n = p_noise(p * 3.4 + vec3(7.1, 0.0, 53.9));
	float crack_n = p_noise(p * 5.8 + vec3(41.2, 0.0, 17.5));
	float ragged = clamp(char_p + (edge_n - 0.5) * 0.14 + (brush - 0.5) * 0.08, 0.0, 1.0);

	// Stage 1 (0.02..0.28): ragged dried straw & scorched perimeter.
	float dry = smoothstep(0.02, 0.18, ragged) * (1.0 - smoothstep(0.24, 0.36, ragged));
	float scorch = smoothstep(0.10, 0.30, ragged) * (1.0 - smoothstep(0.32, 0.44, ragged));
	float lit_l = dot(lit, vec3(0.3, 0.59, 0.11));
	float k = clamp(lit_l / 0.25, 0.6, 1.2);
	lit = mix(lit, BURN_STRAW * k, dry * 0.72);
	shd = mix(shd, BURN_STRAW * k * 0.45, dry * 0.72);
	lit *= mix(vec3(1.0), vec3(0.55, 0.4, 0.28), scorch);
	shd *= mix(vec3(1.0), vec3(0.55, 0.4, 0.28), scorch);

	// Stages 2..4 (0.24..1.0): glowing coal crust -> ash-flecked char -> blackened deadwood char.
	float burnt = smoothstep(0.22, 0.36, ragged);
	if (burnt > 0.002) {
		float keep = clamp(lit_l / BURN_CHAR_REF, BURN_CHAR_FLOOR, 1.0);
		float band_n = floor((coal_n * 0.65 + brush * 0.35) * 5.0 + 0.5) / 5.0;
		vec3 coal_col = mix(BURN_COAL_DARK, BURN_COAL_WARM, band_n);
		// Ash blotches peak in stage 3 (0.62..0.86) and linger lightly in blackened hollows.
		float ash_stage = smoothstep(0.56, 0.76, char_p) * (1.0 - 0.55 * smoothstep(0.84, 0.98, char_p));
		float ash_patch = smoothstep(0.42, 0.68, edge_n * 0.6 + brush * 0.4);
		vec3 char_col = mix(coal_col, BURN_ASH_TONE, ash_stage * ash_patch * 0.75);
		float black_stage = smoothstep(0.82, 0.98, char_p);
		char_col = mix(char_col, BURN_BLACKENED, black_stage * (0.65 + 0.35 * (1.0 - ash_patch)));
		vec3 char_lit = char_col * BURN_CHAR_TINT * keep;
		lit = mix(lit, char_lit, burnt);
		shd = mix(shd, char_lit * BURN_SHADE, burnt);
	}

	if (fire_i <= 0.015) {
		return vec3(0.0);
	}
	// Dark charred coal-plate islands with pulsing glowing fissures between plates so dense Blaze
	// beds retain rich gouache contrast instead of washing out to flat solid orange.
	float plate = smoothstep(0.44, 0.68, coal_n);
	float fissure = 1.0 - smoothstep(0.025, 0.145, abs(crack_n - 0.5));
	float breathe = 0.84 + 0.16 * sin(clock * FIRE_BREATHE + edge_n * 9.5 + coal_n * 4.5);
	float rain_damp = 1.0 - clamp(weather_surface.x, 0.0, 1.0) * 0.5;
	float sway = clamp(fire_i + (brush - 0.5) * 0.16, 0.0, 1.0);
	float glow_k = clamp(
		sway * mix(1.0, 0.32, plate) + sway * fissure * 0.68,
		0.0,
		1.0
	);
	float mass = smoothstep(0.06, 0.24, sway) * max(burnt, smoothstep(0.12, 0.35, fire_i));
	vec3 pool = mix(BURN_POOL_OUTER, BURN_POOL_MID, smoothstep(0.12, 0.58, glow_k));
	pool = mix(pool, BURN_POOL_HEART, smoothstep(0.55, 0.94, glow_k));
	return pool * mass * breathe * rain_damp;
}

#ifndef PAINTER_CLIP_ONLY
// The zone of a baked ground color `c` (LINEAR): soft shares of the roles, so the shader's brush
// noise bites at their edges as it does on the authored zone map: r meadow (green, and snow or pale
// stone), g path (warm earth), b rock (gray), a shore (blue); a dark ground is none of them (the
// forest floor).
vec4 glb_classify(vec3 c) {
	float mx = max(c.r, max(c.g, c.b));
	float mn = min(c.r, min(c.g, c.b));
	float sat = (mx - mn) / max(mx, 0.0001);
	float colored = smoothstep(0.08, 0.2, sat);
	float green = colored * smoothstep(0.85, 1.05, c.g / max(c.r, 0.0001)) * smoothstep(1.05, 1.3, c.g / max(c.b, 0.0001));
	float blue = colored * smoothstep(1.0, 1.25, c.b / max(c.g, 0.0001)) * step(c.r, c.b);
	float warm = colored * (1.0 - green) * (1.0 - blue) * smoothstep(0.1, 0.2, mx);
	float pale = (1.0 - colored) * smoothstep(0.5, 0.7, mx);
	float gray = (1.0 - colored) * (1.0 - smoothstep(0.5, 0.7, mx)) * smoothstep(0.03, 0.08, mx);
	return vec4(max(green, pale), warm, gray, blue);
}

// The zone map at a map-frame point (texel i's middle lies at origin + i * step).
vec4 zone(vec2 xz) {
	if (glb_zone) {
		return glb_classify(textureLod(glb_albedo, mat2(glb_uv.xy, glb_uv.zw) * xz + glb_uv_b, f_glb_lod).rgb * glb_tint);
	}
	if (grid_zn_on) {
		return grid_zn_at((xz - layer_grid_origin) / layer_grid_step);
	}
	if (!zone_present) {
		return vec4(base_meadow, 0.0, 0.0, 0.0);
	}
	vec2 size = vec2(textureSize(zone_map, 0));
	return textureLod(zone_map, ((xz - layer_grid_origin) / layer_grid_step + 0.5) / size, 0.0);
}

// The shore role's share at map-frame point `xz`, `zone_a` the zone map's (its shore channel). While
// the ground reads the derive's wet dressing tiles (grid_wd_on: a live Water stroke and after it),
// at least the dressing's own bed and shore there, as the zone map takes them
// (GroundZoneMaps.zone_region: max of R and G), so a held stroke's sand lands with its bed instead
// of when the zone map is rebuilt after the release (W2b). Blurred as the zone map is (card
// water-ring): the mean of four taps at (+-0.816, +-0.816) samples, the 3 x 3 box's variance, so the
// held sand's edge is the finished one's and the rebuild moves none (GroundGrid.held_shore, its CPU
// twin). The tone terms (wd.g, wd.a) and the plants' live_wet_tex stay unblurred.
float zone_shore(vec2 xz, float zone_a) {
	if (!grid_wd_on || debug_bank == 1) {
		return zone_a;
	}
	vec2 s = (xz - layer_grid_origin) / layer_grid_step;
	float b = 0.0;
	for (int k = 0; k < 4; k++) {
		vec4 wd = grid_wd_at(s + vec2(float(k & 1), float(k >> 1)) * 1.632 - 0.816);
		b += max(wd.r, wd.g);
	}
	return max(zone_a, b * 0.25 * grid_wd_reveal(xz));
}
#endif

// The shading field at a map-frame point (GroundShadeField or tiled GroundGrid grid_shd): xy the
// gradient of the band-limited heights, z the convexity, w the nearest steep face. One bilinear
// fetch: the field is band-limited when it is baked, so its contours carry no texel kink.
// Card river-snap3: while a snapped fall pours (gr_on), the ground its reveal has not reached is lit
// from shade_pre, the field before the carve (PainterGroundField._on_pour), so no rim or notch of
// the carve shows in the light ahead of the water.
vec4 shade_field(vec2 xz) {
	vec2 s = (xz - layer_grid_origin) / layer_grid_step;
	vec4 v;
	if (grid_shd_on) {
		int layer;
		vec2 guv = grid_doc_uv(s, textureSize(grid_shd, 0), layer);
		v = textureLod(grid_shd, vec3(guv, float(layer)), 0.0);
	} else {
		vec2 size = vec2(textureSize(shade_map, 0));
		v = textureLod(shade_map, (s + 0.5) / size, 0.0);
	}
	if (gr_on) {
		vec2 psize = vec2(textureSize(shade_pre, 0));
		v = mix(textureLod(shade_pre, (s + 0.5) / psize, 0.0), v, grid_wd_reveal(xz));
	}
	return v;
}

// The landform's slope at a map-frame point (GroundFormMap: rg the fine landform's dh/dx and dh/dz,
// ba the coarse one's, over the same square of the map as the shading field).
vec4 form_at(vec2 xz) {
	vec2 size = grid_shd_on ? vec2((grid_size - 1) / 2 + 1) : vec2(textureSize(shade_map, 0));
	return textureLod(form_map, ((xz - layer_grid_origin) / layer_grid_step + 0.5) / size, 0.0);
}

// Where a graded path moved the ground at a map-frame point (bank_map, the zone map's grid): 1 over
// the path's grade, 0 past it.
float bank_at(vec2 xz) {
	vec2 size = vec2(textureSize(bank_map, 0));
	return textureLod(bank_map, ((xz - layer_grid_origin) / layer_grid_step + 0.5) / size, 0.0).r;
}

float lum(vec3 c) {
	return dot(c, vec3(0.3, 0.59, 0.11));
}

#ifdef PAINTER_CLIPMAP
vec4 pclip_tex_a(int l, vec2 uv, vec2 gx, vec2 gy) {
	if (l == 0) {
		return textureGrad(clip_a0, uv, gx, gy);
	} else if (l == 1) {
		return textureGrad(clip_a1, uv, gx, gy);
	} else if (l == 2) {
		return textureGrad(clip_a2, uv, gx, gy);
	} else if (l == 3) {
		return textureGrad(clip_a3, uv, gx, gy);
	} else if (l == 4) {
		return textureGrad(clip_a4, uv, gx, gy);
	} else if (l == 5) {
		return textureGrad(clip_a5, uv, gx, gy);
	}
	return textureGrad(clip_a6, uv, gx, gy);
}

vec4 pclip_tex_b(int l, vec2 uv, vec2 gx, vec2 gy) {
	if (l == 0) {
		return textureGrad(clip_b0, uv, gx, gy);
	} else if (l == 1) {
		return textureGrad(clip_b1, uv, gx, gy);
	} else if (l == 2) {
		return textureGrad(clip_b2, uv, gx, gy);
	} else if (l == 3) {
		return textureGrad(clip_b3, uv, gx, gy);
	} else if (l == 4) {
		return textureGrad(clip_b4, uv, gx, gy);
	} else if (l == 5) {
		return textureGrad(clip_b5, uv, gx, gy);
	}
	return textureGrad(clip_b6, uv, gx, gy);
}

vec3 pclip_to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

float pclip_fetch(vec2 xz, vec2 dx, vec2 dy, float slope_cos, out vec4 a, out vec4 b) {
	a = vec4(0.0);
	b = vec4(0.0);
#ifndef PAINTER_CLIP_ONLY
	if (slope_cos < clip_steep_cos) {
		return 0.0;
	}
	if (all(greaterThanEqual(xz, clip_hole.xy)) && all(lessThanEqual(xz, clip_hole.zw))) {
		return 0.0;
	}
#endif
	float fp = min(length(dx), length(dy));
#ifndef PAINTER_CLIP_ONLY
	if (fp * clip_d0 < clip_near) {
		return 0.0;
	}
#endif
	float lod = max(log2(max(fp, 1e-5) * clip_d0) + clip_lod_bias, 0.0);
	int first = min(int(floor(lod)), clip_top);
	float up = first < clip_top ? smoothstep(clip_blend_from, 1.0, lod - float(first)) : 0.0;
#ifdef PAINTER_CLIP_ONLY
	float far_keep = 1.0;
	int last = clip_top;
#else
	float far_keep = 1.0 - smoothstep(0.35, 0.9, lod - float(clip_top));
	int last = min(clip_top, first + 1);
#endif
	float rem = 1.0;
	for (int l = first; l <= last; l++) {
		vec4 valid = clip_valid[l];
		vec4 info = clip_info[l];
		vec2 inside = min(xz - valid.xy, valid.zw - xz) - info.z;
		float c = clamp(min(inside.x, inside.y) / max(info.y, 1e-4), 0.0, 1.0);
		if (l == clip_top) {
			c *= far_keep;
		}
		if (l == first) {
			c *= 1.0 - up;
		}
		float w = rem * c;
		if (w > 0.0) {
			vec2 uv = xz * info.x;
			a += w * pclip_tex_a(l, uv, dx * info.x, dy * info.x);
			b += w * pclip_tex_b(l, uv, dx * info.x, dy * info.x);
			rem -= w;
		}
		if (rem < 0.01) {
			break;
		}
	}
	if (rem > 0.01 && last < clip_top) {
		vec4 valid = clip_valid[clip_top];
		vec4 info = clip_info[clip_top];
		vec2 inside = min(xz - valid.xy, valid.zw - xz) - info.z;
		float c = clamp(min(inside.x, inside.y) / max(info.y, 1e-4), 0.0, 1.0) * far_keep;
		float w = rem * c;
		if (w > 0.0) {
			vec2 uv = xz * info.x;
			a += w * pclip_tex_a(clip_top, uv, dx * info.x, dy * info.x);
			b += w * pclip_tex_b(clip_top, uv, dx * info.x, dy * info.x);
			rem -= w;
		}
	}
#ifdef PAINTER_CLIP_ONLY
	if (rem > 0.01) {
		vec4 valid = clip_valid[clip_top];
		vec4 info = clip_info[clip_top];
		if (valid.x < valid.z) {
			vec2 clamped = clamp(xz, valid.xy + info.z, valid.zw - info.z);
			vec2 uv = clamped * info.x;
			a += rem * pclip_tex_a(clip_top, uv, dx * info.x, dy * info.x);
			b += rem * pclip_tex_b(clip_top, uv, dx * info.x, dy * info.x);
			rem = 0.0;
		}
	}
#endif
	return 1.0 - rem;
}
#endif

#ifndef PAINTER_CLIP_ONLY
// The role's slope a shading-field read `f` gives, without the brush's wobble or wander (fragment():
// role_flat): past 0.3 the ground is rock, or an earth bank.
float field_role(vec4 f) {
	return max(1.0 - inversesqrt(1.0 + dot(f.xy, f.xy)), f.w);
}

// How much of the border's form the skirt still carries at a point past the map's edge: its mesh
// is the border's heights times this (TerrainMeshBuilder.skirt_height: a smoothstep down to the
// floor over skirt_fall, along square rings round the map), so the border's gradient, convexity
// and steep face scale by it too. 1 at the border: the skirt's shade starts as the map's ends.
float skirt_keep(vec2 xz) {
	vec2 out_m = max(abs(xz) - half_extent, vec2(0.0));
	float t = clamp(max(out_m.x, out_m.y) / skirt_fall, 0.0, 1.0);
	return 1.0 - t * t * (3.0 - 2.0 * t);
}

vec3 role_col(bool lit, int role, float variant) {
	float v = clamp(variant, 0.0, 1.0);
	return lit ? mix(g_lit[role * 2], g_lit[role * 2 + 1], v)
		: mix(g_shd[role * 2], g_shd[role * 2 + 1], v);
}

// An earth bank's fall-line noise at map point `xz` (fragment(), card look-banks): the noise of
// `freq` (1/m) read where the point's fall line meets a level plane (the point moved along the
// gradient `grad`, whose length is past 0.4, by its height `wy` over the slope), so it is the same
// all the way down a planar bank; the height in two phases of BANK_P, blended by a triangle weight.
float bank_noise(vec2 xz, vec2 grad, float wy, float freq, float seed) {
	float gl = length(grad);
	vec2 up = grad / max(gl, 1e-4);
	float lever = BANK_P / max(gl, 0.6);
	float f0 = fract(wy / BANK_P);
	float f1 = fract(wy / BANK_P + 0.5);
	float n0 = p_n2((xz - up * (f0 * lever)) * freq, seed);
	float n1 = p_n2((xz - up * (f1 * lever) + 17.0) * freq, seed);
	return mix(n1, n0, 1.0 - abs(2.0 * f0 - 1.0));
}

// Where pale drift marks (x) and fallen-leaf marks (y) lie: a few broad zones, 0 outside them.
vec2 small_zones(vec2 q) {
	return vec2(
		smoothstep(0.52, 0.78, p_noise(vec3(q.x * 0.06, 9.0, q.y * 0.1) + 50.0)),
		smoothstep(0.5, 0.72, p_noise(vec3(q.x * 0.12, 4.0, q.y * 0.16) + 60.0)));
}

// The path slot at map point `q` (PainterGroundPaths): the slot map's, or the map's one slot; -1
// for none (the path role's own tone).
int path_slot(vec2 q) {
	if (!path_map_present) {
		return path_only;
	}
	vec2 size = vec2(textureSize(path_map, 0));
	int s = int(textureLod(path_map, ((q - layer_grid_origin) / layer_grid_step + 0.5) / size, 0.0).r * 255.0 + 0.5);
	return s < 8 ? s : -1;
}

// Whether facet cell `c` (EARTH_FACET grid) is a shelf: the slow field read at its jittered centre
// `at` (grid units), against EARTH_SHELF_AT.
float earth_cell_shelf(vec2 at) {
	return step(EARTH_SHELF_AT, p_noise(vec3(at.x, 0.0, at.y) * EARTH_FACET * EARTH_SHELF_FREQ + 141.0));
}

// A facet cell's jittered centre in grid units.
vec2 earth_cell_at(vec2 c) {
	return c + 0.5 + (vec2(p_hash(vec3(c.x, 151.0, c.y)), p_hash(vec3(c.x, 153.0, c.y))) - 0.5) * 0.75;
}

// Earth's bedrock shelves at pattern point `q` (path_pattern kind 8, `warp` its slow warp): x the
// shelf share (0 hollow, 1 shelf), y the linear value step. The floor is cut into jittered facet
// cells (EARTH_FACET), each wholly shelf or hollow by the slow field at its centre, so an outline
// runs straight along a cell side for a metre or two and turns at a corner. The pixel's distance
// to the nearest side shared with a cell of the other kind (the bisector of the two centres) makes
// the soft edge; across that side a shelf ends in a thin lit lip where its outward side faces
// EARTH_SUN, and the hollow begins with a narrow dark step, deepest under a lit lip, so a shelf
// reads as a slab standing above the hollow rather than as light lying on flat ground.
vec2 earth_shelves(vec2 q, vec2 warp) {
	vec2 x = q / EARTH_FACET + warp * 0.5;
	vec2 c0 = floor(x);
	vec2 near = c0;
	vec2 near_at = earth_cell_at(c0);
	float f1 = 9.0;
	for (int dy = -1; dy <= 1; dy++) {
		for (int dx = -1; dx <= 1; dx++) {
			vec2 c = c0 + vec2(float(dx), float(dy));
			vec2 at = earth_cell_at(c);
			float d = length(x - at);
			if (d < f1) {
				f1 = d;
				near = c;
				near_at = at;
			}
		}
	}
	float s_near = earth_cell_shelf(near_at);
	float edge = 9.0;
	vec2 normal = vec2(0.0, 1.0);
	for (int dy = -2; dy <= 2; dy++) {
		for (int dx = -2; dx <= 2; dx++) {
			vec2 c = near + vec2(float(dx), float(dy));
			vec2 at = earth_cell_at(c);
			if ((dx != 0 || dy != 0) && earth_cell_shelf(at) != s_near) {
				vec2 n = normalize(at - near_at);
				float d = dot(0.5 * (at + near_at) - x, n);
				if (d < edge) {
					edge = d;
					normal = n;
				}
			}
		}
	}
	edge *= EARTH_FACET;
	float inner = smoothstep(0.0, EARTH_SHELF_EDGE, edge);
	float shelf = s_near > 0.5 ? 0.5 + 0.5 * inner : 0.5 - 0.5 * inner;
	float wash = EARTH_HOLLOW * pow(EARTH_SHELF_LIT / EARTH_HOLLOW, shelf);
	// The shelf's outward side: toward the hollow cell from a shelf, away from the shelf from a hollow.
	vec2 outward = s_near > 0.5 ? normal : -normal;
	float face = smoothstep(0.05, 0.6, dot(outward, normalize(EARTH_SUN)));
	if (s_near > 0.5) {
		float lip = face * (1.0 - smoothstep(EARTH_LIP_W * 0.6, EARTH_LIP_W, edge)) * smoothstep(0.0, EARTH_SHELF_EDGE * 0.5, edge);
		wash = mix(wash, EARTH_LIP, lip);
	} else {
		float st = (0.55 + 0.45 * face) * (1.0 - smoothstep(EARTH_STEP_W * 0.6, EARTH_STEP_W, edge)) * smoothstep(0.0, EARTH_SHELF_EDGE * 0.5, edge);
		wash = mix(wash, EARTH_STEP, st);
	}
	return vec2(shelf, wash);
}

// The pattern of path kind `kind` at map point `q` for a pixel `px` meters wide: x the stone's own
// variant offset (about -0.5 to 0.5), y the seam (0 on a stone, 1 in the gap between), z the
// stone's hash (its edge against the grass). One flat color a stone, as a mark is one: a cobble
// a rounded dab in courses, a flagstone a plate of a jittered cell grid (the nearest of nine
// centers; the seam where the second is nearly as near), a tile a square, a pebble a dot, a board
// a run along x; the indoor floors: an ashlar block in coursed running bond, a long slab, earth's
// bedrock shelves and hollows (in the seam channel, no stones), a chequer tile. The courses and grids wander with a slow
// warp, so no line is ruled. A stone under three pixels fades to the flat block-in (no shimmer),
// its seam a little sooner.
vec3 path_pattern(int kind, vec2 q, float px) {
	vec3 p = vec3(q.x, 0.0, q.y);
	vec2 warp = (vec2(p_noise(p * 0.45 + 101.0), p_noise(p * 0.45 + 131.0)) - 0.5);
	float wob = p_noise(p * 7.0 + 17.0) - 0.5;
	float size = 0.4;
	vec3 r = vec3(0.0, 0.0, 0.5);
	if (kind == 1) {
		vec2 g = q / vec2(0.38, 0.34) + warp * 0.9;
		float row = floor(g.y);
		g.x += mod(row, 2.0) * 0.5 + p_hash(vec3(row, 5.0, 3.0)) * 0.3;
		vec2 c = floor(g);
		float h = p_hash(vec3(c.x, 21.0, c.y));
		// A round dab, a little squared (a rectangle read as brick courses).
		vec2 a = abs(fract(g) - 0.5) / (0.47 - 0.06 * fract(h * 7.1));
		float d = length(a) * 0.8 + max(a.x, a.y) * 0.2;
		r = vec3(h - 0.5, smoothstep(0.9, 1.06, d + wob * 0.22), h);
	} else if (kind == 2) {
		size = 0.95;
		vec2 g = q / size + warp * 0.6;
		vec2 c0 = floor(g);
		float f1 = 9.0;
		float f2 = 9.0;
		vec2 id = c0;
		for (int dy = -1; dy <= 1; dy++) {
			for (int dx = -1; dx <= 1; dx++) {
				vec2 c = c0 + vec2(float(dx), float(dy));
				vec2 o = vec2(p_hash(vec3(c.x, 41.0, c.y)), p_hash(vec3(c.x, 43.0, c.y)));
				float d = length(g - c - 0.5 - (o - 0.5) * 0.75);
				if (d < f1) {
					f2 = f1;
					f1 = d;
					id = c;
				} else if (d < f2) {
					f2 = d;
				}
			}
		}
		float h = p_hash(vec3(id.x, 47.0, id.y));
		r = vec3(h - 0.5, 1.0 - smoothstep(0.07, 0.15, f2 - f1 + wob * 0.06), h);
	} else if (kind == 3) {
		size = 0.7;
		vec2 g = q / size + warp * 0.25;
		vec2 c = floor(g);
		vec2 f = fract(g);
		float e = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y));
		float h = p_hash(vec3(c.x, 51.0, c.y));
		r = vec3((h - 0.5) * 0.7, 1.0 - smoothstep(0.035, 0.075, e + wob * 0.025), h);
	} else if (kind == 4) {
		size = 0.2;
		vec2 g = q / size + warp * 0.4;
		vec2 c = floor(g);
		float h = p_hash(vec3(c.x, 61.0, c.y));
		vec2 o = vec2(fract(h * 13.1), fract(h * 29.7)) - 0.5;
		float d = length(fract(g) - 0.5 - o * 0.4);
		float dot_k = (1.0 - smoothstep(0.2, 0.3, d + wob * 0.1)) * step(0.35, h);
		r = vec3((fract(h * 7.3) > 0.45 ? 0.55 : -0.5) * dot_k, 0.0, 0.5 + (h - 0.5) * 0.3);
	} else if (kind == 5) {
		size = 0.3;
		float row = floor(q.y / size + warp.y * 0.2);
		float hr = p_hash(vec3(row, 71.0, 7.0));
		float len = 1.5 + fract(hr * 9.7) * 1.3;
		float u = (q.x + hr * 3.0) / len;
		float col = floor(u);
		float fy = fract(q.y / size + warp.y * 0.2) * size;
		float fx = fract(u) * len;
		float e = min(min(fy, size - fy), min(fx, len - fx) * 0.6);
		float h = p_hash(vec3(col, 73.0, row));
		r = vec3(h - 0.5, 1.0 - smoothstep(0.016, 0.032, e + wob * 0.008), h);
	} else if (kind == 6) {
		// Ashlar: courses of ASHLAR_COURSE meters, each a run of periods of five ASHLAR_UNITs cut
		// into two blocks, two and three units or three and two by a hash, so every block is one of
		// two lengths and a joint is found without a scan. Each course starts at its own offset
		// (running bond); the joint is one wide dark stroke.
		size = ASHLAR_UNIT;
		float gy = q.y / ASHLAR_COURSE + warp.y * 0.25;
		float row = floor(gy);
		float hr = p_hash(vec3(row, 81.0, 9.0));
		float u = q.x / ASHLAR_UNIT + hr * 7.0 + warp.x * 0.3;
		float k = floor(u / 5.0);
		float w = u - k * 5.0;
		float split = p_hash(vec3(k, 85.0, row)) > 0.5 ? 2.0 : 3.0;
		float second = step(split, w);
		float ex = min(min(w, 5.0 - w), abs(w - split)) * ASHLAR_UNIT;
		float fy = fract(gy);
		float ey = min(fy, 1.0 - fy) * ASHLAR_COURSE;
		float e = min(ex, ey);
		float h = p_hash(vec3(k * 2.0 + second, 83.0, row));
		r = vec3((h - 0.5) * 0.9, 1.0 - smoothstep(0.035, 0.07, e + wob * 0.02), h);
	} else if (kind == 7) {
		// Slabs: a running bond of SLAB_SIZE slabs with wide soft joints; one slab in eight is
		// cracked across (a softer seam along a line through it), one in ten sunken (a step darker).
		size = SLAB_SIZE.y;
		vec2 g = q / SLAB_SIZE + warp * vec2(0.08, 0.15);
		float row = floor(g.y);
		g.x += mod(row, 2.0) * 0.5 + (p_hash(vec3(row, 91.0, 3.0)) - 0.5) * 0.2;
		vec2 c = floor(g);
		vec2 f = fract(g);
		float e = min(min(f.x, 1.0 - f.x) * SLAB_SIZE.x, min(f.y, 1.0 - f.y) * SLAB_SIZE.y);
		float h = p_hash(vec3(c.x, 93.0, c.y));
		float seam = 1.0 - smoothstep(0.045, 0.11, e + wob * 0.03);
		if (fract(h * 7.31) > 0.875) {
			vec2 n = normalize(vec2(fract(h * 3.7) - 0.5, 0.6));
			float line = abs(dot((f - 0.5) * SLAB_SIZE, n) + (p_noise(p * 3.0 + 7.0) - 0.5) * 0.12);
			seam = max(seam, 0.7 * (1.0 - smoothstep(0.012, 0.035, line)));
		}
		float sunk = step(0.9, fract(h * 13.3));
		r = vec3(mix((h - 0.5) * 0.6, -0.5, sunk), max(seam, sunk * 0.35), h);
	} else if (kind == 8) {
		// Earth: no joints and no small marks; bedrock shelves standing over hollows
		// (earth_shelves). The wash rides the seam channel as the step the seam's SEAM_DARK multiply
		// gives back, so it is a value step (ground_at's pstep) that the shade keeps and the light
		// pools lay back on, lip and step included. A faint slower noise and the shelf move the
		// variant a little; the variant offset stays below zero (never near the stone step's zero
		// test).
		size = 3.0;
		vec2 sw = earth_shelves(q, warp);
		float faint = p_noise(p * EARTH_SHELF_FREQ * 0.55 + 151.0) - 0.5;
		r = vec3(-0.07 + faint * 0.04 + sw.x * 0.02, (1.0 - sw.y) / SEAM_DARK, 0.5);
	} else if (kind == 9) {
		// Chequer: square tiles of CHEQUER_SIZE laid on the map's axes, by parity one of the slot's
		// two variants each (a surface stating two tones: its dark tile the first, its light tile
		// the second; the offsets saturate the variant), with thin joints.
		size = CHEQUER_SIZE;
		vec2 g = q / size + warp * 0.12;
		vec2 c = floor(g);
		vec2 f = fract(g);
		float e = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y));
		float h = p_hash(vec3(c.x, 111.0, c.y));
		float dark = mod(c.x + c.y, 2.0);
		float seam = 1.0 - smoothstep(0.03, 0.065, e + wob * 0.02);
		r = vec3(mix(0.7, -0.7, dark) + (h - 0.5) * 0.1, seam, h);
	}
	float cells = size / max(px, 0.0001);
	r.x *= smoothstep(1.5, 3.0, cells);
	r.y *= smoothstep(3.0, 6.0, cells);
	return r;
}

// A cell's three hashes, each in [0, 1), from its integer corner `c` and a salt.
vec3 cell_hash3(vec3 c, vec3 salt) {
	float h = p_hash(c + salt);
	return fract(h * vec3(1.0, 37.17, 91.31) + vec3(0.0, 0.31, 0.67));
}

// The rock's plane at the world point `w` (already moved by the brush warp): the three hashes of
// the nearest cell of a 3D Voronoi in FACET_CELL cells, so a face of any heading cuts its own planes
// from it with no frame to build. Only the nearest cell is asked: the planes meet in a value step,
// never a drawn seam.
vec3 facet_cell(vec3 w) {
	vec3 g = w / FACET_CELL;
	vec3 c0 = floor(g);
	float d1 = 1e9;
	vec3 ha = vec3(0.5);
	for (int z = -1; z <= 1; z++) {
		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				vec3 c = c0 + vec3(float(x), float(y), float(z));
				vec3 hv = cell_hash3(c, vec3(17.0, 3.0, 41.0));
				vec3 d = c + 0.05 + hv * 0.9 - g;
				float dd = dot(d, d);
				if (dd < d1) {
					d1 = dd;
					ha = hv;
				}
			}
		}
	}
	return ha;
}

// A facet cell's plane: the face's normal `n` yawed about the vertical by up to FACET_YAW and tipped
// up by up to FACET_TIP (a few tip down a little), from the cell's hashes.
vec3 facet_normal(vec3 n, vec3 h) {
	vec3 hn = normalize(vec3(n.x, 0.0, n.z) + vec3(1e-4, 0.0, 0.0));
	vec3 t = vec3(-hn.z, 0.0, hn.x);
	float yaw = (h.x - 0.5) * 2.0 * FACET_YAW;
	float tip = (h.y * 1.25 - 0.25) * FACET_TIP;
	return normalize(n + t * tan(yaw) * length(n.xz) + vec3(0.0, tan(tip), 0.0));
}

// The ground's lit and shade color at `q`: for a block-in pixel (mk 0, h 0.5: flat shapes with
// firm wandering edges) or for one mark (mk 1 a stroke, 2 a small drift or litter mark; `h` its
// own hash, `vo` its offset to a neighboring tone), asked once at the mark's middle. A path
// surface with a pattern (path_pattern) is drawn in the block-in only, each stone asked at the
// pixel; a stone's own hash moves the path's edge, so the edge is made of whole stones. On a
// cliff face (rock, steep) the tone steps in soft strata bands by the pixel's height `wy`, each
// band's top a step lighter (a ledge catching the light). `pstep` is the path pattern's own value
// step at `q` (a stone's step and its joint's deeper shade, 1 off a pattern), already in lit and
// shd: the light pools paint the tone without it and lay it back on (light()).
void ground_at(vec2 q, float slope, float h, float mk, float vo, float px, float wy, vec2 ew, bool bank, out vec3 lit, out vec3 shd, out float pstep) {
	vec3 p = vec3(q.x, 0.0, q.y);
	float j = (h - 0.5) * min(mk, 1.0);
	// A slow warp carries the meadow's edge against the forest floor; the path keeps its line.
	vec2 w = (vec2(p_noise(p * 0.35 + 21.0), p_noise(p * 0.35 + 47.0)) - 0.5) * 1.4;
	vec4 zb = zone(q + w);
	vec4 zp = zone(q + w * 0.15);
	float meadow = step(0.5, zb.r + (p_noise(p * 0.9 + 5.0) - 0.5) * 0.3 + j * 0.25);
	int pslot = -1;
	int kind = 0;
	vec3 pat = vec3(0.0, 0.0, 0.5);
	if (zp.g > 0.2) {
		pslot = path_slot(q);
		kind = pslot >= 0 ? p_kind[pslot] : 0;
		if (kind > 0 && mk < 0.5) {
			float zoom = p_zoom[pslot] > 0.0 ? p_zoom[pslot] : 1.0;
			pat = path_pattern(kind, q * zoom, px * zoom);
		}
	}
	float pv = zp.g + (p_noise(p * 1.4 + 33.0) - 0.5) * 0.35 + j * 0.3 + (pat.z - 0.5) * 0.25;
	int role = meadow > 0.5 ? 0 : 1;
	if (grid_z2_on || zone2_present) {
		vec3 z2;
		if (grid_z2_on) {
			z2 = grid_z2_at((q + w - layer_grid_origin) / layer_grid_step);
		} else {
			vec2 size2 = vec2(textureSize(zone2_map, 0));
			z2 = textureLod(zone2_map, ((q + w - layer_grid_origin) / layer_grid_step + 0.5) / size2, 0.0).rgb;
		}
		z2 += (p_noise(p * 0.7 + 71.0) - 0.5) * 0.3 + j * 0.25;
		float top = max(z2.r, max(z2.g, z2.b));
		if (top > 0.5) {
			role = z2.r >= z2.g && z2.r >= z2.b ? 5 : (z2.g >= z2.b ? 6 : 7);
		}
	}
	if (zone_shore(q + w, zb.a) + (p_noise(p * 0.8 + 61.0) - 0.5) * 0.3 > 0.5) {
		role = 4;
	}
	float scorch_rim = 0.0;
	if (grid_zc_on || char_present) {
		// Scorched ground over the meadow, the floor, the dry ground and the shore (a road through
		// it stays a road).
		float cw;
		if (grid_zc_on) {
			cw = grid_zc_at((q + w * 0.5 - layer_grid_origin) / layer_grid_step);
		} else {
			vec2 csize = vec2(textureSize(char_map, 0));
			cw = textureLod(char_map, ((q + w * 0.5 - layer_grid_origin) / layer_grid_step + 0.5) / csize, 0.0).r;
		}
		// A brush edge: two scales of noise break the texel-straight border into dabs.
		float brushed = cw + (p_noise(p * 2.6 + 77.0) - 0.5) * 0.55 + (p_noise(p * 7.0 + 13.0) - 0.5) * 0.22;
		if (brushed > 0.5) {
			role = 8;
		} else {
			// The grass just outside the char is singed to a warm orange-brown (not a glow: the
			// fire is out), a few dabs wide.
			scorch_rim = smoothstep(0.28, 0.5, brushed);
		}
	}
	// The role a path lies on (its edge's snow dusting is the meadow's or the floor's).
	int under = role;
	if (pv > 0.46) {
		role = 2;
	}
	// The rock of a slope: with the shading field `slope` is the PIXEL's (fragment(): the field's
	// brush-edged read, its slow wander already in it), so a round form keeps its round ring and
	// the edge is the same for a mark and the block-in. Without the field the wander is asked here.
	// The painted rock zone keeps the wander of whoever asks (a mark's, at its middle).
	float rock_n = (p_noise(p * 0.8 + 9.0) - 0.5) * 0.12;
	bool fielded = shade_present && !world_frame;
	if ((fielded ? max(slope, zb.b - 0.2 + rock_n) : max(slope, zb.b - 0.2) + rock_n) > 0.3) {
		role = bank ? 7 : 3;
	}
	// Variation inside a zone: the role's own two variants by two slow noises. The block-in takes
	// five close steps of it; a mark takes it unstepped, a little off by its own hash. The noises
	// are so slow that a step's contour is near straight for meters: close up it was a ruled
	// diagonal across a bank (card painter-ground-rocks). The block-in reads them at the pixel's
	// point moved by the brush's wobble (`ew`, fragment()'s: the same hand as the form's edges), so
	// each step ends in a brush edge at every zoom and the masses stay where they were.
	vec3 pe = p + vec3(ew.x, 0.0, ew.y);
	float n1 = p_noise(vec3(pe.x * 0.05, 0.0, pe.z * 0.075) + 3.0);
	float n2 = p_noise(vec3(pe.x * 0.16, 1.7, pe.z * 0.21) + 11.0);
	float pn = (n1 - 0.5) + (n2 - 0.5) * 0.4;
	if (mk < 0.5) {
		pn = floor(pn * 5.0 + 0.5) / 5.0;
	}
	float variant = 0.5 + pn * patches + vo;
	float vstep = 1.0;
	pstep = 1.0;
	if (role == 2) {
		variant = mk > 0.5 ? fract(h * 5.77 + 0.3)
			: floor(p_noise(p * vec3(0.7, 1.0, 0.7) + 19.0) * 3.0) * 0.5;
		if (kind > 0) {
			// A stone takes its own step off the band's slow patches; the seam (earth's shelf wash) is a
			// deeper shade.
			variant = clamp(0.5 + pn * patches * 0.5 + pat.x * 1.4, 0.0, 1.0);
			vstep = (1.0 + (fract(pat.z * 41.7) - 0.5) * 0.12 * step(0.001, abs(pat.x))) * (1.0 - pat.y * SEAM_DARK * (1.0 - path_dust * 0.5));
			pstep = vstep;
		}
	}
	// Strata only where no shading field paints the face as planes (fragment()): bands of layers
	// under the planes read as a layer cake.
	if (role == 3 && cliff_strata > 0.0 && !fielded) {
		float face = smoothstep(0.3, 0.6, slope) * cliff_strata;
		float t = wy / STRATA_H + (p_noise(p * 0.5 + 15.0) - 0.5) * 0.9 + (p_noise(p * 2.2 + 25.0) - 0.5) * 0.15;
		float band = floor(t);
		float f = fract(t);
		// Each band's tone runs into the next over its upper half and the ledge's light and seam are
		// soft (painter-ground-fire-round3, owner: the seams between the face's strokes showed; they
		// were a sixth of a band wide).
		float bv = mix(p_hash(vec3(band, 81.0, 3.0)), p_hash(vec3(band + 1.0, 81.0, 3.0)), smoothstep(0.5, 1.0, f));
		variant = mix(variant, 0.5 + (bv - 0.5) * 0.75, face);
		vstep = mix(1.0, 1.0 + 0.05 * smoothstep(0.4, 0.9, f) - 0.035 * (1.0 - smoothstep(0.0, 0.35, f)), face);
	}
	if (role == 2 && pslot >= 0) {
		float v = clamp(variant, 0.0, 1.0);
		lit = mix(p_lit[pslot * 2], p_lit[pslot * 2 + 1], v);
		shd = mix(p_shd[pslot * 2], p_shd[pslot * 2 + 1], v);
	} else {
		lit = role_col(true, role, variant);
		shd = role_col(false, role, variant);
	}
	lit *= vstep;
	shd *= vstep;
	// Earth's shelves are stone: the higher the step, the more its tone goes to its own luminance.
	if (role == 2 && kind == 8) {
		float grey = clamp(log(max(vstep, 0.01)) / log(EARTH_SHELF_LIT), 0.0, 1.0) * EARTH_SHELF_GREY;
		lit = mix(lit, vec3(dot(lit, vec3(0.2126, 0.7152, 0.0722))), grey);
		shd = mix(shd, vec3(dot(shd, vec3(0.2126, 0.7152, 0.0722))), grey);
	}
	// A cliff face lit by the sun is still a middle value under its lit top (a pale sandstone face
	// at the lit color read as a cream band on the badlands' orange, a step that did not read).
	if (role == 3) {
		// The planes' lit side stays luminous: the face's value is their split, not a middle tone.
		lit = mix(lit, shd, smoothstep(0.3, 0.6, slope) * cliff_face * (fielded ? 0.35 : 1.0));
	}
	// The meadow's broad gold and moss swathes (PainterMeadowSwathes): one slow field through the
	// meadow's warp, its highs gold and its lows moss. The block-in takes a swathe in three steps over
	// a wide rim and a mark takes it at its middle, so the edge is brushed, not a gradient; a swathe
	// takes at most sw_k.w of its tone, a gentle shift in the meadow rather than a patch on it
	// (painter-ground-fire-round4, owner twice: "too strong").
	if (role == 0 && sw_k.z > 0.0) {
		vec2 sq = (q + w * 1.5) * 0.045 + sw_seed.xy;
		float f = p_n2(sq, 7.0) * 0.72 + p_n2(sq * 2.6 + 3.1, 9.0) * 0.28 + j * 0.06;
		float gold = smoothstep(sw_k.x + sw_seed.z, sw_k.x + sw_seed.z + 0.1, f);
		float moss = 1.0 - smoothstep(sw_k.y - sw_seed.w - 0.1, sw_k.y - sw_seed.w, f);
		if (mk < 0.5) {
			gold = floor(gold * 3.0 + 0.5) / 3.0;
			moss = floor(moss * 3.0 + 0.5) / 3.0;
		}
		gold *= sw_k.w;
		moss *= sw_k.w;
		float v = clamp(variant, 0.0, 1.0);
		lit = mix(mix(lit, mix(sw_lit[0], sw_lit[1], v), gold), mix(sw_lit[2], sw_lit[3], v), moss);
		shd = mix(mix(shd, mix(sw_shd[0], sw_shd[1], v), gold), mix(sw_shd[2], sw_shd[3], v), moss);
	}
	// Under snow a path is a trodden track (cards painter-winter-ground, painter-winter-path; the
	// whole band in the snow's tone erased it): packed snow, the snow of the ground it crosses a step
	// darker and warmer (TRACK_LIT, TRACK_SHD), with the slot's earth or stones
	// (PainterGroundPaths.earth) showing in a few soft glimpses along its middle, where a slow noise
	// and the band's depth are high (a mark takes it at its middle, so a glimpse is whole strokes).
	// A 1 m brush's band runs pv 0.46 at its edge to about 0.8 at its middle (measured), but a
	// stroke's saturated stretch runs pv about 1, where the glimpse covered the whole band (a long
	// earth blot, card painter-winter-path), so the depth counts only up to 0.8.
	// Its edge beside the snowy ground is dusted white, in two narrow steps (a stone's hash moves the
	// line, so it follows the stones): over a quarter of path_dust's depth the white rim ate the band.
	// Any ground but the char takes the track: across the shore or a biome's second ground the band
	// was the earth tone end to end, a long brown blot.
	if (role == 2 && path_dust > 0.0 && under != 8) {
		vec3 snow_lit = role_col(true, under, variant);
		vec3 snow_shd = role_col(false, under, variant);
		float g = p_noise(p * vec3(0.55, 1.0, 0.55) + 91.0) + (min(pv, 0.8) - 0.7) * 0.6 + j * 0.3;
		float bare = step(EARTH_AT, g);
		lit = mix(snow_lit * TRACK_LIT, lit, bare);
		shd = mix(snow_shd * TRACK_SHD, shd, bare);
		float e = (pv - 0.46 + (pat.z - 0.5) * 0.05) / (0.11 * path_dust);
		float dust = floor((1.0 - smoothstep(0.35, 1.0, e)) * 2.0 + 0.5) * 0.42;
		lit = mix(lit, snow_lit, dust);
		shd = mix(shd, snow_shd, dust);
	}
	lit = mix(lit, lit * vec3(1.45, 0.78, 0.4), scorch_rim * 0.65);
	shd = mix(shd, shd * vec3(1.35, 0.8, 0.5), scorch_rim * 0.65);
	// A village field's soil and rows over the role (not a cliff face, not a fire's scar).
	if (field_present && role != 3 && role != 8) {
		field_paint(q, px, mk, h, role_col(true, 0, 0.5), role_col(false, 0, 0.5), lit, shd);
	}
	// The wet band beside the water (card painter-water): the dressing's wet line (water_weights.a,
	// 1 under the water and falling to 0 over 0.8 m above it) darkens and warms the ground in a band
	// with a brush edge: its threshold wanders with a noise, and a mark takes it whole at its middle,
	// so the edge is made of strokes. Not a gradient: one darker step, as the shade color is.
	if (water_present || grid_wd_on) {
		vec2 size = vec2(textureSize(water_weights, 0));
		vec2 muv = ((q - layer_grid_origin) / layer_grid_step + 0.5) / size;
		vec4 wd = grid_wd_on ? grid_wd_at((q - layer_grid_origin) / layer_grid_step) * grid_wd_reveal(q) : textureLod(water_weights, muv, 0.0);
		float wet = wd.a;
		// The step is about two pixels wide, at most the 0.14 of the wet line it used to be at every
		// zoom: the line falls over 0.8 m and the noise as fast again, so close up that 0.14 was a
		// soft edge a tenth of a meter wide, the one soft edge of the ground (card
		// painter-ground-rocks). px * 2.5 is the wet value's change over a pixel.
		float wet_w = clamp(px * 2.5, 0.002, 0.07);
		// The shore in a few values (the bold probe, shore_steps): the washed band by the water, then
		// broad lobes of bleached and golden sand; each edge a brush's, a mark taken whole. Only where
		// the water's own shore lies (wd.g) on gentle ground: a painted sand far from water, a high bank
		// or a cliff face keeps its one tone.
		float own = wd.g * (1.0 - smoothstep(SHORE_STEEP - 0.06, SHORE_STEEP + 0.06, slope));
		if (role == 4 && shore_steps > 0.5 && own > 0.0) {
			float jm = (h - 0.5) * min(mk, 1.0);
			float wash = smoothstep(SHORE_WASH_AT - wet_w, SHORE_WASH_AT + wet_w, wet + (p_noise(p * 1.3 + 151.0) - 0.5) * 0.08 + jm * 0.04);
			float lobe = smoothstep(0.44, 0.56, p_noise(p * SHORE_LOBE_FREQ + 167.0) + jm * 0.2);
			vec3 k = mix(vec3(1.0), mix(mix(SHORE_WARM, SHORE_BLEACH, lobe), SHORE_WASH, wash), shore_steps * own);
			lit *= k;
			shd *= mix(vec3(1.0), k, 0.5);
		}
		vec3 wet_tint = mix(WET_TINT_LAND, WET_TINT_BED, smoothstep(0.93, 1.0, wet));
		float band = smoothstep(WET_EDGE - wet_w, WET_EDGE + wet_w, wet + (p_noise(p * 1.7 + 83.0) - 0.5) * 0.4 + (h - 0.5) * 0.12 * min(mk, 1.0));
		// Card river-sketch8: while a stroke is held, a steep face keeps its dry tone. The derive's water
		// claims a forming fall's face frames before the painted curtain drapes it, and the wet band drew
		// there as a dark scoop down the face under the pool's end. It comes in as the hold lets go.
		band *= 1.0 - clamp(live_water_b.y, 0.0, 1.0) * smoothstep(HELD_FACE_DRY.x, HELD_FACE_DRY.y, slope);
		lit = mix(lit, lit * wet_tint, band);
		shd = mix(shd, shd * wet_tint, band);
		if (debug_bank == 3) {
			float held = zone_shore(q, 0.0);
			lit = mix(lit, vec3(1.0, 0.0, 0.0), held);
			shd = mix(shd, vec3(1.0, 0.0, 0.0), held);
		}
	}
	// A mark's own small step in value.
	float vk = 1.0 + (fract(h * 41.7 + 0.3) - 0.5) * 0.1 * min(mk, 1.0);
	lit *= vk;
	shd *= vk;
	// What lies on the ground takes the ground's shade: as much darker, half way to its color.
	float lr = lum(shd) / max(lum(lit), 0.001);
	if (mk > 1.5) {
		if (role == 1) {
			vec3 c = litter_col * (0.92 + 0.16 * fract(h * 31.3));
			shd = mix(c * lr, shd, 0.5);
			lit = c;
		}
		if (role == 0) {
			vec3 c = drift_col * (0.9 + 0.2 * fract(h * 31.3));
			shd = mix(c * lr, shd, 0.5);
			lit = c;
		}
	}
}

// A wall the water carved (card river-walls; owner: the up stroke's slot read as a raw cut, a scar
// rather than a gorge). The derive names, per sample, the level of the water that carved it and the
// ground before the carve (grid_carve(), GroundGrid's heights layer), so a steep face knows how deep
// the river cut there (the gorge's height, GORGE_DEPTH: from nothing to whole) and its own height
// over the water. Such a face keeps the rock's planes but turns from the riser's ochre to a cool
// gray-violet stone, GORGE_COOL of the way (so the planes' warm highlights still show through), its
// shade a lighter, luminous violet instead of the riser's mauve-brown hollow; a darker, cooler wet
// band stands GORGE_WET_M (varied 0.7 to 1.3 times along the wall) over the water; and the grass
// hangs over the rim in moss tongues: within GORGE_LIP_M of the ground's old height everywhere (a
// soft rim, not a cut edge) and down to GORGE_TONGUE_LEN more where a noise along the wall peaks
// past GORGE_TONGUE_AT. A noise of the map point is near constant down a sheer face, so each tongue
// is a column. The bed under the water (below the level by more than GORGE_BED_M: a forming fall's
// face, which the water's line follows down) keeps its own color.
const vec2 GORGE_DEPTH = vec2(0.5, 1.0);
// Card river-blemish: the stone warmer (a rose-violet, half way: the gray-lavender read flat next to
// the luminous risers), its shade lifted (the cove's back wall was a dark hollow), and the wet band
// wider and a luminous teal (the stone's value in a teal hue) so it reads at the default zoom.
const float GORGE_COOL = 0.5;
const vec3 GORGE_STONE = vec3(1.07, 0.96, 1.02);
const vec3 GORGE_STONE_SHD = vec3(1.5, 1.42, 1.78);
const float GORGE_WET_M = 0.5;
const vec3 GORGE_WET = vec3(0.6, 0.9, 0.88);
const vec3 GORGE_WET_SHD = vec3(0.8, 1.12, 1.15);
const float GORGE_LIP_M = 0.03;
const float GORGE_TONGUE_FREQ = 1.3;
const float GORGE_TONGUE_AT = 0.45;
const float GORGE_TONGUE_LEN = 0.9;
const vec3 GORGE_MOSS = vec3(0.86, 0.96, 0.9);
const float GORGE_BED_M = 0.1;

// The carved wall's colors at map point `xz` (`p` its noise point, `wy` its height) over the
// rock's `lit` and `shd`: unchanged where no water cut the ground.
void gorge_wall(vec2 xz, vec3 p, float wy, inout vec3 lit, inout vec3 shd) {
	vec2 cv = grid_carve(xz);
	if (cv.x < -1.0e8) {
		return;
	}
	float rise = wy - cv.x;
	// A pouring fall's carve its water has not reached is no wall yet (grid_reveal).
	float k = smoothstep(GORGE_DEPTH.x, GORGE_DEPTH.y, cv.y - cv.x) * step(-GORGE_BED_M, rise)
		* grid_reveal(xz, cv.x);
	if (k <= 0.0) {
		return;
	}
	lit = mix(lit, vec3(lum(lit)) * GORGE_STONE, GORGE_COOL * k);
	shd = mix(shd, vec3(lum(shd)) * GORGE_STONE_SHD, GORGE_COOL * k);
	float wet_h = GORGE_WET_M * (0.7 + 0.6 * p_noise(p * 2.2 + 7.0));
	float wet = (1.0 - step(wet_h, rise)) * k;
	// The wet band takes the stone's value in a teal (a multiply on the warm stone read olive mud).
	lit = mix(lit, vec3(lum(lit)) * GORGE_WET, wet);
	shd = mix(shd, vec3(lum(shd)) * GORGE_WET_SHD, wet);
	float tn = p_n2(xz * GORGE_TONGUE_FREQ, 23.0);
	float tongue = GORGE_LIP_M + max(tn - GORGE_TONGUE_AT, 0.0) * (GORGE_TONGUE_LEN / (1.0 - GORGE_TONGUE_AT));
	float moss = (1.0 - step(tongue, cv.y - wy)) * k;
	float mv = p_noise(p * 0.6 + 47.0);
	lit = mix(lit, role_col(true, 0, mv) * GORGE_MOSS, moss);
	shd = mix(shd, role_col(false, 0, mv) * GORGE_MOSS, moss);
}
#endif

#ifdef PAINTER_DAB
// A small stone's foot, `grow` times as wide, at offset `d` from its center: `l0` its mean radius
// (z), `l1` and `l2` the harmonics of the radius round the center. Meters, positive inside.
float dab_foot(vec2 d, vec4 l0, vec4 l1, vec4 l2, float grow) {
	// A long body: the offset from the nearest point of the line its foot is a strip round.
	float along = dot(l2.zw, l2.zw);
	if (along > 0.0) {
		d -= l2.zw * clamp(dot(d, l2.zw) / along, -1.0, 1.0);
	}
	float len = max(length(d), 1.0e-4);
	vec2 u = d / len;
	// The cosines and sines of twice and three times the angle round the center.
	vec2 two = vec2(u.x * u.x - u.y * u.y, 2.0 * u.x * u.y);
	vec2 three = vec2(u.x * (4.0 * u.x * u.x - 3.0), u.y * (3.0 - 4.0 * u.y * u.y));
	float rho = l0.z + dot(u, l1.xy) + dot(two, l1.zw) + dot(three, l2.xy);
	return max(rho, 0.3 * l0.z) * grow - len;
}

// The value of a small stone's dab at map point `p`, in meters, positive inside
// (PainterSites.value() is its copy): the foot a sliver wider, and the foot again, narrower,
// moved away from the sun, in a smooth union.
float dab_value(vec2 p, vec4 l0, vec4 l1, vec4 l2) {
	vec2 d = p - l0.xy;
	float sl = length(foliage_sun.xz);
	vec2 away = sl > 0.01 ? -foliage_sun.xz / sl : vec2(0.0);
	float show = sl > 0.01 ? l0.w * (DAB_SHOW + DAB_SHOW_LOW * min(sl, 1.0)) : 0.0;
	float body = dab_foot(d, l0, l1, l2, 1.0 + DAB_SLIVER);
	float cast = dab_foot(d - away * (show + (1.0 - DAB_CAST) * l0.z), l0, l1, l2, DAB_CAST);
	float k = DAB_ROUND * l0.z;
	float h = max(k - abs(body - cast), 0.0);
	return max(body, cast) + h * h / (4.0 * k);
}

// Texel `k` of the outline of the stone in slot `site` minus one (dab_lobes).
vec4 dab_lobe_of(float site, int k) {
	int i = int(site) - 1;
	return texelFetch(dab_lobes, ivec2(3 * (i % DAB_ROW) + k, i / DAB_ROW), 0);
}

// The dab of the stone in slot `site` minus one at map point `p`: x its value in meters, y the
// meters one unit of the mark's edge is (DAB_EDGE of the stone's radius).
vec2 dab_value_of(vec2 p, float site) {
	vec4 l0 = dab_lobe_of(site, 0);
	return vec2(
		dab_value(p, l0, dab_lobe_of(site, 1), dab_lobe_of(site, 2)), DAB_EDGE * max(l0.w, 0.04));
}
#endif

void vertex() {
#ifndef PAINTER_DAB
	if (ground_grid && !skirt) {
		// The displaced grid (shaders/ground_grid.gdshaderinc; GroundGrid): the vertex and its
		// normal from the derive's tiles, and UV the map XZ the chunks carry.
		vec3 grid_pos;
		vec3 grid_nrm;
		grid_vertex(ivec2(UV + grid_tile.xy + 0.5), grid_pos, grid_nrm);
		VERTEX = grid_pos;
		NORMAL = grid_nrm;
		UV = grid_pos.xz;
	}
	if (room_cut.z > 0.0 && !skirt) {
		// The cut (room_ink.gdshaderinc): ground above it is flattened onto it, level, and drawn
		// as ink.
		float wy0 = (MODEL_MATRIX * vec4(VERTEX, 1.0)).y;
		float wy1 = ink_clamp(wy0);
		if (wy1 < wy0) {
			VERTEX.y += (wy1 - wy0) / max(MODEL_MATRIX[1][1], 1.0e-4);
			NORMAL = vec3(0.0, 1.0, 0.0);
		}
	}
#endif
	v_n = world_frame ? normalize(mat3(MODEL_MATRIX) * NORMAL) : NORMAL;
#ifdef PAINTER_DAB
	// A dab's vertex: its slot for the pixels, and the ground's own point.
	v_site = CUSTOM3.w;
	v_loss = CUSTOM3.y;
	// Under a held Water stroke the patch draws in toward its foot's center as its body sinks
	// (live_dab_keep; VERTEX.xz and the center are both map XZ in the terrain's frame).
	vec2 foot = dab_lobe_of(CUSTOM3.w, 0).xy;
	VERTEX.xz = mix(foot, VERTEX.xz, live_dab_keep((MODEL_MATRIX * vec4(foot.x, VERTEX.y, foot.y, 1.0)).xyz));
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wy = wp.y;
	if (room_cut.z > 0.0 && wp.y > ink_y() - 0.05) {
		// Vertex-collapsed NaN cull drops enclosed-room dabs above the ink cut without any
		// fragment discard, preserving Forward+ depth pre-pass early-Z on all outdoor maps.
		VERTEX = vec3(uintBitsToFloat(0x7fc00000u));
	} else {
		// Toward the eye along the pixel's ray (an orthographic camera's is its direction): the
		// vertex stays on its pixel and only its depth changes, to win the tie with the ground and
		// to order overlapping patches by their value.
		float value = dab_value_of(UV, CUSTOM3.w).x / DAB_BAND_M - CUSTOM3.y;
		float ahead = DAB_TIE_M + DAB_ORDER_M * clamp(value + 1.0, 0.0, 2.5);
		vec3 to_eye = PROJECTION_MATRIX[3][3] > 0.5
			? -CAMERA_DIRECTION_WORLD
			: normalize(CAMERA_POSITION_WORLD - wp);
		VERTEX += (vec4(to_eye * ahead, 0.0) * MODEL_MATRIX).xyz;
	}
#else
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wy = wp.y;
#ifdef PAINTER_BAKE_OUT
	// Top-down clipmap strip projection: place each vertex at its map-frame XZ.
	VERTEX = vec3(UV.x, VERTEX.y, UV.y);
#endif
#endif
	v_xz = wp.xz;
}

ivec4 tok_tile_slots(vec2 xz, int half_i) {
	ivec2 gsize = textureSize(tok_grid, 0);
	int gw = gsize.x >> 1;
	ivec2 tc = ivec2(floor((xz - tok_grid_origin) * tok_grid_inv_step));
	if (tc.x < 0 || tc.y < 0 || tc.x >= gw || tc.y >= gsize.y) {
		return ivec4(0);
	}
	return ivec4(texelFetch(tok_grid, ivec2(tc.x * 2 + half_i, tc.y), 0) * 255.0 + 0.5);
}

int tok_slot_at(ivec4 slots, int k) {
	if (k == 0) {
		return slots.x;
	}
	if (k == 1) {
		return slots.y;
	}
	if (k == 2) {
		return slots.z;
	}
	return slots.w;
}

// The contact occlusion at `xz`: x the pool, y the seam, each a flat brush-edged shape (the field's
// 0.5 contour, moved by the ground's own noise), then the tokens' feet: a wider pool joins x, and z
// is the disc right under the feet (a deeper step on top of the seam). light() shows the pool only
// inside the shade. Under PAINTER_DAB, `dab` is the value of the dab this pixel is of (fragment()).
#ifdef PAINTER_DAB
vec3 contact_at(vec3 p, vec2 xz, vec2 dab) {
#else
vec3 contact_at(vec3 p, vec2 xz) {
#endif
	vec3 occ = vec3(0.0);
	if (occ_present && (occ_k.x > 0.0 || occ_k.y > 0.0)) {
		// The field is read SEAM_LEAN_M toward the sun, so its shapes sit that far down-sun: more of
		// a seam on the side the shadow falls, a thin edge on the sunlit side (one fetch, as before).
		float sl = length(foliage_sun.xz);
		vec2 to_sun = sl > 0.01 ? foliage_sun.xz / sl : vec2(0.0);
		vec2 size = vec2(textureSize(occ_map, 0)) * occ_step;
		vec4 f = textureLod(occ_map, (xz + to_sun * SEAM_LEAN_M - occ_origin) / size, 0.0);
		// A stone's mark lies at the height of its foot (b over a: the foot's height, a: one over
		// its vertical reach; a 0 where the footprint has none): the field is a plan view, and
		// under stones at a cliff's edge the mark ran down the wall below them. The coverage falls
		// off with height before the brush's threshold, so that edge is a brush's too.
		float up = abs(v_wy - f.b / max(f.a, 1.0e-4)) * f.a;
		vec2 s = f.rg * (1.0 - smoothstep(1.0, 2.0, up));
#ifdef PAINTER_DAB
		vec2 w = vec2(p_noise(p * 1.3 + 80.0), p_noise(p * 2.7 + 95.0)) - 0.5;
		vec2 v = s + w * 0.3 - 0.45;
		occ.xy = clamp(v / clamp(fwidth(v), vec2(1.0e-4), vec2(0.1)) + 0.5, 0.0, 1.0) * occ_k.xy;
		// A small stone's dab is a seam and, in the shade, a pool, as a boulder's foot is (with the
		// seam alone it was fainter than the boulders' marks under a low sun): the same noise, in
		// the dab's own units (a share of the stone's radius, so a pebble's edge is not moved by
		// half its width), behind a step a pixel wide. The union with the field's marks is the
		// greater coverage: a dab in a boulder's seam or another dab is one mark, no darker.
		float dv = (dab.x / dab.y) - v_loss + w.y * 0.3;
		float cover = clamp(dv / clamp(fwidth(dv), 1.0e-4, 0.6) + 0.5, 0.0, 1.0);
		occ.xy = max(occ.xy, cover * occ_k.xy);
#else
		// Pixels well outside any occlusion footprint (s <= 0.10 -> v <= -0.20, always clamping
		// to 0.0 even at maximum fwidth) skip both 3D noise evaluations; fwidth runs uniformly.
		vec2 v = vec2(-0.45);
		if (max(s.x, s.y) > 0.10) {
			vec2 w = vec2(p_noise(p * 1.3 + 80.0), p_noise(p * 2.7 + 95.0)) - 0.5;
			v = s + w * 0.3 - 0.45;
		}
		occ.xy = clamp(v / clamp(fwidth(v), vec2(1.0e-4), vec2(0.1)) + 0.5, 0.0, 1.0) * occ_k.xy;
#endif
	}
	if (tok_grid_present) {
		ivec4 s0 = tok_tile_slots(xz, 0);
		if (s0.x > 0) {
			float wob = (p_noise(p * 3.1 + 40.0) - 0.5) * 0.25;
			for (int half_i = 0; half_i < 2; half_i++) {
				ivec4 slots = half_i == 0 ? s0 : tok_tile_slots(xz, 1);
				for (int k = 0; k < 4; k++) {
					int idx = tok_slot_at(slots, k);
					if (idx <= 0) {
						break;
					}
					vec4 t = texelFetch(tok_data, ivec2(0, idx - 1), 0);
					float on_foot = 1.0 - smoothstep(0.35, 0.9, abs(v_wy - t.w));
					float d = length(xz - t.xy) / max(t.z, 0.05);
					occ.z = max(occ.z, (1.0 - smoothstep(0.7, 0.95, d + wob)) * on_foot * tok_k.x);
					occ.x = max(occ.x, (1.0 - smoothstep(1.0, 1.35, d + wob)) * on_foot * tok_k.y);
				}
				if (half_i == 0 && s0.w <= 0) {
					break;
				}
			}
		}
	} else if (tok_n > 0) {
		float wob = (p_noise(p * 3.1 + 40.0) - 0.5) * 0.25;
		for (int i = 0; i < tok_n; i++) {
			vec4 t = tok[i];
			float on_foot = 1.0 - smoothstep(0.35, 0.9, abs(v_wy - t.w));
			float d = length(xz - t.xy) / max(t.z, 0.05);
			occ.z = max(occ.z, (1.0 - smoothstep(0.7, 0.95, d + wob)) * on_foot * tok_k.x);
			occ.x = max(occ.x, (1.0 - smoothstep(1.0, 1.35, d + wob)) * on_foot * tok_k.y);
		}
	}
	return occ;
}

void fragment() {
	ALBEDO = vec3(1.0);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
	vec2 xz = world_frame ? v_xz : UV;
	vec2 xz_dx = dFdx(xz);
	vec2 xz_dy = dFdy(xz);
	float px_m = length(abs(xz_dx) + abs(xz_dy)) * 0.7;
	vec3 p = vec3(xz.x, 0.0, xz.y);
#ifdef PAINTER_DAB
	// The dab's value, here where little else is held (contact_at() joins it to the seam).
	vec2 dab = dab_value_of(xz, v_site);
#endif
#ifndef PAINTER_CLIP_ONLY
	if (glb_zone) {
		// The mip level of the baked albedo that one pixel covers.
		f_glb_lod = clamp(log2(max(length(abs(xz_dx) + abs(xz_dy)) * glb_texels_per_m, 1.0)), 0.0, 6.0);
	}
#endif
	vec3 n = normalize(v_n);
	bool fielded = shade_present && !world_frame;
	vec4 fld = vec4(0.0);
	float slope = 1.0 - n.y;
	float role_slope = slope;
	vec3 sp = vec3(xz.x, v_wy, xz.y) * EDGE_FREQ;
	vec2 warp = vec2(p_noise(sp + 57.0), p_noise(sp + 91.0)) - 0.5;
	float cast_end = 0.0;
	vec2 e1 = normalize(stroke_dir + vec2(0.0001, 0.0));
	vec2 e2 = vec2(-e1.y, e1.x);
	vec2 st = vec2(dot(xz, e1), dot(xz, e2));
	vec3 lit = vec3(0.0);
	vec3 shd = vec3(0.0);
	float pstep = 1.0;
	float scree_flag = 0.0;
	float rock_val = 0.0;
	float lip_val = 0.0;
	f_form = vec3(0.0, 0.0, 1.0);
#ifdef PAINTER_CLIPMAP
	bool enclosed_c = room_cut.z > 0.0 && !skirt && v_wy < ink_y() - INK_RIM_M;
	vec4 clip_a;
	vec4 clip_b;
	float clip_w = (!skirt && !world_frame) ? pclip_fetch(xz, xz_dx, xz_dy, n.y, clip_a, clip_b) : 0.0;
#ifdef PAINTER_CLIP_ONLY
	if (true) {
		float inv_w = 1.0 / max(clip_w, 1e-4);
		clip_a *= inv_w;
		clip_b *= inv_w;
#else
	// Gate on clip_a.a >= clip_w * 0.99 so bilinear/mipmap taps touching transparent baked
	// terrain-hole texels fall back cleanly to live shading with zero dark rim bleed.
	if (clip_w >= PCLIP_FULL && clip_a.a >= clip_w * 0.99) {
		clip_a /= clip_w;
		clip_b /= clip_w;
#endif
		lit = pclip_to_linear(clip_a.rgb) * PCLIP_HDR;
		if (lp_is_enclosed()) {
			pstep = max(pclip_to_linear(clip_b.rgb).r * 4.0, 0.05);
			shd = lit;
		} else {
			shd = pclip_to_linear(clip_b.rgb) * PCLIP_HDR;
			pstep = 1.0;
		}
		if (fielded && !enclosed_c) {
			vec4 here = shade_field(xz);
			float flat_k = min(inversesqrt(1.0 + dot(here.xy, here.xy)), 1.0 - here.w);
			fld = shade_field(xz + warp * (EDGE_REACH * flat_k));
			n = normalize(vec3(-fld.x, 1.0, -fld.y));
			slope = 1.0 - n.y;
			float clip_wander = (p_noise(p * 0.8 + 9.0) - 0.5) * 0.12;
			role_slope = max(max(slope, fld.w) + clip_wander, 0.31 * step(0.5, clip_b.a));
			f_n = n;
			if (form_present && relief_on > 0.0) {
				vec4 fm = form_at(xz);
				float bank = smoothstep(0.0, 0.08, length(fm.rg) - length(fm.ba));
				vec2 gb = mix(fm.ba, fm.rg, mix(RELIEF_FINE, RELIEF_FINE_BANK, bank));
				vec2 gp = fld.xy;
				float along = dot(gp, gb) * inversesqrt(max(dot(gp, gp), 1e-6));
				float own = smoothstep(0.03, 0.09, along) * smoothstep(RELIEF_STEEP - 0.04, RELIEF_STEEP + RELIEF_OWN_W, slope);
				f_form = vec3(gb, own);
			}
			bool clip_bank = bank_present && role_slope > 0.3 && dot(fld.xy, fld.xy) > 0.16 && fld.w < BANK_W && bank_at(xz) > 0.5 - warp.x * 0.3;
			if (clip_bank) {
				vec2 up_c = here.xy * inversesqrt(max(dot(here.xy, here.xy), 1e-4));
				f_n = normalize(vec3(-up_c.x * BANK_TILT, 1.0, -up_c.y * BANK_TILT));
			} else if (cliff_edge > 0.0) {
				float near = step(0.2, role_slope) * (1.0 - step(0.55, role_slope)) * step(0.08, slope);
				lip_val = cliff_edge * step(LIP_CURV, fld.z) * near;
			}
		} else {
			f_n = n;
			role_slope = slope;
		}
		rock_val = fielded ? smoothstep(0.25, 0.4, role_slope) : 0.0;
		LIGHT_VERTEX = VERTEX + normalize(NORMAL) * (ROCK_LOOKUP_M * rock_val);
	}
#ifndef PAINTER_CLIP_ONLY
	else
#endif
#endif
#ifndef PAINTER_CLIP_ONLY
	{
	float role_flat = slope;
	float wander = 0.0;
	// Meters past the map's edge, and the slow noise the outer ground's fades wander by.
	float out_m = 0.0;
	float far_n = 0.5;
	if (skirt) {
		out_m = length(max(abs(xz) - half_extent, vec2(0.0)));
		far_n = p_noise(p * 0.2);
	}
	if (fielded) {
		vec4 here = shade_field(xz);
		// A form ends where a painter would end it (card painter-terrain-marks): the skirt's mesh
		// is the border's profile pushed straight out for skirt_fall meters, so a wall, a shade
		// mass or a lip drawn as far as the mesh carries it ran on as a ruled extrusion. What is
		// drawn of the border's form, the mesh's own outward fall included, dies within
		// SKIRT_END_M of the border (0.6 to 1.4 times that, by the slow noise, so the end wanders
		// and no two forms end on one line); each role being a hard step of the read, a wall
		// narrows to its steepest line and closes in a rounded end. 1 at the border. The end
		// varies ACROSS a form too (a broad wall stopped on one near-straight line, a blunt cap),
		// and that variation is read at the BORDER point the pixel is carried out from (card
		// painter-terrain-shade), never at the pixel: the end distance is then one number along
		// each outward line, so what is drawn can only shrink going out and no fleck stands
		// detached past a form's end (the pixel's own noise, 0.5 m long against an end that it
		// moved by up to 0.9 m, cut islands off).
		float drawn = 1.0;
		if (skirt) {
			vec2 edge = clamp(xz, -half_extent, half_extent);
			float end_n = p_noise(vec3(edge.x, 0.0, edge.y) * SKIRT_END_FREQ + 33.0);
			float end_m = SKIRT_END_M * (0.6 + 0.8 * end_n);
			drawn = 1.0 - smoothstep(0.15, 1.0, out_m / end_m);
			// The cast shadow ends with the form (light(), through f_cut). Where the border carries
			// a form (it stands off the map floor, or a steep face is near), the skirt's mesh is
			// that form carried on for skirt_fall meters under level-ground paint, and the map's
			// shadow received by it drew streaks down a wall nobody sees and a dashed line at its
			// foot. A level border keeps every shadow that falls out of the map (a tree's, a
			// rock's, the rim plants'). "Near" is SKIRT_NEAR_M along the border either way: the
			// line at a wall's foot lies on the level ground beside the wall, where the border's
			// own point is neither raised nor steep.
			float edge_y = abs(v_wy) / max(skirt_keep(xz), 0.05);
			vec2 along = xz - edge;
			along = vec2(-along.y, along.x) * (SKIRT_NEAR_M / max(out_m, 1.0e-4));
			float steep = max(here.w, max(shade_field(edge + along).w, shade_field(edge - along).w));
			cast_end = clamp(max(edge_y, steep) / UP_STEEP, 0.0, 1.0) * (1.0 - drawn);
			here *= skirt_keep(xz) * drawn;
		}
		float flat_k = min(inversesqrt(1.0 + dot(here.xy, here.xy)), 1.0 - here.w);
		vec2 moved = xz + warp * (EDGE_REACH * flat_k);
		fld = shade_field(moved);
		if (skirt) {
			fld *= skirt_keep(moved) * drawn;
			fld.xy -= n.xz / max(n.y, 0.2) * drawn;
		}
		n = normalize(vec3(-fld.x, 1.0, -fld.y));
		slope = 1.0 - n.y;
		// What a role and the marks read: the nearest steep face counts too, and the edge wanders
		// slowly besides (main's wander of the rock line).
		wander = (p_noise(p * 0.8 + 9.0) - 0.5) * 0.12;
		role_slope = max(slope, fld.w) + wander;
		// The same read without the brush's wobble, for an earth bank's edges (below).
		role_flat = max(1.0 - inversesqrt(1.0 + dot(here.xy, here.xy)), here.w) + wander;
	}
	// Enclosed ground (under the ink, room_ink.gdshaderinc) reads its own mesh normal, not the field's.
	// The field is a low pass of the heights: a room's floor is a pit 3 m below the rock, so beside its
	// walls the field's normal tilts and its steep share (fld.w) is high, and a cave narrower than the
	// field's reach reads as one steep face. On the field's read the roles would draw the scree apron
	// (the biome's scree surface, in lobes up to 2.8 m from the face) along the floor at the walls'
	// feet, a teal band by day in the dungeon biome. On its own normal a floor is the map's ground
	// surface edge to edge and only a real face is rock. Enclosed ground takes no relief either (f_form
	// stays level): the landform map sees the pit's walls, and its lit side's warm step lifted a room's
	// slate floor to a pale yellow-grey (slab mean sRGB 165,165,145 against 149,160,156 without it).
	bool enclosed = room_cut.z > 0.0 && !skirt && v_wy < ink_y() - INK_RIM_M;
	if (enclosed) {
		n = normalize(v_n);
		slope = 1.0 - n.y;
		role_slope = slope + wander;
		role_flat = role_slope;
	}
	f_n = n;
	// The form for light()'s aspect: the landform's gradient from the form map (one fetch, RELIEF_FINE
	// of the fine slope and the rest the coarse); a steep face takes its own normal where the landform
	// falls the same way (a riser's step, a wall), never in a hollow the landform does not see. Off the
	// map's own ground (the skirt, a GLB map) it is the normal.
	f_form = vec3(0.0, 0.0, 1.0);
	lip_val = 0.0;
	if (fielded && !skirt && !enclosed && form_present && relief_on > 0.0) {
		vec4 fm = form_at(xz);
		float bank = smoothstep(0.0, 0.08, length(fm.rg) - length(fm.ba));
		vec2 gb = mix(fm.ba, fm.rg, mix(RELIEF_FINE, RELIEF_FINE_BANK, bank));
		vec2 gp = fld.xy;
		float along = dot(gp, gb) * inversesqrt(max(dot(gp, gp), 1e-6));
		float own = smoothstep(0.03, 0.09, along) * smoothstep(RELIEF_STEEP - 0.04, RELIEF_STEEP + RELIEF_OWN_W, slope);
		f_form = vec3(gb, own);
	}
	// The scree apron below a rock face: gentle ground with a steep face a little way uphill (the
	// field's steep share read at three taps up the gradient), the reach swelling and shrinking along
	// the foot by a slow noise so the apron comes down in lobes, not a ruled band. It is the rock role
	// (its color is set below, after ground_at()).
	float scree_k = 0.0;
	if (fielded && !enclosed && slope < 0.42 && dot(fld.xy, fld.xy) > 0.0025) {
		vec2 up_dir = normalize(fld.xy);
		float lobe = p_noise(vec3(xz.x, v_wy * 0.5, xz.y) * 0.32 + 23.0);
		float reach = 2.8 * smoothstep(0.42, 0.78, lobe);
		float found = 0.0;
		for (int k = 1; k <= 3 && reach > 0.3; k++) {
			float d = reach * float(k) / 3.0;
			found = max(found, step(0.45, shade_field(xz + up_dir * d).w));
		}
		scree_k = found * (1.0 - step(0.42, fld.w));
		scree_flag = scree_k;
		role_slope = max(role_slope, scree_k * 0.31);
	}
	// The earth bank (card look-banks): ground that would be rock (the role's slope past 0.3), tilted,
	// short of a sheer face (its raw steep share under BANK_W) and where a graded path moved the
	// ground (bank_map past a half, wobbled by the brush: the path's cut and its fill; a riser or a
	// gorge wall no path graded stays rock, whatever road is painted beside it) is earth. Only pixels
	// that would be rock pay for it (the first round's test on all tilted ground cost 0.2 ms at a
	// hillside's zoom 10). The grass edge comes down the bank in tongues that hang FROM the lip: a
	// noise read at the point where the pixel's fall line meets a level plane (the pixel moved uphill
	// by its height over the gradient) is the same all the way down a planar bank, and where it peaks
	// it gives a length, up to TONGUE_LEN; a pixel whose fall line reaches the grass within that
	// length uphill is grass. So a tongue is a run of columns below the lip, never an island on the
	// face (round 2 lowered the role's slope by the noise, and where the face was gentler mid-way
	// than at its lip the grass came out there, outlined by the dark band, a hole through the bank).
	// Only the peaks, so tongues come singly with clean lip between. The height is taken in two
	// phases of BANK_P blended by a triangle weight, so the lever stays short and no level seam shows.
	// The taps that ask whether grass lies up or down the fall line (the tongues, the thin bank) read
	// the field without the wander and against BANK_GRASS, under the bank's own edge (polish; the
	// mask, the slope, steepness and rock tests drop nothing inside a bank): on a face whose role
	// sits a little past 0.3 over most of it, the edge's own threshold found "grass" 0.4 m up AND
	// down inside the face, and the thin-bank rule cut an eye-shaped lens through the upper bank and
	// a diagonal band through the lower one (the round 3 critic's P1 and P2; debug captures in
	// compare/look_banks/polish/).
	bool bank_on = false;
	float g2 = dot(fld.xy, fld.xy);
	if (bank_present && fielded && !skirt && scree_k == 0.0 && max(role_slope, role_flat) > 0.3 && g2 > 0.16 && fld.w < BANK_W) {
		if (bank_at(xz) > 0.5 - warp.x * 0.3) {
			bank_on = true;
			// The bank's edges take only BANK_WARP of the brush's wobble: the whole of it scalloped
			// the lip and the foot at the wobble's even rhythm (round 2); the tongues break the lip.
			role_slope = mix(role_flat, role_slope, BANK_WARP);
			vec2 hg = shade_field(xz).xy;
			vec2 up_b = hg * inversesqrt(max(dot(hg, hg), 1e-4));
			float bank_t = bank_noise(xz, hg, v_wy, TONGUE_FREQ, 41.0);
			float reach = max(bank_t - TONGUE_AT, 0.0) * (TONGUE_LEN / (1.0 - TONGUE_AT)) - TONGUE_MIN;
			if (reach > 0.0 && field_role(shade_field(xz + up_b * reach)) < BANK_GRASS) {
				role_slope = min(role_slope, 0.28);
			}
			// A bank thinner down its fall line than twice BANK_THIN (grass that far above and below)
			// is grass too: where the cut runs out it ends in a round close, not a thin horn (r3a).
			if (field_role(shade_field(xz + up_b * BANK_THIN)) < BANK_GRASS
					&& field_role(shade_field(xz - up_b * BANK_THIN)) < BANK_GRASS) {
				role_slope = min(role_slope, 0.28);
			}
		}
	}
	float out_k = 0.0;
	float calm = 1.0;
	if (skirt) {
		bool persp_skirt = PROJECTION_MATRIX[3][3] < 0.5;
		float hold_lo = persp_skirt ? 12.0 : 2.0;
		float hold_hi = persp_skirt ? 30.0 : 26.0;
		out_k = smoothstep(hold_lo, hold_hi, out_m + (far_n - 0.5) * 6.0);
		// The outer ground is calmer: fewer marks the farther out.
		calm = 1.0 - 0.7 * smoothstep(persp_skirt ? 10.0 : 0.0, persp_skirt ? 24.0 : 12.0, out_m);
	}
	// The top mark that covers this pixel, in the strokes' own frame (x along, y across).
	vec2 sz = small_zones(xz) * vec2(drift * 0.8, litter * 0.6);
	float path_here = zone(xz).g;
	float best = 0.0;
	vec2 a_k = xz;
	float h_k = 0.5;
	float l_k = 0.0;
	// No marks on a steep face: laid in the map's XZ they stretch down it as smears (the face is
	// the block-in's strata). With the field the limit is the rock line itself, so the rock of a
	// slope is the block-in's and its edge is one contour.
	// Nor inside a village field: its rows are its strokes.
	bool search = brushes_present && marks > 0.0 && px_m <= mark_px.y && role_slope < (fielded ? 0.3 : 0.4) && !field_inner(xz);
	for (int layer = 0; layer < 3 && search; layer++) {
		// The small marks exist only in a drift or litter zone, and not when they are a pixel or two.
		if (layer == 2 && (max(sz.x, sz.y) <= 0.0 || px_m > mark_px.x)) {
			break;
		}
		vec2 cell = layer == 2 ? vec2(1.1, 0.5) : vec2(1.3, 0.55);
		float seed = float(layer) * 40.0;
		float shift = float(layer) * 0.5;
		vec2 c0 = floor(st / cell + shift);
		for (int dy = -1; dy <= 1; dy++) {
			for (int dx = -1; dx <= 1; dx++) {
				vec2 c = c0 + vec2(float(dx), float(dy));
				float h = p_hash(vec3(c.x, 3.0 + seed, c.y));
				float h2 = p_hash(vec3(c.x, 7.0 + seed, c.y));
				float h3 = p_hash(vec3(c.x, 11.0 + seed, c.y));
				// Each mark goes at its own footprint limit: the marks thin out with distance.
				if (px_m > mix(mark_px.x, mark_px.y, fract(h * 3.9 + 0.2))) {
					continue;
				}
				vec2 a_st = (c + 0.5 - shift + (vec2(h2, h3) - 0.5) * 0.7) * cell;
				vec2 a = a_st.x * e1 + a_st.y * e2;
				vec4 za = zone(a);
				bool on_path = za.g > 0.5;
				// A path mark lies over its green neighbors, and the small marks over both.
				float pr = (layer == 2 ? 2.0 : (on_path ? 1.0 : 0.0)) + 0.01 + fract(h * 3.17) * 0.98;
				if (pr < best) {
					continue;
				}
				// No green mark reaches the middle of the path: the band stays whole, its edge brushed.
				if (!on_path && path_here > 0.72) {
					continue;
				}
				// Half the mark's length and width in meters (a path mark is shorter: the band is
				// narrow); the brush fills about two thirds of its square.
				vec2 half_m = layer == 2
					? vec2(0.3, 0.13) * mix(0.5, 1.0, fract(h * 7.3))
					: mix(vec2(0.5, 0.24), vec2(0.8, 0.36), vec2(fract(h * 7.3), fract(h * 13.9)))
						* (on_path ? vec2(0.7, 0.9) : vec2(1.0));
				vec2 quad = half_m / vec2(0.66, 0.7);
				// One hand: every mark lies about one way, each a little off it.
				float ang = (h2 - 0.5) * 0.4;
				vec2 dv = st - a_st;
				dv = vec2(dv.x * cos(ang) + dv.y * sin(ang), -dv.x * sin(ang) + dv.y * cos(ang));
				vec2 uv = dv / quad;
				if (abs(uv.x) > 1.0) {
					continue;
				}
				// The brush shape drawn in to a point at both ends: a lens with the brush's own edge.
				uv.y /= max(1.0 - uv.x * uv.x * 1.5, 0.08);
				if (abs(uv.y) > 1.0) {
					continue;
				}
				uv *= vec2(h3 > 0.5 ? 1.0 : -1.0, fract(h * 5.3) > 0.5 ? 1.0 : -1.0);
				float lod = clamp(log2(px_m * 64.0 / quad.y) - 0.5, 0.0, 5.0);
				float bh = fract(h * 29.3);
				float bl = (layer == 2 || bh < 0.4) ? 0.0 : (bh < 0.8 ? 1.0 : 2.0);
				if (textureLod(brushes, vec3(uv * 0.5 + 0.5, bl), lod).r < 0.5) {
					continue;
				}
				bool keep;
				if (layer == 2) {
					keep = za.g < 0.25 && fract(h * 13.7 + 0.41) < (za.r > 0.5 ? sz.x : sz.y) * calm;
				} else {
					// A mark at a zone's edge always stays; inside a flat area some go.
					bool edge = (za.g > 0.1 && za.g < 0.9) || (za.r > 0.2 && za.r < 0.8);
					keep = fract(h * 17.77 + 0.21) < marks * (edge ? 1.0 : 1.0 - mark_thin) * calm;
				}
				if (keep) {
					best = pr;
					a_k = a;
					h_k = fract(h * 23.17 + 0.4);
					l_k = layer == 2 ? 2.0 : 1.0;
				}
			}
		}
	}
	// A path mark over a patterned path surface goes: its stones, or earth's shelves, are the
	// block-in's (a stroke on earth takes a variant of its own and reads as a hard-edged spot).
	if (best > 1.0 && best < 2.0) {
		int s = path_slot(a_k);
		if (s >= 0 && p_kind[s] > 0) {
			best = 0.0;
		}
	}
	if (best > 0.0) {
		ground_at(a_k, role_slope, h_k, l_k, (fract(h_k * 9.1) - 0.5) * 0.5, px_m, v_wy, vec2(0.0), bank_on, lit, shd, pstep);
	} else {
		ground_at(xz, role_slope, 0.5, 0.0, 0.0, px_m, v_wy, warp * EDGE_REACH, bank_on, lit, shd, pstep);
	}
	// A cliff's top edge (the ground convex, toward a steep drop) takes a lit lip, its foot
	// (concave) a darker one: the mean curvature from the screen derivatives of the normal and
	// the position, about 2 per meter at a terrace's rim, under 0.3 on rolling ground. Only where a
	// steep face is near (the slope, or the slope half a meter on by its own gradient): a shallow
	// crease on a tier's top (two strokes' caps meeting at a notch) bends the normal as fast but
	// barely tilts it, and drew a thin light line there. The lip is a little gold (`cliff_warm`)
	// and under snow takes the meadow's snow as a cap; the foot goes part way to its shade color.
	if (cliff_edge > 0.0 && (fielded || !skirt)) {
		float curv;
		float near;
		float brush = 0.0;
		float lip;
		float foot;
		if (fielded) {
			// From the field the convexity is a smooth function of the map point (no triangle
			// blocks), and it varies slowly: fed to a soft step it drew a gray smudge, a gradient
			// with no shape, and a step firm in value was still a blurred band where the value
			// hung near its threshold. Every factor is a HARD step of the one brush-edged read, so
			// the lip and the foot are flat shapes with brush edges: convex (or concave) enough,
			// on tilted ground, with a steep face near, and not on the face itself (in the map a
			// sheer face is under a texel deep: the convexity read on it flips with the texel
			// grid, and drew a weave of lip and foot down the face).
			curv = fld.z;
			// Not on an earth bank: its lip is its own dark band, and the rock's lit lip and dark
			// foot on its face drew it as a rounded log (round 2).
			near = step(0.2, role_slope) * (1.0 - step(0.55, role_slope)) * step(0.08, slope) * (bank_on ? 0.0 : 1.0);
			lip = step(LIP_CURV, curv) * near;
			// The foot is the face's own lower rim (the rock role). On the meadow or the sand
			// below a bank it was a lone lens of a middle tone under the shade mass and a dark
			// squiggle along the grass's edge, shapes that said nothing about the form (card
			// painter-ground-rocks).
			foot = step(LIP_CURV, -curv) * near * step(0.3, role_slope);
		} else {
			vec3 wpos = vec3(v_xz.x, v_wy, v_xz.y);
			vec3 dpx = dFdx(wpos);
			vec3 dpy = dFdy(wpos);
			curv = (dot(dFdx(n), dpx) + dot(dFdy(n), dpy)) / max(dot(dpx, dpx) + dot(dpy, dpy), 1e-6);
			float slope_grad = (abs(dFdx(slope)) + abs(dFdy(slope))) / max(length(dpx) + length(dpy), 1e-4);
			near = smoothstep(0.12, 0.3, slope + slope_grad * 0.5);
			brush = (p_noise(p * 3.1 + 57.0) - 0.5) * 0.6;
			// The curvature is one value a terrain triangle (the derivative of an interpolated normal), so
			// a band cut on it alone had a hard, triangle-stepped inner edge, a seam between the lip and
			// the top (painter-ground-fire-round3). It only says which side is convex; the band's own
			// edges are feathered on the slope, which runs smoothly over the rim, wobbled by a slow brush.
			float wob = (p_noise(p * 1.3 + 91.0) - 0.5) * 0.08;
			float rim = smoothstep(0.02, 0.2, slope + wob);
			lip = smoothstep(0.3, 0.8, curv + brush) * rim * (1.0 - smoothstep(0.42, 0.72, slope + wob)) * near;
			foot = smoothstep(0.3, 0.8, -curv + brush) * rim * near;
		}
		vec3 warm = vec3(1.0 + cliff_warm * 0.5, 1.0, 1.0 - cliff_warm * 0.5);
		// The lip stays in the shade color, so a ledge's edge reads inside a shade mass; the foot's
		// darker lens there does not (with the field it was a shape with ruled edges in a bank's
		// shade).
		float in_shd = fielded ? 0.0 : 1.0;
		lip_val = fielded ? cliff_edge * lip : 0.0;
		lit *= 1.0 + cliff_edge * lip * warm;
		shd *= 1.0 + cliff_edge * 0.5 * lip * warm;
		lit = mix(lit, shd, foot * cliff_foot);
		shd *= 1.0 - in_shd * foot * cliff_foot * 0.3;
		if (cliff_snow > 0.0) {
			float cap = smoothstep(0.35, 0.65, curv + brush) * (1.0 - smoothstep(0.5, 0.8, slope)) * near;
			cap = floor(cap * 2.0 + 0.5) * 0.5 * cliff_snow;
			float sv = p_noise(p * 0.6 + 41.0);
			lit = mix(lit, role_col(true, 0, sv), cap);
			shd = mix(shd, role_col(false, 0, sv), cap);
		}
	}
	// Two shade values on a cliff, so its shade mass still describes its form (card
	// painter-ground-rocks; owner: "we lose definition of the ledge"): rock that faces up (a ledge's
	// top, the apron inside a cliff's reach) sees the sky and is a step lighter and cooler than the
	// wall's shade. Up-facing is the field's raw steepness under UP_STEEP (the heights as sculpted,
	// not the band-limited form, in which a narrow ledge is part of its cliff), a hard step of the
	// brush-edged read. The meadow's and the sand's shade stay the sheet's: the grass and the
	// flowers that stand on them are toned to it.
	if (fielded) {
		float up = (1.0 - step(UP_STEEP, fld.w)) * step(0.3, role_slope);
		shd = mix(shd, shd * SHADE_SKY, up);
	}
	// The rock face painted as planes (card look-cliffs; owner, board item 52: "A: painted planes in
	// the rock"). Each plane has its own normal, which light()'s terminator reads, so a plane turned
	// from the sun is the shade's violet as a whole; the lit side steps by value as the planes face the
	// sun, so they show under a high sun too. Planes meet in a value step only: a dark seam drawn
	// round a plane read as an inked outline (owner: "the other dark facets with the outlines").
	// The planes stand on the WALL's form, not the pixel's: a riser the tier tool stepped is a stack
	// of small faces and treads, and with each step's own normal every step caught the light and
	// drew a band, a layer cake (round 2, close up). A pixel is inside a wall when the field is steep
	// WALL_R either side of it (across x or across z); there its form is the field's gradient
	// averaged over the four taps, the same for a step's face and its tread. A tread deeper than
	// that, a cliff's top and its foot keep their own form. (Two taps along the field's slope were
	// tried, card look-grazing: they hang off the field's own read, so they cost more, and the walls'
	// planes and shade masses moved.)
	rock_val = fielded ? smoothstep(0.25, 0.4, role_slope) : 0.0;
	// Steep rock reads the sun's shadow map from a point ROCK_LOOKUP_M out along its normal (card
	// look-grazing). The terrain casts with its back faces pushed toward the light (the caster's
	// push_m), and a wall the sun grazes is thin along the ray: its own flutes and steps shaded it in
	// soft diagonal streaks along the light's slant, where a canopy's shadow edge crossed it most of
	// all. That false shadow is a narrow band in the light's view (where a flute's chord along the ray
	// is under the push), so a lookup a few cm off the face is clear of it, while a real shadow moves
	// only ROCK_LOOKUP_M * sqrt(1 - N.L^2) / N.L down the wall, about 0.4 m at N.L 0.15: a canopy's
	// shadow still flows over the rim and down the wall. (0.3 m slid it off the wall; 0.3 m scaled by
	// N.L left a hatch; a smaller caster push left the streaks.) Ground under rock_val 0 reads as before.
	LIGHT_VERTEX = VERTEX + normalize(NORMAL) * (ROCK_LOOKUP_M * rock_val);
	if (fielded && role_slope > 0.3) {
		vec3 ls = normalize(foliage_sun.xyz + vec3(0.0, 1e-4, 0.0));
		vec3 nb = n;
		float zc = fld.z;
		bool in_wall = false;
		if (!skirt && !bank_on) {
			vec4 t0 = shade_field(xz + vec2(WALL_R, 0.0));
			vec4 t1 = shade_field(xz - vec2(WALL_R, 0.0));
			vec4 t2 = shade_field(xz + vec2(0.0, WALL_R));
			vec4 t3 = shade_field(xz - vec2(0.0, WALL_R));
			in_wall = (dot(t0.xy, t0.xy) > 0.6 && dot(t1.xy, t1.xy) > 0.6)
				|| (dot(t2.xy, t2.xy) > 0.6 && dot(t3.xy, t3.xy) > 0.6);
			if (in_wall) {
				// The four taps only: with the pixel's own read a step's face (its across taps on the
				// face) and its tread (on the tread) averaged to different slopes.
				vec2 g = (t0.xy + t1.xy + t2.xy + t3.xy) * 0.25;
				nb = normalize(vec3(-g.x, 1.0, -g.y));
				zc = (t0.z + t1.z + t2.z + t3.z) * 0.25;
			}
		}
		vec3 wp = vec3(xz.x, v_wy, xz.y);
		if (bank_on) {
			// The earth bank's color is set after this block (below): drawn here, what it reads held
			// registers through the planes' peak and slowed all the ground by 0.13 ms (round 2's
			// in-run A/B, the bank never drawn).
		} else if (in_wall || slope >= 0.38) {
			// The cells' borders: a slow warp bends them, a quicker one breaks them.
			// Three noises in all, to keep the rock's cost in budget: the slow warp's third axis is
			// its two others' difference, the quick one a single noise along a fixed slant.
			vec2 wn = vec2(p_noise(wp * 0.9 + 5.0), p_noise(wp * 0.9 + 29.0)) - 0.5;
			float wq = p_noise(wp * 2.3 + 11.0) - 0.5;
			vec3 warp3 = vec3(wn.x, wn.y, wn.x - wn.y) * FACET_WARP + vec3(0.8, -0.5, 0.6) * (wq * FACET_WARP2 * 1.6);
			vec3 ha = facet_cell(wp + warp3);
			vec3 na = facet_normal(nb, ha);
			// A plane tipped up takes the sky. Lit planes are ochre or cream in two steps (a smooth
			// share per plane drew many near-equal panels), the sky's a little creamier.
			float sky = step(0.12, na.y - nb.y);
			vec3 warm = mix(PLANE_OCHRE, PLANE_CREAM, 0.2 + 0.4 * step(0.55, ha.z) + 0.3 * sky);
			vec3 plit = lit * warm * (0.97 + 0.06 * ha.y);
			vec3 pshd = shd * PLANE_VIOLET * (0.9 + 0.16 * ha.z);
			pshd = mix(pshd, pshd * SHADE_SKY, sky);
			// Under a low sun a shade plane turned toward the sun's side takes a rose glow, so a face
			// in its own shade at golden hour carries the light on its planes; not under a high sun.
			vec2 lh = normalize(ls.xz + vec2(1e-4, 0.0));
			float kh = dot(normalize(na.xz + vec2(1e-4, 0.0)), lh) - dot(normalize(nb.xz + vec2(1e-4, 0.0)), lh);
			float low_sun = 1.0 - smoothstep(0.35, 0.55, ls.y);
			pshd = mix(pshd, pshd * SHADE_ROSE, step(PLANE_ROSE_AT, kh) * (1.0 - sky) * low_sun);
			// The warm bounce in the shade low on a wall, where it turns concave into its foot: on
			// half the planes, so it is planes, not a stripe, and 40 % less of it at a low sun.
			vec3 bounce = mix(vec3(1.0), FOOT_BOUNCE, 1.0 - 0.4 * low_sun);
			pshd = mix(pshd, pshd * bounce, step(0.35, -zc) * step(0.5, ha.y));
			// Under a high sun the terminator splits no plane, so the lit side steps too, as a
			// painter separates planes by value: a plane turned round from the sun's side is a half
			// tone, else one facing the sun more than its face is a step lighter. The half tone
			// goes by the turn round the vertical: most planes tip up, and by N.L a high sun lit
			// nearly all of them.
			float ka = dot(na, ls) - dot(nb, ls);
			float half_k = step(kh, -PLANE_HALF_AT);
			plit = mix(plit, plit * PLANE_BRIGHT, step(PLANE_STEP, ka) * (1.0 - half_k));
			// Each turned plane its own value, so two turned neighbors do not merge into one mass.
			vec3 half_col = plit * PLANE_HALF * (1.0 + HALF_VARY * (2.0 * ha.x - 1.0));
			plit = mix(plit, half_col, half_k);
			lit = plit;
			shd = pshd;
			f_n = na;
		} else if (scree_k > 0.0) {
			// The scree: the planes' warm color, paler (a cool gray gravel read as taupe mud close
			// up), and sparse stones (one in some 0.8 m cells, inside its cell, a brush-wobbled
			// outline, its sunward half lighter and the rest a step darker in the same warm hue),
			// gone before they are a few pixels.
			vec3 slit = lit * mix(PLANE_OCHRE, PLANE_CREAM, 0.7) * SCREE_LIFT;
			vec3 sshd = shd * PLANE_VIOLET;
			float fade = 1.0 - step(0.045, px_m);
			vec2 pc = xz / 0.8;
			vec2 ci = floor(pc);
			float ph = p_hash(vec3(ci.x, 61.0, ci.y));
			vec2 pf = (fract(pc) - 0.5 - (vec2(fract(ph * 13.1), fract(ph * 29.7)) - 0.5) * 0.3) * 0.8;
			float r = mix(0.16, 0.28, fract(ph * 7.7));
			float wob = (p_noise(vec3(xz.x, 0.0, xz.y) * 6.0 + 19.0) - 0.5) * 0.3;
			float ell = length(pf * vec2(1.0, 1.3)) / r + wob;
			float stone = step(ell, 1.0) * step(0.62, ph) * fade;
			float away = step(dot(pf, normalize(ls.xz + vec2(1e-4))), -0.1 * r);
			vec3 stone_lit = mix(slit * 1.1, slit * vec3(0.86, 0.8, 0.78), away);
			vec3 stone_shd = mix(sshd * 1.08, sshd * 0.9, away);
			lit = mix(slit, stone_lit, stone);
			shd = mix(sshd, stone_shd, stone);
		} else {
			// A deep tread, a cliff's top, its rim: the planes' warm color and violet shade on its
			// own form, a step lighter or darker by a slow noise, so a long ledge varies along its
			// length instead of running as one band (in the rock's plain color each ledge was a
			// gray-beige band between the warm faces). A noise, not the planes' cells: their search
			// on every ledge pixel cost more than the budget.
			float lv = step(0.5, p_noise(wp * 0.35 + 71.0));
			lit *= mix(PLANE_OCHRE, PLANE_CREAM, 0.25 + 0.4 * lv) * (0.95 + 0.06 * lv);
			shd *= PLANE_VIOLET * (0.92 + 0.12 * lv);
		}
	}
	if (bank_on && role_slope > 0.3) {
		// The earth bank (ground_at() gave it the earth role): one plain mass, its shade keeping the
		// earth's color by day (the lit hue at the shade's value mixed into the mood's pulled shade
		// and turned a little red-violet); at dusk (bank_warm 0) the rock's mauve shade (main's slab
		// before the banks), the mood's own key for a face in shade: the earth's own dusk shade was a
		// plum darker and more saturated than anything near it (round 3, the critic's 7).
		// A darker band under the grass lip (its overhang's shadow: the face whose fall line meets the
		// grass within a reach uphill, on the convex top, so every bank has its lip and a tongue
		// hangs over the band), the reach stretched along the lip by a fall-line noise and broken at a
		// bristle's scale: one even 0.15 m stripe read as a two-tone bank at zoom 7 (polish), and the
		// foot a cooler step. Round 2's band (a step of the role's slope)
		// was too thin to read, its streaks down the fall line read as facet ribbing and its drips did
		// not read at any zoom: gone. The field is read again here, so nothing of the bank is held
		// through the rock's block (drawn there, its state slowed all the ground by 0.13 ms, round 2).
		// Owner's study P5; the carved strips and the painted foot stones were the other arms.
		vec4 hb = shade_field(xz);
		float hz = hb.z;
		vec2 up_c = hb.xy * inversesqrt(max(dot(hb.xy, hb.xy), 1e-4));
		float band = BANK_BAND * mix(0.2, 2.0, bank_noise(xz, hb.xy, v_wy, 1.7, 63.0));
		band += (p_noise(p * 7.0 + 19.0) - 0.5) * 2.0 * BANK_BAND_N;
		float above = field_role(shade_field(xz + up_c * max(band, 0.0)));
		// One plane: lit by a fixed tilt down its fall line, so the whole face takes one value and the
		// terminator crosses the bank only where its facing turns along the path. Set here, not in the
		// bank's test: a normal held through the rock's block slowed all the ground by 0.1 ms (r3f).
		f_n = normalize(vec3(-up_c.x * BANK_TILT, 1.0, -up_c.y * BANK_TILT));
		vec3 el = mix(lit, vec3(lum(lit)), BANK_QUIET);
		vec3 es = mix(shd, el * (lum(shd) / max(lum(el), 1e-4)), BANK_KEEP * bank_warm);
		es *= mix(vec3(1.0), BANK_TINT, bank_warm);
		es = mix(es, role_col(false, 3, 0.5) * PLANE_VIOLET, 1.0 - bank_warm);
		el = mix(el, vec3(lum(el)), BANK_DUSK * (1.0 - bank_warm));
		float under = step(above, 0.3) * step(0.0, hz);
		float foot = step(BANK_FOOT_Z, -hz);
		lit = el * mix(vec3(1.0), BANK_LIP, under) * mix(vec3(1.0), BANK_FOOT, foot);
		shd = es * mix(vec3(1.0), BANK_LIP, under) * mix(vec3(1.0), BANK_FOOT, foot);
	}
	if (ground_grid && fielded && !skirt && !bank_on && role_slope > 0.3) {
		gorge_wall(xz, p, v_wy, lit, shd);
	}
	if (skirt) {
		lit = mix(lit, foot_col, out_k);
		shd = mix(shd, foot_col, out_k);
	}
	}
#endif
#ifdef PAINTER_BAKE_OUT
	// Forward Mobile 3D SubViewports allocate R10G10B10A2 (2-bit alpha), so continuous data stays
	// in RGB: pass 0 writes lit / PCLIP_HDR; pass 1 writes shd / PCLIP_HDR under open sky, or
	// pstep / 4.0 under light pools (where shd is unused), with a 1-bit scree flag in alpha.
	EMISSION = vec3(0.0);
	if (bake_pass == 0) {
		ALBEDO = clamp(lit / PCLIP_HDR, vec3(0.0), vec3(1.0));
		ALPHA = 1.0;
	} else {
		ALBEDO = lp_is_enclosed()
			? vec3(clamp(pstep * 0.25, 0.0, 1.0))
			: clamp(shd / PCLIP_HDR, vec3(0.0), vec3(1.0));
		ALPHA = step(0.5, scree_flag);
	}
#else
	// Live weather surface response applied post-clipmap (never invalidates baked clipmap strips):
	// subtle rain value-deepening on soil/stone/grass and gentle snow dusting on upward surfaces.
	if (!skirt && room_cut.z <= 0.0 && !lp_is_enclosed()) {
		float w_rain = clamp(weather_surface.x, 0.0, 1.0);
		if (w_rain > 0.001) {
			float wet_deep = w_rain * mix(0.24, 0.16, rock_val);
			vec3 wet_mul = mix(vec3(1.0), vec3(0.76, 0.80, 0.88), wet_deep);
			lit *= wet_mul;
			shd *= mix(vec3(1.0), vec3(0.74, 0.78, 0.88), wet_deep * 1.05);
		}
		float w_snow = clamp(weather_surface.y, 0.0, 1.0);
		if (w_snow > 0.001) {
			float dust_n = (p_noise(p * 0.55 + vec3(37.0, 11.0, 19.0)) - 0.5) * 0.18;
			float dust_up = smoothstep(0.56, 0.88, normalize(f_n).y + dust_n);
			float dust_k = w_snow * dust_up * 0.72;
			lit = mix(lit, vec3(0.84, 0.88, 0.94), dust_k);
			shd = mix(shd, vec3(0.32, 0.38, 0.56), dust_k);
		}
	}
	vec3 glow_em = vec3(0.0);
	if (fire_present != 0 && !skirt) {
		glow_em = burn_ground(xz, p, TIME, lit, shd);
	}
	// Suppress baked fire glow_em ONLY in enclosed repaint mode (mode 1), NEVER in open-sky
	// additive mode (mode 2), so glowing fire coal fissures shine right under warm outdoor pools.
	EMISSION = lp_is_enclosed() ? vec3(0.0) : glow_em;
	f_lit = lit;
	f_shd = shd;
	f_edge = vec4(p_noise(p * 0.55 + 71.0), pstep, rock_val, lip_val);
#ifdef PAINTER_DAB
	vec3 contact = contact_at(p, xz, dab);
#else
	vec3 contact = contact_at(p, xz);
#endif
	// The pool and the seam lie on the ground a thing stands on, not down the face below it: the
	// occlusion field is a plan view, so under stones on a ledge they ran down the wall as a tall
	// dark block that joined the ledge, the wall and the stones into one shape (card
	// painter-ground-rocks). The face is the brush-edged read's, the step that keeps the lip off it.
	float on_ground = fielded ? 1.0 - step(0.55, role_slope) : 1.0;
	f_occ = vec4(
		contact.x * on_ground,
		contact.y * on_ground,
		contact.z,
		(cut_amp > 0.0 ? be_cut(st) * cut_amp : 0.0) - cast_end
	);
	if (room_cut.z > 0.0) {
		// The enclosed floor (room_ink.gdshaderinc): the rock's top and the cut are flat ink,
		// unlit, and the skirt round the map is the block's dark side. A dab above the ink is
		// dropped (the ink covers it).
		// The block's outer side face (steep, facing out, within SIDE_REACH_M of the board's edge: the
		// fill's rim leaves it about 0.5-0.75 m in, sloped over a cell) and the rim at its foot are the
		// block's dark side as well, a step darker than the top: drawn as ground they read as a band of
		// day-coloured floor past the board's edge.
		vec3 side_n = normalize(v_n);
		vec2 near_edge = sign(xz) * step(half_extent - vec2(SIDE_REACH_M), abs(xz));
		bool below_top = v_wy < ink_y() - INK_RIM_M;
		bool on_rim = any(greaterThan(abs(xz), half_extent - vec2(BOARD_RIM_M)));
		bool out_face = side_n.y < 0.6 && dot(side_n.xz, near_edge) > 0.5;
		bool dark_side = skirt || (below_top && (on_rim || out_face));
		float ink_a = dark_side ? 1.0 : 0.0;
		vec3 ink = dark_side ? INK_COL * SIDE_DARK : ink_at(xz, v_wy, ink_a);
		if (ink_a > 0.0) {
			ALBEDO = vec3(0.0);
			EMISSION = ink;
		}
	}
#endif
}

#ifndef PAINTER_BAKE_OUT
// 2-octave painterly Voronoi cellular webbing for shallow submerged beds (depth 0.05..1.5 m),
// evaluated live in light() so it fades naturally with depth & cast shadows, is gated off on Low
// quality (water_quality_skip_fine_detail), needs 0 new Metal varyings and zero screen-texture copies.
float caustic_cell(vec2 q) {
	vec2 b = floor(q);
	vec2 f = q - b;
	float d1 = 8.0;
	float d2 = 8.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 c = b + g;
			vec2 r = g + vec2(be_hash(c + vec2(13.7, 5.1)), be_hash(c + vec2(29.3, 41.9))) * 0.72 + 0.14 - f;
			float d = dot(r, r);
			if (d < d1) {
				d2 = d1;
				d1 = d;
			} else if (d < d2) {
				d2 = d;
			}
		}
	}
	return 1.0 - smoothstep(0.04, 0.26, sqrt(d2) - sqrt(d1));
}

float shallow_caustics(vec2 xz, float t) {
	float o1 = caustic_cell(xz * 0.85 + vec2(t * 0.18, t * 0.11));
	vec2 r2 = vec2(xz.x * 0.8660254 - xz.y * 0.5, xz.x * 0.5 + xz.y * 0.8660254);
	float o2 = caustic_cell(r2 * 1.45 - vec2(t * 0.14, -t * 0.19));
	float web = clamp(o1 * 0.65 + o2 * 0.55, 0.0, 1.0);
	return smoothstep(0.28, 0.72, web);
}

void light() {
	if (LIGHT_IS_DIRECTIONAL) {
		vec3 lw = normalize((INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
		// One flat shade color behind a firm edge: the step sits in the middle of the penumbra.
		// On steep rock the edge is soft instead (card look-cliffs; owner, 2026-11-30: "the weirdly
		// dithered shadows are showing up on the cliff faces"): the sun's soft filter turns its
		// sample disc per pixel, so across the penumbra ATTENUATION is a dither, and the firm step
		// drew it as a hatched, saw-toothed band 10 to 15 px wide along a tree's shadow on a wall
		// (main's too; the warm rock under a violet shade showed it more). There the step reads the
		// mean over the pixel's 2x2 quad (fine derivatives: the pair's difference, half of it toward
		// the pair's middle, across and then down) and is wide, so the filter's noise averages into
		// a soft, clean edge. The sun's filter and blur stay as they are; flat ground keeps its firm
		// edge.
		vec2 par = mod(floor(FRAGCOORD.xy), 2.0);
		float a_row = ATTENUATION + dFdxFine(ATTENUATION) * (0.5 - par.x);
		float a_quad = a_row + dFdyFine(a_row) * (0.5 - par.y);
		float att = mix(ATTENUATION, a_quad, f_edge.z);
		float cast_w = 0.06 + 0.16 * f_edge.z;
		float cast = 1.0 - smoothstep(0.5 - cast_w + f_occ.w, 0.5 + cast_w + f_occ.w, att);
		// The terminator is RELATIVE (card painter-ground-robust): ground that faces the sun under
		// TURN_REL of what level ground does (rel = N.L / L.y) is shade by its form, one firm step
		// wobbled by the brush. Relative to level ground, so a level meadow is lit at every sun
		// height and a bank turned from a low sun goes into shade as a whole mass. Ground near
		// edge-on to the sun is where a shadow map stripes and stipples (its texels stretch by
		// 1 / N.L): that ground is inside the form's shade here, and the terrain casts with its
		// back faces only (AuthoredTerrain.set_back_caster), so ground that faces the sun is never
		// shadowed by its own surface and the map is read plainly everywhere else.
		// The normal is the field's brush-edged read (fragment()), so the step is hard: its edge
		// is a brush's, not a gradient where the form turns slowly.
		float nl = dot(normalize(f_n), lw);
		float rel = nl / max(lw.y, 0.05);
		// TURN_REL, or TURN_NL as a share of level ground's light where that is more (a low sun).
		float turn = max(TURN_REL, TURN_NL / max(lw.y, 0.05));
		float turned = shade_present && !world_frame
			? step(rel + (f_edge.x - 0.5) * 0.15, turn)
			: 1.0 - smoothstep(turn - 0.03, turn + 0.03, rel + (f_edge.x - 0.5) * 0.15);
		float shade = mix(1.0, max(cast, turned), key_lit);
		// The enclosed floor lies under the rock, which the sun never crosses: its floors draw lit, in
		// their surfaces' own tones, with no cast shadow and no occlusion pool or seam (a token's sun
		// shadow and the occlusion round it read as a blue puddle on a blue-grey ashlar); a rock face
		// keeps its form's turn.
		float room_floor = 0.0;
		if (room_cut.z > 0.0 && v_wy < ink_y() - INK_RIM_M) {
			room_floor = 1.0 - smoothstep(0.2, 0.5, 1.0 - normalize(f_n).y);
			shade = mix(1.0, turned, key_lit) * (1.0 - room_floor);
		}
		// The form's aspect (card look-relief): the landform's normal (the pixel's own on a steep face
		// the landform falls with) along the sun's bearing. A side facing the sun takes a warm step up;
		// a side facing away, short of the terminator, goes part way to its shade color. So a hill
		// shows its two sides as masses and a riser or a gorge wall its lit and its shaded face, at
		// every hour; the edges are graded and wobbled by the brush. The lit step is a hue at a pinned
		// value, the turned side the shade's own color cooled and raised, both grown on ground that is
		// not rock (more at home zoom); inside the shade a face turned away takes a deep tone that
		// darkens as it turns further (lavender on rock at a low sun, burnt sienna under a high one,
		// teal-green on gentle ground) and a steep face near side-on to a low sun glows rose.
		vec3 lit_c = f_lit;
		vec3 shd_c = f_shd;
		float sun_h = length(lw.xz);
		if (relief_on > 0.0 && form_present && shade_present && !world_frame && sun_h > 0.05) {
			vec3 nfb = normalize(vec3(-f_form.x, 1.0, -f_form.y));
			vec3 nb = normalize(mix(nfb, normalize(f_n), f_form.z));
			float asp = dot(nb.xz, lw.xz / sun_h) + (f_edge.x - 0.5) * RELIEF_EDGE;
			float low = 1.0 - smoothstep(RELIEF_LOW_Y.x, RELIEF_LOW_Y.y, lw.y);
			float steep = smoothstep(RELIEF_STEEP, RELIEF_STEEP + RELIEF_OWN_W, 1.0 - nb.y);
			// How far the ground itself falls as the landform does: its own slope along the
			// landform's fall, as a share of the landform's.
			float agree = dot(normalize(f_n).xz, nfb.xz) / max(dot(nfb.xz, nfb.xz), 1e-5);
			// Gentle ground that does not follow its landform takes none of the turned side's steps
			// (RELIEF_FOLLOW; card look-relief-polish): the low passes tilt the flat grass beside a
			// channel or a pond, and there the steps drew soft dark and cool patches with no shape. A
			// steep face is its own. The lit side's step is not gated: on a flat top beside a fall
			// (the gorge's plateau at dusk) it is the broad golden light, and gated it went khaki.
			float follow = mix(smoothstep(RELIEF_FOLLOW.x, RELIEF_FOLLOW.y, agree), 1.0, steep);
			float rk = key_lit * relief_on * follow;
			float rk_lit = key_lit * relief_on;
			// Bare ground (rock, and earth or sand: red over green in its lit color, RELIEF_BARE)
			// takes rock's family: the sienna noon half-tone and shade, and on a crest (the cliff's
			// lip) the amber dusk lift. Keyed on the slope's rock role alone, a riser's dirt lobe and a
			// path's edge took grass's cool half-tone (dusty rose-taupe) and its orange dusk lift (a
			// rim light); the amber held on every warm lit color turned a golden plateau mustard.
			float red = (f_lit.r - f_lit.g) / max(f_lit.r, 1e-3);
			float bare_c = smoothstep(RELIEF_BARE.x, RELIEF_BARE.y, red);
			float bare = max(f_edge.z, bare_c);
			float bare_crest = max(f_edge.z, bare_c * step(0.01, f_edge.w));
			// The view's height in meters (an orthographic camera's size; a perspective one counts as
			// far): the gain on ground that is not rock.
			float view_h = PROJECTION_MATRIX[3][3] > 0.5 ? 2.0 / abs(PROJECTION_MATRIX[1][1]) : RELIEF_FAR_H.y;
			float far = smoothstep(RELIEF_FAR_H.x, RELIEF_FAR_H.y, view_h);
			float gain = (1.0 - f_edge.z) * mix(RELIEF_GAIN, RELIEF_GAIN_FAR, far) * mix(1.0, RELIEF_GAIN_LOW, low);
			// Only where the ground itself falls as the landform does (a hill's side, a bank): a
			// channel's low pass reaches the flat grass beside it, where the gain drew dark smudges.
			gain *= smoothstep(RELIEF_AGREE.x, RELIEF_AGREE.y, agree);
			float toward = smoothstep(RELIEF_T0, RELIEF_T1, asp) * rk_lit;
			float away = smoothstep(RELIEF_T0, RELIEF_T1, -asp) * rk;
			// The relief is a crest's light: the cliff's lit lip (fragment()) steps back, since its
			// lift and gold under the relief's own steps drew a lime rim along a grass crest and an
			// acid strip where the steps were near nothing.
			vec3 lip_k = 1.0 + f_edge.w * vec3(1.0 + cliff_warm * 0.5, 1.0, 1.0 - cliff_warm * 0.5);
			vec3 base = mix(f_lit, f_lit / lip_k, key_lit * min(relief_on, 1.0));
			float l_lit = lum(base);
			float l_shd = lum(f_shd);
			vec3 w_hue = mix(mix(RELIEF_WARM, RELIEF_WARM_LOW, low), RELIEF_WARM_AMBER, low * bare_crest);
			w_hue = mix(vec3(1.0), w_hue, mix(relief_warm_green, 1.0, max(bare, low)));
			vec3 warm = base * pow(w_hue, vec3(1.0 + 0.5 * gain));
			float lift = mix(RELIEF_LIFT, RELIEF_LIFT_LOW, low) * (1.0 + gain);
			warm *= l_lit * (1.0 + lift) / max(lum(warm), 1e-4);
			float sienna = bare * (1.0 - low);
			vec3 cool = mix(mix(RELIEF_COOL, RELIEF_SIENNA, sienna), RELIEF_COOL_GREEN, gain);
			vec3 half_c = mix(base, f_shd * cool, RELIEF_HUE);
			half_c = max(mix(vec3(lum(half_c)), half_c, RELIEF_SAT), vec3(0.0));
			float half_v = mix(mix(RELIEF_HALF, RELIEF_HALF_LOW, low), RELIEF_HALF_GREEN, gain);
			half_c *= mix(l_lit, l_shd, half_v) / max(lum(half_c), 1e-4);
			lit_c = mix(mix(base, warm, toward), half_c, away);
			// Inside the shade a steep face is one of three planes by how far it turns from the sun:
			// rose side-on (a low sun), the deep tone past RELIEF_PLANE.x and a step darker past .y;
			// gentle ground grades into its teal over RELIEF_DEEP.
			float p1 = smoothstep(RELIEF_PLANE.x - RELIEF_PLANE_W, RELIEF_PLANE.x + RELIEF_PLANE_W, -asp);
			float p2 = smoothstep(RELIEF_PLANE.y - RELIEF_PLANE_W, RELIEF_PLANE.y + RELIEF_PLANE_W, -asp);
			float deep = mix(smoothstep(RELIEF_DEEP.x, RELIEF_DEEP.y, -asp) * RELIEF_DEEP_FLAT, p1, steep);
			deep *= rk * mix(RELIEF_DEEP_NOON, 1.0, low);
			vec3 lav = f_shd * mix(mix(RELIEF_SIENNA, RELIEF_LAV, low), RELIEF_TEAL, (1.0 - steep) * (1.0 - sienna));
			lav *= l_shd * mix(RELIEF_LAV_V.x, RELIEF_LAV_V.y, p2 * steep) / max(lum(lav), 1e-4);
			float glow = (1.0 - p1) * low * rk * steep;
			shd_c = mix(mix(f_shd, f_shd * RELIEF_GLOW, glow), lav, deep);
		}
		if (!lp_is_enclosed() && key_lit > 0.01 && shade < 0.99 && !skirt) {
			float cs = cloud_shadow_factor(v_xz);
			if (cs > 0.0) {
				lit_c = mix(lit_c, shd_c, cs * key_lit);
			}
		}
		vec3 col = mix(lit_c, shd_c, shade);
		// Contact occlusion (card painter-tree-ground): what stands on the ground shuts out the sky,
		// not the sun, so the pool is a step below the shade color (a little cooler) and only where
		// the ground is already in shade: each shadow is darkest at its root, and the sunlit ground
		// beside a trunk stays lit (a pool there read as a second light). The seam at a foot leans
		// toward the soil, full in the shade and lighter in the sun; a token's feet stand on a deeper
		// disc still (f_tok).
		if (lp_is_enclosed()) {
			// Under the light pools (light_pool.gdshaderinc) the ground is the room's palette by its
			// own value, and its contact is a step deeper and a little cooler at every foot, most in
			// the room's shade. A path pattern's own step (f_edge.y: a stone's value and its joint's
			// deeper shade) is laid on after the palette: inside the palette a floor brighter than
			// the value scale's ceiling (a stated day tone) clamps stone and joint to one value.
			vec4 lp = lp_read(vec3(v_xz.x, v_wy, v_xz.y), f_n);
			// An enclosed floor's own hue is moved ROOM_FLOOR_OWN_SHADE of the way to the room's shade
			// hue (its value kept), so an unlit blue-slate ashlar keeps the room's indigo where it
			// would read a saturated royal blue.
			vec3 own = f_lit / f_edge.y;
			vec3 shade_hue = lp_unit(lp_lin(light_pool_shade.rgb)) * lum(own);
			own = mix(own, shade_hue, ROOM_FLOOR_OWN_SHADE * room_floor);
			col = lp_room_to(lp, own, 1.0, mix(LP_VALUE_RANGE.y, LP_FLOOR_VALUE_MAX, room_floor)) * f_edge.y;
			float rs = 1.0 - lp_bands(lp.a).x;
			col = mix(col, col * vec3(0.62, 0.66, 0.85), max(f_occ.x * rs, f_occ.y * mix(0.6, 1.0, rs)));
			col *= mix(vec3(1.0), vec3(0.7, 0.74, 0.88), f_occ.z);
			// A token's two shadows (PoolTokenShadows), in one violet: the room's shade tone leaning
			// toward the pool's outer-ring hue (LP_TOK_VIOLET). Its contact shadow is a soft ellipse on
			// its collision box, turned with its body (tok_body) and leaning a little away from the
			// source that lights its feet most. Its cast shadow, where the pool reaches, is a tongue
			// about one footprint wide from the contact's outer edge on, away from that source, fading
			// to nothing at its tip. How far both take the floor toward the violet follows the
			// floor's own light (LP_TOK_DEPTH): all the way in shade, about half in a bright pool, so
			// the pool still glows through as a dusky rose.
			if (tok_grid_present || tok_n > 0) {
				float contact_k = 0.0;
				float cast_k = 0.0;
				bool any_tok = false;
				if (tok_grid_present) {
					ivec4 s0 = tok_tile_slots(v_xz, 0);
					if (s0.x > 0) {
						any_tok = true;
						for (int half_i = 0; half_i < 2; half_i++) {
							ivec4 slots = half_i == 0 ? s0 : tok_tile_slots(v_xz, 1);
							for (int k = 0; k < 4; k++) {
								int idx = tok_slot_at(slots, k);
								if (idx <= 0) {
									break;
								}
								vec4 t = texelFetch(tok_data, ivec2(0, idx - 1), 0);
								vec4 c = texelFetch(tok_data, ivec2(1, idx - 1), 0);
								vec4 b = texelFetch(tok_data, ivec2(2, idx - 1), 0);
								float r = max(t.z, 0.05);
								float on_foot = 1.0 - smoothstep(0.35 + r, 0.9 + r, abs(v_wy - t.w));
								vec2 ax = b.z > 0.0 ? b.xy : vec2(1.0, 0.0);
								vec2 half_ext = b.z > 0.0 ? b.zw : vec2(r);
								float foot = min(half_ext.x, half_ext.y);
								half_ext *= mix(LP_TOK_SMALL.x, 1.0, smoothstep(LP_TOK_SMALL.y, LP_TOK_SMALL.z, foot));
								vec2 rel = v_xz - t.xy;
								float len = length(c.xy);
								vec2 dir = len > 0.01 ? c.xy / len : vec2(0.0);
								vec2 lean = rel - dir * (LP_TOK_LEAN * foot);
								vec2 e = vec2(dot(lean, ax), dot(lean, vec2(-ax.y, ax.x))) / half_ext;
								float contact = (1.0 - smoothstep(LP_TOK_CONTACT.x, LP_TOK_CONTACT.y, length(e))) * tok_pool.x;
								if (c.w > 0.0 && len > 0.01) {
									vec2 de = vec2(dot(dir, ax), dot(dir, vec2(-ax.y, ax.x))) / half_ext;
									float root = LP_TOK_LEAN * foot + LP_TOK_CONTACT.y / max(length(de), 1.0e-3);
									float u = (dot(rel, dir) - root) / len;
									float across = abs(dot(rel, vec2(-dir.y, dir.x))) / (foot * mix(LP_TOK_CAST_WIDTH.x, LP_TOK_CAST_WIDTH.y, clamp(u, 0.0, 1.0)));
									float tongue = (1.0 - smoothstep(0.5, 1.0, across)) * smoothstep(LP_TOK_CAST_FADE.x, LP_TOK_CAST_FADE.y, u) * (1.0 - smoothstep(LP_TOK_CAST_FADE.z, 1.0, u));
									cast_k = max(cast_k, tongue * c.w * tok_pool.y * on_foot);
								}
								contact_k = max(contact_k, contact * on_foot);
							}
							if (half_i == 0 && s0.w <= 0) {
								break;
							}
						}
					}
				} else {
					any_tok = true;
					for (int i = 0; i < tok_n; i++) {
						vec4 t = tok[i];
						vec4 b = tok_body[i];
						// Only the ground near the feet's height, with a tolerance that grows with the token's
						// size, since the feet's height comes from the model's bounds.
						float r = max(t.z, 0.05);
						float on_foot = 1.0 - smoothstep(0.35 + r, 0.9 + r, abs(v_wy - t.w));
						// The body's axes and half extents; a token without a box is a disc of its radius.
						vec2 ax = b.z > 0.0 ? b.xy : vec2(1.0, 0.0);
						vec2 half_ext = b.z > 0.0 ? b.zw : vec2(r);
						float foot = min(half_ext.x, half_ext.y);
						// A small figure's box is wider than its body: its contact draws on a smaller ellipse.
						half_ext *= mix(LP_TOK_SMALL.x, 1.0, smoothstep(LP_TOK_SMALL.y, LP_TOK_SMALL.z, foot));
						vec2 rel = v_xz - t.xy;
						vec4 c = tok_cast[i];
						float len = length(c.xy);
						vec2 dir = len > 0.01 ? c.xy / len : vec2(0.0);
						vec2 lean = rel - dir * (LP_TOK_LEAN * foot);
						vec2 e = vec2(dot(lean, ax), dot(lean, vec2(-ax.y, ax.x))) / half_ext;
						float contact = (1.0 - smoothstep(LP_TOK_CONTACT.x, LP_TOK_CONTACT.y, length(e))) * tok_pool.x;
						if (c.w > 0.0 && len > 0.01) {
							// The contact's outer edge along the cast's direction, from the token's centre.
							vec2 de = vec2(dot(dir, ax), dot(dir, vec2(-ax.y, ax.x))) / half_ext;
							float root = LP_TOK_LEAN * foot + LP_TOK_CONTACT.y / max(length(de), 1.0e-3);
							float u = (dot(rel, dir) - root) / len;
							float across = abs(dot(rel, vec2(-dir.y, dir.x))) / (foot * mix(LP_TOK_CAST_WIDTH.x, LP_TOK_CAST_WIDTH.y, clamp(u, 0.0, 1.0)));
							float tongue = (1.0 - smoothstep(0.5, 1.0, across)) * smoothstep(LP_TOK_CAST_FADE.x, LP_TOK_CAST_FADE.y, u) * (1.0 - smoothstep(LP_TOK_CAST_FADE.z, 1.0, u));
							cast_k = max(cast_k, tongue * c.w * tok_pool.y * on_foot);
						}
						contact_k = max(contact_k, contact * on_foot);
					}
				}
				if (any_tok && (contact_k > 0.0 || cast_k > 0.0)) {
					vec3 shade_tone = lp_room(vec4(lp.rgb, 0.0), f_lit / f_edge.y) * f_edge.y;
					vec3 ring = lp_unit(lp_lin(lp_mid_of(lp.rgb))) * lp_luma(shade_tone);
					vec3 violet = mix(shade_tone, ring, LP_TOK_VIOLET);
					float bright = smoothstep(LP_TOK_DEPTH.x, LP_TOK_DEPTH.y, lp_luma(col));
					float depth = mix(1.0, LP_TOK_DEPTH.z, bright);
					// The cast never goes below the violet itself, so past the pool's edge, where the
					// floor is already the room's shade, it fades out instead of blackening the shade.
					col = mix(col, min(col, violet), clamp(cast_k, 0.0, 1.0) * depth);
					vec3 tone = min(col, violet * mix(LP_TOK_CONTACT.z, 1.0, bright));
					col = mix(col, tone, clamp(contact_k, 0.0, 1.0) * depth);
				}
			}
		} else if (f_occ.x > 0.0 || f_occ.y > 0.0 || f_occ.z > 0.0) {
			float lr = lum(f_shd) / max(lum(f_lit), 0.001);
			vec3 deep = mix(f_lit, f_shd, occ_tint.a) * occ_k.z * occ_tint.rgb;
			vec3 deeper = f_shd * occ_k.z * SHADE_DEEP * occ_tint.rgb;
			vec3 soil = mix(deep, litter_col * lr * occ_k.z, occ_k.w);
			vec3 soil_shd = mix(deeper, litter_col * lr * occ_k.z * SHADE_DEEP, occ_k.w * 0.6);
			col = mix(col, deeper, f_occ.x * shade);
			col = mix(col, mix(soil, soil_shd, shade), f_occ.y * mix(SEAM_LIT, 1.0, shade) * (1.0 - room_floor));
			col *= mix(vec3(1.0), vec3(0.74, 0.84, 0.8), f_occ.z);
		}
		// A token's seat under a shadowless open sky (tok_seat): a soft ellipse on its collision
		// box, turned with its body, taking the ground a step darker and cooler in its own hue, so
		// a small token reads as standing on the ground with no cast shadow to tie it there.
		if (!lp_is_enclosed() && tok_seat > 0.0) {
			float seat = 0.0;
			if (tok_grid_present) {
				ivec4 s0 = tok_tile_slots(v_xz, 0);
				if (s0.x > 0) {
					for (int half_i = 0; half_i < 2; half_i++) {
						ivec4 slots = half_i == 0 ? s0 : tok_tile_slots(v_xz, 1);
						for (int k = 0; k < 4; k++) {
							int idx = tok_slot_at(slots, k);
							if (idx <= 0) {
								break;
							}
							vec4 t = texelFetch(tok_data, ivec2(0, idx - 1), 0);
							vec4 b = texelFetch(tok_data, ivec2(2, idx - 1), 0);
							float r = max(t.z, 0.05);
							float on_foot = 1.0 - smoothstep(0.35 + r, 0.9 + r, abs(v_wy - t.w));
							vec2 ax = b.z > 0.0 ? b.xy : vec2(1.0, 0.0);
							vec2 half_ext = b.z > 0.0 ? b.zw : vec2(r);
							vec2 rel = v_xz - t.xy;
							vec2 e = vec2(dot(rel, ax), dot(rel, vec2(-ax.y, ax.x))) / half_ext;
							seat = max(seat, (1.0 - smoothstep(TOK_SEAT_EDGE.x, TOK_SEAT_EDGE.y, length(e))) * on_foot);
						}
						if (half_i == 0 && s0.w <= 0) {
							break;
						}
					}
				}
			} else {
				for (int i = 0; i < tok_n; i++) {
					vec4 t = tok[i];
					vec4 b = tok_body[i];
					float r = max(t.z, 0.05);
					float on_foot = 1.0 - smoothstep(0.35 + r, 0.9 + r, abs(v_wy - t.w));
					vec2 ax = b.z > 0.0 ? b.xy : vec2(1.0, 0.0);
					vec2 half_ext = b.z > 0.0 ? b.zw : vec2(r);
					vec2 rel = v_xz - t.xy;
					vec2 e = vec2(dot(rel, ax), dot(rel, vec2(-ax.y, ax.x))) / half_ext;
					seat = max(seat, (1.0 - smoothstep(TOK_SEAT_EDGE.x, TOK_SEAT_EDGE.y, length(e))) * on_foot);
				}
			}
			col = mix(col, col * TOK_SEAT_TONE, clamp(seat * tok_seat, 0.0, 1.0));
		}
		// Painterly 2-octave shallow bed caustics where submerged (depth 0.05..1.5 m), fading with
		// depth & cast shadows and gated off on Low quality (0 new varyings, no screen-texture copy).
		if (!water_quality_skip_fine_detail && (water_present || grid_wd_on) && !skirt
				&& !lp_is_enclosed() && key_lit > 0.01 && shade < 0.92) {
			vec2 wd_s = (v_xz - layer_grid_origin) / layer_grid_step;
			float depth_b = grid_wd_on
				? grid_wd_at(wd_s).b * grid_wd_reveal(v_xz)
				: textureLod(water_weights, (wd_s + 0.5) / vec2(textureSize(water_weights, 0)), 0.0).b;
			float depth_m = depth_b * 2.55;
			if (depth_m > 0.05 && depth_m < 1.5) {
				float depth_k = smoothstep(0.05, 0.22, depth_m) * (1.0 - smoothstep(0.65, 1.5, depth_m));
				float sun_k = (1.0 - shade) * key_lit * smoothstep(0.12, 0.45, lw.y);
				float up_k = smoothstep(0.3, 0.75, normalize(f_n).y);
				float caust_k = depth_k * sun_k * up_k;
				if (caust_k > 0.005) {
					float caust = shallow_caustics(v_xz, TIME);
					col += col * vec3(0.38, 0.46, 0.42) * (caust * caust_k);
				}
			}
		}
		// Authoring-only zero-CPU live GPU contour & slope overlay (always 0 in Playing mode,
		// excluded from PAINTER_BAKE_OUT, 0 new Metal varyings).
		if (contour_overlay_mode > 0 && !skirt) {
			if ((contour_overlay_mode & 2) != 0) {
				// Slope walkability tint: < 35 deg (cos > 0.819) green, 35..50 deg amber, > 50 deg (cos < 0.643) cliff red.
				float ny = clamp(normalize(f_n).y, 0.0, 1.0);
				float cliff_k = 1.0 - smoothstep(0.60, 0.67, ny);
				float steep_k = (1.0 - smoothstep(0.79, 0.85, ny)) * (1.0 - cliff_k);
				float walk_k = smoothstep(0.79, 0.85, ny);
				vec3 slope_tint = walk_k * vec3(0.18, 0.62, 0.28)
					+ steep_k * vec3(0.86, 0.62, 0.14)
					+ cliff_k * vec3(0.82, 0.20, 0.16);
				col = mix(col, slope_tint, 0.34);
			}
			if ((contour_overlay_mode & 1) != 0) {
				// Iso-height contours: major at contour_step_m, minor at 0.5 * contour_step_m.
				// Gate opacity on fwidth(v_wy) so flat plateaus sitting on k * contour_step_m
				// (such as flat y = 0 maps and Tier tops) never flood solid charcoal.
				float step_m = max(contour_step_m, 0.1);
				float half_step = step_m * 0.5;
				float raw_fw = fwidth(v_wy);
				float slope_vis = smoothstep(0.0005, 0.004, raw_fw);
				float fw = max(raw_fw, 0.004);
				float major_d = abs(fract(v_wy / step_m + 0.5) - 0.5) * step_m;
				float minor_d = abs(fract(v_wy / half_step + 0.5) - 0.5) * half_step;
				float major_line = 1.0 - smoothstep(fw * 0.65, fw * 1.65, major_d);
				float minor_line = (1.0 - smoothstep(fw * 0.45, fw * 1.25, minor_d)) * (1.0 - major_line);
				float contour_a = clamp(major_line * 0.68 + minor_line * 0.28, 0.0, 0.72) * slope_vis;
				col = mix(col, vec3(0.06, 0.05, 0.04), contour_a);
			}
		}
		if (!lp_is_enclosed() && !skirt) {
			// Muted painterly wet sheen on slopes/cobblestones during rain (0 pre-pass writes).
			float w_rain = clamp(weather_surface.x, 0.0, 1.0);
			if (w_rain > 0.001) {
				vec3 n_ws = normalize(f_n);
				vec3 v_ws = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
				float fres = pow(1.0 - clamp(dot(n_ws, v_ws), 0.0, 1.0), 3.0);
				float spec = pow(max(dot(n_ws, normalize(v_ws + lw)), 0.0), 12.0) * (1.0 - shade) * key_lit;
				float sheen_mask = smoothstep(0.30, 0.85, n_ws.y) * (0.55 + 0.45 * f_edge.x);
				col += vec3(0.14, 0.17, 0.24) * (fres * 0.22 + spec * 0.20) * (w_rain * sheen_mask);
			}
			// Open-sky dusk/night additive warm-lift pools (mode 2).
			if (lp_is_outdoor()) {
				vec4 olp = lp_read(vec3(v_xz.x, v_wy, v_xz.y), f_n);
				col = lp_outdoor_lift(col, olp, v_xz, f_lit, 1.0);
			}
			// Rare atmospheric distant storm lightning sheet flash (gated off under Reduce Motion).
			float w_flash = clamp(weather_surface.z, 0.0, 1.0);
			if (w_flash > 0.001) {
				float up_k = smoothstep(0.05, 0.85, normalize(f_n).y);
				col += (f_lit * 0.45 + vec3(0.10, 0.13, 0.20)) * (w_flash * 0.30 * up_k);
			}
		}
		DIFFUSE_LIGHT += painter_air_apply(col, vec3(v_xz.x, v_wy, v_xz.y), INV_VIEW_MATRIX, PROJECTION_MATRIX);
	}
}
#endif
