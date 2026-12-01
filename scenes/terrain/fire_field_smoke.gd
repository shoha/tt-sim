class_name FireFieldSmoke
extends MultiMeshInstance3D

## The persistent fire's smoke (FireField; design section 4 "Smoke"): one tall leaning plume over
## each of up to FireClusters.MAX_SMOKE of the largest blaze clusters (FireClusters.smoke). Each
## column is one quad (PER_SITE instance) standing on its source and turning about the world's up
## axis to face the camera, drawn by shaders/fire_smoke_book.gdshader from the smoke book
## (FireSmokeBook, assets/fire/fire_smoke_book.res): a closed loop of held frames of the whole
## column's silhouette per seed, baked once offline from the plume the game used to work out per
## pixel (round 6 of the reference fit; git history holds that shader, fire_field_smoke.gdshader,
## and the structures earlier rounds tried). The draw cross-fades the loop's frames on the
## column's own clock (a lobe climbs in about LIFE_S), from the flame tips to about four flame
## heights, leaning down the global wind (further in a storm and as each gust front passes; down
## the map's own wind with the motion scale at 0, wind.md phase f), and tones them live by the sun
## and the night.
##
## A column's size is its cluster's: the unit (column_unit) is the cluster's tallest flame,
## scaled down for a smaller cluster, so the biggest fire is the biggest smoker. place() writes
## one instance buffer when the blocks re-plan (instance_buffer, pure); nothing runs per frame,
## and the shared material carries the map's wind (set_wind). Smoke is a look only: every peer
## runs its own clock; where it rises is the plan's.
##
## The smoke book loads with the flames' (FireLook.request_book, poll_book and release_book call
## this class's): a threaded load with the first fire, bound on the main thread when it lands,
## let go when the last FireField leaves the tree. Until it is bound `frames` is 0 and the
## columns draw nothing; a missing book or a Git LFS pointer pushes one error.
##
## Looks (card look-smoke, options for the owner behind one debug setting, `look`, read from the
## project setting LOOK_SETTING and switched live by set_look; TODAY stays the default until the
## owner picks): TODAY is the column above. CAREFUL keeps it and re-tunes it: neighbouring
## clusters fold into one column (PLACE "merge"), at most four, born inside the cluster's
## tallest blaze flame (its "peak") rather than over the hot spot's centroid, with an opaque
## narrow foot, rows of lobes of uneven size, and lobed fire-lit undersides at night (TUNE). PALL
## (shaders/fire_smoke_pall.gdshader) hangs one painted cloud bank over each fire, fed by a column
## out of its tallest flame and drifting off down the wind; a fire folded into a bank from more
## than "feed_apart" away sends its own feeder column up into the bank's belly.

enum Look { TODAY, CAREFUL, PALL }

