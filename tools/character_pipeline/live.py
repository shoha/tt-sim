"""The live loop: save a garment in Blender, see it on every family in the game's renderer moments later.

    python tools/character_pipeline/live.py [--outfit <name>] [--project <godot project>] [--data <slice data dir>]
                                            [--file <.blend> ...]

The Blender add-on (blender_addon/tt_garments) starts the same Session from a button; this command is
the same thing without it. A session is two processes, stopped together when the preview window closes
(or on Ctrl+C, or from the add-on):
1. the watcher (live_watch.py, in Blender, in the background): converts each garment file when it is
   saved and publishes the slice with it under the live folder. It watches the drop folder
   (authoring.GARMENTS, tools/character_pipeline/garments/*.blend: what the build takes) and the work in
   progress the session names (--file, or the add-on's open file), and at start converts files changed
   since the installed assets were built. It watches the base too (--base, or the add-on's open base file,
   else base/base.blend): a save shows the new base in seconds and refits every garment in the background;
2. the preview (the project's tools/garment_preview.gd): a lineup of every family wearing the outfit, in the
   game's figure shader and light, rebuilt whenever the watcher publishes, with the conversion's report and
   the QA tool's counts for that outfit.

The starting data is the installed assets (<project>/assets/driver_slice); nothing is installed: when a
garment is done, it goes into the drop folder and the build (build_slice.py) puts it through the QA gate.
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from build_slice import PROJECT, BLENDER_DEFAULT, tool  # noqa: E402

STOP_WAIT_S = 5.0  # the watcher's time to stop on its own (and its QA run) before it is killed
LIVE = os.path.join(tempfile.gettempdir(), 'driver_slice_live').replace('\\', '/')


class Session:
    """The watcher and the preview, started together and stopped together. With logs=True their output
    goes to watch.log and preview.log in the live folder, and on Windows they open no console window
    (the add-on's case); otherwise it goes to this process's console."""

    def __init__(self, project=PROJECT, data='', outfit='', size='1600x900', shot=None, files=(),
                 blender=None, godot=None, logs=False, base=None):
        self.live = LIVE
        shutil.rmtree(self.live, ignore_errors=True)
        os.makedirs(self.live, exist_ok=True)
        for leftover in ('current.json', 'watch.json', 'stop'):  # a folder a log kept open could not go
            try:
                os.remove(os.path.join(self.live, leftover))
            except OSError:
                pass
        self.watch(files, base)
        data = data or os.path.join(project, 'assets', 'driver_slice')
        blender = blender or tool('blender', BLENDER_DEFAULT)
        godot = godot or tool('godot')
        if not godot:
            raise FileNotFoundError('Godot was not found: put it on PATH or set GODOT')
        flags = subprocess.CREATE_NO_WINDOW if logs and os.name == 'nt' else 0
        self._logs = [open(os.path.join(self.live, n), 'w') for n in ('watch.log', 'preview.log')] if logs else []
        out = self._logs or [None, None]
        self.watcher = subprocess.Popen(
            [blender, '-b', '--factory-startup', '--python', os.path.join(HERE, 'live_watch.py'),
             '--', self.live, data, godot, project],
            cwd=HERE, stdout=out[0], stderr=subprocess.STDOUT if logs else None, creationflags=flags)
        args = ['live=' + self.live, 'size=' + size] + (['outfit=' + outfit] if outfit else []) + list(shot or [])
        try:
            self.view = subprocess.Popen(
                [godot, '--path', project, '--script', 'res://tools/garment_preview.gd', '--'] + args,
                stdout=out[1], stderr=subprocess.STDOUT if logs else None, creationflags=flags)
        except OSError:
            self.view = None
            self.stop()
            raise

    def watch(self, files, base=None):
        """Names the work-in-progress files the watcher shows besides the drop folder's (replacing the list),
        and the base file it shows them on (None: the one the build uses, base_mesh.active_file)."""
        tmp = os.path.join(self.live, 'watch.json.tmp')
        with open(tmp, 'w') as f:
            json.dump({'files': [os.path.abspath(p).replace('\\', '/') for p in files],
                       'base': os.path.abspath(base).replace('\\', '/') if base else None}, f)
        os.replace(tmp, os.path.join(self.live, 'watch.json'))

    def state(self) -> dict:
        """The watcher's current.json ({} before it writes one)."""
        try:
            with open(os.path.join(self.live, 'current.json')) as f:
                return json.load(f)
        except (OSError, ValueError):
            return {}

    def running(self) -> bool:
        """Both processes are up (the preview window closed, or the watcher failed, ends the session)."""
        return bool(self.view and self.view.poll() is None and self.watcher.poll() is None)

    def stop(self):
        if self.view and self.view.poll() is None:
            stop_tree(self.view)
        # the watcher stops its QA run on the way out; asked first, then stopped
        try:
            open(os.path.join(self.live, 'stop'), 'w').close()
        except OSError:
            pass
        try:
            self.watcher.wait(timeout=STOP_WAIT_S)
        except subprocess.TimeoutExpired:
            stop_tree(self.watcher)
        for f in self._logs:
            f.close()
        self._logs = []


def stop_tree(p):
    """Stops a process and what it started (a shim such as Scoop's godot.CMD runs Godot as its child)."""
    if os.name == 'nt':
        subprocess.run(['taskkill', '/T', '/F', '/PID', str(p.pid)], capture_output=True,
                       creationflags=subprocess.CREATE_NO_WINDOW)
    p.kill()
    p.wait()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--outfit', default='')
    ap.add_argument('--project', default=PROJECT)
    ap.add_argument('--data', default='')
    ap.add_argument('--size', default='1600x900', help='the preview window, WxH')
    ap.add_argument('--file', action='append', default=[], help='a work-in-progress .blend to show too')
    ap.add_argument('--base', default=None, help='a base file to show the garments on, refitted as it is saved '
                                                 '(default: the one the build uses, base/base.blend)')
    ap.add_argument('--shot', nargs='*', metavar='ARG',
                    help='a smoke test: the preview saves one picture and quits, e.g. --shot shot=a.png '
                         'shot_version=2 pose=3 (garment_preview.gd)')
    a = ap.parse_args()
    s = Session(a.project, a.data, a.outfit, a.size, a.shot, a.file, base=a.base)
    print(f'live: watching {os.path.join(HERE, "garments")}{" and " + ", ".join(a.file) if a.file else ""}; '
          f'publishing to {s.live}')
    try:
        s.view.wait()
    except KeyboardInterrupt:
        pass
    finally:
        s.stop()
        print('live: stopped')


if __name__ == '__main__':
    main()
