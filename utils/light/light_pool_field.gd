class_name LightPoolField
extends RefCounted

## The light-pool field: where the placed light sources of a map light the painted board, and in
## what colour (docs/systems/painter.md "Light pools").
##
## The painted surfaces ignore Godot's own lights: their light() reads only the directional key's
## direction and its shadow. A light source is therefore paint. Each source the map holds (a torch,
## a hearth, a fire, a pale shaft of daylight) is a record with a position, a radius, a colour, a
## strength and a kind, and this host rasters all of them on the CPU into one map-wide RGBA8 field:
##   a    the pool strength, 0 outside every pool, the screen sum of the sources' weights;
##   rgb  the pools' colour (largest channel 1), the sources' colours mixed by their squared weight,
##        so a pool keeps its own colour near its source and two colours blend only where they meet.
## Light flows radially from its source: a source's weight falls from 1 at the source to 0 at its
## radius alike in every direction, so on open floor its bands are concentric rings, cut only where
## an occluder blocks it. The kind shapes the fall (KINDS: a shaft of daylight is a firm-edged
## patch, a torch a cone), and only a fire breathes: its edge takes two or three broad lobes of a
## few percent of the radius (`breathe`, a phase per source from its id), never notches.
## The occluders (each a closed outline in map XZ: a drawn wall's or a building's plan) stop a pool:
## per source a depth map of BINS angles holds the distance to the nearest outline edge, and a texel
## beyond it takes nothing (soft over WALL_SOFT_M). An outline that holds the source itself (a torch
## set into a wall) does not stop it.
##
## The field is built only when something changes, and only where: a light set, moved or removed
## marks its old and new rects dirty, and flush() rasters those rects alone, then uploads the image
## and publishes it as global shader parameters (light_pool_tex, light_pool_rect, light_pool_on;
## project.godot's shader globals). Changes in one frame are gathered into one flush. With no
## sources nothing is allocated and light_pool_on is 0, so every painted shader skips the pools on
## one uniform branch. The pools are read in two modes (Mode): enclosed room repaint
## (Mode.ENCLOSED, light_pool_on = 1) under an enclosed mood, and open-sky dusk/night additive
## warm-lift (Mode.OUTDOOR, light_pool_on = 2, scaled by light_pool_outdoor.x) when the sun drops
## low outdoors. Under bright daytime open-sky moods the field is off (Mode.OFF, light_pool_on = 0)
## and rasters nothing.
##
## The painted shaders turn the field into the painted step
## (painter/shaders/light_pool.gdshaderinc), in the room palette of the enclosed mood's sheet row
## (set_palette: light_pool_shade, _mid, _lit and _core).
##
## MANAGED BY: one shared field per process (shared()): PaintedLook switches it on and off with the
## look, PainterOcclusion hands it the map's bounds and occluders at each rebuild, and the sources
## come from their owners (FireLights for the fire's clusters; the map document's light records).

## Operating mode of the light-pool field:
##   OFF (0):      pools skipped, nothing rastered (daytime open-sky or Classic)
##   ENCLOSED (1): enclosed room palette repaint (light_pool_on = 1.0)
##   OUTDOOR (2):  open-sky dusk/night additive warm-lift (light_pool_on = 2.0)
enum Mode { OFF = 0, ENCLOSED = 1, OUTDOOR = 2 }

## Global shader uniform for outdoor dusk/night warm-lift and GPU-side flicker pinning:
##   x = outdoor strength (0..1), y = flicker amplitude, z = live clock flag (1 live, 0 pinned),
##   w = pinned phase (seconds).
const GLOBAL_OUTDOOR := &"light_pool_outdoor"
## Sun weight below which open-sky pools fade in (1.0 - smoothstep(0.0, OUTDOOR_SUN_FADE_END, w)).
const OUTDOOR_SUN_FADE_END := 0.35
## Subtle warm GPU-side flicker amplitude for outdoor pools (zero when pinned or Reduce Motion).
const OUTDOOR_FLICKER_AMP := 0.065

