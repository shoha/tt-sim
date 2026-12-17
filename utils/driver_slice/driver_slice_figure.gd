class_name DriverSliceFigure
extends Node3D

## A token figure rebuilt from a recipe on the driver (the driver-slice vertical slice;
## docs/research/2026-12-12-character-design/DESIGN.md). Everything a peer needs is the recipe
## plus DriverSliceData:
##   {"families": {"Storybook": 0.5, "Hulking": 0.5}, "dials": {"head": 1.1},
##    "outfit": "viking", "colors": {"skin": 1, "primary": 2, ...}}
## Steps (each timed into `timings`, milliseconds):
## 1. shape: the families' proportion field on the driver (DriverSliceShape);
## 2. body: the visible body, one Loop step of the driver as a fixed linear operator, with the
##    triangles under garments and accents removed (covers);
## 3. garments: each bound vertex at its driver triangle's barycentric point plus its offset in
##    the triangle's frame (on the test base: its own surface's triangle, weights blended from
##    its corners); accents carried by their bone's map;
## 4. mesh: one skinned surface (every part, one draw), drawn with the shipped avatar figure
##    shader; colors are palette slots (AvatarPalette, the kit's color sets) picked by UV.x;
## 5. clips: retargeted and baked with the correction layer (DriverSliceClips).
## The skeleton's bones rest with an identity basis at the figure's own joint heads, so the
## skin's bind poses are plain translations and an animation key is a world delta.

## Double-sided: cloth is one sheet, and where it stands off what is under it (a belt over a
## flaring skirt, a cuff, a hem seen from below) its inside shows; culled, a belt seen from above
## ended in horns past the body's outline (2026-12-16). The skin's back faces face into the body.
const FIGURE_SHADER := preload("res://shaders/avatar_figure_double_sided.gdshader")
const KIT_JSON := "res://assets/avatar_kit/kit.json"
const CLIPS := ["battlewait01", "damage01", "down01_start", "down01", "walk01"]
## Limb push (2026-12-17): a garment hung from the shoulders (the index's `hang`: a cloak over
## the arms) follows the upper spine, not the arms it covers, and is pushed out of a capsule round
## each limb every frame (the figure shader's limb push), so an arm moves under it rather than
## lifting it like a wing. A capsule runs from the limb bone's head to LIMB_PUSH's end bone; its
## radius is the median distance of the limb's own skin from that line at rest plus LIMB_PUSH_GAP,
## which keeps the chord between two pushed cloth vertices (the converter's 4.5 cm edges) clear
## of the limb too. Off unless the figure wears such a garment. A skirt's drape (the index's
## `push`: the vertices garment_convert._draped weighted to both legs) is pushed the same way, so a
## thigh or foot moving out under the hem lifts it rather than coming through.
const LIMB_PUSH := [
	["upperarm_l", "lowerarm_l"], ["lowerarm_l", "hand_l"], ["hand_l", "middle_03_l"],
	["upperarm_r", "lowerarm_r"], ["lowerarm_r", "hand_r"], ["hand_r", "middle_03_r"],
	["thigh_l", "calf_l"], ["calf_l", "foot_l"], ["thigh_r", "calf_r"], ["calf_r", "foot_r"],
	["foot_l", "ball_l"], ["foot_r", "ball_r"],
]
const LIMB_PUSH_GAP := 0.025
## The limb's skin distance a capsule's radius starts from: this share of the skin lies nearer.
const LIMB_PUSH_PERCENTILE := 0.85
## Rings kept drawn past what the rest pose measures as enclosed (_enclosed, _uncovered). A pose
## lifts a hem off the inner garment it covered at rest, and hidden faces there left holes to the
## ground (back faces are culled): one ring of garment closes them. Skin keeps two: past a hem or a
## wide sleeve the QA's views reach skin the converter's fewer views found enclosed (robe holes
## summed over the poses, scripted base: 1301 cm2 with none, 81 with one ring, 16 with two; the
## edited base file 2109, 117, 11; pokes and show-through unchanged or fewer). Two, as a ring is
## one face wide and narrows on a denser base. (Rejected 2026-12-13 on pokes that rose, 31 -> 53:
## the QA then counted vertices and misread points beside an inner garment's rim.)
const ENCLOSED_KEEP_RINGS_SKIN := 2
## With the skin pulled in (SKIN_PULL) one more: an arm pulled thinner in a wide sleeve lets the
## QA's views past two rings to hidden skin (Hulking's robe at rest, 29 -> 59 cm2; 0 with three,
## pokes and show-through unchanged).
const ENCLOSED_KEEP_RINGS_PULLED := 3
const ENCLOSED_KEEP_RINGS_GARMENT := 1
## Rings of covered body kept at a garment's open edge (_cover).
const COVER_KEEP_RINGS := 1
## Meters the skin under cloth is moved in along its normal (_pulled; a recipe's "skin_pull"
## overrides it), so what a pose pushes through the cloth sinks behind it instead: the skin hiding
## under clothes that Sims, Character Creator and BodySlide do by deleting it, done by depth since
## the skin seen past hems and sleeves must stay. Measured 2026-12-16 on the four bases, summed over
## every outfit, family and QA pose: pokes 1351 -> 889 cm2, show-through 10768 -> 7792, holes 193
## -> 107, figure poses over budget 5 -> 0; the sleeve patches on Hulking's robe gone in close-ups.
## Deeper did not help (1.5 cm about the same, 2 cm show-through 7792 -> 9031).
const SKIN_PULL := 0.01
## The pull ramps up over this many meters of surface in from the covered region's edge.
const SKIN_PULL_TAPER := 0.02
## Rings of closing on the covered region, so the gaps between the cloth's footprints fill.
const SKIN_PULL_CLOSE := 2
## Cloth farther off the skin than this (along the normal of the face it binds to) covers none:
## a skirt's hem over a bare shin, a cape's edge past an arm.
const SKIN_PULL_REACH := 0.05
## Meters per step of the layer stack a part is drawn toward the camera (avatar_figure.gdshaderinc
## cloth_lead; the step is _rank, 0 the skin): an outer layer wins depth ties with what a pose
## pushes a few millimeters through it. In close-ups of punch poses it takes the boot
## specks behind a striding robe's calves, trews specks at the smock's hem and a boot toe, with
## no cloth drawn over a forearm across the chest. A recipe's "cloth_lead" overrides it (probes).
const CLOTH_LEAD := 0.006
## Baked with the figure; the rest on first use (ensure_clip).
const SPAWN_CLIPS := ["battlewait01"]
## Palette v (0 highlight .. 1 shadow) per part name prefix; everything else sits at the base.
const SLOT_V := {"eye": 0.97, "brow": 0.75, "hair": 0.6}
const DEFAULT_COLORS := {
	"skin": 1,
	"hair": 1,
	"eyes": 0,
	"primary": 1,
	"secondary": 2,
	"accent": 2,
	"leather": 0,
	"metal": 0,
}

