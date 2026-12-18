"""tt-sim garments: model a garment on the base and see it on every body family in the game's renderer.

The 3D Viewport's sidebar gets a Garments tab:
- File: start a garment file from the base template, see whether the open file is in the build (the drop
  folder, tools/character_pipeline/garments) or work in progress, and add it to the build;
- Garment: the active object's garment settings (layer, color, rigid and bone: the custom properties the
  intake reads, authoring.py), or make the selected meshes garments;
- Outfits: the outfits there are (the installed slice's, the live preview's newest, those this file's
  garments make), each ticked if the active garment is worn in it, and New Outfit;
- Live preview: start and stop the pipeline's live session (live.py's Session: a background Blender
  converting each save, and the preview window), with its status, report and QA counts here.
In a base file the tab shows the Base section (new, check, use as the build's base) and the live preview,
which then shows every family on the open base and refits the garments onto each save of it. Check Base
also paints each skin vertex by its distance off the driver body (the color attribute driver_gap; Show
Driver Gap colors the viewport by it) and adds the driver as a locked wire reference to a file without one.
A garment file's File section starts a base file from the scripted base or from Anny's full body.

Installed by tools/character_pipeline/install_addon.py as a link to this folder, so it runs the checkout's
pipeline and follows it on every pull. The pipeline is found beside the add-on, else in the preferences.
"""
import atexit
import importlib.util
import json
import os
import shutil
import sys

import bpy
from bpy.app.handlers import persistent
from bpy.props import BoolProperty, EnumProperty, IntProperty, StringProperty

bl_info = {
    'name': 'tt-sim garments',
    'author': 'tt-sim',
    'version': (1, 0, 0),
    'blender': (5, 3, 0),
    'location': '3D Viewport > Sidebar > Garments',
    'description': 'Model garments on the tt-sim base mesh and preview them live on every body family',
    'category': 'Object',
}

COLLECTION = 'garments'  # the collection the intake reads (authoring.py)
COLORS = [  # which of the figure's palette colors a garment takes (authoring.COLORS)
    ('main', 'Main', "The figure's main cloth color"),
    ('second', 'Second', "The figure's second cloth color"),
    ('accent', 'Accent', "The figure's accent cloth color"),
    ('leather', 'Leather', "The figure's leather color: boots, belts, straps, gloves"),
    ('metal', 'Metal', "The figure's metal color: helmets, armor, buckles"),
]
OLD_ROLES = {'top': 'main', 'bottom': 'second', 'robe': 'accent', 'boot': 'leather', 'metal': 'metal'}
LAYER_HELP = 'Outward from the skin: 1 trews, 2 wraps, 3 a smock or habit, 4 anything worn over those'
POLL_S = 0.5
SUMMARY_LINES = 8
BESIDE = os.path.normpath(os.path.join(os.path.dirname(os.path.realpath(__file__)), '..', '..'))

_session = None  # live.Session
_note = ''  # why the last session ended, or why one did not start
_shown = None  # the state last drawn (redraw only on a change)


# ---- the pipeline

def prefs():
    return bpy.context.preferences.addons[__name__].preferences


def pipeline_dir() -> str:
    d = prefs().pipeline_dir or BESIDE
    return os.path.normpath(bpy.path.abspath(d))


def drop_folder() -> str:
    return os.path.join(pipeline_dir(), 'garments')


def template() -> str:
    return os.path.join(pipeline_dir(), 'authoring', 'base_template.blend')


def live_module():
    """live.py of the pipeline, loaded under its own name (its folder joins sys.path for build_slice)."""
    name = 'tt_garments_live'
    path = os.path.join(pipeline_dir(), 'live.py')
    mod = sys.modules.get(name)
    if mod and os.path.normcase(mod.__file__) == os.path.normcase(path):
        return mod
    if not os.path.exists(path):
        raise FileNotFoundError(f'no live.py in {pipeline_dir()}: set the pipeline folder in the preferences')
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


def base_file() -> str:
    """Where the build reads the author's base mesh (base_mesh.BASE_FILE); the scripted base when absent."""
    return os.path.join(pipeline_dir(), 'base', 'base.blend')


def is_base_file() -> bool:
    """The open file is a base file: a mesh 'base' in a collection 'base', and no 'garments' collection (a
    garment file holds the base too, as the template's)."""
    coll = bpy.data.collections.get('base')
    ob = coll.all_objects.get('base') if coll else None
    return ob is not None and ob.type == 'MESH' and garments_collection() is None


def run_base_tool(*args) -> tuple:
    """base_mesh.py in a background Blender (this one's executable): (exit code, its output lines)."""
    import subprocess
    r = subprocess.run([bpy.app.binary_path, '-b', '--factory-startup', '--python',
                        os.path.join(pipeline_dir(), 'base_mesh.py'), '--', *args],
                       capture_output=True, text=True, timeout=300)
    keep = ('error:', 'warn:', 'skin ', 'the contract', 'wrote', 'Traceback', 'ValueError')
    return r.returncode, [ln for ln in r.stdout.splitlines() + r.stderr.splitlines() if ln.startswith(keep)]


