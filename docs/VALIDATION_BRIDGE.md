# Validation bridge (MCP)

The detail behind `AGENTS.md` "Validation Bridge (MCP)": an MCP server that lets agents launch the
game, interact with it, capture screenshots, query state and validate code changes without human
intervention. Registered as `tt-sim-validator` in Claude Code. For visuals and anything a scripted
run can repeat, a render job (`tools/render_jobs/README.md`) comes first; the bridge is for
interactive checks a job cannot script.

## Tools

| Tool | Purpose |
|------|---------|
| `game_launch` | Start Godot with the validation bridge. Call this first. Optional `scene` parameter for a specific scene |
| `game_stop` | Kill the running Godot instance |
| `game_reload` | Stop and relaunch. Use after code changes |
| `game_screenshot` | Capture the game window as a PNG. Optional `path` (an absolute `.png` inside the project's user data folder or the OS temp folder, else rejected): writes the file and returns only `{path, width, height, bytes}`, no image tokens. Example: `{"path": "C:/Users/<you>/AppData/Local/Temp/shots/a.png"}` |
| `game_state` | App state, tokens, UI panels, camera, scene tree, console errors, plus `frozen` and `time_scale` |
| `game_click` | Click at (x, y) window coords (the same space as `game_screenshot` pixels, and what `game_controls`' `window_point` reports). Optional `button`: "left" (default), "right", "middle" |
| `game_drag` | Drag from (x1, y1) to (x2, y2) with interpolated motion |
| `game_key` | Press a key by name (e.g. "M", "Escape", "Home", "Space", "G"), or a modifier chord (e.g. "Ctrl+Z", "Shift+Alt+F") |
| `game_type` | Type `text` into a `LineEdit` or `TextEdit` the way a keyboard does: the field gets focus and each character goes in as a key event, so the game's handlers run. Optional `control` (node path, node name, the field's text or placeholder, or the text of the label before it; default: the focused field), `clear` (select all and replace; default appends) and `submit` (press Enter after). Replies with the field's resulting `text`, `text_changed` and `text_submitted` (and counts; the engine coalesces a frame's edits into one `text_changed`; a `TextEdit` has no `text_submitted`). A newline in `text` is an Enter key. It honors the field's own limits (`max_length` cut `Hello 42 more` to `Hello 42 m` on the title screen's Seed field). Example: `{"text": "Mossy Hollow", "control": "Map name", "clear": true, "submit": true}` |
| `game_scroll` | Mouse wheel at (x, y). Positive delta zooms in, negative zooms out |
| `game_wait` | Wait N seconds for animations and transitions to settle |
| `game_interact` | Preferred for multi-step validation: runs a sequence of actions and returns the collected screenshots and state in one call |
| `game_time` | Deterministic time control: `freeze`, `step`, `step_until`, `resume`. Prefer it over `game_wait` |
| `game_eval` | Evaluate a GDScript expression against the current scene and return the value. Prefix an expression with `@run user://probe.gd` to load that script and call its static `run(base)`, for anything Expression cannot do (loops, assignment, class_name statics). Godot caches scripts, so rename the probe after editing it |
| `game_controls` | List Controls (at most 200, with a `truncated` flag) with viewport-space rect and center. Sees dialogs parented to the window root. The reported `center` is canvas space, which is NOT what `game_click` takes; each entry also carries a `window_point`, the same center in window pixels, which `game_click` can take directly |
| `game_click_control` | Click a Control by name, path or button text. The bridge converts canvas space to window space, so the caller does no coordinate math; prefer it over feeding `window_point` to `game_click` by hand |

## game_interact

Instead of ten tool calls, send one batch:

```json
{
  "steps": [
    {"action": "click", "x": 960, "y": 540},
    {"action": "wait", "seconds": 0.5},
    {"action": "key", "key": "M"},
    {"action": "wait", "seconds": 0.3},
    {"action": "screenshot"},
    {"action": "state"}
  ]
}
```

It returns all screenshots and the final state in one response. Steps also include `type` (the same
fields as `game_type`; its report is returned) and `screenshot` with an optional `path` (the step
then returns the file report instead of an image):