static var _color_sets: Dictionary = {}

var recipe: Dictionary = {}
var shape: DriverSliceShape = null
var skeleton: Skeleton3D = null
var mesh_instance: MeshInstance3D = null
var player: AnimationPlayer = null
var timings: Dictionary = {}
var triangles := 0
var clip_report: Dictionary = {}
## The skin part's every face, drawn or covered, in the mesh's index space and winding (probes).
var skin_faces := PackedInt32Array()
## Each part of the mesh, for probes (tools/driver_slice_qa.gd): name, layer (0 the skin, a
## garment's own, -1 a feature), first vertex, and its every face and drawn faces, counter-clockwise
## in its own vertex numbering.
var part_record: Array[Dictionary] = []
## Whether the figure wears a hung garment, and its limbs' capsule radii (LIMB_PUSH's order).
var hung := false
var limb_radii := PackedFloat32Array()
var _clips: DriverSliceClips = null
## The test base's surface on this shape (vertices, counter-clockwise faces): what garments bound
## to the base evaluate on.
var _base_v := PackedVector3Array()
var _base_f := PackedInt32Array()
## Its skin weights (4 bones a vertex), for the clips' contact samples (DriverSliceClips._sample).
var _base_bi := PackedInt32Array()
var _base_bw := PackedFloat32Array()
var _library: AnimationLibrary = null


static func build(slice: DriverSliceData, fig_recipe: Dictionary) -> DriverSliceFigure:
	var fig := DriverSliceFigure.new()
	fig.recipe = fig_recipe
	fig._build(slice)
	return fig


func _build(slice: DriverSliceData) -> void:
	var t0 := Time.get_ticks_usec()
	var params := DriverSliceShape.mix_params(
		slice, recipe.get("families", {"Storybook": 1.0}), recipe.get("dials", {})
	)
	shape = DriverSliceShape.build(slice, params)
	var t1 := Time.get_ticks_usec()
	var parts := MeshParts.new()
	var outfit := _outfit(slice)
	var cover := _cover(slice, outfit)
	if _test_base():
		_add_test_body(slice, parts, cover, outfit)
	else:
		_add_body(slice, parts, cover)
	var t2 := Time.get_ticks_usec()
	for g in outfit:
		_add_garment(slice, parts, g, is_garments_on_base(), outfit)
	if not _test_base():
		for a in slice.accents_for(recipe):
			_add_accent(slice, parts, a)
	var t3 := Time.get_ticks_usec()
	_make_skeleton(slice)
	mesh_instance = MeshInstance3D.new()
	mesh_instance.name = "Figure"
	mesh_instance.mesh = parts.commit()
	part_record = parts.record
	mesh_instance.skin = _make_skin(slice)
	mesh_instance.material_override = _material()
	skeleton.add_child(mesh_instance)
	mesh_instance.skeleton = NodePath("..")
	if hung:
		limb_radii = _limb_radii(parts)
		var mat: ShaderMaterial = mesh_instance.material_override
		mat.set_shader_parameter("limb_push", true)
		skeleton.skeleton_updated.connect(_push_limbs)
		_push_limbs()
	triangles = parts.indices.size() / 3
	var t4 := Time.get_ticks_usec()
	_clips = DriverSliceClips.make(shape, recipe, _contact_skin())
	_library = AnimationLibrary.new()
	player = AnimationPlayer.new()
	player.name = "AnimationPlayer"
	add_child(player)
	player.add_animation_library(&"", _library)
	_clips.bake(SPAWN_CLIPS, _library)
	clip_report = _clips.report
	var t5 := Time.get_ticks_usec()
	timings = {
		"shape": (t1 - t0) / 1000.0,
		"body": (t2 - t1) / 1000.0,
		"garments_accents": (t3 - t2) / 1000.0,
		"mesh_skeleton": (t4 - t3) / 1000.0,
		"clips": (t5 - t4) / 1000.0,
		"total": (t5 - t0) / 1000.0,
	}


