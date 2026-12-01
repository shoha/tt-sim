# Painted Table Theme Guide

How to use the Painted Table theme (2026-10-09) so screens stay consistent. The rules it serves
are in [UI taste](UI_TASTE.md); this guide says where things live and which names to use.
Sections further down that predate the Painted Table (sizes, Secondary/Success examples) are
being migrated card by card; where they disagree with this top section, this section wins.

> **Related Documentation:**
>
> - [UI Systems Guide](UI_SYSTEMS.md) - Toasts, dialogs, transitions, etc.
> - [UI taste](UI_TASTE.md) - The rules UI work is judged by (C, T, S, M, I, W, G ids), the anti-patterns and the user's verdicts
> - [Architecture Guide](ARCHITECTURE.md) - Overall project structure

## Paper and glass

One rule decides the material: **if it stops play it is paper; if play continues under it, it
is glass.** Paper (`themes/generated/paper_theme.tres`) is the project default (`theme/custom`),
so menus, dialogs, pause and confirms need nothing. Every UI root shown while play continues
(the GameplayMenu HUD and its drawers and token menu, the hint bar, toasts, the download queue,
the disconnect chip, the authoring panel, measure and ruler labels) sets
`theme = ThemeColors.glass_theme()` (or the `glass_theme.tres` ext_resource in its `.tscn`).
`tests/unit/test_glass_roots.gd` fails when a new CanvasLayer scene or script is not sorted
into one of the two.

## Colour roles

`utils/theme_colors.gd` (`ThemeColors`) is the one role table, in the UI mix's material since
2026-11-30 (mock round 10b; `docs/plans/2026-11-30-ui-mix-build/plan.md`). The two leaves keep
their names and swap what they are: paper is the mix's **sheet** (cream, for what stops play)
and glass is the mix's **pebble** (opaque parchment with ink words, for what shows while play
continues). Tokens (`SHEET`, `PARCHMENT`, `INK`, `SUNFLOWER`, `PINE`, `BRICK`, `OCHRE_INK` ...)
are the raw palette; roles are what UI code uses, and each leaf maps them to its own token
(`PAPER_ROLES`, `GLASS_ROLES`). The Painted Table's tokens (`PAPER`, `GLASS`, `CHALK`, `LAKE`,
`PERSIMMON`, `EMBER` ...) stay only for 3D tints and a few hand-drawn pieces; UI code never
picks them.

