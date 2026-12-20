// The stage table (card terraform-p1-stages, 2026-11-22; docs/systems/terraform.md "The stage
// chain"): every stage of the derive in run order, with the arrays it reads and writes and its
// halo. TerraDerive::derive() loops over STAGES[] and takes each stage's region from its row: the
// change in its per-sample reads grown by its halo, plus the change in its input and record reads
// (already in samples), plus the seeds its own solve adds. This is the only place a halo is
// declared; the bodies take their reach from the parameters just above the table, and a
// static_assert proves the order (every read is an input or written by an earlier stage, every
// array written by exactly one stage).
#pragma once

#include <cstdint>

#include "terra_core.h"

namespace terra {

/// Every array the stages read or write: the inputs (the primitive groups and the ground table,
/// whose change is the pending edits' seeds), the per-sample arrays and the solved water record.
enum ArrayId : int {
	A_COMPOSE_PRIMS = 0,
	A_WATER_PRIMS,
	A_PATH_PRIMS,
	A_WALL_PRIMS,
	A_PAINT_PRIMS,
	A_HOLE_PRIMS,
	A_RULE_TABLE,
	A_HRAW,
	A_SW,
	A_H0,
	A_LEVELS,
	A_H1,
	A_WL,
	A_LN,
	A_HP,
	A_PM,
	A_H2,
	A_FM,
	A_WM,
	A_SL,
	A_DW,
	A_DP,
	A_DF,
	A_HB,
	A_CV,
	A_PI,
	A_PW,
	A_CT,
	A_HM,
	// The Painted stages (terra_painted.h): their plan is an input, the rest document-grid arrays and
	// the skirt's record.
	A_PAINTED_PLAN,
	A_SHB,
	A_SHS,
	A_SHG,
	A_SHT,
	A_SHD,
	A_RF,
	A_WD,
	A_ZN,
	A_ZC,
	A_SK,
	A_COUNT
};

enum ArrayKind : int {
	K_INPUT = 0, // changed where the pending edits seeded it
	K_SAMPLES, // one value a sample; changed where a stage's output differs bit for bit
	K_RECORD, // a solved record; changed over the samples its change can reach
	// One value a DOCUMENT sample (derive sample (2a, 2b)), on the document grid; changed, in derive
	// samples, where a stage's output differs bit for bit.
	K_DOC,
};

struct ArrayDef {
	const char *name;
	int kind;
	int bytes; // per sample, for K_SAMPLES
};

enum StageShape : int {
	SHAPE_RECT = 0, // a per-sample pure function over each dirty tile's rect
	SHAPE_GRAPH, // a solve over whole bodies, read at exact points (reads_hit), no rect
	SHAPE_LINE_RECT, // a solve along each line, then a rect
	SHAPE_EDGE, // the map's boundary samples inside each dirty tile's rect (the skirt)
};

enum StageId : int {
	S_COMPOSE = 0,
	S_SMOOTH,
	S_WATER,
	S_CARVE,
	S_PATHS,
	S_FOOTPRINTS,
	S_SLOPE,
	S_DISTANCES,
	S_LOOK,
	S_PAINT,
	S_RULES,
	S_HOLES,
	S_SHADE_BLUR,
	S_SHADE_SMOOTH,
	S_SHADE_GRADIENT,
	S_SHADE_STEEP,
	S_SHADE_PACK,
	S_RULE_FIELDS,
	S_WET,
	S_ZONE,
	S_SKIRT,
	S_COUNT
};

/// The first Painted stage: from here on a stage runs only once the plan is set.
constexpr int S_PAINTED_FIRST = S_SHADE_BLUR;

/// A graph stage's halo: it reads exact points, not a neighborhood of samples.
constexpr int HALO_READ_POINTS = -1;

struct StageDef {
	int id;
	const char *name;
	int shape;
	uint64_t reads, writes; // bits of ArrayId
	int halo; // samples the per-sample reads are grown by; HALO_READ_POINTS for a graph stage
	// Meters past a body's half width (a wall's thickness) that a change of its solved line can
	// reach, for the stages whose solve seeds its own region (0: none).
	double reach_m;
	// The region is snapped to whole tiles: the body's bits depend on where its rect starts (the
	// rule fields' sliding sums), so it always runs over a tile's whole rect.
	bool snap = false;
	// A held frame (set_held) keeps the stage's region instead of running it: nothing reads its output
	// mid-stroke, so the next derive without set_held runs it over what waited too (the rule fields,
	// card terraform-p3-held).
	bool defer = false;
};

constexpr uint64_t bit(int a) {
	return uint64_t(1) << a;
}

// Stage parameters in samples: each body's reach, which its row below makes its halo.
constexpr int SMOOTH_R = 24; // one smooth pass's widest box (3 m at an eighth of a meter)
constexpr int SMOOTH_PASSES = 4; // the smooth stage's passes; its reach is SMOOTH_R a pass
constexpr int SLOPE_R = 1; // central differences
constexpr int DIST_CAP_WATER = 48; // the distance caps (6 m and 3 m at an eighth of a meter)
constexpr int DIST_CAP_PATH = 24;
constexpr int DIST_CAP_FOOT = 24;
// The look field (round 3): HB the height under a (2 LOOK_NARROW + 1) squared box, the band-limited
// form the ground is shaded by; CV the box of (2 LOOK_WIDE + 1) squared minus HB, positive in a
// hollow and negative on a ridge (meters). Round 4: the wide box takes every second tap (15 a
// pass, the same 14-sample reach): the round 3 box cost about 0.26 ms of a held frame.
constexpr int LOOK_NARROW = 3;
constexpr int LOOK_WIDE = 14;
constexpr int LOOK_WIDE_STRIDE = 2;

// Water, path and wall reaches in meters: how far past its half width a river can cut or fill
// (also its influence), and how far a path's bench or a wall's pad can change the ground.
constexpr double BANK_REACH = 5.0;
constexpr double CARVE_REACH_M = BANK_REACH + 0.5;
constexpr double PATH_REACH_M = 1.7;
constexpr double PAD_REACH_M = 2.0;
// The Painted stages' reaches in DOCUMENT samples (two derive samples each; the rows declare them in
// derive samples): GroundShadeField's blur taps 2, its differences 1; the rule fields' box radius at
// the finest document grid (TerrainRules.radius_samples of an eighth of a meter; the plan's radius
// may be smaller, never larger) plus their central difference; the zone map's blur.
constexpr int SHADE_BLUR_R = 2;
constexpr int SHADE_DIFF_R = 1;
constexpr int RULE_R_MAX = 12;
constexpr int ZONE_BLUR_R = 1;

constexpr int max_of(int a, int b) {
	return a > b ? a : b;
}

/// What a ground-table row can read (terra_stages.h Field): the rules stage's and the wet stage's reads.
constexpr uint64_t RULE_READS = bit(A_H2) | bit(A_WL) | bit(A_LN) | bit(A_SL) | bit(A_DW) | bit(A_DP) | bit(A_DF) |
		bit(A_PW) | bit(A_PM) | bit(A_PI) | bit(A_CV) | bit(A_RULE_TABLE);

inline constexpr ArrayDef ARRAYS[A_COUNT] = {
	{ "compose prims", K_INPUT, 0 },
	{ "water prims", K_INPUT, 0 },
	{ "path prims", K_INPUT, 0 },
	{ "wall prims", K_INPUT, 0 },
	{ "paint prims", K_INPUT, 0 },
	{ "hole prims", K_INPUT, 0 },
	{ "ground table", K_INPUT, 0 },
	{ "Hraw", K_SAMPLES, 4 },
	{ "SW", K_SAMPLES, 4 },
	{ "H0", K_SAMPLES, 4 },
	{ "levels", K_RECORD, 0 },
	{ "H1", K_SAMPLES, 4 },
	{ "WL", K_SAMPLES, 4 },
	{ "LN", K_SAMPLES, 4 }, // the level of the water whose bank holds the sample (NO_LEVEL out of reach)
	{ "Hp", K_SAMPLES, 4 },
	{ "PM", K_SAMPLES, 1 },
	{ "H2", K_SAMPLES, 4 },
	{ "FM", K_SAMPLES, 1 },
	{ "WM", K_SAMPLES, 1 },
	{ "SL", K_SAMPLES, 4 },
	{ "DW", K_SAMPLES, 4 },
	{ "DP", K_SAMPLES, 4 },
	{ "DF", K_SAMPLES, 4 },
	{ "HB", K_SAMPLES, 4 },
	{ "CV", K_SAMPLES, 4 },
	{ "PI", K_SAMPLES, 4 },
	{ "PW", K_SAMPLES, 4 },
	{ "CT", K_SAMPLES, 4 },
	{ "HM", K_SAMPLES, 1 },
	{ "painted plan", K_INPUT, 0 },
	{ "SHB", K_DOC, 4 }, // GroundShadeField's first blur of the raw heights
	{ "SHS", K_DOC, 4 }, // the second (the band-limited heights)
	{ "SHG", K_DOC, 12 }, // their gradient x, z and the normal's y
	{ "SHT", K_DOC, 4 }, // the raw heights' steepest one-sample step, as 1 - n.y
	{ "SHD", K_DOC, 8 }, // the shade texels: four half floats
	{ "RF", K_DOC, 8 }, // the rule fields: curvature, steep
	{ "WD", K_DOC, 4 }, // the wet dressing, RGBA8 (WaterDressing's layout: bed, shore, depth cm, wet line)
	{ "ZN", K_DOC, 4 }, // the zone map, RGBA8
	{ "ZC", K_DOC, 1 }, // the char map, R8 (zero without an ash surface)
	{ "SK", K_RECORD, 0 }, // the skirt's vertex mirror
};

// clang-format off
inline constexpr StageDef STAGES[S_COUNT] = {
	{ S_COMPOSE, "compose", SHAPE_RECT, bit(A_COMPOSE_PRIMS), bit(A_HRAW) | bit(A_SW), 0, 0.0 },
	{ S_SMOOTH, "smooth", SHAPE_RECT, bit(A_HRAW) | bit(A_SW), bit(A_H0), SMOOTH_R * SMOOTH_PASSES, 0.0 },
	{ S_WATER, "water_solve", SHAPE_GRAPH, bit(A_H0) | bit(A_WATER_PRIMS), bit(A_LEVELS), HALO_READ_POINTS, 0.0 },
	{ S_CARVE, "carve", SHAPE_RECT, bit(A_H0) | bit(A_LEVELS), bit(A_H1) | bit(A_WL) | bit(A_LN), 0, CARVE_REACH_M },
	{ S_PATHS, "paths", SHAPE_LINE_RECT, bit(A_H1) | bit(A_WL) | bit(A_PATH_PRIMS), bit(A_HP) | bit(A_PM), 0,
			PATH_REACH_M },
	{ S_FOOTPRINTS, "pads", SHAPE_LINE_RECT, bit(A_HP) | bit(A_WL) | bit(A_WALL_PRIMS),
			bit(A_H2) | bit(A_FM) | bit(A_WM), 0, PAD_REACH_M },
	{ S_SLOPE, "slope", SHAPE_RECT, bit(A_H2), bit(A_SL), SLOPE_R, 0.0 },
	{ S_DISTANCES, "distance", SHAPE_RECT, bit(A_WM) | bit(A_PM) | bit(A_FM), bit(A_DW) | bit(A_DP) | bit(A_DF),
			max_of(DIST_CAP_WATER, max_of(DIST_CAP_PATH, DIST_CAP_FOOT)), 0.0 },
	{ S_LOOK, "look", SHAPE_RECT, bit(A_H2), bit(A_HB) | bit(A_CV), LOOK_WIDE, 0.0 },
	{ S_PAINT, "paint", SHAPE_RECT, bit(A_PAINT_PRIMS) | bit(A_PATH_PRIMS) | bit(A_PM), bit(A_PI) | bit(A_PW), 0,
			0.0 },
	{ S_RULES, "rules", SHAPE_RECT, RULE_READS, bit(A_CT), 0, 0.0 },
	{ S_HOLES, "holes", SHAPE_RECT, bit(A_HOLE_PRIMS), bit(A_HM), 0, 0.0 },
	// The Painted stages (terra_painted.h), on the document grid; halos in derive samples. The ground's
	// chunk streams or H2 tile textures will go here too (phase 3 card 0 chose the displaced grid:
	// its tile exports are tile_bytes kinds, not stages).
	{ S_SHADE_BLUR, "shade_blur", SHAPE_RECT, bit(A_H2) | bit(A_PAINTED_PLAN), bit(A_SHB), 2 * SHADE_BLUR_R, 0.0 },
	{ S_SHADE_SMOOTH, "shade_smooth", SHAPE_RECT, bit(A_SHB) | bit(A_PAINTED_PLAN), bit(A_SHS), 2 * SHADE_BLUR_R,
			0.0 },
	{ S_SHADE_GRADIENT, "shade_gradient", SHAPE_RECT, bit(A_SHS) | bit(A_PAINTED_PLAN), bit(A_SHG),
			2 * SHADE_DIFF_R, 0.0 },
	{ S_SHADE_STEEP, "shade_steep", SHAPE_RECT, bit(A_H2) | bit(A_PAINTED_PLAN), bit(A_SHT), 2 * SHADE_DIFF_R, 0.0 },
	{ S_SHADE_PACK, "shade_pack", SHAPE_RECT, bit(A_SHG) | bit(A_SHT) | bit(A_PAINTED_PLAN), bit(A_SHD),
			2 * SHADE_DIFF_R, 0.0 },
	{ S_RULE_FIELDS, "rule_fields", SHAPE_RECT, bit(A_H2) | bit(A_PAINTED_PLAN), bit(A_RF), 2 * (RULE_R_MAX + 1),
			0.0, true, true },
	// The wet dressing (card terraform-p3-shore-and-rock): the ground table's wet rows (bed, shore) over
	// the rules' fields at each document sample, so the shore is painted once, by the table. Not
	// deferred on held frames: a stroke's release lands it at once (TerraBridge.land_held) for the
	// plants that regrow after it, and away from water a sample costs one compare (wet_rect).
	{ S_WET, "wet", SHAPE_RECT, RULE_READS | bit(A_PAINTED_PLAN), bit(A_WD), 0, 0.0 },
	{ S_ZONE, "zone", SHAPE_RECT, bit(A_PI) | bit(A_PW) | bit(A_WD) | bit(A_PAINTED_PLAN), bit(A_ZN) | bit(A_ZC),
			2 * ZONE_BLUR_R, 0.0 },
	{ S_SKIRT, "skirt", SHAPE_EDGE, bit(A_H2) | bit(A_PAINTED_PLAN), bit(A_SK), 0, 0.0 },
};
// clang-format on

/// True when the rows are in id order, every read is an input or written by an earlier stage,
/// every non-input array is written by exactly one stage, no stage writes an input, and a stage
/// is a graph exactly when its halo is HALO_READ_POINTS.
constexpr bool table_ok() {
	uint64_t written = 0;
	for (int s = 0; s < S_COUNT; s++) {
		const StageDef &d = STAGES[s];
		if (d.id != s || (d.shape == SHAPE_GRAPH) != (d.halo == HALO_READ_POINTS)) {
			return false;
		}
		for (int a = 0; a < A_COUNT; a++) {
			bool input = ARRAYS[a].kind == K_INPUT;
			if ((d.reads & bit(a)) && !input && !(written & bit(a))) {
				return false;
			}
			if (d.writes & bit(a)) {
				if (input || (written & bit(a))) {
					return false;
				}
				written |= bit(a);
			}
		}
	}
	for (int a = 0; a < A_COUNT; a++) {
		if (ARRAYS[a].kind != K_INPUT && !(written & bit(a))) {
			return false;
		}
	}
	return true;
}
static_assert(table_ok(), "the stage table reads an array before a stage writes it");
static_assert(A_COUNT <= 64, "the read and write masks are 64 bits");

/// A stage's region: its per-sample reads' change grown by its halo, plus its input and record
/// reads' change (already in samples), plus `own` (the seeds its solve added). Rect stages only.
Dirty stage_region(const StageDef &s, const Dirty *changed, const Dirty &own, const Grid &g);

/// Where a stage's per-sample reads changed, ungrown: what its solve tests its read points against.
Dirty stage_read_change(const StageDef &s, const Dirty *changed, const Grid &g);

} // namespace terra
