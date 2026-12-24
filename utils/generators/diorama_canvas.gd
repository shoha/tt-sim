class_name DioramaCanvas
extends RefCounted

## Pure terrain, water, surface-paint, cover-clearing, fire, light, wall, structure, and prop
## composition primitives shared by `EncounterDioramaGenerator`'s four outdoor encounter presets.
##
## Works cleanly both with native `TerraDerive` (`LandformPrims.shape`) and without it
## (deterministic GDScript heightfield & `WaterBody` channel carving), guaranteeing every built
## document passes `MapDocumentIO.serialize()`.

const DIRT_SURFACE := "dirt"
const PATH_KIND_ID := 6


## Resets all authored layers of `doc` to a flat blank state while preserving `size_cells` and
## `cell_size_m`.
static func reset_document(doc: MapDocument, clean_seed: int) -> void:
	doc.map_seed = clean_seed
	doc.heights = PackedFloat32Array()
	doc.heights.resize(doc.sample_count())
	doc.heights.fill(0.0)
	doc.scatter = {}
	doc.props = {}
	doc.mass_anchors = {}
	doc.erase_mask = PackedByteArray()
	doc.biome_ids = PackedStringArray()
	doc.biome_slots = PackedByteArray()
	doc.biome_density = PackedByteArray()
	doc.surface_ids = PackedStringArray()
	doc.surface_weights = PackedByteArray()
	doc.water_bodies = []
	doc.pond_mask = PackedByteArray()
	doc.water_flow = PackedByteArray()
	doc.water_flow_size = Vector2i.ZERO
	doc.water_flow_stamp = ""
	doc.water_dressing = PackedByteArray()
	doc.crossings = []
	doc.walls = []
	doc.structures = []
	doc.settlements = []
	doc.rooms = null
	doc.lights = []
	doc.caves = []
	doc.buildings = []
	doc.fire_mask = PackedByteArray()
	doc.hole_mask = PackedByteArray()
	doc.terra = null
	doc.terra_kept = {}


## Shapes outdoor terrain via `LandformPrims.shape` when native `TerraDerive` is available,
## and falls back cleanly to deterministic direct heightfield & water-body synthesis when not.
static func shape_outdoor_terrain(
	doc: MapDocument,
	hills: Array,
	rivers: Array,
	path_pts: PackedVector2Array,
	path_width: float,
	path_surface: String,
	root: String
) -> void:
	if TerraCore.native_available():
		var prims := NewMapBuild.landform_prims()
		if prims != null:
			var form_hints: Array = []
			for h: Dictionary in hills:
				if String(h.get("type", "")) == "plateau_hill":
					(
						form_hints
						. append(
							{
								"type": "hill",
								"at": h["at"],
								"radius": float(h["radius"]),
								"height": float(h["height"]),
								"feature": "hill",
							}
						)
					)
					var crown_noise := FastNoiseLite.new()
					crown_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
					crown_noise.seed = (doc.map_seed ^ 0x51A7) & 0x7fffffff
					crown_noise.frequency = 1.0 / maxf(float(h["crown_radius"]), 4.0)
					(
						form_hints
						. append(
							{
								"type": "crown",
								"at": h["at"],
								"radius": float(h["crown_radius"]),
								"target": float(h["height"]),
								"warp": 0.05,
								"noise": crown_noise,
							}
						)
					)
				else:
					(
						form_hints
						. append(
							{
								"type": "hill",
								"at": h["at"],
								"radius": float(h["radius"]),
								"height": float(h["height"]),
								"feature": "hill",
							}
						)
					)
			var extras: Array = []
			if path_pts.size() >= 2 and path_width > 0.0:
				var p_data := PackedFloat32Array([path_width, 255.0])
				for p in path_pts:
					p_data.append(p.x)
					p_data.append(p.y)
				extras.append({"kind": PATH_KIND_ID, "data": p_data})
			var made: PackedStringArray = prims.call("shape", doc, form_hints, rivers, extras)
			if not made.has("error"):
				if path_pts.size() >= 2 and path_surface != "":
					paint_surface_line(
						doc,
						pick_surface(path_surface, DIRT_SURFACE, root),
						path_pts,
						path_width,
						0.9
					)
				return

	# Pure GDScript fallback: evaluate smooth cosine hills/plateaus and carve river channels.
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var step := doc.sample_step()
	var half := doc.extent_m() * 0.5
	var heights := PackedFloat32Array()
	heights.resize(sx * sz)
	heights.fill(0.0)

	for h: Dictionary in hills:
		var center: Vector2 = h["at"]
		var radius := maxf(float(h["radius"]), 0.5)
		var peak := float(h["height"])
		var is_plateau := String(h.get("type", "")) == "plateau_hill"
		var crown_r := float(h.get("crown_radius", 0.0))
		for j in sz:
			var wz := -half.y + float(j) * step.y
			for i in sx:
				var wx := -half.x + float(i) * step.x
				var d := Vector2(wx, wz).distance_to(center)
				if d >= radius:
					continue
				var elev := 0.0
				if is_plateau and d <= crown_r:
					elev = peak
				elif is_plateau:
					var t := (d - crown_r) / maxf(radius - crown_r, 0.5)
					elev = peak * StartingLandform.bump(t)
				else:
					elev = peak * StartingLandform.bump(d / radius)
				var idx := j * sx + i
				heights[idx] = maxf(heights[idx], elev)

	doc.water_bodies = []
	for r_i in rivers.size():
		var r_spec: Dictionary = rivers[r_i]
		var line: PackedVector2Array = r_spec["line"]
		var hw := clampf(
			float(r_spec["half_width"]), WaterBody.MIN_HALF_WIDTH_M, WaterBody.MAX_HALF_WIDTH_M
		)
		var depth_class: WaterBody.Depth = r_spec["depth"]
		var depth_m := WaterBody.depth_for(depth_class)
		var water_level := -0.15
		var widths := PackedFloat32Array()
		widths.resize(line.size())
		widths.fill(hw)
		var body := WaterBody.river(r_i + 1, line, widths, depth_class, water_level)
		doc.water_bodies.append(body)
		var course: PackedVector2Array = WaterGeometry.river_course(body)[0]
		var bank_reach := hw + WaterGeometry.RIVER_BANK_M + 2.2
		for j in sz:
			var wz := -half.y + float(j) * step.y
			for i in sx:
				var wx := -half.x + float(i) * step.x
				var dist := StartingLandform.nearest_on(course, Vector2(wx, wz)).x
				if dist < bank_reach:
					var bed_y := water_level - depth_m
					var t := clampf(
						(dist - hw * 0.65) / maxf(bank_reach - hw * 0.65, 0.25), 0.0, 1.0
					)
					var smooth_t := t * t * (3.0 - 2.0 * t)
					var idx := j * sx + i
					heights[idx] = lerpf(bed_y, heights[idx], smooth_t)

	doc.heights = heights
	if not doc.water_bodies.is_empty():
		doc.water_dressing = WaterDressing.refresh(doc)


