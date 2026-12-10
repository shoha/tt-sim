// The stages after compose (spike terraform-s2-cpu): water solve and carve, paths, footprint pads,
// fields and the ground rule table. Each rect function is a per-sample pure function of whole-map
// inputs; each solve is a 1D pass along one primitive's line. Halos and the reaches in samples
// are declared in terra_stage_table.h, nowhere else.
#pragma once

#include <algorithm>
#include <cmath>
#include <functional>
#include <memory>
#include <vector>

#include "terra_core.h"
#include "terra_painted.h"
#include "terra_stage_table.h"

namespace terra {

// Water rules, in metres (the opinionated constants of the slice).
constexpr double RIVER_DS = 0.25; // arc spacing of a river's level profile
constexpr double RIVER_FREEBOARD = 0.15; // level under the drawn ground
constexpr double FALL_MIN = 0.75; // a step of at least this between reaches is a fall record
// Card terraform-p2-bridge: river levels are flat reaches, so every reach converts to one flat
// WaterBody exactly. The level lattice; a step under the dead band drops onto the level below it;
// a reach shorter than MIN_REACH_M merges into the neighbour it differs from least.
// Card terraform-p2-reaches: the dead band scales with the slope, so a long even slope reads as a
// few long pools with lively riffles between rather than a ladder of 0.25 m steps. The river is
// split into sections at its fall-sized steps (the pinned falls, the join); each section's dead
// band is its mean slope times REACH_TARGET_M, within REACH_DEAD_BAND_M and REACH_DEAD_BAND_MAX_M
// (under FALL_MIN, so the sweep makes riffles only; the band is also the deepest the sweep sets a
// reach's water under its bed's freeboard line). A short reach then merges across any step but a
// section's bound, so where the slope steepens two riffles become a small fall and two falls a
// taller one. On a uniform slope s the steps are about max(0.5, min(0.7, 8 s)) m apart by s, at
// least MIN_REACH_M (tests/unit/test_terra_reaches.gd).
// Card water-data-model: a drawn river's (kind 18) reaches are built from the end the author pressed
// on (terra_water.cpp anchored_down and anchored_up), each set once from the points on the pressed
// side of it, so a held river growing at its tip never moves a level behind it; the bands and the
// short-reach merge above keep their numbers, read on the pressed side. The generators' course
// (kind 4) keeps the outlet sweep.
// The spike's sloped rapids (round 3) can return once the water field reads WL (phase 3).
constexpr double LEVEL_QUANTUM_M = 0.05;
constexpr double REACH_DEAD_BAND_M = 0.5;
constexpr double REACH_DEAD_BAND_MAX_M = 0.7;
constexpr double REACH_TARGET_M = 8.0;
constexpr double MIN_REACH_M = 6.0;
// A gap along a drawn river's course between two raised grounds narrower than this (at its rims)
// and at least FALL_MIN deep is FILLED (card river-direction, board item 171, rule 2): the river's
// level and the ground beside its channel are raised to the gap's higher rim, so a river off a
// Sculpt Tier outline runs across the outline's gap on raised ground (no aqueduct, no trench in
// the gap). A wider valley keeps the drawn order's rule: drawn down into it, a fall; drawn up out of
// it, a carve at the level the river started at. Start: 4 m, fall-release's NOTCH_M.
constexpr double GAP_M = 4.0;
// A held river's look-ahead (card held-today): the held frame's data asks the gap fill to read the
// ground a reach past the pen (TerraWaterLive.AHEAD_M, GAP_M + 0.5) along the line's direction over
// its last AHEAD_BACK_M, so a gap whose far rim the pen has not reached yet is bridged while held as
// the finished river bridges it, instead of showing a fall there until the pen crosses it.
constexpr double AHEAD_BACK_M = 1.5;
// The drawn river's flow slot (d[2]) at or under this tags a held frame's look-ahead: its reach is
// AHEAD_TAG - d[2] map metres (a saved map's slot is 1, 0 or -1, never a look-ahead).
constexpr float AHEAD_TAG = -100.0f;
// A held river whose pen is on a falling face (held_face, round 2 of card held-today, board 174: the
// brush stays at the terrain's level): the line's last points lie down a face that started within
// FACE_MAX_M behind the tip, falling FACE_SLOPE or more per metre, FACE_MIN_DROP_M or more already,
// and either the ground FACE_PEEK_M on past the tip still falls at FACE_SLOPE or the tip is less than
// FACE_FOOT_M past the face's foot. The held solve then ends the line at the face's top (its lip), so
// no fall foot and no pool is carved or shown at an in-between bottom on the face, nor a shallow foot
// the next frames deepen (a reach under FACE_FOOT_M below the fall solves to another level: -0.15
// then -0.80 m on the film's c line); once the pen is FACE_FOOT_M past the foot the fall lands once
// at its full height. Settled rivers never cut (River::ahead is 0).
constexpr double FACE_SLOPE = 0.3;
constexpr double FACE_MIN_DROP_M = 0.1;
constexpr double FACE_MAX_M = 4.0;
constexpr double FACE_PEEK_M = 1.0;
constexpr double FACE_FOOT_M = 1.5;
// River::fill where the course crosses no filled gap.
constexpr float NO_GAP_FILL = -1e30f;
// A filled gap's ground holds its top this far past the water on either side, then falls away at
// GAP_SIDE_SLOPE (a causeway's side, within the carve's reach).
constexpr double GAP_SHOULDER_M = 1.5;
constexpr double GAP_SIDE_SLOPE = 0.7;
// A fall is a drop of FALL_MIN within FALL_RUN of arc (a sharp step), pinned as one step before
// the conditioner runs (which never touches a fall-sized step); after a fall the next one waits
// FALL_GAP of arc, so a hillside gets one or two confident falls with riffles between, not a stair
// of locks. A pinned fall runs on down a cliff while each further FALL_CLIFF_RUN of arc still drops
// at FALL_CLIFF_SLOPE or more (card terraform-p2-reaches), so a riser is one tall fall at its lip.
constexpr double FALL_RUN = 1.5;
constexpr double FALL_GAP = 6.0;
constexpr double FALL_CLIFF_RUN = 1.0;
constexpr double FALL_CLIFF_SLOPE = 0.3;
// The bank: its slope at the water (plus noise) and how fast it steepens with distance (1/m), and
// the smooth minimum's width where the cut meets the ground (m).
constexpr double BANK_SLOPE = 0.28;
constexpr double BANK_NOISE = 0.22;
constexpr double BANK_CURVE = 0.16;
constexpr double BANK_SOFT = 0.45;
// Card river-uphill: a profile river's bank where the ground stands well over its line (a gorge cut
// into a tier) rises as a wall of GORGE_SLOPE, weighted from GORGE0_M of ground over the line to
// GORGE1_M (carve_rect). Card river-gorge: 3.5 (about 74 degrees, as steep as a tier's own riser) in
// place of 2.0 (63): at 2.0 a 1.5 m tier showed a 0.8 m wide band of bare lit wall along each side
// of the slot, which the up case's camera saw face-on as a long cream-orange scar over the water.
constexpr double GORGE0_M = 0.6;
constexpr double GORGE1_M = 1.3;
constexpr double GORGE_SLOPE = 3.5;
// Below a fall, the lower reach's bank keeps ground within this of the fall's top level or above it
// near the fall (the ledge behind the face), blending in over this band below the top (m).
constexpr double FALL_LEDGE_M = 0.3;
// Chutes (card terraform-p2-chutes, from spike terraform-low-falls-probe): a step of FALL_MIN up to
// CHUTE_MAX_M is no fall. The reaches rule gathers riffles on an even slope into such steps (1.4 m
// below the corpus tributary's last riffles on a 0.2 slope), and carved as a face over one 0.25 m
// segment the step cut a sheer wall across the bank reach (74 to 83 degrees: brown pits beside a
// white sluice). Rounds 1 to 3 of card terraform-p2-river-polish widened the water into a pool and
// eased the banks down a lip line beside the face; a face was still a box. Now the carve's level
// line (River::chute) eases each such step down as a ramp of fast water from the shared point of the
// two reaches (the segment's middle) over chute_run(drop, room) of arc, smoothstepped: the step is a
// short sloped run of white water with grassy banks (37 to 43 degrees). It makes no fall record; the
// bridge draws it as a riffle (WaterFalls.is_drop is false for the derive's water under CHUTE_MAX_M;
// WaterMeshBuilder's riffle sheet and RiverProfile's riffle easing run over the same chute_run). A
// step of CHUTE_MAX_M or more is a fall, unchanged (round 3's POOL_TALL_M gating).
constexpr double CHUTE_MAX_M = 2.5;
constexpr double CHUTE_SLOPE = 0.3;
// Steep steps fall straight down (card straight-falls, the owner's note of 2026-12-06: a river off a
// lone 1.5 m Sculpt Tier ledge was a chute, its ramp and banked fill a slope of raised meadow 1.3 m
// high below the lip). A step of FALL_MIN up to CHUTE_MAX_M is a fall record when the ground under
// the course (after the gap fill, so a ledge with raised ground within GAP_M is the gap rule's) is
// that steep somewhere within FALL_RUN of the step's shared point: its fall per metre over
// STEEP_STEP_WINDOW_M of arc is STEEP_STEP_SLOPE or more. A Sculpt Tier face (74 degrees, softened
// over a metre) reads about 1.27 per metre of its height (0.95 for a 0.75 m tier, 1.96 for 1.5 m);
// the even slopes the reaches rule gathers into chutes read their own slope (0.15 to 0.25 in the
// tests, 0.2 in the corpus). 0.8 (39 degrees) keeps a FALL_MIN tier a fall with margin and any
// hillside under it a chute.
constexpr double STEEP_STEP_SLOPE = 0.8;
constexpr double STEEP_STEP_WINDOW_M = 0.5;
/// A chute's run of arc for a step of `drop`: drop / CHUTE_SLOPE, never past `room` (the arc to the
/// next step's shared point, or to the river's end), so chutes back to back meet end to start.
/// WaterFalls.chute_run is the same function.
inline double chute_run(double drop, double room) {
	return std::min(drop / CHUTE_SLOPE, room);
}
// A chute's banks hold its water (card chute-bank). The ramp stands up to its drop over the lower
// reach's level, so the bank's smooth minimum, gated on that level, ran at full strength at the
// ramp's waterline and cut the bank edge up to BANK_SOFT / 4 (0.11 m) under the chute's surface, and
// beside the top of the corpus ramp the ground stood up to 0.10 m under it past the fill's 0.36 m
// levee: WaterField spilled a calm sheet onto the bank (the glassy lobe). Beside a ramp the smooth
// minimum is gated on the ramp's line, and beside a ramp and over CHUTE_SHOULDER_M of arc above it
// (the bend's downhill bank stood 0.10 m under the upper level there) the bank's fill holds a
// shoulder at the line plus 0.08 m out to CHUTE_SHOULDER_M past the water (WaterGeometry
// .RIVER_BANK_M, the field's bank reach, plus a quarter metre) before it falls away; elsewhere the
// fill's shoulder stays BANK_SHOULDER_M. A moved chute line dirties that much more arc above it.
constexpr double BANK_SHOULDER_M = 0.25;
constexpr double CHUTE_SHOULDER_M = 1.25;
constexpr double POND_REACH = 6.0;
constexpr double POND_FREEBOARD = 0.1;

/// A fall record: where, which way, the two levels and the width. The renderer draws a curtain.
struct Fall {
	double x = 0, z = 0, tx = 0, tz = 0, top = 0, bottom = 0, width = 0;
	// Along the line (card terraform-p3-falls): the step segment's start, its middle (the lip, where
	// WL steps) and its end, and the soft lip's run past the lip (fall_level). Follow the fields above.
	double s0 = 0, lip = 0, s1 = 0, run = 0;
	// Spike river-sketch: how far the fall has formed, 0..1 (a profile river's fall grows in with the
	// fall weight; every record of the reach model is a whole fall, 1).
	double weight = 1.0;
	bool operator==(const Fall &o) const {
		return x == o.x && z == o.z && tx == o.tx && tz == o.tz && top == o.top && bottom == o.bottom &&
				width == o.width && weight == o.weight;
	}
};

/// Card river-snap2: one snapped fall's template (terra_river_profile.cpp snap_line): the brink B, the
/// cliff's downhill F, the ground at the face's top and foot, the straight run's length, and the
/// deciding pen point k (resampled pen index).
struct SnapRec {
	double bx = 0, bz = 0, fx = 0, fz = 0, top = 0, foot = 0, flat = 0;
	int k = -1;
};

struct River {
	int id = 0;
	Line drawn; // the author's line, resampled, as drawn
	std::vector<float> raw; // kind 18: the pen's points before the conditioner (xz pairs; split_at_lip)
	Line l; // the line downstream (a kind 4 course flipped when drawn uphill; kind 18 as drawn)
	double hw = 1.0, depth = 0.5;
	std::vector<float> level; // per point of l
	std::vector<float> chute; // per point of l: the carve's level line (the level, eased down each chute)
	std::vector<Fall> falls;
	int recv_river = -1, recv_pond = -1; // the body its end flows into (indices)
	Rect rect; // samples it can change
	Rect sample_rect; // samples its solve reads
	std::vector<double> rx, rz; // the points its solve reads bilinearly (the exact hit test)
	// Per point of l: the ground top a filled gap is raised to (GAP_M; the bridged level plus the
	// freeboard), or -1e30 where the course crosses no filled gap. Empty when it crosses none.
	std::vector<float> fill;
	bool flipped = false; // l runs against the drawn order (a kind 4 course only)
	bool anchored = false; // kind 18: reaches built from the pressed end (solve_river)
	// A held frame's look-ahead (card held-today): the reach (map metres) the gap fill reads past the
	// line's end along its end direction, 0 for none (every settled river); see AHEAD_BACK_M.
	double ahead = 0.0;
	// Whether the look-ahead changed this solve (a gap at the tip filled that the line alone leaves).
	bool ahead_used = false;
	// Whether a held frame's line was ended at the lip of the face its pen is on (FACE_*).
	bool face_held = false;
	// Card fall-flow: whether a held frame's line was carried on past the pen down a face it found
	// ahead (fall_flow_extend).
	bool flow_extended = false;
	// Spike river-profile (terra_river_profile.cpp): solved by the continuous profile model. Per point
	// of l: the fall weight in [0, 1], the half width and the bed depth of the cross-section (the
	// plunge pool widens and deepens both at a fall's foot), and the pool weight in [0, 1].
	bool profile = false;
	std::vector<float> fw, phw, pdepth, pool;
	// Card river-gap: how far the ground past the tip holds the tip's level in [0, 1] (1: the closing
	// bridges what lies ahead, a gap narrower than GAP_M or rising ground; 0: it falls away, a ledge).
	// carve_rect drops its past-the-tip rules (no water, no bank) by this weight.
	double tip_held = 0.0;
	// Spike river-sketch2: per point of l, the weight of the face profile_shape found there (its run
	// from SHARPEN_FAR_M above the brink to its end), -1 off every face; caps the solve's fall weight.
	std::vector<float> face_w;
	// Card river-snap2: the snapped falls snap_line rebuilt l around (empty when none or the switch is
	// off). A snapped line leaves the drawn one, so a change marks the whole river (solve_water).
	std::vector<SnapRec> snaps;
};

// Spike river-profile: the continuous river model's switch (process-wide, on by default since card
// river-ship; TT_RIVER_PROFILE=0 turns it off for A/B) and its entry points (terra_river_profile.cpp).
void set_river_profile(bool on);
bool river_profile_on();
// Card river-snap2: the snapped fall's switches, a bit mask (0 off; acts on profile rivers only).
// SNAP_ON the snapped fall (card river-snap); each rule below adds to it, for A/B films:
// SNAP_EDGE the brink on the ledge's edge line nearest the deciding pen point; SNAP_POOL one fall per
// ledge, its pool from the drop and width; SNAP_FREEZE nothing of a decided fall follows the pen;
// SNAP_EXIT the lower river leaves the pool straight along the fall; SNAP_TIMED every arriving water
// reveals on a timer (the painter's, TerraRiverProfile.snap_rule).
constexpr int SNAP_ON = 1;
constexpr int SNAP_EDGE = 2;
constexpr int SNAP_POOL = 4;
constexpr int SNAP_FREEZE = 8;
constexpr int SNAP_EXIT = 16;
constexpr int SNAP_TIMED = 32;
// Card river-snap3: TT_RIVER_SNAP=1 alone gives the recommended set; SNAP_BARE in it (TT_RIVER_SNAP=64)
// gives the snapped fall with no rule. set_river_snap takes its mask as given. Card river-ship: the
// recommended set SNAP_DEFAULT is the default with the variable unset; TT_RIVER_SNAP=0 turns it off.
constexpr int SNAP_BARE = 64;
constexpr int SNAP_DEFAULT = SNAP_ON | SNAP_EDGE | SNAP_POOL | SNAP_FREEZE;
void set_river_snap(int flags);
int river_snap_flags();
/// Rebuilds r.l from the pen's points r.raw around every snapped fall, filling r.snaps; whether any.
bool snap_line(River &r, const Grid &g, const float *H0);
/// Spike river-sketch3: how much of a forming fall stands at arc `s` (0..1): a front that runs from
/// FALL_FRONT_BACK_M above the lip down to the run's end as the weight `w` goes 0 to 1, soft over
/// FALL_FRONT_EDGE_M either side; whole everywhere at w 1. The painted curtain's white
/// (TerraWaterField.front, the same numbers) and the fill's drape read it. Card river-lip: the carve's
/// line and the painted level blend by the weight instead (a front stepped them down in one cell).
constexpr double FALL_FRONT_BACK_M = 0.5;
constexpr double FALL_FRONT_EDGE_M = 0.25;
inline double fall_front(double s, double lip, double run, double w) {
	if (w >= 1.0) {
		return 1.0;
	}
	const double f = lip - FALL_FRONT_BACK_M + std::max(w, 0.0) * (run + FALL_FRONT_BACK_M + FALL_FRONT_EDGE_M);
	const double x = std::min(s, lip + run);
	const double t = std::clamp((x - (f - FALL_FRONT_EDGE_M)) / (2.0 * FALL_FRONT_EDGE_M), 0.0, 1.0);
	return 1.0 - t * t * (3.0 - 2.0 * t);
}
/// The pen's points (xz pairs) smoothed by a short symmetric window along their arc that shrinks at
/// both ends, resampled at RIVER_DS: a new pen point moves only the last PROFILE_SMOOTH_M of line.
std::vector<float> profile_condition(const float *pts, int count);
/// Spike river-sketch2: each face the drawn line `r.l` goes over is weighted by the ground's own ledge
/// down it (read along the face's downhill from the brink) and by how far the pen has gone over the
/// brink; by that weight the line is blended onto a straight run down the face and, while the pen
/// is still on the face, carried on to the run's end. Grows r.rect, r.sample_rect and r.rx/rz.
void profile_shape(River &r, const Grid &g, const float *H0);
/// The continuous profile of a drawn river on its line `r.l`: level, fall weight, cross-section.
void solve_river_profile(River &r, const Grid &g, const float *H0, double recv_level);
// The bridge's bodies read a profile river's level floored to this (terra_derive.cpp water_records).
constexpr double PROFILE_BODY_M = 0.5;

// Card fall-flow (board 181, the "inertia" at the ledge; picked on board 182, card fall-final): a
// held river meeting a falling face is carried on along the look-ahead ground to FACE_FOOT_M past
// the face's foot as soon as the pen is within hw of the lip or on the face, so the fall lands as
// the pen crosses the lip instead of once the pen is past the foot.
// The look-ahead fall_flow_extend reads past a held pen (and the held solve samples): the c film's
// face is 2.1 m of arc, so the gap fill's 4.5 m reach saw its foot's run only with the pen 0.6 m
// past the lip (measured, card fall-flow).
constexpr double FLOW_AHEAD_M = 7.0;
// The line's crossing direction at a lip is its chord this far either side of the lip (card
// fall-steady2: the one segment at a held lip swung 37 deg in one send, the 1.5 m chord 4 deg). A
// fall faces down the ledge (fall_facing, card fall-face); the chord only steers an oblique crossing.
constexpr double FALL_FACING_M = 1.5;

// Arms (true) or disarms the held stroke's memory (terra_water.cpp, card fall-combine) and clears it:
// the live sender arms it on a river's press and disarms it on the release or a cancel.
void set_held_hold(bool on);

/// A uniform bucket grid (CSR) over world XZ (the dabbed pond's dabs and rim samples).
struct Buckets {
	double x0 = 0, z0 = 0, cell = 1.0;
	int nx = 0, nz = 0;
	std::vector<int> start, items;
	int cell_of(double x, double z) const {
		int i = int(std::floor((x - x0) / cell)), j = int(std::floor((z - z0) / cell));
		return (i < 0 || j < 0 || i >= nx || j >= nz) ? -1 : j * nx + i;
	}
};

struct Pond {
	int id = 0;
	std::vector<double> ox, oz; // outline
	// A dabbed pond (KIND_POND_CAPS): its dabs (ax, az, bx, bz, r), its rim samples (the dabs'
	// boundaries where the water's state differs on the two sides, 0.25 m apart) and both bucketed.
	std::vector<float> caps;
	std::vector<double> rx, rz;
	std::vector<int> rim_start; // dab k's rim samples are [rim_start[k], rim_start[k + 1])
	double rmax = 0.0;
	Buckets cap_b, rim_b;
	Buckets edge_b; // the dabs with a rim sample only: the union's distance outside reads these
	// A dab with a negative radius is DRY (an erase): a point is wet when the last dab over it is wet.
	// The signed distance at every sample of sd_rect (row-major; over POND_REACH kept as 1e30, which the
	// carve skips alike), kept between derives and updated by an append. What the last build changed,
	// for that update: the rim samples it removed and the dabs it dropped from edge_b (they lost their
	// last rim sample).
	std::vector<double> sd;
	Rect sd_rect;
	size_t kept_dabs = 0;
	double build_us = 0.0, raster_us = 0.0; // this derive's rim build and raster update (pond_us())
	std::vector<double> gone_x, gone_z;
	std::vector<int> edge_gone;
	// The kept dabs (below kept_dabs) whose rim was found again because a dab that went (the last
	// build's dabs past the common prefix: a held pond rewrites its last capsule) touched them.
	std::vector<int> redone;
	double depth = 0.6;
	float level = 0.0f;
	// The level its uncarved rim holds (solve_pond, from H0); `level` is that or lower, held by the
	// rim as the rivers beside it carve it (pond_carved_level, GAP-P2).
	float level0 = 0.0f;
	Rect rect, sample_rect;
};

struct Water {
	std::vector<Pond> ponds;
	std::vector<River> rivers;
	std::vector<int> order; // river solve order, receivers first
};

/// Builds the bodies' geometry (lines, receivers, rects) from the primitives; no heights read. A
/// capsule pond takes its kept raster from `old` (which gives it up).
void water_geometry(Water &w, const std::vector<const Prim *> &rivers, const std::vector<const Prim *> &ponds,
		const Grid &g, Water *old = nullptr);
/// A drawn line (count xz pairs, kind 18) conditioned by the windowed smoother: points closer than
/// 0.1 m dropped, pointer curls cut out (trim_curls), resampled every 0.5 m from the start, each fit
/// point the centre of a local penalised least squares over COND_WIN samples either side (only the
/// line's true ends pinned), a bend pass raising the weight where the fit bends tighter than 1.5
/// widths, every point held within half a half-width of the drawn line, then stations every
/// COND_STATION_M from the start with every chord held within that cap (hold_chords). A station
/// depends only on the drawn points within a few window lengths of it, so the prefix beyond the
/// tip's window is the same bits whatever the tip does.
std::vector<float> condition_window(const float *pts, int count, double hw);
/// The river course (the drawn Line the derive builds, before any flip) of a river primitive.
Line river_course(const Prim &p);
/// Sets each river's downstream line, finds receivers and the solve order. A drawn river (kind 18)
/// flows in its drawn order, always (card river-direction, board item 171, rule 1: drawn from low
/// ground up into high, it is carved through at the level it started at; drawn from high down to
/// low, it falls); a generator's course (kind 4) drawn uphill (from H0 at its ends) is flipped.
void water_topology(Water &w, const Grid &g, const float *H0);
void solve_pond(Pond &p, const Grid &g, const float *H0);
/// Pond `pi`'s level as its rim holds it once the rivers that do not flow into it are carved
/// (card terraform-p3-water, GAP-P2: a pond across a river's bank stood over the carved bank): the
/// lowest of H0 and each such river's cut on the rim, less POND_FREEBOARD, never over level0.
float pond_carved_level(const Water &w, int pi, const Grid &g, const float *H0);
/// Levels as flat reaches monotone downstream (the conditioner's rule, above), steps of FALL_MIN
/// up to CHUTE_MAX_M as chutes, taller ones as fall records, a join at the receiver's level
/// (recv_level, or NAN for a free end).
void solve_river(River &r, const Grid &g, const float *H0, double recv_level);
/// The level of a river at the arc point nearest (x, z).
double river_level_at(const River &r, double x, double z);
/// WaterCarve.fall_profile (HeightBrush.soft_tier_offset with the fall's harder lip): how far a fall's
/// face has dropped `x` metres past its lip, of `drop` in all.
double fall_profile(double x, double drop);
/// The carve's level line `x` metres past a fall's lip from `top` into `bottom` over a channel
/// `depth` deep: WaterCarve.fall_shape's bank (today's soft lip, the curve the painted curtain follows):
/// `top` at and before the lip, then down the profile of the rise to the plunge bed, never under
/// `bottom`. Sets `run` to the profile's run (past it the line is `bottom`).
double fall_level(double x, double top, double bottom, double depth, double *run = nullptr);
/// The facing (unit XZ) of a fall at (cx, cz) whose line crosses the lip along unit (lx, lz): the
/// ground's own downhill over a disc (terra_water.cpp). Returns the summed drop it was read from.
double fall_facing(const Grid &g, const float *H0, double cx, double cz, double hw, double lx, double lz,
		double &fx, double &fz, bool oblique = true);
/// Stage 3 carve over a rect: H1 = H0 cut by every body's channel or basin, banks
/// filled to hold the level; WL = the controlling body's level where wet or on ground above it,
/// else H1 - 1; LN = the controlling body's level wherever a bank reaches, else NO_LEVEL (card
/// terraform-p3-shore-and-rock: the wet dressing's rise over its water).
void carve_rect(const Water &w, const Grid &g, const Rect &r, const float *H0, float *H1, float *WL, float *LN);

struct PathL {
	int id = 0;
	Line l;
	double hw = 0.75;
	std::vector<float> prof;
	Rect rect, sample_rect;
	std::vector<double> rx, rz;
};

struct Wall {
	int id = 0;
	Line l;
	double height = 1.2, thick = 0.5;
	std::vector<float> pad;
	std::vector<uint8_t> solid;
	Rect rect, sample_rect;
	std::vector<double> rx, rz;
};

// The line kinds' shared maths (terra_paths.cpp).
/// A primitive's points after `skip` header floats, Chaikin-rounded `rounding` times and
/// resampled every `ds` metres.
void line_from(const Prim &prim, int skip, double ds, Line &out, int rounding = 0);
/// The window mean of v over +-half samples (fixed order, clamped at the ends).
std::vector<double> window_mean(const std::vector<double> &v, int half);
/// The mean of the largest and smallest m-Lipschitz profiles under and over v: graded to m.
std::vector<double> grade(const std::vector<double> &v, double m);
/// The segment of `segs` nearest (x, z), its distance d and parameter t; -1 when segs is empty.
int nearest_seg(const Line &l, const std::vector<int> &segs, double x, double z, double &d, double &t);

// The path and wall kinds' stage bodies (src/kinds/terra_kind_path.cpp, terra_kind_wall.cpp).
void path_geometry(PathL &p, const Prim &prim, const Grid &g);
/// Grades a path to its maximum slope (stairs where a bench would cut or fill too much).
void solve_path(PathL &p, const Grid &g, const float *H1);
/// Paths over a rect: Hp = H1 benched under each path, PM = path coverage 0..255.
void path_rect(const std::vector<PathL> &paths, const Grid &g, const Rect &r, const float *H1, const float *WL,
		float *Hp, uint8_t *PM);

void wall_geometry(Wall &w, const Prim &prim, const Grid &g);
void solve_wall(Wall &w, const Grid &g, const float *Hp, const float *WL);
/// Footprint pads over a rect: H2 = Hp padded under solid wall runs, FM = foot mask,
/// WM = wet mask (WL above H2).
void pad_rect(const std::vector<Wall> &walls, const Grid &g, const Rect &r, const float *Hp, const float *WL,
		float *H2, uint8_t *FM, uint8_t *WM);

/// A stamp stage over a rect (compose into Hraw and SW, paint into PI and PW): its outputs zeroed,
/// then each of its primitives whose influence meets the rect applied by its kind, in document
/// order (`kinds` beside `prims`, `bounds` their influence rects).
struct KindDef;
struct StampOut;
void stamp_rect(const std::vector<const Prim *> &prims, const std::vector<const KindDef *> &kinds,
		const std::vector<Rect> &bounds, const Grid &g, const Rect &r, const StampOut &out);
/// HeightBrush SMOOTH's approach rate (per second of exposure at full weight).
constexpr double SMOOTH_RATE = 4.0;
/// The variance (m^2, per axis) of HeightStroke's smoothing box for a brush of `radius` (m) on a
/// derive grid whose larger step is `step`: half width HeightBrush.smooth_kernel(radius, document
/// step) document samples (the document step is two derive steps), k (k + 1) / 3 step_doc^2.
double smooth_box_var(double radius, double step);
/// A parallel for: fn(0) .. fn(count - 1), in any order, possibly at once (the derive's Pool::run).
using ParFor = std::function<void(int, const std::function<void(int)> &)>;
/// The smooth stage's heights over a rect `r`: SMOOTH_PASSES passes, each moving every sample to the
/// mean of a box around it (half width at most SMOOTH_R - 1) whose variance is SMOOTH_RATE * SW /
/// SMOOTH_PASSES, SW being the smooth dabs' summed exposure times their box variance (m^2 s); a
/// sample of weight 0 keeps Hraw. `H` takes the heights over `f` (set here: r grown by the stage's
/// reach, clipped) after the last pass, r's samples being H0's; rows run through `par`. Any r gives
/// the same bits at its samples, so one call over a region's bounding rect stands for every tile's
/// own (card terraform-p3-held-path: per tile, the passes over the tiles' grown rects overlapped).
/// The model is in terra_compose.cpp.
void smooth_passes(const Grid &g, const Rect &r, const float *Hraw, const float *SW, const ParFor &par, Rect &f,
		std::vector<float> &H);

/// Slope in degrees over a rect (reach SLOPE_R).
void slope_rect(const Grid &g, const Rect &r, const float *H2, float *SL);
/// Distance in metres to the nearest sample with mask != 0, capped (reach = cap): an exact
/// two-pass transform over the rect grown by the cap.
void edt_rect(const Grid &g, const Rect &r, const uint8_t *mask, int cap, float *dist);

/// The look field over a rect (reach LOOK_WIDE): each output a fixed-order sum, clamped at the map.
void look_rect(const Grid &g, const Rect &r, const float *H2, float *HB, float *CV);

/// Field indices a rule term reads. Card terraform-p3-shore-and-rock added two: `rise`, the ground's
/// height over the level of the water whose bank holds it (LN; NO_RISE out of every bank's reach), and
/// `bank`, the distance to water less BANK_WANDER_M times a broad wander noise (bank_wander), so one
/// term on it draws a band whose edge swings in and out along the water in a few big lobes.
enum Field {
	F_DEPTH = 0,
	F_SLOPE,
	F_DWATER,
	F_DPATH,
	F_DFOOT,
	F_WET,
	F_PAINT,
	F_HEIGHT,
	F_PATHCOV,
	F_CURV,
	F_RISE,
	F_BANK,
	F_COUNT
};

/// The carve's LN where no bank reaches (no river or pond within its reach).
constexpr float NO_LEVEL = -1e9f;
/// `rise` there: past every rise term's reach.
constexpr double NO_RISE = 1e3;
/// How far the bank field's wander moves a band's edge (metres), and the wander noise's two scales.
/// Part 2 of the card: the broad scale was 7 m, about a pond's width, so a pond's apron came out an
/// even ring; at 4.5 m a pond's rim gets a lobe and a gap, and with the wider wander and the shore
/// row's ceiling below zero, where the wander is low the grass reaches the water.
constexpr double BANK_WANDER_M = 3.2;
constexpr double WANDER_BROAD_M = 4.5;
constexpr double WANDER_FINE_M = 1.6;

struct Term {
	int field = 0;
	float lo = -1e9f, hi = 1e9f, soft = 0.0f;
};

/// One row of the ground table: a surface class (or -1: the painted surface) and its terms. `wet`: the
/// wet dressing channel its class paints (0 none, 1 the bed, 2 the shore; the class's "wet" key).
struct Rule {
	int cls = 0;
	int wet = 0;
	std::vector<Term> terms;
};

struct FieldInputs {
	const float *H2, *WL, *SL, *DW, *DP, *DF;
	/// PI and PW are four entries a sample (the paint stage's planes): the rules read the first, the
	/// strongest.
	const uint8_t *PW, *PM, *PI;
	const float *CV, *LN;
};

/// The broad wander noise at world point (x, z), in [0, 1]: two octaves of hash value noise
/// (WANDER_BROAD_M, WANDER_FINE_M) stretched so a stretch of shore is mostly near 0 or near 1.
double bank_wander(double x, double z);
/// Every field a rule term reads at derive sample (i, j), into f[F_COUNT].
void field_values(const Grid &g, const FieldInputs &in, int i, int j, double *f);
/// A row's weight at fields `f`: the product of its terms' soft windows.
double rule_weight(const Rule &rule, const double *f);

/// The held coat's cache (card terraform-p2-paint-cache). A Paint stroke appends its dabs each frame
/// (TerraDerive::append_dabs), and a coat's bytes at a sample are a function of the entries before
/// the coat there and of the coat's dabs in order, so the stage keeps, per 64-sample tile the
/// derive has visited, the entries before the coat and the coat's per-sample state (coverage, last
/// value, hit) after its first `n` dabs; a held frame applies only the dabs past `n` and writes
/// coat_entries from the state, the same arithmetic in the same order as a full replay, so the bytes
/// equal a fresh derive's. TerraDerive drops it on every edit but an append to this coat (an
/// earlier item, a path, an undo, a sculpt append, a new grid).
struct CoatCache {
	struct Block {
		int n = 0; // the coat's dabs applied
		std::vector<uint8_t> bpi, bpw; // the entries before the coat, 4 a sample over the tile
		std::vector<float> val;
		std::vector<double> last;
		std::vector<uint8_t> hit;
	};
	int id = -1; // the coat's primitive id; -1: no cache
	int index = -1; // the coat's place among the paint items when the blocks were built
	std::vector<std::unique_ptr<Block>> blocks; // per tile, null until a derive reads the tile