_base_report = {}  # base file -> the last check's lines
_gap_note = {}  # base file -> what the last check painted (or why it did not)

GAP_ATTRIBUTE = 'driver_gap'  # the skin's color attribute Check Base paints
REF_COLLECTION, REF_OBJECT = 'reference', 'driver'  # base_mesh.REF_COLLECTION, REF_OBJECT
# the heatmap's colors: green on the driver to yellow at the warning distance, orange to red at the error
# distance, magenta past it
GAP_NEAR, GAP_WARN = (0.15, 0.65, 0.3), (0.95, 0.85, 0.15)
GAP_FAR, GAP_ERROR, GAP_PAST = (1.0, 0.5, 0.1), (0.85, 0.1, 0.1), (0.8, 0.1, 0.6)


def skin_object():
    coll = bpy.data.collections.get('base')
    return coll.all_objects.get('base') if coll else None


def gap_colors(dist, warn: float, error: float):
    """RGBA per vertex for its distance off the driver body."""
    import numpy as np
    d = np.asarray(dist, float)[:, None]
    near, mid, far, err, past = (np.array(c) for c in (GAP_NEAR, GAP_WARN, GAP_FAR, GAP_ERROR, GAP_PAST))
    t1 = np.clip(d / warn, 0, 1)
    t2 = np.clip((d - warn) / (error - warn), 0, 1)
    rgb = np.where(d <= warn, near + (mid - near) * t1, far + (err - far) * t2)
    rgb = np.where(d > error, past, rgb)
    return np.concatenate([rgb, np.ones((len(d), 1))], 1)


def add_reference(V, F) -> None:
    """The file's reference collection with the visible driver body (kit frame V, F), if it has none:
    as base_mesh.add_reference writes it into a new base file."""
    if bpy.data.collections.get(REF_COLLECTION) is not None:
        return
    cr = bpy.data.collections.new(REF_COLLECTION)
    bpy.context.scene.collection.children.link(cr)
    me = bpy.data.meshes.new(REF_OBJECT)
    me.from_pydata([(float(x), -float(z), float(y)) for x, y, z in V], [], [tuple(int(i) for i in f) for f in F])
    me.update()
    ob = bpy.data.objects.new(REF_OBJECT, me)
    cr.objects.link(ob)
    ob.display_type = 'WIRE'
    ob.hide_select = True
    ob.hide_render = True


def paint_gap(path: str) -> str:
    """Paints the check's distances (base_mesh.py check --gap) onto the skin as the color attribute
    GAP_ATTRIBUTE and adds the reference if the file has none. Returns what to tell the artist."""
    import numpy as np
    d = np.load(path)
    add_reference(d['ref_V'], d['ref_F'])
    skin = skin_object()
    dist = d['dist']
    if skin is None or len(dist) != len(skin.data.vertices):
        return ('No heatmap: the skin as the build reads it (modifiers applied) has '
                f'{len(dist)} vertices and the mesh {len(skin.data.vertices) if skin else 0}. Apply the '
                'modifiers that add or remove vertices to see it.')
    me = skin.data
    attr = me.color_attributes.get(GAP_ATTRIBUTE) or me.color_attributes.new(GAP_ATTRIBUTE, 'FLOAT_COLOR',
                                                                             'POINT')
    attr.data.foreach_set('color', gap_colors(dist, float(d['warn']), float(d['error'])).ravel())
    me.color_attributes.active_color = attr
    me.update()
    warn, error = float(d['warn']) * 100, float(d['error']) * 100
    n_warn, n_err = int((dist > d['warn']).sum()), int((dist > d['error']).sum())
    return (f'Heatmap painted ({GAP_ATTRIBUTE}): green on the driver, yellow at {warn:.0f} cm, red at '
            f'{error:.0f} cm. {n_warn} vertices past {warn:.0f} cm, {n_err} past {error:.0f} cm.')


def same_file(a: str, b: str) -> bool:
    return os.path.normcase(os.path.abspath(a)) == os.path.normcase(os.path.abspath(b))


def in_build(path: str) -> bool:
    return bool(path) and same_file(os.path.dirname(path), drop_folder())


def open_file() -> str:
    return bpy.data.filepath


# ---- the live session

def watched() -> tuple:
    """(garment files, base file) the session shows for the open file: a saved base file is the base the
    garments are shown on (refitted as it is saved), any other saved file a garment file."""
    if not open_file():
        return [], None
    if is_base_file():
        return [], open_file()
    return [open_file()], None


def start_session():
    global _session, _note
    live = live_module()
    godot = bpy.path.abspath(prefs().godot_path) if prefs().godot_path else None
    files, base = watched()
    _session = live.Session(project=os.path.normpath(os.path.join(pipeline_dir(), '..', '..')), files=files,
                            blender=bpy.app.binary_path, godot=godot, logs=True, base=base)
    _note = ''


