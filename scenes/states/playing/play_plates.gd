class_name PlayPlates
extends ScrollContainer

## The play HUD's people (UI mix card 5, plan 2026-11-30-ui-mix-build "Play"): under the map name
## pebble, one Plate per player at the table (a seat disc with the initial, the name, "host" or
## "you" in soft words), then an Unowned plate for the tokens no player controls. Your own plate
## is open with your tokens nested, each row a face (TokenPictures, the map pins' own pictures) and
## the token's name; every other plate is closed to its count chip and a chevron, and opens on a
## click. It replaces the token roster drawer and carries its behaviour: a token row finds the
## token (the host centres the camera and pulses it, and the TokenFocusMarker rings it), hovering a
## row lights the token, a right click opens the token's own menu, a player never sees what the GM
## hid (TokenRosterModel, G14) and the GM sees it marked, duplicate names are numbered.
##
## Model. PlayPlatesModel groups TokenRosterModel's rows by owner through the CONTROL grants read
## through the session's players (`party`). The plates rebuild on events only (request_refresh:
## a token added or removed, a grant, a rename, a player arriving or leaving), coalesced to one
## rebuild a frame, never in _process. A face that is still being drawn is asked for again by a
## one-shot timer that stops once every face is in, so at rest the column costs nothing. Every
## plate is Plate.WIDTH wide; your own plate caps its rows with "and N more". Past COMPRESS_AT
## plates the gap between them tightens, and the column scrolls (ScrollBarFade) once it is taller
## than the room the host gives it (fit_height).

## A token row was pressed: the host centres the camera on `token` and pulses it.
signal token_chosen(token: BoardToken)
## A token row's right click: the host opens the token's menu at `at` (screen pixels).
signal menu_requested(token: BoardToken, at: Vector2)

## How long a picked token stays ringed after its row was pressed.
const MARK_S := 2.4
## A token row's face disc: 30 canvas units, about 28 px at 720 as the mock (round 7; the
## PlateRowFace variation's icon_max_width is 30 too, so the row reserves all of it).
const FACE := 30.0
const FACE_POINTS := 28
## Past this many plates the gap tightens (PlatesColumn to PlatesColumnTight, the theme's).
const COMPRESS_AT := 8
## How often a face still being drawn is asked for again.
const FACE_RETRY_S := 0.4

static var _spacer_texture: Texture2D = null

## Marks the picked and hovered token on the board; the host gives it (it lies under the HUD).
var focus_marker: TokenFocusMarker = null
## Where faces come from; the host gives it.
var pictures: TokenPictures = null

var _source: Callable = Callable()
var _is_gm: Callable = Callable()
## Returns {"players": RoomModel.players(), "order": seat order, "owners": network id -> session
## ids, "solo": bool, "solo_name": String}; reads NetworkManager unless a test sets it.
var _party: Callable = Callable()
var _plates: Array[Dictionary] = []
var _plate_nodes: Array[Plate] = []
var _open: Dictionary = {}  ## plate id -> the open state a click chose
var _signature := ""
var _pending := false
var _missing_faces := 0
var _hovered: BoardToken = null
var _max_height := 0.0
var _column: VBoxContainer
var _face_timer: Timer
var _mark_timer: Timer


func _init() -> void:
	name = "PlayPlates"
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	mouse_filter = Control.MOUSE_FILTER_PASS
	_column = VBoxContainer.new()
	_column.name = "Column"
	_column.theme_type_variation = &"PlatesColumn"
	_column.resized.connect(_fit)
	add_child(_column)
	_face_timer = Timer.new()
	_face_timer.name = "FaceTimer"
	_face_timer.one_shot = true
	_face_timer.wait_time = FACE_RETRY_S
	_face_timer.timeout.connect(_redraw_faces)
	add_child(_face_timer)
	_mark_timer = Timer.new()
	_mark_timer.name = "MarkTimer"
	_mark_timer.one_shot = true
	_mark_timer.wait_time = MARK_S
	_mark_timer.timeout.connect(_clear_mark)
	add_child(_mark_timer)


func _ready() -> void:
	ScrollBarFade.attach(self)


## Gives the column its table: `source` returns the BoardToken nodes, `is_gm` whether this peer
## is the GM (it lists hidden tokens, marked), `party` the session (see _party; empty: read
## NetworkManager).
func setup(source: Callable, is_gm: Callable, party: Callable = Callable()) -> void:
	_source = source
	_is_gm = is_gm
	_party = party
	request_refresh()


## Asks for one rebuild at the end of this frame (any number of events coalesce into it).
func request_refresh() -> void:
	if _pending:
		return
	_pending = true
	refresh.call_deferred()