	void clear() {
		id = -1;
		index = -1;
		blocks.clear();
	}
	int64_t memory_bytes() const;
};

/// Stage 5d over a rect (card terraform-p2-paint-path): the paint coats and the paths' surfaces in
/// document order into PI and PW, four (surface, weight) entries a sample, strongest first.
/// `coats` beside `paths`: each item is a paint coat (`paths[k]` null) or a path's surface
/// (`coats[k]` its primitive), with its influence rect in `bounds`. With `cache` set (its blocks
/// sized to the grid's tiles before the stage runs; each rect inside one tile, as the tile loop
/// gives it) the coat `cache->id` comes from the cache.
void paint_rect(const std::vector<const Prim *> &coats, const std::vector<const PathL *> &paths,
		const std::vector<Rect> &bounds, const Grid &g, const Rect &r, uint8_t *PI, uint8_t *PW,
		CoatCache *cache = nullptr);
/// One coat's kernel (SurfaceStroke.dab's rule) over `r`, already clipped to its bounds.
void paint_coat(const Prim &p, const Grid &g, const Rect &r, uint8_t *PI, uint8_t *PW);
/// A path's surface over `r` as one coat of its coverage (path_rect's edge).
void path_coat(const PathL &p, int surface, const Grid &g, const Rect &r, uint8_t *PI, uint8_t *PW);
/// The paint planes' entries at a sample after a coat of surface `mine` whose coverage ended at
/// `v` (paint), or whose remaining fraction is `v` (`erase`), from the entries before it.
void coat_entries(uint8_t *pi, uint8_t *pw, int mine, bool erase, double v);

/// Stage 6 over a rect: the packed control map, 4 bytes per sample (base class,
/// overlay class, blend, wetness), from the rule table over the fields; later rows paint over.
void rules_rect(const std::vector<Rule> &rules, const Grid &g, const Rect &r, const FieldInputs &in, uint8_t *CT);
/// The wet stage over document rect `r` (terra_painted.h): WD, four bytes a document sample.
void wet_rect(const PaintedPlan &p, const std::vector<Rule> &rules, const Grid &g, const FieldInputs &in,
		const Rect &r, uint8_t *WD);

} // namespace terra
