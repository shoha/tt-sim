"""The live loop's watcher (in Blender's Python): converts each garment file of the drop folder
(authoring.GARMENTS), and the work in progress <live dir>/watch.json names, as it is saved, and publishes the
slice with that garment in it, for the preview (tools/garment_preview.gd in the project) to show on every
family. Started by live.py's Session. A garment in no outfit is shown alone, in an outfit '<name> (alone)'
made in the live index only.

    blender -b --factory-startup --python live_watch.py -- <live dir> <start data dir> [<godot> <project>]

The shared state (the base on every family, the pose bank) is built once; the slice's other garments are
read back from the start data (the installed assets), not converted again. On a change only that file's
garments are converted, and only the layer pairs they are in are measured again, so a save shows in about
the time one garment's conversion takes.

Each publish is a folder <live dir>/vNNNN holding a whole slice (unchanged arrays hard-linked from the
previous one), and <live dir>/current.json names the newest, with the watcher's status, the conversion's
log and, once the QA tool has run on the changed garments' outfits, its counts. With a Godot and project
given, the QA tool (tools/driver_slice_qa.gd) runs after each publish, in the background.
"""
import contextlib
import copy
import io
import json
import os
import shutil
import subprocess
import sys
import time
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import export_slice as ex  # noqa: E402
from export_slice import np, authoring  # noqa: E402

POLL_S = 0.3
SETTLE_S = 0.4  # a file must keep its size and time this long (a save in progress is not read)
KEEP = 4  # versions kept on disk (the preview may still be reading the one before the newest)
LOG_LINES = 60


class Tee(io.TextIOBase):
    def __init__(self, out):
        self.out, self.lines, self._part = out, [], ''

    def write(self, s):
        self.out.write(s)
        self.out.flush()
        self._part += s
        *done, self._part = self._part.split('\n')
        self.lines.extend(done)
        return len(s)