## Reads the table again now: rebuilds the plates when who holds what changed, else redraws the
## faces in place.
func refresh() -> void:
	_pending = false
	if not _source.is_valid() or not is_inside_tree():
		return
	var is_gm: bool = _is_gm.is_valid() and bool(_is_gm.call())
	var rows := TokenRosterModel.rows(_source.call(), is_gm, Callable())
	var party: Dictionary = _party.call() if _party.is_valid() else read_party()
	_plates = PlayPlatesModel.plates(
		rows,
		party.get("players", [] as Array[Dictionary]),
		party.get("owners", {}),
		party.get("order", []),
		bool(party.get("solo", true)),
		str(party.get("solo_name", ""))
	)
	var signature := _signature_of(_plates)
	if signature != _signature:
		_signature = signature
		_rebuild()
	else:
		_redraw_faces()


## The room the host leaves the column (the canvas less the top and bottom pebbles): past it the
## column scrolls.
func fit_height(max_height: float) -> void:
	_max_height = max_height
	_fit()


## The plates on show (tests and probes).
func plate_nodes() -> Array[Plate]:
	return _plate_nodes


## The model's plates as last read (tests).
func plates() -> Array[Dictionary]:
	return _plates


## The session as NetworkManager has it: the players at the table, their seats in the order the
## session first listed them, and who controls each token (GameState's CONTROL grants by peer).
func read_party() -> Dictionary:
	var session: SessionChannel = NetworkManager.session
	if not NetworkManager.is_networked() or session == null:
		return {"solo": true, "solo_name": NetworkManager.get_player_name()}
	var summary := session.summary()
	var local_id := session.session_id_of(multiplayer.get_unique_id())
	var players := RoomModel.players(summary, local_id)
	var owners := {}
	for node in _source.call() if _source.is_valid() else []:
		var token := node as BoardToken
		if token == null or not is_instance_valid(token):
			continue
		var held: Array[String] = []
		for player in players:
			var peer := session.peer_for(String(player.id))
			if (
				peer > 0
				and GameState.has_token_permission(
					token.network_id, peer, TokenPermissions.Permission.CONTROL
				)
			):
				held.append(String(player.id))
		owners[token.network_id] = held
	return {
		"players": players,
		"order": (summary.get("players", {}) as Dictionary).keys(),
		"owners": owners,
		"solo": false,
	}


static func _signature_of(plates_now: Array[Dictionary]) -> String:
	var parts := PackedStringArray()
	for plate in plates_now:
		parts.append("%s|%s|%s|%s" % [plate.id, plate.name, plate.seat, plate.role])
		for row: Dictionary in plate.rows:
			parts.append(" %s|%s|%s" % [row["id"], row["display_name"], row["hidden"]])
	return "\n".join(parts)


func _rebuild() -> void:
	_clear_hover()
	for child in _column.get_children():
		_column.remove_child(child)
		child.queue_free()
	_plate_nodes.clear()
	_missing_faces = 0
	_column.theme_type_variation = (
		&"PlatesColumnTight" if _plates.size() > COMPRESS_AT else &"PlatesColumn"
	)
	for index in _plates.size():
		var data: Dictionary = _plates[index]
		var plate := Plate.new()
		plate.name = "Plate_%d" % index
		_column.add_child(plate)
		var names := PackedStringArray()
		for row: Dictionary in data.rows:
			var shown := String(row["display_name"])
			names.append(PlayWords.fmt(&"hidden_row", [shown]) if row["hidden"] else shown)
		plate.row_built.connect(_dress_row.bind(data))
		plate.setup(String(data.name), int(data.seat), String(data.role))
		plate.open = bool(_open.get(data.id, data.you))
		plate.set_tokens(names)
		plate.open_changed.connect(func(on: bool) -> void: _open[data.id] = on)
		plate.token_pressed.connect(_on_token_pressed.bind(data))
		_plate_nodes.append(plate)
	if _missing_faces > 0:
		_face_timer.start()


## A token row: room for the face at its left (Button.icon holds the space, the face is drawn over
## it as a disc), the hover light, the right click menu.
func _dress_row(index: int, row: Button, data: Dictionary) -> void:
	var token: BoardToken = data.rows[index]["token"]
	row.icon = _spacer()
	row.theme_type_variation = &"PlateRowFace"
	row.tooltip_text = PlayWords.fmt(&"find_tip", [data.rows[index]["display_name"]])
	row.draw.connect(_draw_face.bind(row, token))
	row.mouse_entered.connect(_on_row_hovered.bind(token))
	row.mouse_exited.connect(_clear_hover)
	row.focus_entered.connect(_on_row_hovered.bind(token))
	row.focus_exited.connect(_clear_hover)
	row.gui_input.connect(_on_row_input.bind(token))
	if pictures == null or pictures.texture_for(token) == null:
		_missing_faces += 1


