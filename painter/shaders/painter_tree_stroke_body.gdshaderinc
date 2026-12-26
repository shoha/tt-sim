// The strokes' body, included by painter_tree_stroke.gdshader (a tree in leaf) and
// painter_tree_stroke_bare.gdshader (TREE_BARE: a bare season's leaf drop; card
// painter-winter-trees2: the drop's code in every season cost the eye view 0.23 ms in summer).
// Round 10 strokes of TREES. The look is stroke8.txt's (tree paths only); what changed is where a
// stroke comes from. There is no stroke mesh per tree: one shared block of quads is instanced,
// and the vertex stage builds each stroke from a data texture.
//   The source marker further down is replaced by one of
//     stroke10_src_b.txt  approach B (chosen): the stroke is DERIVED from its mass (an ellipsoid
//                         or a strand segment in mass_tex) and a hash of (mass seed, root, child)
//     stroke10_src_a.txt  approach A (probe): the stroke is READ, 24 bytes, from a_tex
//   Both fill the same locals; the rest of the shader does not know which ran.
// A stroke that is not drawn (wrong level, back-facing, thinned by the calm rule, past the end
// of its tree) leaves the vertex stage early with all four corners at one point.
// Instance: transform of the tree, INSTANCE_CUSTOM (tree row, first unit of this instance, [A: end]).
// Mesh: UV the quad corner, UV2.x the quad's index in the block.
// tree_tex, one row per tree: 0 (layer, base texel, ellipsoids, segments) 1 (segment table,
//   slot table, slots, instance line in row_map) 2 (hue + 0.5, value + 0.5, thin, moss)
//   3 (crown center, has crown) 4 (crown radii, several leaf forms) 5 (bounding sphere: center,
//   radius; tree_in_view) 7 (shadow table, shadow entries).

#include "res://painter/shaders/painter_tree.gdshaderinc"
#include "res://painter/shaders/light_pool.gdshaderinc"
#ifndef TREE_IMPOSTOR_BAKE
#include "res://painter/shaders/painter_cloud_shadow.gdshaderinc"
#ifndef TREE_GLASS
#include "res://painter/shaders/painter_air.gdshaderinc"
#endif
#endif
#ifdef TREE_BURN
#include "res://painter/shaders/painter_tree_burn.gdshaderinc"
varying flat float v_heat;
#endif
#ifdef TREE_IMPOSTOR_BAKE
uniform int bake_pass = 0;
uniform vec3 bake_center = vec3(0.0);
uniform float bake_radius = 10.0;
uniform vec3 bake_view_dir = vec3(0.0, 0.0, 1.0);

float bake_role_enc(float r_in, bool dep_fixed) {
	if (dep_fixed) {
		return 1.0;
	}
	if (r_in < 0.5) {
		return 0.0;
	}
	if (abs(r_in - 1.0) < 0.5) {
		return 0.25;
	}
	if (r_in > 7.5) {
		return 0.5;
	}
	return 0.75;
}
#endif

uniform sampler2DArray brushes : filter_linear_mipmap, repeat_disable;
uniform float stroke_scale = 1.0;
uniform float lod_level = 1.0;
// painter-perf-veg: a level 2 root draws 12 of its 16 children (the fourth quarter of each level 1
// child's footprint is not drawn), the others larger by the root of 16 / 12; pinned to
// PainterTreeMeshes.L2_CHILDREN by a test. The stroke vertex stage is the cost: 0.036 ms a child at
// the forest tokens view, the vertices launched, not the strokes that live.
const int L2_CHILDREN = 12;
uniform float painted_shadows = 1.0;
uniform float ground_y = 0.0;
uniform float silhouette = 0.0;
uniform float cap_on = 2.0;
uniform float bare = 0.0;
uniform float px_m = 0.0128;
uniform float far_rim = 0.35;

uniform sampler2DArray mass_tex : filter_nearest, repeat_disable;
uniform sampler2D tree_tex : filter_nearest, repeat_disable;
uniform sampler2D a_tex : filter_nearest, repeat_disable;
// Shadow strokes: one in shadow_k of round 8's, shadow_f times the size (round 9's saving).
uniform float shadow_k = 3.0;
uniform float shadow_f = 1.55;
// 1 = every stroke leaves early (measures what the vertex stage costs before the early exit).
uniform float kill10 = 0.0;
// A stroke whose root normal faces further from the camera than this (cosine) is not built: it
// sits behind its own clump. -2 = off (every stroke is built, as round 8 did).
uniform float back10 = -2.0;
// The burial test's threshold (squared unit radius inside a neighboring clump); 0 = off.
uniform float bury10 = 0.72;
// Round 11, a mask of its changes (0 = round 10's strokes exactly):
//   4  a bark stroke lies INSIDE its limb's outline: no wider than the limb, moved in from the
//      edge by its own half width, run along the grain, and toned by where it lies across the
//      round limb (so the strokes of a trunk share the block-in's one light and one shade side)
//   8  a pine bough (ellipsoid flag 256): needle flicks along the twig at its edge, calm level
//      dabs inside, a flat underside
//   16 the burial test is made where the stroke itself lies (level 1), as round 8 did, not only
//      at its root
uniform float fix11 = 0.0;
// Round 12, a mask of its changes (0 = round 11's strokes exactly):
//   1  a willow's strand mass (ellipsoid flag 512) tapers to a hem, and its strokes with it
//   2  pine boughs: needle flicks in fewer, larger tufts and of unequal size; unequal dabs
//   4  bark: the block-in carries the species' pattern (blockin12.txt), so plain bark strokes
//      are thinned where a role has a mark, a block mark (the pine's plates) is not stroked at
//      all, limbs down to one pixel wide keep their strokes, and a pine's strokes turn from
//      gray-brown to orange at the height the block-in does
uniform float fix12 = 0.0;
// Round 13, a mask of its changes (0 = round 12's strokes exactly):
//   1  a strand mass is a bent spindle (blockin13.txt) and its strokes run ALONG the strand where
//      they lie, each a little off its neighbor (round 12: every stroke exactly vertical)
//   2  moss: a low patch on the shaded side of the foot (as the block-in)
//   4  a trim mark on foliage (the rowan's berries) is drawn only inside a few BUNCHES (a slow
//      noise picks them, on the sides and underside of the crown), many small dabs together,
//      hung a little below their leaf (round 12: one mark in five strokes, anywhere)
uniform float fix13 = 0.0;
// Which strokes this node draws: 0, 1, 2 the level; 3 the shadow strokes.
uniform float pass10 = 1.0;

