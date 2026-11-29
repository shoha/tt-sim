extends RefCounted

## Card water-painted-body's switch and canvas spike (`call` op): the field water as a painted body
## sitting in the ground, two arms beside today's look (painter_water.gdshader "Painted body probe",
## painter_ground_body.gdshaderinc p_wet_arm). Nothing here runs unless a job calls it, so today's
## look is the default. step.action:
##   arm {arm, at, size, tpm, screen, dbg}  0 today's look; 1 arm A (shader only: no lap outside a
##                             fall's zone, the bed under thin water, the far-bank band in the
##                             bank's own colour read from the screen by the P_BODY_SCR variant,
##                             `screen` false for round 1's flat colour, `dbg` 1-9 one of the far
##                             band's gates as a grey view, the wider wet line on the ground);
##                             2 arm B (A's wet line and no lap, and the wash of one
##                             tile of `size` m (32) centred on `at` [x, z] read from a canvas
##                             painted here on the CPU at `tpm` texels per metre (16); with no
##                             `at` the canvas bound last is kept).
##   cleanup                   removes every `_water-painted-body_` level through SafeDelete.
##
## The canvas (arm B) is a painter's sheet in map space: a depth wash posterised into sand, aqua,
## mid and deep values (arm A's ramp, with the shader's pool floor) whose edges and waterline wander
## with one slow noise, then brush marks stamped over it, each an elongated soft ellipse with
## tapered ends: along the shore contour a dark wet line, and on a far shore (outward away from the
## camera, from the camera's yaw at paint time) broad reflected-bank strokes as wide as the bank
## stands tall; short dark accents along a river's arc; a few broad soft sky strokes across the view
## on still water. The surface keeps its animated strokes, whites and glints on top. (Round one's
## pale near-shore glaze, sky band and dense light flow strokes read as scratches and confetti.)

const WATER := preload("res://tools/render_jobs/probes/water.gd")
const FIELD := preload("res://tools/render_jobs/probes/water_field.gd")
const PREFIX := "_water-painted-body_"
## The view's path factor the base wash reads the depth by (the 45 degree play camera).
const PATH_K := 1.41
const SHORE_CELL_M := 0.55
const FLOW_CELL_M := 1.3
const STILL_CELL_M := 5.0

## Arm A's shader variants by their defines (P_BODY_SCR, and DBG_BODY for a debug view), each built
## on first use.
static var _scr_shaders: Dictionary = {}


static func run(base: Node, step: Dictionary) -> String:
	match String(step.get("action", "")):
		"arm":
			return _arm(base, step)
		"cleanup":
			return WATER.run(base, {"action": "cleanup", "prefix": PREFIX})
	return "unknown action %s" % step.get("action", "")


static func _arm(base: Node, step: Dictionary) -> String:
	var pw: Variant = FIELD.painter_water(base)
	if pw == null:
		return "not painted"
	var arm := int(step.get("arm", 0))
	var wm := (pw as Object).call("water_material") as ShaderMaterial
	wm.shader = _body_shader(arm, bool(step.get("screen", true)), int(step.get("dbg", 0)))
	wm.set_shader_parameter(&"p_body", arm)
	var lpc: Variant = base.get("_level_play_controller")
	var surfaces: Variant = lpc.get_environment_manager().get("_surfaces")
	for m: ShaderMaterial in surfaces.call("siblings"):
		if m != null:
			m.set_shader_parameter(&"p_wet_arm", 1 if arm > 0 else 0)
	if arm != 2:
		return "arm %d" % arm
	if not step.has("at"):
		return "arm 2 (the canvas bound last)"
	var host: Variant = (pw as Object).call("field")
	if host == null or host.get("field") == null:
		return "arm 2: no field"
	var at: Array = step.get("at", [0, 0])
	var size := float(step.get("size", 32.0))
	var tpm := float(step.get("tpm", 16.0))
	var centre := Vector2(float(at[0]), float(at[1]))
	var t0 := Time.get_ticks_msec()
	var colours := {}
	for key in ["bed", "shallow", "mid", "deep", "sky", "lit", "refl"]:
		colours[key] = _param(wm, "p_" + key)
	var img := paint(host.get("field"), centre, size, tpm, _away(base), colours)
	var origin := centre - Vector2.ONE * size * 0.5
	wm.set_shader_parameter(&"p_canvas", ImageTexture.create_from_image(img))
	wm.set_shader_parameter(&"p_canvas_rect", Vector4(origin.x, origin.y, 1.0 / size, 1.0 / size))
	if step.has("dump"):
		_dump(img, String(step["dump"]))
	return (
		"arm 2: canvas %dx%d at %s painted in %d ms"
		% [img.get_width(), img.get_height(), str(centre), Time.get_ticks_msec() - t0]
	)