## Meters a field texel covers on a map up to MAX_SIDE texels across, coarser on a larger one.
const TEXEL_M := 0.25
const MAX_SIDE := 1024
## Angular bins of a source's occluder depth map (1.4 degrees each: 0.15 m at 6 m out).
const BINS := 256
## The band (meters) over which a pool fades out behind an occluder's edge.
const WALL_SOFT_M := 0.2
## The bins on each side whose cuts a texel averages (4: about 5.6 degrees, 0.5 m at 5 m out), so
## a shadow beside a wall's end is a soft wedge, not a straight notch.
const CUT_SPREAD := 4
## An occluder edge nearer a source than this (meters) does not stop it: a torch hung on a wall's
## face lights the room in front of the face.
const NEAR_M := 0.3
## How far past its radius a source's edge may reach, as a share of it (a fire's lobes; the rect a
## source dirties).
const EDGE_REACH := 1.1
## Per kind: `breathe`, how far a fire's edge swells and shrinks in its broad lobes (a share of the
## radius; 0 for a steady source, round), and `firm`, how much the fall is held flat to the edge
## (0: a cone from the source; 1: a flat patch with a soft rim).
const KINDS := {
	"torch": {"breathe": 0.0, "firm": 0.0},
	"lamp": {"breathe": 0.0, "firm": 0.0},
	"hearth": {"breathe": 0.05, "firm": 0.15},
	"fire": {"breathe": 0.05, "firm": 0.15},
	"shaft": {"breathe": 0.0, "firm": 0.75},
}
const DEFAULT_KIND := "torch"
## Per kind, the height (meters above the floor) of the flame or opening a mirror shows: a torch's
## or lamp's head on its post, a fire's flames low, a shaft's opening overhead.
const FLAME_Y := {"torch": 1.55, "lamp": 1.6, "hearth": 0.5, "fire": 0.5, "shaft": 3.0}
## How many sources a mirror shows (mirror_sources; room_water.gdshaderinc's RW_SRC).
const MIRROR_MAX := 8
## The shader globals that hold the room palette, in step order (shade, middle, lit, core).
const PALETTE_GLOBALS: Array[StringName] = [
	&"light_pool_shade", &"light_pool_mid", &"light_pool_lit", &"light_pool_core"
]

static var _shared: LightPoolField = null

## The field's world rect in map XZ (position: the first texel's corner) and its texel count.
var origin := Vector2.ZERO
var size := Vector2i.ZERO
var texel_m := TEXEL_M
## What was last published: {"on", "rect"} (tests and probes; the renderer holds the texture).
var published: Dictionary = {}
## Counts every change to the sources (set, moved or removed), so a reader of mirror_sources()
## refreshes only when it moves.
var revision := 0

var _lights: Dictionary = {}
var _occluders: Array[PackedVector2Array] = []
## Pre-split occluders for VisibilityNative.raster_light_pools_rect: open 2-point wall segments
## and closed >=3-point outlines (skipped per light when the light sits inside the outline).
var _occluder_segs := PackedVector2Array()
var _occluder_polys: Array[PackedVector2Array] = []
var _source := Callable()
var _stale := false
var _depths: Dictionary = {}
## Each cached depth map's spans_of(), written with it in _depth_of (read only after it).
var _spans: Dictionary = {}
var _data := PackedByteArray()
var _tex: ImageTexture = null
var _dirty: Array[Rect2] = []
var _queued := false
var _active := false
var _mode: int = Mode.OFF
var _outdoor_strength := 0.0
var _flicker_pinned := false
var _flicker_clock := 0.0
var _last: Dictionary = {}


## The process's one field, which the painted board reads. It is dropped when the scene tree's
## root leaves (the process quits): a texture still held by a static at engine shutdown outlives
## the renderer and crashes the exit.
static func shared() -> LightPoolField:
	if _shared == null:
		_shared = LightPoolField.new()
		var tree := Engine.get_main_loop() as SceneTree
		if (
			tree != null
			and tree.root != null
			and not tree.root.tree_exiting.is_connected(_drop_shared)
		):
			tree.root.tree_exiting.connect(_drop_shared, CONNECT_ONE_SHOT)
	return _shared


## Releases the process-wide shared LightPoolField and unbinds its global shader texture.
static func release_shared() -> void:
	_drop_shared()


