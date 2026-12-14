"""The live loop: save a garment in Blender, see it on every family in the game's renderer moments later.

    python tools/character_pipeline/live.py [--outfit <name>] [--project <godot project>] [--data <slice data dir>]

Starts two processes and stops both when the preview window closes (or on Ctrl+C):
1. the watcher (live_watch.py, in Blender, in the background): converts each file of the drop folder
   (authoring.GARMENTS, tools/character_pipeline/garments/*.blend) when it is saved and publishes the slice with it under the
   live folder; files changed since the installed assets were built are converted at start;
2. the preview (the project's tools/garment_preview.gd): a lineup of every family wearing the outfit, in the
   game's figure shader and light, rebuilt whenever the watcher publishes, with the conversion's report and
   the QA tool's counts for that outfit.

The starting data is the installed assets (<project>/assets/driver_slice); nothing is installed: when a
garment is done, the build (build_slice.py) puts it through the QA gate into the game.
"""
import argparse
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from build_slice import PROJECT, BLENDER_DEFAULT, tool  # noqa: E402

STOP_WAIT_S = 5.0  # the watcher's time to stop on its own (and its QA run) before it is killed


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--outfit', default='')
    ap.add_argument('--project', default=PROJECT)
    ap.add_argument('--data', default='')
    ap.add_argument('--size', default='1600x900', help='the preview window, WxH')
    ap.add_argument('--shot', nargs='*', metavar='ARG',
                    help='a smoke test: the preview saves one picture and quits, e.g. --shot shot=a.png '
                         'shot_version=2 pose=3 (garment_preview.gd)')
    a = ap.parse_args()
    data = a.data or os.path.join(a.project, 'assets', 'driver_slice')
    live = os.path.join(tempfile.gettempdir(), 'driver_slice_live').replace('\\', '/')
    shutil.rmtree(live, ignore_errors=True)
    os.makedirs(live)
    blender, godot = tool('blender', BLENDER_DEFAULT), tool('godot')
    watch = subprocess.Popen([blender, '-b', '--factory-startup', '--python', os.path.join(HERE, 'live_watch.py'),
                              '--', live, data, godot, a.project], cwd=HERE)
    view = None
    try:
        args = ['live=' + live, 'size=' + a.size] + (['outfit=' + a.outfit] if a.outfit else []) + (a.shot or [])
        view = subprocess.Popen([godot, '--path', a.project, '--script', 'res://tools/garment_preview.gd', '--']
                                + args)
        print(f'live: watching {os.path.join(HERE, "garments")}; publishing to {live}')
        view.wait()
    except KeyboardInterrupt:
        pass
    finally:
        if view and view.poll() is None:
            stop_tree(view)
        # the watcher stops its QA run on the way out; asked first, then stopped
        open(os.path.join(live, 'stop'), 'w').close()
        try:
            watch.wait(timeout=STOP_WAIT_S)
        except subprocess.TimeoutExpired:
            stop_tree(watch)
        print('live: stopped')


def stop_tree(p):
    """Stops a process and what it started (a shim such as Scoop's godot.CMD runs Godot as its child)."""
    if os.name == 'nt':
        subprocess.run(['taskkill', '/T', '/F', '/PID', str(p.pid)], capture_output=True)
    p.kill()
    p.wait()


if __name__ == '__main__':
    main()
