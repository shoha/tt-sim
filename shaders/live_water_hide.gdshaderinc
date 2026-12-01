// Live water (card water-tiles-build W2b, from probe water-live-gpu's collapse): a plant standing
// in a held Water stroke's water collapses in its own vertex stage, the frame the derive's water
// layer (TerraDerive.tile_bytes kind 7, WaterGrid's Texture2DArray) holds it, so the hold needs no
// CPU hide and the release rebuilds no plant. Off (every plant kept) unless WaterGrid sets the
// globals (from a live stroke's press until its grid drops after the release):
//   live_water      xy the world x, z of derive sample 0; zw derive samples per world metre.
//   live_water_b    x the tiles across, y 1 while on, zw the derive samples across and down.
//   live_water_tex  one layer per derive tile: 66 x 66 RGF (level, depth), a one-sample apron.
// A plant whose origin's nearest derive sample holds water at least LIVE_WATER_HIDE_DEPTH deep
// (ScatterHide.DEPTH_M, the rule its release hide uses) collapses.
#ifndef LIVE_WATER_HIDE
#define LIVE_WATER_HIDE
global uniform vec4 live_water;
global uniform vec4 live_water_b;
global uniform sampler2DArray live_water_tex;

const float LIVE_WATER_HIDE_DEPTH = 0.05;
const int LIVE_WATER_TILE = 64;

// 0.0 where a plant at world `origin` stands in the live stroke's water, else 1.0.
float live_water_keep(vec3 origin) {
	if (live_water_b.y < 0.5) {
		return 1.0;
	}
	ivec2 s = ivec2(floor((origin.xz - live_water.xy) * live_water.zw + 0.5));
	if (s.x < 0 || s.y < 0 || float(s.x) >= live_water_b.z || float(s.y) >= live_water_b.w) {
		return 1.0;
	}
	ivec2 t = s / LIVE_WATER_TILE;
	int layer = t.y * int(live_water_b.x) + t.x;
	float depth = texelFetch(live_water_tex, ivec3(s - t * LIVE_WATER_TILE + 1, layer), 0).g;
	return depth >= LIVE_WATER_HIDE_DEPTH ? 0.0 : 1.0;
}
#endif