static func _drop_shared() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.root != null and tree.root.tree_exiting.is_connected(_drop_shared):
		tree.root.tree_exiting.disconnect(_drop_shared)
	if _shared == null:
		RenderingServer.global_shader_parameter_set(&"light_pool_tex", null)
		RenderingServer.global_shader_parameter_set(&"light_pool_on", 0.0)
		RenderingServer.global_shader_parameter_set(GLOBAL_OUTDOOR, Vector4.ZERO)
		return
	if tree != null and tree.process_frame.is_connected(_shared.flush):
		tree.process_frame.disconnect(_shared.flush)
	_shared._queued = false
	_shared._lights.clear()
	_shared._occluders.clear()
	_shared._occluder_segs = PackedVector2Array()
	_shared._occluder_polys.clear()
	_shared._depths.clear()
	_shared._spans.clear()
	_shared._dirty.clear()
	_shared._data = PackedByteArray()
	_shared._tex = null
	_shared._source = Callable()
	RenderingServer.global_shader_parameter_set(&"light_pool_tex", null)
	RenderingServer.global_shader_parameter_set(&"light_pool_on", 0.0)
	RenderingServer.global_shader_parameter_set(GLOBAL_OUTDOOR, Vector4.ZERO)
	_shared = null


## Sets the world rect the field covers (map XZ). A new rect rasters every source again.
func set_bounds(rect: Rect2) -> void:
	var step := maxf(TEXEL_M, maxf(rect.size.x, rect.size.y) / MAX_SIDE)
	var cells := Vector2i(ceili(rect.size.x / step), ceili(rect.size.y / step))
	if rect.position == origin and cells == size and is_equal_approx(step, texel_m):
		return
	origin = rect.position
	size = cells
	texel_m = step
	_data = PackedByteArray()
	_tex = null
	_mark_all()


## Sets the occluders, each a closed outline in map XZ. A change re-rasters every source.
func set_occluders(outlines: Array[PackedVector2Array]) -> void:
	_source = Callable()
	if _take_occluders(outlines):
		_queue()


## Follows a map: the field covers `rect` (map XZ) and `occluders` (a Callable returning
## LightPoolOccluders.of_map's outlines) is asked for the occluders at the next flush that has
## sources, so a map with no sources never collects them.
func set_map(rect: Rect2, occluders: Callable) -> void:
	set_bounds(rect)
	_source = occluders
	_stale = true
	if not _lights.is_empty():
		_queue()


## Asks the map's occluders again at the next flush (set_map's Callable): a thing that stops the
## light changed (a drawn room's walls).
func occluders_changed() -> void:
	_stale = true
	if not _lights.is_empty():
		_queue()


## Takes `outlines` as the occluders; true (every source marked dirty) when they changed.
func _take_occluders(outlines: Array[PackedVector2Array]) -> bool:
	if outlines == _occluders:
		return false
	_occluders = outlines.duplicate()
	_occluder_segs = PackedVector2Array()
	_occluder_polys.clear()
	for outline in _occluders:
		if outline.size() == 2:
			_occluder_segs.append(outline[0])
			_occluder_segs.append(outline[1])
		elif outline.size() >= 3:
			_occluder_polys.append(outline)
	_depths.clear()
	_spans.clear()
	for id: String in _lights:
		_dirty.append(_rect_of(_lights[id]))
	return true


## Adds or changes the source `id`: `record` holds `position` (Vector3 or map XZ Vector2),
## `radius` (m), `color`, `strength` (0 to 1, default 1) and an optional `kind` (KINDS).
func set_light(id: String, record: Dictionary) -> void:
	var light := _normal(id, record)
	if _lights.has(id) and _lights[id] == light:
		return
	if _lights.has(id):
		_dirty.append(_rect_of(_lights[id]))
	_lights[id] = light
	_depths.erase(id)
	_spans.erase(id)
	_dirty.append(_rect_of(light))
	revision += 1
	_queue()


## Removes the source `id`; only its area is rastered again.
func remove_light(id: String) -> void:
	if not _lights.has(id):
		return
	_dirty.append(_rect_of(_lights[id]))
	_lights.erase(id)
	_depths.erase(id)
	_spans.erase(id)
	revision += 1
	_queue()


