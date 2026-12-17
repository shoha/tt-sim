extends "res://tests/unit/library_transfer_case.gd"

## The asset pictures a partial library carries (LibraryPartialThumbs): the host re-encodes each
## kept asset's `thumb` into a small WebP at `assets/thumbs/<id>.webp` and names it in the
## partial's catalog; the picture survives the round trip (bundle, inspect, install) byte for byte
## and decodes on the client at the sent size; a picture over the caps, or an asset without one,
## travels without it and the client's tile draws the kind's icon; a hostile picture is refused.

const SPIRE_THUMB := "assets/thumbs/Crystal_Spire_v0.webp"
const SHARD_THUMB := "assets/thumbs/Crystal_Shard_v0.webp"


func _root() -> String:
	return "user://test_library_partial_thumbs"


func before_each() -> void:
	super.before_each()
	LibraryPartialThumbs.clear()
	AssetThumbnails.clear()


func after_all() -> void:
	LibraryPartialThumbs.clear()
	AssetThumbnails.clear()
	super.after_all()


## The request for the spire map widened to the shard, so the partial keeps both pictured assets
## and the unpictured one.
func _request_all() -> Dictionary:
	var request := _request()
	(request["assets"] as Array).append(Tw.SHARD)
	(request["assets"] as Array).append(World.ALIEN_RUNTIME + "/Crystal_Unused_v0")
	return request


func _catalog_of(files: Dictionary) -> Dictionary:
	var parsed: Dictionary = JSON.parse_string(
		(
			(files["alienworld/" + LibraryPartial.CATALOG_FILE] as PackedByteArray)
			. get_string_from_utf8()
		)
	)
	var out := {}
	for entry: Dictionary in parsed["assets"]:
		out[String(entry["id"])] = entry
	return out


func _host_source(id: String) -> String:
	return String(_paths["alien"]).path_join("assets/thumbs/%s.png" % id)


func test_the_encode_crops_the_border_fits_the_side_and_keeps_the_alpha() -> void:
	var source := Image.load_from_file(_host_source("Crystal_Spire_v0"))
	var data := LibraryPartialThumbs.encode_image(source)
	assert_eq(LibraryPartialThumbs.picture_problem(data), "", "a sendable WebP")
	var picture := Image.new()
	assert_eq(picture.load_webp_from_buffer(data), OK)
	# The visible disc is 96 x 160 px on a 256 px canvas: cropped with a 4 px margin, then fitted.
	assert_eq(maxi(picture.get_width(), picture.get_height()), LibraryPartialThumbs.SIDE)
	assert_lt(picture.get_width(), picture.get_height(), "the tall shape stays tall")
	assert_lt(picture.get_pixel(0, 0).a, 0.05, "the margin is transparent")
	var center := picture.get_pixel(picture.get_width() / 2, picture.get_height() / 2)
	assert_gt(center.a, 0.95, "the shape is opaque")
	assert_almost_eq(center.b, 0.85 * 0.9, 0.12, "and keeps its color")
	assert_eq(LibraryPartialThumbs.encode_image(source), data, "the encode is deterministic")
	assert_lt(data.size(), 8 * 1024, "small: %d bytes" % data.size())
	gut.p("a 160 px picture: %d bytes" % data.size())


func test_a_thumb_survives_the_round_trip_byte_for_byte() -> void:
	var request := _request_all()
	var host := _host_served()
	var files := _bundle_files(request, host)
	var catalog := _catalog_of(files)
	assert_eq(catalog["Crystal_Spire_v0"].get("thumb"), SPIRE_THUMB)
	assert_eq(catalog["Crystal_Shard_v0"].get("thumb"), SHARD_THUMB)
	assert_false(catalog["Crystal_Unused_v0"].has("thumb"), "no source picture, no thumb")
	var sent: PackedByteArray = files["alienworld/" + SPIRE_THUMB]
	assert_eq(sent, LibraryPartialThumbs.encode_file(_host_source("Crystal_Spire_v0")))
	_become_client()
	var made := LibraryTransfer.verify_and_install(LibraryPartial.encode(files), _ctx())
	assert_true(made["ok"], str(made["errors"]))
	var kept := _installed_path("alienworld").path_join(SPIRE_THUMB)
	assert_eq(FileAccess.get_file_as_bytes(kept), sent, "written as sent")
	var texture := AssetThumbnails.texture(kept)
	assert_not_null(texture, "the client decodes it")
	if texture != null:
		assert_eq(maxi(texture.get_width(), texture.get_height()), LibraryPartialThumbs.SIDE)


