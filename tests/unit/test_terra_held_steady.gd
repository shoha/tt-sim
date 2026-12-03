extends GutTest
## The held drawn river's level log (card live-fall-steady): the corpus's drawn tributary, which
## runs off a hill's flank over one tall fall, replayed as growing replaces on one held derive,
## the way a held Water stroke lands. It mirrors the held rule: within LEAD_M of the pen a level
## may still move (the hand carves there) and a station notes whether it lies on a fall's face
## (the reach directly under a step of FALL_MIN or more); behind the pen a face station follows
## its foot (the white sheet lengthens down the face) and any other station must never fall
## below the highest level shown there. A drop is a fall of more than DROP_M; the log counts
## drop EVENTS (a station dropping where it did not the landing before), each with its cause:
## the open end (at the pen, upstream of the last fall lip, logged only), the lip walking back
## (within LIP_NEAR_M of a fall's lip) or other. The steady solve (TerraDerive.set_held_steady,
## off by default) must drop nothing behind the pen, and the settled solve after the release
## must be the same with or without it.

## A level fall that counts as taking back what was shown.
const DROP_M := 0.02
## A step this tall is a fall.
const FALL_MIN := 0.75
## Within this arc of the pen a level may still move (the native LEAD_M, MIN_REACH_M).
const LEAD_M := 6.0
## A drop this close to a fall's lip is the lip walking back.
const LIP_NEAR_M := 2.0
## The drawn tributary's header floats (half width, depth, flow) before its x, z pairs.
const HEADER := 3
## Shown levels are kept per arc bucket of this length (the native MARK_M).
const BUCKET_M := 0.25
## Drop events printed per replay.
const PRINT_EVENTS := 10


## G8 (round 11): with held_no_flip a held river's release keeps the held route and carve
## (end_river sends no final line), so no settled carve lands over the held fall; off, or with
## nothing held yet, the final line is sent as on main.
func test_no_flip_release_keeps_the_held_river() -> void:
	var was := TerraWaterLive.held_no_flip
	var live := TerraWaterLive.new()
	live._id = 3
	live._sent = PackedFloat32Array([1.0, 2.0, 3.0])
	TerraWaterLive.held_no_flip = false
	assert_false(live.keeps_held(), "off: the final line re-solves the river, as on main")
	TerraWaterLive.held_no_flip = true
	assert_true(live.keeps_held(), "no-flip: the held river lands as held")
	live._sent = PackedFloat32Array()
	assert_false(live.keeps_held(), "nothing held yet: the final line is sent")
	live._sent = PackedFloat32Array([1.0])
	live._id = -1
	assert_false(live.keeps_held(), "no held edit: the final line is sent")
	TerraWaterLive.held_no_flip = was


func test_steady_held_river_never_drops() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var main := _replay(false)
	var steady := _replay(true)
	var form := "%s held: %d drop events, %d behind the pen, over %d landings, worst %.2f m"
	gut.p(form % (["main"] + main["summary"]))
	gut.p(form % (["steady"] + steady["summary"]))
	assert_eq(steady["behind"], 0, "the steady held river takes back no level behind the pen")
	assert_eq(steady["settled"], main["settled"], "the settled solve is the same with the switch")


