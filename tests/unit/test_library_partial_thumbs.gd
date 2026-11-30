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
		(files["alienworld/" + LibraryPartial.CATALOG_FILE] as PackedByteArray).get_string_from_utf8()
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
	var centre := picture.get_pixel(picture.get_width() / 2, picture.get_height() / 2)
	assert_gt(centre.a, 0.95, "the shape is opaque")
	assert_almost_eq(centre.b, 0.85 * 0.9, 0.12, "and keeps its colour")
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
	var quote := LibraryTransfer.quote(request, host)
	assert_eq(LibraryPartialThumbs.stats["encodes"], 2, "the quote encodes the two pictures")
	var files := _bundle_files(request, host)
	assert_eq(LibraryPartialThumbs.stats["encodes"], 2, "the bundle reuses them")
	var total := 0
	for data: PackedByteArray in files.values():
		total += data.size()
	assert_eq(quote["bytes"], total, "the quote is the bundle's size, pictures included")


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
		(files["alienworld/" + LibraryPartial.CATALOG_FILE] as PackedByteArray).get_string_from_utf8()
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
