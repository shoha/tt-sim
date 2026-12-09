class_name PainterWaterLockstep
extends RefCounted
## Lockstep of the held ground and the painted water (card river-lockstep): every frame of a held
## live stroke draws the ground and the painted water of the same derive. Split out of
## PainterWaterField, which is at its line cap; every function takes the field.
##
## Why. A held landing (TerraBridge.land) puts the derive's ground on the displaced grid at once,
## but the painted water redid it on a worker and landed a frame or two later, so for those frames
## the new carve showed under the last derive's water: a scoop down a forming fall's face, a dry
## notch at a pool's end, a bank edge that waits for its water. Here the held follow's worker update
## is joined before the draw: the job starts at the landing (as before, so it runs beside the rest
## of the frame), and the late Joiner (TerraWaterLive) waits for what is left of it and installs it
## in the same frame. A job still in flight when the next held landing comes is landed first, so
## the follows never queue behind one another.
##
## The pairing log. TerraBridgeLive stamps every land() with a sequence number (land_seq) and notes
## the ground's (ground_seq, every landing writes the ground); the painted water notes the landing
## its drawn field equals (water_seq): a job's own landing, or the newest landing when nothing more
## is queued behind it (a landing that moved no water leaves the field equal to it). A frame whose
## two stamps differ drew ground and water of different derives.

## True: a held follow's update is joined in its landing's frame (the game). False: it lands on a
## later frame, as before (the film's A/B).
static var on := true
## True: a held derive done by the end of a frame's draw lands then (TerraWaterLive.Joiner
## _after_draw, card river-perf), so its follow's job overlaps the next frame's process instead of
## starting at the next frame's held send about a millisecond before the join. False: as before.
static var early := true

## True: a held landing that brings or moves a forming fall runs its update on the worker like any
## held follow, joined in the same frame (card river-speed: on this thread, the whole job and two
## clones of the field, it made the held frame's p95, 10 to 13 ms of a landing). False: on this
## thread at the landing (PainterWaterField._land_now), as before (the film's A/B).
static var forming_on_worker := true

## Joins with the follow's frame: microseconds spent waiting for the worker, and the landings
## joined (the measuring job).
static var waits := PackedInt32Array()
## The stage log (card river-perf's measuring job): while `record`, one row per installed follow,
## {"frame", "seq", "worker" (PainterWaterField.timings' worker parts, ms, with the job's start_us
## and end_us), "mesh", "textures" (ms, this thread's install), "at_us" (the install's end)}, and,
## for a joined one, "join_us" (the Joiner's whole call) and "join_at_us" (its start).
static var record := false
static var stages: Array[Dictionary] = []
## The newest landing followed: what the field equals once its queued work has landed.
static var _tail := -1


## True when a held forming fall's follow goes to the worker and is joined (forming_on_worker,
## with lockstep on, a live stroke's landing: only those are joined): its job lands in the frame its
## carve does, as the main-thread update did.
static func forming_joined() -> bool:
	return on and forming_on_worker and TerraBridgeLive.landing_sample >= 0


## A follow of landing `seq` begins; `moved` false when it redoes nothing.
static func followed(f: PainterWaterField, seq: int, moved: bool) -> void:
	_tail = seq
	if not moved and f._task < 0 and f._next.is_empty():
		TerraBridgeLive.water_seq = seq


## A held follow that moved water, before it starts its job: with lockstep on, the job in flight
## (an earlier landing's) lands now (_land_job waits for it), so this one starts at once instead of
## queueing behind it.
static func before_held(f: PainterWaterField) -> void:
	if on and f._task >= 0:
		f._land_job()


## A job of landing `seq` installed: the field equals that landing, or the newest one when nothing
## is queued behind it.
static func installed(f: PainterWaterField, seq: int) -> void:
	if f._next.is_empty() and f._task < 0:
		seq = maxi(seq, _tail)
	if seq >= 0:
		TerraBridgeLive.water_seq = seq
	if record:
		var row := {
			"frame": Engine.get_process_frames(),
			"seq": seq,
			"worker": f.timings.get("worker", {}),
			"mesh": f.timings.get("mesh", 0.0),
			"textures": f.timings.get("textures", 0.0),
			"at_us": Time.get_ticks_usec(),
		}
		stages.append(row)


## The Joiner's turn (late in a held frame): waits for the held follow in flight and installs it, so
## this frame draws the water of the landing its ground shows. Nothing when off, when none is in
## flight, or for a settled follow (its arrival is timed on its own).
static func join(f: PainterWaterField) -> void:
	if not on or f._task < 0 or bool(f._job.get("settled", false)):
		return
	var t0 := Time.get_ticks_usec()
	f._land_job()
	var spent := Time.get_ticks_usec() - t0
	waits.append(spent)
	if record and not stages.is_empty():
		stages[-1]["join_us"] = spent
		stages[-1]["join_at_us"] = t0