## Drops a baked clip, so the next ensure_clip bakes it again (a probe's before/after).
func forget_clip(clip_name: String) -> void:
	if _library.has_animation(StringName(clip_name)):
		_library.remove_animation(StringName(clip_name))


## Bakes clip `clip_name` if it is not yet (the first time it plays); returns its bake ms.
func ensure_clip(clip_name: String) -> float:
	if _library.has_animation(StringName(clip_name)):
		return 0.0
	var t0 := Time.get_ticks_usec()
	_clips.bake([clip_name], _library)
	return (Time.get_ticks_usec() - t0) / 1000.0


## Every clip baked, for probes that report them all.
func bake_all() -> void:
	for c in CLIPS:
		ensure_clip(c)


## The skeleton held at clip `clip_name` `time` seconds ("rest": the rest pose), as the
## AnimationPlayer would hold it: [world rotations (one Basis a bone), world joint heads]. A
## vertex skins as the sum over its bones of weight * (head + rotation * (rest - rest head)). The
## QA tool and the converter's pose bake (tools/pose_bake.gd) read poses here, so both see the
## clips the game plays, corrections included.
func bone_pose(clip_name: String, time: float) -> Array:
	var slice := shape.data
	var nb := slice.bones.size()
	var rw: Array[Basis] = []
	rw.resize(nb)
	var hp := PackedVector3Array()
	hp.resize(nb)
	var anim: Animation = null
	if clip_name != "rest":
		ensure_clip(clip_name)
		anim = player.get_animation(StringName(clip_name))
		time = minf(time, anim.length)
	var pelvis := int(slice.bone_index["pelvis"])
	for i in nb:
		var p := slice.parents[i]
		var local := Basis.IDENTITY
		if anim != null:
			var tr := anim.find_track(
				NodePath("Skeleton3D:" + slice.bones[i]), Animation.TYPE_ROTATION_3D
			)
			local = Basis(anim.rotation_track_interpolate(tr, time))
		rw[i] = local if p < 0 else rw[p] * local
		if p < 0:
			hp[i] = shape.h[i]
		elif i == pelvis and anim != null:
			var tr := anim.find_track(NodePath("Skeleton3D:pelvis"), Animation.TYPE_POSITION_3D)
			hp[i] = shape.h[p] + rw[p] * anim.position_track_interpolate(tr, time)
		else:
			hp[i] = hp[p] + rw[p] * (shape.h[i] - shape.h[p])
	return [rw, hp]


## The test base's surface on this figure's shape at rest (vertices; garments bound to the base
## evaluate on it), for the pose bake's check that the converter's base matches the runtime's.
func base_rest() -> PackedVector3Array:
	return _base_v


## Shows clip `clip_name` at `time` seconds, held there.
func pose_at(clip_name: String, time: float) -> void:
	ensure_clip(clip_name)
	player.play(StringName(clip_name))
	player.seek(time, true)
	player.pause()


func _outfit(slice: DriverSliceData) -> Array:
	var names: Array = slice.index["outfits"].get(String(recipe.get("outfit", "")), [])
	var out := []
	for g in slice.index["garments"]:
		# garments authored on the test base have no driver binding: drawn on that base alone
		if g.get("base_only", false) and not is_garments_on_base():
			continue
		if String(g["name"]) in names:
			out.append(g)
	return out


## Driver triangles not drawn: those garments cover, less COVER_KEEP_RINGS rings at the edge
## where the body still shows (looking into a neckline or a cuff sees body there, not the
## ground: back faces are culled), and those accents replace (head, hands), which are not
## eroded (a kept ring of the driver's head is a second chin). Garments bound to the test base
## hide by enclosure instead (_enclosed), per base face.
func _cover(slice: DriverSliceData, outfit: Array) -> PackedByteArray:
	if is_garments_on_base():
		return _enclosed(slice, outfit)
	var garments := PackedByteArray()
	garments.resize(slice.drv_tri_hide.size())
	for g in outfit:
		var mask := slice.raw(String(g["key"]) + "_cover")
		for i in garments.size():
			garments[i] = garments[i] | mask[i]
	for _ring in COVER_KEEP_RINGS:
		garments = _erode(slice.drv_f, slice.drv_v.size(), garments)
	if _test_base():
		return garments  # the test base hides by its own keep mask (_add_test_body)
	var cover := slice.drv_tri_hide.duplicate()
	for i in cover.size():
		cover[i] = cover[i] | garments[i]
	return cover


## Test-base faces the outfit encloses: each garment ships, per base face, the views out of it it
## blocks (VIEW_DIRS bits, garment_convert.py); a face is hidden when the outfit's garments together
## block all of them. Faces seen through an opening keep a view out, so they stay drawn: no kept
## ring and no declared covers.
static func _enclosed(slice: DriverSliceData, outfit: Array) -> PackedByteArray:
	var all := (1 << int(slice.index["test_base"].get("view_dirs", 16))) - 1
	var acc := PackedInt32Array()
	for g in outfit:
		if g.get("rigid", false):
			continue  # a rigid piece hides nothing (_add_rigid)
		var m := slice.raw(String(g["key"]) + "_bvis")
		if acc.is_empty():
			acc.resize(m.size() / 2)
		for i in acc.size():
			acc[i] |= m.decode_u16(2 * i)
	var out := PackedByteArray()
	out.resize(acc.size())
	for i in acc.size():
		out[i] = 1 if acc[i] == all else 0
	return out