varying flat vec3 v_col;
varying flat float v_brush;
varying vec2 v_uv;
// tt-sim: the stroke's canopy fade key (-1 a stem stroke, kept); the fragment's world point for
// light()'s cast step (light() has no VERTEX).
varying flat float v_key;
#ifndef TREE_IMPOSTOR_BAKE
// The brush window's ghost of this tree, 0..1 (live_tree_ghost).
varying flat float v_ghost;
varying vec3 v_wp_light;
#endif

vec4 mt(int addr, int layer) {
	return texelFetch(mass_tex, ivec3(addr & 255, addr >> 8, layer), 0);
}

// True when `pt` lies inside one of the four neighbors listed in the clump's texel 9.
bool buried11(vec3 pt, int rec, int base, int layer) {
	vec4 e9 = mt(rec + 9, layer);
	for (int nb = 0; nb < 4; nb++) {
		if (e9[nb] > -0.5) {
			int nr = base + int(e9[nb] + 0.5);
			vec3 nq = pt - mt(nr, layer).xyz;
			vec3 x1 = mt(nr + 1, layer).xyz;
			vec3 x2 = mt(nr + 2, layer).xyz;
			vec3 x3 = mt(nr + 3, layer).xyz;
			vec3 nu = vec3(dot(nq, x1) / dot(x1, x1), dot(nq, x2) / dot(x2, x2), dot(nq, x3) / dot(x3, x3));
			if (dot(nu, nu) < bury10) {
				return true;
			}
		}
	}
	return false;
}

uint h10(uint x) {
	x ^= x >> 16u;
	x *= 2146121005u;
	x ^= x >> 15u;
	x *= 2221713035u;
	x ^= x >> 16u;
	return x;
}

// A random number in 0..1 for (mass seed, key, channel).
float r10(uint seed, uint key, uint ch) {
	return float(h10(seed * 2654435769u + h10(key * 2246822519u + ch * 3266489917u + 1u)) >> 8u) / 16777216.0;
}

bool level_shown(float rnd, float level, float lam_in) {
	float vis = (1.0 - smoothstep(0.5, 1.0, abs(clamp(lam_in, 0.0, 2.0) - level))) * 1.3;
	return vis > fract(rnd * 3.71 + 0.137) + 0.0001;
}

vec3 fib10(int i, int count, float spin) {
	float y = 1.0 - 2.0 * (float(i) + 0.5) / float(count);
	float r = sqrt(max(1.0 - y * y, 0.0));
	float a = spin + 2.39996323 * float(i);
	return vec3(cos(a) * r, y, sin(a) * r);
}

void ell_at(vec3 u, vec3 c, vec3 mx, vec3 my, vec3 mz, out vec3 p, out vec3 n) {
	p = c + mx * u.x + my * u.y + mz * u.z;
	n = normalize(mx * (u.x / dot(mx, mx)) + my * (u.y / dot(my, my)) + mz * (u.z / dot(mz, mz)));
}

vec3 ell_u(vec3 p, vec3 c, vec3 mx, vec3 my, vec3 mz) {
	vec3 d = p - c;
	return normalize(vec3(dot(mx, d) / dot(mx, mx), dot(my, d) / dot(my, my), dot(mz, d) / dot(mz, mz)) + vec3(0.0, 1e-7, 0.0));
}

vec3 form_n(vec3 p, vec3 c, vec3 r) {
	vec3 q = (p - c) / r;
	return dot(q, q) > 1e-8 ? normalize(q) : vec3(0.0, 1.0, 0.0);
}

// `t` (perpendicular to `n`) turned about `n`.
vec3 rot_about(vec3 t, vec3 n, float a) {
	return t * cos(a) + cross(n, t) * sin(a);
}

// A child's place in its parent's footprint (PPainter2._child): quarter q, jittered.
vec3 child_off(vec3 n, int q, uint seed, uint key, float s) {
	vec3 t1 = cross(n, vec3(0.0, 1.0, 0.0));
	if (dot(t1, t1) < 1e-4) {
		t1 = cross(n, vec3(1.0, 0.0, 0.0));
	}
	t1 = normalize(t1);
	vec3 t2 = cross(n, t1);
	float sx = ((q & 1) != 0 ? 0.25 : -0.25) + (r10(seed, key, 1u) - 0.5) * 0.2;
	float sz = ((q & 2) != 0 ? 0.25 : -0.25) + (r10(seed, key, 2u) - 0.5) * 0.2;
	return (t1 * sx + t2 * sz) * s;
}

// The long axis of a stroke in the tangent plane (PPainter.stroke_dir): `ref` projected, turned
// a quarter when `across`, then twisted.
vec3 dir_of(vec3 ref, vec3 n, bool across, float twist) {
	vec3 t = ref - n * dot(ref, n);
	if (dot(t, t) < 1e-4) {
		t = vec3(1.0, 0.0, 0.0) - n * n.x;
	}
	if (dot(t, t) < 1e-4) {
		t = vec3(0.0, 0.0, -1.0) + n * n.z;
	}
	t = normalize(t);
	if (across) {
		t = normalize(cross(n, t));
	}
	return rot_about(t, n, twist);
}