def stop_session(note=''):
    global _session, _note
    if _session:
        s, _session = _session, None
        s.stop()
    _note = note


def watch_open_file():
    if _session:
        _session.watch(*watched())


def redraw():
    for window in bpy.context.window_manager.windows:
        for area in window.screen.areas:
            if area.type == 'VIEW_3D':
                area.tag_redraw()


def tick():
    """Keeps the panel in step with the session: its state when it changes, its end when the preview
    window is closed or the watcher stops."""
    global _shown
    if _session and not _session.running():
        failed = _session.watcher.poll() not in (None, 0)
        stop_session('the watcher stopped: see watch.log in the live folder' if failed else
                     'the preview window was closed')
    shown = (_session.state() if _session else None, _note)
    if shown != _shown:
        _shown = shown
        redraw()
    return POLL_S


@persistent
def on_file_change(*_args):
    watch_open_file()
    redraw()


def on_exit():
    stop_session()


# ---- garment settings (the intake's custom properties, edited in place)

def _get_layer(ob):
    return int(ob.get('layer', 0))


def _set_layer(ob, value):
    ob['layer'] = int(value)


def color_name(ob) -> str:
    """'color', else the older 'colour' or 'role' (files from before 2026-12-14), else main."""
    return (str(ob.get('color', '')) or str(ob.get('colour', ''))
            or OLD_ROLES.get(str(ob.get('role', '')), 'main'))


def _get_color(ob):
    keys = [c[0] for c in COLORS]
    name = color_name(ob)
    return keys.index(name) if name in keys else 0


def _set_color(ob, value):
    ob['color'] = COLORS[value][0]
    for old in ('colour', 'role'):
        if old in ob:
            del ob[old]


def _get_outfits(ob):
    return str(ob.get('outfits', ''))


def _set_outfits(ob, value):
    if value.strip():
        ob['outfits'] = value
    elif 'outfits' in ob:
        del ob['outfits']


def _get_rigid(ob):
    return bool(ob.get('rigid', False))


def _set_rigid(ob, value):
    if value:
        ob['rigid'] = True
    elif 'rigid' in ob:
        del ob['rigid']


def _get_bone(ob):
    return str(ob.get('bone', ''))


def _set_bone(ob, value):
    if value.strip():
        ob['bone'] = value.strip()
    elif 'bone' in ob:
        del ob['bone']


def parse_outfits(text) -> list:
    """The 'outfits' property as (outfit, the outfit it starts as a copy of, or '') pairs (authoring.py)."""
    out = []
    for entry in str(text).split(','):
        name, _, like = entry.partition(':')
        if name.strip():
            out.append((name.strip(), like.strip()))
    return out


def format_outfits(pairs) -> str:
    return ', '.join(f'{n}:{like}' if like else n for n, like in pairs)


_indexes = {}  # slice.json path -> (its time, its outfits)


def _slice_outfits(path) -> dict:
    """A slice's outfits (name -> garment names), less the preview's own '(alone)' ones; read again only
    when the file changes."""
    try:
        t = os.path.getmtime(path)
    except OSError:
        return {}
    hit = _indexes.get(path)
    if hit and hit[0] == t:
        return hit[1]
    try:
        with open(path, encoding='utf-8') as f:
            index = json.load(f)
        alone = set(index.get('preview_outfits', []))
        fits = {k: list(v) for k, v in index.get('outfits', {}).items() if k not in alone}
    except (OSError, ValueError):
        fits = {}
    _indexes[path] = (t, fits)
    return fits


def known_outfits() -> dict:
    """Every outfit there is (name -> its garments): the installed slice's, the live preview's newest,
    and those this file's garments make or join."""
    paths = [os.path.join(pipeline_dir(), '..', '..', 'assets', 'driver_slice', 'slice.json')]
    if _session and _session.state().get('dir'):
        paths.append(os.path.join(_session.state()['dir'], 'slice.json'))
    fits = {}
    for p in paths:
        fits.update({k: list(v) for k, v in _slice_outfits(os.path.normpath(p)).items()})
    coll = garments_collection()
    for g in (coll.all_objects if coll else []):
        for name, like in parse_outfits(g.get('outfits', '')):
            names = fits.setdefault(name, list(fits.get(like, [])))
            if g.name not in names:
                names.append(g.name)
    return fits


def garments_collection():
    return bpy.data.collections.get(COLLECTION)


def is_garment(ob) -> bool:
    coll = garments_collection()
    return bool(ob and ob.type == 'MESH' and coll and ob.name in coll.all_objects)


# ---- operators

