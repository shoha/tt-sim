## Writes Urbanist-Text.ttf: Urbanist with the figures 0-9 taken out of its character map (card
## ui-type-digits, 2026-12-01). Urbanist's 1 is a nearly bare stem that reads as an l at caption
## size ("F11" read "Fll", "1 of 4" read "l of 4"), and the font has no alternate 1 (no ss01-ss05,
## cv01, cv02 or salt). A theme font built on this file finds no glyph for a digit, so Godot's
## fallback chain draws every figure from the next font (Inter, whose 1 has a flag) while the
## letters stay Urbanist: every Label, Button and draw_string gets the fix with no per-label work.
##
## Only the cmap table changes. It is rebuilt as one format 12 subtable (Windows, Unicode full)
## from the characters and glyph indices Godot reads from the source, minus the digits; every other
## table (glyf, gvar, GSUB, GPOS, name, ...) is copied byte for byte, so outlines, kerning and the
## weight axis are the original's. head.checkSumAdjustment is left stale, which FreeType ignores.
## Urbanist's OFL declares no Reserved Font Name, so a modified copy may keep its name.
##
## Run after replacing Urbanist-Variable.ttf, then import:
##   godot --headless --path <project> --script res://tools/fonts/urbanist_text_font.gd
extends SceneTree

const SOURCE := "res://assets/fonts/urbanist/Urbanist-Variable.ttf"
const OUT := "res://assets/fonts/urbanist/Urbanist-Text.ttf"
const INTER := "res://assets/fonts/Inter-VariableFont_opsz,wght.ttf"
const DIGITS := "0123456789"


func _init() -> void:
	var src := FileAccess.get_file_as_bytes(SOURCE)
	var font := FontFile.new()
	font.data = src
	var out := rebuild(src, cmap_without(font, DIGITS))
	var file := FileAccess.open(ProjectSettings.globalize_path(OUT), FileAccess.WRITE)
	file.store_buffer(out)
	file.close()
	print("wrote %s: %d bytes (source %d)" % [OUT, out.size(), src.size()])
	check(src, out)
	quit()


## A cmap table mapping every character `font` supports except those in `drop`, as one format 12
## subtable of sequential groups (a run of characters on a run of glyph indices).
static func cmap_without(font: FontFile, drop: String) -> PackedByteArray:
	var codes: Array[int] = []
	for ch in font.get_supported_chars():
		if not drop.contains(ch):
			codes.append(ch.unicode_at(0))
	codes.sort()
	var groups: Array[Vector3i] = []
	for code in codes:
		var glyph := font.get_glyph_index(16, code, 0)
		if glyph == 0:
			continue
		if not groups.is_empty():
			var last := groups[-1]
			if code == last.y + 1 and glyph == last.z + (code - last.x):
				groups[-1] = Vector3i(last.x, code, last.z)
				continue
		groups.append(Vector3i(code, code, glyph))
	var sub := PackedByteArray()
	_put16(sub, 12)
	_put16(sub, 0)
	_put32(sub, 16 + 12 * groups.size())
	_put32(sub, 0)
	_put32(sub, groups.size())
	for g in groups:
		_put32(sub, g.x)
		_put32(sub, g.y)
		_put32(sub, g.z)
	var table := PackedByteArray()
	_put16(table, 0)
	_put16(table, 1)
	_put16(table, 3)
	_put16(table, 10)
	_put32(table, 12)
	table.append_array(sub)
	return table


## `src` with its cmap table replaced by `cmap`: the same directory order, each table re-laid on a
## four-byte boundary with its offset, length and checksum updated.
static func rebuild(src: PackedByteArray, cmap: PackedByteArray) -> PackedByteArray:
	var count := _u16(src, 4)
	var tables: Array[PackedByteArray] = []
	var tags: Array[PackedByteArray] = []
	for i in count:
		var rec := 12 + 16 * i
		var tag := src.slice(rec, rec + 4)
		var off := _u32(src, rec + 8)
		tags.append(tag)
		var body := src.slice(off, off + _u32(src, rec + 12))
		tables.append(cmap if tag.get_string_from_ascii() == "cmap" else body)
	var out := src.slice(0, 12)
	var data := PackedByteArray()
	var at := 12 + 16 * count
	for i in count:
		var body := tables[i]
		out.append_array(tags[i])
		_put32(out, _checksum(body))
		_put32(out, at + data.size())
		_put32(out, body.size())
		data.append_array(body)
		while data.size() % 4 != 0:
			data.append(0)
	out.append_array(data)
	return out


## Prints whether the written font lost exactly the digits, and which font each glyph of "F11 of 4"
## comes from in a chain of the new file with Inter behind it.
static func check(src: PackedByteArray, out: PackedByteArray) -> void:
	var before := FontFile.new()
	before.data = src
	var after := FontFile.new()
	after.data = out
	var counts := [before.get_supported_chars().length(), after.get_supported_chars().length()]
	print("chars: %d -> %d" % counts)
	var has := [after.has_char(0x31), after.has_char(0x46), after.has_char(0x20)]
	print("has 1: %s, has F: %s, has space: %s" % has)
	var text := FontVariation.new()
	text.base_font = after
	text.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): 600.0}
	var digits := FontVariation.new()
	digits.base_font = load(INTER)
	text.fallbacks = [digits]
	var line := TextLine.new()
	line.add_string("F11 of 4", text, 14)
	var ts := TextServerManager.get_primary_interface()
	var rid_text: RID = text.get_rids()[0]
	var faces := ""
	for glyph in ts.shaped_text_get_glyphs(line.get_rid()):
		faces += "U" if glyph.font_rid == rid_text else "I"
	print("faces of 'F11 of 4': %s (U Urbanist, I Inter)" % faces)


static func _checksum(body: PackedByteArray) -> int:
	var sum := 0
	var i := 0
	while i < body.size():
		var word := 0
		for k in 4:
			word = (word << 8) | (body[i + k] if i + k < body.size() else 0)
		sum = (sum + word) & 0xFFFFFFFF
		i += 4
	return sum


static func _u16(b: PackedByteArray, at: int) -> int:
	return (b[at] << 8) | b[at + 1]


static func _u32(b: PackedByteArray, at: int) -> int:
	return (b[at] << 24) | (b[at + 1] << 16) | (b[at + 2] << 8) | b[at + 3]


static func _put16(out: PackedByteArray, v: int) -> void:
	out.append((v >> 8) & 0xFF)
	out.append(v & 0xFF)


static func _put32(out: PackedByteArray, v: int) -> void:
	_put16(out, (v >> 16) & 0xFFFF)
	_put16(out, v & 0xFFFF)