void vertex() {
	bool alive = false;
	float role = 0.0;
	float rnd = 0.0;
	float level = 1.0;
	float rho = 0.0;
	bool bush_s = false;
	float tone_rnd = 0.0;
	float size_rnd = 0.0;
	float flutter = 0.0;
	float wphase = 0.0;
	float ww0 = 0.0;
	float mass_m = 0.0;
	int fl = 8;
	int inst = 0;
	float hue_o = 0.0;
	float value_o = 0.0;
	float thin_i = 0.0;
	vec3 a_p = vec3(0.0);
	vec3 a_n = vec3(0.0, 1.0, 0.0);
	vec3 a_d = vec3(1.0, 0.0, 0.0);
	vec3 a_tn = vec3(0.0, 1.0, 0.0);
	vec3 a_fn = vec3(0.0, 1.0, 0.0);
	// A pine bough's twig direction.
	bool bough = false;
	vec3 a_tw = vec3(0.0, 1.0, 0.0);
	int fix = int(fix11 + 0.5);
	int fix2 = int(fix12 + 0.5);
	int fix3 = int(fix13 + 0.5);
	// The direction of the strand a stroke lies on (zero = not a strand mass), and its hem fraction.
	vec3 own13 = vec3(0.0);
	float hem15 = 0.0;
	float e_lam = lod_level;
	float e_px = px_m;
	VERTEX = vec3(0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
	v_col = vec3(0.0);
	v_brush = 0.0;
	v_uv = vec2(0.0);
#ifdef TREE_BURN
	v_heat = 0.0;
#endif

	// One pass: `break` leaves the stage early (a vertex stage cannot `return`), the outputs above
	// stay as they are (a collapsed vertex). Only foliage clump slots (st.y < -0.5) exist in the
	// slot table while wood19 is active, and camera passes run pass10 in 0..2 (never shadow strokes).
	for (int once = 0; once < 1; once++) {
	vec3 box_c;
	vec3 box_h;
	if (tree_view_box(texelFetch(tree_tex, ivec2(5, int(INSTANCE_CUSTOM.x + 0.5)), 0),
			texelFetch(tree_tex, ivec2(6, int(INSTANCE_CUSTOM.x + 0.5)), 0), MODEL_MATRIX, VIEW_MATRIX,
			PROJECTION_MATRIX, e_px, box_c, box_h)) {
		int trow = int(INSTANCE_CUSTOM.x + 0.5);
		int first = int(INSTANCE_CUSTOM.y + 0.5);
		vec4 t0 = texelFetch(tree_tex, ivec2(0, trow), 0);
		vec4 t1 = texelFetch(tree_tex, ivec2(1, trow), 0);
		int layer = int(t0.x + 0.5);
		int base = int(t0.y + 0.5);
		int lvl = int(pass10 + 0.5);
		vec3 vcam10 = PROJECTION_MATRIX[3][3] == 0.0 ? normalize(INV_VIEW_MATRIX[3].xyz - MODEL_MATRIX[3].xyz) : normalize(INV_VIEW_MATRIX[2].xyz);
		level = float(lvl);
		int per_root = lvl == 0 ? 1 : (lvl == 1 ? 4 : L2_CHILDREN);
		int q = int(UV2.x + 0.5);
		// A level's quad is root `wi / per_root` of slot `slot` (two roots a slot).
		int slot = first + q / (2 * per_root);
		int wi = q % (2 * per_root);
		vec4 t7 = texelFetch(tree_tex, ivec2(7, trow), 0);
		// The slots this draw runs: in leaf the pack's live prefix (the slots of roots the burial test
		// kills come last, PainterTreeBurial), a bare season's variant runs them all.
#ifdef TREE_BARE
		int n_run = int(t1.z + 0.5);
#else
		int n_run = int(t7.z + 0.5);
#endif
		if (slot < n_run) {
			vec4 st = mt(base + int(t1.y + 0.5) + slot, layer);
			int rec = base + int(st.x + 0.5);
			// An ellipsoid slot's second root is the next one (st.y = -1) or st.y = -(2 + that root).
			int k = int(st.w + 0.5) + wi / per_root;
			if (wi >= per_root && st.y < -1.5) {
				k = int(-st.y - 1.5);
			}
			int c1 = lvl >= 1 ? (wi / (per_root / 4)) % 4 : 0;
			int c2 = wi % (lvl == 2 ? per_root / 4 : 4);
			uint key0 = uint(k);
			uint key1 = uint(k * 4 + c1) + 1000000u;
			uint key2 = uint(k * 16 + c1 * 4 + c2) + 2000000u;
			uint keyl = lvl == 0 ? key0 : (lvl == 1 ? key1 : key2);
			uint seed = 0u;
			if (st.y < -0.5) {
				// An ellipsoid: a clump of foliage (or the hollow of an old stem).
				vec4 e0 = mt(rec, layer);
				vec4 e8 = mt(rec + 8, layer);
				seed = uint(e8.x + 0.5);
				rnd = r10(seed, keyl, 4u);
				bool leafy = e0.w < 0.5 || e0.w > 7.5;
				// A clump a bare season dropped draws nothing.
#ifdef TREE_BARE
				float drop = e0.w < 0.5 ? tree_leaf_drop(int(t1.w + 0.5)) : 0.0;
				bool fallen = tree_leaf_fallen(e8.x, drop);
				// A kept clump of a bare tree is loose: a share of its strokes (no block-in under them).
				fallen = fallen || (drop > 0.0 && r10(seed, keyl, 24u) > TREE_DRY_STROKES);
#else
				// In leaf: constants, so the compiler folds every drop test away.
				const float drop = 0.0;
				const bool fallen = false;
#endif
				vec4 e6 = mt(rec + 6, layer);
				int n_roots = int(e6.w + 0.5);
				if (k < n_roots && !fallen && level_shown(rnd, level, e_lam) && !(bare > 0.5 && leafy)) {
					alive = true;
					vec4 e1 = mt(rec + 1, layer);
					vec4 e2 = mt(rec + 2, layer);
					vec4 e3 = mt(rec + 3, layer);
					vec4 e4 = mt(rec + 4, layer);
					vec4 e5 = mt(rec + 5, layer);
					int efl = int(e1.w + 0.5);
					vec3 p;
					vec3 n;
					ell_at(fib10(k, n_roots, r10(seed, 0u, 7u) * 6.2832), e0.xyz, e1.xyz, e2.xyz, e3.xyz, p, n);
					vec3 p_root = p;
					vec3 n_root = n;
					// A root that faces well away from the camera is behind its own clump.
					alive = dot(mat3(MODEL_MATRIX) * n_root, vcam10) >= back10;
					bool bury_on = bury10 > 0.0 && drop <= 0.0;
#ifdef TREE_BARE
					// In leaf, PainterTreeBurial already filtered buried roots out of the live prefix
					// (t7.z); bare runs the full table so conifers still run the root burial test here.
					if (bury_on) {
						vec4 e9 = mt(rec + 9, layer);
						for (int nb = 0; nb < 4; nb++) {
							if (alive && e9[nb] > -0.5) {
								int nr = base + int(e9[nb] + 0.5);
								vec3 nq = p_root - mt(nr, layer).xyz;
								vec3 x1 = mt(nr + 1, layer).xyz;
								vec3 x2 = mt(nr + 2, layer).xyz;
								vec3 x3 = mt(nr + 3, layer).xyz;
								vec3 nu = vec3(dot(nq, x1) / dot(x1, x1), dot(nq, x2) / dot(x2, x2), dot(nq, x3) / dot(x3, x3));
								alive = dot(nu, nu) >= bury10;
							}
						}
					}
#endif
					if (alive) {
					if (lvl >= 1) {
						vec3 pc = p + child_off(n, c1, seed, key1, e5.w);
						ell_at(ell_u(pc, e0.xyz, e1.xyz, e2.xyz, e3.xyz), e0.xyz, e1.xyz, e2.xyz, e3.xyz, p, n);
						// Level 1 stroke burial test where it lies (level 2 children follow).
						if ((fix & 16) != 0 && bury_on && buried11(p, rec, base, layer)) {
							alive = false;
						}
					}
					// The form normal and rho are those of the level 1 stroke (its children share them).
					vec3 pf = p;
					if (lvl == 2) {
						vec3 pc2 = p + child_off(n, c2, seed, key2, e5.w * 0.5);
						ell_at(ell_u(pc2, e0.xyz, e1.xyz, e2.xyz, e3.xyz), e0.xyz, e1.xyz, e2.xyz, e3.xyz, p, n);
					}
					a_p = p;
					if ((efl & 512) != 0 && (fix2 & 1) != 0) {
						// A willow's strand mass tapers to its hem.
						float uy = clamp(dot(a_p - e0.xyz, e2.xyz) / dot(e2.xyz, e2.xyz), -1.0, 1.0);
						float tq = (1.0 - uy) * 0.5;
						float l0 = max(2.0 * sqrt(max(tq * (1.0 - tq), 0.0)), 0.08);
						if ((fix3 & 1) != 0) {
							// A spindle from the twig to a pointed hem, bent out and down.
							vec3 bend = mt(rec + 7, layer).xyz;
							float prof = mix(0.8, 1.0, smoothstep(0.0, 0.22, tq)) * pow(max(1.0 - smoothstep(0.22, 1.0, tq), 0.0), 0.75);
							a_p += ((a_p - e0.xyz) - e2.xyz * uy) * (min(prof / l0, 3.0) - 1.0);
							a_p += bend * (1.0 - (1.0 - tq) * (1.0 - tq));
							own13 = normalize(bend * (1.0 - tq) - e2.xyz); hem15 = tq;
						} else {
							float lk = min(smoothstep(0.0, 0.1, tq) * mix(1.0, 0.4, smoothstep(0.15, 1.0, tq)) / l0, 3.0);
							a_p += ((a_p - e0.xyz) - e2.xyz * uy) * (lk - 1.0);
							a_p += e2.xyz * (1.0 - 2.0 * (tq < 0.1 ? tq * 0.25 : 0.025 + (tq - 0.1) * (0.975 / 0.9)) - uy);
						}
					}
					if (drop > 0.0) {
						// A bare tree's kept clump is a small knot of dry leaves drawn toward its middle.
						a_p = mix(e0.xyz, a_p, TREE_DRY_SHRINK);
					}
					a_n = n;
					a_tn = (efl & 128) != 0 ? normalize(mix(n_root, normalize(p_root - e6.xyz), 0.45)) : n_root;
					a_fn = a_tn;
					bush_s = (efl & 1024) != 0;
					if ((efl & 4) != 0) {
						vec4 t3 = texelFetch(tree_tex, ivec2(3, trow), 0);
						vec4 t4 = texelFetch(tree_tex, ivec2(4, trow), 0);
						bool blend = (efl & 16) != 0;
						vec3 fnv = form_n(pf, e4.xyz, e5.xyz);
						if (blend) {
							fnv = normalize(fnv * 0.6 + form_n(pf, t3.xyz, t4.xyz) * 0.4);
						}
						a_fn = fnv;
						rho = clamp(length((pf - (blend ? t3.xyz : e4.xyz)) / (blend ? t4.xyz : e5.xyz)), 0.0, 1.0);
					}
					// The stroke's long axis: a whorl's fronds run out and down from its apex, a
					// hanging pad's marks hang, everything else lies across the up direction.
					float jr = r10(seed, keyl, 8u) - 0.5;
					bool done = false;
					if ((efl & 256) != 0 && (fix & 8) != 0) {
						// A pine bough: flat beneath; its dabs lie level, its twigs run out and up.
						bough = true;
						if (a_p.y < e0.y) {
							a_p.y = e0.y + (a_p.y - e0.y) * 0.4;
						}
						vec4 e7 = mt(rec + 7, layer);
						vec3 dd = normalize(vec3(p.x - e7.x, 0.0, p.z - e7.z) + vec3(0.0001, 0.0, 0.0));
						a_tw = normalize(dd - vec3(0.0, 1.0, 0.0) * e7.w + vec3(jr, 0.0, -jr) * 0.5);
						a_d = dir_of(vec3(0.0, 1.0, 0.0), n, true, jr * 0.5);
						done = true;
					}
					if (!done && (efl & 32) != 0) {
						vec4 e7 = mt(rec + 7, layer);
						vec3 dd = vec3(p.x - e7.x, 0.0, p.z - e7.z);
						if (dot(dd, dd) > 1e-5) {
							dd = normalize(dd) - vec3(0.0, 1.0, 0.0) * e7.w;
							vec3 tt = dd - n * dot(dd, n);
							if (dot(tt, tt) > 1e-4) {
								a_d = rot_about(normalize(tt), n, jr * 0.5);
								done = true;
							}
						}
					}
					if (!done && (efl & 64) != 0) {
						vec3 tt = vec3(0.0, -1.0, 0.0) + n * n.y;
						if (dot(tt, tt) > 1e-4) {
							a_d = rot_about(normalize(tt), n, jr * 0.6);
							done = true;
						}
					}
					if (!done) {
						bool trim = abs(e0.w - 5.0) < 0.5;
						a_d = dir_of(trim ? normalize(e2.xyz) : vec3(0.0, 1.0, 0.0), n, !trim, jr * (trim ? 0.1 : 2.2));
					}
					role = e0.w;
					fl = 8 | (efl & 5);
					mass_m = e4.w;
					wphase = e2.w;
					ww0 = e3.w;
					tone_rnd = r10(seed, key0, 3u);
					}
				}
			}
			if (alive) {
				vec4 t2 = texelFetch(tree_tex, ivec2(2, trow), 0);
				inst = int(t1.w + 0.5);
				hue_o = t2.x - 0.5;
				value_o = t2.y - 0.5;
				thin_i = t2.z;
				size_rnd = r10(seed, keyl, 5u);
				flutter = r10(seed, keyl, 6u);
			}
		}
	}


	if (alive) {
		bool frond = (fl & 1) != 0;
		float under = (fl & 2) != 0 ? 1.0 : 0.0;
		float has_form = (fl & 4) != 0 ? 1.0 : 0.0;
		float flex = (fl & 8) != 0 ? 1.0 : 0.0;
		float srow = row_of(role, inst);
		int ri = int(srow + 0.5);
		vec4 rp0 = texelFetch(role_params, ivec2(ri, 0), 0); // size, aspect, brush, density
		vec4 rp1 = texelFetch(role_params, ivec2(ri, 1), 0); // align, lift, jitter, size var
		vec4 rp2 = texelFetch(role_params, ivec2(ri, 2), 0); // patch mix, patch freq, deposit weight, block-in
		vec4 rp3 = texelFetch(role_params, ivec2(ri, 3), 0); // hang, sky, layer, rise
		vec4 rp4 = texelFetch(role_params, ivec2(ri, 4), 0); // mark, mark value, turn + 2 trim, mark size
		vec4 rp5 = texelFetch(role_params, ivec2(ri, 5), 0); // cap, far, mark brush, mark aspect
		vec4 rp6 = texelFetch(role_params, ivec2(ri, 6), 0); // grain, fill
		bool foliage = role < 0.5 || role > 7.5;
		under *= 1.0 - bare;
		bool big18 = foliage && fract(rnd * 47.3 + 0.9) < turn_big18;
		// Early drop for density, thinning or bare-season foliage before wind and placement.
		float rnd2h = fract(rnd * 11.13 + 0.31);
		if (step(rnd2h, rp0.w) * step(thin_i, fract(rnd2h * 7.31 + rnd)) < 0.5 || (bare > 0.5 && foliage)) {
			break;
		}
		vec3 wp = (MODEL_MATRIX * vec4(a_p, 1.0)).xyz;
		vec3 anchor = wp;
		mat3 m3 = mat3(MODEL_MATRIX);
		vec3 wn = normalize(m3 * a_n);
		vec3 wd = normalize(m3 * a_d);
		vec3 tn = normalize(m3 * a_tn);
		vec3 fnw = normalize(m3 * a_fn);
		vec3 to_sun = -normalize(sun_dir);
		bool is_mark = fract(rnd * 29.3 + 0.71) < rp4.x;
		int mk = int(rp4.z + 0.5);
		if ((fix3 & 4) != 0 && (mk & 2) != 0 && foliage) {
			float bunch = smoothstep(0.56, 0.63, p_noise(anchor * 1.5 + 21.0)) * step(wn.y, 0.6);
			is_mark = fract(rnd * 29.3 + 0.71) < min(rp4.x * 3.5, 0.9) * bunch;
		}
		if (fix15 > 0.5 && dot(own13, own13) > 0.5) {
			// A strand mass is broad dabs; its fine marks are drawn at the hem only.
			is_mark = is_mark && hem15 > 0.5;
		}
		if (dot(own13, own13) > 0.5) {
			vec3 od = normalize(m3 * own13);
			wd = normalize(od + cross(wn, od) * ((fract(rnd * 13.1 + 0.3) - 0.5) * 0.5) + vec3(0.0003, 0.0, 0.0));
		} else if (abs(rp3.x) > 0.01) {
			wd = normalize(mix(wd, vec3(0.0, -sign(rp3.x), 0.0), abs(rp3.x)) + vec3(0.0003, 0.0, 0.0));
		}
		if (is_mark && (mk & 1) != 0) {
			wd = normalize(cross(wn, wd) + vec3(0.0, 0.0003, 0.0));
		}

		float wrot = 0.0;
		float gust_here = 0.0;
		if (wind_amp > 0.0) {
			float wgt = ww0 * (0.25 + 0.75 * rho * rho);
			gust_here = gust(anchor.xz);
			wp += tree_flex(anchor, MODEL_MATRIX[3].xyz, flex);
			wp += mass_sway(wphase, ww0);
			wp += edge_push(anchor, wgt);
			float fph = flutter * 6.2832;
			float fl_amt = wgt * (1.0 - 0.4 * calm) * (foliage ? 1.0 : 0.0);
			wp += wd * sin(TIME * 4.6 + fph) * wind_amp * 0.45 * fl_amt * (0.3 + gust_here);
			wrot = sin(TIME * 5.5 + fph * 2.7) * (0.32 + 0.3 * abs(rp3.x)) * fl_amt * (0.2 + gust_here) * min(1.0, wind_amp * 6.0);
		}

		vec3 cam_pos = INV_VIEW_MATRIX[3].xyz;
		bool persp = PROJECTION_MATRIX[3][3] == 0.0;
		vec3 to_cam = persp ? normalize(cam_pos - wp) : normalize(INV_VIEW_MATRIX[2].xyz);

		// Level visibility.
		float lam = e_lam;
		float vis = (1.0 - smoothstep(0.5, 1.0, abs(clamp(lam, 0.0, 2.0) - level))) * 1.3;
		float thr = fract(rnd * 3.71 + 0.137);
		float keep = vis > thr + 0.0001 ? 1.0 : 0.0;
		float grow = mix(0.72, 1.0, clamp((vis - thr) / 0.3, 0.0, 1.0));
		float comp = exp2(clamp(-(lam - level) * 0.5, -1.0, 1.0));
		float sv = mix(1.0 - rp1.w, 1.0 + rp1.w, size_rnd);
		float l2c = level > 1.5 ? inversesqrt(float(L2_CHILDREN) / 16.0) : 1.0;
		float size = rp0.x * stroke_scale * exp2(1.0 - level) * comp * grow * sv * l2c;
		float aspect = rp0.y;
		float align = rp1.x;
		float lift = rp1.y;
		float brush = rp0.z;
		if (frond) {
			aspect = max(aspect, 3.4);
			align = 0.8;
			brush = rp0.z > 2.5 ? rp0.z : 2.0;
			lift *= 0.5;
			size *= 1.2;
		}
		if (is_mark) {
			size *= rp4.w;
			aspect = rp5.w > 0.0 ? rp5.w : aspect;
			brush = rp5.z > -0.5 ? rp5.z : brush;
		}
		// Wide-view rule: a stroke is bounded by the mass it sits on.
		float far7 = cap_on > 1.5 ? 1.0 - smoothstep(0.0, 1.0, lam) : 0.0;
		if (cap_on > 0.5 && rp5.x > 0.0 && mass_m > 0.0) {
			float facing = smoothstep(0.45, 0.85, dot(wn, to_cam));
			size = min(size, rp5.x * mass_m * (is_mark ? rp4.w : 1.0) * (1.0 + far7 * (far_rim + (1.8 - far_rim) * facing)));
		}
		if (cap_on > 1.5) {
			size = max(size, e_px * 3.0);
		}
		// A pine bough: needle flicks along the twig at its edge, calm dabs inside.
		bool flick = false;
		if (bough) {
			float rimv = 1.0 - abs(dot(wn, to_cam));
			float hsh = fract(rnd * 7.77 + 0.13);
			float tuft = smoothstep(0.3, 0.5, p_noise(anchor * 1.9 + 4.0));
			flick = wn.y > -0.7 && ((rimv > 0.45 && hsh < 0.9 * tuft) || hsh < 0.2 * tuft);
			if ((fix2 & 2) != 0) {
				tuft = smoothstep(0.42, 0.6, p_noise(anchor * 1.25 + 4.0));
				flick = wn.y > -0.45 && ((rimv > 0.48 && hsh < 0.8 * tuft) || hsh < 0.13 * tuft);
				size *= flick ? mix(0.65, 1.25, fract(rnd * 3.3 + 0.4)) : mix(0.8, 1.3, fract(rnd * 6.1 + 0.2));
			}
			if (flick) {
				vec3 tw = normalize(m3 * a_tw);
				tw.y *= smoothstep(-0.7, 0.1, wn.y);
				wd = normalize(tw * 0.7 + wn * 0.8);
				size *= 0.85;
				aspect = 1.7;
				brush = 13.0;
				align = 0.0;
			} else {
				size *= 1.15;
			}
		}

		vec3 ln = normalize(mix(tn, fnw, calm * 0.8 * has_form * (1.0 - rp3.z)));
		float ndl = dot(ln, to_sun) - under * 0.35 * calm * crown_occ;
		if (foliage) {
			ndl = crown_ndl18(ndl);
		}

		keep *= step(-0.4, dot(wn, to_cam));
		float edge = 1.0 - min(1.0, min(abs(ndl - tone_lo), abs(ndl - tone_hi)) * 4.0);
		if (foliage && turn_half18 > 0.0) {
			edge = crown_edge18(ndl);
		}
		float rim = 1.0 - max(0.0, dot(normalize(mix(wn, fnw, 0.7 * has_form)), to_cam));
#ifdef TREE_IMPOSTOR_BAKE
		edge = max(0.35, rim * rim);
#else
		edge = max(edge, rim * rim);
#endif
		if (is_mark || flick) {
			edge = 1.0;
		}
		float thin = calm * 0.7 * (1.0 - edge) * (1.0 - rp6.y);
		float farness = clamp(1.0 - lam, 0.0, 1.0) * (abs(cap_on - 1.0) < 0.5 ? 1.0 : 0.0) * rp5.y;
		thin = max(thin, farness * (1.0 - edge * edge));
		keep *= step(fract(rnd * 17.77 + 0.21), 1.0 - thin);
		float dep = deposit * rp2.z * smoothstep(0.1, 0.55, wn.y);
		bool dep_on = dep > dep_threshold(anchor, fract(rnd * 23.17 + 0.4));
		if (role > 7.5) {
			dep_on = !flick && shelf18(wn.y, rp2.z, anchor, fract(rnd * 23.17 + 0.4));
		}
		if (rp2.w < 0.5 && has_form > 0.5 && !dep_on) {
			keep = 0.0;
		}
		keep *= 1.0 - kill10;
		if (big18) {
			size *= 1.4;
		}

		if (keep > 0.0) {
			float len = size * sqrt(aspect);
			float wid = size * inversesqrt(aspect);
			vec3 ax = wd - to_cam * dot(wd, to_cam);
			ax = dot(ax, ax) < 0.003 ? normalize(INV_VIEW_MATRIX[0].xyz) : normalize(ax);
			vec3 ay = cross(to_cam, ax);
			vec3 sy = cross(wn, wd);
			sy *= dot(sy, ay) < 0.0 ? -1.0 : 1.0;
			vec3 bx0 = normalize(mix(ax, wd, align));
			vec3 by0 = normalize(mix(ay, sy, align));
			float cr = cos(wrot);
			float sr = sin(wrot);
			vec3 bx = bx0 * cr + by0 * sr;
			vec3 by = by0 * cr - bx0 * sr;
			wp += wn * lift * size * (0.3 + 0.7 * rnd);
			if (is_mark && (fix3 & 4) != 0 && (mk & 2) != 0 && foliage) {
				wp.y -= size * 0.6;
			}
			float shift = 0.4 * abs(rp3.x) + (flick ? 0.42 : 0.0);
			vec3 center = wp + bx * shift * len;
			wp = center + bx * (UV.x - 0.5) * len + by * (UV.y - 0.5) * wid;
			VERTEX = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
			v_brush = brush;
			bool flip = fract(rnd * 5.3) > 0.5;
			v_uv = brush > 2.5 ? vec2(UV.x, flip ? 1.0 - UV.y : UV.y) : mix(UV, 1.0 - UV, flip ? 1.0 : 0.0);
			// Tone and color, once per stroke.
			float patch_n = p_noise(anchor * rp2.y + role * 17.0);
			float per = mix(mix(tone_rnd, rnd, 0.2), 0.5, calm * 0.45);
			float variant = mix(per, patch_n, rp2.x) + hue_o;
			if (rp3.w > 0.0) {
				variant = smoothstep(rp3.w - 1.6, rp3.w + 1.6, anchor.y - MODEL_MATRIX[3].y) + (per - 0.5) * 0.25;
			}
			float jit = ((fract(tone_rnd * 13.7) - 0.5) * 2.0 + (fract(rnd * 5.9) - 0.5) * 0.35) * rp1.z * (1.0 - calm * 0.9);
			if (foliage) {
				jit += (p_noise(anchor * 0.8 + 17.0) - 0.5) * turn17 + (fract(rnd * 5.9) - 0.5) * 0.5 * turn17;
				if (big18) {
					jit += (fract(rnd * 83.1 + 0.3) < 0.5 ? -1.0 : 1.0) * (tone_hi - tone_lo) * max(2.0 * turn_half18, 0.4);
				}
			}
			float t = tone3(ndl, jit, mix(0.13, 0.01, calm));
			if (foliage) {
				t = crown_tone18(ndl + jit, mix(0.13, 0.01, calm));
			}
			float row_c = srow;
			float value = 1.0 + (fract(rnd * 41.7 + 0.3) - 0.5) * 2.0 * rp6.x;
			t += patch17(anchor) * 0.45;
			if (calm > 0.5) {
				if (form_occ(anchor + wn * 0.05, to_sun, inst) > 0.5) {
					float t_cast = clamp((foliage ? crown_cast18 : 0.1) + jit * 0.35, 0.03, foliage ? 0.5 : 0.3);
					if (bush_s) {
						t_cast = bush_cast_tone(mix(p_noise(anchor * BUSH_CAST_F + 5.0), fract(rnd * 17.3 + 0.2), 0.45), wn.y);
					}
					t = min(t, t_cast);
				}
			}
			if (is_mark) {
				value = rp4.y;
				if ((mk & 2) != 0) {
					row_c = row_of(5.0, inst);
					t = max(t, 0.5);
				}
			}
			if (dep_on) {
				row_c = dep_row;
				value = 1.0;
			}
			v_col = palette_at(t + value_o, row_c, variant) * value;
#ifdef TREE_BURN
			{
				// A leaf mark that has burnt through collapses (the fragment discards it).
				float up_b = clamp((anchor.y - MODEL_MATRIX[3].y - (box_c.y - box_h.y)) / max(2.0 * box_h.y, 0.5), 0.0, 1.0);
				float rb = fract(rnd * 3.71 + 0.31);
				float s_b = burn_since(up_b, rb);
				if (burn_gone(s_b, rb, foliage)) {
					v_uv = vec2(-1.0);
				}
				float heat_b = 0.0;
				v_col = burn_paint(v_col, s_b, rb, !foliage, heat_b);
				v_heat = heat_b;
			}
#endif
			v_col = haze17(v_col, -(VIEW_MATRIX * vec4(anchor, 1.0)).z);
			if (lp_any_active()) {
				vec3 lp_n = fnw;
				if (foliage) {
					int lrow = int(INSTANCE_CUSTOM.x + 0.5);
					lp_n = m3 * form_n(a_p, texelFetch(tree_tex, ivec2(3, lrow), 0).xyz, texelFetch(tree_tex, ivec2(4, lrow), 0).xyz);
				}
				if (lp_is_enclosed()) {
					v_col = lp_plant_paint(lp_plant(MODEL_MATRIX[3].xyz, anchor, lp_n), v_col, fnw.y);
				} else if (lp_is_outdoor()) {
					vec4 olp = lp_plant(MODEL_MATRIX[3].xyz, anchor, lp_n);
					v_col = lp_outdoor_lift(v_col, olp, anchor.xz, v_col, 0.85);
				}
			}
#ifdef TREE_IMPOSTOR_BAKE
			{
				float b_role = (is_mark && (mk & 2) != 0) ? 5.0 : role;
				float b_bias = -under * 0.35 * calm * crown_occ + jit + (value - 1.0) * 0.35;
				float b_depth = clamp(dot(center - bake_center, bake_view_dir) / max(2.0 * bake_radius, 0.01) + 0.5, 0.0, 1.0);
				float b_snow_r = foliage ? clamp(smoothstep(0.1, 0.55, wn.y) / max(dep_threshold(anchor, fract(rnd * 23.17 + 0.4)), 0.15) * 0.25, 0.0, 1.0) : 0.0;
				if (bake_pass == 0) {
					v_col = vec3(bake_role_enc(b_role, false), clamp(b_bias * 0.5 + 0.5, 0.0, 1.0), clamp(variant, 0.0, 1.0));
				} else if (bake_pass == 1) {
					v_col = clamp(normalize(ln) * 0.5 + 0.5, vec3(0.0), vec3(1.0));
				} else {
					v_col = vec3(b_depth, b_snow_r, 0.0);
				}
			}
#endif
			if (silhouette > 1.5) {
				v_col = foliage ? vec3(0.0) : vec3(1.0);
			} else if (silhouette > 0.5) {
				v_col = vec3(0.0);
			}
		}
	}
	}
	// Canopy fade key for the whole stroke.
	v_key = fract(rnd * 7.31 + 0.13);
	// A tree standing in a held live Water stroke's water gives way into its foot, crown and stems
	// together (live_tree_keep, card tree-giveway-ease; W2b's binary collapse for an unstamped tree);
	// so does a tree a landing drops or brings (its stamp, PainterTreeSettle).
#ifndef TREE_IMPOSTOR_BAKE
	v_ghost = water_clock > 0.0 ? live_tree_ghost(texelFetch(tree_tex, ivec2(6, int(INSTANCE_CUSTOM.x + 0.5)), 0).w) : 0.0;
	if (tree_keep_live()) {
		float wk = live_tree_keep(MODEL_MATRIX[3].xyz, texelFetch(tree_tex, ivec2(7, int(INSTANCE_CUSTOM.x + 0.5)), 0).w);
		VERTEX = live_tree_shrink(VERTEX, (VIEW_MATRIX * vec4(MODEL_MATRIX[3].xyz, 1.0)).xyz, wk);
	}
#endif
#ifdef TREE_GLASS
	if (!tree_glass_drawn(v_ghost, INV_VIEW_MATRIX)) {
		VERTEX = vec3(0.0, 0.0, 1.0e4);
	}
#endif
}

void fragment() {
	// painter-perf-strokes: a stroke is ONE triangle (UV 0..2, PainterTreeMeshes.strokes) that holds
	// the quad's unit square; what lies outside the square is not part of the stroke.
	if (v_uv.x < 0.0 || v_uv.y < 0.0 || v_uv.x > 1.0 || v_uv.y > 1.0) {
		discard;
	}
	ALBEDO = v_col;
#ifdef TREE_BURN
	EMISSION = v_col * v_heat;
#endif
#ifdef TREE_BARE
	if (abs(v_brush - 14.0) < 0.5) {
		// A spray of twigs drawn as fixed screen-width lines.
		vec2 q = v_uv * 2.0 - 1.0;
		float tq = (q.x + 0.9) / 1.85;
		if (abs(q.y) > 0.12 + 0.75 * tq) {
			discard;
		}
		float hw = 0.5 * twig_px19 * fwidth(q.y);
		float a = 0.0;
		const float sl[5] = float[5](-0.8, -0.42, 0.0, 0.38, 0.78);
		const float bw[5] = float[5](0.3, 0.25, -0.12, -0.2, -0.3);
		const float ln[5] = float[5](0.62, 0.9, 1.0, 0.84, 0.58);
		if (tq >= 0.0) {
			for (int k = 0; k < 5; k++) {
				if (tq <= ln[k]) {
					float yc = sl[k] * tq + bw[k] * tq * tq;
					float gap = (tq > 0.2 && fract(tq * 3.3 + float(k) * 0.37) < 0.14) ? 0.0 : 1.0;
					a = max(a, step(abs(q.y - yc), hw * (1.15 - 0.4 * tq / ln[k])) * gap);
				}
			}
			float y1 = sl[1] * 0.45 + bw[1] * 0.2025;
			float y3 = sl[3] * 0.4 + bw[3] * 0.16;
			float y2 = sl[2] * 0.58 + bw[2] * 0.3364;
			a = max(a, step(abs(q.y - (y1 - 0.95 * (tq - 0.45))), hw * 0.85) * step(0.45, tq) * step(tq, 0.71));
			a = max(a, step(abs(q.y - (y3 + 1.05 * (tq - 0.4))), hw * 0.85) * step(0.4, tq) * step(tq, 0.68));
			a = max(a, step(abs(q.y - (y2 + 0.6 * (tq - 0.58))), hw * 0.85) * step(0.58, tq) * step(tq, 0.84));
		}
		ALPHA = a;
	} else if (abs(v_brush - 15.0) < 0.5) {
		// The far twig mass: bristle rows seeded from v_key (never v_col) so Forward+'s depth
		// pre-pass dead-code-eliminates vertex color/palette/light-pool math.
		vec2 q = v_uv * 2.0 - 1.0;
		float rowi = floor(q.y / max(fwidth(q.y) * 2.0, 1e-4));
		float sd = floor(v_key * 1590.0);
		float h1 = p_hash(vec3(rowi, sd, 3.0));
		float h2 = p_hash(vec3(rowi, sd, 11.0));
		float h3 = p_hash(vec3(rowi, sd, 23.0));
		float span = sqrt(max(1.0 - q.y * q.y, 0.0));
		ALPHA = step(0.55, h3) * step(-span * mix(0.3, 1.0, h1), q.x) * step(q.x, span * mix(0.2, 1.0, h2));
	} else {
		ALPHA = texture(brushes, vec3(v_uv, floor(v_brush + 0.5))).r;
	}
#else
	ALPHA = texture(brushes, vec3(v_uv, floor(v_brush + 0.5))).r;
#endif
#ifdef TREE_GLASS
	if (ALPHA < 0.5) {
		discard;
	}
#else
	ALPHA_SCISSOR_THRESHOLD = 0.5;
#endif
	ROUGHNESS = 1.0;
#ifndef TREE_IMPOSTOR_BAKE
	tree_fades(VERTEX, INV_VIEW_MATRIX, v_key, v_key < 0.0);
	tree_cutaway(VERTEX, INV_VIEW_MATRIX, FRAGCOORD.xy);
	v_wp_light = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	ALBEDO = mix(ALBEDO, TREE_GHOST_TINT, tree_ghost(v_ghost, v_wp_light, FRAGCOORD.xy, INV_VIEW_MATRIX));
#endif
#ifdef TREE_GLASS
	ALBEDO = tree_glass_tint(ALBEDO, v_ghost);
	ALPHA = tree_glass_alpha(v_ghost, FRAGCOORD.xy);
#else
#ifndef TREE_IMPOSTOR_BAKE
	ALBEDO = painter_air_apply(ALBEDO, v_wp_light, INV_VIEW_MATRIX, PROJECTION_MATRIX);
#endif
#endif
}

#ifndef TREE_IMPOSTOR_BAKE
// The color is the palette's (ALBEDO, ambient off): the sun only steps a stroke into the cool
// shade where its cast shadow falls (tree_cast). Strokes cast no shadow (their nodes do not).
// Under the light pools (light_pool.gdshaderinc) the vertex stage has painted the stroke, and the
// key gives nothing.
void light() {
	if (LIGHT_IS_DIRECTIONAL) {
		if (lp_is_enclosed()) {
			DIFFUSE_LIGHT += vec3(1.0);
		} else {
			float tc = tree_cast(ATTENUATION, v_wp_light);
			vec3 lit_mul = mix(vec3(1.0), cast_tint, tc);
			if (v_key >= 0.0) {
				float back = pow(max(dot(-VIEW, LIGHT), 0.0), 3.0);
				float sun_k = clamp(foliage_sun.w, 0.0, 1.0) * (1.0 - tc * 0.7);
				lit_mul += vec3(0.18, 0.15, 0.08) * (back * sun_k);
			}
			float cs = cloud_shadow_factor(v_wp_light.xz);
			if (cs > 0.0) {
				lit_mul = mix(lit_mul, cast_tint, cs * (1.0 - tc * 0.8));
			}
			DIFFUSE_LIGHT += lit_mul;
		}
	}
}
#endif