const NODE_NAME := "FireSmoke"
const SHADER := preload("res://shaders/fire_smoke_book.gdshader")
const PALL_SHADER := preload("res://shaders/fire_smoke_pall.gdshader")
## The project setting a run reads its look from (an int of Look; absent: TODAY).
const LOOK_SETTING := "tt_sim/debug/fire_smoke_look"
## Each look's placement: clusters within `merge` metres of a larger one fold into it (0: none),
## at most `most` sites, the source `born` of the tallest flame up (over the cluster's "peak", its
## tallest blaze flame, when `peak`, else over its centroid), the unit swelling up to `grow` times
## with a merged site's size, `life` the seconds a lobe takes, and a folded fire `feed_apart` metres
## from the site and its other feeders sends a feeder of its own (0: none; FEEDS_MOST a site).
const PLACE := {
	Look.TODAY:
	{
		"merge": 0.0,
		"most": 8,
		"born": BORN_AT,
		"grow": 1.0,
		"life": LIFE_S,
		"peak": false,
		"feed_apart": 0.0,
	},
	Look.CAREFUL:
	{
		"merge": 8.0,
		"most": 4,
		"born": 0.45,
		"grow": 1.3,
		"life": 11.0,
		"peak": true,
		"feed_apart": 0.0,
	},
	Look.PALL:
	{
		"merge": 30.0,
		"most": 2,
		"born": 0.45,
		"grow": 1.1,
		"life": 12.0,
		"peak": true,
		"feed_apart": 8.0,
	},
}
const FEEDS_MOST := 2
## Each look's shader parameters (TODAY's are the book shader's own defaults, set back when a run
## returns to it).
const TUNE := {
	Look.TODAY:
	{
		"rise": RISE,
		"lean": LEAN,
		"width": WIDTH,
		"day_lit": Vector3(0.4, 0.35, 0.43),
		"day_shade": Vector3(0.16, 0.18, 0.27),
		"day_foot": Vector3(0.3, 0.16, 0.08),
		"rose_lit_night": Vector3(0.4, 0.1, 0.08),
		"crown_lit_night": Vector3(0.05, 0.062, 0.09),
		"crown_shade_night": Vector3(0.036, 0.042, 0.062),
		"opacity": Vector2(0.92, 0.8),
		"edge_soft": 0.5,
		"to_dense": Vector2(0.05, 1.3),
		"lean_screen": 0.6,
		"foot_opacity": 0.06,
		"foot_pinch": 1.0,
		"vary": 0.0,
		"night_lobes": 0.0,
	},
	Look.CAREFUL:
	{
		"rise": 3.4,
		"lean": 0.55,
		"width": Vector2(0.3, 0.64),
		"day_lit": Vector3(0.86, 0.81, 0.76),
		"day_shade": Vector3(0.44, 0.47, 0.62),
		"day_foot": Vector3(0.36, 0.18, 0.06),
		"rose_lit_night": Vector3(0.8, 0.26, 0.12),
		"crown_lit_night": Vector3(0.2, 0.22, 0.36),
		"crown_shade_night": Vector3(0.1, 0.1, 0.18),
		"opacity": Vector2(0.97, 0.98),
		"edge_soft": 0.3,
		"to_dense": Vector2(-0.25, 0.45),
		"lean_screen": 0.2,
		"foot_opacity": 0.9,
		"foot_pinch": 1.45,
		"vary": 0.13,
		"night_lobes": 1.0,
		"night_under": Vector3(0.46, 0.16, 0.02),
		"night_top": Vector3(0.2, 0.17, 0.32),
		"night_top_shade": Vector3(0.1, 0.09, 0.18),
	},
	Look.PALL:
	{
		"lean": 0.45,
		"lobes": 5,
		"feed": 1.6,
		"feed_width": Vector2(0.14, 0.3),
		"rise": 0.5,
		"run": 2.4,
		"rise_ease": 0.6,
		"drift_ease": 1.0,
		"radius": Vector2(0.36, 0.7),
		"sway": 0.25,
		"hold_fps": 10.0,
		"opacity": Vector2(0.95, 0.97),
		"belly": 0.35,
		"blend": 0.3,
		"edge": 0.18,
	},
}
## Instances a column (the whole column is one quad since round 4: rounds 1-3's separate billow
## quads read as crowns, a haze, then a chain of discs) and the column's clock: a lobe climbs it
## in about LIFE_S seconds (each column's own within LIFE_VARY of it).
const PER_SITE := 1
const LIFE_S := 10.0
const LIFE_VARY := 0.1
## The column, in its unit: its source BORN_AT up (among the tips of the tallest flames), RISE
## tall above it and leaning LEAN of that down the wind at the top, WIDTH its half width at the
## source and the crown (the shader's uniforms are set from these): a plume about twice as tall
## as wide, rising over the trees.
const BORN_AT := 0.95
const RISE := 3.4
const LEAN := 0.45
const WIDTH := Vector2(0.3, 0.64)
## The unit is the cluster's tallest flame times UNIT_SMALL over the smallest clusters, rising
## to 1 at FULL_SIZE square metres of flame (FireClusters' size).
const UNIT_SMALL := 0.75
const FULL_SIZE := 60.0