```json
{
  "steps": [
    {"action": "click_control", "query": "Advanced"},
    {"action": "type", "text": "BridgeTyped", "control": "Seed", "clear": true, "submit": true},
    {"action": "screenshot", "path": "C:/Users/<you>/AppData/Local/Temp/shots/seed.png"}
  ]
}
```

## game_state response

```json
{
  "ok": true,
  "app_state": "PLAYING",
  "tokens": [
    {"network_id": "abc", "name": "Goblin", "position": {"x": 1, "y": 0, "z": 2}, "visible": true, "health": 30, "max_health": 30, "alive": true}
  ],
  "ui": {
    "RoomDrawer": {"open": false},
    "LevelEditPanel": {"open": true}
  },
  "camera": {"position": {"x": 5, "y": 0, "z": 5}, "zoom": 8.0},
  "scene_tree": {"name": "Root", "type": "Node3D", "children": [...]},
  "console_errors": []
}
```

Use `app_state` to verify scene transitions, `tokens` to verify token operations and
`console_errors` to catch runtime errors.

## Validation levels

1. **Smoke test** (each bridge session starts here): `game_reload` + `game_state`, which catches
   compile errors and crashes.
2. **Targeted interaction**: reason about what you changed and exercise that feature.
3. **Acceptance criteria**: if the task specifies expected behavior, verify with screenshots and
   state.

**Can catch**: crashes, missing UI, wrong colors (bold), features not responding to input, state
corruption, layout obviously wrong, state that only settles after N frames (via `step_until`).

**Cannot catch reliably**: subtle animation timing, 1 px alignment, slight color shades,
performance regressions, drag "feel", anything requiring a second game instance (multiplayer sync).

## Architecture

```
Agent -> MCP Server (TypeScript, tools/mcp/) -> TCP localhost:7777 -> Validation Bridge (GDScript, addons/validation_bridge/)
```

The bridge only activates when Godot is launched with `-- --validation-bridge`. Normal gameplay and
editor play are unaffected, and release builds do not contain it: the `ValidationBridge` autoload is
`autoloads/validation_bridge_loader.gd`, which adds the bridge as its child
(`/root/ValidationBridge/Bridge`) only on that flag and only when the script exists, and every export
preset excludes `addons/validation_bridge/`. Registering the bridge script itself as the autoload
would make an export log `Failed to instantiate an autoload` at startup (measured 2026-10-09).

## Troubleshooting

### Launch and connection

- **"Game is not running"**: call `game_launch` first.
- **Launch timeout** (`Bridge did not connect within <n>s`): `game_launch` waits up to 45 s for
  port 7777 and fails at once when Godot exits; the message gives the time waited. A windowed start
  opens the port after about 5 s (measured). Check that `godot` is on PATH, or set the `GODOT_PATH`
  env var. The bridge script (`validation_bridge.gd`) must not name game classes as types: loading
  it compiles every named class's script graph, and `CameraController` and `DrawerContainer` held
  the port back to about 12 s.
- **Bridge not connecting**: port 7777 may be in use from a previous session. `game_stop`, then
  `game_launch`.
- **MCP server fails with `CONNECTION_CLOSED` at session start**: `node` is not on the PATH Claude
  Code inherits (fnm only sets it in the interactive PowerShell profile; `node --version` fails in
  both the Bash and PowerShell tools). `tools/mcp/run-server.cmd` resolves the newest fnm node
  itself, but only helps once the registration has `command` set to that file with no `args`. To run
  node from a tool call directly, prepend the fnm installation dir to PATH
  (`~/AppData/Roaming/fnm/node-versions/<version>/installation`). Fallback needing no MCP at all:
  launch `godot --path /d/dev/tabletop/tt-sim --windowed res://tests/test_play_level.tscn -- --validation-bridge`
  in the background and talk newline-delimited JSON to `127.0.0.1:7777`, one response per request
  (`state`, `screenshot`, `wait`, `input`, `freeze`, `step`, `step_until`, `resume`, `eval`,
  `controls`, `type`; `screenshot` takes an optional `path`).
- **A new or changed MCP tool is missing**: the server runs `tools/mcp/dist/server.js`, which is
  built (not committed; `dist/` is gitignored) with `npm run build` in `tools/mcp` (plain `tsc`, so
  `tsc -p tools/mcp/tsconfig.json` is the typecheck), and the MCP client must be restarted to pick it
  up. The game side (`addons/validation_bridge/`) is live on every `game_launch`.
