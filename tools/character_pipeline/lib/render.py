"""Blender 5.3 lineup renders in an approximation of tt-sim's painted light.

Orthographic camera at tt-sim's home view (45 degrees round, 21.6 down) or straight front; px per metre
set exactly (78 at home zoom). A sun at the camera's screen-right, 48 degrees up (the default 14:00 sun),
no ambient, and three hard tones per role (shade / middle / lit by N.L at -0.08 and 0.48, cast shadows
included), colours as written (Standard view transform). An approximation for comparing shapes, not the
game's shader.
"""
from __future__ import annotations

import math

import bpy
import numpy as np

ROLE = {  # sRGB hex, the middle tone; shade and lit are derived
    'skin': '#e2a47c', 'hair': '#7a5040', 'top': '#3f8f86', 'bottom': '#4d5c8f', 'boot': '#6b4a36',
    'leather': '#8a5a3a', 'metal': '#a9b3bd', 'accent': '#c4553f', 'cloth': '#c9b27a', 'eye': '#2a2230',
    'robe': '#7b5aa6', 'bone': '#e8dcc0', 'driver': '#c8c0b8', 'plastic': '#d8c86a',
}
GROUND = '#a7b86a'


def _lin(c: float) -> float:
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def hex_rgb(h: str) -> np.ndarray:
    return np.array([int(h[i:i + 2], 16) / 255 for i in (1, 3, 5)])


def tones(h: str) -> list[tuple]:
    base = hex_rgb(h)
    shade = base * 0.64 * 0.82 + np.array([0.30, 0.26, 0.50]) * 0.18
    lit = base + (np.array([1.0, 0.96, 0.84]) - base) * 0.22
    return [tuple(_lin(x) for x in c) + (1.0,) for c in (shade, base, lit)]


def material(role: str) -> bpy.types.Material:
    name = 'tone_' + role
    if name in bpy.data.materials:
        return bpy.data.materials[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    diff = nt.nodes.new('ShaderNodeBsdfDiffuse')
    diff.inputs['Color'].default_value = (1, 1, 1, 1)
    s2r = nt.nodes.new('ShaderNodeShaderToRGB')
    ramp = nt.nodes.new('ShaderNodeValToRGB')
    ramp.color_ramp.interpolation = 'CONSTANT'
    sh, mid, lit = tones(ROLE.get(role, role if role.startswith('#') else '#888888'))
    el = ramp.color_ramp.elements
    el[0].position = 0.0; el[0].color = sh
    el[1].position = 0.03; el[1].color = mid
    e = el.new(0.48); e.color = lit
    bw = nt.nodes.new('ShaderNodeRGBToBW')
    emit = nt.nodes.new('ShaderNodeEmission')
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    nt.links.new(diff.outputs[0], s2r.inputs[0])
    nt.links.new(s2r.outputs['Color'], bw.inputs[0])
    nt.links.new(bw.outputs[0], ramp.inputs[0])
    nt.links.new(ramp.outputs['Color'], emit.inputs['Color'])
    nt.links.new(emit.outputs[0], out.inputs['Surface'])
    return m


def to_blender(P: np.ndarray) -> np.ndarray:
    """Kit frame (x left, y up, z front) to Blender (x, y back, z up): the figure faces -Y."""
    return np.stack([P[:, 0], -P[:, 2], P[:, 1]], 1)


def add_mesh(name: str, V: np.ndarray, F: np.ndarray, role: str, offset=(0.0, 0.0, 0.0), smooth=True,
             normals: np.ndarray | None = None):
    Vb = to_blender(np.asarray(V, float)) + np.asarray(offset)
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in Vb], [], [tuple(int(i) for i in f) for f in F])
    me.update()
    if smooth:
        me.shade_smooth()
    if normals is not None:
        Nb = to_blender(np.asarray(normals, float))
        me.normals_split_custom_set_from_vertices([tuple(n) for n in Nb])
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    ob.data.materials.append(material(role))
    return ob


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def camera_dirs(view: str) -> tuple[np.ndarray, np.ndarray]:
    """(forward, right) in Blender coordinates for a view."""
    if view == 'front':
        az, el = 0.0, 0.0
    elif view == 'side':
        az, el = 90.0, 0.0
    elif view == 'top3q':
        az, el = 45.0, 50.0
    else:  # home
        az, el = 45.0, 21.6
    a, e = math.radians(az), math.radians(el)
    # camera sits in front (-Y) of the figure, turned az round toward the figure's left (+X)
    pos = np.array([math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e)])
    fwd = -pos
    right = np.array([math.cos(a), math.sin(a), 0.0])
    return fwd, right