## The look in force (Look; a debug setting, see the header).
static var look: int = int(ProjectSettings.get_setting(LOOK_SETTING, Look.TODAY))
static var _material: ShaderMaterial = null
## The smoke book's state (FireLook.Book) and its texture once bound.
static var _book := FireLook.Book.NONE
static var _book_texture: Texture2DArray = null
## The bound book's shader parameters (seeds, domain, frames), bound again on a look switch.
static var _book_bind := {}
static var _lean_dir := Vector2(1.0, 0.0)

var _sites: Array[Dictionary] = []


func _init() -> void:
	name = NODE_NAME
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	material_override = material()
	var billows := MultiMesh.new()
	billows.transform_format = MultiMesh.TRANSFORM_3D
	billows.use_custom_data = true
	billows.mesh = FireLook.mesh()
	billows.instance_count = capacity()
	billows.visible_instance_count = 0
	multimesh = billows


## The smoke's material (shared): the column's shape from this class's constants, drawn
## before the flames.
static func material() -> ShaderMaterial:
	if _material == null:
		_material = ShaderMaterial.new()
		_material.render_priority = -1
		_bind_look(_material)
	return _material


## Sets the map's wind (FireLook.wind_for of `map_seed`) on the shared material: the columns
## lean down it.
static func set_wind(map_seed: int) -> void:
	_lean_dir = FireLook.wind_for(map_seed).normalized()
	material().set_shader_parameter("lean_dir", _lean_dir)


## Puts look `value` (Look) in force: the shared material's shader and parameters, and every
## smoke node in the tree placed again over its clusters (a debug setting; card look-smoke).
static func set_look(value: int) -> void:
	look = clampi(value, Look.TODAY, Look.PALL)
	_bind_look(material())
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return
	for node in tree.root.find_children(NODE_NAME, "MultiMeshInstance3D", true, false):
		var smoke := node as FireFieldSmoke
		if smoke != null:
			smoke.place(smoke.sites())


## Whether `value` (Look) draws the pall's banks and feeders rather than the book's columns.
static func banked(value: int) -> bool:
	return value == Look.PALL


static func _bind_look(mat: ShaderMaterial) -> void:
	var shader: Shader = PALL_SHADER if banked(look) else SHADER
	if mat.shader != shader:
		mat.shader = shader
	var tune: Dictionary = TUNE[look]
	for key: String in tune:
		mat.set_shader_parameter(key, tune[key])
	mat.set_shader_parameter("lean_dir", _lean_dir)
	if _book == FireLook.Book.READY:
		mat.set_shader_parameter("smoke_book", _book_texture)
		for key: String in _book_bind:
			mat.set_shader_parameter(key, _book_bind[key])


## Starts loading the smoke book on a thread (once; FireLook.request_book asks with the flames'
## book). A missing book or a Git LFS pointer pushes one error and the smoke stays invisible.
static func request_book(path: String = FireSmokeBook.PATH) -> void:
	material()
	if _book != FireLook.Book.NONE:
		return
	if not ResourceLoader.exists(path) or FireBook.is_lfs_pointer(path):
		_fail()
		return
	if ResourceLoader.load_threaded_request(path, "", false) != OK:
		_fail()
		return
	_book = FireLook.Book.LOADING


## Binds the smoke book once its load has landed (FireLook.poll_book); true once bound.
static func poll_book(path: String = FireSmokeBook.PATH) -> bool:
	if _book != FireLook.Book.LOADING:
		return _book == FireLook.Book.READY
	var status := ResourceLoader.load_threaded_get_status(path)
	if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		return false
	_land_book(path, status == ResourceLoader.THREAD_LOAD_LOADED)
	return _book == FireLook.Book.READY