## One ring off a triangle mask: a masked triangle with a corner on an unmasked one is unmasked.
static func _erode(faces: PackedInt32Array, nv: int, mask: PackedByteArray) -> PackedByteArray:
	var shown := PackedByteArray()
	shown.resize(nv)
	for t in mask.size():
		if mask[t] == 0:
			shown[faces[3 * t]] = 1
			shown[faces[3 * t + 1]] = 1
			shown[faces[3 * t + 2]] = 1
	var out := mask.duplicate()
	for t in mask.size():
		if (
			mask[t] == 1
			and (
				shown[faces[3 * t]] == 1
				or shown[faces[3 * t + 1]] == 1
				or shown[faces[3 * t + 2]] == 1
			)
		):
			out[t] = 0
	return out


func _add_body(slice: DriverSliceData, parts: MeshParts, cover: PackedByteArray) -> void:
	var faces := slice.ints("body_F")
	var parent := slice.ints("body_parent")
	var n_out := 0
	for f in faces:
		n_out = maxi(n_out, f + 1)
	var verts := DriverSliceData.apply(slice.sparse("op"), shape.v, n_out)
	var kept := PackedInt32Array()
	for fi in parent.size():
		if cover[parent[fi]] == 0:
			kept.append_array([faces[3 * fi], faces[3 * fi + 1], faces[3 * fi + 2]])
	parts.add(
		verts, faces, kept, slice.ints("body_bi"), slice.floats("body_bw"), "skin", 0.5, "skin", 0
	)


## A part bound to the driver: a garment, or a test-base feature (eyes, brows, ears, hair, thumbs).
## `on_base`: a garment bound to the test base's surface instead (its _b* arrays), weights and all.
func _add_garment(
	slice: DriverSliceData, parts: MeshParts, g: Dictionary, on_base := false, outfit := []
) -> void:
	var key := String(g["key"])
	if g.get("rigid", false):
		_add_rigid(slice, parts, g, outfit)
		return
	var b := "_b" if on_base else "_"
	var tri := slice.ints(key + b + "tri")
	var bary := slice.vec3(key + b + "bary")
	var off := slice.vec3(key + b + "off")
	if on_base and not g.get("correctives", {}).is_empty():
		off = _corrected(slice, off, g, recipe.get("families", {"Storybook": 1.0}))
	if on_base and not g.get("over", {}).is_empty():
		off = _lifted(slice, off, g, outfit)
	var verts := (
		DriverSliceShape.bound_on(_base_v, _base_f, tri, bary, off)
		if on_base
		else shape.bound(tri, bary, off)
	)
	var faces := slice.ints(key + b + "F")
	var drawn := faces
	if on_base and not g.get("under", {}).is_empty():
		drawn = _uncovered(slice, faces, g, outfit)
	parts.add(
		verts,
		faces,
		drawn,
		slice.ints(key + b + "bi"),
		slice.floats(key + b + "bw"),
		String(g["slot"]),
		_slot_v(String(g["name"])),
		String(g["name"]),
		int(g.get("layer", -1)),
		_rank(g, outfit)
	)
	if g.get("hang", false):
		parts.mark_last_hung()
		hung = true
	elif g.has("push") and on_base:
		parts.mark_last_hung(slice.ints(String(g["push"])))
		hung = true


## A rigid piece (a helmet, a pauldron: garment_convert.py "rigid pieces"): its vertices as
## modeled on the neutral base, carried by its bone's map (as accents are) and skinned to that
## bone alone, so it scales with the bone on each family and never bends. It hides no skin and no
## cloth (it is modeled clear of both).
func _add_rigid(slice: DriverSliceData, parts: MeshParts, g: Dictionary, outfit: Array) -> void:
	var key := String(g["key"])
	var bone := int(slice.bone_index[String(g["bone"])])
	var verts := shape.carry(bone, slice.vec3(key + "_rV"))
	var faces := slice.ints(key + "_rF")
	var bi := PackedInt32Array()
	var bw := PackedFloat32Array()
	for i in verts.size():
		bi.append_array([bone, 0, 0, 0])
		bw.append_array([1.0, 0.0, 0.0, 0.0])
	parts.add(
		verts,
		faces,
		faces,
		bi,
		bw,
		String(g["slot"]),
		_slot_v(String(g["name"])),
		String(g["name"]),
		int(g.get("layer", -1)),
		_rank(g, outfit)
	)


## Garment g's place in the outfit's stack, for its depth lead (CLOTH_LEAD): 1 plus the garments
## it is worn over (the exported order: an inner one's "under" names it; else the declared
## layers). A feature (no layer) ranks 1, over the skin.
static func _rank(g: Dictionary, outfit: Array) -> int:
	var rank := 1
	for h in outfit:
		if h["key"] == g["key"]:
			continue
		if h.get("under", {}).has(g["key"]):
			rank += 1
		elif not g.get("under", {}).has(h["key"]) and int(g["layer"]) > int(h["layer"]):
			rank += 1
	return rank


