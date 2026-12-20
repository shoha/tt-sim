// Painted ground with the GroundClipmap read compiled in: samples baked static lit/shade layers
// from toroidal windows on gentle ground, falling back to live painter_ground_body on steep cliffs,
// edit holes, close zoom and unbaked strips while keeping dynamic shadows, fire, occlusion, light
// pools and token shadows live.
shader_type spatial;
render_mode specular_disabled, ambient_light_disabled;

#define PAINTER_CLIPMAP
#include "res://painter/shaders/painter_ground_body.gdshaderinc"