## The water shader an arm draws with: arm 1 the variant with P_BODY_SCR defined at the shader's
## //ABL_DEFS marker (its far band reads the bank's colour from the screen; `screen` false keeps
## round 1's flat p_refl), every other arm the shipped shader, so today's look and cost are exact.
## `dbg` above 0 also defines DBG_BODY to it: the far band's gates as grey values on the water
## (painter_water.gdshader "DBG_BODY"). Each variant is built once and kept, so switching arms does
## not recompile it.
static func _body_shader(arm: int, screen: bool, dbg: int = 0) -> Shader:
	if arm != 1 or not screen:
		return load(PainterWater.SHADER) as Shader
	var defs := "#define P_BODY_SCR"
	if dbg > 0:
		defs += "\n#define DBG_BODY %d" % dbg
	if not _scr_shaders.has(defs):
		var sh := Shader.new()
		var text := FileAccess.get_file_as_string(PainterWater.SHADER)
		sh.code = text.replace("//ABL_DEFS", defs)
		_scr_shaders[defs] = sh
	return _scr_shaders[defs]


## The canvas as a PNG at `path`: its colour over a mid grey by its alpha, sRGB-encoded.
static func _dump(img: Image, path: String) -> void:
	var out := Image.create(img.get_width(), img.get_height(), false, Image.FORMAT_RGB8)
	var grey := Color(0.25, 0.25, 0.25)
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			out.set_pixel(x, y, grey.lerp(Color(c.r, c.g, c.b), c.a).linear_to_srgb())
	out.save_png(path)


## A colour uniform of the water material as a Vector3: the value set on it, else the shader's
## default (a uniform never set reads null from the material).
static func _param(wm: ShaderMaterial, uniform_name: String) -> Vector3:
	var v: Variant = wm.get_shader_parameter(uniform_name)
	if v == null:
		v = RenderingServer.shader_get_parameter_default(wm.shader.get_rid(), uniform_name)
	if v is Color:
		var c := v as Color
		return Vector3(c.r, c.g, c.b)
	return v as Vector3 if v is Vector3 else Vector3(0.2, 0.4, 0.6)


## The horizontal direction from the camera into the scene (the far bank lies along it).
static func _away(base: Node) -> Vector2:
	for c: Node in base.get_tree().root.find_children("*", "Camera3D", true, false):
		var cam := c as Camera3D
		if cam.is_current() and cam.is_visible_in_tree():
			var f := -cam.global_basis.z
			var h := Vector2(f.x, f.z)
			if h.length() > 1e-4:
				return h.normalized()
	return Vector2(0.0, -1.0)