## The faces of garment g that stay drawn under the outfit's other garments: each outer garment
## worn with it ships, per face of g, the views out of it it blocks (the body blocking too); a
## face every view of which the outer garments together block is hidden, as skin is (_enclosed).
static func _uncovered(
	slice: DriverSliceData, faces: PackedInt32Array, g: Dictionary, outfit: Array
) -> PackedInt32Array:
	var all := (1 << int(slice.index["test_base"].get("view_dirs", 16))) - 1
	var under: Dictionary = g["under"]
	var acc := PackedInt32Array()
	acc.resize(faces.size() / 3)
	for h in outfit:
		if not under.has(h["key"]):
			continue
		var m := slice.raw(String(under[h["key"]]))
		for i in acc.size():
			acc[i] |= m.decode_u16(2 * i)
	var hide := PackedByteArray()
	hide.resize(acc.size())
	var nv := 0
	for i in acc.size():
		hide[i] = 1 if acc[i] == all else 0
		nv = maxi(nv, maxi(faces[3 * i], maxi(faces[3 * i + 1], faces[3 * i + 2])) + 1)
	for _ring in ENCLOSED_KEEP_RINGS_GARMENT:
		hide = _erode(faces, nv, hide)
	var out := PackedInt32Array()
	for i in acc.size():
		if hide[i] == 0:
			out.append_array([faces[3 * i], faces[3 * i + 1], faces[3 * i + 2]])
	return out


## Garment g's offsets with its family correctives blended by the recipe's family weights: per
## family, the offsets that clear what the shared fit leaves on that family's body (garment_convert
## _corrective). A family without one needs none.
static func _corrected(
	slice: DriverSliceData, off: PackedVector3Array, g: Dictionary, weights: Dictionary
) -> PackedVector3Array:
	var correctives: Dictionary = g["correctives"]
	var out := off
	for fam in weights:
		if not correctives.has(fam) or float(weights[fam]) == 0.0:
			continue
		if out == off:
			out = off.duplicate()
		var w := float(weights[fam])
		var c := slice.vec3(String(correctives[fam]))
		for i in out.size():
			out[i] += c[i] * w
	return out


## Garment g's offsets raised clear of the inner garments worn with it: each inner one ships, per
## vertex of g, the rise of the normal offset that clears it where it shows (garment_convert
## lift_over); the largest applies.
static func _lifted(
	slice: DriverSliceData, off: PackedVector3Array, g: Dictionary, outfit: Array
) -> PackedVector3Array:
	var over: Dictionary = g["over"]
	var rise := PackedFloat32Array()
	rise.resize(off.size())
	for h in outfit:
		if not over.has(h["key"]):
			continue
		var lift := slice.floats(String(over[h["key"]]))
		for i in rise.size():
			rise[i] = maxf(rise[i], lift[i])
	var out := off.duplicate()
	for i in out.size():
		out[i].z += rise[i]
	return out


static func _slot_v(part_name: String) -> float:
	for prefix in SLOT_V:
		if part_name.begins_with(prefix):
			return SLOT_V[prefix]
	return 0.5


## What the clips' corrections sample: the test base's drawn skin, unless the recipe asks for the
## driver ("contact_source": "driver", probes); a driver-base figure samples the driver.
func _contact_skin() -> Dictionary:
	if not _test_base() or String(recipe.get("contact_source", "skin")) == "driver":
		return {}
	return {"v": _base_v, "bi": _base_bi, "bw": _base_bw, "faces": _base_f}


func _test_base() -> bool:
	return String(recipe.get("base", "driver")) == "test"


## Garments on the test base bind to its surface (offsets from the skin that is drawn, weights
## from its corners) unless the recipe asks for the driver ("garment_bind": "driver", probes).
func is_garments_on_base() -> bool:
	return _test_base() and String(recipe.get("garment_bind", "base")) == "base"