## Replaces every source whose id starts with `prefix` by `records` (id: record): the ids an owner
## holds (a fire's clusters, the document's lights), so one owner never touches another's.
func set_lights(prefix: String, records: Dictionary) -> void:
	for id: String in _lights.keys():
		if id.begins_with(prefix) and not records.has(id):
			remove_light(id)
	for id: String in records:
		set_light(id, records[id])


## Removes every source.
func clear() -> void:
	for id: String in _lights.keys():
		remove_light(id)


## The number of sources.
func count() -> int:
	return _lights.size()


## The sources a mirror shows (the water under the pools reflects them, room_water.gdshaderinc):
## the `limit` largest by strength times radius, as {"src": PackedVector4Array of (x, flame height
## above the floor per FLAME_Y, z, radius), "col": PackedVector4Array of (sRGB r, g, b, strength)},
## each padded to `limit` with zeros (a zero radius is no source). Pure of the field's state.
func mirror_sources(limit: int = MIRROR_MAX) -> Dictionary:
	var lights: Array = _lights.values()
	lights.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool:
			return a["strength"] * a["radius"] > b["strength"] * b["radius"]
	)
	var src := PackedVector4Array()
	var col := PackedVector4Array()
	for k in limit:
		if k >= lights.size():
			src.append(Vector4.ZERO)
			col.append(Vector4.ZERO)
			continue
		var light: Dictionary = lights[k]
		var xz := Vector2(light["xz"])
		var c := Color(light["color"])
		src.append(Vector4(xz.x, FLAME_Y.get(light["kind"], 1.0), xz.y, light["radius"]))
		col.append(Vector4(c.r, c.g, c.b, light["strength"]))
	return {"src": src, "col": col}


## Whether the pools are read: switches between Mode.ENCLOSED (true) and Mode.OFF (false).
## Kept for backward compatibility; open-sky dusk/night uses set_mode(Mode.OUTDOOR, strength).
func set_active(on: bool) -> void:
	set_mode(Mode.ENCLOSED if on else Mode.OFF)


## Sets the operating mode of the light-pool field (Mode.OFF, Mode.ENCLOSED, or Mode.OUTDOOR).
## Outdoor dusk/night mode keeps existing rastered pools across continuous sun-elevation scrubs
## and updates only the lightweight `light_pool_outdoor` shader global (zero CPU re-raster).
func set_mode(
	next_mode: int, strength: float = 1.0, pinned: bool = false, pinned_clock: float = 0.0
) -> void:
	var resolved_mode := next_mode
	var clamped_strength := clampf(strength, 0.0, 1.0) if resolved_mode == Mode.OUTDOOR else 0.0
	if resolved_mode == Mode.OUTDOOR and clamped_strength <= 0.001:
		resolved_mode = Mode.OFF
		clamped_strength = 0.0
	if (
		resolved_mode == _mode
		and is_equal_approx(clamped_strength, _outdoor_strength)
		and pinned == _flicker_pinned
		and is_equal_approx(pinned_clock, _flicker_clock)
	):
		return
	var was_active := _active
	var now_active := resolved_mode != Mode.OFF
	_mode = resolved_mode
	_active = now_active
	_outdoor_strength = clamped_strength
	_flicker_pinned = pinned
	_flicker_clock = pinned_clock
	if was_active != now_active:
		_data = PackedByteArray()
		_tex = null
		if now_active:
			_queue()
	_publish()


## Current operating mode (Mode.OFF, Mode.ENCLOSED, or Mode.OUTDOOR).
func mode() -> int:
	return _mode


## True while the field is in enclosed room repaint mode (Mode.ENCLOSED).
func is_enclosed() -> bool:
	return _mode == Mode.ENCLOSED


## True while the field is in open-sky dusk/night additive warm-lift mode (Mode.OUTDOOR).
func is_outdoor() -> bool:
	return _mode == Mode.OUTDOOR


## Current outdoor warm-lift strength (0..1; 0 outside Mode.OUTDOOR).
func outdoor_strength() -> float:
	return _outdoor_strength if _mode == Mode.OUTDOOR else 0.0


## Open-sky dusk/night warm-lift weight for published directional sun weight `sun_weight` (0..1):
## 1.0 at night/horizon, fading smoothly to 0.0 by OUTDOOR_SUN_FADE_END (0.35). Pure.
static func outdoor_weight_for_sun(sun_weight: float) -> float:
	return 1.0 - smoothstep(0.0, OUTDOOR_SUN_FADE_END, clampf(sun_weight, 0.0, 1.0))


