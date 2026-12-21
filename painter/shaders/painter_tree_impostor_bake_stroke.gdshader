shader_type spatial;
render_mode skip_vertex_transform, cull_disabled, unshaded, specular_disabled, ambient_light_disabled;
// G-buffer bake variant of the painted tree strokes (used by PainterTreeImpostorBake to render
// 8x8 hemispherical octahedral G-buffer atlases from the live level-0/1 stroke geometry).

#define TREE_BARE
#define TREE_IMPOSTOR_BAKE
#include "res://painter/shaders/painter_tree_stroke_body.gdshaderinc"