## The test base (docs/research/.../slice/test_body/build.py): the visible body less the head and
## hands it replaces, plus its own head (the recipe's head_style) and mitten hands, lofted from
## the body's boundary rings so the seam vertices are the body's own. One part, so normals and
## weights run continuously across the seams.
func _add_test_body(
	slice: DriverSliceData, parts: MeshParts, cover: PackedByteArray, outfit := []
) -> void:
	var faces := slice.ints("body_F")
	var parent := slice.ints("body_parent")
	var keep := slice.raw("tb_keep")
	var tb: Dictionary = slice.index["test_base"]
	var n_vis := int(tb["n_vis"])
	var style := String(recipe.get("head_style", "round"))
	if not style in tb["styles"]:
		style = "round"
	# The visible body's vertices: the first n_vis drawn as they are (all of them on the scripted
	# base, none on a base file); the base's own vertices bound to the driver, or with host
	# "visible" (a base file, base_mesh.py) to the visible body.
	var body_bi := slice.ints("body_bi")
	var visible := DriverSliceData.apply(slice.sparse("op"), shape.v, body_bi.size() / 4)
	var verts := visible.slice(0, n_vis)
	var tri := slice.ints("tb_%s_tri" % style)
	var bary := slice.vec3("tb_%s_bary" % style)
	var off := slice.vec3("tb_%s_off" % style)
	if String(tb.get("host", "driver")) == "visible":
		verts.append_array(DriverSliceShape.bound_on(visible, faces, tri, bary, off))
	else:
		verts.append_array(shape.bound(tri, bary, off))
	var extra_faces := slice.ints("tb_F")
	var all_faces := PackedInt32Array()
	var drawn := PackedInt32Array()
	# Garments on the base: `cover` is per base face (kept body faces, then the extra faces; empty
	# when nothing is worn). On the driver: per driver triangle, through each face's parent.
	var per_base := is_garments_on_base()
	var parents := PackedInt32Array()
	for fi in parent.size():
		if keep[fi] == 1:
			all_faces.append_array([faces[3 * fi], faces[3 * fi + 1], faces[3 * fi + 2]])
			parents.append(parent[fi])
	all_faces.append_array(extra_faces)
	if per_base and not cover.is_empty():
		var rings := ENCLOSED_KEEP_RINGS_PULLED if _skin_pull() > 0.0 else ENCLOSED_KEEP_RINGS_SKIN
		for _ring in rings:
			cover = _erode(all_faces, verts.size(), cover)
	for t in all_faces.size() / 3:
		var hidden := false
		if per_base:
			hidden = not cover.is_empty() and cover[t] == 1
		elif t < parents.size():
			hidden = cover[parents[t]] == 1
		if not hidden:
			drawn.append_array([all_faces[3 * t], all_faces[3 * t + 1], all_faces[3 * t + 2]])
	var bi := body_bi.slice(0, 4 * n_vis)
	bi.append_array(slice.ints("tb_%s_bi" % style))
	var bw := slice.floats("body_bw").slice(0, 4 * n_vis)
	bw.append_array(slice.floats("tb_%s_bw" % style))
	_base_v = verts
	_base_f = all_faces
	_base_bi = bi
	_base_bw = bw
	var base := parts.positions.size()
	for k in range(0, all_faces.size(), 3):
		skin_faces.append_array([base + all_faces[k], base + all_faces[k + 2], base + all_faces[k + 1]])
	if per_base and _skin_pull() > 0.0 and not outfit.is_empty():
		verts = _pulled(slice, verts, all_faces, outfit, _skin_pull(), SKIN_PULL_TAPER)
	parts.add(verts, all_faces, drawn, bi, bw, "skin", 0.5, "skin", 0)
	# A base file's features are bound to the skin's own surface (on_base), the scripted base's to
	# the driver.
	for feature in tb["features"]:
		if not feature.has("style") or String(feature["style"]) == style:
			_add_garment(slice, parts, feature, feature.get("on_base", false))


func _skin_pull() -> float:
	return float(recipe.get("skin_pull", SKIN_PULL))


## The base's vertices with the skin under the outfit's cloth moved in along its normal: up to
## `depth`, ramped over `taper` meters of surface from the covered region's edge, so skin poking
## through cloth in a pose sinks behind it while skin past a hem stays put. A vertex is covered
## where a garment vertex within SKIN_PULL_REACH binds to one of its faces (the cloth's
## footprint), the region closed by SKIN_PULL_CLOSE rings. Garments still evaluate on the unmoved
## base, and the clips' contacts sample it (_contact_skin); the QA judges pokes on it too.
static func _pulled(
	slice: DriverSliceData,
	verts: PackedVector3Array,
	faces: PackedInt32Array,
	outfit: Array,
	depth: float,
	taper: float
) -> PackedVector3Array:
	# The weights hang on the outfit alone, measured on the first figure's surface (a family moves
	# the taper by its scale, a centimeter at most): 35 ms of a figure's 95 the first time.
	var keys := PackedStringArray()
	for g in outfit:
		keys.append(String(g["key"]))
	var cache_key := "skin_pull %s %d %d %s" % [",".join(keys), verts.size(), faces.size(), taper]
	if not slice.derived.has(cache_key):
		slice.derived[cache_key] = _pull_weights(slice, verts, faces, outfit, taper)
	var w: PackedFloat32Array = slice.derived[cache_key]
	var nrm := PackedVector3Array()
	nrm.resize(verts.size())
	for k in range(0, faces.size(), 3):
		var a := faces[k]
		var b := faces[k + 1]
		var c := faces[k + 2]
		var fn := (verts[b] - verts[a]).cross(verts[c] - verts[a])
		nrm[a] += fn
		nrm[b] += fn
		nrm[c] += fn
	var out := verts.duplicate()
	for i in verts.size():
		if w[i] > 0.0 and nrm[i].length_squared() > 1e-24:
			out[i] -= nrm[i].normalized() * depth * w[i]
	return out


