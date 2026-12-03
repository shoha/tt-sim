shader_type spatial;
render_mode skip_vertex_transform, cull_disabled, specular_disabled, ambient_light_disabled, depth_draw_always;

// The strokes' glass passes (card tree-settle round 5): the brush window's ghosted trees only, as a
// depth mask (glass_mask 1) and then an even wash (glass_mask 0), hung on the strokes' next_pass
// while a ghost stands (PainterTreeSettle.glass).
#define TREE_GLASS
#include "res://painter/shaders/painter_tree_stroke_body.gdshaderinc"
