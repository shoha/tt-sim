// The authored ground as a static grid displaced in the vertex shader (card terraform-p3-grid;
// GroundGrid, docs/systems/authored_terrain.md "The displaced grid"). Under the terraforming
// core's switch the ground's meshes are flat grids, one per derive tile, whose UV holds each
// vertex's global derive sample (an integer, every second sample: the document's resolution).
// Where `ground_grid` is on, vertex() moves the vertex to its height from the derive's H2 tiles
// (`grid_h2`: one 128 x 128 tile per layer, 130 x 130 RGBAF with a one-sample apron, TerraDerive
// tile_bytes kind 4: r the height; g the level of the water that carved the sample, -1e9 where none,
// and b the ground before the carve, grid_carve()) and takes TerrainMeshBuilder.shade_normal on the document grid (NORMAL_SPAN 2
// document samples each side, [1 2 1] across, one-sided at the map edge), read across layers, so
// two tiles' shared border vertices get the same position and normal. The rule fields the chunks
// carry in UV2 (curvature, steepness nearby) come from `grid_rf` (tile_bytes kind 5: the tile's
// 64 x 64 document samples, 66 x 66 RGF with an apron). Off (the default) the mesh is drawn as
// built, so the chunk path is unchanged. Every material that draws the grid holds the same
// uniforms (GroundGrid.bind); a held stroke rewrites only the touched layers.
#ifndef GROUND_GRID_INC
#define GROUND_GRID_INC

const int GRID_TILE = 128;
const int GRID_DOC_TILE = 64;

uniform bool ground_grid = false;
// Per-tile derive sample origin in xy (shared unit meshes; default 0 preserves global-UV meshes).
instance uniform vec4 grid_tile = vec4(0.0);
uniform sampler2DArray grid_h2 : filter_nearest, repeat_disable;
uniform sampler2DArray grid_rf : filter_nearest, repeat_disable;
uniform int grid_tiles_x = 1;
// The derive grid: samples per axis, meters between samples, sample 0's map position.
uniform ivec2 grid_size = ivec2(1);
uniform vec2 grid_step = vec2(0.125);
uniform vec2 grid_origin = vec2(0.0);
// A snapped fall's carve revealed with its pour (card river-snapground; PainterFallLanding sets
// these with the painted water's fl_* uniforms, GroundGrid.reveal): within gr_r of the fall's record
// gr_xz the carve (the ground before it, b, eased to the derive's height, r) shows only where the
// pour's water is drawn: on the face where the water's level stands above the front gr_front, in
// the foot pool (under gr_bot + 0.5) inside the ring that blooms from gr_foot with gr_bloom. The
// same bands as painter_water.gdshader's fl_show, without its noise. Off, the heights are the
// derive's; display only (the derive, the document and the water field are unchanged).
uniform bool gr_on = false;
uniform vec2 gr_xz = vec2(0.0);
uniform vec2 gr_foot = vec2(0.0);
uniform float gr_r = 4.0;
uniform float gr_bot = 0.0;
uniform float gr_front = -1000.0;
uniform float gr_bloom = 1.0;

// The share (0 to 1) of the carve shown at map point `xz` whose water stands at level `y`.
float grid_reveal(vec2 xz, float y) {
	if (!gr_on) {
		return 1.0;
	}
	float inside = 1.0 - smoothstep(gr_r, gr_r + 1.0, length(xz - gr_xz));
	float face = smoothstep(gr_front - 0.1, gr_front + 0.1, y);
	float ring = gr_bloom * (gr_r + 0.5);
	float pool = (1.0 - smoothstep(ring - 0.8, ring, length(xz - gr_foot))) * step(0.001, gr_bloom);
	float low = 1.0 - smoothstep(gr_bot + 0.15, gr_bot + 0.5, y);
	return 1.0 - inside * (1.0 - mix(face, pool, low));
}

// Fetches the derive grid sample at clamped global coordinate `c` with textureSize bounds guard.
vec4 grid_sample(ivec2 c) {
	ivec3 sz = textureSize(grid_h2, 0);
	ivec2 t = c / GRID_TILE;
	int layer = t.y * grid_tiles_x + t.x;
	if (layer < 0 || layer >= sz.z) {
		return vec4(0.0, -1.0e9, 0.0, 0.0);
	}
	ivec2 p = clamp(c - t * GRID_TILE + 1, ivec2(0), sz.xy - 1);
	return texelFetch(grid_h2, ivec3(p, layer), 0);
}