## Waits for the smoke book's load and binds it (tests and probes; the game polls).
static func finish_book(path: String = FireSmokeBook.PATH) -> bool:
	if _book == FireLook.Book.LOADING:
		_land_book(path, true)
	return _book == FireLook.Book.READY


## The smoke book's state (FireLook.Book).
static func book_state() -> FireLook.Book:
	return _book


## The bound smoke book's texture (null until it lands).
static func book_texture() -> Texture2DArray:
	return _book_texture


## Lets go of the smoke book (FireLook.release_book, when the last FireField leaves the tree):
## the sampler nulled, `frames` 0 so nothing draws, and the texture freed. A load still in flight
## is waited for and dropped.
static func release_book(path: String = FireSmokeBook.PATH) -> void:
	if _book == FireLook.Book.LOADING:
		ResourceLoader.load_threaded_get(path)
	_book = FireLook.Book.NONE
	_book_texture = null
	_book_bind = {}
	if _material != null:
		_material.set_shader_parameter("smoke_book", null)
		_material.set_shader_parameter("frames", 0)


static func _land_book(path: String, loaded: bool) -> void:
	var book := ResourceLoader.load_threaded_get(path) as FireSmokeBook if loaded else null
	if book == null or book.problem() != "":
		_fail()
		return
	var texture := book.create_texture()
	if texture == null:
		_fail()
		return
	var mat := material()
	mat.set_shader_parameter("smoke_book", texture)
	mat.set_shader_parameter("seeds", book.seeds)
	mat.set_shader_parameter("domain", book.domain)
	mat.set_shader_parameter("frames", book.frames)
	_book_texture = texture
	_book_bind = {"seeds": book.seeds, "domain": book.domain, "frames": book.frames}
	_book = FireLook.Book.READY


static func _fail() -> void:
	_book = FireLook.Book.FAILED
	push_error("fire smoke book missing, malformed or an LFS pointer: run git lfs pull")


## Billows the pool holds: every site's column.
static func capacity() -> int:
	return FireClusters.MAX_SMOKE * PER_SITE


## Raises columns over `clusters` (FireClusters.smoke; document metres, this node's frame).
func place(clusters: Array[Dictionary]) -> void:
	_sites = clusters.duplicate()
	var shown := instances(_sites).size()
	multimesh.visible_instance_count = 0
	if shown > 0:
		multimesh.buffer = instance_buffer(_sites)
		custom_aabb = bounds(_sites)
	multimesh.visible_instance_count = shown


## Sites smoking.
func site_count() -> int:
	return _sites.size()


## The clusters smoking (FireClusters.smoke's records), largest first.
func sites() -> Array[Dictionary]:
	return _sites


## Instances drawn (each column's PER_SITE, and a pall's feeders).
func live_count() -> int:
	return instances(_sites).size()


## The sites the look in force raises smoke over, from `clusters` (largest first): each cluster
## within the look's PLACE "merge" metres (level) of a larger site folds into it (its size and
## blaze added, its top the taller, its place and peak the larger's, the hottest spot; one more
## than "feed_apart" from the site and its other feeders joins its "feeds", FEEDS_MOST at most),
## then the first "most" of them. TODAY's are the first MAX_SMOKE clusters as they are. Pure for a
## given look.
static func sites_for(clusters: Array[Dictionary]) -> Array[Dictionary]:
	var place_of: Dictionary = PLACE[look]
	var reach := float(place_of["merge"])
	var apart := float(place_of["feed_apart"])
	var most := mini(int(place_of["most"]), FireClusters.MAX_SMOKE)
	if reach <= 0.0:
		return clusters.slice(0, most)
	var out: Array[Dictionary] = []
	for cluster in clusters:
		var at: Vector3 = cluster["at"]
		var into := -1
		for k in out.size():
			var host: Vector3 = out[k]["at"]
			if Vector2(host.x - at.x, host.z - at.z).length() <= reach:
				into = k
				break
		if into < 0:
			out.append(cluster.duplicate())
			continue
		var site := out[into]
		site["size"] = float(site["size"]) + float(cluster["size"])
		site["blaze"] = float(site.get("blaze", 0.0)) + float(cluster.get("blaze", 0.0))
		site["top"] = maxf(float(site["top"]), float(cluster["top"]))
		var feeds: Array = site.get("feeds", [])
		if feeds.size() < FEEDS_MOST and _apart(cluster, [site] + feeds, apart):
			feeds.append(cluster)
			site["feeds"] = feeds
	return out.slice(0, most)