func test_the_quote_counts_the_pictures_and_the_bundle_encodes_once() -> void:
	var request := _request_all()
	var host := _host_served()
	var quote: Dictionary = await LibraryPartialThumbs.quote_async(request, host)
	assert_eq(LibraryPartialThumbs.stats["encodes"], 2, "the quote encodes the two pictures")
	var files := _bundle_files(request, host)
	assert_eq(LibraryPartialThumbs.stats["encodes"], 2, "the bundle reuses them")
	assert_eq(LibraryPartialThumbs.stats["sync_encodes"], 0)
	var total := 0
	for data: PackedByteArray in files.values():
		total += data.size()
	assert_eq(quote["bytes"], total, "the quote is the bundle's size, pictures included")
	assert_eq(LibraryTransfer.quote(request, host), quote, "the plain quote reads the same cache")


func test_a_bundle_without_a_quote_encodes_on_the_main_thread_as_a_fallback() -> void:
	var files := _bundle_files(_request_all(), _host_served())
	assert_eq(LibraryPartialThumbs.stats["sync_encodes"], 2)
	assert_true(files.has("alienworld/" + SPIRE_THUMB))


func test_a_picture_over_the_cap_travels_without_its_thumb() -> void:
	LibraryPartialThumbs.byte_cap = 64
	var files := _bundle_files(_request_all(), _host_served())
	var catalog := _catalog_of(files)
	assert_false(catalog["Crystal_Spire_v0"].has("thumb"))
	assert_false(files.has("alienworld/" + SPIRE_THUMB))
	_become_client()
	var made := LibraryTransfer.verify_and_install(files, _ctx())
	assert_true(made["ok"], str(made["errors"]))


func test_the_library_budget_is_spent_in_catalog_order() -> void:
	var one := LibraryPartialThumbs.encode_file(_host_source("Crystal_Spire_v0")).size()
	LibraryPartialThumbs.library_cap = one
	var catalog := _catalog_of(_bundle_files(_request_all(), _host_served()))
	assert_eq(catalog["Crystal_Spire_v0"].get("thumb"), SPIRE_THUMB, "first in the catalog")
	assert_false(catalog["Crystal_Shard_v0"].has("thumb"), "past the budget")


func test_the_clients_tiles_draw_the_pictures_and_the_icon_for_an_asset_without_one() -> void:
	var request := _request_all()
	var host := _host_served()
	var files := _bundle_files(request, host)
	_become_client()
	assert_true(LibraryTransfer.verify_and_install(files, _ctx())["ok"])
	var folder := _installed_path("alienworld")
	var context := {"library": "alienworld", "catalog": _catalog_of(files), "folder": folder}
	var records := DesignerCatalog.groups(LibraryQuery.candidates(context))
	assert_eq(records.size(), 3)
	for record in records:
		var tile := DesignerAssetTile.new()
		add_child_autofree(tile)
		tile.setup(record)
		var pictured := String(record["name"]) != "Crystal_Unused_v0"
		assert_eq(tile.has_picture(), pictured, "%s: %s" % [record["name"], record["thumb"]])
	await get_tree().process_frame  # both draw paths run without an error


func test_the_client_refuses_a_hostile_picture() -> void:
	var files := _bundle_files(_request_all(), _host_served())
	var path := "alienworld/" + SPIRE_THUMB
	# Over the per-picture cap.
	var big := files.duplicate()
	var padded: PackedByteArray = (files[path] as PackedByteArray).duplicate()
	padded.resize(LibraryPartialThumbs.MAX_BYTES + 1)
	big[path] = padded
	_expect_refused(big, LibraryPartial.E_CAPS)
	# Not a WebP.
	var junk := files.duplicate()
	junk[path] = "not a picture at all, just words".to_utf8_buffer()
	_expect_refused(junk, LibraryPartial.E_CAPS)
	# A catalog thumb that points anywhere but its fixed path.
	var moved := files.duplicate()
	var catalog: Dictionary = JSON.parse_string(
		(
			(files["alienworld/" + LibraryPartial.CATALOG_FILE] as PackedByteArray)
			. get_string_from_utf8()
		)
	)
	for entry: Dictionary in catalog["assets"]:
		if entry["id"] == "Crystal_Spire_v0":
			entry["thumb"] = "library.json"
	moved["alienworld/" + LibraryPartial.CATALOG_FILE] = LibraryPartial.json_bytes(catalog)
	_expect_refused(moved, LibraryPartial.E_INVALID)