class TTG_OT_new_file(bpy.types.Operator):
    """Start a garment file: a copy of the base template (the base on every family, the example garments),
    saved where you choose and opened"""
    bl_idname = 'ttg.new_file'
    bl_label = 'New Garment File'

    filepath: StringProperty(subtype='FILE_PATH')
    filter_glob: StringProperty(default='*.blend', options={'HIDDEN'})

    def invoke(self, context, _event):
        if bpy.data.is_dirty:
            self.report({'ERROR'}, 'Save or revert this file first')
            return {'CANCELLED'}
        self.filepath = os.path.join(drop_folder(), 'garment.blend')
        context.window_manager.fileselect_add(self)
        return {'RUNNING_MODAL'}

    def execute(self, _context):
        path = bpy.path.ensure_ext(bpy.path.abspath(self.filepath), '.blend')
        if os.path.exists(path):
            self.report({'ERROR'}, f'{os.path.basename(path)} exists already: choose another name')
            return {'CANCELLED'}
        if not os.path.exists(template()):
            self.report({'ERROR'}, f'No template at {template()}')
            return {'CANCELLED'}
        os.makedirs(os.path.dirname(path), exist_ok=True)
        shutil.copyfile(template(), path)
        bpy.ops.wm.open_mainfile(filepath=path)
        return {'FINISHED'}


class TTG_OT_new_base(bpy.types.Operator):
    """Start a base mesh file, in the format the build reads (base_mesh.py), saved where you choose and
    opened. Every new base file holds the driver body as a locked wire reference"""
    bl_idname = 'ttg.new_base'
    bl_label = 'New Base File'

    filepath: StringProperty(subtype='FILE_PATH')
    filter_glob: StringProperty(default='*.blend', options={'HIDDEN'})
    source: EnumProperty(items=[
        ('scripted', 'Scripted base', 'The scripted test base: a stylized head in two styles, mitten hands, '
                                      'eyes, brows, ears and hair, all triangles'),
        ('anny', 'Anny', "Anny's full-resolution body (the driver's own, mostly quads): realistic head and "
                         'hands with fingers, no head styles or features'),
    ], default='scripted', options={'HIDDEN'})

    @classmethod
    def description(cls, _context, props):
        if props.source == 'anny':
            return ("Start a base mesh file from Anny's full-resolution body: the driver's own surface in "
                    'quads, with its realistic head and hands to restyle. Saved where you choose and opened')
        return ('Start a base mesh file from the scripted test base: its skin, head styles and features. '
                'Saved where you choose and opened')

    def invoke(self, context, _event):
        if bpy.data.is_dirty:
            self.report({'ERROR'}, 'Save or revert this file first')
            return {'CANCELLED'}
        name = 'anny_base.blend' if self.source == 'anny' else 'my_base.blend'
        self.filepath = os.path.join(pipeline_dir(), 'base', name)
        context.window_manager.fileselect_add(self)
        return {'RUNNING_MODAL'}

    def execute(self, _context):
        path = bpy.path.ensure_ext(bpy.path.abspath(self.filepath), '.blend')
        if os.path.exists(path):
            self.report({'ERROR'}, f'{os.path.basename(path)} exists already: choose another name')
            return {'CANCELLED'}
        code, lines = run_base_tool('write-' + self.source, path)
        if code != 0 or not os.path.exists(path):
            self.report({'ERROR'}, 'Writing the base failed: ' + ' '.join(lines[-2:]))
            return {'CANCELLED'}
        bpy.ops.wm.open_mainfile(filepath=path)
        return {'FINISHED'}


class TTG_OT_check_base(bpy.types.Operator):
    """Check the saved base file against the base contract (base_mesh.py): what the build would make of it,
    and everything it would refuse or warn about. Paints each skin vertex by its distance off the driver
    body (the color attribute driver_gap) and adds the driver as a reference if the file has none"""
    bl_idname = 'ttg.check_base'
    bl_label = 'Check Base'

    @classmethod
    def poll(cls, _context):
        return bool(open_file()) and is_base_file()

    def execute(self, _context):
        import tempfile
        if bpy.data.is_dirty:
            bpy.ops.wm.save_mainfile()
        path = open_file()
        gap = os.path.join(tempfile.gettempdir(), 'ttg_base_gap.npz')
        if os.path.exists(gap):
            os.remove(gap)
        code, lines = run_base_tool('check', path, '--gap', gap)
        _base_report[path] = lines or ['The check printed nothing: see the system console']
        _gap_note[path] = paint_gap(gap) if code == 0 and os.path.exists(gap) else ''
        return {'FINISHED'}


def gap_shown(context) -> bool:
    space = context.space_data
    return bool(space and space.type == 'VIEW_3D' and space.shading.type == 'SOLID'
                and space.shading.color_type == 'ATTRIBUTE')


