// The water field's inputs from the derive (card terraform-p3-water; from spike terraform-s2-cpu
// round 5, TerraDerive::painted_water_fill at 74cc9c1c; docs/systems/terraform.md "Water from the
// derive"). TerraWaterField (utils/terraform/terra_water_field.gd) fills a WaterField from the
// derive instead of from the bridged document's bodies, and WaterField's own passes finish it (the
// buried rings, depth, slopes and white, the exact waterline), so the field draws as today's does.
//
// The model, per document sample of the rect:
//   the surface is WL where WL stands over the ground H2 (a pond, a reach), DRY elsewhere;
//   a river holds a sample of its course raster (TerraWaterField: its downstream line, the arc
//   table of its surface, WaterFieldStroke.table's white, core and foot) in its channel where its
//   own surface at the sample's arc stands over the ground, and on its bank where that surface is
//   within `own` of WL's, or stands over dry ground by at most `hold` (past the line's
//   downstream end, in its round cap, only where WL stands within `own` of it); there the surface is the
//   river's own (its carve's level line: a chute's ramp, which WL follows too, and a fall's soft
//   lip, which WL does not hold), and the river's flow coordinate, lateral, foot, white and flow map
//   are written. Where two rivers hold a sample the higher surface wins.
// The surface of a sample reads only its own ground, level and the rivers' rasters, so a rect
// refill equals a whole one over the rect. Reads nothing of the derive, so it runs on any thread.
#include "terra_derive.h"
#include "terra_stages.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

#include <godot_cpp/core/math.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/vector2.hpp>