## Builds a smoothly meandering polyline clamped inside `doc`.
static func make_winding_line(
	doc: MapDocument,
	start_pt: Vector2,
	end_pt: Vector2,
	count: int,
	wobble_m: float,
	rng: RandomNumberGenerator
) -> PackedVector2Array:
	var dir := (end_pt - start_pt).normalized()
	var perp := Vector2(-dir.y, dir.x)
	var phase := rng.randf_range(0.0, TAU)
	var freq := rng.randf_range(1.1, 1.9)
	var pts := PackedVector2Array()
	var steps := maxi(count, 3)
	for k in steps:
		var t := float(k) / float(steps - 1)
		var base := start_pt.lerp(end_pt, t)
		var env := sin(t * PI)
		var offset := sin(t * PI * freq + phase) * wobble_m * env
		pts.append(StartingLandform.clamped(doc, base + perp * offset, 1.0))
	return pts


## Validates and appends an authored `Structure` if `recipe_ref` exists in the served library.
static func try_place_structure(
	doc: MapDocument,
	recipe_ref: String,
	center: Vector2,
	width_m: float,
	depth_m: float,
	yaw_rad: float,
	seed_number: int,
	style: String
) -> bool:
	if LibraryStructureStore.structure(recipe_ref).is_empty():
		return false
	var hw := width_m * 0.5
	var hd := depth_m * 0.5
	var cy := cos(yaw_rad)
	var sy := sin(yaw_rad)
	var corners := [
		Vector2(-hw, -hd),
		Vector2(hw, -hd),
		Vector2(hw, hd),
		Vector2(-hw, hd),
	]
	var fp := PackedVector2Array()
	for c: Vector2 in corners:
		var rx := center.x + c.x * cy - c.y * sy
		var rz := center.y + c.x * sy + c.y * cy
		fp.append(
			Vector2(
				snappedf(rx, Structure.FOOTPRINT_STEP_M), snappedf(rz, Structure.FOOTPRINT_STEP_M)
			)
		)
	var next_id := doc.next_structure_id()
	if next_id < 0:
		return false
	var s := Structure.make(next_id, recipe_ref, fp, seed_number & 0x3fffffff, {}, style)
	if MapStructureIO.structure_problem(s, doc.extent_m()) != "":
		return false
	doc.structures.append(s)
	return true