class TTG_OT_show_gap(bpy.types.Operator):
    """Color the viewport by each skin vertex's distance off the driver body (the last Check Base's
    heatmap), or back to the materials' colors"""
    bl_idname = 'ttg.show_gap'
    bl_label = 'Show Driver Gap'

    @classmethod
    def poll(cls, context):
        skin = skin_object()
        return (skin is not None and skin.data.color_attributes.get(GAP_ATTRIBUTE) is not None
                and context.space_data is not None and context.space_data.type == 'VIEW_3D')

    def execute(self, context):
        shading = context.space_data.shading
        if gap_shown(context):
            shading.color_type = 'MATERIAL'
        else:
            shading.type = 'SOLID'
            shading.color_type = 'ATTRIBUTE'
            me = skin_object().data
            me.color_attributes.active_color = me.color_attributes[GAP_ATTRIBUTE]
        return {'FINISHED'}


class TTG_OT_use_base(bpy.types.Operator):
    """Save this file as the build's base (tools/character_pipeline/base/base.blend). The next build
    converts every garment onto it; the live preview needs that build first"""
    bl_idname = 'ttg.use_base'
    bl_label = "Use as the Build's Base"

    @classmethod
    def poll(cls, _context):
        return bool(open_file()) and is_base_file() and not same_file(open_file(), base_file())

    def invoke(self, context, event):
        return context.window_manager.invoke_confirm(self, event)

    def execute(self, _context):
        os.makedirs(os.path.dirname(base_file()), exist_ok=True)
        bpy.ops.wm.save_as_mainfile(filepath=base_file())
        self.report({'INFO'}, 'Saved as base/base.blend: run the build (build_slice.py) to convert every '
                              'garment onto it')
        return {'FINISHED'}


class TTG_OT_add_to_build(bpy.types.Operator):
    """Save this file into the build's drop folder (tools/character_pipeline/garments) and keep working on
    that copy; the build converts every file there"""
    bl_idname = 'ttg.add_to_build'
    bl_label = 'Add to Build'

    @classmethod
    def poll(cls, _context):
        return bool(open_file()) and not in_build(open_file())

    def execute(self, _context):
        target = os.path.join(drop_folder(), os.path.basename(open_file()))
        if os.path.exists(target):
            self.report({'ERROR'}, f'garments/{os.path.basename(target)} exists already: rename this file first')
            return {'CANCELLED'}
        bpy.ops.wm.save_as_mainfile(filepath=target)
        self.report({'INFO'}, f'Saved as garments/{os.path.basename(target)}: the build takes it from there')
        return {'FINISHED'}


class TTG_OT_make_garment(bpy.types.Operator):
    """Move the selected meshes into the 'garments' collection, as garments (layer 2 and color Main unless
    already set)"""
    bl_idname = 'ttg.make_garment'
    bl_label = 'Make Garment'
    bl_options = {'REGISTER', 'UNDO'}

    @classmethod
    def poll(cls, context):
        return any(ob.type == 'MESH' and not is_garment(ob) and ob.name != 'base'
                   for ob in context.selected_objects)

    def execute(self, context):
        coll = garments_collection()
        if coll is None:
            coll = bpy.data.collections.new(COLLECTION)
            context.scene.collection.children.link(coll)
        n = 0
        for ob in context.selected_objects:
            if ob.type != 'MESH' or is_garment(ob) or ob.name == 'base':
                continue
            for c in list(ob.users_collection):
                c.objects.unlink(ob)
            coll.objects.link(ob)
            if 'layer' not in ob:
                ob['layer'] = 2
            if not any(k in ob for k in ('color', 'colour', 'role')):
                ob['color'] = 'main'
            n += 1
        self.report({'INFO'}, f'{n} garment{"s" if n != 1 else ""} made')
        return {'FINISHED'}


class TTG_OT_toggle_outfit(bpy.types.Operator):
    """Wear the garment in this outfit, or take it out"""
    bl_idname = 'ttg.toggle_outfit'
    bl_label = 'Wear in Outfit'
    bl_options = {'REGISTER', 'UNDO'}

    outfit: StringProperty()

    def execute(self, context):
        ob = context.active_object
        pairs = parse_outfits(_get_outfits(ob))
        if any(n == self.outfit for n, _ in pairs):
            pairs = [p for p in pairs if p[0] != self.outfit]
        else:
            pairs.append((self.outfit, ''))
        _set_outfits(ob, format_outfits(pairs))
        return {'FINISHED'}


_start_items_kept = []  # Blender needs a dynamic enum's strings kept alive
NOTHING = ':nothing'  # the "start with nothing" item (an outfit name has no colon)


def _start_items(_self, _context):
    global _start_items_kept
    fits = known_outfits()
    _start_items_kept = [(NOTHING, 'Nothing','The new outfit holds only this garment')] + [
        (n, n, 'Starts with ' + (', '.join(fits[n]) or 'nothing')) for n in sorted(fits)]
    return _start_items_kept


