class_name Dd2vttExporter
extends RefCounted

## Universal VTT (`.dd2vtt`, format 0.3) battlemap exporter, standalone orthographic top-down
## PNG exporter, and HUD-free stylized gouache diorama postcard exporter.
##
## Features:
##   - Standard Universal VTT JSON (`format: 0.3`):
##       - `resolution`: grid `map_origin`, `map_size` (grid squares), and clamped `pixels_per_grid`
##       - `line_of_sight`: wall polylines extracted from `RoomPlan`, W2's `BuildingPlan`,
##         `MapDocument.walls` (stone/row), and `MapDocument.structures`
##       - `portals`: doors & doorways from W2's `BuildingPlan.door_portals()` and `RoomPlan`
##       - `lights`: light pools from `MapDocument.lights`, `BuildingPlan` floor lights, and
##         `FireLights` / `MapDocument.fire_mask` fire clusters (`RRGGBBAA` hex)
##       - `image`: base64-encoded orthographic PNG strictly clamped to `<= 4096 px` per side
##   - Standalone top-down orthographic PNG (`<= 4096 px`)
##   - HUD-free diorama postcard PNG captured from `GameMap.world_viewport`
##     (`PerspectiveOrbitView`, `EyeView`, or `OrbitView`) with optional warm parchment border
##   - Strict filename / path-traversal validation rejecting `..`, control chars, `res://` writes,
##     mismatched extensions, and paths escaping `allowed_root`.

const FORMAT_VERSION := 0.3
const MAX_EXPORT_PX := 4096
const MIN_EXPORT_PX := 64
const MIN_PIXELS_PER_GRID := 16
const MAX_PIXELS_PER_GRID := 512
const DEFAULT_PIXELS_PER_GRID := 140
const DEFAULT_EXPORT_DIR := "user://exports"
const MAX_FILENAME_LEN := 100
const EXT_DD2VTT := ".dd2vtt"
const EXT_PNG := ".png"
const MAX_FIRE_LIGHTS := 16
const WALL_SIGHT_MIN_H_M := 0.85

## Forbidden characters inside a sanitized filename segment.
const BAD_NAME_CHARS := '<>:"|?*\\/'

# =============================================================================
# SECURITY: STRICT PATH & FILENAME VALIDATION
# =============================================================================


## Sanitizes an arbitrary map title into a safe lowercase filename stem (no extension, no slashes).
static func sanitize_filename(raw_name: String, fallback: String = "map_export") -> String:
	var trimmed := raw_name.strip_edges()
	var out := ""
	var prev_under := false
	for i in trimmed.length():
		var code := trimmed.unicode_at(i)
		var is_alnum := (
			(code >= 48 and code <= 57)
			or (code >= 65 and code <= 90)
			or (code >= 97 and code <= 122)
		)
		if is_alnum:
			out += trimmed[i].to_lower()
			prev_under = false
		elif (code == 45 or code == 95 or code == 32) and not out.is_empty() and not prev_under:
			out += "_"
			prev_under = true
		if out.length() >= MAX_FILENAME_LEN - 16:
			break
	out = out.trim_suffix("_")
	return out if not out.is_empty() else fallback


