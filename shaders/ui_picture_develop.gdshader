shader_type canvas_item;

// A map picture developing in over its placeholder, like a photograph
// (scenes/ui/primitives/picture_develop.gd). `develop` runs 0..1: at 0 the picture is a pale
// warm wash tinted by its own colours, at 1 it is the picture as ui_card_thumb shows it.
//
// style 0, the photograph: the print rises out of the wash highlights first, shadows last,
// warm and low in colour at first, soft at first and sharpening; colour and contrast arrive
// last. style 1, the tray: a calm wipe of developer crosses the card on a slow diagonal with
// a warm luminous edge, and the print develops behind it the same way, ending crisp. Neither
// reads TIME, so a stepped tween (the render job's frames) gives the same pictures.
//
// The black-void key of ui_card_thumb is kept, so the swap back to that material at the end
// changes nothing on screen.

uniform float develop : hint_range(0.0, 1.0) = 1.0;
uniform int style = 0;
uniform float key_below = 0.02;
// The pale wash the print rises from, and the warm tone its first image takes.
uniform vec3 paper : source_color = vec3(0.99, 0.95, 0.87);
uniform vec3 sepia : source_color = vec3(1.0, 0.84, 0.62);
// The softest the print is, in texels of the picture, at develop 0.
uniform float soft_texels = 5.0;

varying vec4 v_color;

const float GOLDEN = 2.39996;

float luma(vec3 c) {
	return dot(c, vec3(0.299, 0.587, 0.114));
}

// The print at progress `p` (0 the wash, 1 the picture) for one pixel: highlights rise first,
// colour and full contrast last.
vec3 print_at(vec3 img, float p) {
	float l = luma(img);
	float start = (1.0 - l) * 0.35;
	float rise = smoothstep(start, start + 0.65, p);
	float colour = smoothstep(0.3, 1.0, p);
	vec3 early = min(vec3(l) * sepia * 1.12, vec3(1.0));
	vec3 toned = mix(early, img, colour);
	vec3 wash = mix(paper, img, 0.14);
	return mix(wash, toned, rise);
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
	float edge = 0.0;
	if (style == 1) {
		// The tray: the developer's front crosses on a slow diagonal with a gentle swell, the
		// print develops over a third of the card's travel behind it, all full by develop 1.
		float d = (UV.x + UV.y * 0.45) / 1.45 + 0.025 * sin(UV.y * 7.0 + t * 3.0);
		float front = mix(-0.2, 1.2, smoothstep(0.0, 0.8, t));
		float behind = front - d;
		edge = exp(-pow(behind / 0.06, 2.0)) * (1.0 - smoothstep(0.75, 1.0, t));
		uv = UV + vec2(0.0, 1.0) * TEXTURE_PIXEL_SIZE * edge * 1.5;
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
	col = min(col + vec3(1.0, 0.88, 0.66) * edge * 0.22, vec3(1.0));
	float peak = max(sharp.r, max(sharp.g, sharp.b));
	float a = sharp.a * smoothstep(0.5 * key_below, key_below, peak);
	COLOR = vec4(col, a) * v_color;
}
