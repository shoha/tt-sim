# UI Systems Guide

This guide documents the UI infrastructure and reusable components available in the project.

## Table of Contents

- [UIManager Autoload](#uimanager-autoload)
- [State Management](#state-management)
- [Confirmation Dialogs](#confirmation-dialogs)
- [Toast Notifications](#toast-notifications)
- [Scene Transitions](#scene-transitions)
- [Loading Screen](#loading-screen)
- [Input Hints](#input-hints)
- [Menu Design Language](#menu-design-language)
- [Title Hub](#title-hub)
- [Settings Menu](#settings-menu)
- [Collections Manager](#collections-manager)
- [Pause Menu](#pause-menu)
- [AudioManager](#audiomanager)
- [Overlay & Modal System](#overlay--modal-system)
- [LevelEditPanel (In-Game Edit Mode)](#leveleditpanel-in-game-edit-mode)
- [Measure Tool](#measure-tool)
- [Submerged Token Marker](#submerged-token-marker)
- [Token Context Menu](#token-context-menu)
- [Asset Browser](#asset-browser)

---

## UIManager Autoload

`UIManager` is the central hub for all UI operations. It's an autoload available globally.

### Quick Reference

```gdscript
# Confirmation dialogs
UIManager.show_confirmation("Title", "Message")
UIManager.show_danger_confirmation("Delete?", "This cannot be undone.", my_callback)

# Toast notifications
UIManager.show_info("Something happened")
UIManager.show_success("Level saved!")
UIManager.show_warning("Check your input")
UIManager.show_error("Failed to load")

# Scene transitions
await UIManager.fade_out()
await UIManager.fade_in()
await UIManager.transition(func(): change_scene())

# Loading screen -- owned by Root's LevelFlow, not UIManager (see Loading Screen section below)
loading_overlay.show_loading("Setting out Mossy Hollow")
loading_overlay.set_progress(0.5, "Spawning tokens...")
await loading_overlay.hide_loading()

# Input hints
UIManager.set_hints([{"key": "ESC", "action": "Pause"}])
UIManager.add_hint("E", "Interact")
UIManager.remove_hint("E")
UIManager.clear_hints()

# Settings & overlays
UIManager.open_settings()
UIManager.register_overlay(my_panel)
UIManager.unregister_overlay(my_panel)
```

---

## State Management

The application uses a **state stack** managed by the `Root` node.

### Available States

| State          | Description                              |
| -------------- | ---------------------------------------- |
| `TITLE_SCREEN` | Main menu, level selection; Join happens in place on its Play together card |
| `ROOM`         | A hosted session between maps: everyone connected, no table out (host or client view); see [NETWORKING.md](NETWORKING.md#sessions-the-room-and-the-table) |
| `PLAYING`      | Active gameplay with GameMap loaded      |
| `PAUSED`       | Game paused, pause menu visible          |
| `AUTHORING`    | Building or dressing a map in the game view (offline only); see [Authoring Mode](#authoring-mode) |

The values are fixed (`TITLE_SCREEN` 0, `ROOM` 1, `PLAYING` 3, `PAUSED` 4, `AUTHORING` 5; 2 and
6 are retired: 6 was `WARMING_UP`, the first-launch graphics warm-up, which runs behind the title
since 2026-11-09, ARCHITECTURE.md) because `UIManager`, the validation bridge and the net scenarios
use the numbers. `ROOM` replaced `LOBBY_HOST` and `LOBBY_CLIENT` on 2026-10-09. Entering it
never connects: Host (or Resume) starts hosting from the title and Root enters `ROOM` once
hosting; Join in place on the title's card connects, and Root enters `ROOM` (or `PLAYING`, when
a table is out) when the host places the client.

Root is the state machine and the wiring; the session's steps are its `SessionFlow`
(`scenes/session_flow.gd`: Host, Join in place, the room full screen in `ROOM`, Set
out, leaving, and the network events that change state), the table's loads its `LevelFlow`
(`scenes/level_flow.gd`: the loading overlay, a client's level and state stream) and the table
moves its `TableMover` ([ARCHITECTURE.md](ARCHITECTURE.md#root-state-machine)).

### State Transitions

```gdscript
# From Root.gd or via UIManager access to Root

# Replace entire state stack (for major transitions)
change_state(State.PLAYING)

# Push overlay state (for pause, etc.)
push_state(State.PAUSED)

# Pop back to previous state
pop_state()

# Query current state
var current = get_current_state()
```

### State Stack Behavior

- `change_state()` - Clears stack, enters new base state
- `push_state()` - Adds state on top (current state remains underneath)
- `pop_state()` - Removes top state, returns to previous

Example flow:

```
[TITLE_SCREEN] → change_state(PLAYING) → [PLAYING]
[PLAYING] → push_state(PAUSED) → [PLAYING, PAUSED]
[PLAYING, PAUSED] → pop_state() → [PLAYING]
```

---

## Confirmation Dialogs

Reusable modal dialogs for user confirmation.

### Basic Usage

```gdscript
# Simple confirmation
var dialog = UIManager.show_confirmation(
    "Delete Token?",
    "This action cannot be undone."
)
var confirmed = await dialog.closed
if confirmed:
    delete_token()

# With callbacks (no await needed)
UIManager.show_confirmation(
    "Save Changes?",
    "Do you want to save before closing?",
    "Save",           # confirm button text
    "Discard",        # cancel button text
    func(): save(),   # confirm callback
    func(): discard() # cancel callback
)

# Danger confirmation (red confirm button)
UIManager.show_danger_confirmation(
    "Delete Level?",
    "All tokens will be lost.",
    func(): delete_level()
)
```

### `show_danger_confirmation` Signature

`show_danger_confirmation` is a thin wrapper over `show_confirmation` with `confirm_style` fixed to
`"Danger"` and no `cancel_callback`:

```gdscript
func show_danger_confirmation(
    title: String,
    message: String,
    confirm_callback: Callable = Callable(),
    confirm_text: String = "Delete",
    cancel_text: String = "Cancel"
) -> Node
```

`LevelEditPanel`'s unsaved-changes prompt calls it as "Discard changes?" with
`confirm_text = "Discard changes"`. Every confirmation's safe button reads **Cancel** (End
session, the leave confirms, the three-way leave prompts), so a player learns one word for "keep
what is there". See [Unsaved Changes](#unsaved-changes) below.

A confirmation (any `AnimatedCanvasLayerPanel`) opened over a live panel that stands on a
`Scrim`, such as the pause menu, lays no scrim of its own: a second scrim turned the sheet below
gray-mauve (UI_TASTE G1). It stands on the scrim already there and takes the place of the sheet
below, which fades out (`cover(true)`) and comes back with its focus as the panel over it closes.
With a third button (`add_alternate_action`) Cancel drops its 120 px minimum so the footer fits
the 420 sheet. `hold_width(width)` keeps the sheet on a width token (420 or 600) whatever the
title says: the title wraps instead of widening the sheet (a long map name). `set_confirm_apart()`
sets a destructive confirm (the `Danger` style) apart at the footer's left, with Cancel alone at
its right and focused (Discard changes, see [Table moves](#table-moves)).

### Parameters

| Parameter          | Type     | Default   | Description                      |
| ------------------ | -------- | --------- | -------------------------------- |
| `title`            | String   | required  | Dialog title                     |
| `message`          | String   | required  | Dialog message                   |
| `confirm_text`     | String   | "Confirm" | Confirm button label             |
| `cancel_text`      | String   | "Cancel"  | Cancel button label              |
| `confirm_callback` | Callable | empty     | Called on confirm                |
| `cancel_callback`  | Callable | empty     | Called on cancel                 |
| `confirm_style`    | String   | "Success" | Theme variant for confirm button |
| `confirm_sound_override` | Callable | empty | Played instead of the default confirm sound, if set |

### Signals

- `closed(confirmed: bool)` - Emitted when dialog closes

The dialog's title comes from a `MenuHeader`; the footer is end-aligned with Cancel before Confirm,
and this is the only screen where `Success` and `Danger` fills remain (see
[Menu Design Language](#menu-design-language)).

---

## Toast Notifications

Non-blocking notifications that appear bottom-center of the screen.

### Types

Every kind is the same glass chip (the `Toast` variation, no side stripe); the kind shows in an
icon tinted with its role and in the words (UI_TASTE C7).

| Type    | Method           | Icon tint      | Use Case              |
| ------- | ---------------- | -------------- | --------------------- |
| INFO    | `show_info()`    | Lake (state)   | General information   |
| SUCCESS | `show_success()` | Moss           | Successful operations |
| WARNING | `show_warning()` | Ochre          | Caution notices       |
| ERROR   | `show_error()`   | Madder         | Error messages        |

### Usage

```gdscript
# Quick helpers
UIManager.show_info("Auto-saved")
UIManager.show_success("Map saved")
UIManager.show_warning("Unsaved changes")
# An error says what failed, why and how to recover (W3); a map that will not open:
UIManager.show_error(MapLoadError.for_info(level_info))

# With custom duration
UIManager.show_toast("Custom message", UIManager.TOAST_SUCCESS, 5.0)

# A change undone safely instead of confirmed first (I4): the toast offers Undo
UIManager.show_undo_toast('Removed "Marigold"', undo_callable)
```

### Behavior

- A toast with an action (Undo) stays 6 s (`ToastContainer.ACTION_DURATION`); pressing it runs
  the action once and dismisses the toast
- A toast hugs its one line: as wide as its icon, words and any action need, up to 360 px
  (`ToastContainer.WIDTH`; 520 with an action, `ACTION_MAX_WIDTH`; 420 for an error,
  `ERROR_WIDTH`, which says what failed, why and how to recover), wrapping past that
  (`_fit_one_line`). There is no floor: "Raise undone" is no wider than its words (a 360 px
  chip around two words read as an empty box), and "Cleared for everyone at the table" with
  Undo keeps one line at 720p
- Auto-dismiss after 3 seconds (configurable), or as long as its words take to read when that
  is longer (`ToastContainer.reading_seconds()`: 1.5 s, then three words a second; a 31-word
  save error stays about 12 s)
- Maximum 5 visible at once (oldest dismissed)
- Arrival is a fade with a 10 px slide up on `offset_transform_position`
  (`ToastContainer.SLIDE_PX`, `UiMotion.PANEL_IN_S` 0.22 s, `ARRIVE_TRANS`; M3: the column never
  re-sorts); departure fades with a 5 px slide, `PANEL_OUT_S` 0.16 s, no overshoot. Reduce motion
  keeps the fade (at most 0.12 s) and drops the slide
- Each toast owns its `DismissTimer`. The pointer on a toast pauses it (`mouse_entered`), and
  leaving gives it at least `HOVER_GRACE_S` (1 s) more, so a toast being read or aimed at (Undo)
  never leaves under the pointer. A toast being dismissed stops taking the pointer
- The same words and kind again (without an action) join the toast already up: it counts
  ("x3", a `Count` caption at its end) and restarts its timer, instead of a second chip stacking
- The kind icon is 24 px (`ICON_SIZE`), tinted with the kind's role; the words stay Body 16
- A kept toast (duration 0) and every error, timed or kept, carries a 40 px `Close` button (the
  `x` icon, tooltip and accessible name "Dismiss") and a click on its words dismisses it too; a
  kept error leaves by itself after `ERROR_KEPT_S` (12 s, held while the pointer rests on it),
  so none piles up unseen. The column stands `BAR_GAP_PX` (16) clear of the hint bar. A kept info toast (a "Connecting" notice a caller takes down itself) has no clock.
  The kinds stay told apart by icon, tint and words (C7); a tinted side stripe was weighed and
  left out (UI_TASTE anti-patterns: a stripe at rest is decoration)
- Does not block input

---

## Scene Transitions

Smooth fade transitions between scenes or states.

### Usage

```gdscript
# Simple fade out/in
await UIManager.fade_out(0.3)
# ... change scene ...
await UIManager.fade_in(0.3)

# Combined transition with callback
await UIManager.transition(
    func(): get_tree().change_scene_to_file("res://new_scene.tscn"),
    0.3,  # fade out duration
    0.3   # fade in duration
)

# Check transition state
if UIManager.is_transitioning():
    return  # Don't interrupt
```

### Configuration

Default fade duration: 0.3 seconds
Fade color: the backdrop sky (the `BACKDROP` role, read in `_ready`), the morning sky of the
painted backdrop the title, the room and a map load stand on, never a dark fill
(`docs/UI_TASTE.md` C4, G10)

---

## Loading Screen

Progress indicator for async operations. `LoadingOverlay` (`scenes/ui/loading_overlay.gd`) is not a
UIManager-registered dialog -- Root's `LevelFlow` (`scenes/level_flow.gd`) instantiates and owns
one directly (`loading_overlay`) and calls it during level loading and AUTHORING's builds;
`SessionFlow` shows the room's "Opening a room..." wait on it. There is no
`UIManager.show_loading()`/`hide_loading()` wrapper.

### Usage

```gdscript
# A map load: name the real operation (UI_TASTE.md W4); LevelFlow names the map it sets out
loading_overlay.show_loading(LoadingOverlay.setting_out_text(level))

# Update progress (0.0 to 1.0) and name the step in the caption
loading_overlay.set_progress(0.25, "Loading map...")
loading_overlay.set_progress(0.60, "Spawning tokens...")

# Hide when complete (async -- awaits the fade-out tween, emits loading_complete)
await loading_overlay.hide_loading()

# A wait over a live screen with no known progress ("Opening a room..." over the title)
loading_overlay.show_indeterminate("Opening a room...")

# The same, cancelable: its step caption fills Cancel's band until Cancel is offered (4 s)
loading_overlay.show_indeterminate(RoomScreen.OPENING, true, RoomScreen.OPENING_STEP)
```

### Features

- A paper sheet (stops play, so paper: C8) holding the operation in the Title role, the bar
  and a Caption for the step; an empty caption is hidden.
- Two grounds. `show_loading()` lays the painted backdrop (`%Sky` is a `PaintedBackdrop`, see
  "Painted backdrop") at once in the mood the title or the room last showed
  (`PaintedBackdrop.last_mood`), since the table behind a map load is torn down and rebuilt;
  it fades off the finished table on hide (0.4 s). `show_indeterminate()` lays the shared
  `Scrim` (C4) over the screen behind it.
- Determinate bar: tweened to each new value (0.25 s). Indeterminate: a lake segment glides
  back and forth along the bar; under Reduce motion (`UiMotion.reduced()`, the OS setting or Settings)
  it rests in the middle and breathes in opacity. The glide stops when the overlay hides.
- Blocks mouse input while visible (the sky and the scrim are full-rect `ColorRect`s).

---

## Camera Compass and Token Pins

Both play and map building share one camera compass widget (`CameraCompass`,
`scenes/states/playing/camera_compass.gd`, top right), local to the viewer and never synced. It
renders as one 40 px parchment pebble disc holding a two-tone needle whose vermilion end points
world north (-Z). Clicking the disc opens a `PlayCard` directly below it containing turn arrows
and a tilt row (flatter, an elevation gauge that doubles as the top-down button `O`, and steeper)
with a tooltip naming the live `Q` / `E` mapping (and omitting street-view `V` text when
`street_allowed` is false in orbit-only map building). The Input Hints bar carries a chip for the
same mapping (`Q E`, or `Alt + Q E` while a brush is out). From pitch 55 degrees up, every token
wears a map pin (`TokenMarkers`:
a 44 px round picture with a tail onto the token, drawn in the world viewport, not as UI nodes);
a hovered pin comes to the front and a left click on it picks its token. The rules, sizes and
hit test are in `CONVENTIONS.md` "Camera System"; the owner's verdicts are in `UI_TASTE.md`.
The eye view (a perspective camera) has the same pins at any pitch for a token 9 to 18 m or more
away (nearer, its own model shows), and a token out of frame gets a chevron with its distance on
the screen edge (`TokenEdgeArrows`, 50 px long in screen pixels, arrows in nearly one direction
fan out along the edge, nearest in front, "+N" past three); a click on a chevron turns the eye
toward its token. Owner verdict 2026-11-04: both on. The orbit view is unchanged.

---

## Token Roster

**The play HUD.** Play shows no roster drawer and no bottom buttons; its key hint bar rests
directly above the HUD's bottom pebbles (Input Hints below). `PlayHud` (`scenes/states/playing/play_hud.gd`,
made by the gameplay menu) lays out single parchment pebbles at the edges: top left the map name
pebble (it opens the in-play room under it; Tab still toggles it) and under it `PlayPlates`
(`play_plates.gd`): one `Plate` per player (seat disc, name, "host" / "you" in soft words), your
own open with your tokens (a face drawn as a disc from `TokenPictures`' atlas, the name), the
others closed to a count chip and a chevron, then Unowned. `PlayPlatesModel` groups the
`TokenRosterModel` rows by owner through the CONTROL grants (session ids via `SessionChannel`'s
players; a seat is the player's index in the session's player list, so a rejoin keeps its color).
A row finds its token (`GameMap.focus_camera_on`, the pulse, the `TokenFocusMarker` ring), hover
lights it, right click opens its menu. The plates rebuild on events (GameState token and
permission signals, players joining or leaving, the session summary), never per frame; a face
still being drawn is asked for again by a one-shot timer. Top right the time pebble ("Afternoon,
clear sky", `PlayWords.time_words`): the GM's opens the Visuals drawer under it (its rail comes and
goes with it), a player's is state ("Set by Hana" on its tooltip); the compass stands under it
(`CameraCompass.SHELF_GROUP`). Bottom center Tokens (GM: the Add token browser), Measure (its keys
on its tooltip), Settings and Events (GM: the Visuals drawer on its Events pane); bottom right
Leave (the pause sheet). Words live in `PlayWords` (format strings, no concatenation). The rules
the plates' rows follow and the board marker are below.

- Rows come from `TokenRosterModel.rows()` (pure, tested): a player sees only tokens the GM has
  not hidden (G14) and finds the ones they control first under a "Yours" label; the GM sees every
  token, hidden ones marked by the `circle-off` icon and ", hidden" in the words. Names sort
  case-insensitive and natural ("Goblin 2" before "Goblin 10"). Identical names are numbered from
  the second ("Goblin", "Goblin 2": the row's `display_name`; a number a token already wears is
  skipped) so a GM with three of one monster can tell the rows apart; the number is by the stable
  name-then-id order, and a player's numbering counts only the tokens they may see.
- Health in words ("HP 12/40", "Down", `TokenRosterModel.status_text`) turns to the danger
  role at 40% of the maximum or under (C7). The `ProgressSuccess` and `ProgressDanger` bar
  variations carry a `background`: a solid inset pill rimmed 1 px in the soft text role (3.7:1 on
  a picked row's lake, 9:1 on the plum glass; a translucent track measured 1.2:1 on the lake),
  content margins 0 so the fill covers the rim; a test holds both contrasts. The HUD's portrait
  is the middle `TokenPictures.CROP` (78%) of the pin's picture, and the board marker's pin
  fills its inner disc with it (a textured circle).
- **The board marker** (`TokenFocusMarker`, a full-rect `Control` over the board, drawn in
  canvas units from the world camera's projection): the picked token, and a token whose row is
  hovered or focused, get a chalk ring on the ground (an ink band 8 px under a 3.5 px chalk line,
  3:1 against any board) and a pin (a 44 px ink-outlined chalk disc holding the portrait, a tail
  to the token's top). It is drawn in front of the world, so a tree or a wall cannot hide it, and
  whatever the Token pins setting says, because the player just asked where the token is; a token
  off screen keeps its pin held at the nearest edge. A new pick adds a 0.7 s ping (a widening
  ring; Reduce motion drops it). It lies beside the amber
  glow of `add_highlight`, which stays. `TokenMarkers` and `scenes/board_token/` are untouched:
  the pin is the HUD's own drawing, not the map pin held on (the marker host has no pinned-id
  API; that would be a smaller change there if the owner prefers one pin).

## Input Hints

Contextual keybinding hints in a bar at the bottom center of the screen (`InputHints`,
`scenes/ui/input_hints.tscn` / `.gd`, owned by `UIManager`). Each hint is a chip: the key in a
`KeyChip` key cap (the help overlay's shortcut style) beside a `Caption` action label.

- **Placement**: the bar (`%HintBar`) is anchored to the bottom edge. Its entrance and exit
  tween its alpha and `offset_transform_position` (12 px below its place to 0), a draw offset
  that never touches anchors or offsets: tweening `position` rewrites the offsets against the
  top anchor and parks the bar at the top of the screen. The bar slides only when it appears
  (first hint) or empties (last hint gone).
- **Height**: the bar has no fixed height (it grows up from its foot, `grow_vertical` BEGIN):
  it is as tall as its row, so the key caps stand centered in `%BackdropPanel`, a
  `HintBackdrop` panel (8 px, `space_2`, above and below its content; owner verdict 2026-11-02,
  "air"), plus the `MarginContainer` theme's 8 px between the backdrop and its foot and around
  it: 56 px for one line (backdrop 39). A wrapped row grows the bar upward with the same 8 px
  above its first line and below its last.
- **Material**: on the glass leaf (the bar's theme, over the board in play and in the map editor)
  `HintBackdrop` is a pebble (`themes/painted_theme_pebbles.gd`): the pebble's raised parchment
  (`SURFACE_RAISED`, #EAE2CB), its rim and contact shadow, and `PEBBLE_RADIUS` (20), which rounds
  the one-line bar's ends to a pill. In play the row rests on the pebble row in the same paper and
  shape, so it reads as a second tier of the HUD; in the map editor it is one more pebble beside
  the top cluster's. The paper leaf keeps a raised slab with a pencil edge and chip corners.
  `tests/unit/test_input_hints.gd` pins equal gaps equal to `space_2` (within 1 px), and
  `jobs/hintbar_look.json` with `probes/hint_bar.gd` prints the rects and any obstacle's overlap.
- **Above the floors** (vertical): shown controls in `InputHints.FLOORS` say what the bar rests
  on. From its place at the bottom edge, each floor within the free span that stands in the bar's
  band (or within `FLOOR_GAP`, 8 px, under it) moves the bar's foot to 8 px above the floor's
  top, until none does (`InputHints.floor_lift`). The play HUD's bottom pebble row, Leave and the
  Events card are floors (`PlayHud`), and so is the token browser (the gameplay menu): in play the
  bar rests in its own band directly above the pebbles, lifted 56 px. A floor that would lift it
  past `MAX_LIFT_PX` (120) is a card or panel standing over the pebbles: the bar steps out
  (`is_stepped_out`; its backdrop fades as an idle bar does, `top_edge` is `INF`) rather than float
  over the board, and steps back in when that floor goes. So the Events card steps it out; the
  token browser, a panel centered on the board, stands clear of the band at 1280x720 and the bar
  keeps its place under it. The lift is real layout (the bar's bottom offset, slid over
  `SHIFT_DURATION`), so `top_edge` and the toast column follow it, and the pointer's wake band is
  `WAKE_BAND_PX` above the bar's resting foot. With no floor shown (the map editor) the bar stands
  at the bottom edge. A Settings sheet's blur covers the bar as it covers the rest of the HUD.
- **Beside drawers and obstacles** (horizontal): the bar never lies under an open drawer or an
  obstacle. It centers in the board span the open drawers leave free
  (`DrawerContainer.free_span`; every drawer is in `DrawerContainer.GROUP` and calls
  `on_drawers_moved` on `DrawerContainer.WATCHERS` when it starts to open or close), sliding
  there with the drawer by `%BackdropPanel`'s `offset_transform_position.x`. Controls in
  `InputHints.OBSTACLES` that reach into the bar's band (the play HUD's plates column, when it
  runs down that far) end the span where they stand, and the bar moves aside only as far as they
  need. Floors and obstacles refit the bar when they show, hide or move. The row (`%HintRow`, a
  centered `HFlowContainer`) is held to the clear span less 12 px each side, so a longer row
  wraps onto a second line growing up from its band (the play row beside the room drawer at
  1366x768) instead of running past the canvas. A row that wraps is held to the narrowest width
  that keeps its line count (`InputHints.balanced_width`), so its lines come out even and Help is
  never left alone on the last line.
- **The play row**: `GameplayMenuController._set_default_hints` sets `CameraRig.play_hints` of
  the view the camera is in when play starts and on a controls-profile change. It holds only the
  keys a newcomer needs, one or two words a chip: WASD Pan, Scroll Zoom, Q E Turn view, G Grid,
  F1 Help. F1 lists the rest (tilt, reset, pause, run), and the Measure pebble names its own
  tool. The row comes out about as wide as the pebble group it rests on (526 against 515 canvas
  px on the 1920x1080 canvas, 100% on any 16:9 window), and at 150% (1280x720 canvas) it stays
  one line over the pebble group, clear of the Leave pebble's column.
  `tests/unit/test_play_hint_row.gd` holds it clear of every HUD control on the 1920x1080,
  1371x771 and 1280x720 canvases, table and street, and pins its width against the pebble group
  and Leave.
- **Words**: keys read as Settings > Controls and Help name them (`InputProfile.LABELS`):
  Click, Ctrl + click, Right-click, Middle-drag, Scroll, never LMB or RMB. Captions are one or
  two plain words, never an instruction phrase, and a key that teaches nothing (a bare click that
  places a point) has no chip. The measure tool's line row is Ctrl + click Snap, Tab Shape,
  M Done; a sphere or cylinder shows Tab Shape and M Done while its center is placed, then
  Click Lock radius before them (Tab says Shape in every mode: the tool itself shows the shape
  in hand). Right-click takes a step back in every mode, and stops the tool with no point left,
  but has no chip: a "Right-click" chip reads as clutter (`docs/UI_TASTE.md`;
  `MeasureTool.hints_for`). The GM's armed play
  event names what its drag makes (River, Wall, Fire path; `PlayEvents.hints_for`).
- **Diffing**: hint changes are diffed by key, never rebuilt. A kept key's chip stays the same
  node (a new action relabels it in place), a new key's chip fades in, a removed key's chip
  fades out where it stands and is freed, and a key re-added while its chip is still fading out
  takes that chip back. So a hint toggled mid-drag (Shift: Free Move) moves nothing else.
  `remove_hint` on a key that is not shown does nothing.
- **The street row**: while the camera is at the eye (street) view, the base hints are
  `CameraRig.play_hints(true)` instead of the orbit view's: WASD Walk, Scroll Zoom (the
  table row's word for the wheel), V Table view (one key a chip: F1 lists F9 too; not "Leave",
  which would read as the Leave pebble that ends the session), F1 Help. A token drag relabels the
  Scroll chip Height while it lasts and gives its caption back after (`DraggableToken`).
  `EyeView` tells `UIManager.set_street_hints(on, brush_owns_keys)`
  as it activates and deactivates, which forwards to `InputHints.set_street`: when the bar holds
  base hints it swaps them for the new view's (the diff keeps the chips whose key stays, so WASD,
  Scroll and Help do not flicker); a bar with none (not playing) stays empty. The view is
  remembered either way, so `GameplayMenuController._set_default_hints` (play starting or a
  controls-profile change) builds the right row from `UIManager.is_street_hints()`, and the HUD's
  `_exit_tree` clears the hints and the street flag so the next map starts in the orbit view.
  Tests: `test_input_hints.gd` (the bar), `test_eye_view.gd` (the HUD's reset and exit);
  `jobs/eyehints_look.json` takes the look.
- **Idle fade (2026-11-15, card ui-hud).** The bar teaches, so it steps back once taught: the
  backdrop fades out (`UiMotion.PANEL_OUT_S` x 2) after `IDLE_S` (20 s) with the hints unchanged,
  and returns (`PANEL_IN_S`) when the hints change (a tool, a view, a drawer) or when the pointer
  enters the bottom `WAKE_BAND_PX` (96 px) of the canvas. A tool's own hints never fade. The bar's
  slide in and out is unchanged. F1 Help always lists every key.

### Usage

```gdscript
# Set all hints at once
UIManager.set_hints([
    {"key": "ESC", "action": "Pause"},
    {"key": "E", "action": "Interact"},
    {"key": "Space", "action": "Jump"}
])

# Add/remove individual hints
UIManager.add_hint("R", "Reload")
UIManager.remove_hint("R")

# Clear all hints
UIManager.clear_hints()
```

### Best Practices

- Update hints when context changes (entering/exiting areas, selecting objects)
- Keep hints concise (1-2 words for action)
- Use standard key names (ESC, Space, LMB, RMB, etc.)

---

## Menu Design Language

Every menu screen -- the title, the pause menu, the join form, Settings, the confirmation
dialog, and the help overlay -- shares one structure, built from three primitives in
`scenes/ui/primitives/`:

- **`MenuHeader`** opens the screen: `setup(title, caption = "", closable = false)` sets a
  sentence-case title, an optional muted caption, and an optional close button on the title's
  right, with a rule underneath. Callers hold onto `title_label`, `caption_label`, and
  `close_button` when they need to read or reach them later.
- **`UiActions`** builds the rows: `UiActions.primary()` for the one tall accent action a screen
  opens with, `UiActions.secondary()` for every other row. Exactly one primary per screen -- the
  rest are `Secondary` with an icon.
- **`UiMotion.stagger_in(UiMotion.visible_children(box), self)`** fades and lifts the body's
  visible children into place, one after another, once the screen has animated in.

Semantic color survives only where it started: `Success` and `Danger` fills belong to
`ConfirmationDialogUI`'s confirm button alone. A destructive menu row (Return to Title, Quit Game,
Leave, Reset to Defaults) stays `Secondary` -- the confirmation dialog that follows it is what
carries the red.

Footers are an `HBoxContainer` with `alignment = ALIGNMENT_END`: secondary actions first, the
primary action last, so they hug the right edge.

See [THEME_GUIDE.md's UI Primitives](THEME_GUIDE.md#ui-primitives) and
[Button Variants](THEME_GUIDE.md#button-variants) sections for the full API and variant table.

---

## Title Hub

`TitleScreen` (`scenes/states/title_screen/title_screen.gd`) is the app's entry screen, and it is
the library (card library-title, 2026-10-10): two columns from the top of the window, at the
left the wordmark and its tools over the grid of the player's maps, at the right the Play
together card over the selected map's panel, on the backdrop's sky gradient in the selected
map's mood (morning with none, and over an empty library). One material (card title-coherent,
UI_TASTE verdict 2026-10-10, the once-over): paper cards on the sky, and ink words where words
stand on the sky itself. One place and one shape for a map's details at every size (card
title-coherent-2): the panel never scrolls on a canvas the game gives.

### Painted backdrop

`PaintedBackdrop` (`scenes/ui/primitives/painted_backdrop.gd`, `shaders/ui_backdrop.gdshader`)
is the sky every screen outside play stands on: the title, the room (`RoomScreen`) and a map
load (`LoadingOverlay`'s `%Sky`), and, in a small rect, the picture of a map with no thumbnail
(`MapPlaceholder`), so a card and the screen behind it share one light. It is one soft
gradient, no scenery (user direction 2026-10-10, UI_TASTE: solid colors and subtle gradients
until the UI's painterly side is revisited; the painted sun, clouds, hills and poplars, and
`BackdropLayout`, which moved them clear of a screen's paper, are gone). The names keep
"painted" so callers did not change.

- **Moods.** Six curated skies (`BackdropPaint.MOODS`, `PaintedBackdrop.Mood`: morning,
  midday, golden hour, dusk, overcast, night), chosen by the selected map's environment preset
  through one table (`PaintedBackdrop.mood_of`, `MOOD_OF_PRESET`; an unknown preset or none is
  morning) that the placeholders read too. The mood sets only the backdrop (UI_TASTE verdict
  2026-10-09): controls and semantic colors never change with it. Each sky is three stops,
  top to horizon, in sRGB paint values (`Vector3`, the shader's vec3), not theme roles.
- **The gradient.** The shader blends the three stops on one quadratic curve in OKLCH
  (`BackdropPaint.uniforms` hands it the stops as lightness, chroma and unwrapped hue;
  `color_at` is the same curve on the CPU), so the middle stop shapes the turn without a seam
  at it and a blue top over a warm horizon never grays part way (an sRGB blend did), then adds
  half an 8-bit step of per-pixel dither so a long gradient does not band. Every mood is light
  enough all the way down for ink (`ThemeColors.INK`) to keep 4.5:1 anywhere on it
  (`BackdropPaint.ink_reads_on`; the darkest, dusk's violet top and night's, about 4.8:1):
  dusk's top was lifted and night is moonlit periwinkle over a lavender horizon, light enough
  that paper on it reads as lit, not deep navy.
- **Placeholders.** A map with no thumbnail paints its mood's gradient one step deeper than the
  sky (`MapPlaceholder.look_for`: `DEEPEN` 0.12 darker in OKLCH lightness at the same hues,
  deeper in 0.02 steps where neither ink nor paper would read, as dusk and night need), leaning
  part way to the diagonal (`tilt` 0.5), so a card is a picture on paper and never a hole in
  the sky. The initial is in the heading face (the `Title` role, Fraunces) at `INITIAL_SIZE` 30
  (smaller only in a small well), in one solid role that keeps 4.5:1 across the stretch it
  stands over (`MapPlaceholder.ink_on`: soft ink where it reads, else ink or paper).
- **A change is one gradient changing.** `show_map(preset, key)` (and `show_mood`) fades over
  `FADE_S` (0.6 s, sine in-out; the world changing, not chrome, so M1's named exception past
  the overlay band) by mixing the stops in OKLCH (`BackdropPaint.mix_looks`; lightness and
  chroma straight across, a color past the gamut gives up chroma, not hue; every stop's hue
  turns the same way round, `hue_route`). A change part way through a fade starts from what is
  on screen. The first look a backdrop shows comes at once. `last_mood` and `last_key` carry
  the light to the next backdrop (`show_last`), so the room opens in the title's light and a
  map load in whatever was last shown. Nothing moves at rest; `fit_around` and
  `refit` remain for their callers and do nothing.
- **Words on the backdrop.** Soft words (captions, the soft text role) go on paper; only ink
  stands on the sky. On the title the wordmark (the version a `SkyCaption` beside it), the
  labeled tools (`SkyButton`) and the section headings ("Your maps", "Bundled with TTSim", in
  the `Heading` role) stand on the sky in ink; the Play together card is on a `Plaque`, the
  cards, New map and the map panel on card paper. The room's
  heading on a plaque on the side sheet's margin and as wide as the sheet (the sheet's
  heading, not a narrower slip above it), the code row on a plaque that ends at its words,
  and the selected map's picture on a card of its own with its name and readiness under it
  (`PictureCard`, a card's paper and trim at rest, so the picture reads as a picture on paper,
  not a hole in the sky; `RoomLayout`). A shelf row's picture is repainted with the preview on
  every selection, so it is always in its map's light. `Plaque` is the sheet's
  paper and trim at a card's radius with 16 x 8 padding (glass: the rim, 12 x 8).
  `test_painted_backdrop` walks every word on the title and the room in each mood and fails
  one that reads under 4.5:1 on what is under it (its opaque fill, or the sky from the word's
  top to its foot), and checks each section heading against its mood's whole sky, since a
  heading scrolls with the grid.
- **Cost.** One full-screen fragment pass: an OKLCH-to-sRGB conversion and one hash per pixel
  (much cheaper than the painted pass it replaced, not re-measured). The CPU side mixes three
  colors and sets three uniforms per frame of a 0.6 s change, and nothing at rest.

### Two columns

`%Hub` (24 px at the top and right, none at the left and foot, where the grid runs to the
window's edge) holds `%Columns` (`BoxContainerFlush`): `%LibraryColumn` at the left, expanding,
and `%SideColumn` at the right (in `SideFoot`, `HubFoot`: 24 px clear of the foot), one width,
`MapPanel.WIDTH` 368 (the Play together plaque's: its 336 px card and 16 px sides), so the plaque
and the panel share one left edge and width.

- **The left column**: `%TopBar` (in `HubStart`, 24 px in, on the cards' left edge) holds the
  `masthead`, the wordmark in ink on the sky (the version a caption on its baseline) and, one row
  beside it (`BoxContainerApart`), **Avatars**, **Settings** and **Quit game** as quiet
  labeled tools (`SkyButton`: ink words and icon, paper under the pointer). Quit game has the
  pause menu's words and icon (`TitleScreen.QUIT`, `QUIT_ICON`); Avatars opens the [avatar
  roster](#avatar-library). Under it, 12 px down (`HubHeading`), the `sticky_heading` (below),
  then the `grid` directly, its hard clip 4 px under the heading.
- **The right column**: the **Play together card** (below) on its paper (`play_plaque`) with
  **Resume** under it, Quit well away from Host; then, 12 px under the plaque (the panel's top
  aligns to the plaque's foot, not to the cards), `panel_column` holding the `map_panel`.
  `TitleScreen._fit_panel` sets the panel's `max_height` from the canvas, the hub's top margin,
  the foot's 24 px and the plaque alone (never from the column, whose height the panel holds up).

The old left column (Play solo, Set up tokens, New map, Avatars, Settings, Quit) is gone: each
action lives where it acts (UI_TASTE verdict 2026-10-09, no Host control far from what it acts
on). The masthead's quiet tools are Avatars (a dev feature while it is built), Collections
(content library step S6: the manager, [Collections Manager](#collections-manager), whose word is
`LibraryNames`), Settings and Quit game; a collection file or folder dropped on the title opens
the manager's install card (`TitleScreen.library_flow`).

### The library

`LevelGrid.provider` (default `LevelManager.get_saved_levels`) supplies the `level_info`
Dictionaries behind every card. Picking one and pressing Host, Join or Play Solo emits
`host_game_requested` / `play_solo_requested(level_info)`; `Root` (Host: its `SessionFlow`,
`scenes/session_flow.gd`) loads it with `LevelManager.load_level()` into `Root.pending_level`
through `SessionFlow.host_session(level)` (ROOM once hosting) or before `change_state(PLAYING)`.
`LevelManager.save_thumbnail(level_data, image)` writes a 320x180 PNG beside `level.json` (fit by
`LevelThumbnail.fit()`); `rename_level()` and `duplicate_level()` back the card's overflow menu.

`grid` is a `LevelGrid` that fills its width (a column added rather than a card past
`max_card_width` 400; never fewer than `GRID_COLUMNS` 3, which a 1280x720 canvas keeps beside the
panel). Its scroll area runs to the window's left and bottom edges and its room is inside it
(`LibraryGrid`: 24 px at the left, right and top 12, foot 32), so a hovered card's shadow (18 px,
8 px down) and the focus ring never meet the clip: the window's edge is the clip there, and the
top is a hard edge under the sticky heading (cut cards do not fade). Its scroll bar is the
handle alone (`ScrollBarFade`). Its provider is `TitleScreen.library()`:
`LibraryFacts.ordered()` over `level_provider` and `plays_provider` (`LibraryPlays.all()`), the
latest of last played and last edited first, then the Bundled maps (a `res://` map) after a
"Bundled with TTSim" heading. The headings are words, not plaques: the `Heading` role (Fraunces,
the section size) in ink on the sky. **Sticky headings** (`LevelGrid.sticky_headings`): "Your
maps" is not in the flow; the title's `sticky_heading` over the clip says
`LevelGrid.top_section()`, the section whose content meets the clip: "Your maps" while any
line of the player's maps is still under the clip, then "Bundled with TTSim" once the last has
scrolled past it (`top_section_changed`), so a section stays named while its cards scroll. Until
2026-10-11 it flipped only when the Bundled heading's words reached the clip, so a revealed
Bundled map could fill the view under "Your maps" (critic, title_bundled_menu). While the sticky
heading names the Bundled section, the in-flow Bundled heading's words are hidden (they keep
their room, so no card moves; `bundled_words_shown()`), so the name is never said twice a line
apart. Its row is hidden over an empty library, whose one heading scrolls with the cards. A
line is a map card's height (`LevelCard.height_for`): cards keep their own height
(`SIZE_SHRINK_BEGIN`) and the lead fits the line (`NewMapCard.fit_row`, its face giving up the
difference), so a selected card's lake caption band hugs its two lines (ON_SELECTED paper on
lake, 5.6:1). A card's caption and the panel's when fact are one formatter,
`LibraryFacts.when_text`: the date the order uses for the player's own maps ("Played
yesterday", "Edited 3 days ago"), when it was last played for a Bundled map ("Not played yet":
it is never edited here); a Blender map whose source file is newer than its import says
"Updated in Blender" on a lake `StateChip` on its card's picture (C5, C7), and the panel says it
once, as Reload from Blender. With no map of the player's own nothing is selected and the panel's
column is empty under the plaque: New map stands alone, larger and centered in the left column,
with "Or play one that comes with TTSim" and the Bundled maps under it (a Bundled name in view
unscrolled at 1280x720); selecting one of those brings the panel in. `LibraryPlays` (`utils/library_plays.gd`, `Paths.library_plays_path()`, beside
`levels/`, never in a level folder so a play never changes a level's revision) is written by
`LevelFlow` when a table finishes loading, solo or hosted. The head of the library is selected on
`_ready()` (`_preselect_most_recent()`).

- **New map** (`NewMapCard`, the grid's `lead`), in a map card's anatomy and a map card's
  height: a picture that is a solid paper face (`CardThumb`, shorter than 16:9 by what its
  buttons add, `fit_row`) with one ink glyph (`GLYPH`, the plus), the name line
  "New map" (as a card's name) with **Advanced** at its end, and in its caption band
  **Generate** (the card's lead: `Framed`, not the fill; Host is the screen's one persimmon, C5)
  and **Import...** side by side, one height. Advanced opens a paper popover (`Sheet`) on the title's layer under
  the card, or beside it when the canvas ends first, closed by a click outside or Escape, so the
  card's height never changes. In it: Size (Any size, tooltip "the seed picks the size"; 100,
  150, 200 ft; Custom width and depth, each a `FeetField` between 40 px minus and plus
  targets) and Seed. Any size lets the seed draw the size (`NewMapCard.draw_size`); a custom side
  past `NewMap.size_error`'s range is outlined (`FieldError`) beside the alert icon and a W3
  sentence naming the side and what to set, and Generate waits, keeping its frame (`Framed`'s
  disabled style is clear paper with the frame) with a tooltip saying why; above 200 ft a side a
  line with the warning icon says it builds more slowly, past `NewMap.RECOMMENDED_MAX_FT` (250)
  that it builds, opens and saves slowly. No From image, no Try. Generate emits
  `build_map_requested(preset)` ({"size_ft", "depth_ft", "seed"}); Root opens the new-map dialog
  with `NewMapDialog.preset`, which hides its Size field and names the size in its header, then
  [authoring mode](#authoring-mode). No reroll: neighboring seeds can draw the same coarse
  landform, so a fresh seed is drawn each time. In an empty library the card is larger
  (`EMPTY_WIDTH` 420, a 2:1 face, a bigger glyph) and centered, with a caption line over its
  buttons on one line, "Generate your first map, or bring one in from Blender".
- **Map panel** (`MapPanel`, `scenes/states/title_screen/map_panel.gd`): one place and one shape
  for a map's details, whatever its source. A `PictureCard` paper card `MapPanel.WIDTH` 368 wide
  on every canvas and for every map, as tall as what it shows, at most its `max_height`. It never
  scrolls on a canvas the game gives: the picture is 16:9 where the longest map of the player's
  own (a three-line description, an author, two lines of facts, both lines of actions) fits under
  it, and shorter down to `WIDE_ASPECT` 2.4:1 where it would not (`words_reserve()`, from the
  theme's faces and gaps). The picture follows the canvas, never the map, so a Bundled map's panel
  has the same picture in the same place, only shorter for its absent lines. Measured with the
  two-line reserve (before ui-polish-2): 2.4:1 on a 1280x720 canvas (the panel 432 of 436 px),
  16:9 from 720p at Auto (1371x771) up; not re-measured with the three-line reserve. Only past
  that floor would the picture and words scroll over the pinned actions, the bar the handle alone
  (`ScrollBarFade`). The picture's height is read from the scroll's width (`picture_width()`),
  never the column's: the bar takes its lane from the column only while the words overflow, and
  a picture that shortened with it ended the overflow, hid the bar and grew back, a layout loop
  Godot 4.7.0 (CI's engine and the export templates') never settled; it flooded the message queue
  and crashed the run (`test_the_title_settles_in_a_few_layout_passes`). Top to bottom: the picture (the thumbnail, or the placeholder, its initial
  scaled to the picture: `MapPlaceholder.INITIAL_SHARE` 0.3 of its height); the name in the
  `Title` face; the description; "by <author>"; the facts (`FactsFlow`: the source chip,
  `LibraryFacts.source_of`: From Blender, Blender, edited here, Made here, Bundled; the size,
  `LibraryFacts.footprint_ft`; tokens; `LibraryFacts.when_text`, the words its card says);
  then the actions, all 40 tall, always after the facts: **Play** (solo; `Framed`, the lead marker
  as on New map's Generate: the panel's first action without taking the screen's one fill),
  **Host with this map** (a room with this map on its shelf) and "..." on the first line, the
  same for every map; on a map of the player's own **Edit map** (authoring) and, when
  `MapImport.is_updated_in_blender`, **Reload from Blender** beside it on a second line (a Bundled
  map has no second line). The actions stand 8 px in from the paper's inside (`PanelTextFoot`),
  the words 12 (`PanelText`, room for a field's well and ring inside the scroll clip). "..."
  opens under its button with Set up tokens
  (`TitleScreen.SET_UP_TOKENS`, the Level Editor), Duplicate, Replace map file...
  (`LibraryImports.pick_replace`: the file picker, then the check and Replace as for a file
  dropped on the card) and Delete (neither for a Bundled map). The words read as text (wrapping labels); on a map of the
  player's own each takes the pointer and the focus, its well reaching out round it then
  (`FieldCue`/`FieldCueLit`, expand margins, so the words never move), and a click or Accept
  opens it for typing in an `InlineField`/`TitleField` line edit in the same place, its hint
  shown only then; Enter saves through `LevelManager.update_meta` (an empty name refused),
  Escape or leaving the field reverts. An empty description or author takes no line: one quiet
  **Add details** (`InlineAction`: no side pad, so its plus stands on the words' left edge)
  opens the first empty one and gives that field its place while it is open. A Bundled map (and
  an old single-file
  level) shows the same fields in the same order as plain text, the empty ones absent, and none
  of Edit map, Reload from Blender or Replace map file.... The cards' own overflow disc is off in
  the library (`manageable = false`).
- **Keyboard and pad**: Accept on a card that is not selected selects it (shows it in the
  panel); Accept on the selected card plays it (`LevelGrid.select_before_activate`); a double
  click plays. The right column follows the grid in the tree, so Tab from the last card reaches
  the Play together card and Resume, then the panel at the map's name.
- **Import** (`LibraryImports`): Import... opens the system's file picker on `.glb`; a file
  dropped anywhere on the library is a new map, on a map's card Replace for that map
  (`TitleScreen.card_at`), ignored while a sheet is open. Each opens `ImportCheckPanel`
  before anything is written, its facts in a `FactsGrid`: file size ("under 0.1 MB" for a tiny
  one), the size as "150 × 100 ft (45.7 × 30.5 m)" (Replace shows "Map size now" and "New map
  size"), the ground said the same way above and below ("lowest point 1.5 m above Y = 0"), the
  contents in plain words, and each warning with its icon (warnings never block; the floor
  warnings end with what to do in Blender). No file names in the copy. `.gltf` and `.tscn` are
  refused in one sentence with Close alone. Import has a Name field and Add to library
  (`MapImport.import_glb`). "Edited" is the one word for tt-sim's painting, props and plants
  over a Blender map: Replace offers **Replace, keep edits** (captioned with what it drops, "1
  prop sits outside the new map and will be removed", props and plants counted apart: a dry run
  of `DressingReconcile.keep`) beside **Replace, start fresh**, Start fresh alone over a map made
  here, or Replace map with no edits (`MapImport.replace_map`). The written map is selected
  after.

`test_title_screen` and `test_library_title` cover the library (a Bundled selection showing the
same panel with no edit actions and its card's words, the sticky heading following the scroll);
`test_interface_size_fit` walks it at 1280x720, 1366x768 at Auto, 720p at Auto and 1080p with
the selected card in view, the two columns' one edge and width, the grid from under the sticky
heading to the foot, three columns or more, the panel with no scroll for the longest own map and
a Bundled one in the same place with the same picture, Advanced open on a custom size, and empty
(the Bundled name unscrolled). `jobs/library.json` (`probes/ui_library.gd`) captures every state
in this layout at both sizes (the pointer parked on the sky first, so no tooltip shows).

### Play together card

`PlayTogetherCard` (`scenes/ui/play_together_card.gd`) answers one question, the italic
Fraunces eyebrow **Play together?** (`Eyebrow`, the card's own question, never a category over
a heading), on a 336x112 pill where two solid color faces meet at a clean straight seam
(`shaders/ui_wash_split.gdshader` on a `ColorRect`). Each face is its token color with one
subtle, smooth vertical gradient in OKLab lightness at its own hue: the token at the top,
0.04 L darker at the bottom (user direction 2026-10-10: the UI goes to solid colors and subtle
gradients for now; the painterly bloom, mottle, granulation, pooled rim and wandering seam
landed sloppy and come back only when painterly is revisited). A thin crisp paper line (2 px)
runs along the seam, and every edge on the card (the pill, the seam, its line, the round blot
of Join's opening, the focus ring) is drawn with one screen px of anti-aliasing measured along
its own gradient (user verdict 2026-10-10, "blurry down the middle": a soft bleed read as out
of focus). No face is ever lighter than its token, so paper words keep 4.5:1 (rest 4.97 and
5.60, hover 5.55 and 6.21); the card still hands the shader each face's words rect
(`words_rect()`, `text_rects()`: icon, title and caption as drawn) for the contrast checks, and
the `contrast` step of `jobs/play_together.json` reads the lightest pixel under them in the
real frame. **Host** is the persimmon
face on the left, "Open a room": a room needs no map (room first, user verdict 2026-10-09), so
it acts on nothing selected (`host_game_requested({})`, `SessionFlow.host_from_title` with no
path: `host_session(null)`) and maps are added in the room. **Join** is the lake face on the
right, "Enter a code". Two transparent face Buttons (`WashFace`) over the wash take the mouse
and carry the tooltips; the words sit in fixed 118 px blocks 20 px from the outer edges
(`WashTitle`, Fraunces 26, and `WashCaption`, Inter 15, both on-accent paper), so the seam's
travel never reflows them and a long caption ellipsizes. The card's shadow is a filled pill
(`WashShadow`, `WashShadowLifted`: with no center StyleBoxFlat leaves a gap as tall as the
offset) and its ring `WashRing`.

- **Pick and press.** Hover, or Left and Right on the focused pill (keys, D-pad, stick), picks
  a face: the seam swings 6% away from it over `MOTION_WASH` (0.28 s, sine out), the face
  deepens to its hover step (persimmon and lake hovers are a step deeper than rest in OKLCH,
  C6 and C8: `#A93F25`, `#266177`) and the shadow lifts. The icons never move (user verdict
  2026-10-11: a 2 px icon lift on hover read as a twitch and was removed). With keyboard
  focus a thin paper ring (1.5 px at 0.6, crisp) 5 px inside the picked face marks it too,
  inside the card's lake ring (the shader's `focus`, `focus_side`). On an end face Left or
  Right is not consumed, so focus moves on. Accept (Enter, Space, pad A) presses: the pill
  squashes to 0.97 on
  `offset_transform_scale`; Host floods the card persimmon, then asks for the room, and the
  wash settles back under the "Opening a room..." wait. The pill is the one focus stop.
- **Join in place** (user verdict 2026-10-09: there is no join screen). The lake widens to the
  whole card and becomes a room-code field (`WashField`, Inter with the code features) and a
  Join button (`WashJoin`), the one persimmon fill in Join mode, with a paper rim that parts it
  from the lake; Host's wash draws into a blot in the left cap and dries away as the back disc
  fades in with the field (`WashDisc`: raised paper with a persimmon arrow, deepening on hover
  and press, 8 px from the field; coordinator decision 2026-10-10). The disc, or Esc or pad B
  anywhere in the card, goes back with Join still picked. Focus goes to the field and editing
  starts (`edit()` after `grab_focus()`: in 4.7 focus alone does not). In Join mode the control
  with focus rings itself in paper and the card's lake ring is gone: one ring. Join (or Enter)
  hands the trimmed code to Root's `SessionFlow.join_session()`; its progress and failure come
  back through `TitleScreen.show_join_status()` on a line under the pill: "Connecting to the
  room...", "Connected. Joining the room...", or the failure in W3 words with the alert icon
  (a body line tall). Only a code no room has (`SessionFlow.NO_ROOM`) selects the code to
  correct; any other failure (the version gate's "Update TTSim to join this room", no answer)
  leaves it as typed (`show_error(message, code_wrong)`). Going back while a join is under way
  drops it (`join_canceled`, `SessionFlow.cancel_join()`).
- **One slot under the card.** The card's `slot` holds Resume (`set_under()`) and the join's
  line, which trade places (Resume is held while Join is open); it is as tall as the taller of
  Resume with its caption and a three-line failure in body type (measured as a label lays
  three lines out), so entering Join, a failure and the longest failure never move the card or
  anything below it (`test_interface_size_fit`: `test_join_in_place_moves_nothing`).
- **One fill.** While a sheet's scrim covers the title, Host's wash steps back to paper inset
  with soft ink (`step_back()`, `WashTitleQuiet`, `WashCaptionQuiet`) and takes its fill back
  when the last sheet closes.
- **Discipline** (theme probe): an instant state set kills every easing under way; pad A and B
  are added to `ui_accept` and `ui_cancel` at start (`UIManager.add_pad_accept_and_back()`);
  pad input is ignored while the window is not focused (a controller used in another game
  moved focus here). `test_painted_backdrop` reads a face's words against the wash under them
  (`wash_under()`).

**Resume** (`ResumeEntry`, `scenes/states/title_screen/resume_entry.gd`) shows only when saved
sessions exist (`SessionFile.list()`, through `TitleScreen.session_provider`): the newest named
in a quiet Ghost button by the local day it was last played ("Resume yesterday's session",
"Resume Friday's session" within the week, "Resume the session from 2 October" before it) over
a caption naming its maps ("Old Mill and 2 more maps", "Fen and 1 more map"), its words starting
where the button's do (a spacer as wide as the button's padding, icon and gap), and the older
ones, named the same way, in an overflow menu beside it, headed by its name, "Older sessions"
(a labeled separator; also the icon button's tooltip and accessible name, W7). It sits in the
card's slot (above). A choice emits `resume_requested(id)`, which Root answers with
`TableMover.keeper.resume(id)`: a new room with the session's shelf, kept tables and party. In
the room the GM's shelf rows then say what Resume found (`RoomPanel.notes_source`,
`SessionKeeper.notes()`) on a line of their own between the name and the caption (the row grows
by it, `RoomRows.NOTE_LINE`): "Changed since last time", or "Missing from your library", whose
row has no caption under it, its picture faded into the well (`RoomRows.mute_well()`, also on
the stage), no Set out, and once selected Remove from shelf on a line under it
(`RoomRows.missing_line()`, `RoomPanel.remove_requested`, `SessionChannel.unshelve()`).

### Grid scrolling

A card selected by a click or by code (`LevelGrid.select`) scrolls so it is in view, with the
section heading over its line when it stands on a section's first line, its top first when it
cannot all fit (`LevelGrid.reveal_scroll`, repeated over `REVEAL_FRAMES` 3 while the flow lays
it out). The grid clips at its own edge, a hard edge (cut cards faded to `CUT_ALPHA` 0.35 until
the title-coherent card: a fade read as a half-finished edge under the top bar). In the title the
grid runs to the window's left and bottom edges with its room inside it (`LibraryGrid`), so the
only clip a card meets is the edge under the sticky heading; a picker keeps `CardGrid`'s
6 px ring room. That edge stays a hard clip: the ui-polish card faded it with a `ScrollFade`
(`at_top`), but `ScrollFade` is a `clip_children` mask and the cards' picture wells clip their
pictures with `clip_children` too, and inside the mask every picture drew blank in a real
render (a headless test cannot see it; `test_title_screen` now asserts the grid has no mask).
A fade there needs a way that is not a clip mask.

With no map of the player's own, New map and the Bundled offer under it center on the window's
middle line rather than the left column's (`LevelGrid.alone_center`, set by the title's
`_center_empty_library`; the grid pads its flow by `LevelGrid.alone_pad`), and New map takes
`NewMapCard.empty_width_for(canvas)` (0.29 of the canvas, 420 to 560 px). Its face is a two-tone
paper wash (raised paper at the top left to inset paper at the foot, a `GradientTexture2D` the
well clips), not a flat tan block.

The map panel (same card): no tooltip covers a field's words at rest (the well and the text
cursor say they can be typed in); an open field's well spans the column round the field, and
under the well, on plain paper (inside it the well ran on as a tan strip under the field and
read as a leftover hover), the keys `MapPanel.EDIT_HINT` ("Enter saves, Escape puts it back"),
shown only while it is open, in a `FieldHint` margin (4 px over the words' 4 px step) that
stands them about 8 px clear of the open field's ring (about 4 before, ui-polish-3). Text
selected in a field (here, and in every `LineEdit` and `TextEdit`) sits on the `SELECTION` role:
opaque, a pale lake tint (`LAKE_TINT`, `#C4E2EE`) on paper and deep lake on glass; lake at 0.3
over the cream well had mixed to a muddy gray-green (user verdict 2026-10-11); showing another map closes any open field and its keys (a field
left open by one map had its keys showing over the next, ui-polish-2). The description stands
on `MapPanel.DESCRIPTION_LINES` (3) lines at most, the last ending in an ellipsis, its tooltip
the whole text (only then: `description_clamped()`), the whole text in the open field. Words past
the reserve (a long name on two lines, an open field's keys line) take their room from the
picture, down to `MapPanel.TIGHT_ASPECT` 4:1, never from the facts: the action rows never cover
the chip line or the date (test_title_screen measures this at 1280x720). A Bundled map's "..."
holds Set up tokens and Duplicate only: no Replace map file... and no Delete, since it ships
with the game. At rest a field's well is as wide as its words' widest line (`MapPanel.well_width`), so it
reaches out the same on both sides. Edit map and Reload from Blender are sized to their words
from the left edge, the same on every map. The date ends the facts' chip line when the line
fits the words' width, else stands on a line of its own a body step under it
(`MapPanel._place_when`). Dates spell their units ("3 hours ago", "1 minute ago":
`LevelCard.relative_time`).

The scroll bar is its handle alone, on the default bar's clear lane, with no track (user verdict
2026-10-10, UI_TASTE: content scroll bars are a hover-only fading handle): one helper,
`ScrollBarFade` (`scenes/ui/primitives/scroll_bar_fade.gd`, `LINGER_S` 0.8 s), a `Node` added to
any `ScrollContainer` (`ScrollBarFade.attach(scroll)`). It fades in
(`Constants.ANIM_HOVER_SOFT_IN`) while the pointer is over the list and for `LINGER_S` after a
wheel, pad or drag scroll, then out; hidden, it still takes a click or a drag where it stands,
and the pad scrolls by focus. Horizontal scrolling is disabled. It is on the library grid
(`LevelGrid` attaches it to itself, in the title and in `LevelPickerDialog`), the map panel's
words, every drawer pane (`PaneStack` wraps each pane in a scroll that carries one: the
authoring tool drawer, the Visuals drawer, the avatar builder), the Settings tabs, and the
room's shelf and drawer column. A content list gets it, not its own bar code.

### Signals

- `host_game_requested(level_info: Dictionary)` -- the card's Host (`{}`: a room needs no map),
  or the strip's Host with this map (that map, for the shelf)
- `join_requested(code: String)` -- Join in place submitted a code
- `join_cancel_requested` -- the card went back while a join was under way
- `resume_requested(id: String)` -- Resume chose a saved session
- `play_solo_requested(level_info: Dictionary)` -- the strip's Play, or a card double-clicked or
  Accepted while selected
- `build_map_requested(preset: Dictionary)` -- New map's Generate (size and seed)
- `edit_map_requested(level_info: Dictionary)` -- the strip's Edit map

`level_info` is one entry from `LevelManager.get_saved_levels()` -- the same Dictionary shape
`LevelCard.setup()` and `LevelCard.caption_for()` consume (see Level Cards below).

A card's thumbnail is captured on every in-play save -- the "Save Level" button and the Visuals
drawer's Save -- via `LevelManager.save_thumbnail()`; the Level Editor's own save does not write
one, so a level only edited there (never played) falls back to the placeholder art.

### Avatar Library

Players make their avatars ahead of time and place them in any game (user decision,
2026-10-06). The library is local to the machine (no Steam Cloud yet).

Avatars are a dev feature for now (user, 2026-10-08: not ready for testers).
`DevFeatures.avatars` (`utils/dev_features.gd`) is on only in runs of the editor binary
(the editor, CLI tests, render jobs) and off in exported builds, where the title screen's
Avatars button, the browser's Avatar tab and Edit Avatar are absent. Saved levels and
synced games with avatar tokens still load and draw them. To release avatars, delete the
flag and its three checks.

- **`AvatarLibrary`** (`utils/avatar_library.gd`): one JSON file per avatar in
  `user://avatars/<id>.json`: `{"format": 1, "id": "av_<ms>_<hex>", "name", "recipe",
  "created", "updated"}` (unix seconds; `recipe` per `ASSET_PIPELINE.md` section 10,
  normalized on load). `list()` (newest made first), `get_entry`, `save` (new, or update
  by id), `duplicate_entry`, `rename`, `delete`. A broken, foreign or unknown-format file
  is skipped with a warning and left on disk. Every call takes an optional directory, and
  the static `directory` can be pointed elsewhere (tests, render jobs); `events().changed`
  fires after every write.
- **`AvatarRoster`** (`scenes/ui/avatar_roster.gd`/`.tscn`): the title screen's Avatars
  panel. An `AvatarGrid` of `AvatarCard`s (rendered figure, name, overflow menu with Edit,
  Duplicate, Delete; Delete confirms), led by a "Make an avatar" card; an empty library
  shows an invitation. Its height follows the cards. A card opens the builder
  (`AvatarBuilder.open_for_library`), which needs no token or level and saves into the
  library on confirm.
- **`AvatarThumbnails`** (`scenes/states/playing/avatar_thumbnails.gd`): one renderer under
  the tree root draws a figure a frame on the builder preview's stage and framing, cached
  per recipe for the session.
- **In game**, the Add Token browser's Avatar tab (`AvatarTab`) lists the saved avatars
  first (one click places, `GameplayMenuController.place_library_avatar`) above "Make an
  avatar". Every builder confirm in a game offers "Save to my avatars", ticked
  (`AvatarSaveChoice`); for an avatar placed from the library (the token's local
  `avatar_library_id` meta) it offers "Update <name>" (default) or a new avatar.

### Level Cards

Saved levels are three primitives under `scenes/ui/primitives/`:

- **`LevelCard`** (extends `Button`, `Card` theme variation) -- a thumbnail, name, and caption ("N
  tokens, edited <relative time>", built by the static `caption_for(info, now_unix)`). Press selects
  (`toggle_mode = true`); double-click or Enter activates. The overflow menu (the `dots-vertical`
  icon in the thumbnail's corner) offers Edit (Level Editor), Edit map (authoring mode; the grid
  forwards it as `level_map_edit_requested`, the title as `edit_map_requested`), Rename (swaps in
  an inline `LineEdit`), Duplicate, and Delete -- Delete is disabled while `locked` is true (the level currently being played). Signals:
  `selected(level_info)`, `activated(level_info)`, `action_requested(level_info, action:
  StringName)`, `rename_committed(level_info, new_name)`.
- **`LevelGrid`** (extends `ScrollContainer`) -- lays out `LevelCard`s in an `HFlowContainer`.
  `provider: Callable` returns the level list (defaults to `LevelManager.get_saved_levels`);
  `columns` sets the grid width; `locked_path` marks one card as locked; `confirm_delete: Callable`
  lets a caller override the delete confirmation (default `UIManager.show_danger_confirmation`).
  `refresh()` rebuilds the cards, `select(path)` selects silently, `selected_info()` returns the
  selected level's info, `card_count()` returns the total. Card actions (rename/duplicate/delete)
  write through `LevelManager` and call `refresh()`. Signals: `selection_changed(level_info)`,
  `level_activated(level_info)`.
- **`LevelPickerDialog`** (`scenes/ui/level_picker_dialog.gd`/`.tscn`, extends
  `AnimatedCanvasLayerPanel`) -- a modal level chooser wrapping a two-column `LevelGrid`.
  `setup(title, locked_path = "")` sets the dialog title and an optional locked card. Choose
  confirms the selected card (double-click chooses directly); Cancel closes without choosing.
  Signals: `level_chosen(level_info)`, `closed`. Used by the room's Add a map. Its grid is `manageable = false`, so its cards drop the
  library's overflow menu, and it grows with the canvas (`_fit_grid()`): as tall as its cards
  (`LevelGrid.content_height()`), between 240 and 760 px and never past the canvas less the
  sheet's chrome and 32 px above and below, so a short library shows whole at 1080 and a long
  one scrolls.

### The room

One `RoomPanel` (`scenes/states/room/room_panel.gd`), learned once, shown two ways: full screen
on paper between maps (`RoomScreen`, Root's `ROOM` state, over the painted backdrop in the
selected shelf map's mood, `RoomPanel.selection_shown`) and as a glass drawer over the table
(`RoomDrawer`, left edge, the
drawer width token 396, `RoomPanel.SIDE_WIDTH`, opened by its tab or Tab). It replaced the host
lobby, the client's waiting view, the lobby's Change and the in-play `PlayerListDrawer`.

- **Layout.** The room: the heading (title and caption) top left, the code row (the caption
  Room code, the code in a `CodeChip`, Copy (toast "Code copied") and Invite) top right; a 396 px
  paper sheet on the left with Players and the Shelf below them (it scrolls); the selected map
  large in the center (16:9, up to 720 px wide), its name in Fraunces, how many have it, and its
  one action directly under it; and the foot, Leave session (a player) or End session (the GM,
  asks first), bottom left under the sheet, apart from the lists. The two forms share one name
  for the room (`RoomModel.room_title()`: Your room for the GM, Marigold's room for a player;
  only the caption differs, "On the table: ..." in the drawer), one code row with its caption,
  and one placement for End session, the foot (2026-10-10 once-over: it sat inside the shelf
  sheet in the room and at the foot in the drawer, under two names). The drawer stacks the same
  parts in one column with the code row on its own line under the heading, and no second picture
  of the selected map (its shelf row shows the picture, name and state): the action, "Move the
  table to Old Mill", sits directly under the shelf, and pins to the foot only when the column
  runs past the drawer and scrolls (`RoomPanel._fit_drawer()`, which also scrolls the selected
  row into view). With no move to make, a caption takes the action's place
  (`RoomModel.drawer_hint()`: choose a map, add one, or for a player, the GM moves the table).
- **Rows** (`RoomRows`). A player: a `CardThumb` portrait well with the name's initial, the
  name on its own line, and a caption line (a `KeyChip` GM tag, You, the selected map's
  download state as an icon and a word, `RoomRows.download_state()`: the lake check and Has
  it, the lake arrow and Getting it · 40% while the map comes in the background
  (`SessionPrefetch`), the soft arrow and Waiting to get it while it waits its turn, or Gets
  it at the table when that player is not fetching it; progress is lake and a word, never a
  bar, and it moves in place through `RoomPanel.show_progress()` on `progress_changed`,
  without rebuilding the rows), and on your own row
  a framed Avatar button (opens the `AvatarRoster`; the session does not carry avatar choices
  yet). A shelf map: a `ListRow` toggle with a 64x36 `CardThumb` well and its name and caption
  ("On the table", or how many have it). Both rows hold their content 8 px (`ROW_INSET`) in
  from the column, so portraits and map pictures share one left edge. A map without a
  thumbnail paints its `MapPlaceholder`, never a gray box.
- **Rules** (`RoomModel`, pure, from a `SessionChannel.summary()`). Players here only (peer 0 is
  away), the GM first then by name. The one action is the GM's: Set out this map in the room,
  Move the table to the map by name in the drawer (shown only for a map other than the one
  out). Only a live action takes `Primary`, so a screen has at most one accent fill and none
  with nothing selected. Readiness is download state ("3 of 4 have it", from the session's
  holdings), and a player reads their own first ("You and 2 others have it", "You are getting
  it · 40% · 1 of 4 have it", "You are waiting to get it · 1 of 4 have it", "You get it at
  the table · 1 of 4 have it"); Set out never waits. The GM's selection goes to the session
  (`SessionChannel.select_map()`), so every client fetches that map next. A player never reads
  the GM's copy: with
  nothing selected the center says to look over the shelf, and with an empty shelf that the GM
  is choosing the maps. The heading is computed from the current state every refresh (never
  "Host a game" or "pick a level" after a return). Copy says map, room, table, shelf, GM,
  party.
- **Selection.** Everyone can select a shelf map to look at it; players have no action. The
  selection survives a refresh while its map stays on the shelf; the drawer selects the map on
  the table when nothing is. The GM's Add a map opens a `LevelPickerDialog` ("Add a map to the
  shelf"); the pick is shelved (`SessionChannel.shelve()`) and selected.
- **Wiring.** The panel reads `NetworkManager.session` on every `session_changed`;
  `connect_network = false` (on `RoomScreen`, `RoomDrawer` or the panel) keeps tests and the UI
  tour off the network, and they feed `show_session(summary, local_id, is_gm)` directly. Signals
  to Root (the drawer) and its SessionFlow (the room screen), which connect the moves to Root's
  TableMover: `set_out_requested(key)` (`TableMover.set_out`), `move_table_requested(key)`
  (`TableMover.request_move`), `leave_requested`; `map_picked(level_info)` reports an Add.
- **Tab.** `RoomDrawer.tab_toggles()` (pure) opens or closes the drawer on a bare Tab press only
  at a table (Root `PLAYING`, nothing paused over it), with its tab shown (a session), and
  nothing else taking Tab: no `UIManager` overlay, no `AnimatedCanvasLayerPanel` up
  (`any_open()`), no focused text field, and not the measure tool, which cycles its mode on Tab.

There is no join form: a player joins in place on the title's Play together card (above). The
join screen's name field went with it; a player who never saved a name takes their Steam name
when Steam starts (`NetworkManager._name_from_steam()`).

- **Resume notes.** After Resume the GM's shelf rows say what Resume found of each map
  (`notes_source`, `SessionKeeper.notes()`, wired by `TableMover.attach_panel`;
  `show_notes()` for tests and the tour), on a line of their own between the name and the
  caption, so the caption's words stay whole (a note in the caption was cut at both sizes):
  "Changed since last time" (its map files changed, so its live edits were dropped), or
  "Missing from your library" (its folder is gone; it stays on the shelf as kept). A missing
  map's row has no caption, its picture is faded into the well (on the stage too), its action
  is disabled (it cannot be set out), and selected it has **Remove from shelf** on a line under
  it (`RoomRows.missing_line()`, `remove_requested(key)`; with `connect_network` the panel
  calls `SessionChannel.unshelve()`). On the stage the note leads the readiness line. A
  player's rows never say either. `test_room_panel` asserts a selected row's name, note and
  caption reach 4.5:1 on the lake fill on both leaves (`ON_SELECTED`; chalk_soft would be
  3.7:1).

The pause menu offers the host one quiet extra row, **Move everyone to the room** (`users`
icon, Secondary, `ui_silent`, visible only while hosting, in a group of its own between
separators, apart from Return to title); it emits `room_requested`, which
`Root.return_to_room()` answers.

---

## Settings Menu

The mix's Settings (UI mix card 3, 2026-12-01; the owner's "Good: build it" on board item 81): a
`SheetPanel` sheet on the scrim, "Settings" over "Changes apply at once." with the search field
(`%SearchBox`, an `InsetField` with its magnifier) at the right, six sections across the top
(Display, Sound, Controls, Interface, Network, About), one `SettingCard` per setting, and a footer
of More below, Reset this section (a ghost `Pebble`) and Done (the sheet's one sunflower `Pebble`,
which closes it, as Escape does; there is no close X). Sections are chosen from a labeled
`IconRail` (`SECTIONS` in `settings_menu.gd`) rather than the `TabContainer`'s own tab bar, which is
hidden; the rail drives `tab_container.current_tab`. The mix's mock drew the sections as tab
pebbles; the rail stays, its pick the ink pill (the owner on board item 103, 2026-12-01: "A: ink
pill"; the folder tab and the sunken well are gone), the same pick as the asset browser's kinds.
The header's soft rule always shows, in a 4 px box (the `SettingsHeaderRule` variation), and the
list runs through the box's gap down to the footer's top (`SettingsListBleed`), so the card its
foot cuts shows its top under the MoreBelowFade band (Display's Look: 13 px at 720p, 45 at 1080p).
Where the full list's foot would fall in the gap between two cards, or less than 8 px into a card
(`SettingsChrome.FOOT_MIN_SHOWN`), `SettingsChrome.fit_foot` lifts it 12 px into the card above
with a bare Control (`ListFootRoom`) between the list and the footer, so the guarantee holds at
every window height (`test_more_below_always_shows_the_next_card_under_the_band` sweeps 720p to
1440p in 24 px steps at Interface 100% and 140%). The rail drops its labels under `COMPACT_HEIGHT` (560
logical px).

### Structure: cards, sentences, search (card ui-settings 2026-11-15; cards since UI mix card 3)

`settings_menu.tscn` still declares every row (an `HBoxContainer`, a `Label`, then the control with
its unique name) under the scene's eight tabs, so no code that reads a control changed. When the
menu opens, `SettingsLayout` (`scenes/ui/settings_layout.gd`) makes the six tabs (Audio is Sound,
Graphics is Display and takes the Grid rows, Updates joins About, Interface is made from Interface
size, Reduce motion and Wind motion) and lays each row on its own `SettingCard` in
`SettingsSpec.TABS` order: the row's label is the card's title (or the spec's `title`), the spec's
sentence its second line, and what is left of the row its control, right-aligned and centered on
the card's middle (a slider 212 px wide with its value to its left). There are no group headings.
OptionButtons of at most four short choices show as `SegmentPills` and Text size (the Interface
size option) as a stepped slider that commits on release (`SettingsMirrors`,
`settings_mirrors.gd`): the OptionButton stays the model, hidden on its card, and the mirror
follows it on every `SettingsSession.refresh`. Display ends with the Advanced `Foldout` (ambient
occlusion, reflections, global illumination, renderer). The shortcut list (Controls) and the About
credit lines stand without cards. The cards stand 12 px apart (`BoxContainerSpaced`) in the
`SettingsCardsMargin` column, which starts on the sheet's content edge, and the first section
chip starts on the cards' edge (`SectionRailMargin`).

**Adding a setting row** (the card that brings one):

1. Declare the row in `settings_menu.tscn` like its neighbors, anywhere under a tab's `Content`.
2. Add `{"row": "<node name>", "desc": "<one plain sentence>"}` to its tab in `SettingsSpec.TABS`
   (the keys `title`, `desc_node`, `derived`, `attach`, `foldout`, `steps`, `bare` and `note` are
   documented there). A row the table misses is not lost: `SettingsLayout` puts it on a card at
   the end of its tab.
3. Write and read it in `SettingsValues.write` / `show_saved` (`scenes/ui/settings_values.gd`), give
   it its default in `SettingsValues.show_defaults`, and add it to `SettingsSpec.FULL_APPLY` when its
   change needs `SettingsApply.all` (a window, a renderer, a resize, a shader warm-up) rather than the
   preview, and to `SettingsSpec.UNDO_ROWS` when it can strand a player.

**Changes apply at once** (`SettingsSession`, `settings_session.gd`). There is no Apply and nothing
unsaved: a change is gathered for one frame, applied and saved. Rows in `SettingsSpec.FULL_APPLY`
(fullscreen, VSync, render scale, antialiasing, foliage edges, shadow cascades, ground detail, idle
throttle, eye smoothing, look, renderer, P2P) run `SettingsApply.all`, once per change; the rest run
the preview set (lo-fi, token shading and see-through, shadow quality, water, the rendering toggles,
the grid). A slider previews while dragged and writes the file on release. The display rows that can
strand a player (`SettingsSpec.UNDO_ROWS`: Fullscreen, Render scale, Renderer) offer Undo in a toast,
which puts the value before the change back; the renderer's sentence says it takes effect on
restart (`SettingsMenu.apply_startup_rendering_method` relaunches onto it then). The four
preferences in `SettingsSpec.LIVE_DEFAULTS` save through their own handlers. Closing applies and
saves whatever is still waiting (`finish`).

**Chrome beside the cards** (`SettingsChrome`, `settings_chrome.gd`, loaded by `SettingsSession`):
More below, a ghost pebble with a down chevron at the footer's left while the visible tab has cards
past the list's foot (it fades, keeps its place, and scrolls a page when pressed; the keyboard
reaches cards by focus, so it takes none), and a small-text warning on the Text size card when a
fixed size would draw the caption under 13 physical px. The list's height is snapped to whole
84 px card pitches (`SettingsMenu._snap_list`), so no sliver of a card stands over the footer; a
card whose sentence wraps is taller, and `ScrollFade` fades the one the foot cuts. The scroll
handle rests hidden (`ScrollBarFade`).

**Search.** The field filters on each card's title, the row's old label, its sentence and its tab;
every word typed must match. Cards whose title matches come before cards that only mention the
words in a sentence (`SettingsLayout._rank`). Sections with no match hide in the rail, the sheet
moves to the first section that has one, and an empty result says so. The first Escape clears the
field, the next closes the menu.

**Reset this section** puts the controls of the section on show on their defaults (sliders glide
there over `UiMotion.STATE_S`, or snap under Reduce motion), applies them and offers Undo; it is off
while that section is at its defaults. The defaults are not listed twice: `SettingsSession` reads
them from `_show_defaults(true)` plus `SettingsSpec.LIVE_DEFAULTS`.

**Keyboard and gamepad.** The section strip is one keyboard stop (`IconRail.one_stop`, UI_TASTE I2
and T-S5): Tab reaches the picked section, Left and Right move the pick and the focus along the
strip (wrapping), and Ctrl+Page Up and Page Down or the gamepad shoulder buttons step through the
sections from anywhere in the sheet. The menu opens with focus on the picked section; Tab then walks
each card's control, Reset this section and Done, and wraps. The tabs' scroll follows focus.

**Size.** The sheet takes the canvas less 32 px on each side, up to the mix's 960 by 688 logical px
(`_fit_panel`, on every canvas change, then `_snap_list`), and keeps that height for every section.

### Opening

```gdscript
var settings = UIManager.open_settings()
await settings.closed  # Wait for user to close
```

### Tabs

**Audio Tab:**

- Master Volume
- Sound Effects Volume
- UI Sounds Volume
- (Music Volume is hidden until the game has music: `SettingsMenu.SHOW_MUSIC_VOLUME`)

The sliders use a squared taper (`AudioManager.slider_to_db`); volumes saved on the old linear
one are converted once at startup. Opening Settings and Reset set controls without signals, so
neither plays a burst of ticks, and a second Reset mid-tween kills the first tween so only the
live one ends the silence; see `docs/SOUND_EFFECTS.md`.

**Graphics Tab:**

- **Quality** (first row, `SettingsQuality`, `scenes/ui/settings_quality.gd`, loaded by path from
  `settings_menu.gd`): High, Low or Lowest set Shadow quality, Shadow cascades, Ambient occlusion and
  Render scale at once; the rows stay editable and any other mix reads Custom (a disabled item).
  **Re-detect** beside it measures this computer again (`QualityBench`, no popup) and picks a preset;
  a one-line note under the row says "Chosen for this computer." while the rows match the recorded
  pick, "Measuring this computer..." while it runs and when a measurement failed. The first-run pick
  behind the title and its flag: `docs/systems/graphics_quality.md`.
- Fullscreen toggle, VSync toggle
- Lo-fi filter toggle
- "See tokens through scenery" rows (`SettingsSeeThrough`, `graphics/*` keys, applied at once by
  Apply and read again at every map load): **Token ghost** (default on; a see-through silhouette
  with an ink rim, gold while selected or hovered, of a token that foliage, rocks or walls cover:
  `TokenGhost`, `shaders/token_ghost.gdshader`; the Painted look gives it its own wash). Its
  tooltip is in `SettingsSeeThrough.apply_tooltips`. (**Occlusion fade**, the per-token reveal of
  map geometry, was removed 2026-11-15, and **Canopy fade**, the view-center window of thinned
  crowns, on 2026-11-16; an old settings file's `graphics/occlusion_fade_enabled` and
  `graphics/canopy_fade_enabled` are ignored.)
- **Wind motion** slider (`SettingsWindMotion`, `graphics/wind_motion`, 0 to 100 percent, default
  100): scales how far plants, cloth and weather lean and sway on this player's screen. It moves the
  `Wind` autoload as the slider moves (Apply saves it); 0 holds everything still, and Reduce
  motion (the OS flag or the Settings row below) also holds it still and wins. Not a level field and
  never networked.
- **Reduce motion** check (Accessibility tab, with Interface size and Wind motion; `ui/reduce_motion`, default off; saves and applies
  the moment it is toggled like Interface size, `UiPreferences`): `UiMotion.reduced()` is true when
  it is on or the OS reduce-animation flag is. Every UI animation reads it (UI_TASTE.md "2026-11-15
  foundation pass": fades of at most 0.12 s, no scale, lift, slide or stagger; hover and press keep
  their color). Reset to defaults turns it off.
- Antialiasing, shadow quality, water quality option buttons
- **Eye view smoothing** (`graphics/eye_smoothing`, below Foliage edges, default on): the eye view's
  MSAA 4x raise; off keeps the Antialiasing setting there (`SettingsGpuOptions`)
- Advanced (`Foldout`): foliage density slider, SSAO/SSR/SDFGI toggles, renderer method option button

**Accessibility Tab:** Interface size, Reduce motion, Wind motion (these three were Graphics rows).

**Grid Tab:**

- Cell tint opacity, line thickness, and fade distance sliders for the grid overlay

**Controls Tab:**

- Input Device selector (sets `InputProfile` active profile)
- Read-only keybinding display (labels update dynamically based on active profile)

**Network Tab:**

- P2P enabled toggle
- Clear asset cache button, with cache size info

**Updates Tab:**

- Current version display
- Prereleases toggle
- Check for updates button and status label

### Persistence

Settings are saved to `Paths.SETTINGS_PATH` (`user://settings.cfg`) and loaded on startup. Every
saved key keeps its name; `test_every_setting_round_trips_through_save_and_load` sets each control
to a non-default value, saves, resets and loads.

---

## Collections Manager

The player-facing word for a content library is one constant (`LibraryNames.TITLE_SINGULAR` and
`TITLE_PLURAL`, today "Collection" and "Collections"; the user has not chosen a final name, and
"library" already means the list of maps on the title). Every label, tooltip, caption, toast
and error of this feature is built from `LibraryNames`, and `test_library_manager.gd` fails when a
string literal in the files that show it holds the word, so a rename is a one-line change.
Internals, files, settings keys and docs keep "library".

`LibraryManager` (`scenes/ui/library_manager/`, an `AnimatedCanvasLayerPanel` built in code on
`LAYER_DIALOG`, the sheet 1120 wide and no wider than the canvas less its margins) follows the
menu design language: a `MenuHeader` ("Collections", a caption that says they hold art and
settings, never programs, closable), the body, and a footer with the last thing that happened
(an icon and words), Refresh, Import file... and Import folder... (Secondary, icons
rotate-clockwise, upload and folder) and Done (the one Primary). The body is two columns divided
by a rule: at the left the summary ("2 collections need attention", with an alert icon, hidden
when none does), a scrolling list, Verify all and its one result list, the cache row of the
downloaded collections and the persistent hint ("Drop a .ttlib or .zip here, or use Import.", and
a "Find collections" button only when `LibraryNames.CATALOG_URL` names a catalog); at the right
the selected one's card (`LibraryDetail`), each scrolling inside a height the canvas allows (the
sheet fits the 1280x720 canvas, `test_library_manager.gd`).

A list row is a `LibraryRow`: the `ListRow` toggle button holding three lines (name in `Body`,
"v0.3.1 by Author" and "2 assets, 1 biome · 5 KB" or, for a collection that fails, its plain first
sentence, in `Caption`, which turn to the `...OnSelected` variations on the selected fill), then TWO
FIXED COLUMNS that every row has, so chips line up (`test_library_manager_ux.gd` measures their x):
the origin `Chip` (Built in, Yours, From host) in an 84 px slot, and the state in a 152 px slot, which
holds the `CheckButton` switch, or, for a collection that fails, the "Needs attention" pill
(alert icon and words in the danger tone on a `Chip` with a danger edge) INSTEAD of the switch
(owner decision 2026-10-25: failing collections show no ON switch). A failing row's text and chip
are dimmed to 62 percent, never its pill; the selected row carries a chevron marker; an off
collection says "Off" in its caption; a second folder holding an id already listed shows its
folder's name in the caption and is addressed by the key `id@folder`. Core's and a developer
override's switch is disabled with a tooltip saying so.

The card is a heading, the version / author / license line (the game's placeholder license reads
"Included with the game"), the origin and state `Chip`s, the description, the reasons first when
the collection fails (each a plain sentence and what to do, `LibraryReasons`: "This collection
needs Core 9 or newer; this game has 1.0. Update the game or remove it."; the technical text sits
behind a "Show details" toggle), a `FactsGrid` (Holds, Size, Needs with a tinted icon per
dependency, Link, Folder with a Copy path button), the biomes as three-across strips, the warnings
as icon lines, and the actions in a wrapping row: Verify (`circle-check`), Show in folder and Remove
(`x`), the last two only for a collection the player installed (a duplicate's Remove leads, in the
Danger style); Remove opens `show_danger_confirmation` naming the saved maps that use it. Verify
draws a bar, a line of words, Stop (which stops it: `test_verify_stop_ends_the_check_early`) and one
icon line per failing file in plain words.

`LibraryInstallCard` is the sheet an import goes through (600 wide, scroll inside it): while the
archive is read it shows a bar and Cancel; then the facts (the first row names the file it was read
from), the dependency lines, every warning and the line "This collection only contains art and
settings, never programs." with Cancel and Install (the primary). For an id already installed the
primary and the sentence follow how the file compares with the installed one: a newer file
"Replace v0.3.1 with v0.4.0" (and how many more assets it holds), the same version "Reinstall" (a
repair), and an OLDER file is refused ("This is version 0.2.0; 0.4.0 is installed. Remove the
installed one first if you want the older version.", Close alone). A file the importer or the reader
refuses shows "This file cannot be imported", its reasons and Close alone. Pressing Install does
not close the card: it goes busy ("Installing...") and the flow answers. On a FAILURE (a refused
move, a disk that cannot make the folder, staged files that are gone) the card STAYS with the reason
in red with an alert icon under its content, Retry (when trying again can work) and Close; the
manager's footer says it too and a toast draws above the scrim. The card stands on the manager's
scrim when the manager is open (one scrim, UI_TASTE G1) and leaves the manager visible but
dimmed behind it (`AnimatedCanvasLayerPanel._dims_panel_below`). Drops: the title routes a
`.ttlib`, a `.zip` or a folder that holds a `library.json` to the card and everything else to the
Blender map check; the open manager takes any dropped path and shows the refusal for a wrong one.

The mismatch dialog of a map whose collection is missing (`LibraryMismatchDialog`) says in one
sentence per collection what is missing, shows its link when the map's record or the installed copy
has one, offers Import file... and Import folder... in place (a successful install ends it with
`MapLibraryGate.RETRY` and the gate checks the map again before it asks), Manage collections (the
manager opens over its own scrim, a frame after the dialog has left) and "Open without those
collections".

Keyboard: Up and Down move the selection through the list, Right goes from a row to its switch and
Left back, Enter and Space act as on any button, Escape closes an open card first and then the
manager. Every state has a cue that is not color alone: the switch position, "Off" in the caption,
the pill's icon and words, the marker on the selected row.

Rescanning (nothing watches the disk, owner 2026-10-25): the folders are read again when the sheet
opens, when the window regains focus while it is open and on Refresh, each behind a cheap
fingerprint of the folders (`LibraryRegistry.disk_signature`: one directory listing per root and
two stat calls per folder); a full rescan runs only when that differs, or on the button. With the
sheet closed it costs nothing.

Button shadows (`ShadowGutter`, `scenes/ui/primitives/shadow_gutter.gd`): a raised button's shadow
(paper: size 10 dropped 4; a lifted card 18 dropped 8) and its focus ring (4, 8 on glass) lie
outside its rect, and a `ScrollContainer` (or any `clip_contents` or `clip_children` control)
clips to its own rect, so a button flush with the container's edge lost its shadow there (Verify in
this card, 2026-10-25). Every scroll that hosts buttons is wrapped with `ShadowGutter.wrap(scroll,
kind)` (RING, GLASS_RING, BUTTON or CARD room: it sets the `ShadowRoomRing`, `ShadowRoomGlassRing`,
`ShadowRoomButton` or `ShadowRoomCard` ScrollContainer variation, which `painted_theme_base.gd`
defines in both themes from the same constants; `outset` keeps the content where it was by
growing the clip outward, a `ShadowOutset` holder), and `test_shadow_gutter.gd` instantiates the
screens and sheets and fails on any
button whose shadow a clipping ancestor would cut and on any constant that no longer equals what
the themes draw. A new panel with a scroll around buttons wraps it, and adds itself to that test.

Judge it from `tools/render_jobs/jobs/library_manager.json` (1600x900 and 1280x800; JOBS.md).

---

## Pause Menu

`PauseOverlay` (`scenes/states/paused/pause_overlay.gd`) is shown when the game is paused (ESC
during gameplay).

### Features

The scene holds only the shell: `_on_panel_ready()` builds a `MenuHeader` ("Paused" / "Esc to
resume") and the rows through `UiActions`. **Resume** is the only accent action, continuing play.
**Set up tokens** is still GM-gated (`NetworkManager.has_gm_access()`): it resumes and opens the
level editor on the map on the table (the title's name for it, `TitleScreen.SET_UP_TOKENS`).
There is no Change map: the table moves to another map from the room drawer (see Table moves
below). **Settings** opens the settings menu. For the host only, **Move everyone to the room**
stands in a session group of its own, a separator above and below it (`room_separator`,
`show_room_row()`), so it never reads as a sibling of leaving: it moves every player at once,
and its first word is not Return to title's (2026-10-10 once-over: as "Return everyone to the
room" directly above "Return to title", with the same weight, the two read as one kind of
action). **Return to title** and **Quit game** are `Secondary` and still confirm before acting.

### Leaving the table

Move everyone to the room (the host's) asks nothing in the menu: it emits `room_requested`,
and Root resumes and moves the table to the room (see Table moves below). Return to title and
Quit game confirm through
`_confirm_leaving()`, the question naming the action as its button does ("Return to title?" /
Return to title, W2). The message is the cost by role (`leave_consequence(networked, host,
unsaved)`): the host's leaving ends the session for every player, a player's leaves it to the
others, and "Token moves you have not saved to the map will be lost." appears only when the
table's tokens differ from the map as saved. Root hands the menu the table as it opens
(`watch_table(LevelPlayController)`): `tokens_unsaved` asks
`LevelPlayController.has_unsaved_tokens()` (`TokenSaveState`: placements snapshotted when the
level loads and after each save, against the live tokens, with a 10 cm move and 30 cm settle
tolerance), and `save_map` saves as the play HUD's Save map does, for a player who can save. A
leave that loses something (unsaved moves, or the session for everyone) is a `Danger` confirm
with Cancel focused; with unsaved moves it also offers **Save first** (the alternate action:
save, then leave; a failed save stays). A leave that loses nothing is a plain confirm. Over the
pause menu each confirm stands on the pause menu's scrim in place of its sheet (one scrim, see
[Confirmation Dialogs](#confirmation-dialogs)).

### Behavior

- Game tree is paused (`get_tree().paused = true`) only in local, non-networked games — a networked
  game keeps running with the pause menu as an overlay, so other players are unaffected
- `PauseOverlay` itself runs with `process_mode = PROCESS_MODE_ALWAYS` so it stays interactive and
  animates whether or not the tree is actually paused
- ESC toggles pause on/off

### Table moves

The room drawer's Move the table here and the pause menu's Move everyone to the room are one
operation (`TableMover`, `scenes/table_mover.gd`; the engine side is in NETWORKING.md "Table
moves"). A move asks nothing (direct gestures, not forms): the table is kept for the session as
it is, and every peer sees `TableMoveNotice`, a glass chip (the `Toast` variation) at the top
center on layer 90. Its icon (map; users for the room; restore for a discard; floppy for a
reload after a save) is tinted with the lake role. Its sentence is one translated template
with placeholders: the GM reads "Moving the table to <map> in 3", "Returning everyone to the
room in 3" or "Putting <map> back as it was saved in 3"; a player reads who moves it and where,
"Marigold is moving the table to Fen Crossing in 3". The count is its own label in the H3
face with tabular figures (`TableMoveNotice.tabular()`), so the chip never changes width as it
counts; a long name is shortened to keep the words within `MAX_SENTENCE_WIDTH` (520): the GM's
name to its first words and an ellipsis ("Marigold…", never fewer than six characters, so "The
Keeper" is never cut to "The"), then the map's with an ellipsis, the whole names in the chip's
tooltip. The GM's chip ends in **Stay here** (the quiet glass button, as Add token, framed at
3:1 in the track role), which calls the move off for everyone (the move's undo, I4). The chip
only fades in and out (M7).

Save into map and Discard changes are the shelf's, not the move's. A map with changes this
session (`TableMover.changed_maps()`: a kept state, or the table that is out when it differs
from its map) reads "Changed this session" on the GM's shelf row ("On the table · changed this
session" for the table; `RoomModel.shelf_caption()`), in the room and in the room drawer (which
reads the table again each time it opens), and in the room under the selected map's picture
too. Selecting a row never moves the table, in the drawer either: a row click only selects
(so the GM reaches any changed map's actions), and the move is the action under the shelf,
Move the table to <map>. Its row, once selected, has a line under it
(`RoomRows.changes_line()`): **Save into map**, only for a map with a level folder in this
library, and **Discard** (Discard changes in its tooltip; the two keep one line in the 396
column); without a folder a caption over Discard says why ("Kept for this session; not in your
library"). A full shelf scrolls (the room's side sheet takes the full height, the drawer's
column pins its action and foot), with the selected row and its line scrolled into view. Each
opens a confirm on the 420 width token whose title wraps rather than widen the sheet
(`ConfirmationDialogUI.hold_width()`) and that names its consequence (W2), the map's name in the
title only: Save into “Old Mill”? / Every later session sets it out as it is now. (a Primary
confirm; when the table's terrain is written, "The table is set out again from it for
everyone."), and Discard the changes to “Old Mill”? / It goes back to how it was saved. (a
Danger confirm with Discard changes set apart at the left, Cancel alone at the right and
focused, `ConfirmationDialogUI.set_confirm_apart()`). A save that fails says what failed, why
and how to recover (W3: "Could not save into “Old Mill”: its terrain file could not be written.
Your changes are still kept. Check that your maps folder is not full or read-only, then try
again."), on an error toast that wraps at 420 and stays up as long as its words take to read
(`ToastContainer.reading_seconds()`: 1.5 s and three words a second, never under the 3 s
default; every toast follows it). Captures: `tools/render_jobs/jobs/table_moves.json` (the
shelf rows in the room and the drawer, a full shelf in both at 1280x720, the chip's filmstrip,
a player's chip, the chip at dusk, long names in the chip and the confirms at 1280x720, the
save error).

---

## AudioManager

Centralized audio management for UI and game sounds.

### Audio Buses

| Bus    | Purpose                |
| ------ | ---------------------- |
| Master | Overall volume control |
| Music  | Background music       |
| SFX    | Sound effects          |
| UI     | UI interaction sounds  |

### Playing Sounds

```gdscript
AudioManager.play(&"confirm")   # any sound declared in tools/sfx_spec.py
```

`play()` is the only entry point. Gain, pitch jitter, cooldown and priority come from the
manifest (`assets/audio/sfx_manifest.json`, written from `tools/sfx_spec.py`), and one frame's
requests coalesce to the highest-priority sound per bus, so a button that confirms and closes a
dialog is heard once. Names, tiers and how to add a sound: `docs/SOUND_EFFECTS.md`.

A loop (a manifest entry with `"loop": true`, the fire's roar) is the exception: `play()`
refuses it with a warning, and the node that owns its source plays it on its own positional
players, taking the stream from `AudioManager.loop_stream(&"name")` and the bus and gain from
`sound_entry()` (`FireSound`; SOUND_EFFECTS.md "Loops").

### Volume Control

```gdscript
# Set volume from a slider position (0.0 to 1.0); squared taper, so 0.5 is -12 dB
AudioManager.set_bus_volume("Master", 0.8)
AudioManager.set_bus_volume("SFX", 0.5)

# Get current volume, as a slider position
var vol = AudioManager.get_bus_volume("SFX")

# Mute/unmute
AudioManager.set_bus_mute("Music", true)
var is_muted = AudioManager.is_bus_muted("Music")
```

### Adding a Sound

A spec entry in `tools/sfx_spec.py`, `tools/generate_sfx.py --install`, and a
`play(&"name")` call; see "Adding a Sound" in `docs/SOUND_EFFECTS.md`.

---

## Overlay & Modal System

UIManager tracks registered overlays and the app state for ESC key handling.

### Priority Order (ESC key)

1. **Overlays** - anything registered via `register_overlay()`: Level Editor, Settings, Help,
   Asset Browser, the `LevelEditPanel` Visuals drawer, the `AuthoringPanel` (for the whole
   authoring session), etc. `UIManager._unhandled_input()` closes
   the top of the overlay stack first, before anything else
2. **Pause Toggle** - if no overlay is open and the app state is `PLAYING`/`PAUSED`, pause/unpause

Confirmation dialogs (modals) are not part of this stack: `ConfirmationDialog` consumes `ui_cancel`
in its own `_unhandled_input()` independently, so an open dialog dismisses on Escape without going
through `UIManager`'s overlay or pause handling.

### Registering Overlays

Any UI that should respond to ESC must register:

```gdscript
func _on_open():
    UIManager.register_overlay(self)

func _on_close():
    UIManager.unregister_overlay(self)
```

For overlays extending `AnimatedVisibilityContainer`:

```gdscript
func _on_before_animate_in() -> void:
    UIManager.register_overlay(self)

func _on_before_animate_out() -> void:
    UIManager.unregister_overlay(self)
```

For overlays extending `AnimatedCanvasLayerPanel`:

```gdscript
func _on_panel_ready() -> void:
    UIManager.register_overlay($ColorRect as Control)

func _on_before_animate_out() -> void:
    UIManager.unregister_overlay($ColorRect as Control)
```

### Help Overlay

`HelpOverlay` (`scenes/ui/help_overlay.gd`, triggered by F1) is built entirely in code from
`_get_shortcut_data()`: a `MenuHeader` ("Keyboard shortcuts", closable), then one `SectionHeader`
per group (Navigation, Tokens, Tools, General) with its rows underneath, each row a `KeyChip`
140 px wide (`CHIP_MIN_WIDTH`) holding the key label next to the action text.

### Overlay Requirements

`UIManager._close_top_overlay()` checks for these methods in order and calls the first one present:

- `request_close()` method — preferred for an overlay that may need to veto or prompt before
  closing (e.g. an unsaved-changes confirmation). The overlay owns the decision entirely;
  `_close_top_overlay()` does nothing else once it calls this. See `LevelEditPanel`'s
  `request_close()` in the [LevelEditPanel](#leveleditpanel-in-game-edit-mode) section below.
- `animate_out()` method
- `close()` method
- `hide()` method (fallback)

---

## DrawerContainer

Reusable slide-in/out drawer panel with a tab handle. Extends `Control`.

### Features

- Configurable edge (`LEFT` or `RIGHT`)
- Independent panel and tab animations
- `reveal()` / `conceal()` to show/hide the tab handle
- `open()` / `close()` / `toggle()` for the drawer itself
- Optional open/close sounds via `play_sounds` export
- Subclass lifecycle hook: override `_on_ready()` to configure and populate content
- `set_tab_badge(visible)` toggles a small accent dot at the tab's top-right corner
- `set_tab_tooltip(text)` sets the tooltip shown when hovering the tab handle
- Subclass hook: override `_can_close_from_tab()` to veto a close started from the tab
  button (e.g. to prompt about unsaved changes). A programmatic `close()` is never vetoed

### Usage

```gdscript
extends DrawerContainer
class_name MyDrawer

func _on_ready() -> void:
    drawer_width = 200.0
    tab_text = "Menu"
    # Populate content_container with your UI
    var label = Label.new()
    label.text = "Hello"
    content_container.add_child(label)
```

### Icon Tabs

Use `tab_icon` instead of `tab_text` to show an SVG icon on the tab handle. The icon is tinted with the theme's accent color and padded consistently. SVG files must use `fill="#ffffff"` (white) so the tint applies correctly — see the [Icons section in THEME_GUIDE.md](THEME_GUIDE.md#icons).

```gdscript
func _on_ready() -> void:
    tab_icon = preload("res://assets/icons/ui/sun.svg")
    drawer_width = 350.0
```

### Rail mode

Set `rail_items` in `_on_ready()` to replace the single tab with an `IconRail` showing one icon per pane instead of one icon for the whole drawer. Clicking an item opens the drawer and emits `pane_requested(id)`; clicking the active item closes it; `open()` with nothing selected reopens the last pane. Badge a single item with `set_rail_badge(id, true)`; `set_tab_tooltip()` only applies in single-tab mode. See [THEME_GUIDE.md's Rail Mode section](THEME_GUIDE.md#rail-mode) for the full example.

The rail panel is `tab_width` wide (44: 36 px items and 4 px padding each side; a narrower
`tab_width` grows to fit the items), and every item and the selected item's indicator lie
inside it (`IconRail.indicator_rect()`, `test_drawer_container`). The indicator sits on the
rail's side facing the panel, joining the selected item to the pane it opened, as the avatar
builder's rail does: on the outer side it ran to the rail's rim at the authoring drawer's top
item and read as cut (2026-10-10 once-over). Each pane scrolls with a hover-only fading bar
(`ScrollBarFade`, through `PaneStack`), and a pane that runs past the bottom fades there
(`ScrollFade`, as the Settings tabs do), so something says more is below: at 720p the
authoring Biome pane's last row was cut with nothing to say so. The drawers set
`PaneStack.bar_in_margin`: each pane's scroll reaches past the stack by the bar's width, into
the drawer's margin, and reserves that lane at all times (`SCROLL_MODE_RESERVE`), so the bar
lies in the margin rather than in a gutter taken from the pane. A pane is then the content
column's width whether it scrolls or not and ends on the same edge as the rows pinned above
or below it (the authoring map name, the Visuals foot); the gutter left the biome tiles 7 px
short of the map name field (2026-10-10 round 2).

`IconRail.set_item_active(id, on)` tints an item as active without selecting it (footer toggles; the Visuals drawer's Events item while a GM's brush or preset is out). The tint is held (`_held_active`) through `select()` and `deselect()`: a drawer that closes deselects its rail, and before this the close (the GM's first press on the board sends the drawer aside) cleared the Events tint, so the item that reopens the brush's pane showed nothing. Only `set_item_active(id, false)` clears it (PlayEvents' `armed_changed` when the brush is put away).

### Exports

| Property          | Type       | Default | Description                           |
| ----------------- | ---------- | ------- | ------------------------------------- |
| `edge`            | DrawerEdge | `LEFT`  | Which screen edge the drawer docks to |
| `drawer_width`    | float      | `220`   | Width of the panel                    |
| `tab_width`       | float      | `36`    | Width of the tab handle               |
| `tab_text`        | String     | `""`    | Text label on the tab handle          |
| `tab_icon`        | Texture2D  | `null`  | Icon on the tab (hides text when set) |
| `rail_items`      | Array[Dictionary] | `[]` | Item specs; replaces the single tab with an `IconRail` (rail mode) |
| `slide_duration`  | float      | `0.25`  | Animation duration                    |
| `start_open`      | bool       | `false` | Open on ready                         |
| `play_sounds`     | bool       | `true`  | Play open/close sounds                |
| `tab_top_margin`  | float      | `12`    | Tab offset from top edge              |
| `start_revealed`  | bool       | `false` | Show tab on ready                     |

### Existing Implementations

| Drawer | Edge | Tab | Purpose |
|--------|------|-----|---------|
| `RoomDrawer` | LEFT | `users.svg` icon (and Tab) | The room over the table in a session: players, the shelf, Move the table to the selected map (see [The room](#the-room)) |
| `LevelEditPanel` | RIGHT | rail of seven icons | Real-time level editing during gameplay (see below) |
| `AuthoringPanel` | LEFT | rail of three tools + four footer actions | Authoring mode's tools, save and leave (see [Authoring Mode](#authoring-mode)) |

Rail-mode helpers beyond badges: `set_rail_item_enabled(id, on)` (a tool not available yet).

See `THEME_GUIDE.md` for styling details.

---

## Authoring Mode

Root's `AUTHORING` state (`scenes/states/authoring/`; flow and data in
[ARCHITECTURE.md's Authoring Flow](ARCHITECTURE.md#authoring-flow)). The screen is the game
view itself, with one piece of chrome: the `AuthoringPanel` rail on the left edge.

### New map dialog

`NewMapDialog` (`new_map_dialog.gd` / `.tscn`, an `AnimatedCanvasLayerPanel` on
`LAYER_DIALOG`) is the only question before a new map: a `MenuHeader` ("New map", closable),
a Size `TileField` (100 / 150 / 200 ft as words alone on 40 px tiles, 20 / 30 / 40 squares
in the tooltips), a Start from `TileField` of the palette biomes' pictures plus Bare ground
(the bare surface's albedo), then the enclosed places (`NewMapDialog.enclosed_biomes`: a def tagged
`enclosed`, core's crypt and dungeon, less `HELD_BACK_PLACES`) as picture tiles at the end of the
same grid, so ten open places and two enclosed ones fill the wide sheet's two lines and one tile is
ever marked. An enclosed tile's picture has no sky: an engine crop of a new map of that place in play
(its seed room and lamp), `assets/enclosed_tiles/<place>.png`, cut from a windowed render job's frame
at the strip's size, or the rock's ink when there is none (`drawn_enclosed`). Picking one hides the
Landform row and its caption inside a box that keeps their height (the sheet does not jump), the
header says "Pick a size and a place to start from." and the ground caption reads "A dungeon starts
as solid rock. Drag across it to carve your first room." (`enclosed_note`). Three columns,
`photo_icons` so pictures draw untinted at their
size, with the ground the choice implies ("Ground: forest floor") at the end of its caption
line (`TileField.show_note`). A biome's picture is `BiomeThumbnail.of()`: the palette's gray
studio render with the gray keyed out over a small painted landscape (the backdrop's morning
sky, a hazy far ridge the biome's id draws, the biome's own ground surface lifted luminous,
the contact shadows kept as shade); the authoring drawer's Biome tiles and Place foldouts use
it too. On the 1280x720 canvas (150% on 1080p) all three fields show without scrolling
(`test_interface_size_fit`). Under it a Landform `TileField`
(P5-3): one glyph tile per `StartingLandform.KINDS` entry, in that order and all on one row
(`columns` = the kind count), tile ids `landform_<kind>`, labels from `StartingLandform.NAMES`,
icons `assets/icons/ui/landform-<kind>.svg`, and a caption under the row that is the chosen
kind's `CAPTIONS` entry (it describes the landform, never a feature this seed may not draw).
The default is `StartingLandform.DEFAULT` (Valley) with a biome and Flat with Bare ground:
picking Bare ground switches the row to Flat, and picking a biome again brings back the
landform shown before, unless the author picked one in between. Nothing to type. The footer
is Cancel (Secondary) and Create map (the one primary). Temperate forest is preselected.
`map_chosen({size_ft, biome_id, landform, seed})` with a fresh seed; while a landform other
than Flat opens, the loading line names it ("Shaping the valley...",
`NewMap.opening_status`); Escape, Cancel and the close button
emit nothing. It registers its backdrop as an overlay like `LevelPickerDialog`.

Since content library step S6 the footer also holds "Manage collections..." at its left (an
`InlineAction`, `manage_button`, always in view whatever the fields above scroll), which opens
the collections manager over the dialog ([Collections Manager](#collections-manager)). The
"Start from" fields live in one holder (`BiomeFields`) that the dialog builds again on
`EventBus.foliage_library_changed`, keeping the pick when it still exists, so switching a
collection off or adding one shows at once with no reopening.

### Tool drawer

`AuthoringPanel` extends `DrawerContainer` (LEFT, rail mode, 396 px, the drawer width token
of UI_TASTE S5 as the room drawer; at 320 the two-column Biome tiles' longest labels ran
within a few px of the tile edges at 720p). The Advanced rows (size, strength; the Water
pane's width and flow) are stacked `PropertyRow`s, as the Visuals drawer's. Rail items: Biome
(`trees`), Thin / Clear (`eraser`), Place (`tree`), Sculpt (`mountain`), Paint (`brush`),
Water (`droplet`), Bridge (`building-bridge`).
Footer items: Undo
(`arrow-back-up`) and Redo (`arrow-forward-up`), disabled while `AuthoringHistory` has
nothing to offer; Save (`device-floppy`, badged while there are unsaved changes); Leave
(`door-exit`). Item ids double as node names for `game_click_control`: `biome`,
`thin_clear`, `place`, `sculpt`, `paint`, `water`, `bridge`, `undo`, `redo`, `save_map`,
`leave_authoring`. On a
dressed Blender map Sculpt and Paint are disabled and their tooltips say why ("Sculpt: not on
a Blender map, whose ground is the map file's"; `AuthoringPanel.set_tool_available`,
`DrawerContainer.set_rail_item_tooltip`), since the ground there is
the GLB's own (`AuthoringEditor.can_sculpt()` / `can_paint()`). Water there is disabled the
same way unless the document already has water painted over the GLB, which it can still
erase: then the rail item stays enabled with a tooltip saying so, and the River, Pond and
depth tiles are disabled (`set_water_available(carves, has_water)`). Bridge there is disabled
the same way unless the document has water ("Bridge: crosses water made with the Water tool;
a Blender map's own water is part of the map file"; `set_bridge_available`): crossings snap
to document water, and a GLB's water plane is not in the document. The drawer content is a Map name `LineEdit`
(`MapNameEdit`, the one text field; placeholder "Untitled map") above a `PaneStack` with one
pane per tool. Each pane is a `MenuHeader` with a short caption, a wrapped caption line
saying the tool's gestures (`BiomeHint`, `ThinHint`, `PlaceHint`; MenuHeader captions do not
wrap, so long text there widens the drawer past its closed position), what the tool needs,
and nothing numeric in the main flow:

- **Biome**: `BiomeField` lists the palette biomes (two columns, labels trimmed to the last
  two words, full name in the tooltip). Picking a tile emits `biome_selected`: the Biome brush
  paints that biome, its assets and ground surface start loading in the background, and its
  Place group opens.
- **Thin / Clear**: nothing to pick.
- **Place**: one `Foldout` per palette biome headed by its thumbnail (`Foldout.icon`), each a
  three-column `TileRow` with a tile per species big enough to place by hand (large, medium
  and small size classes; ground cover is only painted). Tile ids are
  `<biome id>|<species key>`, labels read "Dwarf pine", icons are the `tree` / `leaf` /
  `grain` glyphs by kind. One selection across all groups; picking emits `place_selected`.
  Per-asset thumbnails would read better than glyphs; they could be rendered once at startup
  from the palette GLBs (not built).
- **Sculpt**: `SculptField`, four tiles in one row: Raise (`arrow-bar-up`), Smooth
  (`wave-sine`), Flatten (`fold`), Tier (`stairs-up`); ids and node names `sculpt_raise`,
  `sculpt_smooth`, `sculpt_flatten`, `sculpt_tier`. Raise is preselected. Picking a tile emits
  `sculpt_selected(op)` (a `HeightBrush` operation) and activates the Sculpt brush. The hint
  line (`SculptHint`) says the modifiers. No numbers in the main flow.
- **Paint** (P3-6): three `TileField`s of palette surface swatches, grouped by the surface's
  role: Built (`PaintBuiltField`: Cobblestone, Dirt track, Flagstone, Planks, Stone tiles),
  Ground (`PaintGroundField`: Grass, Moss, Sand, Mud and the other ground surfaces) and Rock
  (`PaintRockField`: Rock, Basalt, Sandstone). Built comes first because paths and yards are
  what the tool is mostly for. Three columns, `photo_icons`, the swatch a 52 px crop of the
  surface's albedo (`SwatchTextures.palette_thumbnail`), readable labels
  (`AuthoringPanel.surface_label`: "dirt_road_packed" reads "Dirt track"), and a tooltip
  saying what painting it does (a built surface clears the plants under it; ground covers
  walkable ground; rock restyles a face). Tile ids and node names are `paint_<surface>`. One
  selection across the groups; Dirt track is preselected, so the tool paints at once.
  Picking a tile emits `paint_selected(surface)`, which warms the surface's textures
  (`AuthoredTerrain.warm_surface`) and activates the Paint brush. The swatches cost one
  texture decode each, so `ensure_paint_tiles()` builds them once, under the loading screen
  (the controller calls it) or on the pane's first show; their albedos are queued on the surface
  prebake lane as the open starts and `warm_paint_swatches_async` waits for each instead of
  baking it in a frame (card authbake). The Biome pane's and Place foldouts' pictures are
  `BiomeThumbnail.of(..., deferred)`: a placeholder that repaints itself once the lane has the
  ground map (`SurfaceWait`). When all eight paint slots hold
  paint, the tiles of surfaces not on the map are disabled and their tooltip says why
  ("All 8 paint slots hold paint. Erase one surface completely (Ctrl+drag) to free a slot.";
  `set_paint_limits`), and a refused press shows the same line as a warning toast. The hint
  line (`PaintHint`) says the gestures, that paths stop at rock faces (climb with a ramp) and
  that built surfaces clear plants.
  **Built order per map (2026-09-27):** the Built tiles show the path surfaces of the biomes
  on the map first: the palette's `path_surfaces` (ASSET_PIPELINE section 9) of each biome in
  `MapDocument.biome_ids` order, then of the base surface's biome (the palette's first biome
  on it), unioned and deduplicated, then every other built surface in palette order
  (`AuthoringPanel.paint_order`; it orders, never filters). With no biome listing paths the
  order is the palette's. The controller re-orders on every edit, undo and redo
  (`AuthoringController._refresh_paint_order` -> `AuthoringPanel.order_paint_tiles`, a no-op
  while the biome list is unchanged; tiles are moved, not rebuilt). Until the author picks a
  Paint tile in the session, the preselected surface follows the order (the first listed
  path, else Dirt track), so a badlands map starts on its own track rather than one that
  vanishes on red sand; once picked, re-ordering never changes the selection.
- **Water** (P4-4, `WaterToolPane`, `water_tool_pane.gd`): a Shape `TileField` with River
  (`ripple`, "Draw a river: it flows the way you draw it, always downhill; a steep drop makes
  a waterfall", P4c-5) and Pond (`circle-dashed`, "Paint a pond or a lake: still water in a
  basin"), a Depth `TileField` with Ankle (`shoe`), Waist (`walk`) and Deep (`swimming`), and
  under it a one-line hint of what the depth means for tokens ("Ankle deep: a stream tokens
  wade across.", "Waist deep: tokens wade, slowly.", "Deep: tokens swim, floating at the
  surface."). Tile ids and node names `water_river`, `water_pond`, `water_ankle`,
  `water_waist`, `water_deep`; River and Waist are preselected. Picking a tile emits
  `water_shape_selected` / `water_depth_selected` and activates the Water brush. The hint line
  (`WaterHint`) says the gestures, that a river falls by itself over a steep drop, that the
  ground stays carved when water is erased, and that sculpting never makes or moves a fall
  (P4c-5 wording: "River: draw its line from where the water comes to where it goes; over a
  steep drop it falls by itself. Pond: paint an area; start inside a pond to grow it.
  Shift+wheel or [ and ] set the width. Hold Ctrl as you press to erase water; the ground
  stays carved (Sculpt's Smooth fills a dry channel). Sculpting never makes or moves a
  waterfall: erase the river and draw it again."). No numbers in the main flow: its
  `Advanced` foldout (`WaterAdvanced`) holds Width (the full channel, twice the brush radius,
  "Stream" / "River") and Flow (the river's flow speed 0 to 2, "Still" / "Rushing"), values
  hidden.
- **Bridge** (P4b-2, P4d-3, `BridgeToolPane`, `bridge_tool_pane.gd`): a Crossing `TileField`
  (`BridgeKindField`, four columns, one row of 64 px tiles in the drawer) with Planks
  (`bridge-plank`, "A plank footbridge: arched boards on posts, bank to bank"), Stones
  (`stepping-stones`, "Stepping stones: flat rocks one stride apart, just above the water"),
  Arch (`building-bridge`, "A stone arch: a barrel of the biome's rock with a paved deck and
  parapets, bank to bank") and Ford (`ford`, "A ford: a gravel bar just under the surface with
  marker stones, for wading across"); ids and node names `bridge_plank`, `bridge_stones`,
  `bridge_arch`, `bridge_ford`; Planks preselected. Picking a tile emits
  `bridge_kind_selected(kind)` and activates the Bridge tool. The hint line (`BridgeHint`) says
  the gesture, that bridges cross calm water and not a waterfall (P4c-5), what an arch and a
  ford need (P4d-3), the width keys,
  Ctrl-click to remove, and that a crossing follows later edits and goes with its water
  (wording: "Drag a line across a river or pond, from one bank to the other: the crossing
  finds the banks and sizes itself. Bridges cross calm water, not a waterfall. Arches cross
  like planks; a ford needs wadeable water (its width runs along the river). Shift+wheel or
  [ and ] set its width. Hold Ctrl and click a crossing to remove it. A crossing follows later
  edits to its banks and goes when its water does."); while the map has no water a second
  line (`BridgeWaterHint`) says to make a river or pond first. No numbers and no Advanced foldout: a crossing sizes itself
  to the water, and its width is Shift+wheel. **Why its own rail item, not a tile in Water:**
  a crossing is an object laid over water with its own gesture (a line placed whole on
  release) and its own Ctrl (remove a crossing, not erase water); as a third Shape tile beside
  River and Pond, the Depth tiles and Width row would sit over it meaning nothing, and a
  newcomer scanning the rail for "bridge" would not find it under a droplet.
- Biome, Thin / Clear, Sculpt and Paint end in an `Advanced` foldout with Size (1 to 12 m, "Small" /
  "Large") and Strength (0.25 to 2x, "Gentle" / "Strong") `PropertyRow`s, values hidden like
  the Visuals drawer's; all follow the gestures (`set_brush_values`).

Picking a rail item selects and activates that brush (`tool_selected`); the Biome brush waits
for a biome. The active tool's rail item stays tinted (`set_active_tool`,
`DrawerContainer.set_rail_item_active`) while the drawer is closed, so the map can be painted
full screen. Save keeps the drawer open and shows a success toast.

### Map building chrome (card ui-authoring, 2026-11-15)

**The mix (UI mix card 4, `ui-mix-build`, 2026-12-01; supersedes the material, the pill, the name
field and the rail's look below).** Board item 80, "Build it with my note"; plan
`docs/plans/2026-11-30-ui-mix-build/plan.md` section 1 "Building".

- **Material.** The rail and the card wear the glass leaf (`AuthoringChrome.surface_theme()`),
  which since UI mix card 1 is the pebble's parchment `#DBD0B3`, one paper tone for both (the
  mock's lighter rail was not kept).
- **Name pebble, top left.** `AuthoringNamePebble` (`authoring_name_pebble.gd`) shows the map's
  name (`PebbleWordsStrong`, ellipsized past `MAX_WIDTH = 320` with full name in tooltip) and the
  soft word "editing" (`NAME_MODE_WORD`) on the `Pebble` plate (`PAD = Pebble.PAD = 18`), at
  `(EDGE, EDGE)` (`16, 16`), focusable (`FOCUS_ALL`) with a pointing-hand cursor. A double click
  or pressing Enter opens its `LineEdit` (`name_edit`, still `AuthoringPanel.name_edit`, so
  `name_changed` and `get_map_name` are unchanged); Enter or a click away closes it. The name
  field at the top of the card is gone.
- **Actions, top right & utilities, bottom right.** `AuthoringActions` is a row of four `Pebble`s
  (Undo, Redo, Save, Leave with icon and word, `ACTION_ITEMS["word"]`), `EDGE` in from the
  top-right corner (`show_at`), Leave a further 8 px apart. Save is `Pebble.Kind.PRIMARY`
  (sunflower) reading "Save . Unsaved" while dirty, a quiet "Save" when clean. Tooltips go
  through `Pebble.hint`, which a refit no longer clears. The rail and the card start under the
  name pebble (`tab_top_margin = AuthoringChrome.RAIL_TOP`, 72). The row is anchored top right
  and grows leftwards, and it is the camera compass's shelf: it joins `CameraCompass.SHELF_GROUP`,
  and while it shows (`compass_shelf()`) the single folded compass disc stands `SHELF_GAP` (8 px)
  under it, right-aligned to the same edge; `AuthoringWelcome` (`PlayCard`, `RIGHT_MARGIN = EDGE`)
  joins `CameraCompass.BELOW_GROUP` and the compass stands it under itself (`stand_below_compass`,
  both closed and with its `PlayCard` open). Bottom right (`EDGE` in from bottom and right),
  `AuthoringPanel` holds two quiet `Pebble`s (`AuthoringUtilities`, registered in
  `InputHints.FLOORS`): `Measure` (toggles `MeasureTool`, synced with `M` and highlighted picked
  while active) and `Settings` (opens `SettingsMenu` live without leaving map building).
  `AuthoringController` sets the base `InputHints` row (`CameraRig.play_hints(false)`) on open,
  updates on `InputProfile.profile_changed`, keeps `F1 Help` beside brush and measure hints, and
  clears all hints on `teardown()`. `test_authoring_hubs.gd` checks that no two elements overlap
  at 1280x720 and 1920x1080 at Interface sizes Auto, 100 and 150.
- **The rail.** `DrawerContainer.rail_discs` turns on `IconRail.discs`: each item is a plain
  Control cell (`IconRail.disc_cell_width`, 100 px at the 48 px `RAIL_ITEM_SIZE`) holding a bare
  glyph button, its word under it (`RailLabel`, the picked word `RailLabelPicked`, ink) and its
  key as a `KeyChip` (`ItemKey`) placed by `KeyChip.place_inside(cell, CORNER_TOP_RIGHT)`, so
  every chip stands `KeyChip.CLEAR` (8) inside its cell and the rail, 6 px or more off its disc
  (the owner's note: never tangent to the rail's edge). The rail draws the discs: the sheet's
  paper (`PANE`) on an `EDGE` rim with a small shadow at rest, an ink (`STATE`) disc sliding to the
  pick. The capsule's corners are eased to `RAIL_RADIUS` (28) so the top and bottom chips stay
  inside them (`AuthoringPanel._round_rail`, re-run on a theme change). `test_icon_rail.gd`
  checks 4 px or more on screen at every item size and Interface size.
- **The card.** Its head is the tool's name in Title type, no icon (`AuthoringTitleRow`). Paint's
  surfaces keep today's albedo crops (`SwatchTextures.palette_thumbnail`, 52 px) inside the mix's
  round frame (`SwatchFrame`: the corners laid over in the card's surface, a rim, the ink ring
  3 px outside the disc when picked); the mock's flat dabs are not built.
- **Kept:** `ToolRegistry`, `ToolDescriptor`, the hubs and `SegmentedTabs`, `AuthoringPanes`,
  every brush, `fit_height`, `CardDimmer`, `AuthoringWelcome`, Ctrl+Z / Ctrl+S, the letter keys,
  and the brush ring as `BrushCursor` draws it.
- **Not built yet:** Size as dots with the `[` `]` chips and Softness / Strength as sliders in the
  main flow (the panes keep `build_size_row` and the Advanced foldout); see the card's handoff.

**Round 3 (card ui-authoring3, 2026-11-16; supersedes the rail, footer and card-on-rail sentences
below).** The rail is one column of seven tools (`ToolRegistry.rail_tools`: Biome, Place, Sculpt,
Paint, Water, Build, Fire). `DrawerContainer.rail_detached` stands the rail still as a rounded
capsule with the card a separate rounded card `FLOAT_GAP` (12) beside it (`_slot` holds it for
`CardDimmer`'s modulate); the generic footer (`rail_footer_beside`) remains only for
`LevelEditPanel`. A tool is on the rail (`ToolDescriptor.on_rail`) or a tab of a hub (`hub`, the hub
declares `tabs`): Place (Add, Thin / Clear), Water (River, Pond, Crossing = Bridge), Build (Walls,
Buildings, Villages). `AuthoringPanel` keeps one `SegmentedTabs` per hub above the card's panes;
a tab runs the old rail item's path (`pane_requested`, `tool_selected`), `request_tool`,
`show_tool_pane`, `pick_rail_tool` and `select_water_shape` route by tool id, and a hub's key opens
its last tab and steps the next on a repeat. `AuthoringActions` is the Undo / Redo / Save / Leave
pill (`AuthoringChrome.ACTION_ITEMS`, `glide_to`). `AuthoringPanes` builds the Biome, Place, Sculpt
and Paint panes (split out for the file cap); `build_size_row` puts Size in the main flow and
`build_advanced` keeps Strength. `WaterToolPane.new(true)` (the GM's Events pane) keeps River and
Pond tiles because play has no tabs. The play context (`PlayEvents`, Events pane) is unchanged
except that Fire is last in the Events pane's order.

**Round 5 (card ui-authoring5, 2026-11-16).** The letters are the only keys: the digit 1 to 7
binding (`ToolDescriptor.slot`, `ToolRegistry.for_digit`), the top-right digit corner on rail items
(`IconRail.set_item_key` takes the letter alone), "or 5" in tooltips and F1 rows, the F1 "1 to 7"
row and the welcome card's "or 1 to 7" are gone; in play the digits remain the F3 debug toggles
(`game_map.gd`, unchanged). Place's first tab is labeled "Add" (`PlaceTool.ADD_LABEL`, tab id
`place` unchanged), so the card titled Place no longer has a tab also named Place; Water and Build
never had the clash.

The frame around the panes, as the card left it; the rules are UI_TASTE.md "2026-11-15 map
building". `AuthoringChrome` (`scenes/states/authoring/authoring_chrome.gd`) holds what is
neither a pane nor the controller: the material, the footer actions and their words, the keys.

- **Material.** The drawer, its rail and every pane wear `AuthoringChrome.surface_theme()`:
  the glass leaf, whose surface is the pebble's parchment (`AuthoringController` sets the theme
  on the panel and the first-strokes card). `DrawerContainer` no longer builds StyleBoxes: the panel, the handle and
  the rail's backdrop are theme variations (`DrawerPanelLeft/Right`, `DrawerCardLeft/Right`,
  `DrawerTabLeft/Right`, `DrawerRailLeft/Right`) and the content margin is `DrawerMargin` (12) or
  `DrawerMarginRoomy` (16, `margin_variation`), all defined in
  `themes/painted_theme_base.gd` `_define_drawer`, so a drawer follows its leaf at any time and
  the play drawers (glass) look as before. `drawer_container.gd` fell from 12 theme overrides to
  none.
- **A card, not a slab.** `fit_height` (set by `AuthoringPanel`) makes the panel a card
  as tall as the pane on show, level with the rail's top and rounded toward the board, so a
  short pane (Sculpt, Water) leaves the board visible below it. `AuthoringPanel` reports the
  pane's height (`AuthoringChrome.panel_height`, `fit_panel_height`), one fit per frame, after a
  pane swap and after anything that changes a pane's minimum size; a long pane (Place, Buildings)
  takes the room the window leaves and scrolls.
- **Rail.** Four runs of related tools with a gap between them (`ToolRegistry.GROUPS`: land =
  Biome, Thin / Clear, Place; shape = Sculpt, Paint; features = Fire, Water, Bridge; build = Wall,
  Buildings, Village; `rail_items` entries carry `group`, `IconRail.add_gap`). Actions sit under
  it, after a bigger gap. The rail and its actions fit a 1280x720 window (771 virtual px tall).
- **Words and keys.** Every rail item's tooltip is its name, key and one line; Undo and Redo name
  the edit they act on ("Undo Raise (Ctrl+Z)", "Nothing to undo") and toast it ("Undone: Raise" /
  "Redone: Raise"), Save says whether anything is unsaved and answers Ctrl+S, Leave says Esc. The
  map name field has no caption line (tooltip and accessible name instead).
- **First strokes.** `AuthoringWelcome`: a paper card at the top center of the board, two lines
  and "Got it", shown the first time a user opens map building, put away by the button or by the
  first edit and then never again (`UiPreferences` `authoring_welcome_done`). It fades in
  (`UiMotion.fade_s`), never moves.
- **Round 2 (2026-11-16, the critic's fixes).** `IconRail` gained `item_size` (46 px here),
  `chip` (a state-color wash behind the selected and held-active item, `chip_rect()`);
  `DrawerContainer` gained `rail_item_size`, `rail_group_gap`, `rail_chip` and
  `rail_footer_beside` (the footer items stand in an `ActionColumn` beside the tools,
  bottom-aligned; tab width follows), and the "Unsaved" word under Save
  (`AuthoringChrome.UNSAVED_WORD`, `RailNote`). The drawer is 364 px
  (`AuthoringPanel.DRAWER_WIDTH`); the card eases its height over `UiMotion.STATE_S`
  (`fit_panel_height`, a cut under Reduce motion) and is square at the rail. `CardDimmer` (a node
  the panel adds) steps the card back to `AuthoringChrome.STROKE_DIM` while the left button is
  down off the drawer and rail. Help is a lead plus a "More" `Foldout`
  (`AuthoringChrome.help_label`, `more_foldout`; `AuthoringPanel._add_help`; the Water pane's
  `HINT` and `HINT_MORE`). `Foldout.title_variation` (`FoldoutTitle`, ink) heads the Place
  pane's biomes, whose tiles take `AuthoringChrome.place_icon(key, kind_icon)`. The Village
  pane's empty state (`empty_card`, `street_button`, `street_requested`) goes to the Wall tool
  through `AuthoringPanel.request_tool`. `PaneStack.more_below_fade` lays a `MoreBelowFade` (a
  band and a chevron, shown only while the pane can scroll further) over the stack's foot.
- **Brush feedback** is unchanged: the ring at the brush's size, the readout chip beside it
  and the hint bar's keys. Chips over the board stay glass (legibility over any biome).

### Brushes and gestures

`BrushTool` (`scenes/states/authoring/brush_tool.gd`) is the one brush, in seven modes; its
input table is the pure `BrushTool.decide()`, and the Sculpt operation of a press is the pure
`BrushTool.sculpt_op(tile, ctrl, shift)`; the Water mode's work is `WaterBrush`'s and the
Bridge mode's `BridgeBrush`'s:

| Gesture | Biome | Thin / Clear | Place | Sculpt | Paint | Water | Bridge |
|---------|-------|--------------|-------|--------|-------|-------|--------|
| Left drag | paint the biome | thin; with Ctrl at the press, clear. On a map with rooms the ring lies flat on the floor the hand aims at (`LightFloor.aim`, as Place's), never draped over the rock tops and walls; on an open map it follows the ground | click places a prop (random asset of the species, random yaw), drag while pressed turns it to face the pointer | the tile's operation: Raise a soft mound (Ctrl at the press: lower), Smooth toward the local mean, Flatten to the ground height under the press, Tier (below) | paint the picked surface with the soft falloff; with Ctrl at the press, erase every painted surface back to the automatic ground and the biome ground | River: draw the line from where the water comes to where it goes (a ribbon previews it; the release carves it); Pond: paint its area (a press inside a pond extends it); with Ctrl at the press, either tile: erase water (a river whole, pond area) | draw a line across water: the snapped crossing previews live, the release places it; a line that makes none shows why beside the cursor, and a release there says it in a toast |
| Ctrl | - | - | - | - | - | - | held while hovering: the crossing under the pointer is outlined red ("Remove plank bridge"); Ctrl+click removes it |
| Shift at the press | - | - | - | Smooth, whichever tile is picked | - | - | - |
| Hold still while pressed | builds strength (up to 4x after 2 s) | same | - | same (Raise keeps building; Tier is already whole) | same (toward full cover) | Pond: the dab spreads (up to 1.35x) | - |
| Plain wheel | camera zoom | camera zoom | camera zoom | camera zoom | camera zoom | camera zoom | camera zoom |
| Shift+wheel, `[` `]` | brush size, 1 to 12 m (remembered for the app session) | same | over a placed prop: its scale from 0.5 to 2.0 on every map, 8 even multiplicative notches (about 9 % each) per doubling (`PropRows.stepped_scale`); its ring, pick radius and footing follow; the hint row names the picked piece (`AuthoringPanel.place_label`: "Cave rock" for an enclosed place's piece when another enclosed place offers one by that key; the tiles keep the key's label under their group's header) and says Shift + Scroll resizes a piece | brush size | brush size | the river's width or pond brush (never below the depth's narrowest channel: ankle 0.44, waist 1.33, deep 2.96 m half-width) | the crossing's width (per kind: plank deck 0.8 to 3 m, stones 0.4 to 1.2 m, arch deck 1.2 to 3 m, ford bar 1.5 to 4 m along the river; 12 % a notch) |
| Right click, Escape | cancel the stroke in progress (reverted); idle: right click puts the brush down, Escape goes to the drawer | same | over a placed prop: remove it; during a placement: cancel it | same as Biome | same as Biome | same (a river being drawn is dropped) | same (a line being drawn is dropped) |
| Delete / Backspace | - | - | remove the prop under the pointer | - | - | - | - |
| Ctrl+Z / Ctrl+Y | undo / redo one stroke | same | one placement (place and turn), removal, or scale gesture | one stroke | one stroke | one river, pond stroke or erase | one placement or removal |

Bridge (P4b-2). The drawn line is dashed from the press to the pointer, over a solid dark
keyline in screen pixels so it reads on dark foliage and pale sand alike (P4b-3: the first
1.75 px dash was lost over a forest floor); once it makes a
crossing (a short line near the water already does: the snap reaches 8 m past its ends) the
ghost shows exactly what the release places, snapped to the first dry bank each side: a
deck's outline along its arch with plank ticks (planks in warm wood, a stone arch in pale
stone), each stepping stone's outline at its top, or a ford's bar as a gravel band at its
crest (P4d-3), and a dot on each bank anchor. The readout beside the cursor says
the kind and the span in the level's units ("Plank bridge  16 ft", "Stone arch  20 ft"), or
idle its width ("Stepping stones  4 ft wide", "Ford  8 ft wide", to the half unit; a ford's
width runs along the river). A line that makes nothing turns red, heavier
and with a dot at both ends, and the
readout gives the reason in plain words (`BridgeBrush.refusal_text`): "No water to cross here.
Drag from bank to bank over a river or pond.", "No dry bank to land on at one end. Try a
narrower spot.", "Too wide to cross (at most 79 ft). Try a narrower spot.", "Too close to the
waterfall. Bridges cross calm water." (P4c-5: within 1 m of a fall's face or its foam ring,
`systems/crossings.md`), "Too deep to ford. Fords cross wadeable water." (P4d-2: a ford's
line over deep water), or, for a click, "Drag a line from one bank across the water to
the other."; releasing there shows the same as a warning toast. The tool's pointer ray sees crossings (the other brushes skip them), so Ctrl
hovering a deck or a stone picks it where it is drawn. Crossings follow later edits (Sculpt,
Water; `systems/crossings.md` "Following edits"): re-anchored in place, or removed with their water, with
an info toast ("A crossing lost its water and was removed. Undo brings both back.") and one
undo for both. The tool starts loading the crossing textures when it opens and makes their
materials 0.4 s later, so the first placement costs about 7-9 ms of main thread (plan 2 ms,
geometry and nodes 3 ms), not 25-30.

Water (P4-4). The river flows the way it was drawn (its first point is upstream), except that
a stroke drawn uphill (its end standing 0.75 m or more above its start) is reversed, so water
always runs downhill (P4c-5; `WaterBrush.flow_line`, two ground reads per frame, so the ribbon
and the carve agree). A river drawn over sloped ground is split into flat reaches joined by
small rapids, and over a steep drop it falls by itself with no control (phase 4c:
`systems/waterfalls.md`); its ends inside the map close in rounded heads.
A river that starts or ends in another river or pond joins it there (a confluence: it is cut
at that water's edge and meets it at its level, or below for an outflow; an end on a
waterfall's face moves into the plunge pool below it), and a line lying all in water is
refused with a toast. The ribbon preview shows the width, a gradient and chevrons the way the
water will really run (downhill, whichever way the line was drawn), and the readout "River
Waist  40 ft" (the line's length in the level's units); Pond shows "Pond  Deep" and its
painted dabs. The F1 help's "Map building" group has a "Waterfall" row (P4c-5): "A river
over a steep drop falls there by itself. Sculpting never makes or moves a fall: erase the
river and draw it again"; its Bridge row reads "Drag across calm water, bank to bank: planks,
stones, an arch or a ford", with an "Arch (Bridge)" row ("A stone arch crosses like planks:
the biome's rock, a paved deck") and a "Ford (Bridge)" row ("A gravel bar for wading: needs
wadeable water; its width runs along the river") after it (P4d-3). The carve
computes on a worker and lands over three frames, so a release never holds the view
(`docs/history/performance_log.md` "Water tool"); the released line stays as a veil of
water, the pond's, until it lands. Ctrl erases a river whole, every reach of the stroke it touches (drawn red
while held) and the streams that flow into it, rather than cutting a hole mid-channel (to
shorten one, erase it and draw it again), and pond area under the brush (a shrunk pond settles to its new rim). The
ground stays as carved: Sculpt's Smooth fills a dry channel. On a dressed Blender map only
erasing is available (see the rail above).

Paint. A surface covers walkable ground only (the user's cliff-face decision): ground and built
surfaces painted across a tier's face give way to the automatic rock there, so a road painted
over a ledge stops at the edge and resumes on top; paths climb by sculpted ramps (a few Shift
passes across a face). Painting a Rock tile (Rock, Basalt, Sandstone) applies anywhere, so a
face can be restyled deliberately, or bare rock laid on flat ground. Built surfaces and painted
rock clear the plants under them when the stroke is released (they shrink away); a tree just
beside a road keeps standing unless the paint covers its trunk, while tall grass and shrubs
thin out in a meter-wide fringe beside built paint (short grass and flowers stay) so a narrow
path still reads from the game camera. The paint's edge is frayed by a
small warp and noise, so a path reads as worn into the ground rather than laid on it. A quick
pass lays partial cover (a worn trail); lingering fills it in. Eight surfaces can be on a map at
once (see the Paint pane above); erasing one completely frees its slot.

Tier. The press reads the ground height under the pointer and picks a whole tier
(`HeightBrush.tier_target_level`, through `AuthoringEditor.tier_target`): from flat ground or
between tiers, the next tier up (Ctrl: the tier below); from a tier top, that same tier when
the brush reaches lower ground (a stroke from its edge extends it) and the tier above when
the brush is all on the top (a stroke inside it steps up); with Ctrl from a top, the tier
below, or the press tier itself when higher ground is in reach (cutting it down to here). The
target stays that tier for the whole stroke, so passing over existing tiers never climbs.
Every stroke ends exactly on `k * tier_height_m` (5 ft by default) with a rock face at the
ring's edge, a rounded lip and scree at the foot (ARCHITECTURE.md "Sculpting"). The face is
a soft profile (about 66 degrees at its steepest, its toe easing out up to half a meter past
the ring), so a curved or diagonal tier reads as one continuous rock face rather than stair
steps along the sample grid, and the grid overlay's edge follows the lip smoothly.

Smooth softens whatever it touches, a tier's edge included: that is how a face becomes a
ramp (a few passes of a 2.5 m brush across a face lay it back to about 22 degrees). The
middle of a flat top stays flat, since its local mean is itself; to keep an edge crisp, keep
the ring off it.

Rocks survive sculpting: boulders and stones the ground moves under tilt with it while the
stroke is held and stay where they are when it ends, even on a new face or a hill's flank
(never leaning more than 55 degrees, bedded so they never float), breaking up the edge of the
height jump. They become placed props, so the author can turn, scale or remove them with
Place like any other; one undo puts them back as they were. Trees, shrubs, logs and plants
still follow the slope rules.

Sculpting ignores trees: canopies between the camera and the ring open up (the same canopy
brush window Thin / Clear uses), and the ring re-conforms to the moving ground every frame
while a stroke is held. A still pointer keeps its ground point during a stroke (the ray would
otherwise walk a rising hill toward the camera).

The cursor is a ring on the ground at the pointer with the brush radius, re-conformed to the
ground by downward rays when it moves, drawn on its own layer above the lo-fi pass and under
every drawer and panel (`BrushCursor.OVERLAY_LAYER`, the hint bar's) with a dark under-stroke and a light over-stroke so it reads on any ground and in either lo-fi
theme. Tint: the biome's thumbnail color, warm white to thin, red to clear (Ctrl), the accent
for Place (a small marker where a prop will go, red where the prop's base would straddle a
drop of more than 0.25 m, such as a tier's rim, since it is sunk to the lowest ground under
its base so it never floats; a ring around a hovered prop, showing where a click takes it:
the footprint for rocks, logs and shrubs, the trunk for trees, never under 0.35 m so a small
stone is easy to hit, `PropRows.pick_radius`); for Sculpt,
sand to raise or build a tier, blue-gray to lower or cut, the accent to flatten, pale green to
smooth; for Paint, the surface's swatch color lifted toward white
(`AuthoringController.surface_tint`), red to erase (Ctrl); for Water, a light blue, red to
erase (Ctrl). The ring is an outline only, in authoring and in play: its faint fill, drawn on
the 2D layer, veiled the tree crowns standing in front of the ground it covered (the GM Events
2a critic), so it went. `BrushCursor.fan_indices` stays for the Bridge tool's stone ghosts,
filled as fans from the center because a conformed outline can cross itself (a triangulated
outline failed with "Invalid polygon data, triangulation failed" over raised ground or a
Blender map's collision). While a stroke is held an inner ring at half strength brightens as
dwell builds. Tier and Flatten add a small readout under the ring in the level's units
(`BrushTool.tier_readout`: "Tier 1  +5 ft", "Tier -1  -5 ft", "Ground  0 ft"; "Flatten  +3
ft"), shown while hovering too, so the author sees what a press will build before pressing. The ring hides over the drawer. While Thin / Clear (or Sculpt, Paint or Water) is the tool, the tree
crowns between the camera and the ring drop out card by card with the trunks kept (the ring is
`CanopyFade.set_brush()`, radius 1.35x the brush; the window opens in 0.15 s and closes back
in from its edge in 0.4 s), so the ground being thinned stays visible under a forest. The play
brush (the GM's Events pane) opens it only while a press is held. RMB never pans while the brush is active (MMB and the
keyboard still do). Ctrl+Z / Ctrl+Y (`ui_undo` / `ui_redo`) go to
`AuthoringController.undo()` / `redo()`, which first ends a gesture in progress. The F1 help
lists these under "Map building".

### Escape and leaving

The panel registers itself with `UIManager.register_overlay()` for the whole session
(`begin_session()`), so Escape never reaches the pause handling. `request_close()` closes the
drawer when it is open; with the drawer closed it asks to leave. Leaving with everything
saved is immediate. With unsaved changes `UIManager.show_choice()` asks "Leave with unsaved
changes?" with Cancel (also Escape), Discard (a Secondary alternate action,
`ConfirmationDialogUI.add_alternate_action`), and Save and leave (the confirm button).
Leaving goes back to the title, or to the Level Editor on the same level when authoring was
opened from there.

A leftover autosave is offered when authoring opens ("Recover an unsaved map?": Recover /
Discard); a recovered map starts unsaved.

---

## LevelEditPanel (In-Game Edit Mode)

`LevelEditPanel` extends `DrawerContainer` to provide real-time level editing during gameplay. It slides in from the right edge of the screen and applies all changes immediately to the live viewport.

### Accessing

During gameplay, click a rail item (Sun, Sky, Color, Weather, Water, Film, World) on the right edge of the screen. The panel slides open on that pane; clicking another rail item switches panes without closing the drawer.

### Controls

The drawer is a rail of seven panes (`SunPane`, `SkyPane`, `ColorPane`, `WeatherPane`, `WaterPane`, `FilmPane`, `WorldPane` in `scenes/states/playing/visual_panes/`), each a `LevelEditPane` that owns the fields it edits and implements `load_state(state)` / `write_state(state)` over a `LevelVisualState`:

| Rail item | Primary | Advanced |
|---|---|---|
| Sun | time of day (its hour at the label line's end, 17:45 24 h format; Dawn, Noon and Dusk as words at 06:00, 12:00, 18:00), Sunlight tiles Auto/On/Off with a sentence under them saying what the picked one does, Shadows tiles Off/Hard/Soft, aim on map | direction (bearing), height, color, energy, softness, darkness, back to generated |
| Sky | sky tiles with thumbnails (ten, two rows of five), preview strip and caption for the hovered or selected sky, Look picker (grouped, swatches, description), fog on/off + amount | background, ambient, fog color, fog energy, fog height, fog falloff |
| Color | brightness (exposure), contrast, saturation, glow | light energy, fine brightness, tonemap, white point, glow strength, bloom |
| Weather | rain/snow/fog/wind tiles with Light..Heavy intensity | none |
| Water | Look tiles Stylized/Realistic (+Custom), Color tiles Lagoon/Lake/River/Swamp/Ocean/Glacial (+Custom) with painted swatches, Motion tiles Still/Gentle/Lively/Rough (+Custom), Clarity | deep/shallows/foam colors, waves, ripple detail, speed, foam, glint softness, shine, sky reflection, caustics, caustic detail, shallows width, distortion, edge foam cutoff, token ripples, ripple reach |
| Film | Style tiles Off/Subtle/Retro/Heavy (+Custom), pixelate, vignette, grain | colors, dither, color fade |
| World | scale tiles, cell size (m and ft), Wind tiles Still/Breeze/Gusty (+Custom) | tree/grass speed and amount |

Style tiles set several fields at once and show `Custom` when the values match no preset; every slider shows end hints; raw values appear only with the rail footer toggle (persisted in `[ui] show_values`).

Every slider row is stacked (`PropertyRow.stacked`, set by `LevelEditPane._add_row()`): the label on a line of its own with the value (the chip, with the values toggle) at that line's end, and the slider the pane's full width under it, its hints and worded ticks under that, each word kept at least `PropertyRow.TICK_LABEL_GAP` (8 px) from the next (`PropertyRow.strip_words()`). A label beside its slider left the slider about 200 px at 720p, and the Sun pane's Time of day crowded its label, a short slider, Dawn and Dusk at the ends and three icons between them (2026-10-10 once-over). Time of day also shows its hour at all times (`show_readout`). A row with a check (the toggle variant: Fog, Glow) or a color swatch puts it at the end of the label's line, where other rows show their value, so its slider starts and ends on the same edges as its neighbors' (it sat at the slider's left, which started 32 px in). A stacked row keeps `PropertyRow.STACKED_ROW_GAP` (8 px) under itself, one spacing step more between rows than between a row's own lines, which sit flush: at the old 24 px pitch a hint line sat as close to the next label as to its own slider (2026-10-10 round 2). Sunlight (was Daylight, which did not say what it switched) is whether the game's sun shines (`LevelEnvironmentManager._configure_sun_light()`): a whole sentence under the tiles says what the picked mode does (`SunPane.MODE_NOTES`: "Auto: the sun shines if the map has no lights", "On: the sun shines with the map's own lights", "Off: no sun, only the map's own lights", each one line of the drawer, so the rows under it hold still as the mode changes), as the Sky pane captions its tiles and Look, and each tile's tooltip says the same. Such a sentence is `LevelEditPane._add_note()`: a wrapping caption with the stacked row's gap under it, so it reads with its control and not the next one; at the end of the caption's line, the Sunlight note sat 6 px under Dawn, Noon and Dusk and read as one paragraph with them. The Look dropdown does not fit its longest preset (`fit_to_longest_item` off, the text ellipsized): fitted, it widened the Sky pane 14 px past the drawer's margin at 720p. `test_drawer_pane_width` holds every Visuals and authoring pane, Advanced open, to the drawer's content column at the 1280x720 window's Auto canvas. Hovering a sky tile previews it in the strip without touching the model; HDRI skies rotate with the sun (see lighting-and-environment.md).

The Sky and Color panes share an `EnvironmentEditModel` (preset + overrides + map defaults); its `changed` signal is the single `environment_changed` broadcast. Every pane emits `changed` on a user edit, which marks the drawer dirty and badges that rail item; `mark_clean()` clears both. Override rows tint their label accent and reset on right-click via `PropertyRow.reset_requested`. Public signals and controller-facing methods (`initialize`, `set_sun_direction_from_gizmo`, `set_aim_sun_pressed`, `mark_clean`, `is_dirty`, `request_close`) are unchanged. A `Foldout`'s clip re-measures a wrapping body mid-animation, so its first expand is never clipped short.

### Signal Architecture

The panel emits granular signals for each type of change:

```gdscript
signal save_requested(state: LevelVisualState)
signal cancel_requested
signal intensity_changed(new_scale: float)
signal scale_config_changed(
    grid_cell_size: float, display_unit: String, display_unit_per_cell: float
)
signal environment_changed(preset: String, overrides: Dictionary)
signal lofi_changed(overrides: Dictionary)
signal weather_changed(overrides: Dictionary)
signal foliage_changed(overrides: Dictionary)
signal sun_changed(settings: SunSettings)
signal water_changed(overrides: Dictionary)
signal revert_to_map_defaults_requested
signal aim_sun_toggled(active: bool)
signal drawer_opened   # Controller should snapshot values and call initialize()
signal drawer_closed   # Controller should revert if not saved
```

`GameplayMenuController` connects these signals and routes them to `LevelPlayController` for live application. On `drawer_opened` it snapshots the current level as a `LevelVisualState` (`LevelVisualState.from_level_data()`); both Save and Cancel go through `LevelPlayController.apply_visual_state()` — Save applies the panel's emitted `state`, Cancel re-applies the snapshot taken at open time.

### Unsaved Changes

Every live edit calls `_mark_dirty()`, which raises the unsaved-changes flag, and each pane's own `changed` signal badges that pane's rail item (`set_rail_badge(id, true)`) via `_on_pane_changed()`. The drawer handle no longer shows one aggregate unsaved tooltip — per-pane badges on the rail replace it, so the GM can see which pane has unsaved edits at a glance. Only `mark_clean()` lowers the flag and clears every badge (`set_tab_badge(false)`); the controller calls it on Save, on Revert look, and when the level is cleared. Reopening the drawer (`initialize()`) does not clear it.

The foot under the panes (`ButtonsRow`: Revert look, then Save look) follows the flag (`_update_foot()`): a clean drawer has no foot, since there is nothing to save or revert and the one persimmon fill is only for an action that can happen (UI_TASTE C5); the first change fades it in (0.18 s) with Save look the drawer's one `Primary` and Revert look the quiet `Secondary`, and `mark_clean()` takes it away again. Hidden was chosen over disabled controls with a "The look is saved" caption: two dead buttons and a caption at the foot of every opening are noise, a disabled glass button struggles for contrast, and the panes take the room instead. The rail's lake dots and their tooltips still name which pane changed. The foot also steps out under the GM's Events pane, whose changes are undone rather than saved. Revert look keeps Cancel's semantics: it emits `cancel_requested`, so the controller re-applies the snapshot and closes the drawer.

A dirty drawer refuses to close from its tab (`_can_close_from_tab()` returns `false`) and calls `request_close()` instead, which shows a "Discard changes" / "Cancel" danger confirmation (`show_danger_confirmation()`'s `cancel_text` parameter names the dialog's own dismiss button). Confirming emits `cancel_requested`, so the controller reverts and closes. Escape takes the same route: the panel registers itself with `UIManager.register_overlay()` in `open()`, and `UIManager._close_top_overlay()` prefers an overlay's `request_close()` over `animate_out()`/`close()`.

Save no longer closes the drawer — it clears the flag so tuning can continue — and advances the revert snapshot to the state just written to disk, then deactivates the sun gizmo the way a close would. A failed disk write shows the error toast only: the drawer stays dirty and the snapshot is left untouched.

`_enter_edit_mode()` re-snapshots only when the drawer is clean. The tab now vetoes a dirty close, so that guard covers the routes that bypass the prompt: `conceal()` when GM access is lost mid-edit (the drawer hides without reverting) and any programmatic reopen while dirty. In both cases the original snapshot survives, so a later Cancel still returns to the state from before the first unsaved edit.

### Environment Overrides & Preset Switching

Switching the Sky pane's preset dropdown (`_on_preset_selected()`) keeps whatever environment
overrides are already set on the shared `EnvironmentEditModel` — it re-emits `environment_changed`
with the new preset and the same overrides, and shows an info toast ("Preset changed. N
override(s) kept.") whenever there is at least one override to keep. The map's own lighting is
the dropdown's first entry; the header "restore" button that reset preset and overrides together
was removed in the ui-polish card (two reset icons side by side read as one action twice, and the
dropdown plus the eraser do the same), and the field under the heading is captioned Sky picture,
no longer Sky under the heading Sky.

Each overridden property is surfaced on its own `PropertyRow`: the Sky and Color panes tint that
row's label with the theme accent color (`overridden = true`), set a tooltip ("Overridden.
Right-click to reset to the preset value."), and wire `PropertyRow.reset_requested` — a right-click
handler — to erase just that row's key(s) from the model's overrides (dropping
`adjustment_enabled` too if that was the last remaining `adjustment_*` override). The Sky and
Color panes share one heading action, the "eraser" (`LevelEditPane._add_look_heading()`, tooltip
`LOOK_CLEAR_TIP` "Back to the Look: clear the changes made over it in Sky and Color"), hidden
whenever the model has no overrides (`LevelEditPane.show_look_clear`; the heading's line keeps
the eraser's height, so nothing moves) and otherwise clearing every override at once (toast
`LOOK_CLEARED`). The drawer's foot Revert look is the other way back and its tooltip says the
other thing: "Revert to saved: put every pane back as the look was last saved, and close the
drawer". A clean pane offered both side by side and they read as two reverts (ui-polish-2). The
Sun pane has no eraser: it has no Look to go back to, and its own way back, Back to generated
under Advanced, puts the sun back to what its hour generates, a different thing that keeps its
own words.

A toggle row (Fog, Glow) draws its slider off while its check is off: the slider takes no input
and wears `SliderOff` (`PropertyRow.slider_live()`; its knob hollowed to the inset paper with a
faint rim, no brighter than the empty check beside it), so a switched-off effect never shows a
live value; its check is `CheckInline`, so its label line has a plain stacked row's height. With
Sunlight Off the Sun pane's Shadows tiles are disabled with the tooltip `SunPane.SHADOWS_NO_SUN`
(shadows are the sun's light alone, `DefaultSun.apply`), the picked one still marked in a muted
wash of the selected fill (`TileChosenOff`, which `TileRow.set_tile_disabled` puts on the picked
tile of a disabled row; `TileRow.is_chosen_off`), a caption under them says
`SunPane.SHADOWS_NEED_SUN` ("Shadows and aiming need sunlight"), softness and darkness take no
input, and Aim on map is disabled too (`SunPane.AIM_NO_SUN`; an active aim is let go), its icon
and its label (`BodyOff`) in the soft text role so the row reads off.

A row with its own control instead of a slider (`PropertyRow.set_control`: the Look and Tonemap
dropdowns) stands its label at its words' width and gives the control the rest of the line, so
the Look dropdown ellipsizes only a name that does not fit the row (it split the row with the
label and cut "Outdoor ..." with about 150 px empty beside it).

A Sky override survives a preset switch like every other override, by design; the per-row reset and
the "eraser" header button are the way back to the preset's own sky.

### Cancel Behavior

When the drawer closes without saving, `GameplayMenuController` restores the `LevelVisualState` snapshotted at open time and re-applies it to the live viewport via `LevelPlayController.apply_visual_state()`.

### Initialization

```gdscript
level_edit_panel.initialize(
    level_data,     # LevelData -- current values are read from this
    map_defaults,   # Dictionary from LevelPlayController.get_map_environment_config()
    has_map_sky,    # true if the map had an embedded Sky resource
)
```

See [lighting-and-environment.md](lighting-and-environment.md) for the full environment system documentation.

---

## File Reference

| File                                         | Purpose                          |
| -------------------------------------------- | -------------------------------- |
| `autoloads/ui_manager.gd`                    | Central UI manager               |
| `autoloads/audio_manager.gd`                 | Audio management                 |
| `scenes/ui/confirmation_dialog.tscn`         | Confirmation dialog              |
| `scenes/ui/toast_container.tscn`             | Toast notifications              |
| `scenes/ui/transition_overlay.tscn`          | Scene transitions                |
| `scenes/ui/loading_overlay.tscn`             | Loading screen                   |
| `scenes/ui/input_hints.tscn`                 | Input hints                      |
| `scenes/ui/settings_menu.tscn`               | Settings menu                    |
| `scenes/states/paused/pause_overlay.tscn`    | Pause menu                       |
| `scenes/ui/animated_visibility_container.gd` | Base class for animated panels        |
| `scenes/ui/drawer_container.gd`              | Base class for slide-out drawers      |
| `scenes/states/playing/level_edit_panel.gd`  | In-game real-time level editing panel (rail + `PaneStack`) |
| `scenes/states/playing/level_edit_panel.tscn`| UI layout for the edit panel          |
| `scenes/states/playing/visual_panes/`        | The six `LevelEditPane` scripts (sun, sky, color, weather, film, world) plus `EnvironmentEditModel` |
| `scenes/states/playing/measure_tool.gd`      | Distance measurement tool (2D overlay)|
| `utils/scale_utils.gd`                       | Scale conversion and formatting       |

---

## Measure Tool

The measure tool provides distance measurement for players during gameplay. It renders as a 2D overlay on its own `CanvasLayer` so that measurement lines and labels are crisp and unaffected by the lo-fi post-processing shader applied to the 3D SubViewport.

### Activation

Toggle with the **M** key. The tool uses a three-state machine: `INACTIVE` -> `PLACING_START` -> `PLACING_WAYPOINT`. Press M again, Escape, or right-click to deactivate.

Volume mode is activated by pressing **Tab** while the tool is open. Tab cycles through Line → Sphere → Cylinder → Line. The current mode is communicated by the active 3D shape; the Tab hint reads Shape in every mode.

### Visuals

All rendering is 2D, driven by `Control._draw()`:

- **Cursor dot** — A yellow circle follows the mouse while the tool is active, indicating where the next point will be placed.
- **Committed segments** — Solid colored lines between placed waypoints.
- **Preview segment** — Semi-transparent line from the last waypoint to the current cursor position.
- **Endpoint circles** — Small circles at each waypoint.
- **Segment labels** — Each segment shows its individual distance. Labels are `PanelContainer`s with a dark semi-transparent backdrop for contrast. Managed via an object pool to avoid per-frame allocation.
- **Total label** — When 2+ segments exist, a larger label shows the cumulative distance. Positioned at the midpoint of the last committed segment.
- **Preview label suppression** — The tentative segment's label is hidden when its on-screen length is < 80 pixels to avoid overlap with the total label.

### Input Hints Integration

The tool lays its own keys over the play row while it is active (`UIManager.set_tool_hints` with
`MeasureTool.hints_for(mode, state)`): one or two plain words a chip (Snap, Shape, Done;
see Input Hints "Words"), with the turn keys and Help kept beside them. The play row has no
Measure chip: the Measure pebble names the tool.

### Scale Configuration

Distance labels use the active level's scale settings (`grid_cell_size`, `display_unit`, `display_unit_per_cell`) via `ScaleUtils`. When the GM changes scale in `LevelEditPanel`, the tool is reconfigured live via `MeasureTool.configure()`.

### Interaction Guards

- **Drag prevention**: `DragController.dragging_enabled` is set to `false` while the tool is active (via the `toggled` signal).
- **GUI click guard**: `GameMap._input()` checks `_is_mouse_over_gui()` before forwarding mouse clicks to the tool.
- **Context menu suppression**: When the tool consumes an input event, `get_viewport().set_input_as_handled()` prevents token context menus from opening.
- **Level lifecycle**: The tool is deactivated automatically when a level is cleared or a new level is loaded.

### Volume Mode

When in Sphere or Cylinder mode, `VolumeOverlay` (`scenes/states/playing/volume_overlay.gd`) renders:

- **Wireframe** — `ImmediateMesh` with `PRIMITIVE_LINES`. Sphere: 3 great-circle rings (XZ equatorial, XY, YZ). Cylinder: bottom ring + top ring + 8 vertical lines. Preview at 50% opacity; locked at full opacity.
- **Fill** — `SphereMesh` / `CylinderMesh` with `TRANSPARENCY_ALPHA` at ~12% opacity (6% during preview). Both the wireframe and fill render after the lo-fi post-process pass (transparent objects bypass `hint_screen_texture`), so both appear crisp as UI overlay elements.
- **Radius label** — `PanelContainer` label at `LAYER_MEASURE_OVERLAY`, positioned at the right edge of the shape and updated each `_process()` frame.

### Click Sound

Placing a waypoint plays `AudioManager.play(&"tick")` for tactile feedback.

---

## Grid Overlay

The grid overlay projects a procedural grid onto all visible 3D geometry, rendered via a depth-buffer shader. It lives inside the SubViewport (parented to Camera3D) so it receives the lo-fi post-processing effect.

### Visual Design

The grid uses a **cell tint** approach rather than traditional grid lines for readability on bright maps:

- Each cell is filled with a semi-transparent dark neutral color (`color_surface1` from the theme at 65% opacity).
- The fill is **inset** by 10% from cell edges, creating visible gaps between adjacent cells that serve as implicit grid lines.
- During token drags, the hovered cell and the starting cell are highlighted with a brighter blue fill (with edge glow), replacing the neutral tint on those cells.
- Grid lines (`line_color`) are available as an additional layer rendered on top of everything, but currently disabled (0% opacity) since the cell tint inset provides sufficient delineation.
- A height filter prevents the grid from projecting onto board tokens — only surfaces near the ground show the grid. On a map with authored terrain, and on a Blender map with relief (its layer-1 collision sampled at load), it is the ground itself: the grid lies on every tier top, slope and clearing (within 0.2 m of the ground under each pixel), while cliff faces, tokens and plants stay clean. A Blender map with no collision, or whose ground is at Y = 0 already (a room or dungeon floor), keeps a fixed band around Y = 0 (see ARCHITECTURE.md "Grid Overlay", "Ground field").
- **Water (phase 4):** where water stands, the grid lies on its **surface**, not the bed, so squares stay continuous across a river or a pond, on authored maps and Blender maps alike (the Blender River level included). The ground field is max(ground, water level) on wet samples; a pixel of bed (or of a wading token's legs) seen through the water is lifted onto the surface along its view ray, and the grid draws after the water (render priority) so it composites over it. The measure tool and the drag ruler measure along the same surface (`systems/water.md` Runtime, "Grid, measure, ruler, cursor").
- Visibility transitions are **animated** with a 0.2s fade in/out when the grid is toggled.

### Activation

- **G key** — toggles the grid on/off (local per-client) with a fade animation.
- **Auto-show** — appears automatically when the Measure Tool is active or a token is being dragged (configurable via `LevelData.grid_show_on_measure` and `grid_show_on_drag`).
- Auto-hide reverts when the triggering context ends, unless the player has explicitly toggled it on via G.

### Input Hints

| Context              | Hints                  |
| -------------------- | ---------------------- |
| Default gameplay     | `G: Grid` in the play row (`CameraRig.play_hints`) |
| Dragging (snap on)   | the play row, then `Right-click: Cancel`, `Scroll: Height`, `Shift: Free move` |
| Dragging (snap off)  | the play row, then `Right-click: Cancel`, `Scroll: Height` |

### Configuration

Grid appearance and behavior are configured via `LevelData` properties in the **Grid** export group. `GameMap.configure_grid()` applies these settings to the overlay and drag system when a level loads or the GM changes settings. Floor level for the height filter is computed automatically (defaults to Y=0); a map with a ground field follows its ground instead (`GameMap.set_grid_ground()`: authored terrain through `set_ground_terrain()`, refreshed at load and, in authoring, when a sculpt stroke, undo or redo settles; a Blender map's sampled collision through `MapSourceLoader.fit_grid_ground_async()` at load, or the dressing ground in authoring).

A token dragged across a tier edge with grid snap lands on the tier its snapped cell is on, not the one under the pointer (the drag re-resolves the height at the cell center on authored terrain; ARCHITECTURE.md "Grid-Snapped Movement"). Dragged into water it stands on the bed in wadeable water and floats at the surface in deep water (the float rule, `systems/water.md` Runtime); the drop indicator lies on the water surface.

---

## Drag Ruler

The drag ruler displays a distance line from a token's starting position to its current drag position. It activates automatically during token drags.

### Visuals

- Solid blue-white line from start to current position.
- Endpoint circles at both ends.
- Distance label at the midpoint (dark backdrop, same style as MeasureTool).
- When grid snap is active, shows cell count alongside distance (e.g. "6 cells / 30 ft").
- When the ground at the target is more than 0.15 m above or below the ground where the drag started, adds the elevation and direct distance like the measure tool (e.g. "2 cells / 11 ft  |  +5 ft elev  |  12 ft direct"). The token's own lift while dragged and scroll height do not count. Over water the ground is the water surface (the grid's), not the bed a wading token stands on or the float height.

### Rendering

Uses `MapOverlayUtils` for overlay and label creation. Renders on `Constants.LAYER_DRAG_RULER` (layer 7), below the measure overlay (layer 8). Uses the same dirty-flag + camera-tracking pattern as MeasureTool for efficient updates.

### Lifecycle

- Created by `GameMap.setup_drag_ruler()` during level setup.
- Connects to `DragController` signals: `dragging_started`, `dragging_stopped`, `dragging_canceled`.
- Deactivated automatically on level clear via `GameMap.reset_grid_state()`.

---

## Submerged Token Marker

A token the water hides gets a cue on the water surface above it (P4b-0, user ask
2026-09-27: small tokens wading waist-deep water disappeared except for their wake). Code:
`SubmergedMarker` (`scenes/board_token/submerged_marker.gd`), `shaders/submerged_marker.gdshader`,
`WaterSurface.is_submerged` / `submerged_surface`, `TokenWater.update_cue` (a DraggableToken's `water`).

### When it shows

- The token's base is under a water surface and less than 10 cm of it, or a fifth of its
  height if more, stands above (`WaterSurface.SUBMERGED_FREEBOARD_M`, `SUBMERGED_SHARE`): a
  0.71 m creature wading 0.9 m of water, or with only its crest out. Tokens floating in deep
  water ride at the surface and show none; nor do tokens in ankle water or on a bank.
- Authored and Blender water alike: the surface is found with a ray on the water surfaces'
  own layer (`WaterSurface.LAYER`), the bodies both kinds of map carry.
- Checked when a landing, a synced move or a transform settles, when the token enters or
  leaves a water zone, and when its size or shape changes. While a token is dragged (or a
  peer's move is interpolating) it is checked at the predicted landing each time the token
  has moved 3 cm, so the cue follows a token carried along a river and shows before the drop
  that it will go under. Nothing runs per frame for a token at rest.

### Visuals

A flat quad on the water, 3 cm above the surface: a soft dark disc (something is down
there), a bright pale-aqua ring at the token's footprint (1.15 x half its widest collision
extent, 0.3-1.4 m) with a thin dark keyline so it reads on pale shallows and dark depths, and
a slow ripple spreading from the ring every 2.6 s. Line widths have a floor in screen pixels,
so the ring stays crisp at max play zoom. Unshaded, alpha-blended, no depth write, drawn after
the water (`render_priority` 2). Fades in and out over 0.18 s.

### Structure

The marker is a child of the token's `RigidBody3D`, so it hides with the token (a token
hidden from players hides its cue too), but `top_level` (it stands in world space) and left
out of `DraggableToken`'s visual children, so the water sink, the float bob, the drag lean
and the pickup scale never move it. Its size uses the token's logical scale
(`BoardToken.get_logical_scale`), not the near-zero scale of a spawn animation. Purely
visual and local: every peer decides for its own copy. Render check: `jobs/p4b_cue.json`.

---

## Token Context Menu

Right-click a token to open `TokenContextMenu` (`scenes/states/playing/token_context_menu.tscn` /
`.gd`), managed by `TokenContextMenuController` (`scenes/states/playing/token_context_menu_controller.gd`),
a sub-component of `GameMap`.

### Content

- **Title** — shows the token's current name (`target_token.token_name`).
- **HP adjustment, visibility toggle, reset transform** — existing actions.
- **Rename** — a `LineEdit` (`%RenameInput`) pre-filled with the current name, plus a button;
  pressing Enter (the LineEdit's `text_submitted` signal) submits the same as clicking the button.
  GM-only.
- **Edit Avatar** — on an avatar token only, for the GM and for a player holding CONTROL on it
  (`TokenContextMenu.can_edit_avatar`). Closes the menu and opens the avatar builder on the token
  (see Avatar Builder below).
- **Duplicate** — GM-only button.
- **Remove Token** — GM-only button, styled as the danger variant.

### GM Gating

Rename, Duplicate, and Remove Token (plus their separator) are visible only when
`NetworkManager.has_gm_access()` is true — `TokenContextMenu._update_menu_content()` sets
`rename_container.visible`, `duplicate_button.visible`, and `remove_button.visible` accordingly.

### Remove: Undo, not a confirmation

Remove asks nothing first (UI_TASTE I4: recovery is safe). Requesting it closes the context menu
and `TokenContextMenuController._remove_token()` removes the token at once through
`LevelPlayController.remove_token(token)`; once that succeeds (and the local peer has GM access)
it records `GameplayActionHistory.record_token_removal(token, TokenState.from_board_token(token))`
(the state is captured before the removal) and shows `UIManager.show_undo_toast('Removed "Name"',
...)`. The toast's Undo calls `GameplayActionHistory.undo_action(entry)`, which takes that one
entry back even after later actions; Ctrl+Z still undoes the latest. Both restore the token and
its level placement. Without GM access the toast is a plain info toast.

### Rename and Duplicate

- **Rename** emits `rename_requested(token, new_name)`; the controller records a `"token_name"`
  property change via `GameplayActionHistory.record_property_change()` — so Ctrl+Z restores the old
  name through `GameplayActionHistory.set_rename_callable()` routing to `TokenSpawner.rename_token()`
  — then calls `LevelPlayController.rename_token()`.
- **Duplicate** emits `duplicate_requested(token)`; the controller calls
  `LevelPlayController.duplicate_token(token)`, which spawns a copy of the same asset one grid cell
  over in +X (`LevelData.grid_cell_size`, falling back to 1.5 m without an active level), then copies
  name, max health, and current health onto the new token.

See [ARCHITECTURE.md](ARCHITECTURE.md) Token System / TokenSpawner for the storage-level details.

---

## Asset Browser

`AssetBrowserContainer` (`scenes/states/playing/asset_browser_container.gd`) wraps `AssetBrowser` and
manages the overlay.

- **Stays open while placing** — dragging an asset out of the browser (`asset_drag_started`) no
  longer closes the overlay, so the player can see the viewport behind it and start another drag
  without reopening it. Double-click placement (`asset_selected`) still closes it.
- **Search filters persist** — filters are not cleared when the browser closes and reopens; they're
  only cleared when the player clears them explicitly.
- **Avatar tab** — the first tab (`AvatarTab`) holds one primary action, "Make an avatar", which
  closes the browser and opens the avatar builder for a new player figure.

---

## Avatar Builder

`AvatarBuilder` (`scenes/states/playing/avatar_builder.tscn` / `.gd`, an `AnimatedCanvasLayerPanel`
added under the window root) is where a player makes or edits their avatar token
(ARCHITECTURE.md "Avatar tokens" has the data flow). The layout is a `MenuHeader`, a name field with
"Surprise me" beside it, a body of three columns, and a Cancel / primary footer:

- **Preview** (left, `AvatarBuilderPreview`): the figure in its own `SubViewport` through the game
  camera's basis, on a slow turntable; dragging on it spins the figure and the turn resumes two
  seconds after the drag. A dark floor disc grounds it.
- **Rail** (`IconRail`, vertical, labeled) and **panes** (`PaneStack`), one at a time, each with
  an `H3` title and a `sparkles` reroll button for its own section:
  - *Pose* (`AvatarStanceTiles`): one tile per kit stance whose icon is the player's own figure in
    that stance, rendered as a white silhouette in a 56x76 `SubViewport` (`UPDATE_ONCE`, redrawn
    after a parts or shape change) so the `Tile` theme tints it like any icon.
  - *Face*: `TileRow`s of the sheet's eye, brow, mouth and mark cells (`AvatarFaceIcons`: each cell
    cropped to its mark and laid over a skin square, so a brow or a blush reads on the dark panel;
    the marks row's first cell is the bare square, "none").
  - *Colors*: an `AvatarSwatchRow` per palette slot (base fill, shadow edge, accent edge when
    picked), labeled Skin, Hair, Eyes, Outfit, Trim, Accent; a slot's row shows only when a chosen
    part paints it (`slots_used`), skin and eyes always, so Leather and Metal appear with the first
    gear part.
  - *Shape*: a `PropertyRow` slider per proportion control (Height, Build, Head) with word hints
    at the ends; values are quantized to 0.05 and reach the figure once a frame.
  - *Parts*: shown only when a slot has more than one part; a `TileRow` of thumbnails per such slot
    (`assets/avatar_kit/thumbnails/<id>.png`).
- **Surprise me** draws a whole recipe (`AvatarSurprise.recipe`) and, unless the player typed a
  name, a new name from `AvatarSurprise.NAMES`; a new avatar starts from a random `AvatarPresets`
  recipe, never a blank figure.
- **Modes**: `open_for_new` emits `create_confirmed(recipe, name)`; `open_for_token` previews every
  pick on the placed token, puts the original back on Cancel (or ESC, or the header's close) and
  emits `edit_confirmed` for the context menu controller to commit as one undo entry. The panel
  registers its backdrop with `UIManager` so ESC cancels.

---

## CanvasLayer Ordering

UI elements are organized by layer for proper z-ordering. All layer numbers are defined in `autoloads/constants.gd` under `LAYER_*` constants.

| Layer | Constant               | Component          | Purpose                            |
| ----- | ---------------------- | ------------------ | ---------------------------------- |
| -1    | `LAYER_WORLD_VIEWPORT` | WorldViewportLayer | 3D scene rendering (SubViewport)   |
| 2     | `LAYER_APP_MENU`       | AppMenu            | Always-visible buttons (bottom-right) |
| 2     | `LAYER_GAMEPLAY_MENU`  | GameplayMenu       | In-game UI, edit drawer, player list |
| 3     | `LAYER_LEVEL_EDITOR`   | LevelEditor        | Level editor overlay (full-screen) |
| 5     | `LAYER_LOBBY`          | Lobby              | Host/client lobby (centered)       |
| 7     | `LAYER_DRAG_RULER`     | DragRuler          | Movement distance line during drag  |
| 8     | `LAYER_MEASURE_OVERLAY`| MeasureTool        | Distance measurement lines & labels |
| 10    | `LAYER_PAUSE`          | PauseOverlay       | Pause menu                         |
| 1     | `LAYER_INPUT_HINTS`    | InputHints         | Keybinding hints (bottom-center)   |
| 95    | `LAYER_SETTINGS`       | SettingsMenu       | Settings overlay (centered)        |
| 100   | `LAYER_DIALOG`         | ConfirmationDialog | Modals, download queue             |
| 101   | `LAYER_SUBDIALOG`      | BiomeDesignerPicker | A sheet opened over a dialog (the picker over the collections manager) |
| 105   | `LAYER_LOADING`        | LoadingOverlay     | Loading screen (full-screen)       |
| 108   | `LAYER_TOAST`          | ToastContainer     | Notifications (bottom-center), above every scrim and sheet |
| 110   | `LAYER_TRANSITION`     | TransitionOverlay  | Scene transitions (full-screen)    |

Toasts sit above the dialogs (since 2026-10-25): a toast that drew under a scrim was a dark
sliver, and an error toast must be readable whatever is open. A sheet opened over a dialog that
shares its scrim goes on `LAYER_SUBDIALOG`, or the dialog's own scrim draws over it.

Higher layers appear on top of lower layers. When creating CanvasLayers in code, always use `Constants.LAYER_*` constants instead of magic numbers.