## Strictly validates `raw_path` for export with required `expected_ext` (`.dd2vtt` or `.png`),
## preventing path traversal (`..`), control characters, `res://` writes, bad extensions, and
## escaping `allowed_root` (default `"user://exports"`).
## Returns `{"ok": bool, "path": String, "error": String}`.
static func validate_export_path(
	raw_path: String, expected_ext: String, allowed_root: String = DEFAULT_EXPORT_DIR
) -> Dictionary:
	var ext := expected_ext.to_lower()
	if ext != EXT_DD2VTT and ext != EXT_PNG:
		return {"ok": false, "path": "", "error": "Unsupported export extension."}

	var input := raw_path.strip_edges()
	if input.is_empty():
		return {"ok": false, "path": "", "error": "Export filename cannot be empty."}

	# Reject control characters (including NUL, CR, LF, tabs).
	for i in input.length():
		var code := input.unicode_at(i)
		if code < 32 or code == 127:
			return {
				"ok": false, "path": "", "error": "Export path contains invalid control characters."
			}

	var norm := input.replace("\\", "/")
	if (
		norm.contains("..")
		or norm.contains("//") and not (norm.begins_with("user://") or norm.begins_with("res://"))
	):
		return {
			"ok": false,
			"path": "",
			"error": "Path traversal or malformed separators are not allowed."
		}
	if norm.to_lower().begins_with("res://"):
		return {
			"ok": false,
			"path": "",
			"error": "Exporting inside the read-only project tree (res://) is not allowed."
		}

	var root_norm := allowed_root.strip_edges().replace("\\", "/").trim_suffix("/")
	if root_norm.is_empty():
		return {"ok": false, "path": "", "error": "No export directory configured."}
	var candidate := norm
	var has_scheme := candidate.begins_with("user://")
	var is_abs_os := candidate.begins_with("/") or (candidate.length() >= 2 and candidate[1] == ":")

	if not has_scheme and not is_abs_os:
		# Bare filename or relative path: disallow subdirectories when bare, resolve under root.
		if candidate.contains("/"):
			return {
				"ok": false,
				"path": "",
				"error": "Subdirectory paths are not allowed; enter a filename."
			}
		candidate = root_norm + "/" + candidate
	else:
		# Explicit path must stay strictly inside `allowed_root`.
		var abs_root := _canonical_path(root_norm)
		var abs_cand := _canonical_path(candidate)
		if abs_root.is_empty() or not abs_cand.begins_with(abs_root + "/"):
			return {
				"ok": false,
				"path": "",
				"error": "Export path must stay inside %s." % allowed_root,
			}

	# Inspect every path segment after the scheme/root for traversal or illegal characters.
	var file_name := candidate.get_file()
	if file_name.is_empty() or file_name == "." or file_name == "..":
		return {"ok": false, "path": "", "error": "Invalid export filename."}

	var lower_name := file_name.to_lower()
	if lower_name.contains("."):
		if not lower_name.ends_with(ext):
			return {
				"ok": false,
				"path": "",
				"error": "Filename extension must be %s." % ext,
			}
	else:
		file_name += ext
		candidate += ext

	if file_name.length() > MAX_FILENAME_LEN:
		return {
			"ok": false,
			"path": "",
			"error": "Export filename exceeds %d characters." % MAX_FILENAME_LEN,
		}
	for i in file_name.length():
		if BAD_NAME_CHARS.contains(file_name[i]):
			return {
				"ok": false, "path": "", "error": "Export filename contains forbidden characters."
			}

	var stem := file_name.substr(0, file_name.length() - ext.length()).strip_edges()
	if stem.is_empty() or stem.begins_with("."):
		return {"ok": false, "path": "", "error": "Export filename stem cannot be empty or hidden."}

	return {"ok": true, "path": candidate, "error": ""}


static func _canonical_path(path: String) -> String:
	var norm := path.replace("\\", "/")
	if norm.begins_with("user://"):
		return ProjectSettings.globalize_path(norm).replace("\\", "/").trim_suffix("/")
	return norm.trim_suffix("/")


# =============================================================================
# RESOLUTION & CLAMPING
# =============================================================================


## Computes grid resolution and clamped pixel dimensions (`<= max_px`, default 4096) for `doc`.
static func compute_resolution(
	doc: MapDocument, requested_ppg: int = DEFAULT_PIXELS_PER_GRID, max_px: int = MAX_EXPORT_PX
) -> Dictionary:
	var cells_x := maxf(float(doc.size_cells.x if doc != null else 20), 1.0)
	var cells_z := maxf(float(doc.size_cells.y if doc != null else 20), 1.0)
	var limit := clampi(max_px, MIN_EXPORT_PX, MAX_EXPORT_PX)
	var want_ppg := clampi(requested_ppg, MIN_PIXELS_PER_GRID, MAX_PIXELS_PER_GRID)
	var raw_w := int(round(cells_x * float(want_ppg)))
	var raw_h := int(round(cells_z * float(want_ppg)))
	var clamped := false
	var img_w := raw_w
	var img_h := raw_h
	var effective_ppg: float = float(want_ppg)

	if img_w > limit or img_h > limit:
		clamped = true
		var ratio := minf(
			float(limit) / maxf(float(raw_w), 1.0), float(limit) / maxf(float(raw_h), 1.0)
		)
		img_w = clampi(int(floor(float(raw_w) * ratio)), MIN_EXPORT_PX, limit)
		img_h = clampi(int(floor(float(raw_h) * ratio)), MIN_EXPORT_PX, limit)
		effective_ppg = snappedf(float(img_w) / cells_x, 0.01)
	else:
		img_w = clampi(img_w, MIN_EXPORT_PX, limit)
		img_h = clampi(img_h, MIN_EXPORT_PX, limit)

	var ppg_out: Variant = effective_ppg
	if is_equal_approx(effective_ppg, round(effective_ppg)):
		ppg_out = int(round(effective_ppg))
	return {
		"map_origin": {"x": 0.0, "y": 0.0},
		"map_size": {"x": cells_x, "y": cells_z},
		"pixels_per_grid": ppg_out,
		"image_size": Vector2i(img_w, img_h),
		"clamped": clamped,
	}


# =============================================================================
# GEOMETRY EXTRACTION (WALLS, PORTALS, LIGHTS IN GRID SPACE)
# =============================================================================


