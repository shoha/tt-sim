class_name CaveToolPane
extends VBoxContainer

## The Cave tool's pane (the Sculpt hub's Cave tab; CaveTool): wrapped gesture hint, cave mouth
## dimensions (width, depth, arch height), and a non-destructive Cutaway View toggle synced with
## GameMap. Built in code; every interactive Control is named.

signal params_changed(width: float, depth: float, arch_height: float)
signal cutaway_toggled(enabled: bool)

const HINT := "Click or drag into a hillside to carve a cave mouth and overhang."
const HINT_MORE := (
	"Drag from the entrance into the slope to aim the chamber. Press Q or E to turn, Shift + scroll"
	+ " or [ and ] to size the mouth, and right-click or Delete over a cave to remove it."
)

var width_row: PropertyRow
var depth_row: PropertyRow
var arch_row: PropertyRow
var cutaway_tabs: SegmentedTabs


func _init() -> void:
	name = "CavePane"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme_type_variation = &"BoxContainerSnug"
	var header := MenuHeader.new()
	header.name = "CaveHeader"
	var tool := ToolRegistry.find(CaveTool.ID)
	header.setup(tool.label, tool.summary)
	add_child(header)
	add_child(AuthoringChrome.help_label("CaveHint", HINT))
	add_child(AuthoringChrome.more_foldout("CaveHintMore", HINT_MORE))

	width_row = _slider(
		"CaveWidthRow", "Mouth width", MapCaveIO.MIN_WIDTH_M, MapCaveIO.MAX_WIDTH_M, 0.2, 4.6
	)
	depth_row = _slider(
		"CaveDepthRow", "Chamber depth", MapCaveIO.MIN_DEPTH_M, MapCaveIO.MAX_DEPTH_M, 0.2, 6.4
	)
	arch_row = _slider(
		"CaveArchRow", "Arch height", MapCaveIO.MIN_ARCH_M, MapCaveIO.MAX_ARCH_M, 0.1, 2.9
	)
	var emit_params := func(_v: float) -> void:
		params_changed.emit(width_row.value, depth_row.value, arch_row.value)
	width_row.value_changed.connect(emit_params)
	depth_row.value_changed.connect(emit_params)
	arch_row.value_changed.connect(emit_params)
	add_child(width_row)
	add_child(depth_row)
	add_child(arch_row)

	cutaway_tabs = SegmentedTabs.new()
	cutaway_tabs.name = "CaveCutawayTabs"
	cutaway_tabs.add_tab(&"solid", "Show roofs", "Show cave overhang roofs in full")
	cutaway_tabs.add_tab(&"cutaway", "Cutaway view", "Hide overhang roofs without changing terrain")
	cutaway_tabs.select(&"solid")
	cutaway_tabs.tab_selected.connect(
		func(id: StringName) -> void: cutaway_toggled.emit(id == &"cutaway")
	)
	add_child(cutaway_tabs)


func set_values(width: float, depth: float, arch_height: float) -> void:
	width_row.set_value_no_signal(width)
	depth_row.set_value_no_signal(depth)
	arch_row.set_value_no_signal(arch_height)


func set_cutaway_state(enabled: bool) -> void:
	cutaway_tabs.select(&"cutaway" if enabled else &"solid")


static func _slider(
	node_name: String, label_text: String, lo: float, hi: float, step: float, initial: float
) -> PropertyRow:
	var row := PropertyRow.new()
	row.name = node_name
	row.label = label_text
	row.stacked = true
	row.min_value = lo
	row.max_value = hi
	row.step = step
	row.value = initial
	row.formatter = func(value: float) -> String: return "%.1f m" % value
	return row