def lineup_offsets(n: int, spacing, view: str) -> list[np.ndarray]:
    _, right = camera_dirs(view)
    sp = spacing if isinstance(spacing, (list, tuple)) else [spacing] * n
    xs, x = [], 0.0
    for i in range(n):
        if i:
            x += (sp[i - 1] + sp[i]) / 2
        xs.append(x)
    mid = (xs[0] + xs[-1]) / 2
    return [right * (x - mid) for x in xs]


def render(out: str, view: str = 'home', px_per_m: float = 78.0, res=(900, 300), centre_z: float = 0.9,
           ground: bool = True, sun_az_off: float = 90.0, sun_el: float = 48.0):
    sc = bpy.context.scene
    sc.render.engine = 'BLENDER_EEVEE'
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.film_transparent = False
    sc.view_settings.view_transform = 'Standard'
    sc.view_settings.look = 'None'
    world = bpy.data.worlds.new('w'); sc.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes['Background']
    bg.inputs['Color'].default_value = (0.0, 0.0, 0.0, 1)
    bg.inputs['Strength'].default_value = 0.0
    fwd, right = camera_dirs(view)
    cam_d = bpy.data.cameras.new('cam'); cam_d.type = 'ORTHO'
    cam_d.ortho_scale = max(res) / px_per_m
    cam = bpy.data.objects.new('cam', cam_d); sc.collection.objects.link(cam)
    target = np.array([0.0, 0.0, centre_z])
    cam.location = tuple(target - fwd * 20)
    up = np.cross(right, fwd)
    M = np.stack([right, up, -fwd], 1)
    from mathutils import Matrix
    cam.rotation_euler = Matrix([list(M[0]), list(M[1]), list(M[2])]).to_euler()
    sc.camera = cam
    # sun: toward the camera's screen-right, sun_el up (the light comes FROM there)
    el = math.radians(sun_el)
    back = -np.array([fwd[0], fwd[1], 0.0]); back /= np.linalg.norm(back) + 1e-12
    k = math.radians(sun_az_off)  # 90: exactly screen-right; less: toward the camera
    horiz = right * math.sin(k) + back * math.cos(k)
    from_dir = horiz * math.cos(el) + np.array([0, 0, math.sin(el)])
    sun_d = bpy.data.lights.new('sun', 'SUN'); sun_d.energy = math.pi; sun_d.angle = math.radians(0.5)
    sun = bpy.data.objects.new('sun', sun_d); sc.collection.objects.link(sun)
    z = -from_dir
    xh = np.cross(np.array([0, 0, 1.0]), z); xh /= np.linalg.norm(xh)
    yh = np.cross(z, xh)
    sun.rotation_euler = Matrix([[xh[0], yh[0], -z[0]], [xh[1], yh[1], -z[1]], [xh[2], yh[2], -z[2]]]).to_euler()
    if ground:
        me = bpy.data.meshes.new('ground')
        me.from_pydata([(-40, -40, 0), (40, -40, 0), (40, 40, 0), (-40, 40, 0)], [], [(0, 1, 2, 3)])
        g = bpy.data.objects.new('ground', me); sc.collection.objects.link(g)
        g.data.materials.append(material(GROUND))
    sc.render.filepath = out
    bpy.ops.render.render(write_still=True)
