// Lean Painted ground clipmap read: omits the live 27-tap brush search, 34-tap earth_shelves and
// 27-tap Voronoi facet_cell fallback to eliminate fallback register pressure on settled flat
// chunks while keeping dynamic shadows, relief, fire, contact occlusion, light pools and token
// shadows live.
shader_type spatial;
render_mode specular_disabled, ambient_light_disabled;

#define PAINTER_CLIPMAP
#define PAINTER_CLIP_ONLY
#include "res://painter/shaders/painter_ground_body.gdshaderinc"
