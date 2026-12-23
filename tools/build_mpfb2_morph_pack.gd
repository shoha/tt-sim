extends SceneTree

## Launcher for the reproducible offline MPFB2 sparse board-pack builder.
## Invokes the implementation after autoloads initialize (AGENTS.md "--script tools are launchers"):
##   /Applications/Godot.app/Contents/MacOS/Godot --headless --path . \
##       --script res://tools/build_mpfb2_morph_pack.gd


func _initialize() -> void:
	var runner: Variant = load("res://tools/build_mpfb2_morph_pack_run.gd").new()
	var err: int = int(runner.call("run"))
	quit(err)
