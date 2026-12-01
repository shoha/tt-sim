class_name PlayPlatesModel
extends RefCounted

## The play HUD's plates as plain data (UI mix card 5): one plate per player at the table, each
## holding the tokens that player controls by a CONTROL grant, then one Unowned plate for the tokens
## no player controls. Pure functions over the roster's rows, so the grouping is unit-tested.
##
## Model. The rows are TokenRosterModel.rows() as this peer sees them (a player's rows already
## leave out what the GM hid, G14; the GM's rows carry "hidden"). The players are
## RoomModel.players() ({"id", "name", "gm", "you"}, session ids). `owners` maps a token's network
## id to the session ids that control it (GameState's CONTROL grants read through the session's
## peer ids, on any peer);
## a token two players control sits on both plates. Your own plate comes first, then the others in
## the room's order (the GM, then by name), then Unowned when it holds anything. Alone at a table
## (no session) there is one plate, yours, holding every token.
##
## Seats. A player's seat colour is their index in `seat_order`, the session ids in the order the
## session first listed them (SessionChannel keeps a player who left with peer 0, so a rejoin with
## the same session id finds the same seat and the same colour).

## The id of the Unowned plate (no session id is empty).
const UNOWNED := ""
## The id of the one plate alone at a table.
const SOLO := "solo"


## The plates for `rows` among `players`, as {"id", "name", "seat", "role", "you", "gm", "rows"}.
## `solo`: no session, every row is yours on one plate named `solo_name`.
static func plates(
	rows: Array[Dictionary],
	players: Array[Dictionary],
	owners: Dictionary,
	seat_order: Array,
	solo: bool = false,
	solo_name: String = ""
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if solo:
		out.append(_plate(SOLO, solo_name, 0, true, true, rows.duplicate()))
		return out
	var ordered := players.duplicate()
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.you and not b.you)
	var unowned: Array[Dictionary] = []
	for row in rows:
		var held: Array = owners.get(String(row["id"]), [])
		if held.is_empty() or not _any_listed(held, players):
			unowned.append(row)
	for player: Dictionary in ordered:
		var mine: Array[Dictionary] = []
		for row in rows:
			if String(player.id) in owners.get(String(row["id"]), []):
				mine.append(row)
		var seat := seat_of(seat_order, String(player.id), out.size())
		out.append(_plate(String(player.id), String(player.name), seat, player.gm, player.you, mine))
	if not unowned.is_empty():
		out.append(_plate(UNOWNED, PlayWords.say(&"unowned"), -1, false, false, unowned))
	return out


## The seat of `session_id`: its place in `seat_order`, or `fallback` when it is not listed.
static func seat_of(seat_order: Array, session_id: String, fallback: int) -> int:
	var at := seat_order.find(session_id)
	return at if at >= 0 else fallback


## The soft words after a player's name: "host, you", "host", "you", or "".
static func role_words(gm: bool, you: bool) -> String:
	if gm and you:
		return PlayWords.say(&"host_you")
	if gm:
		return PlayWords.say(&"host")
	if you:
		return PlayWords.say(&"you")
	return ""


static func _plate(
	id: String, who: String, seat: int, gm: bool, you: bool, rows: Array[Dictionary]
) -> Dictionary:
	return {
		"id": id,
		"name": who,
		"seat": seat,
		"role": role_words(gm, you) if id != UNOWNED else "",
		"you": you,
		"gm": gm,
		"rows": rows,
	}


static func _any_listed(held: Array, players: Array[Dictionary]) -> bool:
	for player: Dictionary in players:
		if String(player.id) in held:
			return true
	return false