## Validates and appends a `Wall` (stone, fence, or street row) onto `doc`.
static func try_place_wall(
	doc: MapDocument,
	kind: Wall.Kind,
	pts: PackedVector2Array,
	closed: bool,
	height_m: float,
	style: String
) -> bool:
	var next_id := doc.next_wall_id()
	if next_id < 0:
		return false
	var wall := Wall.make(next_id, kind, pts, closed, height_m, style)
	if MapWallIO.wall_problem(wall, doc.extent_m()) != "":
		return false
	doc.walls.append(wall)
	return true


## Appends a clamped `MapLightIO` light record onto `doc`.
static func add_light(doc: MapDocument, kind: String, at: Vector2, radius_m: float) -> void:
	var light_id := MapLightIO.free_id(doc.lights)
	if light_id < 0:
		return
	var half := doc.extent_m() * 0.5 - Vector2(0.8, 0.8)
	var rec := MapLightIO.record(light_id, kind, at.clamp(-half, half))
	rec["radius"] = MapLightIO.clamp_radius(kind, radius_m)
	doc.lights.append(rec)


## Paints `surface` along polyline `pts` into `doc.surface_weights`.
static func paint_surface_line(
	doc: MapDocument, surface: String, pts: PackedVector2Array, width_m: float, soft_m: float
) -> void:
	if surface.is_empty() or pts.size() < 2:
		return
	var slot := doc.ensure_surface(surface)
	if slot < 0:
		return
	var half_w := width_m * 0.5
	var reach := half_w + soft_m
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var step := doc.sample_step()
	var half := doc.extent_m() * 0.5
	for j in sz:
		var wz := -half.y + float(j) * step.y
		for i in sx:
			var wx := -half.x + float(i) * step.x
			var dist := StartingLandform.nearest_on(pts, Vector2(wx, wz)).x
			if dist >= reach:
				continue
			var cov := 1.0 - smoothstep(half_w, reach, dist)
			if cov > 0.01:
				doc.set_surface_weight(j * sx + i, slot, roundi(cov * 255.0))


## Paints `surface` over a smooth disc around `center`.
static func paint_surface_disc(
	doc: MapDocument, surface: String, center: Vector2, radius_m: float, soft_m: float
) -> void:
	if surface.is_empty():
		return
	var slot := doc.ensure_surface(surface)
	if slot < 0:
		return
	var reach := radius_m + soft_m
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var step := doc.sample_step()
	var half := doc.extent_m() * 0.5
	var min_i := maxi(0, floori((center.x - reach + half.x) / step.x))
	var max_i := mini(sx - 1, ceili((center.x + reach + half.x) / step.x))
	var min_j := maxi(0, floori((center.y - reach + half.y) / step.y))
	var max_j := mini(sz - 1, ceili((center.y + reach + half.y) / step.y))
	for j in range(min_j, max_j + 1):
		var wz := -half.y + float(j) * step.y
		for i in range(min_i, max_i + 1):
			var wx := -half.x + float(i) * step.x
			var dist := Vector2(wx, wz).distance_to(center)
			if dist >= reach:
				continue
			var cov := 1.0 - smoothstep(radius_m, reach, dist)
			if cov > 0.01:
				doc.set_surface_weight(j * sx + i, slot, roundi(cov * 255.0))


## Paints a smooth campfire/brazier intensity disc into `doc.fire_mask`.
static func paint_fire_disc(
	doc: MapDocument, center: Vector2, radius_m: float, peak_intensity: int
) -> void:
	var count := doc.sample_count()
	if doc.fire_mask.size() != count:
		doc.fire_mask = PackedByteArray()
		doc.fire_mask.resize(count)
		doc.fire_mask.fill(0)
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var step := doc.sample_step()
	var half := doc.extent_m() * 0.5
	var min_i := maxi(0, floori((center.x - radius_m + half.x) / step.x))
	var max_i := mini(sx - 1, ceili((center.x + radius_m + half.x) / step.x))
	var min_j := maxi(0, floori((center.y - radius_m + half.y) / step.y))
	var max_j := mini(sz - 1, ceili((center.y + radius_m + half.y) / step.y))
	for j in range(min_j, max_j + 1):
		var wz := -half.y + float(j) * step.y
		for i in range(min_i, max_i + 1):
			var wx := -half.x + float(i) * step.x
			var dist := Vector2(wx, wz).distance_to(center)
			if dist > radius_m:
				continue
			var falloff := 1.0 - smoothstep(radius_m * 0.35, radius_m, dist)
			var val := clampi(roundi(float(peak_intensity) * falloff), 0, 255)
			var idx := j * sx + i
			doc.fire_mask[idx] = maxi(doc.fire_mask[idx], val)


