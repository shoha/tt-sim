extends "res://tests/gut_pre_run.gd"

## The pre-run hook of tests/.gutconfig_terra_off.json (the gate's second leg, with the
## terraforming core off; docs/systems/terraform.md "Tests"): the usual hook, and the project
## setting tt_sim/terrain/core set false for the run, so every test that leaves
## TerraCore.switch_override null (as after_each restores it) runs on the off path, which stays
## a supported path with its consumers tested. Not saved: the setting is set in memory only.
## The engine meta `gut_terra_off` marks the run (test_terra_session reads the switch's default
## on everywhere else).


func run() -> void:
	super.run()
	ProjectSettings.set_setting(TerraCore.SWITCH_SETTING, false)
	Engine.set_meta(&"gut_terra_off", true)