## Extracts Universal VTT `line_of_sight`, `portals`, and `lights` in grid-square coordinates
## from `doc` (`RoomPlan`, W2's `BuildingPlan`, `MapDocument.walls`, `MapDocument.structures`,
## `MapDocument.lights`, and `MapDocument.fire_mask` / `extra_fire_clusters`).
static func extract_geometry(
	doc: MapDocument, building_floor_idx: int = 0, extra_fire_clusters: Array = []
) -> Dictionary:
	var los: Array = []
	var portals: Array = []
	var lights: Array = []
	if doc == null:
		return {"line_of_sight": los, "portals": portals, "lights": lights}

	var extent := doc.extent_m()
	var half := extent * 0.5
	var cell_m := maxf(doc.cell_size_m, 0.1)

	# 1. RoomPlan (enclosed dungeon walls & doorway portals).
	if doc.rooms is RoomPlan:
		_extract_room_plan(doc.rooms as RoomPlan, half, cell_m, los, portals)

	# 2. W2 enterable BuildingPlan (walls, doors/portals, and per-floor interior lights).
	for b_rec: Dictionary in doc.buildings:
		_extract_building_record(b_rec, building_floor_idx, half, cell_m, los, portals, lights)

	# 3. MapDocument stone walls & building street rows.
	for wall: Wall in doc.walls:
		if wall == null or wall.kind == Wall.Kind.FENCE or wall.points.size() < 2:
			continue
		if wall.kind == Wall.Kind.STONE and wall.height_m < WALL_SIGHT_MIN_H_M:
			continue
		var poly: Array = []
		for pt in wall.points:
			poly.append(_to_grid_pt(pt, half, cell_m))
		if wall.closed and poly.size() >= 3:
			poly.append(poly[0])
		if poly.size() >= 2:
			los.append(poly)

	# 4. MapDocument exterior structure footprints.
	for s: Structure in doc.structures:
		if s == null or s.footprint.size() < 3:
			continue
		var poly: Array = []
		for pt in s.footprint:
			poly.append(_to_grid_pt(pt, half, cell_m))
		poly.append(poly[0])
		los.append(poly)

	# 5. Authored LightEditor lights (`doc.lights`).
	for l_rec: Dictionary in doc.lights:
		var at: Vector2 = l_rec.get("at", Vector2.ZERO)
		var col: Color = l_rec.get("color", Color(1.0, 0.78, 0.45))
		var radius_m := float(l_rec.get("radius", 5.0))
		var strength := clampf(float(l_rec.get("strength", 1.0)), 0.0, 2.0)
		(
			lights
			. append(
				{
					"position": _to_grid_pt(at, half, cell_m),
					"range": snappedf(radius_m / cell_m, 0.01),
					"intensity": snappedf(strength, 0.01),
					"color": _color_to_rrggbbaa(col),
					"shadows": true,
				}
			)
		)

	# 6. Active fire lights (live `FireLights` clusters or clustered `doc.fire_mask`).
	_extract_fire_lights(doc, extra_fire_clusters, half, cell_m, lights)

	return {
		"line_of_sight": los,
		"portals": portals,
		"lights": lights,
	}


static func _extract_room_plan(
	plan: RoomPlan, half: Vector2, cell_m: float, los: Array, portals: Array
) -> void:
	var derived := plan.derive()
	var runs: Array = derived.get("runs", [])
	for run: Dictionary in runs:
		var pts: PackedVector2Array = run.get("points", PackedVector2Array())
		if pts.size() < 2:
			continue
		var closed := bool(run.get("closed", false))
		var openings: Array = run.get("openings", [])
		var seg_count := pts.size() if closed else pts.size() - 1
		var dist_acc := 0.0
		for i in seg_count:
			var a := pts[i]
			var b := pts[(i + 1) % pts.size()]
			var seg_len := a.distance_to(b)
			if seg_len < 1e-3:
				continue
			var dir := (b - a) / seg_len
			var gaps := _openings_on_segment(openings, dist_acc, seg_len)
			var solid := _subtract_intervals(seg_len, gaps)
			for iv in solid:
				var p0 := a + dir * iv.x
				var p1 := a + dir * iv.y
				los.append([_to_grid_pt(p0, half, cell_m), _to_grid_pt(p1, half, cell_m)])
			for g in gaps:
				var p0 := a + dir * float(g["lo"])
				var p1 := a + dir * float(g["hi"])
				if p0.distance_to(p1) >= 0.25:
					portals.append(_make_portal(p0, p1, false, half, cell_m))
			dist_acc += seg_len


