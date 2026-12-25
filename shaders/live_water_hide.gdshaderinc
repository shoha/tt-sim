// Live water (card water-tiles-build W2b, from probe water-live-gpu's collapse): a plant standing
// in a held Water stroke's water collapses in its own vertex stage, the frame the derive's water
// layer (TerraDerive.tile_bytes kind 7, WaterGrid's Texture2DArray) holds it, so the hold needs no
// CPU hide and the release rebuilds no plant. Off (every plant kept) unless WaterGrid sets the
// globals (from a live stroke's press until its grid drops after the release):
//   live_water      xy the world x, z of derive sample 0; zw derive samples per world meter.
//   live_water_b    x the tiles across, y 1 while on, zw the derive samples across and down.
//   live_water_tex  one layer per derive tile: 130 x 130 RGF (level, depth), a one-sample apron.
// Two rules read it:
// - live_water_keep(origin), binary, per instance origin: a plant whose origin's nearest derive
//   sample holds water at least LIVE_WATER_HIDE_DEPTH deep (ScatterHide.DEPTH_M, the rule its
//   release hide uses) collapses. Trees keep it (their parts are not drawn about their origin).
// - live_water_give(p), eased, per VERTEX (probe water-giveway, "water wins live"): the depth at
//   the vertex's own world xz, read bilinearly across the four nearest samples (the apron keeps
//   all four in one layer), eases the vertex in toward its instance origin from 1 at the dry
//   edge to 0 at LIVE_WATER_GIVE_DEPTH, so a bank tuft loses only the blades over the water and
//   the grass parts along the shore as the water comes.
// live_water_b.y is the give-way's strength (card water-ring round 3): 1 while a stroke is held,
// ramped to 0 over WaterGrid.RELEASE_FADE_S at the hand-over, so both per-vertex rules mix toward 1
// by it and the plants the finished scatter keeps unfold as they folded. The trees' binary collapse
// (live_water_keep) still switches at 0.5.
#ifndef LIVE_WATER_HIDE
#define LIVE_WATER_HIDE
global uniform vec4 live_water;
global uniform vec4 live_water_b;
global uniform sampler2DArray live_water_tex;
// The held wet dressing (probe water-giveway-2): GroundGrid's kind 6 layers (66 x 66 RGBA8 per derive
// tile on the document grid, half the derive's, with a one-sample apron; R bed weight, G shore
// weight), the texture the held ground draws its bed and sand ring from, bound once at the press
// (GroundGrid.set_wet_tiles) and refilled in place by upload_wet. Read only while live_water_b.y.
global uniform sampler2DArray live_wet_tex;

const float LIVE_WATER_HIDE_DEPTH = 0.05;
const float LIVE_WATER_GIVE_DEPTH = 0.08;
// ScatterGround's clear ramps (wet_factor): the bed weight clears every plant over WET_CLEAR, the
// shore weight clears tall cover over TALL_SHORE (the strongest bank rule short of trees).
const vec2 LIVE_WET_CLEAR = vec2(0.15, 0.5);
const vec2 LIVE_SHORE_CLEAR = vec2(0.2, 0.7);
const int LIVE_WET_TILE = 64;

// The held wet dressing's (bed, shore) at world `p`, bilinear on the document grid; 0 outside.
vec2 live_wet_at(vec3 p) {
	vec2 f = (p.xz - live_water.xy) * live_water.zw * 0.5;
	ivec2 s = ivec2(floor(f));
	if (s.x < 0 || s.y < 0 || float(2 * s.x) >= live_water_b.z || float(2 * s.y) >= live_water_b.w) {
		return vec2(0.0);
	}
	vec2 u = f - vec2(s);
	ivec2 t = s / LIVE_WET_TILE;
	ivec3 at = ivec3(s - t * LIVE_WET_TILE + 1, t.y * int(live_water_b.x) + t.x);
	vec2 w00 = texelFetch(live_wet_tex, at, 0).rg;
	vec2 w10 = texelFetch(live_wet_tex, at + ivec3(1, 0, 0), 0).rg;
	vec2 w01 = texelFetch(live_wet_tex, at + ivec3(0, 1, 0), 0).rg;
	vec2 w11 = texelFetch(live_wet_tex, at + ivec3(1, 1, 0), 0).rg;
	return mix(mix(w00, w10, u.x), mix(w01, w11, u.x), u.y);
}