func test_a_named_picture_that_did_not_arrive_is_a_warning_and_the_icon_draws() -> void:
	var files := _bundle_files(_request_all(), _host_served())
	files.erase("alienworld/" + SPIRE_THUMB)
	_become_client()
	var split := LibraryPartial.split_libraries(files)
	var checked := LibraryPartial.inspect(split["alienworld"], _expect())
	assert_true(checked["ok"], str(checked["errors"]))
	var warned := (checked["warnings"] as Array).any(
		func(text: Variant) -> bool: return "Crystal_Spire_v0" in String(text)
	)
	assert_true(warned, str(checked["warnings"]))


## The channel's path for a library of 60 pictured assets: the quote encodes them on workers while
## the main thread keeps its frames, and the bundle a frame later reads them cached. Each of RUNS
## cold runs must encode all 61 pictures on workers and none on the main thread, and the quote must
## wait at least one frame (a quote that blocked until the workers finished would wait none).
##
## The frame bound is relative to the machine's own frame gaps, so a loaded machine does not move
## it. Before each cold transfer the test times IDLE_FRAMES frames with nothing running and keeps
## the longest gap of all runs together; the longest frame while the workers encode, of the best
## run, must stay under IDLE_MULT times that, and never under the floor (FRAME_FLOOR_US, scaled by
## TimingBudget). The idle gaps carry whatever the scheduler does to the main thread: on a quiet
## machine they are the headless frame pacing, about 6.9 ms, so the bound is the floor, 20 ms; with
## 24 busy threads beside the run the scheduler takes the main thread for a timeslice of about
## 32 ms inside a frame, in the idle stretches and in the encode alike, and the bound grows with it
## (an absolute 14 ms bound failed 4 of 5 such runs, with the best run's longest gap 19 to 41 ms).
## A main thread that blocked on the workers makes one frame as long as the encode, 75 ms and more
## on a quiet machine (sixty encodes in one frame would be 50 to 300 ms), well over the bound. The
## stretch after the last frame, where the cache is filled and the second quote made, counts as a
## frame: a wait for the workers inside the last frame lands in it.
## The time any one frame spends in the pictures' code is bounded absolutely: it does not move with
## load (0.5 to 1.1 ms quiet, 0.8 to 1.1 ms under 24 busy threads; the sixty files' modified times
## read there would add about 1.6 ms). The best run of each measure is taken, since the scheduler
## can take the main thread for a tick inside any one stretch. The quote's own two passes, about
## 55 ms each for this library in LibraryTransfer.quote outside the pictures, are printed, not
## bounded.
func test_sixty_pictures_are_encoded_off_the_main_thread() -> void:
	const RUNS := 3
	const IDLE_FRAMES := 40
	const IDLE_MULT := 2.0
	const FRAME_FLOOR_US := 20000.0
	const PICTURES_BASE_US := 2000.0
	var ids := _add_pictured_assets(60)
	var request := _request()
	for id in ids:
		(request["assets"] as Array).append(World.ALIEN_RUNTIME + "/" + id)
	var host := _host_served()
	var frame := INF
	var spent := INF
	var idle := 0.0
	var run := {}
	for n in RUNS:
		idle = maxf(idle, await _idle_longest_gap(IDLE_FRAMES))
		run = await _cold_transfer(request, host)
		var stats: Dictionary = run["stats"]
		var reply: Dictionary = run["reply"]
		assert_true(reply["ok"], str(reply))
		assert_eq(stats["encodes"], 61, "the spire's picture and the sixty, on workers")
		assert_eq(stats["sync_encodes"], 0, "none on the main thread")
		var gaps: Array = run["gaps"]
		assert_gt(gaps.size(), 1, "the main thread kept its frames while the workers encoded")
		var longest := float(gaps.slice(1).max())
		var share := float(stats["main_usec_max"])
		var line := "run %d: %d frames, longest %.2f ms, pictures %.3f ms, quotes %.1f, %.1f ms"
		var shown := [n, gaps.size() - 1, longest / 1e3, share / 1e3, gaps[0] / 1e3, gaps[-1] / 1e3]
		gut.p(line % shown)
		frame = minf(frame, longest)
		spent = minf(spent, share)
	var floor_us := TimingBudget.limit(FRAME_FLOOR_US)
	var bound := maxf(floor_us, IDLE_MULT * idle)
	var kept := "best frame %.2f ms against %.2f ms (idle longest gap %.2f ms x %s, floor %.2f ms)"
	var kept_shown := [frame / 1e3, bound / 1e3, idle / 1e3, IDLE_MULT, floor_us / 1e3]
	gut.p("best of %d: %s, pictures %.3f ms" % [RUNS, kept % kept_shown, spent / 1e3])
	assert_lt(frame, bound, "the longest frame while the workers encode: " + kept % kept_shown)
	assert_lt(spent, TimingBudget.limit(PICTURES_BASE_US), TimingBudget.describe(PICTURES_BASE_US))
	var files: Dictionary = LibraryPartial.decode(run["bytes"])["files"]
	var total := 0
	for data: PackedByteArray in files.values():
		total += data.size()
	assert_eq(run["reply"]["bytes"], total, "the quote is still the bundle's size")
	var source := String(_paths["alien"]).path_join("assets/thumbs/%s.png" % ids[0])
	assert_eq(
		files["alienworld/" + LibraryPartialThumbs.wire_path(ids[0])],
		LibraryPartialThumbs.encode_source(source),
		"a worker's bytes are a main-thread encode's"
	)