static func _extract_building_record(
	rec: Dictionary,
	floor_idx: int,
	half: Vector2,
	cell_m: float,
	los: Array,
	portals: Array,
	lights: Array
) -> void:
	var world_plan := BuildingCatalog.world_plan_for_record(rec)
	if world_plan == null or world_plan.floors.is_empty():
		return
	var f_idx := clampi(floor_idx, 0, world_plan.floor_count() - 1)
	var fl := world_plan.get_floor(f_idx)
	if fl.is_empty():
		return

	# Walls split around ALL portals so doors & windows aren't covered by solid LoS walls.
	var any_portal := func(_p: Dictionary) -> bool: return true
	for w: Dictionary in fl.get("walls", []):
		var a: Vector2 = w.get("a", Vector2.ZERO)
		var b: Vector2 = w.get("b", Vector2.ZERO)
		if a.distance_squared_to(b) < 1e-4:
			continue
		var pieces := world_plan.split_wall_by_portals(f_idx, a, b, any_portal)
		for piece in pieces:
			var p0: Vector2 = piece["a"]
			var p1: Vector2 = piece["b"]
			if p0.distance_to(p1) >= 0.05:
				los.append([_to_grid_pt(p0, half, cell_m), _to_grid_pt(p1, half, cell_m)])

	# Door portals on this floor.
	for p: Dictionary in world_plan.door_portals():
		if int(p.get("floor", 0)) != f_idx:
			continue
		var a: Vector2 = p.get("a", Vector2.ZERO)
		var b: Vector2 = p.get("b", Vector2.ZERO)
		var is_closed := not bool(p.get("open", false))
		portals.append(_make_portal(a, b, is_closed, half, cell_m))

	# Interior floor lights.
	for l_item: Dictionary in fl.get("lights", []):
		var xz: Vector2 = l_item.get("xz", Vector2.ZERO)
		var radius_m := float(l_item.get("radius", 4.5))
		var strength := clampf(float(l_item.get("strength", 0.9)), 0.0, 2.0)
		var col: Color = l_item.get("color", Color(1.0, 0.78, 0.48))
		(
			lights
			. append(
				{
					"position": _to_grid_pt(xz, half, cell_m),
					"range": snappedf(radius_m / cell_m, 0.01),
					"intensity": snappedf(strength, 0.01),
					"color": _color_to_rrggbbaa(col),
					"shadows": true,
				}
			)
		)


static func _extract_fire_lights(
	doc: MapDocument, extra_clusters: Array, half: Vector2, cell_m: float, lights: Array
) -> void:
	if not extra_clusters.is_empty():
		var count := mini(extra_clusters.size(), MAX_FIRE_LIGHTS)
		for i in count:
			var cl: Dictionary = extra_clusters[i]
			var at_v: Variant = cl.get("at", Vector3.ZERO)
			var xz := (
				Vector2((at_v as Vector3).x, (at_v as Vector3).z)
				if at_v is Vector3
				else (at_v as Vector2 if at_v is Vector2 else Vector2.ZERO)
			)
			var cluster_sz := maxf(float(cl.get("size", 2.0)), 0.5)
			var radius_m := FireLights.pool_radius_for(cluster_sz)
			(
				lights
				. append(
					{
						"position": _to_grid_pt(xz, half, cell_m),
						"range": snappedf(radius_m / cell_m, 0.01),
						"intensity": 0.95,
						"color": _color_to_rrggbbaa(FireLook.LIGHT_COLOR),
						"shadows": true,
					}
				)
			)
		return

	if doc.fire_mask.size() != doc.sample_count():
		return
	# Bin active fire samples into 6 m coarse cells so a campfire yields one clean light.
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var step := doc.sample_step()
	var cell_area := step.x * step.y
	var bins: Dictionary = {}  # Vector2i -> {"sum": Vector2, "w": float, "area": float}
	for j in sz:
		var wz := -half.y + float(j) * step.y
		for i in sx:
			var intensity := doc.fire_mask[j * sx + i]
			if intensity < 32:
				continue
			var wx := -half.x + float(i) * step.x
			var key := Vector2i(floori(wx / 6.0), floori(wz / 6.0))
			var w := float(intensity) / 255.0
			if not bins.has(key):
				bins[key] = {"sum": Vector2.ZERO, "w": 0.0, "area": 0.0}
			var b: Dictionary = bins[key]
			b["sum"] = (b["sum"] as Vector2) + Vector2(wx, wz) * w
			b["w"] = float(b["w"]) + w
			b["area"] = float(b["area"]) + cell_area

	var sorted: Array[Dictionary] = []
	for key in bins:
		sorted.append(bins[key] as Dictionary)
	sorted.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool: return float(a["area"]) > float(b["area"])
	)
	for i in mini(sorted.size(), MAX_FIRE_LIGHTS):
		var b := sorted[i]
		var centroid: Vector2 = (b["sum"] as Vector2) / maxf(float(b["w"]), 1e-4)
		var radius_m := FireLights.pool_radius_for(float(b["area"]))
		(
			lights
			. append(
				{
					"position": _to_grid_pt(centroid, half, cell_m),
					"range": snappedf(radius_m / cell_m, 0.01),
					"intensity": 0.95,
					"color": _color_to_rrggbbaa(FireLook.LIGHT_COLOR),
					"shadows": true,
				}
			)
		)