- **A screenshot `path` is rejected**: it is compared as spelled with the user data folder and the
  `TEMP`/`TMP`/`TMPDIR` folders (case-insensitive on Windows, dot segments resolved); if a Windows
  `TEMP` is an 8.3 short name, write the path in that spelling.
- **Stale errors after reload**: `console_errors` accumulates since launch. Check timestamps and
  context.

### Coordinates and clicks

- **Clicks land on nothing or buttons do not react**: almost always a coordinate-space mismatch, not
  a broken bridge. `game_state` reports `viewport.window_size`, `viewport.viewport_size` and
  `viewport.hovered_control`; check `hovered_control` after a click to confirm what you hit.
  `game_click_control` avoids the problem (the bridge converts the Control's canvas-space center into
  window space with `get_viewport().get_final_transform()` before injecting) and is the right
  default; use `game_click` with raw coordinates only for 3D world clicks, or with a `game_controls`
  entry's `window_point` (the same conversion, already applied). A named click that answers
  `{"ok": true}` has found the Control; verify with `hovered_control` if it ever looks wrong.
- **Controls on an overlay `CanvasLayer` are clickable**, including the F3 debug render panel
  (`DebugRenderToggles`). `game_click_control` on `Baked foliage AO` flips
  `toggle_baked_foliage_ao` reliably (8/8 at a 1278x1360 window over a 1920x2043 viewport, frozen and
  running), and `hovered_control` afterwards names the `CheckBox`. A raw `game_click` sent at the
  center `game_controls` reports fails: canvas `(163, 679)` as a window coordinate lands at canvas
  `(245, 1020)`, the `SubViewportContainer` (the 3D map), while the command still answers
  `{"ok": true}`; the converted window point `(108.5, 452)` toggles the checkbox. Not causes: the
  perf-overlay container's `MOUSE_FILTER_IGNORE` (Godot skips only the IGNORE node itself and still
  hit-tests its children), the overlay `CanvasLayer`'s transform (identity), and the full-screen
  `TransitionOverlay` / `ToastContainer` Controls on higher layers (both `MOUSE_FILTER_IGNORE`). The
  digit-key shortcuts (1-9, 0) are the faster way to sweep all ten switches.
