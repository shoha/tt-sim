class_name TerraFlowFront
extends RefCounted
## The held flow front of a live river (card fall-handover-ground round 7; docs/systems/terraform.md
## "Live water"): how far along the drawn line, from the press, the held stroke has revealed. The
## held send (TerraWaterLive) cuts the line at the front, so the derive carves and fills only the
## reach behind it: the carve and the water grow together at a capped speed, no dry trench leads the
## water and no reach lands in one frame. The front only ever moves forward, up to the drawn length
## (a line the pointer shortened takes the front back with it, since nothing ahead of the pen is
## drawn). Pure functions; TerraWaterLive keeps the state.


## The front `front` (metres along the line) one frame of `dt` seconds later at `speed` metres a
## second, for a line `length` metres long: forward only, never past the line's end.
static func advance(front: float, length: float, speed: float, dt: float) -> float:
	if speed <= 0.0:
		return length
	return minf(length, maxf(front, 0.0) + speed * maxf(dt, 0.0))


## The head of `line` up to `dist` along it (the same units), its last point interpolated on the
## segment the front stands on. The whole line when `dist` reaches its end; the first point alone
## for a front at the press.
static func cut(line: PackedVector2Array, dist: float) -> PackedVector2Array:
	if line.size() < 2:
		return line
	var out := PackedVector2Array([line[0]])
	var left := maxf(dist, 0.0)
	for i in range(1, line.size()):
		var seg := line[i - 1].distance_to(line[i])
		if seg >= left:
			if left > 0.0:
				out.append(line[i - 1].lerp(line[i], left / seg) if seg > 0.0 else line[i])
			return out
		left -= seg
		out.append(line[i])
	return out