## Per base vertex, the share of the skin pull it takes (_pulled): 0 off the cloth's footprint,
## rising to 1 over `taper` meters of surface in from its edge.
static func _pull_weights(
	slice: DriverSliceData,
	verts: PackedVector3Array,
	faces: PackedInt32Array,
	outfit: Array,
	taper: float
) -> PackedFloat32Array:
	var nv := verts.size()
	var covered := PackedByteArray()
	covered.resize(nv)
	for g in outfit:
		if g.get("rigid", false):
			continue
		var tris := slice.ints(String(g["key"]) + "_btri")
		var offs := slice.vec3(String(g["key"]) + "_boff")
		for i in tris.size():
			if offs[i].z > SKIN_PULL_REACH:
				continue
			var t := tris[i]
			covered[faces[3 * t]] = 1
			covered[faces[3 * t + 1]] = 1
			covered[faces[3 * t + 2]] = 1
	# edges, each once per face side (enough for relaxing distances and morphology)
	var ea := PackedInt32Array()
	var eb := PackedInt32Array()
	var el := PackedFloat32Array()
	for k in range(0, faces.size(), 3):
		var c := [faces[k], faces[k + 1], faces[k + 2]]
		for j in 3:
			ea.append(c[j])
			eb.append(c[(j + 1) % 3])
			el.append(verts[c[j]].distance_to(verts[c[(j + 1) % 3]]))
	for _r in SKIN_PULL_CLOSE:
		var grown := covered.duplicate()
		for e in ea.size():
			if covered[ea[e]] == 1 or covered[eb[e]] == 1:
				grown[ea[e]] = 1
				grown[eb[e]] = 1
		covered = grown
	for _r in SKIN_PULL_CLOSE:
		var shrunk := covered.duplicate()
		for e in ea.size():
			if covered[ea[e]] == 0 or covered[eb[e]] == 0:
				shrunk[ea[e]] = 0
				shrunk[eb[e]] = 0
		covered = shrunk
	# surface distance in from the uncovered skin, relaxed along edges up to `taper`
	var dist := PackedFloat32Array()
	dist.resize(nv)
	for i in nv:
		dist[i] = taper if covered[i] == 1 else 0.0
	var changed := true
	while changed:
		changed = false
		for e in ea.size():
			var a := ea[e]
			var b := eb[e]
			if dist[a] + el[e] < dist[b] - 1e-6:
				dist[b] = dist[a] + el[e]
				changed = true
			elif dist[b] + el[e] < dist[a] - 1e-6:
				dist[a] = dist[b] + el[e]
				changed = true
	var w := PackedFloat32Array()
	w.resize(nv)
	for i in nv:
		w[i] = smoothstep(0.0, taper, dist[i])
	return w


func _add_accent(slice: DriverSliceData, parts: MeshParts, a: Dictionary) -> void:
	var key := String(a["key"])
	var bone := int(slice.bone_index[String(a["bone"])])
	var rest := slice.accent_rest(a, recipe)
	var verts := shape.carry(bone, rest)
	var faces := slice.ints(key + "_F")
	var bi := PackedInt32Array()
	var bw := PackedFloat32Array()
	if a.has("bone2"):
		# Two bones (the neck plug): `key_w` is each vertex's weight on `bone`, the rest on
		# `bone2`, for both its carried rest position and its skin.
		var bone2 := int(slice.bone_index[String(a["bone2"])])
		var lower := shape.carry(bone2, rest)
		var w := slice.floats(key + "_w")
		for i in verts.size():
			verts[i] = verts[i] * w[i] + lower[i] * (1.0 - w[i])
			bi.append_array([bone, bone2, 0, 0])
			bw.append_array([w[i], 1.0 - w[i], 0.0, 0.0])
	else:
		for i in verts.size():
			bi.append_array([bone, 0, 0, 0])
			bw.append_array([1.0, 0.0, 0.0, 0.0])
	var v := 0.5
	for prefix in SLOT_V:
		if String(a["name"]).begins_with(prefix):
			v = SLOT_V[prefix]
	# `debug_slots` (accent name -> slot) recolors parts for a probe.
	var slot := String(recipe.get("debug_slots", {}).get(String(a["name"]), a["slot"]))
	parts.add(verts, faces, faces, bi, bw, slot, v)


func _make_skeleton(slice: DriverSliceData) -> void:
	skeleton = Skeleton3D.new()
	skeleton.name = "Skeleton3D"
	add_child(skeleton)
	for i in slice.bones.size():
		skeleton.add_bone(slice.bones[i])
		var p := slice.parents[i]
		if p >= 0:
			skeleton.set_bone_parent(i, p)
		var rest := shape.h[i] if p < 0 else shape.h[i] - shape.h[p]
		skeleton.set_bone_rest(i, Transform3D(Basis.IDENTITY, rest))
	skeleton.reset_bone_poses()


func _make_skin(slice: DriverSliceData) -> Skin:
	var skin := Skin.new()
	for i in slice.bones.size():
		skin.add_named_bind(slice.bones[i], Transform3D(Basis.IDENTITY, -shape.h[i]))
	return skin


## The limb capsules for bone heads `hp` (the mesh's frame): [PackedVector4Array of the start
## and radius, PackedVector3Array of the end], LIMB_PUSH's order. QA's CPU skinning pushes with the
## same capsules the shader gets.
func limb_capsules(hp: PackedVector3Array) -> Array:
	var slice := shape.data
	var a := PackedVector4Array()
	var b := PackedVector3Array()
	for i in LIMB_PUSH.size():
		var h := hp[int(slice.bone_index[LIMB_PUSH[i][0]])]
		a.append(Vector4(h.x, h.y, h.z, limb_radii[i]))
		b.append(hp[int(slice.bone_index[LIMB_PUSH[i][1]])])
	return [a, b]


## Whether mesh vertex `v` is hung cloth (pushed off the limbs: COLOR.b 0).
static func is_hung(colors: PackedColorArray, v: int) -> bool:
	return colors[v].b < 0.5