- **World viewport size**: the 3D world SubViewport is sized in OUTPUT pixels (`WorldView`,
  `utils/world_view.gd`: the window's pixels from 1080p up to a 4K clamp), while mouse, `Camera3D`
  unprojection and ray casts stay in 1920x1080-based canvas units through its 2D size override. Read
  the screen extent from `WorldView.canvas_size(viewport)` (the visible rect), never
  `world_viewport.size` (output pixels). Pixel-authored shader effects multiply by the
  `world_px_scale` global (viewport height / 1080).
- **Viewport size**: `project.godot` sets a 1920x1080 base with `window/stretch/aspect="expand"`, so
  the viewport is NOT a fixed size: its height is `1920 / window_aspect`. A 1278x1360 window gives a
  1920x2043 viewport, which quietly quadruples fill cost and invalidates any FPS number taken that
  way.
- **Click coordinates and screenshots are both WINDOW pixels, not VIEWPORT pixels.** Under the
  normal `aspect="expand"` config the two coincide, so no conversion is needed between a screenshot
  and a `game_click` / `game_drag` / `game_scroll` call. The exception is an `override.cfg` forcing
  `aspect="keep"`: a 1920x1080 viewport inside a 1278x1360 window is then letterboxed (scale 0.6656
  with about 320 px black bars top and bottom), so screenshot `(x, y)` becomes window
  `(x, y + 320)`. Read both sizes from `game_state` and convert in that case. `game_click`,
  `game_drag` and `game_scroll` pass the caller's coordinates through untouched;
  `game_click_control` converts for anything that is a named Control.
- **A click "not working" may have worked**: `app_state` only changes on real state transitions, and
  `_get_scene_tree()` walks `get_tree().current_scene`, so anything parented to `get_tree().root`
  (dialogs, including the level browser) is invisible to it. `game_controls` sees the window root, so
  it is the way to check whether a dialog opened; take a screenshot too before concluding a click
  failed.
- **Injected clicks cannot reach `OptionButton` popup menu items.** The popup is a `PopupMenu`, a
  `Window`, not a `Control`: `game_controls` cannot see its entries and `game_click_control` cannot
  click them. Drive the popup with `game_key` (arrow keys, then Enter). The popup drops the first
  keypress and resets to index 0 every time it opens.
- **`game_controls` returns at most 200 Controls and says so** with its `truncated` flag; a control
  you cannot find may be past the cap. Narrow the search (`visibleOnly`) or use
  `game_click_control`, which matches by name, path or text.
- **A press needs its release.** `game_scroll` sends the release a real wheel sends; a wheel press
  without one leaves the viewport's GUI mouse focus on the Control under the cursor, and every later
  click goes there. If clicks stop registering after other synthetic input, look for a press without
  its release first.

### Time

- **Bridge commands time out after 30 s**, except `step` and `step_until`, which get a budget
  derived from the frames they may run (the bridge's cap of 6000 frames is about 100 real seconds). A
  timed-out command is not canceled on the bridge: it finishes and answers late, so the client
  discards that late reply rather than matching it to whatever request is outstanding by then. The
  protocol has no request ids; this keeps the stream aligned but is not a substitute for them.
- **A freeze does not survive a disconnect.** The bridge resumes normal time when its client goes
  away, so a crashed or timed-out agent cannot leave the game stopped for the next one. `game_state`
  reports `frozen` and `time_scale`; check those first when nothing appears to move.
- **`game_wait` ignores the time scale**, so it still works while the game is frozen, but a frozen
  game does not advance during it. Use `game_time` with `step` when game time needs to pass.
- **`step` only guarantees `_physics_process` state.** A step advances an exact number of physics
  frames, so anything driven by `_physics_process` advances exactly and repeatably. State driven by
  `_process` (camera smoothing, `_process`-based tweens) advances by however much wall-clock those
  frames consumed, and is not frame-rate independent even under `step`.
- **The pause menu is testable.** The bridge runs with `PROCESS_MODE_ALWAYS`, so `Escape` (which sets
  `get_tree().paused = true` in `scenes/root.gd`) does not stop it, and the pause menu and Settings
  screen can be driven. An autoload that must stay live while paused needs the same process mode.

### Drags, strokes and state

- **Token drags work.** In an event handler compare against `event.position`, never a re-queried
  cursor: a synthetic `InputEventMouseMotion` never updates the cached cursor
  (`get_viewport().get_mouse_position()`), so a threshold that re-queries it never sees the drag
  begin (the cause of 0/10 drags in an earlier third-party drag addon, now replaced by
  `DragController`). Ruled out as causes: unflushed input events and a timing race against the game
  loop. `Input.warp_mouse` is no cure, because the 3D world is in a `SubViewport` whose cached mouse
  position only updates from real OS motion.
- **`game_state` token positions are frozen in offline play.** Its `tokens` array reads `GameState`,
  which `TokenSpawner._on_token_transform_changed` only updates when `NetworkManager.is_host()` is
  true, and offline it is not. A drag can succeed while `tokens[].position` reads "did not move".
  Verify a drag with `game_eval` on the live body (`rigid_body.global_position`) or a screenshot;
  saving still works because `save_level` re-reads live tokens.
- **Brush strokes need real time.** Authoring's brushes deposit by time under the brush, so
  `game_drag` (11 frames) paints a faint trace and a frozen game paints nothing. Drive strokes from a
  `@run` probe that injects motion over real frames (a node that sends a press, per-frame motion
  along a path, and a release).

### game_eval

- **It runs against the current scene, not the tree root.** Bare autoload names do not resolve: use
  `get_node("/root/GameState")` instead of `GameState`. `find_child` needs
  `find_child("Name", true, false)` to see nodes added without an owner, which includes `GameMap`.
- **It cannot reach Godot engine singletons.** It evaluates through `Expression`, which does not
  resolve global singletons like `Input` or `Engine`. Project autoloads are reachable through
  `get_node("/root/<Autoload>")`; for anything else use a `@run user://probe.gd` script (its static
  `run(base)`; rename the probe after editing it, since Godot caches scripts).