## Whether `cluster` stands more than `apart` metres (level; 0: never) from every one of `others`.
static func _apart(cluster: Dictionary, others: Array, apart: float) -> bool:
	if apart <= 0.0:
		return false
	var at: Vector3 = cluster["at"]
	for other: Dictionary in others:
		var there: Vector3 = other["at"]
		if Vector2(there.x - at.x, there.z - at.z).length() <= apart:
			return false
	return true


## A column's unit (metres) over `cluster`: its tallest flame, less over a small cluster, and in
## a look that merges (PLACE "grow" over 1) more over a merged site larger than FULL_SIZE. Pure
## for a given look.
static func column_unit(cluster: Dictionary) -> float:
	var size := float(cluster["size"])
	var share := clampf(size / FULL_SIZE, 0.0, 1.0)
	var grow := clampf(sqrt(size / FULL_SIZE), 1.0, float(PLACE[look]["grow"]))
	return float(cluster["top"]) * lerpf(UNIT_SMALL, 1.0, share) * grow


## Where a column stands over `cluster` (its source; this node's frame): the look's PLACE "born"
## of the tallest flame up (TODAY's BORN_AT) over the cluster's centroid, or in a look that
## places on the "peak", that share of the tallest blaze flame's height up inside it. Pure for a
## given look.
static func source(cluster: Dictionary) -> Vector3:
	var place_of: Dictionary = PLACE[look]
	var born := float(place_of["born"])
	if bool(place_of["peak"]) and cluster.has("peak"):
		var peak: Vector3 = cluster["peak"]
		return peak + Vector3(0.0, float(cluster.get("peak_top", cluster["top"])) * born, 0.0)
	var at: Vector3 = cluster["at"]
	return at + Vector3(0.0, float(cluster["top"]) * born, 0.0)


## A column's height above its source and its width at the crown (metres), without the lean.
## Pure.
static func column_extent(cluster: Dictionary) -> Vector2:
	var unit := column_unit(cluster)
	return Vector2(unit * RISE, unit * WIDTH.y * 2.0)


