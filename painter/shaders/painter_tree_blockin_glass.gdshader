shader_type spatial;
render_mode skip_vertex_transform, specular_disabled, ambient_light_disabled, depth_draw_always;

// The block-in's glass pass (card tree-settle round 5): the brush window's ghosted trees only, as a
// pale wash hung on the block-in's next_pass while a ghost stands (PainterTreeSettle.glass; round 11
// dropped the depth mask pass that went before it).
#define TREE_GLASS
#include "res://painter/shaders/painter_tree_blockin_body.gdshaderinc"
