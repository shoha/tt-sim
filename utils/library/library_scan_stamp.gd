class_name LibraryScanStamp
extends RefCounted

## What LibraryRegistry keeps of a scanned folder beside its read, so a later reader can use the
## scan instead of reading the folder again (LibraryRegistry.scanned; card quote-perf: the host's
## transfer quote read core-sized text again for about 150 ms of main-thread time a pass).
##
## A scan records each file's size and a stamp: the modified times of the files a library is
## edited through (library.json, the catalog and the biome-defs, a stat each, about 27 us on
## Windows). A scan whose stamp still matches describes the folder as it is; a GLB or picture
## replaced without touching those files is not seen, as everywhere else that reads the scan (the
## palette, the served hash), until the next LibraryRegistry.refresh().


## {sizes: {relative path: bytes} of each file that opens, bytes: their sum, stamped: the files the
## stamp covers, stamp} for the library folder `folder` with the listing `files`.
static func of(folder: String, files: Array) -> Dictionary:
	var sizes := {}
	var total := 0
	var stamped: Array[String] = []
	for item: Variant in files:
		var relative := String(item)
		var file := FileAccess.open(folder.path_join(relative), FileAccess.READ)
		if file != null:
			sizes[relative] = file.get_length()
			total += file.get_length()
			file.close()
		if _edited_through(relative):
			stamped.append(relative)
	return {"sizes": sizes, "bytes": total, "stamped": stamped, "stamp": stamp_of(folder, stamped)}


## True when the scan `entry` (a dictionary of() was merged into) still matches its folder.
static func matches(entry: Dictionary) -> bool:
	if not entry.has("stamp"):
		return false
	return String(entry["stamp"]) == stamp_of(String(entry["folder"]), entry["stamped"])


## The modified times of `files` (relative to `folder`), one text.
static func stamp_of(folder: String, files: Array) -> String:
	var parts := PackedStringArray()
	for relative: Variant in files:
		parts.append(str(FileAccess.get_modified_time(folder.path_join(String(relative)))))
	return ",".join(parts)


static func _edited_through(relative: String) -> bool:
	return (
		relative == LibraryRegistry.LIBRARY_FILE
		or relative == LibraryRegistry.CATALOG_FILE
		or relative.begins_with(LibraryRegistry.BIOME_DIR + "/")
	)