func _push_limbs() -> void:
	var hp := PackedVector3Array()
	hp.resize(skeleton.get_bone_count())
	for i in hp.size():
		hp[i] = skeleton.get_bone_global_pose(i).origin
	var caps := limb_capsules(hp)
	var mat: ShaderMaterial = mesh_instance.material_override
	mat.set_shader_parameter("limb_a", caps[0])
	mat.set_shader_parameter("limb_b", caps[1])


## Each LIMB_PUSH capsule's radius at rest: the median distance of the skin whose first weight is
## that limb's from its line, plus LIMB_PUSH_GAP.
func _limb_radii(parts: MeshParts) -> PackedFloat32Array:
	var slice := shape.data
	var skin_end := 0
	for i in parts.record.size():
		if int(parts.record[i].layer) == 0:
			var last := i + 1 == parts.record.size()
			skin_end = parts.positions.size() if last else int(parts.record[i + 1].base)
			break
	var out := PackedFloat32Array()
	for limb in LIMB_PUSH:
		var bone := int(slice.bone_index[limb[0]])
		var a := shape.h[bone]
		var e := shape.h[int(slice.bone_index[limb[1]])]
		var dists := PackedFloat32Array()
		for v in skin_end:
			var top := 0
			for k in 4:
				if parts.weights[4 * v + k] > parts.weights[4 * v + top]:
					top = k
			if parts.bones[4 * v + top] == bone:
				var p := parts.positions[v]
				dists.append(p.distance_to(Geometry3D.get_closest_point_to_segment(p, a, e)))
		dists.sort()
		var at := mini(int(dists.size() * LIMB_PUSH_PERCENTILE), dists.size() - 1)
		var r := dists[at] if not dists.is_empty() else 0.0
		out.append(r + LIMB_PUSH_GAP if r > 0.0 else 0.0)
	return out


func _material() -> ShaderMaterial:
	if _color_sets.is_empty():
		var kit: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(KIT_JSON))
		_color_sets = kit["color_sets"]
	var picks := DEFAULT_COLORS.duplicate()
	picks.merge(recipe.get("colors", {}), true)
	var mat := ShaderMaterial.new()
	mat.shader = FIGURE_SHADER
	mat.set_shader_parameter("palette", AvatarPalette.build_texture(_color_sets, picks))
	mat.set_shader_parameter("has_detail", false)
	mat.set_shader_parameter("cloth_lead", float(recipe.get("cloth_lead", CLOTH_LEAD)))
	return mat


## Accumulates parts into one skinned surface.
class MeshParts:
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var indices := PackedInt32Array()
	## Per part: its name, its layer, its first vertex, every face and the drawn faces (its own
	## counter-clockwise faces, shared with the caller, not copied): DriverSliceFigure.part_record.
	var record: Array[Dictionary] = []

	## A part: its vertices, all its faces (for smooth normals), the faces drawn, its top-4
	## skin weights, its palette slot and v, for probes its name and layer (0 the skin, a
	## garment's own layer, -1 anything else), and its rank in the layer stack (COLOR.g, the
	## shader's depth lead: 0 the skin).
	func add(
		verts: PackedVector3Array,
		all_faces: PackedInt32Array,
		drawn: PackedInt32Array,
		bi: PackedInt32Array,
		bw: PackedFloat32Array,
		slot: String,
		v: float,
		part_name := "",
		layer := -1,
		rank := 0
	) -> void:
		var base := positions.size()
		record.append(
			{"name": part_name, "layer": layer, "base": base, "faces": all_faces, "drawn": drawn}
		)
		var nrm := PackedVector3Array()
		nrm.resize(verts.size())
		for k in range(0, all_faces.size(), 3):
			var a := all_faces[k]
			var b := all_faces[k + 1]
			var c := all_faces[k + 2]
			var fn := (verts[b] - verts[a]).cross(verts[c] - verts[a])
			nrm[a] += fn
			nrm[b] += fn
			nrm[c] += fn
		var uv := Vector2(AvatarPalette.slot_u(slot), v)
		for i in verts.size():
			positions.append(verts[i])
			normals.append(nrm[i].normalized() if nrm[i].length() > 1e-12 else Vector3.UP)
			uvs.append(uv)
			colors.append(Color(1.0, rank / 8.0, 1.0))
		bones.append_array(bi)
		weights.append_array(bw)
		# Godot's front faces wind clockwise seen from outside: the driver's are counter-clockwise.
		for k in range(0, drawn.size(), 3):
			indices.append_array([base + drawn[k], base + drawn[k + 2], base + drawn[k + 1]])

	## The last part added marked as cloth pushed off the limbs (COLOR.b 0, LIMB_PUSH): all of it,
	## or the vertices `only` lists (the part's own numbering).
	func mark_last_hung(only := PackedInt32Array()) -> void:
		var base := int(record[-1].base)
		var vs: Variant = range(base, colors.size()) if only.is_empty() else only
		for v in vs:
			var i: int = v if only.is_empty() else base + int(v)
			var c := colors[i]
			c.b = 0.0
			colors[i] = c

	func commit() -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = positions
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_BONES] = bones
		arrays[Mesh.ARRAY_WEIGHTS] = weights
		arrays[Mesh.ARRAY_INDEX] = indices
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return mesh