static func _make_portal(
	a: Vector2, b: Vector2, is_closed: bool, half: Vector2, cell_m: float
) -> Dictionary:
	var ga := _to_grid_pt(a, half, cell_m)
	var gb := _to_grid_pt(b, half, cell_m)
	var mid := {
		"x": snappedf((float(ga["x"]) + float(gb["x"])) * 0.5, 0.001),
		"y": snappedf((float(ga["y"]) + float(gb["y"])) * 0.5, 0.001)
	}
	var dir := b - a
	var rot := snappedf(atan2(dir.y, dir.x), 0.001)
	return {
		"position": mid,
		"bounds": [ga, gb],
		"rotation": rot,
		"closed": is_closed,
		"freestanding": false,
	}


static func _to_grid_pt(world_xz: Vector2, half: Vector2, cell_m: float) -> Dictionary:
	return {
		"x": snappedf((world_xz.x + half.x) / cell_m, 0.001),
		"y": snappedf((world_xz.y + half.y) / cell_m, 0.001),
	}


static func _color_to_rrggbbaa(c: Color) -> String:
	return (
		"%02x%02x%02x%02x"
		% [
			clampi(roundi(c.r * 255.0), 0, 255),
			clampi(roundi(c.g * 255.0), 0, 255),
			clampi(roundi(c.b * 255.0), 0, 255),
			clampi(roundi(c.a * 255.0), 0, 255),
		]
	)


static func _openings_on_segment(
	openings: Array, seg_start: float, seg_len: float
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for o: Dictionary in openings:
		var at := float(o.get("at", -1.0))
		var hw := float(o.get("width", 1.2)) * 0.5
		var lo := maxf(0.0, at - hw - seg_start)
		var hi := minf(seg_len, at + hw - seg_start)
		if hi - lo > 0.05:
			out.append({"lo": lo, "hi": hi})
	out.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool: return float(a["lo"]) < float(b["lo"])
	)
	return out


static func _subtract_intervals(seg_len: float, gaps: Array[Dictionary]) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var cursor := 0.0
	for g in gaps:
		var lo := float(g["lo"])
		var hi := float(g["hi"])
		if lo > cursor + 0.02:
			out.append(Vector2(cursor, lo))
		cursor = maxf(cursor, hi)
	if cursor < seg_len - 0.02:
		out.append(Vector2(cursor, seg_len))
	return out


# =============================================================================
# TOP-DOWN ORTHOGRAPHIC RENDERER & PURE DOCUMENT CARTOGRAPHIC FALLBACK
# =============================================================================


## Renders an orthographic straight-down PNG image of `doc` (using a real offscreen `SubViewport`
## when running with a GPU renderer and live `map_root`, or the pure cartographic fallback in
## headless / pure-document mode). Guaranteed strictly `<= MAX_EXPORT_PX` per side.
static func render_topdown_image_async(
	doc: MapDocument, map_root: Node3D, tree: SceneTree, image_size: Vector2i
) -> Image:
	var clamped := Vector2i(
		clampi(image_size.x, MIN_EXPORT_PX, MAX_EXPORT_PX),
		clampi(image_size.y, MIN_EXPORT_PX, MAX_EXPORT_PX)
	)
	if LevelThumbnail.can_render() and is_instance_valid(map_root) and tree != null:
		var live := await _render_live_topdown_async(doc, map_root, tree, clamped)
		if live != null and not live.is_empty():
			return live
	return render_topdown_image_fallback(doc, clamped)


## Right-handed orthonormal basis looking straight down `-Y` with `-Z` (North) at image top
## (`y = 0`) and `+X` (East) at image right, matching `_to_grid_pt()` exactly (`det == +1.0`).
static func topdown_camera_basis() -> Basis:
	return Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)


static func _render_live_topdown_async(
	doc: MapDocument, map_root: Node3D, tree: SceneTree, target_size: Vector2i
) -> Image:
	var world := map_root.get_world_3d()
	if world == null:
		return null
	var vp := SubViewport.new()
	vp.name = "Dd2vttTopDownViewport"
	vp.world_3d = world
	vp.size = target_size
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	var extent := doc.extent_m() if doc != null else Vector2(30.48, 30.48)
	var center_local := Vector3.ZERO
	var world_center := map_root.global_transform * center_local
	var sc := map_root.global_transform.basis.get_scale()
	var span_z := extent.y * maxf(sc.z, 0.01)
	cam.size = maxf(span_z, 1.0)
	cam.near = 0.2
	cam.far = 250.0
	cam.transform = Transform3D(
		topdown_camera_basis(), Vector3(world_center.x, world_center.y + 80.0, world_center.z)
	)
	vp.add_child(cam)
	tree.root.add_child(vp)
	cam.current = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var img := LevelThumbnail.capture(vp)
	vp.queue_free()
	return img