## The canvas of field `f` over the square tile of `size` m centred on `centre` (map XZ), `tpm`
## texels per metre: RGBA float, rgb the wash's colour (linear, valid everywhere so filtering has no
## fringe), a its alpha.
static func paint(
	f: WaterField, centre: Vector2, size: float, tpm: float, away: Vector2, col: Dictionary
) -> Image:
	var n := int(size * tpm)
	var origin := centre - Vector2.ONE * size * 0.5
	var shore := PackedFloat32Array()
	var depth := PackedFloat32Array()
	shore.resize(n * n)
	depth.resize(n * n)
	for y in n:
		for x in n:
			var q := origin + (Vector2(x, y) + Vector2(0.5, 0.5)) / tpm
			var s := _bilinear(f, f.shore, q, -4.0)
			shore[y * n + x] = s
			depth[y * n + x] = _bilinear(f, f.depth, q, -0.3)
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.7
	noise.seed = 71
	var bed: Vector3 = col["bed"]
	var mid: Vector3 = col["mid"]
	var deep: Vector3 = col["deep"]
	var aqua: Vector3 = (col["shallow"] as Vector3).lerp(mid, 0.45)
	var rgb := PackedFloat32Array()
	var al := PackedFloat32Array()
	var edge := PackedFloat32Array()
	rgb.resize(n * n * 3)
	al.resize(n * n)
	edge.resize(n * n)
	for y in n:
		for x in n:
			var k := y * n + x
			var q := origin + (Vector2(x, y) + Vector2(0.5, 0.5)) / tpm
			var w := noise.get_noise_2d(q.x, q.y)
			# The shader's column: the path through the water, raised by the pool floor away from
			# the bank, so the sand is a margin and a stream's pool reads as water; the bands'
			# edges wander with one slow noise (posterised, not a ramp).
			var dk := maxf(depth[k], 0.0)
			var floor_k := smoothstep(0.04, 0.3, shore[k] + w * 0.12)
			var dc := maxf(dk * PATH_K, minf(maxf(dk - 0.06, 0.0) * 9.0, 1.0) * floor_k) + w * 0.06
			var ta := smoothstep(0.03, 0.1, dc)
			var t1 := smoothstep(0.18, 0.26, dc)
			var t2 := smoothstep(0.8, 0.9, dc)
			var c := bed.lerp(aqua, ta).lerp(mid, t1).lerp(deep, t2)
			rgb[k * 3] = c.x
			rgb[k * 3 + 1] = c.y
			rgb[k * 3 + 2] = c.z
			al[k] = lerpf(lerpf(lerpf(0.55, 0.7, ta), 0.85, t1), 1.0, t2)
			edge[k] = smoothstep(0.0, 0.12, shore[k] + w * 0.12)
	var ctx := {
		"n": n, "tpm": tpm, "origin": origin, "rgb": rgb, "al": al, "shore": shore, "depth": depth
	}
	_shore_marks(ctx, away, col)
	_flow_marks(ctx, f, away, col)
	var out := PackedFloat32Array()
	out.resize(n * n * 4)
	rgb = ctx["rgb"]
	al = ctx["al"]
	for k in n * n:
		out[k * 4] = rgb[k * 3]
		out[k * 4 + 1] = rgb[k * 3 + 1]
		out[k * 4 + 2] = rgb[k * 3 + 2]
		out[k * 4 + 3] = clampf(al[k], 0.0, 1.0) * edge[k]
	return Image.create_from_data(n, n, false, Image.FORMAT_RGBAF, out.to_byte_array())


## Bilinear `arr` of field `f` at map point `q`; `floor` stands for a sample outside or not finite.
static func _bilinear(f: WaterField, arr: PackedFloat32Array, q: Vector2, floor_v: float) -> float:
	var g := (q - f.origin) / f.step
	var x0 := int(floor(g.x))
	var z0 := int(floor(g.y))
	var fx := g.x - x0
	var fz := g.y - z0
	var v := [0.0, 0.0, 0.0, 0.0]
	for i in 4:
		var xi := x0 + (i & 1)
		var zi := z0 + (i >> 1)
		var s := floor_v
		if xi >= 0 and zi >= 0 and xi < f.size.x and zi < f.size.y:
			s = arr[zi * f.size.x + xi]
			if not is_finite(s):
				s = floor_v
		v[i] = maxf(s, floor_v)
	return lerpf(lerpf(v[0], v[1], fx), lerpf(v[2], v[3], fx), fz)


## The texel grid's value at texel coordinates `t` (nearest, clamped).
static func _at(arr: PackedFloat32Array, n: int, t: Vector2) -> float:
	var x := clampi(int(t.x), 0, n - 1)
	var y := clampi(int(t.y), 0, n - 1)
	return arr[y * n + x]


