shader_type canvas_item;

// A map picture developing in over its placeholder, like a print in a darkroom tray
// (scenes/ui/primitives/picture_develop.gd). `develop` runs 0..1: at 0 the picture is blank warm
// paper, at 1 it is the picture as ui_card_thumb shows it.
//
// style 0, the photograph: the print's darks come up first out of the paper as soft warm sepia
// shapes, then its mid-tones and lights in their own pale colour, soft at first and sharpening;
// the darks' colour and the full saturation come last. Every step is the picture pushed toward the warm paper, never toward grey: lightness
// falls from the paper's to the picture's own, and the paper's veil lifts as the colour comes.
// style 1, the tray: the paper ahead of a calm diagonal wipe of developer stays blank; the front
// is a narrow wet sheen with a slightly darker, warmer band just behind it where the developer
// soaks in, and the print develops behind it the same way, ending crisp. Neither reads TIME, so
// a stepped tween (the render job's frames) gives the same pictures.
//
// The black-void key of ui_card_thumb is kept, so the swap back to that material at the end
// changes nothing on screen.

uniform float develop : hint_range(0.0, 1.0) = 1.0;
uniform int style = 0;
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
	float colour = smoothstep(0.42, 1.0, p);
	// The first image of the darks: their own values in warm sepia. The mid-tones and lights
	// come up in their own hues from the start, their chroma rising with their value, since
	// sepia under a green mid-tone passes through khaki-olive on its way to the colour.
	vec3 toned = min(vec3(l) * sepia_tint, vec3(1.0));
	float own = mix(colour, 1.0, smoothstep(0.18, 0.34, l));
	// Its colours arrive a little richer than they rest, so the turn from sepia to the picture's
	// own hues stays clear rather than dulling on the way, then settle.
	vec3 rich = clamp(vec3(l) + (img - vec3(l)) * (1.0 + 0.5 * (1.0 - colour)), 0.0, 1.0);
	vec3 print = mix(toned, rich, own);
	// The sepia stage keeps a veil of paper over it, so it stays light; the veil lifts as the
	// colour comes.
	float veil = mix(0.55, 1.0, colour * colour);
	return mix(paper, print, density * veil);
}

void vertex() {
	v_color = COLOR;
}

void fragment() {
	float t = clamp(develop, 0.0, 1.0);
	vec4 sharp = texture(TEXTURE, UV);
	// The photograph: the whole print at t, soft at first.
	vec2 uv = UV;
	float p = t;
	float r = soft_texels * pow(1.0 - t, 2.0);
	float sheen = 0.0;
	float soak = 0.0;
	if (style == 1) {
		// The tray: the developer's front crosses on a slow diagonal with a gentle swell, the
		// print develops over a third of the card's travel behind it, all full by develop 1.
		float d = (UV.x + UV.y * 0.45) / 1.45 + 0.02 * sin(UV.y * 7.0 + t * 3.0);
		float front = mix(-0.15, 1.15, smoothstep(0.0, 0.8, t));
		float behind = front - d;
		float fade = 1.0 - smoothstep(0.75, 1.0, t);
		// A narrow wet line at the front, and the soaked band just behind it.
		sheen = exp(-pow(behind / 0.018, 2.0)) * fade;
		soak = exp(-pow((behind - 0.06) / 0.045, 2.0)) * fade;
		uv = UV + vec2(0.0, 1.0) * TEXTURE_PIXEL_SIZE * sheen;
		p = max(clamp(behind / 0.4, 0.0, 1.0), smoothstep(0.8, 1.0, t));
		r = soft_texels * 0.6 * pow(1.0 - p, 2.0);
	}
	// A soft read: twelve taps on a golden-angle disc of radius r texels (TEXTURE cannot be
	// passed to a function in a canvas_item shader).
	vec4 img = texture(TEXTURE, uv);
	if (r > 0.05) {
		for (int i = 1; i < 12; i++) {
			float k = float(i);
			vec2 dir = vec2(cos(k * GOLDEN), sin(k * GOLDEN));
			img += texture(TEXTURE, uv + dir * TEXTURE_PIXEL_SIZE * r * sqrt(k / 11.0));
		}
		img /= 12.0;
	}
	vec3 col = print_at(img.rgb, p);
	// The soak deepens the paper a little and warms it; the sheen is a thin lighter line.
	float lc = luma(col);
	vec3 soaked = (vec3(lc) + (col - vec3(lc)) * 1.7) * 0.9;
	col = mix(col, clamp(soaked, 0.0, 1.0), soak * 0.6);
	col = mix(col, vec3(1.0, 0.99, 0.95), sheen * 0.55);
	float peak = max(sharp.r, max(sharp.g, sharp.b));
	float a = sharp.a * smoothstep(0.5 * key_below, key_below, peak);
	COLOR = vec4(col, a) * v_color;
}
