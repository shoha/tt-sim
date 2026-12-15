@abstract
class_name SettingsQualityBase
extends RefCounted

## The start-up face of SettingsQuality, the Graphics tab's Quality row. SettingsMenu is on the
## start-up graph and makes the row by path when it opens, so it holds the row as this base: the
## menu and SettingsValues call refresh() and show_saved() through it, checked by the compiler,
## without the row's scripts joining the start-up compile (docs/systems/lazy_loading.md).


## Shows the preset the saved rows make and whether it was measured for this computer.
@abstract func show_saved(config: ConfigFile) -> void


## Re-reads the four rows' controls: selects the preset they make and shows or hides the note.
@abstract func refresh() -> void