## Pure deterministic painted cartographic top-down renderer directly from `MapDocument`.
## Works identically on headless CI runners and pure document exports; produces a crisp valid
## RGB8 Image strictly clamped to `<= MAX_EXPORT_PX` per axis.
static func render_topdown_image_fallback(doc: MapDocument, image_size: Vector2i) -> Image:
	var w := clampi(image_size.x, MIN_EXPORT_PX, MAX_EXPORT_PX)
	var h := clampi(image_size.y, MIN_EXPORT_PX, MAX_EXPORT_PX)
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	if doc == null:
		img.fill(Color(0.55, 0.62, 0.48))
		return img

	var is_enclosed := doc.rooms is RoomPlan
	var extent := doc.extent_m()
	var half := extent * 0.5
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var has_heights := doc.heights.size() == doc.sample_count()
	var has_biomes := doc.biome_density.size() == doc.sample_count()
	var has_fire := doc.fire_mask.size() == doc.sample_count()
	var base_grass := Color(0.49, 0.58, 0.40)
	var forest_tint := Color(0.32, 0.45, 0.28)
	var rock_ink := Color(0.11, 0.10, 0.14)
	var floor_stone := Color(0.52, 0.54, 0.57)
	var water_col := Color(0.24, 0.48, 0.58)
	var fire_col := Color(0.95, 0.55, 0.18)

	var holes: Array[PackedVector2Array] = []
	if is_enclosed:
		holes = (doc.rooms as RoomPlan).holes()

	# Render at capped internal work resolution (<= 512 px) and upscale cleanly for huge sizes
	# so even a 4096 px fallback export finishes in milliseconds.
	var work_w := mini(w, 512)
	var work_h := mini(h, 512)
	var work := Image.create(work_w, work_h, false, Image.FORMAT_RGB8)
	for py in work_h:
		var v := (float(py) + 0.5) / float(work_h)
		var wz := lerpf(-half.y, half.y, v)
		var iz := clampi(roundi(v * float(sz - 1)), 0, sz - 1)
		for px in work_w:
			var u := (float(px) + 0.5) / float(work_w)
			var wx := lerpf(-half.x, half.x, u)
			var ix := clampi(roundi(u * float(sx - 1)), 0, sx - 1)
			var s_idx := iz * sx + ix
			var col := base_grass
			if is_enclosed:
				var in_room := false
				var pt := Vector2(wx, wz)
				for poly in holes:
					if Geometry2D.is_point_in_polygon(pt, poly):
						in_room = true
						break
				col = floor_stone if in_room else rock_ink
			else:
				if has_biomes and doc.biome_density[s_idx] > 0:
					col = col.lerp(forest_tint, float(doc.biome_density[s_idx]) / 255.0 * 0.65)
				if has_heights:
					var elev := doc.heights[s_idx]
					var hl := doc.heights[iz * sx + maxi(ix - 1, 0)]
					var hu := doc.heights[maxi(iz - 1, 0) * sx + ix]
					var shade := clampf(
						1.0 + (elev - (hl + hu) * 0.5) * 0.8 + elev * 0.03, 0.72, 1.24
					)
					col = Color(
						clampf(col.r * shade, 0.0, 1.0),
						clampf(col.g * shade, 0.0, 1.0),
						clampf(col.b * shade, 0.0, 1.0)
					)
				if (
					not doc.water_bodies.is_empty()
					and WaterGeometry.is_wet_at(doc, Vector2(wx, wz))
				):
					col = water_col
			if has_fire and doc.fire_mask[s_idx] > 32:
				col = col.lerp(fire_col, float(doc.fire_mask[s_idx]) / 255.0)
			work.set_pixel(px, py, col)

	if work_w != w or work_h != h:
		work.resize(w, h, Image.INTERPOLATE_BILINEAR)
	return work


# =============================================================================
# UNIVERSAL VTT (.dd2vtt) BUILD & FILE WRITE
# =============================================================================


## Builds the complete Universal VTT (`format: 0.3`) Dictionary ready for `JSON.stringify()`.
static func build_dd2vtt_dict(
	doc: MapDocument,
	image: Image = null,
	requested_ppg: int = DEFAULT_PIXELS_PER_GRID,
	building_floor_idx: int = 0,
	extra_fire_clusters: Array = []
) -> Dictionary:
	var res := compute_resolution(doc, requested_ppg, MAX_EXPORT_PX)
	var target_size: Vector2i = res["image_size"]
	var final_img := image
	var out_ppg: Variant = res["pixels_per_grid"]
	if final_img == null or final_img.is_empty():
		final_img = render_topdown_image_fallback(doc, target_size)
	else:
		final_img = clamp_image(final_img, MAX_EXPORT_PX)
		var cells_x := maxf(float((res["map_size"] as Dictionary)["x"]), 1.0)
		var actual_ppg := snappedf(float(final_img.get_width()) / cells_x, 0.01)
		out_ppg = actual_ppg
		if is_equal_approx(actual_ppg, round(actual_ppg)):
			out_ppg = int(round(actual_ppg))

	var png_bytes := final_img.save_png_to_buffer()
	var geom := extract_geometry(doc, building_floor_idx, extra_fire_clusters)
	var is_enclosed := doc != null and doc.rooms is RoomPlan

	return {
		"format": FORMAT_VERSION,
		"resolution":
		{
			"map_origin": res["map_origin"],
			"map_size": res["map_size"],
			"pixels_per_grid": out_ppg,
		},
		"line_of_sight": geom["line_of_sight"],
		"objects_line_of_sight": [],
		"portals": geom["portals"],
		"environment":
		{
			"baked_lighting": true,
			"ambient_light": "282c3aff" if is_enclosed else "ffffffff",
		},
		"lights": geom["lights"],
		"image": Marshalls.raw_to_base64(png_bytes),
	}


