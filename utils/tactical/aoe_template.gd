class_name AoeTemplate
extends RefCounted

## Pure 3D Area-of-Effect spell template definitions, exact 3D containment math,
## tint palette, and canonical spec validation shared by MeasureTool, VolumeOverlay,
## and TacticalSyncCodec.
##
## Shapes (numeric values kept in lock-step with VolumeOverlay.Shape):
##   - SPHERE (0): 3D sphere centered at `origin` with radius `radius`
##   - CYLINDER (1): vertical cylinder standing on `origin.y` with XZ radius `radius`
##     and upward height `height` (default 10 m)
##   - CONE (2): right circular 3D cone starting at `origin`, aimed horizontally along
##     `yaw` (`fwd = Vector3(cos(yaw), 0, sin(yaw))`), length `radius`, full angle
##     `angle_deg` (default 53.13 deg: D&D 5e standard where end width == length)
##   - CUBE (3): yaw-oriented 3D cube of side length `radius` standing on `origin.y`;
##     when `anchored_edge` is true (D&D 5e default), `origin` is the midpoint of the
##     caster's face edge and the cube extends `0..L` forward along `yaw`; when false,
##     `origin` is the XZ center of the cube
##   - RAY (4): width-carrying 3D line/beam starting at `origin`, aimed along `yaw`,
##     length `radius`, beam width `width` (default 1.524 m / 5 ft), height `height`
##     (default 3.0 m)

enum Shape { SPHERE = 0, CYLINDER = 1, CONE = 2, CUBE = 3, RAY = 4 }

const MAX_PINNED_ZONES: int = 32
const MAX_COORD_M: float = 4096.0
const MIN_RADIUS_M: float = 0.01
const MAX_RADIUS_M: float = 512.0
const MIN_WIDTH_M: float = 0.1
const MAX_WIDTH_M: float = 128.0
const MIN_HEIGHT_M: float = 0.1
const MAX_HEIGHT_M: float = 128.0
const MIN_CONE_ANGLE_DEG: float = 10.0
## Strictly below 180 deg so tan(angle / 2) remains finite and bounded (tan(75 deg) ~= 3.73).
const MAX_CONE_ANGLE_DEG: float = 150.0
## Standard D&D 5e cone angle: 2 * atan(0.5) = 53.1301 deg (width at far end equals length).
const DEFAULT_CONE_ANGLE_DEG: float = 53.13
const DEFAULT_CYLINDER_HEIGHT_M: float = 10.0
const DEFAULT_RAY_WIDTH_M: float = 1.524
const DEFAULT_RAY_HEIGHT_M: float = 3.0
const MAX_ID_LEN: int = 48
const MAX_LABEL_LEN: int = 48
const DEFAULT_TINT := "gold"

const CONE_ANGLE_PRESETS: Array[float] = [30.0, 53.13, 60.0, 90.0, 120.0]
const RAY_WIDTH_PRESETS_M: Array[float] = [1.524, 3.048, 4.572, 6.096]
const ALLOWED_TINTS: PackedStringArray = ["gold", "ember", "crimson", "mint", "lake", "ochre"]
const SHAPE_NAMES := {
	Shape.SPHERE: "Sphere",
	Shape.CYLINDER: "Cylinder",
	Shape.CONE: "Cone",
	Shape.CUBE: "Cube",
	Shape.RAY: "Ray",
}
const TINT_LABELS := {
	"gold": "Gold",
	"ember": "Ember",
	"crimson": "Crimson",
	"mint": "Mint",
	"lake": "Lake",
	"ochre": "Ochre",
}


## Builds a clean normalized AoE spec dictionary from typed arguments.
static func make_spec(
	shape: int,
	origin: Vector3,
	radius: float,
	yaw: float = 0.0,
	angle_deg: float = DEFAULT_CONE_ANGLE_DEG,
	width: float = DEFAULT_RAY_WIDTH_M,
	height: float = -1.0,
	anchored_edge: bool = true
) -> Dictionary:
	var clamped_shape := clampi(shape, Shape.SPHERE, Shape.RAY)
	var default_h := (
		DEFAULT_CYLINDER_HEIGHT_M
		if clamped_shape == Shape.CYLINDER
		else (radius if clamped_shape == Shape.CUBE else DEFAULT_RAY_HEIGHT_M)
	)
	var eff_height := default_h if height <= 0.0 else height
	return {
		"shape": clamped_shape,
		"origin": clamp_vec3(origin),
		"radius": clampf(radius, MIN_RADIUS_M, MAX_RADIUS_M),
		"yaw": wrapf(yaw, -PI, PI),
		"angle_deg": clampf(angle_deg, MIN_CONE_ANGLE_DEG, MAX_CONE_ANGLE_DEG),
		"width": clampf(width, MIN_WIDTH_M, MAX_WIDTH_M),
		"height": clampf(eff_height, MIN_HEIGHT_M, MAX_HEIGHT_M),
		"anchored_edge": anchored_edge,
	}