## Clears biome scatter cover smoothly along polyline `pts`.
static func clear_cover_along_line(
	doc: MapDocument, pts: PackedVector2Array, half_w: float, soft_m: float
) -> void:
	if doc.biome_density.size() != doc.sample_count() or pts.size() < 2:
		return
	var reach := half_w + soft_m
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var step := doc.sample_step()
	var half := doc.extent_m() * 0.5
	for j in sz:
		var wz := -half.y + float(j) * step.y
		for i in sx:
			var wx := -half.x + float(i) * step.x
			var dist := StartingLandform.nearest_on(pts, Vector2(wx, wz)).x
			if dist >= reach:
				continue
			var keep := smoothstep(half_w, reach, dist)
			var idx := j * sx + i
			var next_d := roundi(float(doc.biome_density[idx]) * keep)
			doc.biome_density[idx] = next_d
			if next_d == 0:
				doc.biome_slots[idx] = 0


## Clears biome scatter cover smoothly over a disc around `center`.
static func clear_cover_disc(
	doc: MapDocument, center: Vector2, radius_m: float, soft_m: float
) -> void:
	if doc.biome_density.size() != doc.sample_count():
		return
	var reach := radius_m + soft_m
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var step := doc.sample_step()
	var half := doc.extent_m() * 0.5
	var min_i := maxi(0, floori((center.x - reach + half.x) / step.x))
	var max_i := mini(sx - 1, ceili((center.x + reach + half.x) / step.x))
	var min_j := maxi(0, floori((center.y - reach + half.y) / step.y))
	var max_j := mini(sz - 1, ceili((center.y + reach + half.y) / step.y))
	for j in range(min_j, max_j + 1):
		var wz := -half.y + float(j) * step.y
		for i in range(min_i, max_i + 1):
			var wx := -half.x + float(i) * step.x
			var dist := Vector2(wx, wz).distance_to(center)
			if dist >= reach:
				continue
			var keep := smoothstep(radius_m, reach, dist)
			var idx := j * sx + i
			var next_d := roundi(float(doc.biome_density[idx]) * keep)
			doc.biome_density[idx] = next_d
			if next_d == 0:
				doc.biome_slots[idx] = 0


## Places deterministic palette boulder/log props around a clearing perimeter when available.
static func place_clearing_props(
	doc: MapDocument,
	biome_id: String,
	center: Vector2,
	ring_radius: float,
	rng: RandomNumberGenerator,
	root: String
) -> void:
	if biome_id.is_empty():
		return
	var biome := PaletteLibrary.biome(biome_id, root)
	var assets: Dictionary = biome.get("assets", {})
	var chosen_id := ""
	for candidate_id: String in assets:
		var lower := candidate_id.to_lower()
		if lower.contains("log") or lower.contains("boulder") or lower.contains("rock"):
			chosen_id = candidate_id
			break
	if chosen_id.is_empty():
		return
	var flat := PackedFloat32Array()
	var count := 4
	for k in count:
		var a := float(k) * (TAU / float(count)) + rng.randf_range(-0.3, 0.3)
		var pt := StartingLandform.clamped(doc, center + Vector2(cos(a), sin(a)) * ring_radius, 2.0)
		var gy := WaterGeometry.ground_at(doc, pt)
		var q := Quaternion(Vector3.UP, a + rng.randf_range(-0.4, 0.4))
		var sc := rng.randf_range(0.85, 1.15)
		flat.append_array([pt.x, gy, pt.y, q.x, q.y, q.z, q.w, sc, sc, sc])
	if not flat.is_empty():
		doc.props[chosen_id] = flat


static func resolve_open_biome(preferred: String, root: String) -> String:
	if preferred != "":
		var b := PaletteLibrary.biome(preferred, root)
		if not b.is_empty() and not PaletteLibrary.is_enclosed(b):
			return preferred
	var default_id := LibraryBindings.default_biome()
	var def_b := PaletteLibrary.biome(default_id, root)
	if not def_b.is_empty() and not PaletteLibrary.is_enclosed(def_b):
		return default_id
	for biome in PaletteLibrary.biomes(root):
		if not PaletteLibrary.is_enclosed(biome):
			return String(biome.get("id", ""))
	return ""


static func pick_surface(preferred: String, fallback: String, root: String) -> String:
	var surfaces := PaletteLibrary.surfaces(root)
	if surfaces.has(preferred):
		return preferred
	if surfaces.has(fallback):
		return fallback
	return ""