// The sand ring's clear for this node's species (round 6, the settle): 1.0 where the finished rule
// (ScatterGround.wet_factor) takes it off a full shore (tall cover, shrubs, arid species), 0.0 where
// it keeps it (ground cover, flowers, rocks, bank species). AuthoredScatter sets it per chunk node
// from ScatterGround.held_shore_clear, so the held stroke hides nothing the finished scatter brings
// back; a node that never set it clears (the rule before).
instance uniform float live_shore_clear = 1.0;
// The mass shoulder (card water-ring round 2), world meters, 0 none: a grass mass's tuft stands back
// this far from where its ground thins (ScatterMass.shoulder_keep, clump shoulder_m), so the finished
// scatter drops a band of tufts beyond the sand ring. Without it those tufts stood through the hold
// and the settle's shrinks folded them about 1.2 s after the release. AuthoredScatter.set_live_rules
// sets it per chunk node (and ScatterShrink's nodes) from ScatterGround.shoulder_of.
instance uniform float live_shoulder_m = 0.0;
// ScatterMass.SHOULDER_LO, SHOULDER_HI.
const vec2 LIVE_SHOULDER = vec2(0.5, 0.9);

// The give-way's strength, 0 (off) to 1 (held): live_water_b.y.
float live_give_strength() {
	return clamp(live_water_b.y, 0.0, 1.0);
}

// The finished scatter's water rule at world `p` alone (live_wet_keep's own term).
float live_wet_rule(vec3 p) {
	vec2 w = live_wet_at(p);
	return (1.0 - smoothstep(LIVE_WET_CLEAR.x, LIVE_WET_CLEAR.y, w.x))
		* (1.0 - live_shore_clear * smoothstep(LIVE_SHORE_CLEAR.x, LIVE_SHORE_CLEAR.y, w.y));
}

// What the finished scatter's water rule leaves of a plant whose ground point is world `p`, read from
// the held wet dressing at full strength: 1.0 dry, 0.0 in the bed (and, for a species the ring
// clears, on the sand ring); a mass species also eases out by its shoulder, the least of the rule
// live_shoulder_m away along the four axes over its own (ScatterGround.held_shoulder_keep).
float live_wet_held(vec3 p) {
	float own = live_wet_rule(p);
	float kept = own;
	if (live_shoulder_m > 0.0 && own > 0.0) {
		vec3 dx = vec3(live_shoulder_m, 0.0, 0.0);
		vec3 dz = vec3(0.0, 0.0, live_shoulder_m);
		float least = min(min(live_wet_rule(p + dx), live_wet_rule(p - dx)),
			min(live_wet_rule(p + dz), live_wet_rule(p - dz)));
		kept = own * smoothstep(LIVE_SHOULDER.x, LIVE_SHOULDER.y, min(least / own, 1.0));
	}
	return kept;
}

// live_wet_held mixed toward 1 by the strength (1.0 with the live water off), so a release's fade
// unfolds what it folded in proportion to the strength.
float live_wet_keep(vec3 p) {
	float s = live_give_strength();
	if (s <= 0.0) {
		return 1.0;
	}
	return mix(1.0, live_wet_held(p), s);
}
const int LIVE_WATER_TILE = 128;

// Sparse tile lookup in live_water_tex: layer 0 holds the tile-to-slot LUT at texel (t.x, t.y),
// where 0 means dry (no allocated layer; depth 0) and >= 1 is the 1-based wet layer index.
int live_water_slot(ivec2 t) {
	ivec3 sz = textureSize(live_water_tex, 0);
	if (sz.z <= 1 || t.x < 0 || t.y < 0 || t.x >= sz.x || t.y >= sz.y) {
		return 0;
	}
	int slot = int(texelFetch(live_water_tex, ivec3(t.x, t.y, 0), 0).r + 0.5);
	return (slot > 0 && slot < sz.z) ? slot : 0;
}

// True where a plant at world `origin` stands in the live stroke's water (its origin's nearest
// derive sample at least LIVE_WATER_HIDE_DEPTH deep) while the give-way has any strength.
bool live_water_covers(vec3 origin) {
	if (live_water_b.y <= 0.0) {
		return false;
	}
	ivec2 s = ivec2(floor((origin.xz - live_water.xy) * live_water.zw + 0.5));
	if (s.x < 0 || s.y < 0 || float(s.x) >= live_water_b.z || float(s.y) >= live_water_b.w) {
		return false;
	}
	ivec2 t = s / LIVE_WATER_TILE;
	int slot = live_water_slot(t);
	if (slot <= 0) {
		return false;
	}
	float depth = texelFetch(live_water_tex, ivec3(s - t * LIVE_WATER_TILE + 1, slot), 0).g;
	return depth >= LIVE_WATER_HIDE_DEPTH;
}