## The longest main-thread gap in usec between `frames` consecutive frames with nothing running:
## the frame pacing plus whatever the scheduler takes from this process.
func _idle_longest_gap(frames: int) -> float:
	await get_tree().process_frame
	var last := Time.get_ticks_usec()
	var longest := 0
	for _i in frames:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		longest = maxi(longest, now - last)
		last = now
	return float(longest)


## One transfer from an empty picture cache: the quote, timing the main thread's frames while it
## runs, then the bundle a frame later. Returns {reply, bytes, stats (LibraryPartialThumbs.stats
## after the bundle), gaps: the main thread's stretches in usec from the call to the reply, frame to
## frame (the first holds the quote's collecting pass, the rest are the frames while the workers
## encode, the last also holds the filled cache and the second quote)}.
func _cold_transfer(request: Dictionary, host: Variant) -> Dictionary:
	LibraryPartialThumbs.clear()
	var clock := {"last": Time.get_ticks_usec(), "gaps": []}
	var tick := func() -> void:
		var now := Time.get_ticks_usec()
		(clock["gaps"] as Array).append(now - int(clock["last"]))
		clock["last"] = now
	get_tree().process_frame.connect(tick)
	var reply: Dictionary = await LibraryPartialThumbs.quote_async(request, host)
	get_tree().process_frame.disconnect(tick)
	tick.call()  # the stretch from the last frame to the reply (the cache filled, the second quote)
	await get_tree().process_frame  # the stream is asked for after the player's answer
	var bytes := LibraryTransfer.build_bundle(request, host)
	return {
		"reply": reply,
		"bytes": bytes,
		"stats": LibraryPartialThumbs.stats.duplicate(),
		"gaps": clock["gaps"],
	}


## Adds `count` rock assets to the host's alienworld, each with a GLB and a copy of the spire's
## 256 px picture under its own name (so each is encoded on its own). Returns their ids.
func _add_pictured_assets(count: int) -> Array[String]:
	var alien: String = _paths["alien"]
	var picture := FileAccess.get_file_as_bytes(_host_source("Crystal_Spire_v0"))
	var ids: Array[String] = []
	var entries: Array = []
	for n in count:
		var id := "Crystal_Extra%02d_v0" % n
		var relative := "assets/rock/%s.glb" % id
		World.write_glb(alien.path_join(relative), id + "_LOD0")
		var glb := FileAccess.get_file_as_bytes(alien.path_join(relative))
		World.write_bytes(alien.path_join("assets/thumbs/%s.png" % id), picture)
		(
			entries
			. append(
				{
					"id": id,
					"category": "rock",
					"wind_category": "",
					"size_class": "small",
					"dimensions_m": [1.0, 1.0, 1.0],
					"file": relative,
					"node": id + "_LOD0",
					"bytes": glb.size(),
					"sha256": World.sha256_of(glb),
					"thumb": "assets/thumbs/%s.png" % id,
				}
			)
		)
		ids.append(id)
	World.edit_json(
		alien.path_join(LibraryPartial.CATALOG_FILE),
		func(catalog: Dictionary) -> void: (catalog["assets"] as Array).append_array(entries)
	)
	return ids