| Role | Paper (the sheet) | Glass (the pebble) | Use |
|---|---|---|---|
| `SURFACE`, `SURFACE_RAISED`, `SURFACE_INSET` | sheet `#FFFBEF`, parchment `#DBD0B3`, card inset `#F1EBD9` | parchment, parchment, card inset | sheets, pebble buttons and in-play panels, fields and settings cards |
| `PANE` | sheet `#FFFBEF` | the same | a big sheet that holds rows on either leaf (a drawer's pane, the token browser, the default `PanelContainer`), with parchment pebbles on it |
| `SURFACE_HOVER`, `SURFACE_PRESS` | parchment `#D5CAAC`, `#CEC2A3` | the same | hover and press (only ever deeper; soft words keep 5.1 and 4.7:1) |
| `TEXT`, `TEXT_SOFT` | ink `#2A3326` (12.7:1 on the sheet), ink soft `#475143` | ink (8.5:1 on parchment), pebble soft `#3F483B` (6.2:1) | words and captions (solid, never dimmed) |
| `ACCENT` (+ `_HOVER`, `_PRESS`), `ON_ACCENT` | sunflower `#F2B53A` (`#E8AD37`, `#D8A133`: linear light 0.91 and 0.77 at one OKLab hue), ink words (7.2, 6.5, 5.7:1) | the same | the one primary fill per screen (Save, Done, Start play, the title's Host face), the count badge; never focus, never a selection, nowhere in play at rest |
| `STATE` (+ steps), `ON_STATE` | ink (`INK_HOVER`, `INK_PRESS` a step deeper), sheet words | the same | on-states, checks and switches, the rail indicator, a changed value, the compass's wedge and ray (no blue state marks anywhere) |
| `SELECTED` (+ `_HOVER`), `ON_SELECTED` | ink, sheet words | the same | a pick: an ink fill with cream words among small controls (tiles, chips, segments, rail tools, tabs); an ink ring (`PICK_RING`, 3 px on the control's own edge) round a picked card or row |
| `SELECTION` | ink tint `#D6E0C6` (ink on it 9.6:1) | the same | behind selected text in a field |
| `FOCUS`, `FOCUS_GAP` | ink, sheet | the same | the offset double ring (`FocusRingStyle`): a 2 px cream gap then 2 px of ink, 4 px outside the control, so focus differs from an ink selection by shape; never sky, never a fill hue |
| `SUCCESS` | pine `#125C54` (4.8:1 on the hovered parchment) | the same | success words and icons |
| `WARNING`, `WARNING_FILL` | ochre ink `#94651C` (3.1:1 on the hovered parchment, above 3.4 on parchment); ochre `#E0A23A` | the same | the warning icon and amber marks (their words stay `TEXT`); the warning chip's fill, ink words on it |
| `DANGER`, `DANGER_FILL` (+ `_HOVER`, `_PRESS`), `ON_DANGER` | brick `#892C1C` (5.3:1 on the hovered parchment); madder fill, sheet words | the same | destructive words and icons; madder fills only a danger confirm |
| `TRACK` | track ink `#766B57` (`TRACK_INK`: 3.4:1 on parchment, 4.4 on the cards) | the same | an unfilled slider or switch track, segment rims: 3:1 on every surface |
| `EDGE`, `SHADOW`, `BACKDROP` | the pebble shadow (the board's shade `#24493C` at 0.35), the shade at 0.20 (0.28 lifted), sky | pebble shadow, pebble shadow, `#1E1A28` | the pebble's 2 px rim, shadows (the board's shade, never brown or black), a solid backdrop's colour (the transition overlay's fade; the screens outside play stand on the painted backdrop, `PaintedBackdrop`, UI_SYSTEMS.md) |

The semantic marks differ by lightness as well as hue (ink at L* 20, brick and pine about 35,
ochre ink 45) and each toast kind has its own icon, so success, warning, danger and state stay
more than CIE76 15 apart under protanopia and deuteranopia (worst: danger against ink 17.1
protan, success against ink 17.2 deutan; `test_ui_accessibility.gd`).

Prefer a theme variation (`Caption`, `BodyState`, `Primary` ...) over reading a role. Read a
role only to draw or tint by hand, through the control being drawn:
`ThemeColors.of(control, ThemeColors.TEXT_SOFT)`, at draw time or on
`NOTIFICATION_THEME_CHANGED` (a control outside the tree resolves to paper). Two pieces draw by
hand this way: the camera compass wears the glass theme and draws parchment discs (`SURFACE`,
`SURFACE_HOVER` under the pointer) with the `EDGE` rim and a `SHADOW` contact shadow, its north
wedge and elevation ray in `STATE` and its chevrons in `TEXT`; the title's Play together card
washes its Host face in `ACCENT` (the title's one fill) and its Join face in `SURFACE_RAISED`,
with `TEXT` words and icons and a `FOCUS` ring inside the picked face.

## Variations

| Type | Variations |
|---|---|
| `Label` (default: Nunito 400, body 16, text) | `Wordmark` (Nunito 900, 32), `Title` / `H1` (Nunito 800, 32 on the sheet; 22 on the glass leaf, a pebble panel's title, as the mock's drawers are), `Heading` / `H2` / `SectionHeader` / `PanelHeader` (Nunito 800, 22), `Eyebrow` (Nunito 700, 22, soft), `H3` (Nunito 800, 16), `Count` (H3 asking for tabular figures: a count that ticks in place, the table move's 3, 2, 1), `Body`, `Caption` / `RailLabel` (Nunito 600, 14, soft), `BodyState`, `CaptionState`, `Code` (Nunito 700, 22, one px between glyphs: a code read aloud; the room code is lowercase base 36, so its 0 at cap height and o at x-height differ), `CountBadgeLabel` (caption, strong, on the accent), `BodyOnSelected` / `CaptionOnSelected` (body and caption in ON_SELECTED: text on a selected fill), `SkyCaption` (the caption's size in ink: a caption standing on the sky, the title's version) |
| `Button` (default: the quiet secondary, a pebble on both leaves: parchment with the 2 px rim and the contact shadow, Nunito 700 words) | `Primary` (one per screen: sunflower with ink words, Nunito 800), `Danger` (danger confirm only), `Ghost` (no fill, soft text), `Secondary` (alias of the default), `Framed` (the default with its frame at 3:1 in the track role in every state, for a button on a chip of its own colour: the table move's Stay here), `IconButton`, `IconButtonActive`, `IconButtonDisc` (the icon button on a small parchment disc with a 1 px edge, for a button over a picture: a level card's overflow menu), `Tile`, `ListRow` (a selectable list row, the room's shelf maps: clear at rest with no edge, the hover wash, the selected fill when picked), `Card`, `FoldoutHeader`, `InlineAction` (a quiet action set in a column of words, the map panel's Add details: no side pad so its icon stands on the words' edge, caption size, soft ink at rest and ink under the pointer), `SkyButton` (a labelled tool standing on the sky, the title's Avatars, Settings and Quit game: no fill at rest, ink words and icon, which read 4.5:1 on every mood's sky, paper under the pointer); `LineEdit`: `InlineField` (a field edited in place, the map panel's description and author: no content margins, so its words stand where its label's stood, its well reaching out round them by expand margins), `TitleField` (the same in the `Title` face), `ValueChip`, `FieldError`; `CheckBox`: `CheckInline` (a check at the end of a stacked `PropertyRow`'s label line, Fog and Glow: no room above or below its box, so the line is the label's height, its hover wash reaching out by expand margins); `HSlider`: `SliderOff` (a toggle row's slider while its check is off: the fill and knob in the soft text role, and the row makes it take no input) |
| `PanelContainer` (default: a `Sheet`) | `Sheet`, `Inset` / `PanelInset`, `PanelElevated`, `PanelBordered`, `KeyChip`, `CodeChip` (the room code: a key chip with 12 / 6 padding), `CardStrip` / `CardStripSelected` (a card's caption strip: clear, or the selected fill when the card is selected), `PictureCard` (a picture on a card of its own, the card's paper and trim at rest: the room's selected map with its name, the title's New map card and map panel), `FieldCue` / `FieldCueLit` (behind a field's words while they read as text: nothing, or the `InlineField` well under the pointer or with the focus), `Chip` (a label over the board: a parchment pebble with its rim on glass, never a black box), `CountBadge` (the accent pill behind a count), `Toast` (every toast and the disconnect banner: one surface, a parchment pebble on glass with ink words, no side stripe; the kind is the icon tinted state, success, warning or danger, and the words); `Panel`: `Badge` (the unsaved dot, in the state role, ink: it says what is, and its item's tooltip says it in words); `TooltipPanel` (every tooltip: an ink chip with cream words on both leaves, 12.7:1), `CardThumb` (a card's thumbnail well: the inset wash, the shape the card clips its picture to; a map with no thumbnail paints its `MapPlaceholder` in it); `ProgressBar`: `ProgressSuccess`, `ProgressDanger` (a finished or failed bar) |
| `HBoxContainer` / `ScrollContainer` | `PropertyRow` (a sheet's label-and-control row: 16 px gap; `PropertyRow.fit_sheet_row(row)` also sets the 184 px label column), `CardGrid` (a scrolling card grid: a clear panel whose 6 px margins keep a focused card's ring inside the clip), `LibraryGrid` (the title's grid, which runs to the window's left and bottom edges: 24 px at the sides, 12 at the top, 32 at the foot, room for a hovered card's shadow and the focus ring inside it); `VScrollBar` (default: an opaque grabber in the track role, 3:1 on its leaf's surfaces, soft text on hover, text while dragged, on a clear lane; content lists show only that handle, fading in while wanted, through `ScrollBarFade`: UI_SYSTEMS.md "Grid scrolling") |

Focus and selection never share a mark (I1), and a pick has one rule (UI mix round 4): among
small controls (a `Tile`, a `ToggleChip`, a segment, a rail tool or tab: `IconButtonActive`, the
`IconRail` chip behind a labelled tab with its word in `RailLabelActive`) it is the ink fill with
cream words or glyph; a picked card or row (`Card`, `ListRow`, `CardStripSelected` on a roster
row) wears an ink ring on its own edge and keeps its ink words, never a dark fill. Focus is the
double ring 4 px outside, so a focused picked item shows both, apart by shape. Rail keys are ink
(`RailKey`), cream on the picked item (`RailKeyActive`). Fields are rimmed pebbles (1 px `TRACK`,
3:1 and more on the sheet and in the well); `IconPebble` puts an icon on a parchment pebble (the
map tools' Undo, Redo, Save and tool rail), `IconPrimary` on a sunflower one (Save while unsaved);
`SkyButton` (the title's top tools) is the default pebble; `Chip` on the sheet and `CodeChip` are
flat inset wells, data that does not press. Dividers (`HSeparator`, `VSeparator`, popup separators) are `DIVIDER` (2 px)
thick, so they keep a physical pixel at 1280x720. A slider's track is a 3 px rail under its
6 px fill.

The stop-play scrim is not a theme item: every full-screen sheet's backdrop `ColorRect` takes
`scenes/ui/primitives/scrim.gd` (`Scrim`), which blurs what is behind it and lays
`ThemeColors.SCRIM` over the blur (`shaders/ui_scrim.gdshader`). Never a black `ColorRect`.

Type is Nunito throughout ("Typography Hierarchy" below). Spacing 4, 8, 12, 16, 24, 32 (theme
type `Space`), sheet padding 24, controls 40 tall (a trimmed 20 px line with `CONTROL_PAD_V` 10
above and below, `CONTROL_PAD_H` 14 at the sides); radii chip 6, control 10, card 16, sheet 20.

The pebble's pieces are kit functions in `themes/painted_theme_kit.gd`, so every variation
builds them alike:

- `rim()`: 2 px of the `EDGE` role all round (the board's shade at 0.35).
- `contact()`: a pebble control's small contact shadow, the shade at 0.25, 3 px, 1 px down
  (the mock's 5 px, 2 down reached past the 4 px a ring-only scroll keeps for the focus ring;
  `ShadowGutter` reads the theme's extents: TOP 6, CARD_TOP 10, GLASS_RING_PX 4).
- `lift()`: sheets and cards at rest (the shade at 0.20, 10 px, 4 down) and lifted (0.28,
  18 px, 8 down); on the glass leaf the pebble shadow, 10 px.
- `ring()`: the focus ring, `FocusRingStyle` (`themes/focus_ring_style.gd`, a `@tool` StyleBox
  drawing two bands in `_draw`), built through the ProgrammaticTheme addon's
  `"stylebox_script"` type; `ShadowGutter` reads its expand margins.

---

## Icons

UI icons are Tabler Icons (MIT, https://tabler.io/icons) normalised for engine tinting and stored in `res://assets/icons/ui/` under their Tabler names (`cloud-rain.svg`; filled variants as `<name>-filled.svg`).

### Adding an icon

1. Download the outline (and optionally filled) SVG from the `@tabler/icons` package into a scratch folder.
2. Run the normaliser, which replaces `currentColor` with `#ffffff`, strips `class` attributes and Tabler's invisible hit-box path, and never fetches anything:

   ```
   python tools/normalize_icons.py <scratch>/outline assets/icons/ui <name>
   python tools/normalize_icons.py <scratch>/filled assets/icons/ui --suffix=-filled <name>
   ```

3. Import once (`godot --headless --import --path .`), then set `svg/scale=3.0` and `mipmaps/generate=true` in the generated `.import` sidecar and import again. Icons are drawn at 16 to 24 px, so a 3x raster with mipmaps stays crisp at every size.
4. Reference the icon by name: `IconButton.icon_name = "cloud-rain"`, `TileRow.add_tile(id, label, "cloud-rain")`, or `IconButton.load_icon("cloud-rain")` for a raw `Texture2D`.

The Level Editor toolbar added `folder` (Load) and `upload` (Import JSON) alongside the existing `plus`, `device-floppy`, `download`, `player-play`, and `x`.

### Why literal white

Godot's SVG loader renders `currentColor` as black, and `modulate` multiplies the source colour, so a black icon stays black under any tint. A white source icon takes on whatever colour the theme applies: `Button` theme items `icon_normal_color`, `icon_hover_color`, `icon_pressed_color`, `icon_disabled_color` handle every state with no per-instance code.

### Standard icon colours

| Context | Theme item / colour |
|---|---|
| Icon-only buttons | `IconButton` variation: text colour, state on press |
| Active rail item or tile | `IconButtonActive` / pressed `Tile`: state |
| Muted marks (chevrons, slider ticks) | `ThemeColors.of(control, ThemeColors.TEXT_SOFT)` |
| Drawer tab (single-tab mode) | `ThemeColors.of(control, ThemeColors.ACCENT)` |

Licence text lives in `THIRD_PARTY_LICENSES.md` at the repo root.

---

## Spacing System

Use these consistent spacing values for margins and padding:

| Token        | Value | Usage                           |
| ------------ | ----- | ------------------------------- |
| `spacing_sm` | 4px   | Tight spacing (inline elements) |
| `spacing_md` | 8px   | Default spacing                 |
| `spacing_lg` | 12px  | Section spacing                 |
| `spacing_xl` | 16px  | Large gaps                      |

---

## Typography Hierarchy

Nunito (variable, one `wght` axis 200 to 1000, SIL OFL 1.1, `assets/fonts/nunito/`) is the one
UI face since the UI mix (2026-11-30); Fraunces and Inter left the theme (their files still
ship, unused, until a cleanup). Four sizes on the 1920x1080 design canvas, scaled by Interface
Size:

| Size | Px | Weight | Variations |
| ---- | -- | ------ | ---------- |
| heading | 32 | 800 (the wordmark 900) | `Wordmark`, `Title` / `H1` on the sheet |
| title | 22 | 800 (`Eyebrow` and `Code` 700) | `Heading` / `H2` / `SectionHeader` / `PanelHeader`, `Title` on the glass leaf, `Eyebrow`, `Code` |
| body | 16 | 400 for words, 700 for a control's words, 800 strong | the default `Label`, `Body`, buttons, tabs, fields; `H3`, `Count` and `Primary` strong |
| caption | 14 | 600 | `Caption` / `RailLabel`, `CaptionState`, `CaptionOnSelected` |

- Soft words and anything at 15 px or under never go below 600 (Nunito 400 at 13 px measured
  3.9:1 at 720). 14 is the floor: 13.1 px on screen at 720 with Auto 1.40.
- Line trim: Nunito's line box is 1.36 em (22 px at 16, where Inter's was 1.21), most of it a
  descent no glyph uses. Every face is a `FontVariation` with `spacing_top` and
  `spacing_bottom` at -1 (`LINE_TRIM`), the heading faces at -2 (`HEADING_TRIM`), so a body line
  is 20 px and a control 40 tall with `CONTROL_PAD_V` 10.
- `CONTROL_PAD_H` is 14, not 16: Nunito 700 at 16 runs about 8% wider than Inter 500 at 15 did,
  and the 2 px a side keep the rows pinned to a width (the map panel's first line, New map's,
  the village tiles, the table move chip) whole without a smaller type.
- Figures: Nunito has no `tnum` or `zero` feature, but its figures are tabular by default
  (every digit one advance), so a count and the room code keep their width; `Count` asks for
  `tnum` anyway, for a later face without that default.

### When to Use Each

A sheet: its `Title` (32) once at the top, a `Heading` (22) over each group, body rows (16) with
their controls, a `Caption` (14, soft) for hints and status at a row's foot. A pebble panel over
play: its `Title` (22 on the glass leaf), rows and captions; no 32 px type over the board. A
control's words are its own (700, body size): never a `Heading` inside a button.
`SectionHeader` and `PanelHeader` are kept as aliases of `Heading`; they no longer differ.

---

## Interface Size

Every screen is laid out on a 1920x1080 canvas (`window/stretch/mode="canvas_items"`,
`aspect="expand"`), and a smaller window shrinks that canvas with it: at 1280x720 a 14 px
caption drew at 9 px. Interface size (`utils/interface_size.gd`, `InterfaceSize`) sets the root
window's `content_scale_factor` instead, so the virtual canvas shrinks and the UI draws larger.

- **Auto** (the default) is the least 0.05 step from 1.0 to 1.5 that draws a 14 px caption at
  13 physical px or more (UI_TASTE T2): `ceil(13 / (14 * s))` in 0.05 steps, where `s` is the
  window's scale of the base canvas, `min(w / 1920, h / 1080)`. 720p gives 1.40 (a 1371x771
  canvas), 900p 1.15, 1080p and up 1.0. The step rounds up: rounding to the nearest gives 1.10
  at 900p, where captions draw at 12.8 px. The narrower axis counts, so a 5:4 window reads its
  width.
- **A fixed size**, 90% to 150% in 10% steps, replaces Auto rather than multiplying it, so a
  percent means the same factor on every window and nothing passes 1.5.
- **Every screen fits a 1280x720 canvas**: 150% on any 16:9 window, the smallest any choice
  gives. `tests/unit/test_interface_size_fit.gd` opens every screen and sheet the UI tour
  visits in a 1280x720 viewport and fails on any visible control outside it (a ScrollContainer
  must fit; what it holds may scroll). The same walk fails a hint bar under an open drawer or a
  bottom-corner button, and a title column that runs off its paper sheet or a sheet past the
  hub's margin. Screens that would not fit adapt to the canvas, by measurement rather than at
  a threshold:
  - The title's left column measures itself against the room the hub's margins and its
    sheet's padding leave (`TitleScreen._fit_to_canvas`; the margins are the sheet's 24 px
    from the canvas edge). A caption always sits 4 px under its own button and 12 px
    above the next control, so it reads with its button. Stacked buttons stand 12 apart when
    the column fits that way (1080p, and 1366x768 at Auto, an 800 px canvas), else 8, and the
    three section gaps (under the wordmark, around the divider) give up the rest, evenly, from
    36 / 32 / 32 down to 12. At 720p Auto the sheet fills the height to the hub's margin.
  - The new-map dialog takes the 960 sheet under 880 px and scrolls its fields when even that
    is too tall. Its fields share one track: six columns on the 960 sheet (biomes 6 + 3, the
    three sizes on the first three columns at biome width, the six landforms on all six),
    three on the 600 (sizes and biomes three across, landforms two to a biome column).
  - The input hint bar (`InputHints`) centres in the board the open drawers leave free
    (`DrawerContainer.free_span`), moves aside only as far as the play HUD's bottom-right
    buttons need (`InputHints.OBSTACLES`), and wraps its row onto a second line when the free
    span is narrower than the row (the measure tool's keys at 720p).
  - The avatar builder and roster size themselves from the canvas already.

  A screen that sizes itself reads `get_viewport().get_visible_rect().size` (the virtual
  canvas), never the window's pixel size, and refits on `size_changed`, which also fires when
  the factor changes.
- **Only the canvas scales.** `GameMap` sets its world viewport's `scaling_3d_scale` to the
  factor, so the board renders at the resolution it has at 100%: the camera framing, the render
  size and pixel-sized 3D details (grid line widths) are unchanged. Overlays drawn on the canvas
  over the board (measure labels, gizmo handles, brush outlines) are UI and follow the factor.
- **Where it lives:** Settings > Graphics, the Interface Size row (saves and applies the moment
  it is picked; Reset puts Auto back). Its choices read "Auto (recommended)" and bare percents,
  with only the one Auto picks on this window marked ("140% (Auto on this screen)" at 720p), so a
  bare "100%" does not read as the normal size (it draws 9 px captions at 720p) without five
  rows of "(smaller than Auto)"; the labels refill when the window resizes. Saved per user in the settings file's `[ui]` section as
  `interface_size` (0 for Auto, else the percent; `UiPreferences`), never networked.
  `UIManager` applies it at startup and on every root `size_changed`; a headless run keeps 1.0.
  The render-job probe `ui_primitives.gd` `window` step applies Auto (or its `content_scale`,
  or the percent after an `@` in its size, "1920x1080@150") for the run without saving it; the
  UI tour's size passes use it with `probes/ui_size.gd`.

---

## Button Variants

Buttons have semantic variants to communicate their purpose:

| Variant     | Color         | Usage                                                       |
| ----------- | ------------- | ----------------------------------------------------------- |
| (default)   | Accent/Orange | The one primary action on a screen (for example Host Game, Resume, Start, Connect, Apply) |
| `Secondary` | Teal          | Standard actions (New, Load, Save, Select, Host, Join, Close) |
| `Success`   | Green         | confirmation dialog only                                    |
| `Warning`   | Yellow        | Reserved; not currently used by any menu                    |
| `Danger`    | Red           | confirmation dialog only                                    |
| `Card`      | --            | Level cards; a selected card fills its caption strip (`CardStripSelected`) |

Every menu screen carries exactly one default-variant (accent) action; every other action is
`Secondary` with an icon. `Success` and `Danger` fills now appear only on `ConfirmationDialogUI`'s
confirm button; `Warning` fills are used by no menu screen. Destructive menu rows (Return to Title,
Quit Game, Leave, Reset to Defaults) are `Secondary` -- the confirmation that follows carries the
red. Footers are an `HBoxContainer` with `alignment = ALIGNMENT_END`, secondary actions first and
the primary last.

### Choosing the Right Variant

Use color to communicate **action weight**, not arbitrary grouping:

- **Default** (accent): The one primary action on a screen -- what most users came here to do (Host Game, Resume, Start, Connect, Apply)
- **Secondary** (teal): Everything else on a menu screen -- file ops, navigation, cancel/close/dismiss
- **Success** / **Danger** (green / red): `ConfirmationDialogUI`'s confirm button only, never a menu screen's own action
- **Warning** (yellow): Reserved; not currently used by any menu

Closing or dismissing a menu is **not** destructive -- use `Secondary`, not `Danger`.

### Example Button Bar

```gdscript
# Footer: secondary actions first, the primary last (HBoxContainer, ALIGNMENT_END)
CancelButton.theme_type_variation = "Secondary"
ApplyButton.theme_type_variation = ""  # default variant -- this screen's one accent primary
```

### In .tscn Files

```
[node name="DeleteButton" type="Button" parent="..."]
theme_type_variation = &"Danger"
text = "Delete"
```

---

## Container Variants

### BoxContainer Spacing

| Variant              | Separation | Usage                          |
| -------------------- | ---------- | ------------------------------ |
| (default)            | 4px        | Tight groupings                |
| `BoxContainerTight`  | 4px        | Inline elements (X/Y/Z fields) |
| `BoxContainerSpaced` | 12px       | Section content, form fields   |
| `BoxContainerSnug`   | 8px        | The map panel's picture, words and facts |
| `BoxContainerApart`  | 32px       | The title's wordmark and tools |
| `BoxContainerFlush`  | 0px        | Siblings that keep their own room (the title's two columns) |
| `FactsFlow` (HFlowContainer) | 12px h / 4px v | Facts on a flowing line (the map panel's) |

### When to Use BoxContainerSpaced

Apply to VBoxContainers that hold:

- Form fields with labels
- Multiple sections within a panel
- Any content that needs breathing room

```
[node name="FormVBox" type="VBoxContainer" parent="Panel"]
theme_type_variation = &"BoxContainerSpaced"
```

### MarginContainer Variants

| Variant            | Margins              | Usage                              |
| ------------------ | -------------------- | ---------------------------------- |
| (default)          | 8px all sides        | General-purpose inner padding      |
| `TabContentMargin` | 16px h / 12px v      | Content area inside TabContainer tabs |
| `CardText`         | 8px h and bottom, 4px top | A card's name and caption, inside the card's 4px inset (12px from its edge) |
| `HubStart` / `HubFoot` / `HubHeading` | 24px at the start / 24px under / 24px at the start and 12px over | The title's hub margin where the library grid runs to the window's edge: the wordmark row, the right column's foot, the sticky heading |
| `PanelText` / `PanelTextFoot` | 12px h / 8px h and 12px under | The map panel's words (room for a field's well and ring inside its scroll clip), and its actions with the foot under them |

Use `TabContentMargin` on the `MarginContainer` that wraps content inside each tab:

```
[node name="Margin" type="MarginContainer" parent="TabContainer/MyTab"]
theme_type_variation = &"TabContentMargin"
```

For consistent tab-change animations, call `TabUtils.animate_tab_change()` from the `tab_changed` signal (see `utils/tab_utils.gd`).

### Panel Variants

| Variant         | Background           | Usage                          |
| --------------- | -------------------- | ------------------------------ |
| (default)       | `surface1`           | Standard panels                |
| `PanelElevated` | `surface2`           | Nested panels, emphasis        |
| `PanelBordered` | Transparent + border | Grouping related controls      |
| `PanelInset`    | `background`         | Recessed areas (lists, inputs) |
| `KeyChip`       | `surface2` + border  | Key caps in shortcut rows      |
| `CodeChip`      | `surface2` + border, 12 / 6 padding | The room code              |
| `Plaque`        | `surface1` + border + rest shadow, radius 16, 16 / 8 padding (glass: rim, 12 / 8) | Soft words standing on the backdrop (the room's heading, code row and map name, the title's Play together card), so they read in every mood; ink words (the title's wordmark, tools and section headings) stand on the sky itself |

---

## Animating UI Panels

Use `AnimatedVisibilityContainer` to add smooth show/hide animations to UI panels, menus, and dialogs.

### Basic Usage

Extend `AnimatedVisibilityContainer` instead of `Control`:

```gdscript
extends AnimatedVisibilityContainer
class_name MyPanel

func _ready() -> void:
    # Configure animation (optional - these are defaults)
    fade_in_duration = 0.3
    fade_out_duration = 0.2
    scale_in_from = Vector2(0.8, 0.8)
    scale_out_to = Vector2(0.9, 0.9)
    trans_in_type = Tween.TRANS_BACK
    trans_out_type = Tween.TRANS_CUBIC
    super._ready()

func open() -> void:
    animate_in()

func close() -> void:
    animate_out()
```

### Animation Properties

| Property            | Default     | Description                        |
| ------------------- | ----------- | ---------------------------------- |
| `fade_in_duration`  | `UiMotion.PANEL_IN_S` 0.22s | Duration of show animation (Reduce motion: at most 0.12s, fade only) |
| `fade_out_duration` | `UiMotion.PANEL_OUT_S` 0.16s | Duration of hide animation |
| `scale_in_from`     | (0.96, 0.96) | Starting scale when appearing (none under Reduce motion) |
| `scale_out_to`      | (0.98, 0.98) | Ending scale when disappearing |
| `ease_in_type`      | EASE_OUT    | Easing for show animation          |
| `ease_out_type`     | EASE_IN     | Easing for hide animation          |
| `trans_in_type`     | TRANS_QUART | Transition curve for show (`UiMotion.ARRIVE_TRANS`, no overshoot) |
| `trans_out_type`    | TRANS_CUBIC | Transition curve for hide (smooth) |
| `start_hidden`      | true        | Whether to start hidden on ready   |

### Recommended Settings by UI Type

**Quick context menus:**

```gdscript
fade_in_duration = 0.15
fade_out_duration = 0.1
scale_in_from = Vector2(0.9, 0.9)
trans_in_type = Tween.TRANS_CUBIC
```

**Large panels (editors, dialogs):**

```gdscript
fade_in_duration = 0.25
fade_out_duration = 0.15
scale_in_from = Vector2(0.95, 0.95)
scale_out_to = Vector2(0.98, 0.98)
trans_in_type = Tween.TRANS_CUBIC
```

**Slide-in sidebars:**

```gdscript
fade_in_duration = 0.2
fade_out_duration = 0.15
scale_in_from = Vector2(1.0, 1.0)  # No scale, just fade
scale_out_to = Vector2(1.0, 1.0)
```

### Lifecycle Callbacks

Override these for custom behavior:

```gdscript
func _on_before_animate_in() -> void:
    # Called just before show animation starts
    pass

func _on_after_animate_in() -> void:
    # Called when show animation completes
    some_input.grab_focus()

func _on_before_animate_out() -> void:
    # Called just before hide animation starts
    pass

func _on_after_animate_out() -> void:
    # Called when hide animation completes (node is now hidden)
    closed.emit()  # Safe to emit signals here
```

### Animating Window Popups

For `Window`-based dialogs (FileDialog, ConfirmationDialog), animate their content containers:

```gdscript
var _popup_tween: Tween

func _open_popup() -> void:
    my_popup.popup_centered(Vector2i(400, 500))
    _animate_popup_in(my_popup.get_node("ContentVBox"))

func _close_popup() -> void:
    _animate_popup_out(my_popup, my_popup.get_node("ContentVBox"))

func _animate_popup_in(content: Control) -> void:
    if _popup_tween:
        _popup_tween.kill()

    content.modulate.a = 0.0
    content.scale = Vector2(0.9, 0.9)
    content.pivot_offset = content.size / 2

    _popup_tween = create_tween()
    _popup_tween.set_parallel(true)
    _popup_tween.set_ease(Tween.EASE_OUT)
    _popup_tween.set_trans(Tween.TRANS_BACK)
    _popup_tween.tween_property(content, "modulate:a", 1.0, 0.2)
    _popup_tween.tween_property(content, "scale", Vector2.ONE, 0.2)

func _animate_popup_out(popup: Window, content: Control) -> void:
    if _popup_tween:
        _popup_tween.kill()

    content.pivot_offset = content.size / 2

    _popup_tween = create_tween()
    _popup_tween.set_parallel(true)
    _popup_tween.set_ease(Tween.EASE_IN)
    _popup_tween.set_trans(Tween.TRANS_CUBIC)
    _popup_tween.tween_property(content, "modulate:a", 0.0, 0.15)
    _popup_tween.tween_property(content, "scale", Vector2(0.95, 0.95), 0.15)
    _popup_tween.finished.connect(popup.hide, CONNECT_ONE_SHOT)
```

### Important Notes

1. **Don't use `show()`/`hide()`** - Use `animate_in()`/`animate_out()` instead
2. **Signal timing** - Emit "closed" signals in `_on_after_animate_out()` so animations complete before parents call `queue_free()`
3. **Check animation state** - Use `is_animating()` to prevent interrupting animations
4. **Toggle helper** - Use `toggle_animated(bool)` for checkbox-driven visibility

### File Reference

- **Base class**: `scenes/ui/animated_visibility_container.gd`
- **Example usage**: `scenes/states/playing/token_context_menu.gd`, `scenes/level_editor/level_editor.gd`

---

## UI Primitives

Reusable controls under `scenes/ui/primitives/`, built in code (no `.tscn`). Every menu should compose these rather than raw Buttons and sliders.

| Primitive | Use it for | Key API |
|---|---|---|
| `IconButton` | Icon-only actions, rail items, pane headers | `icon_name`, `active`, `badge`, `static load_icon(name)` |
| `IconRail` | One-of-N section choice (drawer rail, Settings sections) | `add_item(id, icon, tooltip)`, `select(id)`, `item_pressed`, `selection_changed`, `set_badge(id, on)`, `show_labels`, `auto_select`, `indicator_at_end`, `indicator_rect()` (where the indicator is drawn, always inside the rail; a drawer rail puts it on the side facing its panel); the accent indicator is placed after each `sort_children` (never on `resized`, which fires before the items are laid out) and slides on selection change |
| `TileRow` | Enums with up to ten options (use `columns` beyond five); multi-select toggles | `add_tile(id, label, icon)`, `select(id)` (silent), `selection_changed`, `multi_select`, `tile_toggled`, `columns`, `tile_hovered`, `tile_unhovered`, `photo_icons` (picture icons such as palette thumbnails: own size, untinted) |
| `TileField` | A captioned, full-width tile row (use instead of set_control(TileRow)) | caption, tiles, overridden, reset_requested |
| `Foldout` | Advanced or secondary rows | `title`, `expanded`, `body`; children authored in a `.tscn` move into `body`; re-measures wrapping bodies mid-animation; the chevron is `CHEVRON_SIZE` (16 px) square (its `expand_mode` must be set before its size, or the 72 px icon texture wins) |
| `PropertyRow` | Label + optional check and colour + slider + inline value | `value`, `min_value`, `max_value`, `step`, `show_check`, `show_color`, `show_slider`, `overridden`, `ticks` (`{"value", "icon"}` or `{"value", "label"}`: a word centred on its value), `hint_low`, `hint_high`, `values_visible`, `formatter`, `stacked` (the label and its value on one line over a full-width slider: every drawer slider row), `show_readout` (a stacked row's value shown at all times), `readout_text()`, `strip_words()` (the words under the slider, at least `TICK_LABEL_GAP` 8 px apart), `set_control(control)`, `value_changed`, `reset_requested` |
| `PaneStack` | One-visible-pane content area with crossfade; each pane scrolls with a `ScrollBarFade` bar | `add_pane(id, pane)`, `show_pane(id)`, `pane_changed` |
| `ScrollBarFade` | A content list's scroll bar as the handle alone, clear at rest, fading in while the pointer is over the list and for `LINGER_S` (0.8 s) after a scroll (drawer panes, Settings tabs, the room; the library grid's own copy is to move to it) | `static attach(scroll)` (or add as a child of the `ScrollContainer`), `show_bar(on)`, `is_shown()` |
| `LevelCard` | A saved level as a selectable, actionable card (title hub, level picker) | `setup(info)`, `set_selected(on)` (silent; fills the caption strip), static `caption_for(info, now_unix)`, static `initial_of(name)`, `locked`, `begin_rename()`, `selected`, `activated`, `action_requested`, `rename_committed` |
| `MapPlaceholder` | The picture of a map with no thumbnail (level cards, the room's shelf and preview): the backdrop's gradient in a small rect, leaning to the diagonal (`shaders/ui_backdrop.gdshader`, `BackdropPaint`), in the backdrop's mood for its preset (`PaintedBackdrop.mood_of`, one table), with the map's initial in ink or paper at 0.3 of the picture's height (`INITIAL_SHARE`, 14 to 96 px), so a map shows the same everywhere and agrees with the screen behind it | `paint(key, mood, title)`, `mood()`, static `ink_on(look)`, static `seed_of(key)` (biome thumbnails) |
| `PaintedBackdrop` | The full-screen sky gradient outside play (UI_SYSTEMS.md "Painted backdrop"): a curated mood, faded in OKLCH on a change of map | `show_map(preset, key)`, `show_mood(mood)`, `show_last()`, static `mood_of(preset)`, `last_mood`, `last_key`; `fit_around(screen)`, `refit()`, `hold_drift(held)` kept as no-ops |
| `LevelGrid` | Grid of `LevelCard`s over a level provider; a wide grid adds columns past `columns` rather than stretch a card past `MAX_CARD_WIDTH` (400); a line is a map card's height (`LevelCard.height_for`, the `lead` fits it through its `fit_row`); its bar is `ScrollBarFade`'s; with `sticky_headings` the owner shows `top_section()` over the clip | `provider`, `columns`, `confirm_delete`, `locked_path`, `sticky_headings`, `refresh()`, `select(path)`, `selected_info()`, `card_count()`, `top_section()`, `selection_changed`, `level_activated`, `top_section_changed` |
| `UiActions` | The two menu action shapes, as static builders | `primary(label, icon, caption, parent)`, `secondary(label, icon, parent)`, `subtitle_of(button)`, `spacer(height, parent)`, `PRIMARY_HEIGHT` 56, `SECONDARY_HEIGHT` 36 |
| `MenuHeader` | The title block every menu screen opens with | `setup(title, caption = "", closable = false)`, `title_label`, `caption_label`, `close_button`, `close_requested` |

### The mix's primitives (UI mix card 2)

The one set of controls every later screen composes, so no screen draws its own. Their looks are
variations in `themes/painted_theme_pebbles.gd` (a layer between `painted_theme_base.gd` and the
two leaves); the scripts only pick them by name and draw from roles, so they add no literals.

| Primitive | Use it for | Key API |
|---|---|---|
| `Pebble` | Every control over play or the desk: the 40 px pill, icon 20 and words centred by Nunito's cap height (0.705 em), count chip and chevron slots | `kind` (`QUIET` Pebble, `PRIMARY` PebblePrimary sunflower, `PICKED` PebblePicked ink fill with cream words, `GHOST` PebbleGhost the outline with ink words for "Got it", a close X, Leave, `DESK` PebbleQuiet on the desk's cream), `words`, `icon_name`, `min_width`, `max_width` (past it an ellipsis, the whole text in the tooltip), `count`, `chevron`, `chevron_down`, `is_cut()`, static `make(text, icon, kind)`; an icon alone is a round 40 px pebble |
| `InsetField` | The room code, search: the inset pill with a 2 px soft-ink rim (3:1 on the sheet, parchment and the desk's lightest wood) and an inner top shade, no contact shadow | `search` (a drawn magnifier and its room) |
| `KeyChip` | A key's letter on an inset chip with a 1 px track rim | `text`, `place_inside(container, anchor, clear_px)` (a corner of its parent, at least 4 px from every edge, never tangent; follows resizes; false and centred when it cannot fit), `is_clear_inside()` |
| `SeatColours` | A stable colour per seat (`ThemeColors.SEATS`), each at least `MIN_APART` 0.15 in OKLab from the sunflower and ink; the initial in ink or cream at 4.5:1 | static `of(seat)`, `initial_on(fill)`, `contrast(a, b)`, `oklab_distance(a, b)`, `initial_of(name)` |
| `SeatDisc` | A player's disc and initial | `seat`, `initial`, `diameter` (24), static `make(name, seat)` |
| `Plate` | A player's plate: one width (220), head row 36 (disc, name with ellipsis, count chip, chevron), token rows 34 below an 8 px gap, open or closed | `setup(name, seat)`, `set_tokens(names)`, `open`, `row_cap` (5: past it "and N more" opens the full list), `show_all`, `visible_rows()`, `more_count()`, `open_changed`, `token_pressed`, `more_pressed` |
| `SegmentPills` | A segmented choice on a card: sheet pills with 2 px track rims, the pick the ink fill with cream words | `add_segment(id, label)`, `select(id)` (silent), `selected`, `segment(id)`, `segment_selected` |
| `TabPebbles` | A row of pebble tabs (the browser's Add token tabs): every tab a Pebble, the pick PebblePicked. Settings' sections stay a labelled `IconRail`, which carries the three strip picks | `add_tab(id, label, icon)`, `select(id)` (silent), `selected`, `tab(id)`, `tab_selected` |
| `SettingCard` | One setting: the inset card, 72 tall, 24 in from each side, name (H3) over its one-line sentence (Caption), the control centred on the card's middle | static `make(title, sentence, control)`, `setup()`, `set_control()`, `control` |
| `SheetPanel` | The sheet that stops play: cream, 32 in, a 32 px heading over a 14 px caption, the close X a PebbleGhost | `setup(title, caption, closable)`, `body`, `close_requested` |

The pick rule (one rule, round 3): among small controls (pebble tabs, segments, rail tools, and
the icon-over-word choice tiles such as the Sun pane's Sunlight and Shadows, which are segments:
the `Tile` variation) a pick is the ink fill with cream words. A picture tile (`PictureTile`,
which `TileRow` gives its tiles when `photo_icons` is on: the biome tiles; it shows a real
picture, a thumbnail or a paint's crop) and a card (`Card`) pick with an ink ring INSIDE the edge
(`PickRingStyle`, built by `picked_inside()`: the rim, a band of the fill, the ring), its words and
any glyph staying ink. Focus stays OUTSIDE: 3 px of ink outside a 1 px cream gap, 4 px out, so a
picked control, a focused one and one both picked and focused each read by shape. A focused
labelled rail item draws its ring outside the whole item (`IconRail.focused_tab_rect()`, its glyph
`RailTabGlyph` with no ring of its own).

The tab strips' pick (the owner on board item 103, 2026-12-01: "A: ink pill"): every tab strip
marks its pick with the ink pill, round icon and word, cream on it. The Settings sections are a
labelled `IconRail`, whose `_draw_chip` draws the pill behind the picked item (its first pill on
the cards' left edge through `SectionRailMargin`); the asset browser's kinds are a native
`TabContainer` in the theme's own pill tabs. The folder tab on a rule (B) and the sunken well (C)
were offered beside it and are gone, with `IconRail.PickLook`, `STRIP_PICK` and the
`TabContainerFolder` and `TabContainerWell` variations. The Settings header's soft rule always
shows, in a 4 px box (the `SettingsHeaderRule` HSeparator variation), and the list runs down to
the footer's top (`SettingsListBleed`'s negative bottom margin), so a card the list's foot cuts
shows its top under the MoreBelowFade band; `SettingsChrome.fit_foot` keeps that true at every
window height.
A focusable rail with `one_stop` is one keyboard stop (UI_TASTE I2): the picked item alone takes
Tab, the arrow keys along the strip move the pick and the focus, wrapping.

Hover is never focus. A pebble's hover is a clear step (`SURFACE_PRESS`, press `SURFACE_DEEP`); a
switch under the pointer grows a pill 2 px round itself in a deeper role (`SwitchHoverStyle`, as
CheckButton has no hover icon); a slider's highlight knob (shown by the engine for the pointer and
focus alike) is a larger knob with a heavier ring, and a focused slider gets the double ring round
the whole slider from `SliderFocus` (UIManager attaches it on first focus; `SliderFocusRing`).

One disabled form for every kind, by shape, not by fading (`hollow()` in the kit): flat (no
contact shadow, no lift), no fill, only the faint 2 px rim on the surface it sits on, the words
in the soft role (4.5:1 or more at 720 on the sheet and the parchment). The disabled switch is a
track outline with its knob in the track role (3:1); a slider that cannot act takes `SliderOff`
(the engine has no disabled track): a hollow rail, fill and knob ring in the track role. A
`PebbleGhost` has a firm track-role outline at rest, so it too differs from its disabled self by
more than its words. `PebbleSoft` is the pebble with soft words that still acts. On the desk's wood
(`Pebble.on_desk`, set by `DeskRule.mark`) a disabled pebble is not hollow, since the grain showed
through its words (round 4): it keeps a flat plate of the sheet's paper with its words in the soft
ink role (the `<kind>OnDesk` variations).

Settings composes them (UI mix card 3, `docs/UI_SYSTEMS.md` "Settings Menu"): a `SheetPanel`
variation sheet, an `InsetField` search, one `SettingCard` per setting in the `SettingsCardsMargin`
column 12 px apart, `SegmentPills` for short choices, and a footer of a ghost More below, a ghost
Reset this section and the one `PebblePrimary`, Done.

The desk rule (UI_TASTE.md, 2026-11-30): only `PebbleQuiet` (Desk), `PebblePrimary`, `Pebble`,
picked pebbles, `KeyChip` and `SeatDisc` sit on the desk's wood; every other kind stands on a
sheet or a plate laid on it. `DeskRule.violations(desk)` lists the breaches; a desk screen's test
asserts none, and the gallery's wood pages lay out only the allowed kinds and report the check.

`KeyChip.place_inside` keeps 8 px from every edge (`CLEAR`), less down to 4 (`FLOOR`) on an axis
that cannot hold 8; a parent too small for the floor is a layout fault: `push_error`, false, and
the chip stays in its corner (never centred across the edges). A `SettingCard`'s sentence wraps
between words and the card grows, never an ellipsis. Seat colours are deep enough for a 6.5:1
cream initial. The switch is 52x28 (a 20 px cream knob 4 px in), flush with its button's right
edge so a switch card's inset is the slider's 24; the slider a 6 px track and fill with a 22 px
cream knob ringed in ink. A toast's kind glyph sits on a disc tinted toward its kind's hue (info
the lake, success pine, warning ochre, danger brick) as far as one OKLab lightness
(`GLYPH_DISC_L`), so the four differ by hue alone (`GlyphDiscState` ... `GlyphDiscDanger`). A bare
rail's glyph (`IconRail` items not on pebbles: the drawers' rails, Settings' sections) is 24 px
(`RailGlyph`, `RailGlyphActive`; `IconButton.heavy_glyph`), since Tabler's 2/24 stroke at 20 px
drew 1.55 px hairlines at 720; with the flat pads it fills the rail's 36 px item exactly.

The gallery (`tools/render_jobs/jobs/ui_primitives_look.json`, `--only "gallery_*"`) shows every
primitive in every state on the sheet, the parchment and the desk's wood at 1080 and 720, and its
probes measure them from the window's pixels: `probes/ui_contrast.gd` (`contrast.txt`) and
`probes/ui_align.gd` (`align.txt`). Run it after a change to a primitive or its variations.

`LevelCard`'s overflow button uses the `dots-vertical` icon (`assets/icons/ui/dots-vertical.svg`).

Rules: most programmatic setters are silent — `TileRow.select()` and `set_tile_on()`, `PropertyRow.set_*_no_signal()` and its property setters — while user edits emit. `IconRail.select()` is the exception: it DOES emit `selection_changed`, since that is the host's way to drive a selection change programmatically (`item_pressed` is the click). Every primitive owns one `Tween`, kills it before starting another, and runs no `_process`. Numeric chips are hidden by default; the Visuals drawer's rail footer `hash` item shows them for every row and persists the choice (`UiPreferences`).

Sky tiles and the Sky preview strip come from `SwatchTextures` (shipped PNGs for HDRI skies, painted gradients otherwise).

`IconButton` sets its own theme type variation in code (`IconButton` normally, `IconButtonActive` when `active` is true, `IconButtonDisc` when `disc` is true), so a different `theme_type_variation` assigned on the node in a scene is overwritten at runtime.

### Regenerating the theme

`tools/regen_theme.gd` (a `SceneTree` subclass) rebuilds both `themes/generated/paper_theme.tres` and `glass_theme.tres` from their leaves (`themes/paper_theme.gd`, `themes/glass_theme.gd`, which extend `painted_theme_base.gd` <- `painted_theme_controls.gd` <- `painted_theme_kit.gd` <- `ProgrammaticTheme`). Saving a leaf in the editor regenerates that leaf; after editing the base, controls or kit, run the tool. It loads each leaf and calls its `_run()` method directly, rather than being an `EditorScript` subclass itself. Because `EditorScript` can only be instantiated inside the editor, a plain `--headless` run hangs; pass `--editor` too:

```
godot --headless --editor --path . --script res://tools/regen_theme.gd --quit-after 3
```

It preserves each theme resource's UID when it has one (captured before saving, restored with `ResourceSaver.set_uid()` after). `project.godot` and the in-play scenes reference the themes by path, so a UID change never breaks them. The switch, check and slider-knob icons are drawn from role colours as SVG in `painted_theme_controls.gd` and stored inside the `.tres`.

## Motion

The numbers live in `UiMotion` (`utils/ui_motion.gd`), the one place motion is decided;
`Constants.ANIM_*` are aliases for the call sites that read them. Principles and bands:
UI_TASTE.md "2026-11-15 foundation pass". Use `UiMotion.fade_s()` / `travel()` /
`stagger_step()` / `reduced()` in any new animation so Reduce motion (Settings > Graphics, saved
`ui/reduce_motion`, plus the OS flag) is honoured: no scale, lift, slide or stagger, only short
fades.

| Token (`UiMotion`, alias in `Constants`) | Value | Used by |
|---|---|---|
| `FEEDBACK_IN_S` / `FEEDBACK_OUT_S` (`ANIM_HOVER_IN` / `_OUT`) | 0.12 s / 0.10 s, quart / cubic | IconButton, Tile hover scale to `UI_HOVER_SCALE` (1.06), no overshoot |
| `SOFT_IN_S` / `SOFT_OUT_S` (`ANIM_HOVER_SOFT_IN` / `_OUT`) | 0.24 s / 0.20 s sine in-out | LevelCard zooms its thumbnail 4% (`THUMB_HOVER_SCALE`) inside a clipped slot instead of scaling the whole card -- a whole-card scale clips against the grid |
| `PRESS_S` (`ANIM_PRESS`) | 0.09 s | press to `UI_PRESS_SCALE` (0.96) |
| `STATE_S` (`ANIM_PANE_SWAP`, `ANIM_FOLDOUT`) and `ANIM_PANE_SWAP_OFFSET_PX` | 0.16 s quart-out, 8 px | PaneStack crossfade, IconRail indicator, Foldout body and chevron |
| `PANEL_IN_S` / `PANEL_OUT_S` (`ANIM_FADE_IN_DURATION` / `_OUT_`) | 0.22 s quart-out / 0.16 s cubic-in, scale 0.96 to 1.0 | sheets, popups, `AnimatedVisibilityContainer`, `DrawerContainer.slide_duration` |
| `ENTRANCE_S` / `STAGGER_S` / `STAGGER_CAP_S` (`ANIM_ENTRANCE`, `ANIM_ENTRANCE_STAGGER`) | 0.24 s, 30 ms apart, whole entrance within 0.36 s | `UiMotion.stagger_in()`: title and pause menu bodies fade and lift 12 px into place |
| `FADE_ONLY_S` | 0.12 s | every fade under Reduce motion |

## Foundation pass (2026-11-15): what each screen still needs

The theme is one design for both Looks (UI_TASTE.md says why). Remaining work is per screen,
for the three menu cards (read off the `painter_ui1` captures, 1920x1080). Worst theme bypasses (counts from `tests/ui_bypass_baseline.json`,
which may only fall): `drawer_container.gd` 12 overrides, `download_queue.gd` / `.tscn` 11,
`avatar_swatch_row.gd` 7, `title_screen.tscn` 7 overrides and 4 colour literals,
`help_overlay.gd` 6, `volume_overlay.gd` 4 and `sky_pane.gd` 3 colour literals.

- **Settings (done 2026-11-15, card ui-settings):** the sheet sizes to the canvas (up to 720 x
  760 logical px) and keeps that height across sections; Graphics is split into Look and quality,
  Display, View and camera, Effects, Water, Performance and Advanced; Reduce motion, Interface
  size and Wind motion are in a new Accessibility tab; every row carries a one-sentence
  `Caption` under it, each group a quiet Reset, the footer an unsaved/applied line, the header a
  search box. The row table is `SettingsSpec` (docs/UI_SYSTEMS.md "Settings Menu" says how to add a
  row); UI_TASTE T-S1 to T-S5 (the settings pass) are the rules. Group headings use `Heading`, descriptions `Caption`,
  Reset `Ghost`, the unsaved line `CaptionState`: no colour is set by hand.
- **Map building (authoring):** done by card ui-authoring (2026-11-15; UI_TASTE "2026-11-15 map
  building", UI_SYSTEMS "Map building chrome"): the tool drawer and rail are paper (a one-constant
  glass alternative), a card as tall as its pane, drawn by the `Drawer*` theme variations
  (`_define_drawer`: `DrawerPanel`, `DrawerCard`, `DrawerTab`, `DrawerRail` by `Left` or `Right`,
  and `DrawerMargin`, `DrawerMarginRoomy`), so `drawer_container.gd` has no theme overrides left.
  `avatar_swatch_row.gd` (7 overrides) is the avatar builder's, not map building's, and is open.
  Round 2 (2026-11-16) added three variations: `DrawerCard*` is now square at the rail side,
  `FoldoutTitle` (a Label: the caption's size in ink, for a foldout heading choices) and
  `RailNote` (a Label at `SIZE_NOTE` 11, one word under a rail icon).
- **Gameplay HUD** (card ui-hud, 2026-11-15; the audit is in `docs/research/2026-11-09-prototypes/compare/painter_ui4_hud/notes.md`):
  glass is right here (play continues). Done: a token roster drawer (T) to find and select a
  token, toasts that slide, count repeats and pause under the pointer (24 px kind icons), a hint
  bar that fades once taught, and 40 px bottom actions with an icon and a tooltip each.
  Round 2 (the UI critic's 12/20): the picked token is marked on the board by a screen-space
  chalk ring and portrait pin (`TokenFocusMarker`), rows carry the token's portrait and numbered
  duplicate names, health bars are 4 px with a visible track (the `ProgressSuccess` /
  `ProgressDanger` variants gained `background`: the `track` role at 0.5), kept toasts have a
  40 px close control, the camera cluster's buttons are 40 px, and the rail tab says "Tokens".
  Roles only: the roster takes `CardStrip` / `CardStripSelected`, `Caption`, `H3`, `Ghost` and
  `ProgressSuccess` / `ProgressDanger`; the one theme change is that track; no override is
  added (the bypass baseline is unchanged). Still open: the Visuals rail's 36 px items
  (`IconRail.ITEM_SIZE`, shared with authoring, whose twelve tools would need the height) and
  the token context menu (left for a later card).
- **Shared:** title, room, pause and confirms are already paper on the sky and need only the
  per-card polish above; the avatar builder and asset browser (glass over play) were not
  audited in this pass beyond their capture.

Scale and position animations use `Control.offset_transform_scale` / `offset_transform_position` (Godot 4.7) via `UiMotion.scale_to()`, so containers never relayout during motion. Sounds reuse `AudioManager.play(&"tick")`, `&"open"` and `&"close"`.

---

## Drawer Panels

Use `DrawerContainer` for slide-in/out panels attached to a screen edge with a persistent tab handle. The tab remains visible even when the drawer is closed, providing a clear affordance for the user.

### Basic Usage

Extend `DrawerContainer` and override `_on_ready()`:

```gdscript
extends DrawerContainer
class_name MyDrawer

func _on_ready() -> void:
    tab_text = "Menu"
    drawer_width = 200.0

    var label = Label.new()
    label.text = "Drawer content goes here"
    content_container.add_child(label)
```

### Icon Tabs

Set `tab_icon` instead of `tab_text` to show an SVG icon on the tab handle. The icon is automatically tinted with `color_accent` and padded consistently via the built-in `_TAB_ICON_PAD_H` / `_TAB_ICON_PAD_V` constants.

```gdscript
func _on_ready() -> void:
    tab_icon = preload("res://assets/icons/ui/sun.svg")
    drawer_width = 350.0
```

When `tab_icon` is set, `tab_text` is hidden. Setting `tab_icon = null` re-shows the text.

**Important:** SVG icons must use `fill="#ffffff"` (white) so the accent tint applies correctly. See the [Icons](#icons) section for details.

### Rail Mode

Set `rail_items` in `_on_ready()` to replace the single tab with an `IconRail`:

```gdscript
func _on_ready() -> void:
    edge = DrawerEdge.RIGHT
    tab_width = 44.0
    rail_items = [
        {"id": &"sun", "icon": "sun", "tooltip": "Sun"},
        {"id": &"sky", "icon": "haze", "tooltip": "Sky"},
    ]
    pane_requested.connect(_on_pane_requested)
```

Clicking an item opens the drawer and emits `pane_requested(id)`; clicking the active item closes it (through `_can_close_from_tab()`); `open()` with nothing selected reopens the last pane. Badge a single item with `set_rail_badge(id, true)`; `set_tab_badge(false)` clears all. `set_tab_tooltip()` is single-tab only.

### Configuration Properties

| Property         | Default     | Description                         |
| ---------------- | ----------- | ----------------------------------- |
| `edge`           | `LEFT`      | Which screen edge (`LEFT`, `RIGHT`) |
| `drawer_width`   | 220px       | Width of the content panel          |
| `tab_width`      | 36px        | Width of the tab handle button      |
| `tab_text`       | `""`        | Text label on the tab handle        |
| `tab_icon`       | `null`      | Icon texture on the tab (hides text)|
| `rail_items`     | `[]`        | Item specs; replaces the single tab with an `IconRail` (rail mode) |
| `slide_duration` | 0.25s       | Animation duration                  |
| `start_open`     | `false`     | Whether to start open               |
| `play_sounds`    | `true`      | Play open/close sounds              |

### Scene Setup

The `DrawerContainer` should be added as a `Control` node with full-rect anchors (`anchors_preset = 15`) and `mouse_filter = IGNORE`. The drawer builds its internal UI programmatically — no child nodes needed in the `.tscn`.

```
[node name="MyDrawer" type="Control" parent="..."]
layout_mode = 1
anchors_preset = 15
anchor_right = 1.0
anchor_bottom = 1.0
mouse_filter = 2
script = ExtResource("my_drawer_script")
```

### Lifecycle Callbacks

```gdscript
func _on_ready() -> void:
    # Build your content, configure tab_text, drawer_width, etc.
    pass

func _on_opened() -> void:
    # Called after the open animation finishes.
    pass

func _on_closed() -> void:
    # Called after the close animation finishes.
    pass
```

### Public API

```gdscript
drawer.open()    # Slide open with animation
drawer.close()   # Slide closed with animation
drawer.toggle()  # Toggle open/closed
drawer.is_open   # Current state (bool)
```

### File Reference

- **Base class**: `scenes/ui/drawer_container.gd`
- **Example usage**: `scenes/states/room/room_drawer.gd` (the room over the table)

---

## Full-Screen Overlay Panels

Use `AnimatedCanvasLayerPanel` for full-screen overlays that dim the background and show a centered dialog — settings menus, confirmation dialogs, pause screens, etc.

The base class keeps a class-level stack of live panels and only the topmost one traps Tab/Shift+Tab; panels that show or hide containers after `_ready()` (rather than just toggling a control's own `visible`) must call `rebuild_focus_trap()` afterward so the trap only names controls that are actually visible.

### When to Use Which Base Class

| Use case | Base class | Extends |
| --- | --- | --- |
| Panel that shows/hides within the UI tree (sidebars, context menus, editors) | `AnimatedVisibilityContainer` | `Control` |
| Slide-in/out drawer from a screen edge with a visible tab handle | `DrawerContainer` | `Control` |
| Full-screen overlay with backdrop dimming + centered dialog | `AnimatedCanvasLayerPanel` | `CanvasLayer` |

### Scene Structure

`AnimatedCanvasLayerPanel` expects this child node layout:

```
MyDialog (CanvasLayer — script extends AnimatedCanvasLayerPanel)
├── ColorRect          ← semi-transparent backdrop
└── CenterContainer
    └── PanelContainer ← the content panel
        └── ... your UI content ...
```

The base class animates `ColorRect` and `CenterContainer` opacity together, and scales `PanelContainer` with a back-ease on open and cubic-ease on close.

### Basic Usage

```gdscript
extends AnimatedCanvasLayerPanel
class_name MyDialog

signal closed

@onready var ok_button: Button = %OKButton

func _on_panel_ready() -> void:
    # Called instead of _ready(). Connect signals, load data, etc.
    ok_button.pressed.connect(_on_ok_pressed)

func _on_after_animate_in() -> void:
    # Called when the open animation finishes.
    ok_button.grab_focus()

func _on_ok_pressed() -> void:
    animate_out()

func _on_after_animate_out() -> void:
    # Called when the close animation finishes. Default: queue_free().
    closed.emit()
    queue_free()
```

### Lifecycle Hooks

Override these for custom behavior at each stage:

```gdscript
func _on_panel_ready() -> void:
    # Runs during _ready(), before animate_in().
    # Use for signal connections, data loading, overlay registration.
    pass

func _on_after_animate_in() -> void:
    # Open animation finished. Grab focus, start timers, etc.
    pass

func _on_before_animate_out() -> void:
    # About to close. Unregister overlays, save state, etc.
    pass

func _on_after_animate_out() -> void:
    # Close animation finished. Emit signals, then queue_free().
    queue_free()  # default behavior if not overridden
```

### Overlay Registration

If the panel should close on ESC, register with UIManager:

```gdscript
func _on_panel_ready() -> void:
    UIManager.register_overlay($ColorRect as Control)

func _on_before_animate_out() -> void:
    UIManager.unregister_overlay($ColorRect as Control)
```

### Sounds

Open/close sounds are played automatically. To disable:

```gdscript
@export var play_sounds: bool = false  # override in inspector
```

Or for buttons that need specialized sounds instead of the auto-connected click:

```gdscript
func _on_panel_ready() -> void:
    confirm_button.set_meta("ui_silent", true)  # skip auto-click
    confirm_button.pressed.connect(func():
        AudioManager.play(&"confirm")  # outranks the panel's close in the same frame
        animate_out()
    )
```

### File Reference

- **Base class**: `scenes/ui/animated_canvas_layer_panel.gd`
- **Example usage**: `scenes/ui/settings_menu.gd`, `scenes/ui/confirmation_dialog.gd`, `scenes/ui/update_dialog.gd`, `scenes/states/paused/pause_overlay.gd`

---

## Building a Complex UI

### Step 1: Structure with Containers

```
MarginContainer (outer padding)
└── VBoxContainer [BoxContainerSpaced]
    ├── Header (HBoxContainer)
    │   ├── Title (Label)
    │   └── Buttons...
    └── HSplitContainer
        ├── LeftPanel (VBoxContainer) [BoxContainerSpaced]
        │   ├── PanelContainer
        │   │   └── VBoxContainer [BoxContainerSpaced]
        │   │       ├── SectionHeader
        │   │       └── Form fields...
        │   └── PanelContainer
        │       └── ...
        └── RightPanel (VBoxContainer) [BoxContainerSpaced]
            └── PanelContainer
                └── ...
```

### Step 2: Apply Typography

1. **Main title**: Default Label style
2. **Panel headers**: `SectionHeader` variant
3. **Subsections**: `H3` variant
4. **Field labels**: `Body` variant
5. **Status/hints**: `Caption` variant

### Step 3: Apply Button Variants

1. Identify action types:
   - Primary CTA / positive → `Success`
   - Standard actions (file ops, navigation, close) → `Secondary`
   - Utility actions (settings, tools) → default (accent)
   - Destructive / irreversible → `Danger`

2. Group related buttons with `VSeparator` between groups

### Step 4: Add Visual Separators

Use `HSeparator` between logical sections within panels:

```
[node name="Separator" type="HSeparator" parent="PanelVBox"]
```

---

## CheckBox and CheckButton Variants

Toggle controls also have color variants:

| Variant             | Usage                   |
| ------------------- | ----------------------- |
| (default)           | Standard toggles        |
| `SecondaryCheckBox` | Less prominent options  |
| `SuccessCheckBox`   | Positive/enable options |
| `WarningCheckBox`   | Caution options         |
| `DangerCheckBox`    | Destructive options     |

Same pattern for `CheckButton` variants.

---

## MenuButton Variants

| Variant               | Usage                    |
| --------------------- | ------------------------ |
| (default)             | Primary dropdown menus   |
| `SecondaryMenuButton` | Secondary menus          |
| `SuccessMenuButton`   | Positive action menus    |
| `WarningMenuButton`   | Caution menus            |
| `DangerMenuButton`    | Destructive action menus |

---

## Quick Reference: Common Patterns

### Form Field Row

```
HBoxContainer
├── Label [Body] - "Field Name:"
│   custom_minimum_size = Vector2(100, 0)
└── LineEdit [size_flags_horizontal = 3]
```

### Coordinate Input Row

```
HBoxContainer
├── Label [Body] - "X:"
├── SpinBox
├── Label [Body] - "Y:"
├── SpinBox
├── Label [Body] - "Z:"
└── SpinBox
```

### Panel with Section Header

```
PanelContainer
└── VBoxContainer [BoxContainerSpaced]
    ├── Label [SectionHeader] - "Section Title"
    ├── ... content ...
    └── ... content ...
```

### Action Button Row

```
HBoxContainer
├── Button [Success, size_flags_horizontal = 3] - "Apply"
└── Button [Danger] - "Delete"
```

---

## Pre-built UI Components

The project includes several ready-to-use UI components that follow the theme. Access them via `UIManager`:

### Confirmation Dialogs

```gdscript
# Simple confirmation
var dialog = UIManager.show_confirmation("Delete?", "This cannot be undone.")
var confirmed = await dialog.closed

# Danger confirmation (red button)
UIManager.show_danger_confirmation("Delete Level?", "All data will be lost.", my_callback)
```

### Toast Notifications

```gdscript
UIManager.show_info("Auto-saved")
UIManager.show_success("Map saved")
UIManager.show_warning("Unsaved changes")
UIManager.show_error(MapLoadError.for_info(info))  # what failed, why, how to recover (W3)
# A change recovered by undo rather than confirmed first (I4): the toast offers Undo.
UIManager.show_undo_toast('Removed "Marigold"', undo_callable)
```

### Other Components

| Component      | Access                           | Purpose                 |
| -------------- | -------------------------------- | ----------------------- |
| Settings Menu  | `UIManager.open_settings()`      | Audio/Graphics/Grid/Controls/Network/Updates |
| Loading Screen | `LoadingOverlay.show_loading()` (owned by `Root`) | Progress indicator      |
| Input Hints    | `UIManager.set_hints([...])`; a tool's own keys `UIManager.set_tool_hints([...])` / `clear_tool_hints()` | Contextual keybindings  |
| Transitions    | `UIManager.transition(callback)` | Fade between scenes     |

See [UI Systems Guide](UI_SYSTEMS.md) for complete documentation.

---

## File Reference

- **Role table**: `utils/theme_colors.gd`
- **Theme definition**: `themes/painted_theme_base.gd` (with `painted_theme_controls.gd`, `painted_theme_kit.gd`); leaves `themes/paper_theme.gd`, `themes/glass_theme.gd`
- **Generated themes**: `themes/generated/paper_theme.tres` (project default), `themes/generated/glass_theme.tres`
- **Fonts**: `assets/fonts/Inter-VariableFont_opsz,wght.ttf`, `assets/fonts/fraunces/` (SIL OFL, `OFL.txt`)
- **Base class**: `addons/theme_gen/programmatic_theme.gd`
- **UI Components**: `scenes/ui/` directory

### Theme Regeneration

**How to regenerate:**

1. **Automatic:** With `const UPDATE_ON_SAVE = true` in a leaf, the `theme_gen_save_sync` plugin regenerates that leaf's `.tres` every time you save the leaf.
2. **Both at once (after editing the base, controls or kit):** `tools/regen_theme.gd`, above.

**When to regenerate:**

- After modifying roles in `ThemeColors`, or fonts, spacing or any theme property in the theme scripts
- After adding new theme type variations (button variants, label variants, etc.)
- The generated `.tres` file should always be committed alongside the `.gd` changes

**Dependencies:** Requires the `theme_gen` and `theme_gen_save_sync` editor plugins to be enabled (see `project.godot` `[editor_plugins]`).