## Marks along the shore contour: one per SHORE_CELL_M cell whose jittered point lies within half a
## metre of the waterline, placed on the waterline found down the shore distance's gradient.
static func _shore_marks(ctx: Dictionary, away: Vector2, col: Dictionary) -> void:
	var n: int = ctx["n"]
	var tpm: float = ctx["tpm"]
	var shore: PackedFloat32Array = ctx["shore"]
	var depth: PackedFloat32Array = ctx["depth"]
	var rng := RandomNumberGenerator.new()
	var cells := int(n / (SHORE_CELL_M * tpm))
	var refl: Vector3 = col["refl"]
	var bed: Vector3 = col["bed"]
	var wet_far := refl * 0.6
	var wet_near := bed * 0.45
	for cy in cells:
		for cx in cells:
			rng.seed = hash(Vector2i(cx, cy))
			var t := (Vector2(cx, cy) + Vector2(rng.randf(), rng.randf())) * SHORE_CELL_M * tpm
			var s := _at(shore, n, t)
			if absf(s) > 0.45:
				continue
			var g := Vector2(
				_at(shore, n, t + Vector2(2, 0)) - _at(shore, n, t - Vector2(2, 0)),
				_at(shore, n, t + Vector2(0, 2)) - _at(shore, n, t - Vector2(0, 2))
			)
			if g.length() < 1e-4:
				continue
			var gi := g.normalized()
			var q0 := t - gi * s * tpm
			var tan := Vector2(-gi.y, gi.x)
			var far_k := smoothstep(0.05, 0.55, (-gi).dot(away))
			var rise := clampf(-_at(depth, n, q0 - gi * 0.5 * tpm), 0.0, 0.3)
			var band := lerpf(0.55, 1.5, smoothstep(0.03, 0.28, rise))
			var jl := 0.8 + 0.7 * rng.randf()
			if far_k > 0.1:
				# The reflected bank: a broad dark stroke along the shore, its width the bank's
				# height, each its own length and a little its own green.
				var r_tint := refl.lerp(Vector3(0.08, 0.16, 0.05), rng.randf() * 0.6)
				var bw := band * (0.4 + 0.25 * rng.randf())
				var r_at := q0 + gi * bw * 0.9 * tpm
				_stamp(ctx, r_at, tan, Vector2(1.1 * jl, bw) * tpm, r_tint, Vector2(0.8 * far_k, 0.95))
			var wet := wet_near.lerp(wet_far, far_k)
			var w_ink := Vector2(lerpf(0.3, 0.6, far_k), 0.85)
			_stamp(ctx, q0 + gi * 0.05 * tpm, tan, Vector2(0.65 * jl, 0.07) * tpm, wet, w_ink)