## Builds the `light_pool_outdoor` shader global `(strength, flicker_amp, live_flag, pinned_clock)`.
## Suppresses flicker whenever the capture clock is pinned or Reduce Motion is enabled. Pure.
static func outdoor_flicker_vector(
	strength: float, pinned: bool, reduced: bool, pinned_clock: float = 0.0
) -> Vector4:
	var s := clampf(strength, 0.0, 1.0)
	if pinned or reduced:
		return Vector4(s, 0.0, 0.0, pinned_clock)
	return Vector4(s, OUTDOOR_FLICKER_AMP, 1.0, 0.0)


## Publishes the room palette the painted shaders repaint a surface in under pools (sRGB):
## [shade, middle, lit, core], each a Vector4 whose xyz is the colour; the shade's w is the share of
## a surface's own hue the shade and middle steps keep. PaintedLook.palette_of reads it from the
## enclosed mood's sheet row.
func set_palette(palette: Array[Vector4]) -> void:
	if palette.size() != PALETTE_GLOBALS.size():
		return
	for k in palette.size():
		RenderingServer.global_shader_parameter_set(PALETTE_GLOBALS[k], palette[k])


## Whether the pools are read (Mode.ENCLOSED or Mode.OUTDOOR).
func is_active() -> bool:
	return _active


## The last flush: `texels` rastered, `lights` and `ms` (tests and the probes).
func stats() -> Dictionary:
	return _last


## The pool strength (0 to 1) and colour at map XZ `xz`, as the shaders read the field (nearest
## texel): Color(r, g, b, strength). Transparent black outside the field or with no field.
func sample(xz: Vector2) -> Color:
	if _data.is_empty():
		return Color(0, 0, 0, 0)
	var t := ((xz - origin) / texel_m).floor()
	if t.x < 0 or t.y < 0 or t.x >= size.x or t.y >= size.y:
		return Color(0, 0, 0, 0)
	var at := (int(t.y) * size.x + int(t.x)) * 4
	return Color8(_data[at], _data[at + 1], _data[at + 2], _data[at + 3])


## The source that gives the most light at map XZ `p` (its weight, occluders included):
## {xz, radius, weight}, or an empty Dictionary where no source reaches.
func brightest(p: Vector2) -> Dictionary:
	var best := {}
	var top := 0.0
	for id: String in _lights:
		var light: Dictionary = _lights[id]
		var w := weight(light, p, _depth_of(id, light))
		if w > top:
			top = w
			best = {"xz": Vector2(light["xz"]), "radius": float(light["radius"]), "weight": w}
	return best


## Rasters the dirty rects and publishes the field. Runs by itself once a frame after a change;
## tests call it directly.
func flush() -> void:
	_queued = false
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.process_frame.is_connected(flush):
		tree.process_frame.disconnect(flush)
	if not _active:
		# Off: the dirty rects wait, and switching on rasters everything anyway.
		_dirty.clear()
		_last = {"texels": 0, "lights": _lights.size(), "ms": 0.0}
		_publish()
		return
	var t0 := Time.get_ticks_usec()
	var texels := 0
	if _stale and not _lights.is_empty() and _source.is_valid():
		_stale = false
		_take_occluders(_source.call())
	if _lights.is_empty():
		_data = PackedByteArray()
		_tex = null
	elif size.x > 0 and size.y > 0:
		if _data.is_empty():
			_data.resize(size.x * size.y * 4)
			_dirty = [Rect2(origin, Vector2(size) * texel_m)]
		# A held drag's steps in one frame dirty overlapping rects: each texel once.
		for rect in merged(_dirty):
			texels += _raster(rect)
		_upload()
	_dirty.clear()
	_last = {
		"texels": texels, "lights": _lights.size(), "ms": (Time.get_ticks_usec() - t0) / 1000.0
	}
	_publish()


## `rects` with every overlapping pair replaced by their bounding rect, until none overlap. Pure.
static func merged(rects: Array[Rect2]) -> Array[Rect2]:
	var out: Array[Rect2] = []
	for r in rects:
		var cur := r
		var grew := true
		while grew:
			grew = false
			for i in range(out.size() - 1, -1, -1):
				if out[i].intersects(cur):
					cur = cur.merge(out[i])
					out.remove_at(i)
					grew = true
		out.append(cur)
	return out