namespace godot {

using namespace terra;

namespace {

inline int clamp_int(int v, int lo, int hi) {
	return v < lo ? lo : (v > hi ? hi : v);
}

// Card river-drape: the brink frame. Near a fall of a profile river (from BRINK_BACK_M + BRINK_EDGE_M
// above its lip to BRINK_EDGE_M past its foot, soft over BRINK_EDGE_M at both ends) the table is read
// at the lip arc plus the sample's distance past the lip along the fall's facing, so the curtain's top
// lies along the ledge. By the arc alone it lay across the held line's bent tip: on scene c's forming
// fall the row above the ledge read arcs 7.40 to 7.75 across the channel (lip 7.65), and the level
// stepped 1.33 to 0.72 m between neighbouring samples along a diagonal, white and blue teeth.
constexpr double BRINK_BACK_M = 0.5;
constexpr double BRINK_EDGE_M = 0.75;

// Card river-drape2: the drape. Before a profile river's fall record lands, the round cap past the
// line's tip holds the upper level over the face's top (the derive's WL is that level there), a flat
// untextured sheet hanging over the brink for 0.35 to 0.45 s. There the cap pours instead: a sample
// whose ground lies DRAPE0_M to DRAPE1_M under the tip's ground draws a film DRAPE_FILM_M over its own
// ground (so the surface falls with the face and reads as a curtain) by how far the face has fallen
// there, so the pour grows continuously as the pen hangs further over. Its white is the painter's: a
// draped face is steep, and the shader whitens by the curtain share (card river-box removed the
// energy the drape wrote, DRAPE_WHITE, which only doubled it).
constexpr double DRAPE0_M = 0.12;
constexpr double DRAPE1_M = 0.57;
constexpr double DRAPE_FILM_M = 0.06;

// Card river-dome: the drape keeps pouring after the record lands. The first record of a forming fall
// comes at a low weight (scene c: w 0.10), where the table's lip shape stands only behind the fall's
// front (fall_front) and the line's level stood over the rest of the face: a glassy blue dome over the
// ledge for one to three frames between the cap's pour and the curtain. Ahead of the front a sample on
// the face pours the same way (DRAPE0_M to DRAPE1_M under the lip's ground, `forming_pour`), so the
// pour hands over to the curtain as the front runs down the face. Past the foot it fades over
// DRAPE_FOOT_M (the pool's own level stands there).
constexpr double DRAPE_FOOT_M = 0.5;

// Card river-pour: the whole face pours while the fall forms, behind its front too. Behind the front
// the table's level (the line blended toward the soft lip by the weight) stood off the face over the
// part-cut ledge: a square white box with a flat bottom in mid air at weight 0.3, then a pale glassy
// dome bulging out over the curtain for three or four frames as the weight went 0.4 to 0.8 (scene c,
// river-next film +82..+86). Poured, every sample of the face is a film over its own ground, so the
// forming curtain hugs the face and the shader whitens it by its steepness from the first frame. The
// pour hands over to the table's curtain as the weight goes POUR_HAND0 to 1: any table level blended
// part way stands the dome (0.7 left one glassy dome frame at weight 0.93), so the hand-over is late.
constexpr double POUR_HAND0 = 0.95;
// The pour reaches whole this far past the lip (brink frame arc), from nothing at the lip.
constexpr double POUR_LIP_M = 0.3;

// How much a forming fall's face pours at sample point `p` (arc `s` in the brink frame, ground `g`):
// `lips` six floats per fall (brink_arc), `weights` each fall's weight, `lip_h` the ground at each lip.
inline double forming_pour(const PackedFloat32Array &lips, const PackedFloat32Array &weights,
		const std::vector<double> &lip_h, double s, double g) {
	double pour = 0.0;
	for (int64_t q = 0; q + 5 < lips.size() && q / 6 < weights.size(); q += 6) {
		const double w = weights[q / 6];
		const double lip = lips[q], foot = lips[q + 1];
		if (w >= 1.0 || s < lip - FALL_FRONT_BACK_M || s > foot + DRAPE_FOOT_M) {
			continue;
		}
		const double ahead = 1.0 - fall_front(s, lip, foot - lip, w);
		const double hand = 1.0 - Math::smoothstep(POUR_HAND0, 1.0, w);
		// Over the face: ground well under the lip's, or (card river-pour) past the lip in the brink
		// frame. The lip's ground is the channel's carved bed, and the forming carve cuts the face only
		// part way, so by the ground alone most of the face's top stood at the table's level.
		const double fell = std::max(Math::smoothstep(DRAPE0_M, DRAPE1_M, lip_h[size_t(q / 6)] - g),
				Math::smoothstep(lip, lip + POUR_LIP_M, s));
		const double tail = 1.0 - Math::smoothstep(foot, foot + DRAPE_FOOT_M, s);
		pour = std::max(pour, std::max(ahead, hand) * fell * tail);
	}
	return pour;
}

// The arc the table is read at for sample point `p` of arc `s`; `lips` holds six floats per fall
// (lip arc, foot arc, lip x, z, facing x, z; TerraWaterField._lips).
inline double brink_arc(const PackedFloat32Array &lips, double s, const Vector2 &p) {
	for (int64_t q = 0; q + 5 < lips.size(); q += 6) {
		const double lip = lips[q], foot = lips[q + 1];
		const double in = Math::smoothstep(lip - BRINK_BACK_M - BRINK_EDGE_M, lip - BRINK_BACK_M, s) *
				(1.0 - Math::smoothstep(foot, foot + BRINK_EDGE_M, s));
		if (in > 0.0) {
			const double past = double(p.x - lips[q + 2]) * lips[q + 4] + double(p.y - lips[q + 3]) * lips[q + 5];
			return Math::lerp(s, lip + past, in);
		}
	}
	return s;
}

// The ground `h` (the field's grid, `nx` by `nz` samples from `origin`, `step` apart) at world point
// `p`, bilinear and clamped to the grid.
inline float c_ground(const float *h, const Vector2 &origin, const Vector2 &step, int nx, int nz, const Vector2 &p) {
	const double gx = std::clamp(double((p.x - origin.x) / step.x), 0.0, double(nx - 1));
	const double gz = std::clamp(double((p.y - origin.y) / step.y), 0.0, double(nz - 1));
	const int x0 = std::min(int(gx), std::max(nx - 2, 0)), z0 = std::min(int(gz), std::max(nz - 2, 0));
	const int x1 = std::min(x0 + 1, nx - 1), z1 = std::min(z0 + 1, nz - 1);
	const double fx = gx - x0, fz = gz - z0;
	const double a = Math::lerp(double(h[int64_t(z0) * nx + x0]), double(h[int64_t(z0) * nx + x1]), fx);
	const double b = Math::lerp(double(h[int64_t(z1) * nx + x0]), double(h[int64_t(z1) * nx + x1]), fx);
	return float(Math::lerp(a, b, fz));
}

inline uint8_t unorm8(double v) {
	return uint8_t(std::clamp(v * 255.0, 0.0, 255.0));
}

} // namespace

PackedFloat32Array TerraDerive::doc_water() const {
	const int dw = (g.w - 1) / 2 + 1, dh = (g.h - 1) / 2 + 1;
	PackedFloat32Array out;
	if (WL.empty()) {
		return out;
	}
	out.resize(int64_t(dw) * dh);
	float *o = out.ptrw();
	for (int b = 0; b < dh; b++) {
		const float *row = WL.data() + int64_t(2 * b) * g.w;
		for (int a = 0; a < dw; a++) {
			o[int64_t(b) * dw + a] = row[2 * a];
		}
	}
	return out;
}

Dictionary TerraDerive::water_fill(const Rect2i &p_rect, const Array &rivers, const Dictionary &c) const {
	Dictionary out;
	const Vector2i size = c["size"];
	const int nx = size.x, nz = size.y;
	const int64_t count = int64_t(nx) * nz;
	const PackedFloat32Array h_a = c["h"], wl_a = c["wl"];
	PackedFloat32Array base = c["base"], flow_u = c["flow_u"], lateral = c["lateral"], foot_raw = c["foot_raw"],
					   energy = c["energy"];
	PackedInt32Array owner = c["owner"];
	PackedByteArray flow = c["flow"];
	if (h_a.size() != count || wl_a.size() != count || base.size() != count || flow_u.size() != count ||
			lateral.size() != count || foot_raw.size() != count || energy.size() != count || owner.size() != count ||
			flow.size() != count * 2) {
		out["error"] = "the arrays are not the field's grid";
		return out;
	}
	const Rect2i rect = p_rect.intersection(Rect2i(0, 0, nx, nz));
	const float dry = float(double(c["dry"]));
	const float no_flow_u = float(double(c["no_flow_u"]));
	const float no_foot = float(double(c["no_foot"]));
	const float *h = h_a.ptr();
	const float *wl = wl_a.ptr();
	float *pb = base.ptrw(), *pf = flow_u.ptrw(), *pl = lateral.ptrw(), *pr = foot_raw.ptrw(), *pe = energy.ptrw();
	int32_t *po = owner.ptrw();
	uint8_t *pm = flow.ptrw();
	const uint8_t half8 = unorm8(double(0.5f));
	// Every sample of the rect back to WL's surface (or dry), unowned.
	for (int z = rect.position.y; z < rect.position.y + rect.size.y; z++) {
		for (int x = rect.position.x; x < rect.position.x + rect.size.x; x++) {
			const int64_t i = int64_t(z) * nx + x;
			const bool wet = wl[i] > h[i];
			pb[i] = wet ? wl[i] : dry;
			po[i] = wet ? 1 : 0;
			pf[i] = no_flow_u;
			pl[i] = 0.0f;
			pr[i] = no_foot;
			pe[i] = 0.0f;
			pm[i * 2] = half8;
			pm[i * 2 + 1] = half8;
		}
	}
	// The surface of the river holding each sample so far (the highest wins).
	std::vector<float> held(size_t(std::max(rect.size.x, 0)) * std::max(rect.size.y, 0), -INFINITY);
	const Vector2 origin = c["origin"];
	const Vector2 step = c["step"];
	const double ts = c["ts"], own = c["own"], fade = c["fade"], drop_k = c["drop_k"], speed = c["speed"];
	const double bank = c["bank"], hold = c["hold"];
	for (int64_t r = 0; r < rivers.size(); r++) {
		const Dictionary rv = rivers[r];
		const Rect2i cells = rv["cells"];
		if (!cells.has_area() || !rect.encloses(cells)) {
			continue;
		}
		const double hw = rv["hw"];
		const double reach = hw + bank;
		const int id = int(rv["id"]);
		const PackedVector2Array pts = rv["points"];
		const PackedFloat32Array arc = rv["arc"], lev = rv["level"], en = rv["energy"], core = rv["core"],
								 foot_t = rv["foot"], dist = rv["distance"], along = rv["along"];
		const int levels = int(lev.size());
		const int segs = int(pts.size()) - 2;
		if (levels < 1 || segs < 0 || dist.size() < int64_t(cells.size.x) * cells.size.y) {
			continue;
		}
		const float *ab = arc.ptr();
		// Card river-drape: a profile river's falls, for the brink frame (brink_arc).
		const PackedFloat32Array lips = rv.get("lips", PackedFloat32Array());
		// Card river-drape2: the cap pours over a face before the record (the drape above).
		const bool drape = bool(rv.get("drape", false));
		// Card river-gap: by the share of the ground ahead that does not hold the tip's level.
		const double drape_w = double(rv.get("drape_w", 1.0));
		const Vector2 tip = pts[segs + 1];
		const double tip_h = drape ? double(c_ground(h, origin, step, nx, nz, tip)) : 0.0;
		// Card river-dome: each fall's weight, and the ground at its lip, for forming_pour.
		const PackedFloat32Array lip_w = rv.get("lip_w", PackedFloat32Array());
		std::vector<double> lip_h;
		bool forming = false;
		for (int64_t q = 0; q + 5 < lips.size() && q / 6 < lip_w.size(); q += 6) {
			lip_h.push_back(double(c_ground(h, origin, step, nx, nz, Vector2(lips[q + 2], lips[q + 3]))));
			forming = forming || lip_w[q / 6] < 1.0f;
		}
		for (int j = 0; j < cells.size.y; j++) {
			for (int i = 0; i < cells.size.x; i++) {
				const int k = j * cells.size.x + i;
				const double d = dist[k];
				if (d > reach) {
					continue;
				}
				const int sx = cells.position.x + i, sz = cells.position.y + j;
				const int64_t at = int64_t(sz) * nx + sx;
				const double s = along[k];
				const Vector2 p = origin + Vector2(float(sx), float(sz)) * step;
				const double sl = brink_arc(lips, s, p);
				const int ti = clamp_int(int(std::round(sl / ts)), 0, levels - 1);
				const float surf = lev[ti];
				const bool was_wet = wl[at] > h[at];
				// Past the line's downstream end (its round cap) the channel rule, and the bank's hold
				// over dry ground, stood the end's level over whatever ground lies there: over a held
				// river's lip, a soft teal sheet of upper water down the face's top before the fall
				// lands (card water-bits round 5: base 1.35 on samples 1.6 to 2.2 m past the end, ground
				// 1.15 to 1.33 on the face, WL 0.15 to 0.33). There the river holds only where the
				// derive's own WL stands at its level.
				const bool past = s >= double(ab[arc.size() - 1]) - 1e-4 &&
						(pts[segs + 1] - pts[segs]).dot(p - pts[segs + 1]) > 0.0;
				bool holds;
				if (past) {
					holds = was_wet && std::fabs(double(wl[at]) - double(surf)) <= own;
				} else if (d <= hw) {
					holds = surf > h[at];
				} else if (was_wet) {
					holds = std::fabs(double(wl[at]) - double(surf)) <= own;
				} else {
					holds = surf > h[at] && double(surf) - double(h[at]) <= hold;
				}
				float &best = held[size_t(sz - rect.position.y) * rect.size.x + (sx - rect.position.x)];
				if (!holds || surf < best) {
					continue;
				}
				best = surf;
				// The drape: a cap sample over the face pours (see DRAPE0_M).
				double pour = drape && past
						? drape_w * Math::smoothstep(DRAPE0_M, DRAPE1_M, tip_h - double(h[at]))
						: 0.0;
				if (forming) {
					pour = std::max(pour, forming_pour(lips, lip_w, lip_h, sl, double(h[at])));
				}
				const float drawn = pour > 0.0
						? float(Math::lerp(double(surf), std::min(double(surf), double(h[at]) + DRAPE_FILM_M), pour))
						: surf;
				const double mid = 1.0 - fade * Math::smoothstep(0.2, 1.0, d / std::max(hw, 0.1));
				const int lb = int(std::lower_bound(ab, ab + arc.size(), float(s)) - ab);
				const int seg = clamp_int(lb - 1, 0, segs);
				const Vector2 tangent = (pts[seg + 1] - pts[seg]).normalized();
				const real_t side = tangent.cross(p - pts[seg]);
				pb[at] = drawn;
				pf[at] = float(sl + drop_k * (double(lev[0]) - double(drawn)));
				pl[at] = float(side < 0.0 ? -d : d);
				pr[at] = foot_t[ti];
				po[at] = id + 2;
				pe[at] = float(std::max({ double(pe[at]), double(core[ti]), double(en[ti]) * mid }));
				pm[at * 2] = unorm8(0.5 + 0.5 * double(tangent.x) * speed);
				pm[at * 2 + 1] = unorm8(0.5 - 0.5 * double(tangent.y) * speed);
			}
		}
	}
	out["base"] = base;
	out["flow_u"] = flow_u;
	out["lateral"] = lateral;
	out["foot_raw"] = foot_raw;
	out["energy"] = energy;
	out["owner"] = owner;
	out["flow"] = flow;
	out["rect"] = rect;
	return out;
}

} // namespace godot