## Exports `doc` to a validated `.dd2vtt` JSON file inside `allowed_root`.
static func export_dd2vtt_to_file(
	doc: MapDocument,
	raw_path: String,
	image: Image = null,
	requested_ppg: int = DEFAULT_PIXELS_PER_GRID,
	allowed_root: String = DEFAULT_EXPORT_DIR,
	building_floor_idx: int = 0,
	extra_fire_clusters: Array = []
) -> Dictionary:
	var check := validate_export_path(raw_path, EXT_DD2VTT, allowed_root)
	if not bool(check["ok"]):
		return check
	var out_path := String(check["path"])
	if not _ensure_parent_dir(out_path):
		return {"ok": false, "path": out_path, "error": "Could not create export directory."}

	var payload := build_dd2vtt_dict(
		doc, image, requested_ppg, building_floor_idx, extra_fire_clusters
	)
	var json_text := JSON.stringify(payload, "", false, true)
	var file := FileAccess.open(out_path, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "path": out_path, "error": "Could not open file for writing."}
	file.store_string(json_text)
	file.close()
	return {
		"ok": true,
		"path": out_path,
		"error": "",
		"bytes": json_text.to_utf8_buffer().size(),
		"resolution": payload["resolution"],
		"walls": (payload["line_of_sight"] as Array).size(),
		"portals": (payload["portals"] as Array).size(),
		"lights": (payload["lights"] as Array).size(),
	}


## Exports a standalone top-down orthographic battlemap PNG (`<= 4096 px`) to a validated path.
static func export_battlemap_png(
	doc: MapDocument,
	raw_path: String,
	image: Image = null,
	requested_ppg: int = DEFAULT_PIXELS_PER_GRID,
	allowed_root: String = DEFAULT_EXPORT_DIR
) -> Dictionary:
	var check := validate_export_path(raw_path, EXT_PNG, allowed_root)
	if not bool(check["ok"]):
		return check
	var out_path := String(check["path"])
	if not _ensure_parent_dir(out_path):
		return {"ok": false, "path": out_path, "error": "Could not create export directory."}

	var res := compute_resolution(doc, requested_ppg, MAX_EXPORT_PX)
	var final_img := image
	if final_img == null or final_img.is_empty():
		final_img = render_topdown_image_fallback(doc, res["image_size"] as Vector2i)
	else:
		final_img = clamp_image(final_img, MAX_EXPORT_PX)

	var err := final_img.save_png(out_path)
	if err != OK:
		return {"ok": false, "path": out_path, "error": "PNG write failed (error %d)." % err}
	return {
		"ok": true,
		"path": out_path,
		"error": "",
		"width": final_img.get_width(),
		"height": final_img.get_height(),
		"resolution": res,
	}


# =============================================================================
# HUD-FREE DIORAMA POSTCARD EXPORTER (PerspectiveOrbitView / EyeView / OrbitView)
# =============================================================================


## Captures a clean HUD-free frame directly from `game_map.world_viewport` (excluding all
## `GameplayMenu` / `AuthoringUI` CanvasLayer HUD controls). Returns null under headless dummy.
static func capture_viewport_frame(game_map: GameMap) -> Image:
	if not is_instance_valid(game_map) or not is_instance_valid(game_map.world_viewport):
		return null
	return LevelThumbnail.capture(game_map.world_viewport)