## Clamps each coordinate of `v` into `[-MAX_COORD_M, MAX_COORD_M]`, replacing non-finite
## components with 0.0.
static func clamp_vec3(v: Vector3) -> Vector3:
	return Vector3(
		clampf(v.x, -MAX_COORD_M, MAX_COORD_M) if is_finite(v.x) else 0.0,
		clampf(v.y, -MAX_COORD_M, MAX_COORD_M) if is_finite(v.y) else 0.0,
		clampf(v.z, -MAX_COORD_M, MAX_COORD_M) if is_finite(v.z) else 0.0
	)


## Horizontal forward unit vector on XZ for `yaw` radians.
static func forward_xz(yaw: float) -> Vector3:
	return Vector3(cos(yaw), 0.0, sin(yaw))


## Horizontal right unit vector on XZ for `yaw` radians (perpendicular to forward_xz).
static func right_xz(yaw: float) -> Vector3:
	return Vector3(-sin(yaw), 0.0, cos(yaw))


## Exact 3D point containment test for every AoE shape.
## Returns true when `point` lies on or inside the volume described by `spec`.
static func contains_point(spec: Dictionary, point: Vector3) -> bool:
	if spec.is_empty():
		return false
	if not (is_finite(point.x) and is_finite(point.y) and is_finite(point.z)):
		return false
	var shape := int(spec.get("shape", -1))
	var origin: Vector3 = spec.get("origin", Vector3.ZERO)
	var radius := float(spec.get("radius", 0.0))
	if radius < MIN_RADIUS_M or not is_finite(radius):
		return false

	match shape:
		Shape.SPHERE:
			return point.distance_squared_to(origin) <= (radius + 1e-4) * (radius + 1e-4)
		Shape.CYLINDER:
			var dx := point.x - origin.x
			var dz := point.z - origin.z
			if dx * dx + dz * dz > (radius + 1e-4) * (radius + 1e-4):
				return false
			var cyl_h := float(spec.get("height", DEFAULT_CYLINDER_HEIGHT_M))
			var dy := point.y - origin.y
			return dy >= -1.0 and dy <= cyl_h + 1e-4
		Shape.CONE:
			return _contains_cone(spec, origin, radius, point)
		Shape.CUBE:
			return _contains_cube(spec, origin, radius, point)
		Shape.RAY:
			return _contains_ray(spec, origin, radius, point)
	return false


static func _contains_cone(
	spec: Dictionary, origin: Vector3, length: float, point: Vector3
) -> bool:
	var yaw := float(spec.get("yaw", 0.0))
	var angle_deg := clampf(
		float(spec.get("angle_deg", DEFAULT_CONE_ANGLE_DEG)), MIN_CONE_ANGLE_DEG, MAX_CONE_ANGLE_DEG
	)
	var d := point - origin
	if d.length_squared() <= 1e-6:
		return true
	var fwd := forward_xz(yaw)
	var rgt := right_xz(yaw)
	var along := d.x * fwd.x + d.z * fwd.z
	if along < -1e-4 or along > length + 1e-4:
		return false
	var lateral := d.x * rgt.x + d.z * rgt.z
	var half_rad := deg_to_rad(angle_deg) * 0.5
	var max_r := maxf(0.0, along) * tan(half_rad) + 1e-4
	return (lateral * lateral + d.y * d.y) <= max_r * max_r


static func _contains_cube(spec: Dictionary, origin: Vector3, side: float, point: Vector3) -> bool:
	var yaw := float(spec.get("yaw", 0.0))
	var anchored_edge := bool(spec.get("anchored_edge", true))
	var d := point - origin
	var fwd := forward_xz(yaw)
	var rgt := right_xz(yaw)
	var along := d.x * fwd.x + d.z * fwd.z
	var lateral := d.x * rgt.x + d.z * rgt.z
	var half := side * 0.5
	if d.y < -1e-4 or d.y > side + 1e-4:
		return false
	if absf(lateral) > half + 1e-4:
		return false
	if anchored_edge:
		return along >= -1e-4 and along <= side + 1e-4
	return absf(along) <= half + 1e-4