## Marks in the open water, none on white water. A river: sparse, short dark accents along its arc
## (today's animated light strokes ride on top). Still water: a few broad, soft sky strokes laid
## across the view, one per STILL_CELL_M cell at most, well away from the banks.
static func _flow_marks(ctx: Dictionary, f: WaterField, away: Vector2, col: Dictionary) -> void:
	var n: int = ctx["n"]
	var tpm: float = ctx["tpm"]
	var shore: PackedFloat32Array = ctx["shore"]
	var depth: PackedFloat32Array = ctx["depth"]
	var origin: Vector2 = ctx["origin"]
	var rgb: PackedFloat32Array = ctx["rgb"]
	var rng := RandomNumberGenerator.new()
	var across := Vector2(-away.y, away.x)
	var lit: Vector3 = (col["lit"] as Vector3).lerp(col["sky"], 0.5)
	var deep: Vector3 = col["deep"]
	var lim := WaterField.NO_FLOW_U * 0.5
	var cells := int(n / (FLOW_CELL_M * tpm))
	for cy in cells:
		for cx in cells:
			rng.seed = hash(Vector2i(cx + 911, cy + 37))
			var t := (Vector2(cx, cy) + Vector2(rng.randf(), rng.randf())) * FLOW_CELL_M * tpm
			if rng.randf() < 0.5 or _at(shore, n, t) < 0.45 or _at(depth, n, t) < 0.12:
				continue
			var q := origin + t / tpm
			var i := f.index_of(q)
			var ix := f.index_of(q + Vector2(f.step.x, 0.0))
			var iz := f.index_of(q + Vector2(0.0, f.step.y))
			if i < 0 or ix < 0 or iz < 0 or f.energy[i] > 0.3:
				continue
			if minf(f.flow_u[i], minf(f.flow_u[ix], f.flow_u[iz])) <= lim:
				continue
			var gu := Vector2(f.flow_u[ix] - f.flow_u[i], f.flow_u[iz] - f.flow_u[i])
			if gu.length() < 1e-4:
				continue
			var k := clampi(int(t.y), 0, n - 1) * n + clampi(int(t.x), 0, n - 1)
			var here := Vector3(rgb[k * 3], rgb[k * 3 + 1], rgb[k * 3 + 2])
			var sz := Vector2(0.7 + 0.4 * rng.randf(), 0.07 + 0.03 * rng.randf()) * tpm
			_stamp(ctx, t, gu.normalized(), sz, here.lerp(deep * 0.8, 0.5), Vector2(0.3, -1.0))
	var still := int(n / (STILL_CELL_M * tpm))
	for cy in still:
		for cx in still:
			rng.seed = hash(Vector2i(cx + 17, cy + 503))
			var t := (Vector2(cx, cy) + Vector2(rng.randf(), rng.randf())) * STILL_CELL_M * tpm
			if rng.randf() < 0.4 or _at(shore, n, t) < 2.2:
				continue
			var i := f.index_of(origin + t / tpm)
			if i < 0 or f.flow_u[i] > lim or f.energy[i] > 0.1:
				continue
			var dir := across.rotated((rng.randf() - 0.5) * 0.12)
			var sz := Vector2(1.6 + 0.8 * rng.randf(), 0.22 + 0.15 * rng.randf()) * tpm
			_stamp(ctx, t, dir, sz, lit, Vector2(0.22, -1.0))


## One brush mark at texel point `q` along unit `t`: `sz` its half-length and half-width (texels),
## an ellipse whose width tapers to points at both ends, soft over its outer share, laid over the
## colour by `ink.x` (opacity); `ink.y` (or -1) is the alpha it lays down.
static func _stamp(
	ctx: Dictionary, q: Vector2, t: Vector2, sz: Vector2, c: Vector3, ink: Vector2
) -> void:
	var hl := sz.x
	var hw := sz.y
	var opacity := ink.x
	var alpha_to := ink.y
	var n: int = ctx["n"]
	var rgb: PackedFloat32Array = ctx["rgb"]
	var al: PackedFloat32Array = ctx["al"]
	var nv := Vector2(-t.y, t.x)
	var r := int(ceil(maxf(hl, hw))) + 1
	var x0 := maxi(0, int(q.x) - r)
	var x1 := mini(n, int(q.x) + r + 1)
	var y0 := maxi(0, int(q.y) - r)
	var y1 := mini(n, int(q.y) + r + 1)
	for y in range(y0, y1):
		for x in range(x0, x1):
			var dx := x + 0.5 - q.x
			var dy := y + 0.5 - q.y
			var u := (dx * t.x + dy * t.y) / hl
			if absf(u) >= 1.0:
				continue
			var taper := maxf(1.0 - u * u, 0.02)
			var v := absf(dx * nv.x + dy * nv.y) / (hw * sqrt(taper))
			if v >= 1.0:
				continue
			var m := (1.0 - smoothstep(0.55, 1.0, v)) * opacity
			var k := y * n + x
			rgb[k * 3] = lerpf(rgb[k * 3], c.x, m)
			rgb[k * 3 + 1] = lerpf(rgb[k * 3 + 1], c.y, m)
			rgb[k * 3 + 2] = lerpf(rgb[k * 3 + 2], c.z, m)
			if alpha_to >= 0.0:
				al[k] = lerpf(al[k], alpha_to, m)
	ctx["rgb"] = rgb
	ctx["al"] = al