## Composites `source` into a stylized gouache diorama postcard Image (clamped `<= MAX_EXPORT_PX`),
## optionally framing it with a warm parchment border, double sepia ink hairline, and bottom stamp
## band. Pure Image operation.
static func compose_postcard(
	source: Image, _title_text: String = "", with_border: bool = true
) -> Image:
	if source == null or source.is_empty():
		return null
	var base := clamp_image(source.duplicate() as Image, MAX_EXPORT_PX)
	if base.get_format() != Image.FORMAT_RGBA8:
		base.convert(Image.FORMAT_RGBA8)
	if not with_border:
		return base

	var sw := base.get_width()
	var sh := base.get_height()
	var pad := clampi(roundi(float(mini(sw, sh)) * 0.035), 12, 64)
	var bottom_pad := pad + clampi(roundi(float(sh) * 0.045), 18, 84)
	var out_w := sw + pad * 2
	var out_h := sh + pad + bottom_pad

	# Clamp combined postcard frame strictly <= MAX_EXPORT_PX.
	if out_w > MAX_EXPORT_PX or out_h > MAX_EXPORT_PX:
		var scale_f := minf(
			float(MAX_EXPORT_PX - pad * 2) / float(sw),
			float(MAX_EXPORT_PX - pad - bottom_pad) / float(sh)
		)
		sw = maxi(MIN_EXPORT_PX, int(floor(float(sw) * scale_f)))
		sh = maxi(MIN_EXPORT_PX, int(floor(float(sh) * scale_f)))
		base.resize(sw, sh, Image.INTERPOLATE_LANCZOS)
		out_w = mini(sw + pad * 2, MAX_EXPORT_PX)
		out_h = mini(sh + pad + bottom_pad, MAX_EXPORT_PX)

	var canvas := Image.create(out_w, out_h, false, Image.FORMAT_RGBA8)
	var parchment := Color(0.92, 0.87, 0.77, 1.0)
	var ink := Color(0.28, 0.22, 0.17, 1.0)
	var soft_rule := Color(0.68, 0.60, 0.49, 1.0)
	canvas.fill(parchment)
	canvas.blit_rect(base, Rect2i(0, 0, sw, sh), Vector2i(pad, pad))

	# Crisp inner ink hairline framing the gouache view and outer parchment rule.
	_stroke_rect(canvas, Rect2i(pad - 2, pad - 2, sw + 4, sh + 4), ink)
	_stroke_rect(canvas, Rect2i(pad / 2, pad / 2, out_w - pad, out_h - pad), soft_rule)
	return canvas


## Exports a HUD-free diorama postcard PNG to a validated path inside `allowed_root`.
static func export_postcard_png(
	source: Image,
	raw_path: String,
	title_text: String = "",
	with_border: bool = true,
	allowed_root: String = DEFAULT_EXPORT_DIR
) -> Dictionary:
	if source == null or source.is_empty():
		return {"ok": false, "path": "", "error": "No frame available to export as a postcard."}
	var check := validate_export_path(raw_path, EXT_PNG, allowed_root)
	if not bool(check["ok"]):
		return check
	var out_path := String(check["path"])
	if not _ensure_parent_dir(out_path):
		return {"ok": false, "path": out_path, "error": "Could not create export directory."}

	var postcard := compose_postcard(source, title_text, with_border)
	if postcard == null:
		return {"ok": false, "path": out_path, "error": "Could not compose postcard image."}
	var err := postcard.save_png(out_path)
	if err != OK:
		return {
			"ok": false, "path": out_path, "error": "Postcard PNG write failed (error %d)." % err
		}
	return {
		"ok": true,
		"path": out_path,
		"error": "",
		"width": postcard.get_width(),
		"height": postcard.get_height(),
	}


## Clamps `img` proportionally so neither axis exceeds `max_px`.
static func clamp_image(img: Image, max_px: int = MAX_EXPORT_PX) -> Image:
	var limit := clampi(max_px, MIN_EXPORT_PX, MAX_EXPORT_PX)
	var w := img.get_width()
	var h := img.get_height()
	if w <= limit and h <= limit:
		return img
	var ratio := minf(float(limit) / float(w), float(limit) / float(h))
	var out := img.duplicate() as Image
	out.resize(
		maxi(1, int(floor(float(w) * ratio))),
		maxi(1, int(floor(float(h) * ratio))),
		Image.INTERPOLATE_LANCZOS
	)
	return out


static func _stroke_rect(img: Image, rect: Rect2i, col: Color) -> void:
	var w := img.get_width()
	var h := img.get_height()
	var x0 := clampi(rect.position.x, 0, w - 1)
	var y0 := clampi(rect.position.y, 0, h - 1)
	var x1 := clampi(rect.end.x - 1, 0, w - 1)
	var y1 := clampi(rect.end.y - 1, 0, h - 1)
	for x in range(x0, x1 + 1):
		img.set_pixel(x, y0, col)
		img.set_pixel(x, y1, col)
	for y in range(y0, y1 + 1):
		img.set_pixel(x0, y, col)
		img.set_pixel(x1, y, col)


static func _ensure_parent_dir(file_path: String) -> bool:
	var dir_path := file_path.get_base_dir()
	if dir_path.is_empty():
		return false
	var abs_dir := (
		ProjectSettings.globalize_path(dir_path) if dir_path.begins_with("user://") else dir_path
	)
	var err := DirAccess.make_dir_recursive_absolute(abs_dir)
	return err == OK or err == ERR_ALREADY_EXISTS
