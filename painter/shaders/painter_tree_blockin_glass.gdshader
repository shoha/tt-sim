shader_type spatial;
render_mode skip_vertex_transform, specular_disabled, ambient_light_disabled, depth_draw_always;

// The block-in's glass passes (card tree-settle round 5): the brush window's ghosted trees only, as a
// depth mask (glass_mask 1) and then an even wash (glass_mask 0), hung on the block-in's next_pass
// while a ghost stands (PainterTreeSettle.glass).
#define TREE_GLASS
#include "res://painter/shaders/painter_tree_blockin_body.gdshaderinc"