func _queue() -> void:
	if _queued:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	_queued = true
	tree.process_frame.connect(flush, CONNECT_ONE_SHOT)


func _mark_all() -> void:
	for id: String in _lights:
		_dirty.append(_rect_of(_lights[id]))
	_queue()


## A record with every field set, the position as map XZ, the edge's phase from the id.
static func _normal(id: String, record: Dictionary) -> Dictionary:
	var p: Variant = record.get("position", Vector2.ZERO)
	var xz := Vector2(p.x, p.z) if p is Vector3 else Vector2(p)
	var kind := String(record.get("kind", DEFAULT_KIND))
	return {
		"xz": xz,
		"radius": maxf(float(record.get("radius", 5.0)), 0.1),
		"color": Color(record.get("color", Color(1.0, 0.7, 0.35))),
		"strength": clampf(float(record.get("strength", 1.0)), 0.0, 1.0),
		"kind": kind if KINDS.has(kind) else DEFAULT_KIND,
		"phase": float(hash(id) & 0xFFFF) / 65536.0 * TAU,
	}


static func _rect_of(light: Dictionary) -> Rect2:
	var reach := float(light["radius"]) * EDGE_REACH
	return Rect2(Vector2(light["xz"]) - Vector2(reach, reach), Vector2(reach, reach) * 2.0)


## Rasters every texel of the world rect `rect` from the sources that reach it.
## Uses the pure C++17 VisibilityNative rasterizer when the native extension is loaded, falling
## back to the GDScript reference path otherwise.
func _raster(rect: Rect2) -> int:
	var lo := ((rect.position - origin) / texel_m).floor()
	var hi := ((rect.end - origin) / texel_m).ceil()
	var x0 := clampi(int(lo.x), 0, size.x)
	var z0 := clampi(int(lo.y), 0, size.y)
	var x1 := clampi(int(hi.x), 0, size.x)
	var z1 := clampi(int(hi.y), 0, size.y)
	if x1 <= x0 or z1 <= z0:
		return 0
	if VisibilityNative.is_available():
		var near_native: Array = []
		for id: String in _lights:
			var light: Dictionary = _lights[id]
			if _rect_of(light).intersects(rect):
				var spec: Dictionary = KINDS[light["kind"]]
				(
					near_native
					. append(
						{
							"xz": light["xz"],
							"radius": light["radius"],
							"color": light["color"],
							"strength": light["strength"],
							"breathe": float(spec["breathe"]),
							"firm": float(spec["firm"]),
							"phase": light["phase"],
							"clip_to_interior": false,
						}
					)
				)
		var expected := size.x * size.y * 4
		var bytes := VisibilityNative.raster_light_pools_outlines(
			size,
			origin,
			texel_m,
			Rect2i(x0, z0, x1 - x0, z1 - z0),
			near_native,
			_occluder_segs,
			_occluder_polys,
			_data,
			WALL_SOFT_M,
			NEAR_M
		)
		if bytes.size() == expected:
			_data = bytes
			return (x1 - x0) * (z1 - z0)
	return _raster_gdscript(x0, z0, x1, z1, rect)


func _raster_gdscript(x0: int, z0: int, x1: int, z1: int, rect: Rect2) -> int:
	var near: Array[Dictionary] = []
	var depth: Array[PackedFloat32Array] = []
	var spans: Array[PackedFloat32Array] = []
	for id: String in _lights:
		var light: Dictionary = _lights[id]
		if _rect_of(light).intersects(rect):
			near.append(light)
			depth.append(_depth_of(id, light))
			spans.append(_spans.get(id, PackedFloat32Array()))
	for j in range(z0, z1):
		var z := origin.y + (j + 0.5) * texel_m
		for i in range(x0, x1):
			var x := origin.x + (i + 0.5) * texel_m
			var at := (j * size.x + i) * 4
			_texel(at, Vector2(x, z), near, depth, spans)
	return (x1 - x0) * (z1 - z0)


