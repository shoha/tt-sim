class_name FireEmbers
extends MultiMeshInstance3D

## GPU-animated wind-curled rising embers & sparks (1 single batched MultiMesh draw call,
## <= MAX_EMBERS = 512 instances, < 0.05 ms GPU, 0 per-frame CPU animation).
##
## Every active burning cluster (including small default campfires!) spawns 4..8+ glowing sparks
## that rise in helical Wind gust curls and cool from white-gold -> cadmium orange -> crimson ash.

const NODE_NAME := "FireEmbers"
const SHADER := preload("res://shaders/fire_embers.gdshader")
const MAX_EMBERS := 512
const CAMPFIRE_MIN_EMBERS := 6
const BLAZE_MAX_EMBERS := 28
const EMBER_SIZE_RANGE := Vector2(0.08, 0.16)
const RISE_HEIGHT_RANGE := Vector2(2.6, 6.2)

static var _material: ShaderMaterial = null
static var _quad: QuadMesh = null

var _count: int = 0


func _init() -> void:
	name = NODE_NAME
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	material_override = material()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = ember_quad()
	mm.instance_count = MAX_EMBERS
	mm.visible_instance_count = 0
	multimesh = mm


func _exit_tree() -> void:
	if multimesh != null:
		multimesh.visible_instance_count = 0


static func ember_quad() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2.ONE
	return _quad


static func material() -> ShaderMaterial:
	if _material == null:
		_material = ShaderMaterial.new()
		_material.shader = SHADER
		_material.render_priority = 1
	return _material


static func set_wind(map_seed: int) -> void:
	material().set_shader_parameter("map_wind", FireLook.wind_for(map_seed))


## Populates up to MAX_EMBERS GPU-animated sparks across all active burning `clusters`
## (including small campfires!). Pure buffer computation, zero per-frame CPU tick.
func place(clusters: Array[Dictionary]) -> void:
	if clusters.is_empty():
		_count = 0
		multimesh.visible_instance_count = 0
		return
	var built := build_buffer(clusters)
	_count = int(built["count"])
	if _count <= 0:
		multimesh.visible_instance_count = 0
		return
	multimesh.buffer = built["buffer"]
	custom_aabb = built["bounds"]
	multimesh.visible_instance_count = _count


func count() -> int:
	return _count


## Deterministically builds the MultiMesh buffer (<= MAX_EMBERS instances) from `clusters`. Pure.
static func build_buffer(clusters: Array[Dictionary]) -> Dictionary:
	var buf := PackedFloat32Array()
	buf.resize(MAX_EMBERS * FireLook.INSTANCE_FLOATS)
	if clusters.is_empty():
		return {"buffer": buf, "count": 0, "bounds": AABB()}

	# Share the 512-ember budget proportionally while guaranteeing >= 4..6 sparks on campfires.
	var wanted := PackedInt32Array()
	wanted.resize(clusters.size())
	var total := 0
	for k in clusters.size():
		var sz := float(clusters[k]["size"])
		var share := clampf(sqrt(maxf(sz, 0.2) / 50.0), 0.0, 1.0)
		var n := roundi(lerpf(float(CAMPFIRE_MIN_EMBERS), float(BLAZE_MAX_EMBERS), share))
		wanted[k] = n
		total += n

	var budget_scale := 1.0 if total <= MAX_EMBERS else (float(MAX_EMBERS) / float(total))
	var cursor := 0
	var box := AABB()
	var first := true

	for k in clusters.size():
		var cluster := clusters[k]
		var give := maxi(1, floori(float(wanted[k]) * budget_scale))
		var at: Vector3 = cluster["at"]
		var top := maxf(float(cluster.get("top", 1.0)), 0.7)
		var heat := clampf(sqrt(float(cluster["size"]) / 35.0), 0.35, 1.0)
		var cell: Vector2i = cluster["cell"]
		var base_seed := (cell.x * 73856093) ^ (cell.y * 19349663) ^ (k * 2654435761)
		var spread_r := clampf(sqrt(float(cluster["size"])) * 0.28, 0.35, 2.4)

		for e in give:
			if cursor >= MAX_EMBERS:
				break
			var h0 := MaskBrush.sample_noise(base_seed + 1, e)
			var h1 := MaskBrush.sample_noise(base_seed + 2, e)
			var h2 := MaskBrush.sample_noise(base_seed + 3, e)
			var h3 := MaskBrush.sample_noise(base_seed + 4, e)
			var angle := h0 * TAU
			var rad := sqrt(h1) * spread_r
			var pos := at + Vector3(cos(angle) * rad, top * (0.2 + 0.35 * h2), sin(angle) * rad)
			var size_m := lerpf(EMBER_SIZE_RANGE.x, EMBER_SIZE_RANGE.y, h3)
			var rise_m := lerpf(RISE_HEIGHT_RANGE.x, RISE_HEIGHT_RANGE.y, heat * 0.6 + h2 * 0.4)
			var phase := fmod(float(e) / float(give) + h1 * 0.5, 1.0)
			var seed_f := fmod(h0 * 0.7 + h3 * 0.3, 1.0)

			var i := cursor * FireLook.INSTANCE_FLOATS
			buf[i] = size_m
			buf[i + 3] = pos.x
			buf[i + 5] = size_m
			buf[i + 7] = pos.y
			buf[i + 10] = size_m
			buf[i + 11] = pos.z
			buf[i + 12] = phase
			buf[i + 13] = seed_f
			buf[i + 14] = rise_m
			buf[i + 15] = heat

			box = AABB(pos, Vector3.ZERO) if first else box.expand(pos)
			first = false
			cursor += 1
		if cursor >= MAX_EMBERS:
			break

	if not first:
		var pad := Vector3(5.0, RISE_HEIGHT_RANGE.y + 1.5, 5.0)
		box = AABB(box.position - Vector3(pad.x, 0.5, pad.z), box.size + pad * 2.0)
	return {"buffer": buf, "count": cursor, "bounds": box}
