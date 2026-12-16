// How a wind foliage instance arrives and leaves under a brush (ScatterArrival,
// utils/scatter/scatter_arrival.gd; docs/systems/scatter.md "Arrival motion"). Included after
// wind_foliage_include.gdshaderinc by wind_foliage_main.gdshaderinc (the four real variants) and
// by the three debug variants, never by wind_foliage_burn.gdshader, so the burn variant gains no
// uniform.
//
// A growing or shrinking node sets two per-node instance uniforms and each instance works out its
// own size from them, so the ripple costs no per-instance work on the CPU:
//   grow_wave   xy the brush center (world x, z), z seconds of delay per meter from it, w the
//               longest delay.
//   grow_clock  x seconds since the node's animation began; negative (the default) is off, and
//               the per-node `grow` applies as it always has. y the seconds one instance takes,
//               negative when shrinking out.
// Growing, an instance follows a back-out ease (about 10 percent past full size, then 1);
// shrinking, the same curve backwards (a swell, then the collapse).
instance uniform vec4 grow_wave = vec4(0.0);
instance uniform vec2 grow_clock = vec2(-1.0, 1.0);
// The back ease's constant (ScatterArrival.BACK).
const float GROW_BACK = 1.70158;
// grow_clock.y below minus this marks a settle's shrink, its seconds the rest (ScatterArrival
// .SETTLE_MARK).
const float GROW_SETTLE = 100.0;

// A held live Water stroke's water collapses the plants standing in it (W2b).
#include "res://shaders/live_water_hide.gdshaderinc"

// A settle's reach (card water-ring-recede, ScatterArrival.water_reach): the meters from `origin` to
// the held bed (the wet dressing's bed weight at least GROW_REACH_BED) along the four axes, in
// GROW_REACH_STEP rings out to GROW_REACH_STEPS of them, the crossing found between two rings.
const float GROW_REACH_STEP = 0.5;
const int GROW_REACH_STEPS = 8;
const float GROW_REACH_BED = 0.3;

float grow_water_reach(vec3 origin) {
	float prev = live_wet_at(origin).x;
	if (prev >= GROW_REACH_BED) {
		return 0.0;
	}
	for (int k = 1; k <= GROW_REACH_STEPS; k++) {
		float r = float(k) * GROW_REACH_STEP;
		float m = max(
			max(live_wet_at(origin + vec3(r, 0.0, 0.0)).x, live_wet_at(origin - vec3(r, 0.0, 0.0)).x),
			max(live_wet_at(origin + vec3(0.0, 0.0, r)).x, live_wet_at(origin - vec3(0.0, 0.0, r)).x));
		if (m >= GROW_REACH_BED) {
			return r - GROW_REACH_STEP * clamp((m - GROW_REACH_BED) / max(m - prev, 1e-3), 0.0, 1.0);
		}
		prev = m;
	}
	return float(GROW_REACH_STEPS) * GROW_REACH_STEP;
}

// True while this node runs a settle's shrink (grow_clock.y below -GROW_SETTLE).
bool grow_settling() {
	return grow_clock.x >= 0.0 && grow_clock.y < -GROW_SETTLE;
}

// The arrival's factor alone: a vertex of the instance at world `origin` is scaled by it about its
// origin. The real variants, painter plants and grass marks multiply in the live water per vertex
// (live_water_give at the vertex's own world position, probe water-giveway).
float grow_arrival(vec3 origin) {
	if (grow_clock.x < 0.0) {
		return grow;
	}
	// A settle's shrink (y below -GROW_SETTLE, card water-ring round 4): the plants a released
	// Water stroke's finished scatter drops give way as the held ones did, without the swell, their
	// drawn area (the size squared) easing out so the last frames take the least. Each waits by its
	// reach to the water (card water-ring-recede: grow_wave z seconds per meter, w the longest), so
	// the dropped band recedes from the water outward instead of going all at once.
	bool settle = grow_clock.y < -GROW_SETTLE;
	float delay = settle
		? min(grow_water_reach(origin) * grow_wave.z, grow_wave.w)
		: min(distance(origin.xz, grow_wave.xy) * grow_wave.z, grow_wave.w);
	float span = settle ? -grow_clock.y - GROW_SETTLE : abs(grow_clock.y);
	float t = clamp((grow_clock.x - delay) / max(span, 1e-3), 0.0, 1.0);
	if (settle) {
		return sqrt(1.0 - t * t * (3.0 - 2.0 * t));
	}
	float u = (grow_clock.y >= 0.0 ? t : 1.0 - t) - 1.0;
	return 1.0 + (GROW_BACK + 1.0) * u * u * u + GROW_BACK * u * u;
}

// The arrival's factor with the live water's binary per-origin collapse (the debug variants only).
float grow_scale(vec3 origin) {
	return live_water_keep(origin) < 0.5 ? 0.0 : grow_arrival(origin);
}
