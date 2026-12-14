"""Installs the Blender add-on (blender_addon/tt_garments) into your Blender, enabled, as a link to this
checkout: a pull updates it, with no reinstall.

    blender -b --python tools/character_pipeline/install_addon.py [-- remove]

Close Blender first: an open Blender saves its own preferences when it quits, without the add-on.
The link goes into Blender's user add-ons folder (a junction on Windows, a symlink elsewhere); the add-on
then appears in Edit > Preferences > Add-ons as "tt-sim garments", and in the 3D Viewport's sidebar
(N) as the Garments tab.
"""
import os
import sys

import addon_utils
import bpy

NAME = 'tt_garments'
SOURCE = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'blender_addon', NAME)


def link(src, dst):
    if os.name == 'nt':
        import _winapi
        _winapi.CreateJunction(src, dst)
    else:
        os.symlink(src, dst, target_is_directory=True)


def remove_link(path):
    """Removes the link only, never what it points to; a real folder there is left for you to remove."""
    if os.path.islink(path):
        os.unlink(path)
    elif os.path.isjunction(path):
        os.rmdir(path)  # a junction's own entry; the folder it points to stays
    else:
        raise SystemExit(f'install_addon: {path} is a folder, not a link: remove it yourself, then run again')


def main(argv):
    addons = bpy.utils.user_resource('SCRIPTS', path='addons', create=True)
    dst = os.path.join(addons, NAME)
    if NAME in bpy.context.preferences.addons:
        addon_utils.disable(NAME, default_set=True)
    if os.path.lexists(dst):
        remove_link(dst)
    if argv[:1] == ['remove']:
        bpy.ops.wm.save_userpref()
        print(f'install_addon: removed {NAME}')
        return
    link(SOURCE, dst)
    bpy.utils.refresh_script_paths()
    addon_utils.modules_refresh()
    errors = []
    addon_utils.enable(NAME, default_set=True, handle_error=errors.append)
    if errors or NAME not in bpy.context.preferences.addons:
        raise SystemExit(f'install_addon: {NAME} did not enable: {errors}')
    bpy.ops.wm.save_userpref()
    print(f'install_addon: {NAME} linked into {addons} and enabled (Garments tab in the 3D Viewport sidebar)')


main(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else [])