func _texel(
	at: int,
	p: Vector2,
	near: Array[Dictionary],
	depth: Array[PackedFloat32Array],
	spans: Array[PackedFloat32Array]
) -> void:
	var keep := 1.0
	var csum := Vector3.ZERO
	var wsum := 0.0
	for k in near.size():
		var w := weight(near[k], p, depth[k], spans[k])
		if w <= 0.0:
			continue
		keep *= 1.0 - w
		var c: Color = near[k]["color"]
		csum += Vector3(c.r, c.g, c.b) * w * w
		wsum += w * w
	if wsum <= 0.0:
		_data[at] = 0
		_data[at + 1] = 0
		_data[at + 2] = 0
		_data[at + 3] = 0
		return
	var v := csum / wsum
	var m := maxf(maxf(v.x, v.y), maxf(v.z, 1e-4))
	_data[at] = roundi(v.x / m * 255.0)
	_data[at + 1] = roundi(v.y / m * 255.0)
	_data[at + 2] = roundi(v.z / m * 255.0)
	_data[at + 3] = roundi((1.0 - keep) * 255.0)


## A source's weight at map XZ `p` (0 to 1): the fall from the source to its edge, alike in every
## direction (a fire's edge breathes in broad lobes, KINDS `breathe`), shaped by its kind, cut
## behind an occluder (`depth`, its depth map) and scaled by its strength. `span` (spans_of(depth),
## optional) skips cut()'s nine bins where every one agrees (well inside or well behind every
## occluder edge): the same weight, without cut()'s loop for most texels. Pure.
static func weight(
	light: Dictionary, p: Vector2, depth: PackedFloat32Array, span := PackedFloat32Array()
) -> float:
	var r: float = light["radius"]
	var off := p - Vector2(light["xz"])
	var d := off.length()
	if d >= r * EDGE_REACH:
		return 0.0
	var kind: Dictionary = KINDS[light["kind"]]
	var th := atan2(off.y, off.x)
	var edge := 1.0 + float(kind["breathe"]) * lobes(th, float(light["phase"]))
	var u := clampf(1.0 - d / (r * edge), 0.0, 1.0)
	var firm: float = kind["firm"]
	var w := lerpf(u, smoothstep(0.0, 0.3, u), firm)
	if not depth.is_empty():
		if span.is_empty():
			w *= 1.0 - cut(depth, th, d)
		else:
			var b := int(fposmod(th / TAU, 1.0) * BINS) * 2
			if d >= span[b + 1]:
				return 0.0
			if d > span[b]:
				w *= 1.0 - cut(depth, th, d)
	return w * float(light["strength"])


