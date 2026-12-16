class_name PaintTool
extends ToolDescriptor

## The Paint tool: lays a palette surface (a path, a yard, bare rock) on the document's own
## ground (PaintBrush; SurfaceStroke on the surface weights). Its pane is AuthoringPanel's
## surface swatches. A dressed Blender map's ground is the GLB's, and an older map's is fixed
## (TerraEditor.fixed_reason), so there the tool and its Path tab are disabled with a tooltip
## saying why; while every paint slot holds paint, the
## tiles of the other surfaces are disabled (AuthoringController.refresh_paint_limits).

const ID := &"paint"
const LABEL := "Paint"
const UNAVAILABLE_TOOLTIP := "Paint: not on a Blender map, whose ground is the map file's"


func _init() -> void:
	id = ID
	label = LABEL
	summary = "Lay paths, yards and rock."
	icon = "brush"
	brush_mode = PaintBrush
	shortcut = KEY_K  # K for color (C is the camera's reset)
	contexts = AUTHORING | PLAY
	# A hub (card terraform-p2-paint-path): Paint by hand, and the Path tool's drawn line.
	tabs = [
		{
			"id": ID,
			# Not "Paint" under the title Paint (ui-mix-build r4): the tab names what it lays.
			"label": "Surface",
			"tool": ID,
			"tip": "Surface: lay a surface by hand; linger to cover it fully",
		},
		{
			"id": PathTool.ID,
			"label": "Path",
			"tool": PathTool.ID,
			"tip": "Path: draw a path; it settles into the slope, with steps and fords",
		},
	]
	unavailable_tooltip = UNAVAILABLE_TOOLTIP
	edits_ground = true


## The tool's mode on `brush`.
static func of(brush: BrushTool) -> PaintBrush:
	return brush.mode_for(ToolRegistry.find(ID)) as PaintBrush


## Only where the ground is the document's.
func can_select(controller: AuthoringController) -> bool:
	return controller.editor != null and works_on(controller.editor)


func works_on(editor: AuthoringEditor) -> bool:
	return editor.can_paint() and ground_editable(editor)


## Armed once a surface is picked (the pane preselects one).
func armed(controller: AuthoringController) -> bool:
	return of(controller.brush).surface != ""


## The picked surface's textures start loading and its tile shows as picked. The pane's pick leads:
## it is the brush's, or the map's lead ground the tiles chose as they were built (ui-mix-build r5;
## the brush still held the old default then, and a Dirt track was picked on a forest).
func prepare(controller: AuthoringController) -> void:
	controller.use_surface(controller.panel.get_paint_surface())


## The rail item, then which surfaces can take a paint slot and the Built tiles' order.
func refresh(controller: AuthoringController) -> void:
	super.refresh(controller)
	controller.refresh_paint_limits()