// 0.0 where a plant at world `origin` stands in the live stroke's water, else 1.0 (binary: off
// once a release's fade has passed half strength).
float live_water_keep(vec3 origin) {
	return live_water_b.y >= 0.5 && live_water_covers(origin) ? 0.0 : 1.0;
}

// The factor a vertex at world `p` keeps of its offset from its instance origin: 1.0 on dry ground
// or with the live water off, easing to 0.0 where the held water stands LIVE_WATER_GIVE_DEPTH deep.
float live_water_give(vec3 p) {
	float strength = live_give_strength();
	if (strength <= 0.0) {
		return 1.0;
	}
	vec2 f = (p.xz - live_water.xy) * live_water.zw;
	ivec2 s = ivec2(floor(f));
	if (s.x < 0 || s.y < 0 || float(s.x) >= live_water_b.z || float(s.y) >= live_water_b.w) {
		return 1.0;
	}
	vec2 u = f - vec2(s);
	ivec2 t = s / LIVE_WATER_TILE;
	int slot = live_water_slot(t);
	if (slot <= 0) {
		return 1.0;
	}
	ivec3 at = ivec3(s - t * LIVE_WATER_TILE + 1, slot);
	float d00 = texelFetch(live_water_tex, at, 0).g;
	float d10 = texelFetch(live_water_tex, at + ivec3(1, 0, 0), 0).g;
	float d01 = texelFetch(live_water_tex, at + ivec3(0, 1, 0), 0).g;
	float d11 = texelFetch(live_water_tex, at + ivec3(1, 1, 0), 0).g;
	float depth = mix(mix(d00, d10, u.x), mix(d01, d11, u.x), u.y);
	return mix(1.0, 1.0 - smoothstep(0.0, LIVE_WATER_GIVE_DEPTH, depth), strength);
}

// The scale a still solid (painter_solid: rocks, logs, stumps, litter) whose instance origin is world
// `origin` keeps while a stroke is held (card water-solid-hide): the finished scatter's water rule at
// its origin (live_wet_keep, with its node's sand ring clear: 0 for rocks and ground cover, which the
// finished scatter keeps on the bank), but only once the water stands at that origin (live_water_give
// there, eased over LIVE_WATER_GIVE_DEPTH), so a solid ahead of the water or on the bank's film stands
// and one the finished scatter drops sinks into its own foot as the water comes, whole (a per-vertex
// give-way would bend a rock's faces). Mixed toward 1 by the strength, as the plants' rules.
// Card river-sketch6: the sand ring's part apart, so a rock the ring clears (live_shore_clear 1, the
// finished rule's ROLE_ROCK) sinks as the held ring arrives rather than standing half in the water
// until the settle's regeneration drops it.
float live_solid_keep(vec3 origin) {
	float s = live_give_strength();
	if (s <= 0.0) {
		return 1.0;
	}
	vec2 w = live_wet_at(origin);
	float bed = 1.0 - smoothstep(LIVE_WET_CLEAR.x, LIVE_WET_CLEAR.y, w.x);
	float ring = 1.0 - live_shore_clear * smoothstep(LIVE_SHORE_CLEAR.x, LIVE_SHORE_CLEAR.y, w.y);
	return max(mix(1.0, bed, s), live_water_give(origin)) * mix(1.0, ring, s);
}

// A rock prop (card river-sketch8: an author's placed rock, or a scattered rock a sculpt kept as a prop,
// RockKeep) under a held stroke's water. The finished edit drops such a rock by WaterCarve.keeps_rock
// (WaterWetRocks at the landing): its base under the level and its top under the surface, or its
// footprint wider than BLOCKING_SHARE of the channel. Before this the shader skipped every placed solid,
// so a boulder at a pool's end stood whole, then sat cut flat by the pool's surface through the whole
// formation and vanished at the release. live_rock: (height, footprint radius) of the asset at scale 1
// (ScatterGround.set_live_rules), 0 for a prop that is not a rock.
instance uniform vec2 live_rock = vec2(0.0);
// WaterCarve.SUBMERGED_MARGIN_M, BLOCKING_SHARE.
const float LIVE_ROCK_SUBMERGED = 0.05;
const float LIVE_ROCK_BLOCKING = 0.5;
// The channel's width is read by walking out from the rock along four axes (eight directions) to the
// dry edge, in LIVE_ROCK_STEPS steps out to the width that would let the rock through.
const int LIVE_ROCK_STEPS = 10;