class TTG_OT_new_outfit(bpy.types.Operator):
    """Make a new outfit and wear the garment in it: empty, or starting with every garment of another outfit"""
    bl_idname = 'ttg.new_outfit'
    bl_label = 'New Outfit'
    bl_options = {'REGISTER', 'UNDO'}

    name: StringProperty(name='Name', description='The new outfit\'s name')
    start: EnumProperty(name='Start with', items=_start_items,
                        description='The outfit whose garments the new one starts with (it is not changed)')

    @classmethod
    def poll(cls, context):
        return is_garment(context.active_object)

    def invoke(self, context, _event):
        self.name = ''
        return context.window_manager.invoke_props_dialog(self, width=360)

    def draw(self, _context):
        self.layout.prop(self, 'name')
        self.layout.prop(self, 'start')

    def execute(self, context):
        name = self.name.strip()
        if not name or ',' in name or ':' in name:
            self.report({'ERROR'}, 'Give the outfit a name without commas or colons')
            return {'CANCELLED'}
        if name in known_outfits():
            self.report({'ERROR'}, f"There is an outfit '{name}' already: tick it in the list instead")
            return {'CANCELLED'}
        ob = context.active_object
        like = '' if self.start == NOTHING else self.start
        _set_outfits(ob, format_outfits(parse_outfits(_get_outfits(ob)) + [(name, like)]))
        return {'FINISHED'}


class TTG_OT_preview(bpy.types.Operator):
    """Start or stop the live preview: every save of a garment file shows on every body family about 20
    seconds later"""
    bl_idname = 'ttg.preview'
    bl_label = 'Live Preview'

    def execute(self, _context):
        if _session:
            stop_session()
            return {'FINISHED'}
        try:
            start_session()
        except (OSError, FileNotFoundError) as e:
            stop_session(str(e))
            self.report({'ERROR'}, str(e))
            return {'CANCELLED'}
        return {'FINISHED'}


class TTG_OT_open_log(bpy.types.Operator):
    """Open the watcher's log in a Text Editor data-block"""
    bl_idname = 'ttg.open_log'
    bl_label = 'Open Log'

    def execute(self, _context):
        path = os.path.join(live_module().LIVE, 'watch.log')
        if not os.path.exists(path):
            self.report({'ERROR'}, 'No log yet')
            return {'CANCELLED'}
        text = bpy.data.texts.get('watch.log') or bpy.data.texts.new('watch.log')
        with open(path, encoding='utf-8', errors='replace') as f:
            text.from_string(f.read())
        self.report({'INFO'}, 'The log is the text "watch.log" (open it in a Text Editor)')
        return {'FINISHED'}


# ---- the panel

_chars = 36  # characters a sidebar row holds, set from the region's width on each draw


def wrapped(layout, text, icon='NONE'):
    """Text over as many rows as it needs (a panel label does not wrap)."""
    width = _chars - (3 if icon != 'NONE' else 0)
    words, line, first = text.split(), '', True
    for w in words:
        if line and len(line) + 1 + len(w) > width:
            layout.label(text=line, icon=icon if first else 'BLANK1')
            line, first = w, False
        else:
            line = f'{line} {w}' if line else w
    if line:
        layout.label(text=line, icon=icon if first else 'BLANK1')


