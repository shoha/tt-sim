// Live water (card water-tiles-build W2b, from probe water-live-gpu's collapse): a plant standing
// in a held Water stroke's water collapses in its own vertex stage, the frame the derive's water
// layer (TerraDerive.tile_bytes kind 7, WaterGrid's Texture2DArray) holds it, so the hold needs no
// CPU hide and the release rebuilds no plant. Off (every plant kept) unless WaterGrid sets the
// globals (from a live stroke's press until its grid drops after the release):
//   live_water      xy the world x, z of derive sample 0; zw derive samples per world metre.
//   live_water_b    x the tiles across, y 1 while on, zw the derive samples across and down.
//   live_water_tex  one layer per derive tile: 66 x 66 RGF (level, depth), a one-sample apron.
// Two rules read it:
// - live_water_keep(origin), binary, per instance origin: a plant whose origin's nearest derive
//   sample holds water at least LIVE_WATER_HIDE_DEPTH deep (ScatterHide.DEPTH_M, the rule its
//   release hide uses) collapses. Trees keep it (their parts are not drawn about their origin).
// - live_water_give(p), eased, per VERTEX (probe water-giveway, "water wins live"): the depth at
//   the vertex's own world xz, read bilinearly across the four nearest samples (the apron keeps
//   all four in one layer), eases the vertex in toward its instance origin from 1 at the dry
//   edge to 0 at LIVE_WATER_GIVE_DEPTH, so a bank tuft loses only the blades over the water and
//   the grass parts along the shore as the water comes.
#ifndef LIVE_WATER_HIDE
#define LIVE_WATER_HIDE
global uniform vec4 live_water;
global uniform vec4 live_water_b;
global uniform sampler2DArray live_water_tex;

const float LIVE_WATER_HIDE_DEPTH = 0.05;
const float LIVE_WATER_GIVE_DEPTH = 0.08;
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

// The factor a vertex at world `p` keeps of its offset from its instance origin: 1.0 on dry ground
// or with the live water off, easing to 0.0 where the held water stands LIVE_WATER_GIVE_DEPTH deep.
float live_water_give(vec3 p) {
	if (live_water_b.y < 0.5) {
		return 1.0;
	}
	vec2 f = (p.xz - live_water.xy) * live_water.zw;
	ivec2 s = ivec2(floor(f));
	if (s.x < 0 || s.y < 0 || float(s.x) >= live_water_b.z || float(s.y) >= live_water_b.w) {
		return 1.0;
	}
	vec2 u = f - vec2(s);
	ivec2 t = s / LIVE_WATER_TILE;
	ivec3 at = ivec3(s - t * LIVE_WATER_TILE + 1, t.y * int(live_water_b.x) + t.x);
	float d00 = texelFetch(live_water_tex, at, 0).g;
	float d10 = texelFetch(live_water_tex, at + ivec3(1, 0, 0), 0).g;
	float d01 = texelFetch(live_water_tex, at + ivec3(0, 1, 0), 0).g;
	float d11 = texelFetch(live_water_tex, at + ivec3(1, 1, 0), 0).g;
	float depth = mix(mix(d00, d10, u.x), mix(d01, d11, u.x), u.y);
	return 1.0 - smoothstep(0.0, LIVE_WATER_GIVE_DEPTH, depth);
}
#endif