// The held water's (level, depth) at world `p`'s nearest derive sample; depth 0 outside.
vec2 live_water_at(vec2 p) {
	ivec2 s = ivec2(floor((p - live_water.xy) * live_water.zw + 0.5));
	if (s.x < 0 || s.y < 0 || float(s.x) >= live_water_b.z || float(s.y) >= live_water_b.w) {
		return vec2(0.0);
	}
	ivec2 t = s / LIVE_WATER_TILE;
	int slot = live_water_slot(t);
	if (slot <= 0) {
		return vec2(0.0);
	}
	return texelFetch(live_water_tex, ivec3(s - t * LIVE_WATER_TILE + 1, slot), 0).rg;
}

// How far from world `p` along `dir` the held water stays wet, walked out to `reach` meters.
float live_wet_run(vec2 p, vec2 dir, float reach) {
	float step_m = reach / float(LIVE_ROCK_STEPS);
	for (int i = 1; i <= LIVE_ROCK_STEPS; i++) {
		if (live_water_at(p + dir * step_m * float(i)).y <= 0.0) {
			return step_m * (float(i) - 0.5);
		}
	}
	return reach;
}

// How far (0 standing, 1 gone under) a rock prop whose base is world `origin`, of asset size `rock`
// (live_rock) drawn at `scale`, has sunk into a held stroke's water. 0 while the finished rule would keep
// it; else the water's depth at its base against half its height, so it goes down as the water rises
// round it and is under the surface before the pool is full, and its cast shadow goes with it.
float live_rock_sink(vec3 origin, vec2 rock, float scale) {
	float s = live_give_strength();
	if (s <= 0.0 || rock.x <= 0.0) {
		return 0.0;
	}
	vec2 w = live_water_at(origin.xz);
	if (w.y <= 0.0 || origin.y >= w.x) {
		return 0.0;
	}
	float top = origin.y + rock.x * scale;
	bool drop = top <= w.x + LIVE_ROCK_SUBMERGED;
	if (!drop) {
		// Blocking: the channel narrower than the rock's footprint over BLOCKING_SHARE across any axis.
		float need = 2.0 * rock.y * scale / LIVE_ROCK_BLOCKING;
		vec2 d1 = vec2(0.7071, 0.7071);
		vec2 d2 = vec2(0.7071, -0.7071);
		float across = min(
			min(live_wet_run(origin.xz, vec2(1.0, 0.0), need) + live_wet_run(origin.xz, vec2(-1.0, 0.0), need),
				live_wet_run(origin.xz, vec2(0.0, 1.0), need) + live_wet_run(origin.xz, vec2(0.0, -1.0), need)),
			min(live_wet_run(origin.xz, d1, need) + live_wet_run(origin.xz, -d1, need),
				live_wet_run(origin.xz, d2, need) + live_wet_run(origin.xz, -d2, need)));
		drop = across < need;
	}
	if (!drop) {
		return 0.0;
	}
	return s * smoothstep(0.0, max(0.5 * rock.x * scale, 0.2), w.y);
}

// The share of its size a body's dab (PainterDabs: the patch of the terrain's triangles round a scattered
// body's foot, drawn at the heights it was built on) keeps while a stroke is held: live_solid_keep at
// the foot's center `center` by the bed alone (a dab's node is one per cell, not per species, and the
// finished scatter keeps every stone on the sand ring). The held ground is carved under the patch while
// the patch stays at the old heights, so without this a dropped stone's patch stood out of the river as
// a tan shelf until the regeneration took the stone away (card water-solid-hide).
float live_dab_keep(vec3 center) {
	float s = live_give_strength();
	if (s <= 0.0) {
		return 1.0;
	}
	float bed = 1.0 - smoothstep(LIVE_WET_CLEAR.x, LIVE_WET_CLEAR.y, live_wet_at(center).x);
	return max(mix(1.0, bed, s), live_water_give(center));
}
#endif