class TTG_PT_garments(bpy.types.Panel):
    bl_space_type = 'VIEW_3D'
    bl_region_type = 'UI'
    bl_category = 'Garments'
    bl_label = 'Garments'

    def draw(self, context):
        global _chars
        # about 7 pixels a character at 1x, less the box margins
        _chars = max(16, int(context.region.width / (7.2 * context.preferences.system.ui_scale)) - 4)
        layout = self.layout
        if is_base_file():
            self.draw_base(layout.box(), context)
            self.draw_preview(layout.box())
            return
        self.draw_file(layout.box())
        self.draw_garment(layout.box(), context)
        if is_garment(context.active_object):
            self.draw_outfits(layout.box(), context.active_object)
        self.draw_preview(layout.box())

    def draw_base(self, box, context):
        box.label(text='Base mesh', icon='OUTLINER_OB_ARMATURE')
        path = open_file()
        active = os.path.exists(base_file())
        if path and same_file(path, base_file()):
            wrapped(box, "This is the build's base: the next build converts every garment onto it", 'CHECKMARK')
        else:
            wrapped(box, 'The build uses ' + ('base/base.blend' if active else 'the scripted base') +
                    (f', not {os.path.basename(path)}' if path else ''), 'INFO')
        wrapped(box, "The skin is the mesh 'base' (head styles: shape keys 'style:<name>'); every other "
                     "mesh in the collection 'base' is a feature, with a 'color' of skin, hair or eye.")
        box.operator(TTG_OT_check_base.bl_idname, icon='CHECKMARK')
        col = box.column(align=True)
        for line in _base_report.get(path, []):
            icon = 'ERROR' if line.startswith(('error', 'Traceback', 'ValueError')) else (
                'INFO' if line.startswith('warn') else 'BLANK1')
            wrapped(col, line, icon)
        if _gap_note.get(path):
            wrapped(col, _gap_note[path], 'COLOR')
        if TTG_OT_show_gap.poll(context):
            box.operator(TTG_OT_show_gap.bl_idname, icon='SHADING_SOLID',
                         text='Hide Driver Gap' if gap_shown(context) else 'Show Driver Gap')
        box.operator(TTG_OT_use_base.bl_idname, icon='EXPORT')
        box.operator(TTG_OT_new_file.bl_idname, icon='FILE_NEW')

    def draw_file(self, box):
        box.label(text='File', icon='FILE_BLEND')
        path = open_file()
        if not path:
            box.label(text='Not saved yet', icon='INFO')
        elif in_build(path):
            box.label(text=f'In the build: garments/{os.path.basename(path)}', icon='CHECKMARK')
        else:
            box.label(text=f'{os.path.basename(path)}: work in progress', icon='TIME')
            other = os.path.join(drop_folder(), os.path.basename(path))
            if os.path.exists(other):
                wrapped(box, f'garments/ has another {os.path.basename(path)}: the preview shows that one. '
                             'Rename this file to preview it.', 'ERROR')
            box.operator(TTG_OT_add_to_build.bl_idname, icon='EXPORT')
        if garments_collection() is None:
            wrapped(box, "No 'garments' collection here: start from a new garment file", 'ERROR')
        box.operator(TTG_OT_new_file.bl_idname, icon='FILE_NEW')
        box.operator(TTG_OT_new_base.bl_idname, icon='OUTLINER_OB_ARMATURE').source = 'scripted'
        box.operator(TTG_OT_new_base.bl_idname, icon='OUTLINER_OB_ARMATURE',
                     text='New Base File from Anny').source = 'anny'

    def draw_garment(self, box, context):
        box.label(text='Garment', icon='MOD_CLOTH')
        ob = context.active_object
        if is_garment(ob):
            col = box.column(align=True)
            col.label(text=ob.name, icon='MESH_DATA')
            if 'layer' not in ob:
                col.label(text='No layer yet: set one', icon='ERROR')
            col.prop(ob, 'ttg_layer')
            col.prop(ob, 'ttg_color')
            col.separator()
            col.prop(ob, 'ttg_rigid')
            if _get_rigid(ob):
                col.prop(ob, 'ttg_bone')
                wrapped(col, 'Kept as modeled, carried by one bone: keep it 1 to 3 cm clear of the skin, '
                             'open where the body leaves it (a helmet stops above the jaw).', 'INFO')
        elif ob and ob.type == 'MESH' and ob.name != 'base':
            box.label(text=f'{ob.name} is not a garment', icon='INFO')
        else:
            box.label(text='Select a garment mesh', icon='INFO')
        box.operator(TTG_OT_make_garment.bl_idname, icon='ADD')
        coll = garments_collection()
        if coll and len(coll.all_objects):
            col = box.column(align=True)
            for g in sorted(coll.all_objects, key=lambda o: o.name):
                if g.type == 'MESH':
                    rigid = ', rigid' if g.get('rigid', False) else ''
                    col.label(text=f'{g.name}: layer {g.get("layer", "?")}, {color_name(g)}{rigid}',
                              icon='DOT')

    def draw_outfits(self, box, ob):
        box.label(text=f'Outfits {ob.name} is worn in', icon='OUTLINER_COLLECTION')
        mine = dict(parse_outfits(_get_outfits(ob)))
        fits = known_outfits()
        col = box.column(align=True)
        for name in sorted(set(fits) | set(mine)):
            worn = name in mine
            row = col.row()
            row.alignment = 'LEFT'
            op = row.operator(TTG_OT_toggle_outfit.bl_idname, text=name, emboss=False,
                              icon='CHECKBOX_HLT' if worn else 'CHECKBOX_DEHLT')
            op.outfit = name
            others = [g for g in fits.get(name, []) if g != ob.name]
            like = mine.get(name, '')
            if like and like not in fits:
                wrapped(col, f"Starts as a copy of '{like}', which is no outfit: it starts empty", 'ERROR')
            elif like:
                wrapped(col, f'A copy of {like}: ' + (', '.join(others) or 'nothing else'), 'BLANK1')
            else:
                wrapped(col, 'With ' + (', '.join(others) or 'nothing else'), 'BLANK1')
        if not mine:
            wrapped(box, 'In no outfit: the preview shows it alone and no character wears it', 'INFO')
        box.operator(TTG_OT_new_outfit.bl_idname, icon='ADD')

    def draw_preview(self, box):
        box.label(text='Live preview', icon='VIEW_CAMERA')
        running = _session is not None
        box.operator(TTG_OT_preview.bl_idname, text='Stop Preview' if running else 'Start Preview',
                     icon='PAUSE' if running else 'PLAY', depress=running)
        if not running:
            if _note:
                wrapped(box, f'Stopped: {_note}', 'INFO')
            if is_base_file():
                wrapped(box, 'Opens a window with every body family on this base; each save shows there in a '
                             'few seconds, and the garments are refitted onto it one by one.')
            else:
                wrapped(box, 'Opens a window with every body family wearing your garment; each save shows '
                             'there about 20 seconds later.')
            return
        st = _session.state()
        status = st.get('status', '')
        if bpy.data.is_dirty:
            box.label(text='Save (Ctrl+S) to update the preview', icon='FILE_TICK')
        if not st or status == 'starting':
            box.label(text='Starting...', icon='SORTTIME')
        elif status == 'converting':
            changed = st.get('changed', [])
            box.label(text='Reading the base...' if changed == ['base'] else f'Converting {", ".join(changed)}...',
                      icon='SORTTIME')
            if st.get('pending'):
                wrapped(box, f'Then refitting {len(st["pending"])} garments onto the base', 'BLANK1')
        elif status == 'error':
            box.label(text='The base did not load: the last good one is shown' if st.get('changed') == ['base']
                      else 'The conversion failed', icon='ERROR')
            col = box.column(align=True)
            for line in st.get('log', [])[-4:]:
                wrapped(col, line.strip()[:3 * _chars])
            box.operator(TTG_OT_open_log.bl_idname, icon='TEXT')
        else:
            v = st.get('version', 0)
            box.label(text=f'Ready: version {v}, {st.get("seconds", 0):.1f} s' if v else 'Ready', icon='CHECKMARK')
            col = box.column(align=True)
            for line in st.get('summary', [])[:SUMMARY_LINES]:
                wrapped(col, line.strip())
            qa = st.get('qa')
            if qa and qa.get('running'):
                box.label(text='QA: running...', icon='SORTTIME')
            elif qa and qa.get('failed'):
                box.label(text='QA: the tool ended without a report', icon='ERROR')
            elif qa and 'over' in qa:
                over = len(qa['over'])
                box.label(text=f'QA: over the budget in {over} places' if over else 'QA: within the budget',
                          icon='ERROR' if over else 'CHECKMARK')