## The instances the look in force draws over `clusters`, at most capacity(): one per site (a
## column, or a pall's bank and its own feeder; kind 1), then a pall's feeders from the fires
## folded into its banks (kind 2; after every bank, so a full pool drops feeders first). Each
## {"at": the source, "unit", "life": the seconds a lobe takes, "kind", "to": a feeder's offset
## from its source to its bank's belly (metres; zero for a bank)}. Pure for a given look.
static func instances(clusters: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var sites := sites_for(clusters)
	var life_s := float(PLACE[look]["life"])
	for site in sites.size():
		var life := life_s * (1.0 + LIFE_VARY * (fmod(site * 0.618034 + 0.31, 1.0) * 2.0 - 1.0))
		var unit := column_unit(sites[site])
		out.append(
			{"at": source(sites[site]), "unit": unit, "life": life, "kind": 1, "to": Vector3.ZERO}
		)
	var tune: Dictionary = TUNE[look]
	for site in sites.size():
		var bank := out[site]
		var feed_m := float(tune.get("feed", 0.0)) * float(bank["unit"])
		var belly: Vector3 = bank["at"] + Vector3(0.0, feed_m, 0.0)
		for feed: Dictionary in sites[site].get("feeds", []):
			var at := source(feed)
			out.append(
				{
					"at": at,
					"unit": column_unit(feed),
					"life": bank["life"],
					"kind": 2,
					"to": belly - at,
				}
			)
	return out.slice(0, capacity())


## The MultiMesh buffer (capacity() instances of FireLook.INSTANCE_FLOATS) for instances(): a
## uniform scale of the unit at the source (a feeder's offset to its bank's belly in the basis's
## otherwise empty column 1 x and z and column 2 y), with (phase, seed, life, kind) as custom
## data; the rest stay zero. Pure.
static func instance_buffer(clusters: Array[Dictionary]) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(capacity() * FireLook.INSTANCE_FLOATS)
	var records := instances(clusters)
	for n in records.size():
		var record := records[n]
		var unit := float(record["unit"])
		var at: Vector3 = record["at"]
		var to: Vector3 = record["to"]
		var i := n * FireLook.INSTANCE_FLOATS
		# Row-major 3x4: (basis x, y, z, origin) per row.
		out[i] = unit
		out[i + 1] = to.x
		out[i + 3] = at.x
		out[i + 5] = unit
		out[i + 6] = to.y
		out[i + 7] = at.y
		out[i + 9] = to.z
		out[i + 10] = unit
		out[i + 11] = at.z
		out[i + 12] = fmod(n * 0.381966 + 1.0, 1.0)
		out[i + 13] = fmod(n * 0.618034 + 0.13, 1.0)
		out[i + 14] = float(record["life"])
		out[i + 15] = float(record["kind"])
	return out


## The bounds of the instances over `clusters`: every source (and a feeder's bank belly), with
## room for the look's reach (_look_extent) in the largest unit. For the book that is its frame
## (FireSmokeBook.DOMAIN: its half width either side of the leaning centre line, its foot below
## the source and its top above) and the most the wind leans the top (LEAN x RISE, or the global
## wind's most, WindDrift.SMOKE_LEAN_MAX x RISE, whichever way the camera looks). Pure.
static func bounds(clusters: Array[Dictionary]) -> AABB:
	var box := AABB()
	var reach := 0.0
	var records := instances(clusters)
	for n in records.size():
		var at: Vector3 = records[n]["at"]
		box = AABB(at, Vector3.ZERO) if n == 0 else box.expand(at)
		box = box.expand(at + (records[n]["to"] as Vector3))
		reach = maxf(reach, float(records[n]["unit"]))
	var extent := _look_extent()
	var room := Vector3(reach * extent.x, -reach * extent.y, reach * extent.x)
	var top := Vector3(0.0, reach * extent.z, 0.0)
	return AABB(box.position - room, box.size + room * 2.0 + top)


## The look's reach from a source in units: (to either side, the foot below it, the top above).
## The book's: its frame (FireSmokeBook.DOMAIN) and the widest lean of its top (LEAN or the global
## wind's WindDrift.SMOKE_LEAN_MAX, x RISE). The pall's: the feeder's bend and the bank's run at
## the widest lean, the sway and the largest lobe padded as the shader pads its quad (1.4, and
## 1.4 for the seed's size).
static func _look_extent() -> Vector3:
	if not banked(look):
		var side := maxf(LEAN, WindDrift.SMOKE_LEAN_MAX) * RISE + FireSmokeBook.DOMAIN.x
		return Vector3(side, FireSmokeBook.DOMAIN.y, FireSmokeBook.DOMAIN.z)
	var tune: Dictionary = TUNE[look]
	var feed := float(tune["feed"])
	var big := (tune["radius"] as Vector2).y * 1.4 * 1.4
	var lean_most := WindDrift.SMOKE_LEAN_MAX
	var drift := float(tune["run"]) * (0.6 + lean_most) + feed * 0.3 * lean_most
	var side := drift + big * (1.35 + float(tune["sway"]))
	return Vector3(side, -big, feed + float(tune["rise"]) + big * 1.35)