class Watcher:
    def __init__(self, live, start, godot=None, project=None):
        self.live, self.godot, self.project = live, godot, project
        self.version = 0
        self.qa = None  # (process, json path, version)
        self.state = {'version': 0, 'dir': start, 'status': 'starting', 'changed': [], 'outfits': [],
                      'log': [], 'qa': None, 'seconds': 0.0}
        self.write_state()
        t = time.time()
        self.folder = start
        self.index = json.load(open(os.path.join(start, 'slice.json')))
        made_on = self.index['test_base'].get('base_stamp', 'scripted')
        if made_on != ex.base_mesh.stamp():
            # its garments were converted on another base, and fit this one only by chance
            now = ex.base_mesh.active_file() or 'the scripted base'
            self.write_state(status='error', log=[f'{start} was built on another base than {now}: run the '
                                                  'build (build_slice.py) first'])
            raise SystemExit(f'watch: {start} was built on another base than {now}: run build_slice.py first')
        self.drv, self.kit, self.tb, self.base, self.fams, self.poses = ex.setup()
        self.converted = {g['key']: ex.read_base(start, g, self.index['files']) for g in self.index['garments']}
        print(f'watch: ready in {time.time() - t:.1f} s, {len(self.converted)} garments from {start}')
        self.seen = {}
        self.paths = {}  # source name -> file, from sources()

    # ---- publishing

    def write_state(self, **kw):
        self.state.update(kw)
        tmp = os.path.join(self.live, 'current.json.tmp')
        with open(tmp, 'w') as f:
            json.dump(self.state, f, indent=1)
        os.replace(tmp, os.path.join(self.live, 'current.json'))

    def publish(self, index, arrays) -> str:
        self.version += 1
        out = os.path.join(self.live, f'v{self.version:04d}')
        os.makedirs(out)
        # the first publish copies the start data (it may be overwritten in place by an install); later ones
        # link to the previous publish, which nothing writes again
        first = self.version == 1
        for name in index['files']:
            if name in arrays:
                continue
            src, dst = os.path.join(self.folder, name + '.bin'), os.path.join(out, name + '.bin')
            if first:
                shutil.copyfile(src, dst)
            else:
                try:
                    os.link(src, dst)
                except OSError:
                    shutil.copyfile(src, dst)
        for name, a in arrays.items():
            a.tofile(os.path.join(out, name + '.bin'))
        with open(os.path.join(out, 'slice.json'), 'w') as f:
            json.dump(index, f, indent=1)
        self.folder, self.index = out, index
        for old in sorted(d for d in os.listdir(self.live) if d.startswith('v'))[:-KEEP]:
            shutil.rmtree(os.path.join(self.live, old), ignore_errors=True)
        return out

    # ---- converting

    def sources(self) -> dict:
        """The files to show, by name (a garment's 'source'): the drop folder's, plus the work in progress
        <live dir>/watch.json lists ({"files": [paths]}, written by the Blender add-on for the file open
        there). A file is known by its name, so the drop folder's wins over another of the same name."""
        out = {os.path.basename(p): p for p in authoring.garment_files()}
        try:
            with open(os.path.join(self.live, 'watch.json')) as f:
                extra = json.load(f).get('files', [])
        except (OSError, ValueError):
            extra = []
        for p in extra:
            if str(p).lower().endswith('.blend') and os.path.basename(p) not in out:
                out[os.path.basename(p)] = p
        return out

    def changed_files(self) -> list:
        """Files saved since last seen (settled), and files whose garments are gone."""
        out = []
        now = time.time()
        self.paths = self.sources()
        present = set()
        for name, path in self.paths.items():
            present.add(name)
            try:
                st = os.stat(path)
            except OSError:
                continue
            sig = (os.path.normcase(os.path.abspath(path)), st.st_mtime, st.st_size)
            if now - st.st_mtime < SETTLE_S:
                continue
            if self.seen.get(name) != sig:
                self.seen[name] = sig
                out.append(name)
        for name in list(self.seen):
            if name not in present:
                del self.seen[name]
                out.append(name)
        return out

    def stale_on_start(self) -> list:
        """Files whose garments the start data lacks or has from an older save (by content hash), and files
        gone from the folder."""
        out = []
        have = {}
        for g in self.index['garments']:
            if 'source_stamp' in g:
                have.setdefault(g['source'], set()).add(g['source_stamp'])
        self.paths = self.sources()
        for name, path in self.paths.items():
            st = os.stat(path)
            self.seen[name] = (os.path.normcase(os.path.abspath(path)), st.st_mtime, st.st_size)
            if have.get(name) != {ex.stamp(name, path)}:
                out.append(name)
        out += [name for name in have if name not in self.seen]
        return out

    def convert(self, name):
        t0 = time.time()
        tee = Tee(sys.stdout)
        self.stop_qa()
        self.write_state(status='converting', changed=[name], log=[f'converting {name}'], qa=None)
        try:
            with contextlib.redirect_stdout(tee):
                index, arrays, changed = self._convert(name)
        except Exception:
            tee.lines += traceback.format_exc().splitlines()
            print('\n'.join(tee.lines[-12:]))
            self.write_state(status='error', log=tee.lines[-LOG_LINES:], seconds=time.time() - t0)
            return
        out = self.publish(index, arrays)
        fits = sorted({o for o, names in index['outfits'].items() if set(names) & set(changed)})
        secs = time.time() - t0
        print(f'watch: published {os.path.basename(out)} ({", ".join(changed) or "removed"}) in {secs:.1f} s')
        self.write_state(version=self.version, dir=out.replace('\\', '/'), status='ready', changed=changed,
                         outfits=fits, log=tee.lines[-LOG_LINES:], seconds=secs, qa=None,
                         summary=self.summary(index, changed, tee.lines) or [f'{name}: no garments in it now'])
        self.start_qa(out, fits)

    def summary(self, index, changed, log) -> list:
        """A few lines per converted garment for the preview: its size, what the intake changed, and what
        the converter left (places a family's skin or an inner garment still shows through at rest)."""
        def places(counts):
            return ', '.join(f'{f} {n}' for f, n in counts.items() if n) or 'none'

        out = []
        for g in index['garments']:
            if g['name'] not in changed:
                continue
            cv = self.converted[g['key']]
            if getattr(cv, 'rigid', False):
                out.append(f"{g['name']}: rigid, carried by {cv.bone}, {len(cv.F)} triangles kept as modeled")
                out.append(f"  vertices inside the body: {places(cv.report.get('inside', {}))}")
                continue
            # its own part of the log: from its header line to the next garment's
            head = f"{g['name']} (modeled on the base"
            start = next((i for i, line in enumerate(log) if line.startswith(head)), len(log))
            end = next((i for i in range(start + 1, len(log)) if log[i] and not log[i].startswith(' ')), len(log))
            notes = []
            if any(line.strip().startswith(f"{g['name']}: Solidify left off") for line in log):
                notes.append('Solidify left off')
            if any('turned: modeled facing the skin' in line for line in log[start:end]):
                notes.append('faces turned outward')
            if cv.report.get('drape'):
                notes.append(f"hangs as a skirt below the crotch ({cv.report['drape']} vertices)")
            out.append(f"{g['name']}: {len(cv.F)} triangles, crosses itself in {g['self_crossings']} face pairs"
                       + (f"; {', '.join(notes)}" if notes else ''))
            out.append(f"  skin still to clear at rest: {places(cv.report.get('corrected', {}))}")
            for inner, left in g.get('lift_left', {}).items():
                out.append(f"  over {inner}, places still to clear: {places(left)}")
        return out

    def _convert(self, file):
        index = copy.deepcopy(self.index)
        files, garments, fits_all = index['files'], index['garments'], index['outfits']
        arrays = {}

        def put(n, arr, dtype):
            a = np.ascontiguousarray(np.asarray(arr, dtype=dtype))
            arrays[n] = a
            files[n] = {'dtype': np.dtype(dtype).name, 'shape': list(a.shape)}

        path = self.paths.get(file) or os.path.join(authoring.GARMENTS, file)
        loaded = authoring.load_file(path) if os.path.exists(path) else []
        names = [g[0] for g in loaded]
        by_name = {g['name']: g for g in garments}
        for n in names:
            if n in by_name and by_name[n].get('source') != file:
                raise ValueError(f"{file}: garment name '{n}' is taken by {by_name[n].get('source')}")
        # what this file had before: its garments' arrays, their layer pairs, their outfit places
        old = [g for g in garments if g.get('source') == file]
        keys = {g['key'] for g in old}
        gone = {g['name'] for g in old} - set(names)
        for n in list(files):
            if any(n.startswith(k + '_b') or n.startswith(k + '_r') or n.endswith('_' + k)
                   or n.startswith(k + '_under_') or n.startswith(k + '_over_') for k in keys):
                del files[n]
        for g in garments:
            for d in ('under', 'over'):
                g[d] = {k: v for k, v in g.get(d, {}).items() if k not in keys}
            g['lift_left'] = {k: v for k, v in g.get('lift_left', {}).items() if k not in names and k not in gone}
        alone = set(index.get('preview_outfits', []))  # outfits made only so the preview shows a garment
        for fit in list(fits_all):
            fits_all[fit] = [n for n in fits_all[fit] if n not in gone and n not in names]
            if fit in alone and not fits_all[fit]:
                del fits_all[fit]
                alone.discard(fit)
        index['garments'] = garments = [g for g in garments if g['name'] not in gone]
        used = {int(g['key'][3:]) for g in garments}
        for gname, role, layer, P, Fg, fits, _, opts in loaded:
            prev = by_name.get(gname)
            key = prev['key'] if prev else f'gar{next(k for k in range(len(used) + 1) if k not in used)}'
            used.add(int(key[3:]))
            print(gname, f'(modeled on the base: {file})')
            cv = ex.convert(P, Fg, layer, opts, self.base, self.fams, self.poses)
            ex.write_base(put, key, cv)
            self.converted[key] = cv
            rec = ex.record(gname, file, role, layer, key, cv, fits, ex.stamp(file, path))
            rec['under'], rec['over'] = {}, {}
            garments[:] = [g for g in garments if g['name'] != gname] + [rec]
            ex.join_outfits(fits_all, gname, fits)
            if not any(gname in ns for ns in fits_all.values()):
                # in no outfit yet: the preview shows it alone (this live index only; the build makes none)
                fits_all[f'{gname} (alone)'] = [gname]
                alone.add(f'{gname} (alone)')
        index['preview_outfits'] = sorted(alone)
        # an outfit a garment made ('name:other') goes with the last garment that declares it
        made = {f.partition(':')[0] for g in old for f in g.get('outfits_declared', []) if ':' in f}
        declared = {f.partition(':')[0] for g in garments for f in g.get('outfits_declared', [])}
        for fit in [f for f, ns in fits_all.items() if not ns or (f in made and f not in declared)]:
            del fits_all[fit]
        ex.layer_pairs(put, garments, self.converted, fits_all, self.base, self.fams, self.poses,
                       involving=set(names))
        for g in garments:
            if g['name'] in names:
                ex.crossings(g, self.converted[g['key']], self.base)
        return index, arrays, names

    # ---- the QA tool, in the background

    def start_qa(self, out, fits):
        if not (self.godot and self.project and fits):
            return
        report = os.path.join(out, 'qa.json')
        cmd = [self.godot, '--headless', '--path', self.project, '--script', 'res://tools/driver_slice_qa.gd',
               '--', 'data=' + out.replace('\\', '/'), 'outfits=' + ','.join(fits), 'budget',
               'json=' + report.replace('\\', '/')]
        try:
            self.qa = (subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL), report,
                       self.version)
        except OSError as e:
            print(f'watch: the QA tool did not start ({e}); previews go on without it')
            self.godot = None
            return
        self.write_state(qa={'running': True})

    def stop_qa(self):
        if self.qa:
            p = self.qa[0]
            if p.poll() is None and os.name == 'nt':
                # the whole tree: a shim (Scoop's godot.CMD) starts Godot as its child, which kill() leaves
                subprocess.run(['taskkill', '/T', '/F', '/PID', str(p.pid)], capture_output=True)
            p.kill()
            p.wait()
            self.qa = None

    def poll_qa(self):
        if not self.qa or self.qa[0].poll() is None:
            return
        _, report, version = self.qa
        self.qa = None
        if version != self.version or not os.path.exists(report):
            return
        r = json.load(open(report))
        rows = [{'family': row['family'], 'outfit': row['outfit'],
                 'poses': {p: [v['poke'], v['through'], v['hole']] for p, v in row['poses'].items()}}
                for row in r['rows']]
        self.write_state(qa={'rows': rows, 'over': r['over'], 'budget': r['budget']})
        print(f"watch: QA {'passed' if not r['over'] else 'OVER in %d places' % len(r['over'])}")

    def run(self):
        for name in self.stale_on_start():
            self.convert(name)
        if self.version == 0:
            self.write_state(status='ready', dir=self.folder.replace('\\', '/'))
        print('watch: watching', authoring.GARMENTS)
        while not os.path.exists(os.path.join(self.live, 'stop')):  # live.py's request (the QA run stops too)
            for name in self.changed_files():
                self.convert(name)
            self.poll_qa()
            time.sleep(POLL_S)


def main(argv):
    sys.stdout.reconfigure(line_buffering=True)  # live.py's console shows each line as it comes
    live, start = argv[0], argv[1]
    godot, project = (argv[2], argv[3]) if len(argv) > 3 else (None, None)
    os.makedirs(live, exist_ok=True)
    w = Watcher(live, start, godot, project)
    try:
        w.run()
    finally:
        w.stop_qa()


if __name__ == '__main__':
    main(sys.argv[sys.argv.index('--') + 1:])
