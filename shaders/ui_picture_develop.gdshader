shader_type canvas_item;

// A map picture developing in over its placeholder, like a print in a darkroom tray
// (scenes/ui/primitives/picture_develop.gd). `develop` runs 0..1: at 0 the picture is blank warm
// paper, at 1 it is the picture as ui_card_thumb shows it.
//
// The photograph: the print's darks come up first out of the paper as soft warm sepia
// shapes, then its mid-tones and lights in their own pale color, soft at first and sharpening;
// the darks' color and the full saturation come last. Every step is the picture pushed toward the warm paper, never toward gray: lightness
// falls from the paper's to the picture's own, and the paper's veil lifts as the color comes.
// It does not read TIME, so a stepped tween (the render job's frames) gives the same pictures.
//
// The black-void key of ui_card_thumb is kept, so the swap back to that material at the end
// changes nothing on screen.

uniform float develop : hint_range(0.0, 1.0) = 1.0;
uniform float key_below = 0.02;
// The blank paper the print rises from.
uniform vec3 paper : source_color = vec3(0.97, 0.93, 0.84);
// The warm tone of the print's first image, a multiplier of its luma (its own luma about 1).
uniform vec3 sepia_tint = vec3(1.3, 0.96, 0.58);
// The softest the print is, in texels of the picture, at develop 0.
uniform float soft_texels = 5.0;

varying vec4 v_color;

const float GOLDEN = 2.39996;

float luma(vec3 c) {
	return dot(c, vec3(0.299, 0.587, 0.114));
}

// The print at progress `p` (0 blank paper, 1 the picture) for one pixel of the picture `img`.
vec3 print_at(vec3 img, float p) {
	float l = luma(img);
	// Darks first: a pixel starts later the lighter it is, stretched over a map picture's usual
	// luma range so its shadows lead its meadows. Every pixel is in by p 0.92.
	float start = smoothstep(0.15, 0.7, l) * 0.5;
	float density = smoothstep(start, start + 0.42, p);
	float color = smoothstep(0.42, 1.0, p);
	// The first image of the darks: their own values in warm sepia. The mid-tones and lights
	// come up in their own hues from the start, their chroma rising with their value, since
	// sepia under a green mid-tone passes through khaki-olive on its way to the color.
	vec3 toned = min(vec3(l) * sepia_tint, vec3(1.0));
	float own = mix(color, 1.0, smoothstep(0.18, 0.34, l));
	// Its colors arrive a little richer than they rest, so the turn from sepia to the picture's
	// own hues stays clear rather than dulling on the way, then settle.
	vec3 rich = clamp(vec3(l) + (img - vec3(l)) * (1.0 + 0.5 * (1.0 - color)), 0.0, 1.0);
	vec3 print = mix(toned, rich, own);
	// The sepia stage keeps a veil of paper over it, so it stays light; the veil lifts as the
	// color comes.
	float veil = mix(0.55, 1.0, color * color);
	return mix(paper, print, density * veil);
}

void vertex() {
	v_color = COLOR;
}

void fragment() {
	float t = clamp(develop, 0.0, 1.0);
	vec4 sharp = texture(TEXTURE, UV);
	// The photograph: the whole print at t, soft at first.
	float r = soft_texels * pow(1.0 - t, 2.0);
	// A soft read: twelve taps on a golden-angle disc of radius r texels (TEXTURE cannot be
	// passed to a function in a canvas_item shader).
	vec4 img = texture(TEXTURE, UV);
	if (r > 0.05) {
		for (int i = 1; i < 12; i++) {
			float k = float(i);
			vec2 dir = vec2(cos(k * GOLDEN), sin(k * GOLDEN));
			img += texture(TEXTURE, UV + dir * TEXTURE_PIXEL_SIZE * r * sqrt(k / 11.0));
		}
		img /= 12.0;
	}
	vec3 col = print_at(img.rgb, t);
	float peak = max(sharp.r, max(sharp.g, sharp.b));
	float a = sharp.a * smoothstep(0.5 * key_below, key_below, peak);
	COLOR = vec4(col, a) * v_color;
}
