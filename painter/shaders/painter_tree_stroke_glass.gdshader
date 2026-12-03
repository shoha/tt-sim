shader_type spatial;
render_mode skip_vertex_transform, cull_disabled, specular_disabled, ambient_light_disabled, depth_draw_never;
stencil_mode read, write, compare_not_equal, 2;

// The strokes' glass pass (card tree-settle round 5): the brush window's ghosted trees only, as a
// pale wash hung on the strokes' next_pass while a ghost stands (PainterTreeSettle.glass; round 11
// dropped the depth mask pass that went before it). Round 13: it draws a screen pixel only where no
// wash has yet (stencil value 2, PainterTreeSettle.GLASS_STENCIL, the same in the block-in's pass), so
// overlapping strokes and crowns take the wash once, and it writes no depth, so it hides nothing.
#define TREE_GLASS
#include "res://painter/shaders/painter_tree_stroke_body.gdshaderinc"