## Per bin of `depth`, the distances [lo, hi] between which cut() is neither 0 nor 1: the nearest
## and farthest edge of the CUT_SPREAD bins round it, less and plus WALL_SOFT_M. Pure.
static func spans_of(depth: PackedFloat32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if depth.is_empty():
		return out
	out.resize(BINS * 2)
	for b in BINS:
		var lo := INF
		var hi := -INF
		for k in range(-CUT_SPREAD, CUT_SPREAD + 1):
			var edge: float = depth[(b + k + BINS) % BINS]
			lo = minf(lo, edge)
			hi = maxf(hi, edge)
		out[b * 2] = lo - WALL_SOFT_M
		out[b * 2 + 1] = hi + WALL_SOFT_M
	return out


## A fire's breathing edge at angle `th` around it (about -1 to 1): two and three broad lobes at the
## source's own phase `ph`, smooth all the way round, so the outline swells in a few places and
## never shows a notch. Pure.
static func lobes(th: float, ph: float) -> float:
	return 0.6 * sin(2.0 * th + ph) + 0.4 * sin(3.0 * th + ph * 1.7)


## How much of a source's light an occluder takes at angle `th` and distance `d` (0 to 1): the
## cut of the bins within CUT_SPREAD of `th`, tent-weighted, each soft over WALL_SOFT_M. Along a
## wall's face the bins agree and the cut is as sharp as one bin's; at a wall's end they differ, and
## the shadow's side is a soft edge, not a straight notch. Pure.
static func cut(depth: PackedFloat32Array, th: float, d: float) -> float:
	var centre := int(fposmod(th / TAU, 1.0) * BINS)
	var total := 0.0
	var weights := 0.0
	for k in range(-CUT_SPREAD, CUT_SPREAD + 1):
		var edge: float = depth[(centre + k + BINS) % BINS]
		var tent := float(CUT_SPREAD + 1 - absi(k))
		total += tent * smoothstep(edge - WALL_SOFT_M, edge + WALL_SOFT_M, d)
		weights += tent
	return total / weights


## The source's occluder depth map: per angular bin the distance to the nearest outline edge
## (beyond its reach where none). Cached until the source or the occluders change.
func _depth_of(id: String, light: Dictionary) -> PackedFloat32Array:
	if _depths.has(id):
		return _depths[id]
	var out := depth_map(Vector2(light["xz"]), float(light["radius"]) * EDGE_REACH, _occluders)
	_depths[id] = out
	_spans[id] = spans_of(out)
	return out


## The depth map of a source at `from` reaching `reach` meters among `outlines` (closed, map XZ):
## an empty array when no outline edge is in reach. An outline holding `from` is skipped. Pure.
static func depth_map(
	from: Vector2, reach: float, outlines: Array[PackedVector2Array]
) -> PackedFloat32Array:
	var box := Rect2(from - Vector2(reach, reach), Vector2(reach, reach) * 2.0)
	var edges := PackedVector2Array()
	for outline in outlines:
		if outline.size() < 2:
			continue
		var bounds := Rect2(outline[0], Vector2.ZERO)
		for q in outline:
			bounds = bounds.expand(q)
		if not bounds.intersects(box) or Geometry2D.is_point_in_polygon(from, outline):
			continue
		for k in outline.size():
			edges.append(outline[k])
			edges.append(outline[(k + 1) % outline.size()])
	if edges.is_empty():
		return PackedFloat32Array()
	var out := PackedFloat32Array()
	out.resize(BINS)
	for b in BINS:
		var th := (b + 0.5) / BINS * TAU
		var to := from + Vector2(cos(th), sin(th)) * reach
		var best := reach * 2.0
		for e in range(0, edges.size(), 2):
			var hit: Variant = Geometry2D.segment_intersects_segment(
				from, to, edges[e], edges[e + 1]
			)
			if hit != null and from.distance_to(hit) >= NEAR_M:
				best = minf(best, from.distance_to(hit))
		out[b] = best
	return out


func _upload() -> void:
	var image := Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, _data)
	if _tex == null or Vector2i(_tex.get_size()) != size:
		_tex = ImageTexture.create_from_image(image)
	else:
		_tex.update(image)


## Publishes the pool field globals:
##   - light_pool_on: 0.0 (off), 1.0 (Mode.ENCLOSED), 2.0 (Mode.OUTDOOR with rastered sources).
##   - light_pool_outdoor: outdoor strength (0 when off/no sources) plus flicker pinning controls
##     (populated during Mode.OUTDOOR so village windows/lanterns share the same clock pinning).
func _publish() -> void:
	var on := _active and _tex != null and not _lights.is_empty()
	var active_mode := _mode if on else Mode.OFF
	var extent := Vector2(size) * texel_m
	var rect := Vector4(origin.x, origin.y, 1.0 / maxf(extent.x, 1e-3), 1.0 / maxf(extent.y, 1e-3))
	var pinned := _flicker_pinned or (Wind != null and Wind.is_clock_pinned())
	var reduced := UiMotion.reduced()
	var clock_s := (
		_flicker_clock if _flicker_pinned else (Wind.clock() if Wind != null and pinned else 0.0)
	)
	var outdoor_vec := Vector4.ZERO
	if _mode == Mode.OUTDOOR:
		outdoor_vec = outdoor_flicker_vector(
			_outdoor_strength if on else 0.0, pinned, reduced, clock_s
		)
	published = {
		"on": on,
		"mode": active_mode,
		"outdoor": outdoor_vec,
		"rect": rect,
	}
	if on:
		RenderingServer.global_shader_parameter_set(&"light_pool_tex", _tex)
		RenderingServer.global_shader_parameter_set(&"light_pool_rect", rect)
	RenderingServer.global_shader_parameter_set(&"light_pool_on", float(active_mode))
	RenderingServer.global_shader_parameter_set(GLOBAL_OUTDOOR, outdoor_vec)