## One transparent square the size of a face, made once and shared by every row.
static func _spacer() -> Texture2D:
	if _spacer_texture == null:
		var image := Image.create(int(FACE), int(FACE), false, Image.FORMAT_RGBA8)
		_spacer_texture = ImageTexture.create_from_image(image)
	return _spacer_texture


## Draws `token`'s face as a disc with the pebble's rim where the row's icon stands.
func _draw_face(row: Button, token: BoardToken) -> void:
	if not is_instance_valid(token):
		return
	var style := row.get_theme_stylebox(&"normal")
	var centre := Vector2(style.get_margin(SIDE_LEFT) + FACE * 0.5, row.size.y * 0.5)
	var radius := FACE * 0.5
	row.draw_circle(centre, radius, ThemeColors.of(self, ThemeColors.EDGE), true, -1.0, true)
	var atlas: Texture2D = pictures.atlas() if pictures != null else null
	var uv := pictures.uv_rect_of(token) if pictures != null else Rect2()
	if atlas == null or not uv.has_area():
		row.draw_circle(
			centre, radius - 1.5, ThemeColors.of(self, ThemeColors.SURFACE_INSET), true, -1.0, true
		)
		return
	var points := PackedVector2Array()
	var uvs := PackedVector2Array()
	for i in FACE_POINTS:
		var turn := TAU * float(i) / float(FACE_POINTS)
		var unit := Vector2(cos(turn), sin(turn))
		points.append(centre + unit * (radius - 1.5))
		uvs.append(uv.position + (unit * 0.5 + Vector2(0.5, 0.5)) * uv.size)
	row.draw_polygon(points, PackedColorArray([Color.WHITE]), uvs, atlas)


## Redraws the rows whose face was missing; asks again later while any still is.
func _redraw_faces() -> void:
	_missing_faces = 0
	for plate in _plate_nodes:
		if not is_instance_valid(plate):
			continue
		for row in plate.find_children("Token*", "Button", true, false):
			(row as Control).queue_redraw()
	for data in _plates:
		for row: Dictionary in data.rows:
			if pictures == null or pictures.texture_for(row["token"]) == null:
				_missing_faces += 1
	if _missing_faces > 0 and pictures != null and pictures.atlas() != null:
		_face_timer.start()


func _fit() -> void:
	_cap_full_lists()
	var want := _column.get_combined_minimum_size()
	var height := want.y if _max_height <= 0.0 else minf(want.y, _max_height)
	custom_minimum_size = Vector2(want.x, height)
	size = custom_minimum_size


## A plate showing its whole list (the GM's "and N more" opened) gets the column's room less what
## the rest of the column takes, so it scrolls inside itself, keeps its rounded foot, and every
## closed plate under it stays on the screen (round 7, G9). Stable: capping shrinks the column,
## whose resize lands here again with the same room.
func _cap_full_lists() -> void:
	if _max_height <= 0.0:
		return
	var lists := 0.0
	for plate in _plate_nodes:
		if is_instance_valid(plate) and plate.show_all:
			lists += plate.list_height()
	var rest := _column.get_combined_minimum_size().y - lists
	var room := maxf(_max_height - rest, Plate.ROW_H * 2.0)
	for plate in _plate_nodes:
		if is_instance_valid(plate):
			plate.max_list_height = room if plate.show_all else 0.0


func _on_token_pressed(index: int, data: Dictionary) -> void:
	var token: BoardToken = data.rows[index]["token"]
	if not is_instance_valid(token):
		return
	if focus_marker != null:
		focus_marker.set_selected(token)
	_mark_timer.start()
	token_chosen.emit(token)


func _on_row_input(event: InputEvent, token: BoardToken) -> void:
	var click := event as InputEventMouseButton
	if click == null or not click.pressed or click.button_index != MOUSE_BUTTON_RIGHT:
		return
	if is_instance_valid(token):
		get_viewport().set_input_as_handled()
		menu_requested.emit(token, click.global_position)


func _on_row_hovered(token: BoardToken) -> void:
	_clear_hover()
	if not is_instance_valid(token):
		return
	_hovered = token
	token.add_highlight()
	if focus_marker != null:
		focus_marker.set_hovered(token)


func _clear_hover() -> void:
	if _hovered != null and is_instance_valid(_hovered):
		_hovered.remove_highlight()
	_hovered = null
	if focus_marker != null:
		focus_marker.set_hovered(null)


func _clear_mark() -> void:
	if focus_marker != null:
		focus_marker.set_selected(null)


func _exit_tree() -> void:
	_clear_hover()
