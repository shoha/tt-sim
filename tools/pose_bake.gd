extends SceneTree

## The pose bake for the garment converter: every family's skeleton held in every exported clip,
## sampled, as the game plays it (DriverSliceFigure.bone_pose: the clips retargeted and corrected
## by DriverSliceClips, arm swing, fist goal, ground lock and foot IK included). The converter
## (tools/character_pipeline/garment_convert.py, PoseBank.load) measures enclosure and pose
## clearance on these poses, so it fits garments to the motion the runtime draws, not to a second
## copy of the correction layer (a Python bank without the corrections was tried 2026-12-12 and
## puffed the cloth out to poses the game never plays).
##
##   godot --headless --path . --script res://tools/pose_bake.gd -- data=<slice dir> out=<json>
##       [samples=2] [families=Toy,Hulking]
##
## The bake depends on the base and the clips only (not on garments): export once, bake from that
## export, then export with POSE_BAKE=<json>. Each family's rest joint heads and rest base surface
## go in too; the converter refuses a bake whose rest skeleton or base differs from its own.

const FAMILIES := ["Neutral", "Heroic", "Hulking", "Stout", "Storybook", "Toy", "Willow"]


func _initialize() -> void:
	var data := ""
	var out := ""
	var samples := 2
	var fams: Array = FAMILIES
	for a in OS.get_cmdline_user_args():
		if a.begins_with("data="):
			data = a.substr(5)
		elif a.begins_with("out="):
			out = a.substr(4)
		elif a.begins_with("samples="):
			samples = int(a.substr(8))
		elif a.begins_with("families="):
			fams = Array(a.substr(9).split(","))
	var slice := DriverSliceData.new()
	if data.is_empty() or out.is_empty() or not slice.read(data):
		push_error("pose_bake: data=<slice dir> out=<json> required")
		quit(2)
		return
	var clips: Array = slice.index["clips"].keys()
	clips.sort()
	var record := {
		"bones": Array(slice.bones), "parents": Array(slice.parents), "samples": samples,
		"families": {}, "items": [],
	}
	for fam in fams:
		var fig := DriverSliceFigure.build(slice, {"families": {fam: 1.0}, "base": "test"})
		record.families[fam] = {
			"heads": _flat3(fig.shape.h), "base": _flat3(fig.base_rest())
		}
		for clip in clips:
			fig.ensure_clip(clip)
			var length := fig.player.get_animation(StringName(clip)).length
			for k in samples:
				var t := length * (k + 1) / (samples + 1)
				var pose := fig.bone_pose(clip, t)
				record.items.append({
					"family": fam, "clip": clip, "time": t,
					"rot": _flat_basis(pose[0]), "head": _flat3(pose[1]),
				})
		fig.free()
	var f := FileAccess.open(out, FileAccess.WRITE)
	f.store_string(JSON.stringify(record))
	f.close()
	print("pose_bake: %d poses (%d families, %d clips, %d samples) -> %s" % [
		record.items.size(), fams.size(), clips.size(), samples, out])
	quit(0)


static func _flat3(points: PackedVector3Array) -> Array:
	var a := []
	for p in points:
		a.append_array([p.x, p.y, p.z])
	return a


## Each Basis as its matrix, row-major (row i: x[i], y[i], z[i]; Basis * v = M v).
static func _flat_basis(rw: Array[Basis]) -> Array:
	var a := []
	for b in rw:
		for i in 3:
			a.append_array([b.x[i], b.y[i], b.z[i]])
	return a