static func _contains_ray(spec: Dictionary, origin: Vector3, length: float, point: Vector3) -> bool:
	var yaw := float(spec.get("yaw", 0.0))
	var width := clampf(float(spec.get("width", DEFAULT_RAY_WIDTH_M)), MIN_WIDTH_M, MAX_WIDTH_M)
	var height := clampf(
		float(spec.get("height", DEFAULT_RAY_HEIGHT_M)), MIN_HEIGHT_M, MAX_HEIGHT_M
	)
	var d := point - origin
	var fwd := forward_xz(yaw)
	var rgt := right_xz(yaw)
	var along := d.x * fwd.x + d.z * fwd.z
	var lateral := d.x * rgt.x + d.z * rgt.z
	return (
		along >= -1e-4
		and along <= length + 1e-4
		and absf(lateral) <= width * 0.5 + 1e-4
		and d.y >= -1e-4
		and d.y <= height + 1e-4
	)


## Returns the world-space label anchor point for `spec`.
static func label_anchor(spec: Dictionary) -> Vector3:
	var shape := int(spec.get("shape", Shape.SPHERE))
	var origin: Vector3 = spec.get("origin", Vector3.ZERO)
	var radius := float(spec.get("radius", 0.0))
	var yaw := float(spec.get("yaw", 0.0))
	var fwd := forward_xz(yaw)
	match shape:
		Shape.CONE, Shape.RAY:
			return origin + fwd * radius
		Shape.CUBE:
			if bool(spec.get("anchored_edge", true)):
				return origin + fwd * radius
			return origin + Vector3.RIGHT * (radius * 0.5)
		_:
			return origin + Vector3.RIGHT * radius


## Formats a human-readable dimension readout for `spec` using map scale settings.
static func format_readout(
	spec: Dictionary,
	grid_cell_size: float,
	display_unit_per_cell: float,
	display_unit: String,
	custom_label: String = ""
) -> String:
	var shape := int(spec.get("shape", Shape.SPHERE))
	var radius := float(spec.get("radius", 0.0))
	var dist := ScaleUtils.format_distance(
		radius, grid_cell_size, display_unit_per_cell, display_unit
	)
	var desc := dist
	match shape:
		Shape.CONE:
			var ang := roundi(float(spec.get("angle_deg", DEFAULT_CONE_ANGLE_DEG)))
			desc = "%s cone (%d°)" % [dist, ang]
		Shape.CUBE:
			desc = "%s cube" % dist
		Shape.RAY:
			var w := ScaleUtils.format_distance(
				float(spec.get("width", DEFAULT_RAY_WIDTH_M)),
				grid_cell_size,
				display_unit_per_cell,
				display_unit
			)
			desc = "%s × %s ray" % [dist, w]
		Shape.SPHERE:
			desc = "%s sphere" % dist
		Shape.CYLINDER:
			desc = "%s cylinder" % dist
	var clean_label := custom_label.strip_edges()
	return "%s · %s" % [clean_label, desc] if clean_label != "" else desc


## Returns the `ThemeColors` token for a canonical tint id (defaults to `ThemeColors.SUNFLOWER`).
static func tint_color(tint_id: String) -> Color:
	match tint_id:
		"ember":
			return ThemeColors.EMBER
		"crimson":
			return ThemeColors.REFUSAL_RED
		"mint":
			return ThemeColors.MINT
		"lake":
			return ThemeColors.LAKE_LIGHT
		"ochre":
			return ThemeColors.OCHRE_LIGHT
		_:
			return ThemeColors.SUNFLOWER


## Returns `base` with its alpha set to `alpha` without using a `Color(...)` literal.
static func with_alpha(base: Color, alpha: float) -> Color:
	var out := base
	out.a = clampf(alpha, 0.0, 1.0)
	return out


## Sanitizes an arbitrary tint id against `ALLOWED_TINTS`.
static func sanitize_tint(tint_id: Variant) -> String:
	if tint_id is String and ALLOWED_TINTS.has(tint_id as String):
		return tint_id as String
	return DEFAULT_TINT


## Returns the next preset value after `current` in `presets`, stepping by `dir` (+1 or -1).
static func step_preset(presets: Array[float], current: float, dir: int) -> float:
	if presets.is_empty():
		return current
	var best_idx := 0
	var best_diff := INF
	for i in presets.size():
		var diff := absf(presets[i] - current)
		if diff < best_diff:
			best_diff = diff
			best_idx = i
	var next_idx := posmod(best_idx + (1 if dir >= 0 else -1), presets.size())
	return presets[next_idx]