// Evaluates the derive's ground height from a fetched sample `v` at global sample `c`.
// While a fall pours (gr_on), a carved sample its water has not reached keeps its ground.
float grid_h_from(ivec2 c, vec4 v) {
	if (gr_on && v.b > v.r + 0.005) {
		float level = v.g > -1.0e8 ? max(v.g, v.r) : v.r;
		return mix(v.b, v.r, grid_reveal(grid_origin + vec2(c) * grid_step, level));
	}
	return v.r;
}

// The derive's ground height at global sample `g` (clamped to the grid). The owning tile is
// always read, so the aprons are never needed and a border sample lives in one layer only.
float grid_h(ivec2 g) {
	ivec2 c = clamp(g, ivec2(0), grid_size - 1);
	return grid_h_from(c, grid_sample(c));
}

// 1-bit terrain hole mask at global derive sample `g` (packed in grid_h2.a; 0 solid, 1 hole).
float grid_hole(ivec2 g) {
	ivec2 c = clamp(g, ivec2(0), grid_size - 1);
	return grid_sample(c).a;
}

// The water's carve at the derive sample nearest map point `xz` (card river-walls): x the level of
// the water whose bank carved it (-1e9 where no water cut the ground), y the ground's height before
// the carve.
vec2 grid_carve(vec2 xz) {
	ivec2 c = clamp(ivec2(round((xz - grid_origin) / grid_step)), ivec2(0), grid_size - 1);
	ivec2 t = c / GRID_TILE;
	return texelFetch(grid_h2, ivec3(c - t * GRID_TILE + 1, t.y * grid_tiles_x + t.x), 0).gb;
}

// The rule fields (curvature, steepness nearby) of the document sample at derive sample `g`.
vec2 grid_fields(ivec2 g) {
	ivec2 d = clamp(g, ivec2(0), grid_size - 1) / 2;
	ivec2 t = d / GRID_DOC_TILE;
	return texelFetch(grid_rf, ivec3(d - t * GRID_DOC_TILE + 1, t.y * grid_tiles_x + t.x), 0).rg;
}

// The map position and the shading normal of the document sample at derive sample `g`.
void grid_vertex(ivec2 g, out vec3 pos, out vec3 nrm) {
	ivec2 last = grid_size - 1;
	ivec2 a = max(g - 4, ivec2(0));
	ivec2 b = min(g + 4, last);
	ivec2 m = max(g - 2, ivec2(0));
	ivec2 p = min(g + 2, last);
	float sx = (0.5 * (grid_h(ivec2(b.x, g.y)) - grid_h(ivec2(a.x, g.y)))
			+ 0.25 * (grid_h(ivec2(b.x, m.y)) - grid_h(ivec2(a.x, m.y)))
			+ 0.25 * (grid_h(ivec2(b.x, p.y)) - grid_h(ivec2(a.x, p.y))))
		/ (float(b.x - a.x) * grid_step.x);
	float sz = (0.5 * (grid_h(ivec2(g.x, b.y)) - grid_h(ivec2(g.x, a.y)))
			+ 0.25 * (grid_h(ivec2(m.x, b.y)) - grid_h(ivec2(m.x, a.y)))
			+ 0.25 * (grid_h(ivec2(p.x, b.y)) - grid_h(ivec2(p.x, a.y))))
		/ (float(b.y - a.y) * grid_step.y);
	ivec2 c = clamp(g, ivec2(0), last);
	vec4 vc = grid_sample(c);
	pos = vec3(grid_origin.x + float(c.x) * grid_step.x, grid_h_from(c, vc), grid_origin.y + float(c.y) * grid_step.y);
	nrm = normalize(vec3(-sx, 1.0, -sz));
	// Collapse hole vertices via quiet NaN so the rasterizer culls every incident triangle across
	// Painted ground (plain, combined clipmap, lean clipmap, bake), Classic ground, and the
	// back-face shadow caster without fragment discard or extra varyings (reuses vc.a, 0 extra fetch).
	if (vc.a > 0.5) {
		pos = vec3(uintBitsToFloat(0x7fc00000u));
	}
}
#endif