## A whole (every catalog asset), a partial (the widened spire map) and a delta (one asset, its
## surfaces held) request against the host's alienworld (`partial` is made before the host serves:
## _request() turns the registry into the client's).
func _three_requests(partial: Dictionary, host: Dictionary) -> Dictionary:
	var read: Dictionary = LibraryRegistry.scanned(String(host["alienworld"]["folder"]))["read"]
	var whole := partial.duplicate(true)
	var biome := String(whole["assets"][0]).get_slice("/", 0)
	whole["assets"] = (read["catalog"] as Dictionary).keys().map(
		func(local: String) -> String: return biome + "/" + local
	)
	var delta := partial.duplicate(true)
	delta["assets"] = [partial["assets"][0]]
	delta["held_surfaces"] = LibraryPartial.select(read, partial)["surfaces"]
	return {"whole": whole, "partial": partial, "delta": delta}


## The served table with alienworld's folder spelled so the registry's scan does not match it:
## the quote reads the folder from disk instead of taking the registry's scan.
func _unscanned(host: Dictionary) -> Dictionary:
	var out := host.duplicate(true)
	var folder := String(host["alienworld"]["folder"])
	out["alienworld"]["folder"] = ProjectSettings.globalize_path(folder)
	assert_ne(String(out["alienworld"]["folder"]), folder, "a second spelling of the folder")
	return out


func test_the_async_quote_equals_the_plain_quote_and_a_quote_read_from_disk() -> void:
	var partial := _request_all()
	var host := _host_served()
	var requests := _three_requests(partial, host)
	for name: String in requests:
		var reply: Dictionary = await LibraryPartialThumbs.quote_async(requests[name], host)
		assert_true(reply["ok"], name)
		assert_eq(reply, LibraryTransfer.quote(requests[name], host), name + ": the plain quote")
		assert_eq(
			reply,
			LibraryTransfer.quote(requests[name], _unscanned(host)),
			name + ": the quote that reads the folder"
		)
	var whole := LibraryTransfer.quote(requests["whole"], host)
	assert_eq(
		int(whole["libraries"][0]["assets"]),
		(requests["whole"]["assets"] as Array).size(),
		"the whole request keeps every asset"
	)


func test_an_async_quote_reads_a_library_folder_once_and_a_scanned_one_never() -> void:
	var request := _request_all()
	var host := _host_served()
	var before := LibraryTransfer.disk_reads
	await LibraryPartialThumbs.quote_async(request, host)
	assert_eq(LibraryTransfer.disk_reads - before, 0, "the registry's scan serves a scanned folder")
	before = LibraryTransfer.disk_reads
	LibraryPartialThumbs.clear()
	var reply: Dictionary = await LibraryPartialThumbs.quote_async(request, _unscanned(host))
	assert_true(reply["ok"])
	assert_eq(LibraryPartialThumbs.stats["encodes"], 2, "both passes ran: the pictures encoded")
	assert_eq(LibraryTransfer.disk_reads - before, 1, "two passes, one read of the folder")


func test_a_quote_sees_a_catalog_edited_after_the_scan() -> void:
	var request := _request_all()
	var host := _host_served()
	var first := LibraryTransfer.quote(request, host)
	var alien := String(_paths["alien"])
	# The modified time has a resolution of a second: move it on before the edit is checked.
	var stamp := FileAccess.get_modified_time(alien.path_join(LibraryPartial.CATALOG_FILE))
	while Time.get_unix_time_from_system() <= stamp + 1:
		OS.delay_msec(100)
	World.edit_json(
		alien.path_join(LibraryPartial.CATALOG_FILE),
		func(catalog: Dictionary) -> void:
			for entry: Dictionary in catalog["assets"]:
				if String(entry.get("id", "")) == "Crystal_Spire_v0":
					entry["name"] = "Crystal Spire, renamed after the scan"
	)
	var before := LibraryTransfer.disk_reads
	var second := LibraryTransfer.quote(request, host)
	assert_eq(LibraryTransfer.disk_reads - before, 1, "a stale scan is not used")
	assert_ne(second, first, "the quote describes the edited catalog")


func test_a_protocol_1_request_is_refused() -> void:
	var request := _request()
	request["protocol"] = 1
	assert_string_contains(LibraryPartial.request_problem(request), "protocol 1 is not 2")


func _expect() -> Dictionary:
	return {
		"id": "alienworld",
		"wanted_version": "0.3.1",
		"official_ids": ["core"],
		"surfaces": PaletteLibrary.get_palette(_paths["base"])["surfaces"],
		"dependencies": {},
	}


func _expect_refused(files: Dictionary, code: String) -> void:
	_become_client()
	var made := LibraryTransfer.verify_and_install(files, _ctx())
	assert_false(made["ok"], "refused")
	assert_has(_codes(made), code, str(made["errors"]))
	assert_false(_has_dir(_installed_path("alienworld")), "nothing written")