class TTG_Preferences(bpy.types.AddonPreferences):
    bl_idname = __name__

    pipeline_dir: StringProperty(
        name='Pipeline folder', subtype='DIR_PATH',
        description='tools/character_pipeline of a tt-sim checkout (empty: the one this add-on is in)')
    godot_path: StringProperty(
        name='Godot', subtype='FILE_PATH',
        description='The Godot executable (empty: godot on PATH, or the GODOT environment variable)')

    def draw(self, _context):
        self.layout.prop(self, 'pipeline_dir')
        self.layout.label(text=f'In use: {pipeline_dir()}')
        self.layout.prop(self, 'godot_path')


CLASSES = (TTG_OT_new_file, TTG_OT_new_base, TTG_OT_check_base, TTG_OT_show_gap, TTG_OT_use_base,
           TTG_OT_add_to_build,
           TTG_OT_make_garment, TTG_OT_toggle_outfit, TTG_OT_new_outfit, TTG_OT_preview, TTG_OT_open_log, TTG_PT_garments, TTG_Preferences)


def register():
    for c in CLASSES:
        bpy.utils.register_class(c)
    bpy.types.Object.ttg_layer = IntProperty(name='Layer', description=LAYER_HELP, min=1, max=6,
                                             get=_get_layer, set=_set_layer)
    bpy.types.Object.ttg_color = EnumProperty(
        name='Color', items=COLORS, get=_get_color, set=_set_color,
        description="Which of the figure's colors it takes: each character picks the actual colors")
    bpy.types.Object.ttg_outfits = StringProperty(
        name='Outfits', get=_get_outfits, set=_set_outfits,
        description="Comma separated: 'name' puts it in that outfit (made if new); 'name:other' makes outfit "
                    "name as a copy of outfit other and puts it there")
    bpy.types.Object.ttg_rigid = BoolProperty(
        name='Rigid', get=_get_rigid, set=_set_rigid,
        description='A hard piece (helmet, pauldron, buckle): kept exactly as modeled and carried by one bone, '
                    'instead of fitted to the body like cloth')
    bpy.types.Object.ttg_bone = StringProperty(
        name='Bone', get=_get_bone, set=_set_bone,
        description="The bone that carries it, e.g. head, upperarm_l, spine_03 (empty: the bone the skin "
                    "under it follows most)")
    bpy.app.handlers.save_post.append(on_file_change)
    bpy.app.handlers.load_post.append(on_file_change)
    bpy.app.timers.register(tick, first_interval=POLL_S, persistent=True)
    atexit.register(on_exit)


def unregister():
    stop_session()
    atexit.unregister(on_exit)
    if bpy.app.timers.is_registered(tick):
        bpy.app.timers.unregister(tick)
    for handlers in (bpy.app.handlers.save_post, bpy.app.handlers.load_post):
        if on_file_change in handlers:
            handlers.remove(on_file_change)
    del bpy.types.Object.ttg_layer, bpy.types.Object.ttg_color, bpy.types.Object.ttg_outfits
    del bpy.types.Object.ttg_rigid, bpy.types.Object.ttg_bone
    for c in reversed(CLASSES):
        bpy.utils.unregister_class(c)
