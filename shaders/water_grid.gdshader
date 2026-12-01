shader_type spatial;
// A live Water stroke's water drawn from the derive's tile layers (WaterGrid) under the Classic
// look; the painted look draws the same tiles with painter_water.gdshader (wg_on). Each tile is a
// static grid, a vertex at every second derive sample, whose UV holds the vertex's global derive
// sample and UV2.x its tile; the vertex stands at the layer's level (TerraDerive.tile_bytes kind 7:
// R the level, G the depth). A fragment with no depth is dry and discarded, so the water ends where
// the bank rises through it. A flat shallow-to-deep wash until AuthoredWater's surface lands.
render_mode blend_mix, depth_draw_opaque, cull_disabled, shadows_disabled;

uniform sampler2DArray wg_layers : filter_nearest, repeat_disable;
uniform int wg_tiles_x = 1;
uniform vec3 wg_shallow : source_color = vec3(0.45, 0.80, 0.80);
uniform vec3 wg_deep : source_color = vec3(0.12, 0.38, 0.60);

varying float v_depth;

void vertex() {
	ivec2 s = ivec2(UV + 0.5);
	int t = int(UV2.x + 0.5);
	ivec2 tile = ivec2(t % max(wg_tiles_x, 1), t / max(wg_tiles_x, 1));
	ivec2 local = clamp(s - tile * 64 + 1, ivec2(0), ivec2(65));
	vec2 lv = texelFetch(wg_layers, ivec3(local, t), 0).rg;
	VERTEX.y = lv.r;
	v_depth = lv.g;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	if (v_depth <= 0.003) {
		discard;
	}
	float d = smoothstep(0.0, 1.2, v_depth);
	ALBEDO = mix(wg_shallow, wg_deep, d);
	ALPHA = mix(0.55, 0.9, d);
	ROUGHNESS = 0.2;
	SPECULAR = 0.4;
}