## Replays the tributary point by point; returns the drop events, a summary and the settled levels.
func _replay(steady: bool) -> Dictionary:
	var c := TerraCorpus.build(Vector2i(TerraCorpus.CELLS, TerraCorpus.CELLS), true, true)
	var id := -1
	var data := PackedFloat32Array()
	for p: Dictionary in c.terra.prims:
		if p["kind"] == TerraCore.RIVER_DRAWN:
			id = p["id"]
			data = p["data"]
	var n := c.make_derive()
	n.call("derive_full")
	n.call("set_held", true)
	n.call("set_held_steady", steady)
	var shown := {}
	var face := {}
	var down := {}
	var events: Array[Dictionary] = []
	var worst := 0.0
	var count := (data.size() - HEADER) / 2
	var tag := "steady" if steady else "main"
	for k in range(3, count + 1):
		n.call("set_prim", id, TerraCore.RIVER_DRAWN, data.slice(0, HEADER + 2 * k))
		n.call("derive")
		var r := _trib(n)
		if r.is_empty():
			continue
		var got := _landing(r, shown, face)
		var now := {}
		for e: Dictionary in got["drops"]:
			worst = maxf(worst, float(e["before"]) - float(e["after"]))
			now[e["b"]] = true
			if not down.has(e["b"]):
				e["k"] = k
				events.append(e)
		down = now
		if k % 8 == 0:
			gut.p("%s k%d: %s" % [tag, k, got["line"]])
	var behind := 0
	for e: Dictionary in events:
		behind += 0 if e["cause"] == "open end" else 1
	for e: Dictionary in events.slice(0, PRINT_EVENTS):
		gut.p(
			(
				"%s event k%d s %.2f (tip %.1f lip %.1f): %.2f -> %.2f, %s"
				% [tag, e["k"], e["s"], e["tip"], e["lip"], e["before"], e["after"], e["cause"]]
			)
		)
	n.call("set_held", false)
	n.call("set_held_steady", false)
	n.call("set_prim", id, TerraCore.RIVER_DRAWN, data)
	n.call("derive")
	var settled := _trib(n)
	var lv: PackedFloat32Array = settled.get("level", PackedFloat32Array())
	return {
		"events": events.size(),
		"behind": behind,
		"summary": [events.size(), behind, count - 2, worst],
		"settled": lv,
	}


## The tributary's record (the second river), or {} when it has none yet.
static func _trib(n: RefCounted) -> Dictionary:
	var rivers: Array = n.call("water_records")["rivers"]
	return rivers[1] if rivers.size() > 1 else {}


## Compares one landing with the levels shown so far and updates them and the face flags.
## Returns {"drops", "line"}; each drop is {"b", "s", "tip", "lip", "before", "after", "cause"}.
static func _landing(r: Dictionary, shown: Dictionary, face: Dictionary) -> Dictionary:
	var lv: PackedFloat32Array = r["level"]
	var pts: PackedFloat32Array = r["pts"]
	var s := PackedFloat32Array([0.0])
	for k in range(1, lv.size()):
		var step := Vector2(pts[2 * k] - pts[2 * k - 2], pts[2 * k + 1] - pts[2 * k - 1])
		s.append(s[k - 1] + step.length())
	var lip := lv.size()
	var lips := PackedFloat32Array()
	for k in range(1, lv.size()):
		if lv[k - 1] - lv[k] >= FALL_MIN:
			lip = k
			lips.append(s[k - 1])
	var tip := s[-1]
	var lip_s := s[mini(lip, lv.size() - 1)]
	var drops: Array[Dictionary] = []
	var on_face := false
	for k in lv.size():
		var step := k > 0 and lv[k - 1] - lv[k] >= FALL_MIN
		on_face = step or (k > 0 and on_face and absf(lv[k] - lv[k - 1]) < 1e-4)
		var b := roundi(s[k] / BUCKET_M)
		var at_pen := tip - s[k] < LEAD_M
		var held: bool = not at_pen and not face.get(b, false)
		if (
			shown.has(b)
			and lv[k] < float(shown[b]) - DROP_M
			and (held or (at_pen and k < lip))
		):
			var cause := "open end" if at_pen else "other"
			for a: float in lips:
				cause = "lip walk" if not at_pen and absf(a - s[k]) < LIP_NEAR_M else cause
			drops.append(
				{
					"b": b,
					"s": s[k],
					"tip": tip,
					"lip": lip_s,
					"before": float(shown[b]),
					"after": lv[k],
					"cause": cause,
				}
			)
		if at_pen:
			face[b] = on_face
		shown[b] = maxf(float(shown.get(b, lv[k])), lv[k]) if held else lv[k]
	var line := (
		"n %d tip %.1f head %.2f tip_lv %.2f lip %.1f drops %d"
		% [lv.size(), tip, lv[0], lv[-1], lip_s, drops.size()]
	)
	return {"drops": drops, "line": line}
