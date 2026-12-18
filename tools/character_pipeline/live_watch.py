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

The base is watched too: the base file watch.json names ('base': the add-on's open base file), else the one
the build uses (base_mesh.active_file), else the scripted base. When it changes (a save, another file, or
start data made on another base), the new base is published within seconds, with the garments as they were
if its vertices and faces are the old ones (each binds to the base's triangles, so it shows on the new shape
at once, fitted for the old one) or without them otherwise. Every garment is then refitted in the
background, one per publish: the files first, then the scripted garments, then the store garments (the
MakeHuman fit onto the base about 16 s, the robe about a minute). A garment file saved meanwhile goes
first. Measured 2026-12-15 on a 4013-vertex base: the base in 2.2 s, everything refitted in about 3
minutes. A base file breaking the contract is an error state (its check's lines in the log), the last good
base staying on screen.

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


def signature(path):
    """(path, when it last changed, size, file id), None when it is not there. A save changes the time; a
    file copied over another (shutil.copyfile, Explorer) keeps its source's modified time on Windows, but is
    a new file: its id, and its creation time (st_ctime there; on POSIX the last change of its entry)."""
    try:
        st = os.stat(path)
    except OSError:
        return None
    return (os.path.normcase(os.path.abspath(path)), max(st.st_mtime, st.st_ctime), st.st_size, st.st_ino)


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
        self.seen = {}
        self.paths = {}  # source name -> file, from sources()
        self.queue = []  # (kind, name) still to refit onto a changed base: file, scripted, store
        self.parked = {}  # name -> index entry of a garment off the preview until it is refitted
        self.scripted = None  # name -> (role, layer, points, faces): authored.garments on this base
        self.store_ready = False  # the store garments carried onto this base (ex.carry_store)
        self.refitted_all = False  # the job converting now is the last of a change of base's queue
        self.base_error = ''  # the watched base failed to load (the queue waits for a good save)
        self.base_path = self.watched_base()
        self.base_sig = self.base_signature(self.base_path)
        try:
            self.drv, self.kit, self.tb, self.base, self.fams, self.poses = ex.setup(self.base_path)
        except ValueError as e:
            # a base file breaking the contract: the scripted base until it is fixed (each save is tried)
            print(f'watch: {e}; showing the scripted base until it is fixed')
            self.base_path = None
            self.drv, self.kit, self.tb, self.base, self.fams, self.poses = ex.setup(None)
        self.converted = {g['key']: ex.read_base(start, g, self.index['files']) for g in self.index['garments']}
        # start data made on another base: its garments are shown refitted (run() starts with a rebase)
        made_on = self.index['test_base'].get('base_stamp', 'scripted')
        self.rebase_on_start = made_on != ex.base_mesh.stamp(self.base_path)
        print(f'watch: ready in {time.time() - t:.1f} s, {len(self.converted)} garments from {start}')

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

    # ---- the base

    def watch_list(self) -> dict:
        """<live dir>/watch.json ({} when there is none or it is being written)."""
        try:
            with open(os.path.join(self.live, 'watch.json')) as f:
                return json.load(f)
        except (OSError, ValueError):
            return {}

    def watched_base(self) -> str | None:
        """The base the preview shows: the base file watch.json names ('base', written by the add-on for a
        base file open there), else the one the build uses; None for the scripted base."""
        named = self.watch_list().get('base')
        if named and os.path.exists(named):
            return named
        return ex.base_mesh.active_file()

    @staticmethod
    def base_signature(path):
        return None if path is None else signature(path)

    def base_changed(self) -> bool:
        """Whether the watched base is another file, or its file was saved since (settled)."""
        path = self.watched_base()
        sig = self.base_signature(path)
        if sig is not None and time.time() - sig[1] < SETTLE_S:
            return False
        if (path, sig) == (self.base_path, self.base_sig):
            return False
        self.base_path, self.base_sig = path, sig
        return True

    def same_topology(self, tb) -> bool:
        """Whether base dict tb has the published base's vertices and faces in the same order: then every
        garment's binding (triangle, barycentrics, offset in the triangle's frame) and its per-face masks
        still apply to it, and the garments show on the new shape at once, fitted for the old one."""
        old = self.index['test_base']
        files = self.index['files']

        def arr(name):
            f = files.get(name)
            if f is None:
                return None
            return np.fromfile(os.path.join(self.folder, name + '.bin'), f['dtype']).reshape(f['shape'])
        old_f, old_keep = arr('tb_F'), arr('tb_keep')
        return (old_f is not None and old_keep is not None
                and int(old['n_vis']) == int(tb['n_vis']) and old.get('host', 'driver') == tb['host']
                and np.array_equal(old_f, tb['F_extra']) and np.array_equal(old_keep != 0, tb['body_keep']))

    def rebase(self):
        """Shows the watched base at once (a few seconds), then queues every garment to be refitted onto it,
        the open and drop folder's files first, the scripted garments next, the store garments last (the
        robe takes about a minute). A base of the same topology shows the garments right away with their old
        fit; otherwise each comes back as it is refitted."""
        t0 = time.time()
        tee = Tee(sys.stdout)
        self.stop_qa()
        label = os.path.basename(self.base_path) if self.base_path else 'the scripted base'
        self.write_state(status='converting', changed=['base'], log=[f'reading {label}'], qa=None)
        try:
            with contextlib.redirect_stdout(tee):
                tb = ex.base_mesh.load(self.drv, self.kit, self.base_path)
                tb, base, fams, poses = ex.on_base(self.drv, self.kit, tb)
        except Exception as e:
            # the last good base stays on screen; refitting onto it would be thrown away once this one is
            # fixed, so the queue waits (garment saves still show, on the last good base)
            if isinstance(e, ValueError):
                tee.lines.append(str(e))  # the contract check: its lines are above
            else:
                tee.lines += traceback.format_exc().splitlines()
                print('\n'.join(tee.lines[-12:]))
            self.base_error = f'{label} breaks the contract or failed to load: the last good base is shown'
            self.write_state(status='error', log=tee.lines[-LOG_LINES:], seconds=time.time() - t0)
            return
        self.base_error = ''
        same = self.same_topology(tb)
        index = copy.deepcopy(self.index)
        files, arrays = index['files'], {}

        def put(n, a, dtype):
            a = np.ascontiguousarray(np.asarray(a, dtype=dtype))
            arrays[n] = a
            files[n] = {'dtype': np.dtype(dtype).name, 'shape': list(a.shape)}
        for n in [n for n in files if n.startswith(('tb_', 'tbf'))]:
            del files[n]
        index['test_base'] = ex.write_test_base(put, tb, ex.base_mesh.stamp(self.base_path))
        self.tb, self.base, self.fams, self.poses = tb, base, fams, poses
        self.scripted, self.store_ready = None, False
        if not same:
            # bindings to the old base's triangles mean nothing on this one: off the preview until refitted
            for g in index['garments']:
                self.parked[g['name']] = g
                self.converted.pop(g['key'], None)
                for n in [n for n in files if self.of_key(n, g['key'])]:
                    del files[n]
            index['garments'] = []
        everything = list(index['garments']) + list(self.parked.values())
        files_first = sorted({g['source'] for g in everything if self.kind(g) == 'file'} | set(self.sources()))
        self.queue = ([('file', n) for n in files_first]
                      + [('scripted', g['name']) for g in everything if self.kind(g) == 'scripted']
                      + [('store', g['name']) for g in everything if self.kind(g) == 'store'])
        out = self.publish(index, arrays)
        secs = time.time() - t0
        how = ('the garments are shown with their old fit while each is refitted' if same else
               'its topology differs from the last one, so each garment comes back as it is refitted')
        print(f'watch: published {os.path.basename(out)} (base {label}) in {secs:.1f} s; {how}')
        self.write_state(version=self.version, dir=out.replace('\\', '/'), status='ready', changed=['base'],
                         outfits=[], log=tee.lines[-LOG_LINES:], seconds=secs, qa=None,
                         summary=[f'base: {label}, {len(tb["F_extra"])} triangles; {how}'] + self.pending_lines(),
                         pending=[name for _, name in self.queue])

    @staticmethod
    def kind(g) -> str:
        """Where a garment comes from: 'file' (modeled, a .blend), 'scripted' (authored.py), or 'store'."""
        if str(g.get('source', '')).lower().endswith('.blend'):
            return 'file'
        return 'scripted' if g.get('source') == 'authored on the test base' else 'store'

    @staticmethod
    def of_key(n, key) -> bool:
        """Whether array n belongs to garment key (its own, or a layer pair it is in)."""
        return (n.startswith(key + '_') or n.endswith('_' + key)) and not n.startswith(('tb_', 'tbf'))

    def pending_lines(self) -> list:
        if self.base_error:
            return [f'base: {self.base_error}']
        if not self.queue:
            return []
        names = [n for _, n in self.queue]
        return [f'refitting onto the base: {len(names)} to go ({", ".join(names[:6])}'
                + (', ...)' if len(names) > 6 else ')')]

    def refit(self, kind, name):
        """One queued garment refitted onto the base: a scripted garment made anew on it, or a store garment
        carried onto it (the MakeHuman fit, once per base). Returns (index, arrays, [name])."""
        index = copy.deepcopy(self.index)
        files, garments = index['files'], index['garments']
        arrays = {}

        def put(n, a, dtype):
            a = np.ascontiguousarray(np.asarray(a, dtype=dtype))
            arrays[n] = a
            files[n] = {'dtype': np.dtype(dtype).name, 'shape': list(a.shape)}
        old = next((g for g in garments if g['name'] == name), None) or self.parked.get(name)
        if old is None:
            return index, arrays, []
        key = old['key']
        for n in [n for n in files if self.of_key(n, key)]:
            del files[n]
        for g in garments:
            for d in ('under', 'over'):
                g[d] = {k: v for k, v in g.get(d, {}).items() if k != key}
            if 'lift_left' in g:
                g['lift_left'] = {k: v for k, v in g['lift_left'].items() if k != name}
        if kind == 'scripted':
            if self.scripted is None:
                self.scripted = {n: (role, layer, P, F) for n, role, layer, P, F in ex.authored.garments(self.base)}
            if name not in self.scripted:
                return index, arrays, []
            role, layer, P, Fg = self.scripted[name]
            print(name, '(authored on the base)')
            cv = ex.garment_convert.convert_garment(P, Fg, layer, self.base, self.fams, poses=self.poses)
            ex.write_base(put, key, cv)
            rec = ex.record(name, 'authored on the test base', role, layer, key, cv)
        else:
            if not self.store_ready:
                ex.carry_store(self.kit, self.base)
                self.store_ready = True
            refit = ex.store_trim if old.get('trim_of') else ex.store_garment
            rec, cv = refit(put, key, old['source'], self.kit.assets[old['source']], self.base, self.fams,
                            self.poses)
        rec['under'], rec['over'] = {}, {}
        self.converted[key] = cv
        self.parked.pop(name, None)
        at = next((i for i, g in enumerate(garments) if g['name'] == name), None)
        if at is None:
            garments.append(rec)
        else:
            garments[at] = rec
        ex.layer_pairs(put, garments, self.converted, self.present_outfits(index), self.base, self.fams,
                       self.poses, involving={name})
        ex.crossings(rec, cv, self.base)
        return index, arrays, [name]

    @staticmethod
    def present_outfits(index) -> dict:
        """The index's outfits with only the garments it has (a parked one is off the preview)."""
        have = {g['name'] for g in index['garments']}
        return {f: [n for n in ns if n in have] for f, ns in index['outfits'].items()}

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
            sig = signature(path)
            if sig is None or now - sig[1] < SETTLE_S:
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
            self.seen[name] = signature(path)
            if have.get(name) != {ex.stamp(name, path)}:
                out.append(name)
        out += [name for name in have if name not in self.seen]
        return out

    def convert(self, name, kind='file'):
        """Converts a garment file (kind 'file') or refits a queued garment ('scripted', 'store') and
        publishes. The QA tool runs on the changed outfits, or on every outfit once a change of base has
        been refitted entirely (not while garments are still queued)."""
        t0 = time.time()
        tee = Tee(sys.stdout)
        self.stop_qa()
        self.write_state(status='converting', changed=[name], log=[f'converting {name}'], qa=None,
                         pending=[n for _, n in self.queue])
        try:
            with contextlib.redirect_stdout(tee):
                index, arrays, changed = self._convert(name) if kind == 'file' else self.refit(kind, name)
        except Exception:
            tee.lines += traceback.format_exc().splitlines()
            print('\n'.join(tee.lines[-12:]))
            self.write_state(status='error', log=tee.lines[-LOG_LINES:], seconds=time.time() - t0)
            return
        out = self.publish(index, arrays)
        fits = sorted({o for o, names in index['outfits'].items() if set(names) & set(changed)})
        if self.refitted_all:
            fits = sorted(f for f, ns in self.present_outfits(index).items() if ns)
        secs = time.time() - t0
        print(f'watch: published {os.path.basename(out)} ({", ".join(changed) or "removed"}) in {secs:.1f} s')
        summary = self.summary(index, changed, tee.lines) or [f'{name}: no garments in it now']
        self.write_state(version=self.version, dir=out.replace('\\', '/'), status='ready', changed=changed,
                         outfits=fits, log=tee.lines[-LOG_LINES:], seconds=secs, qa=None,
                         summary=self.pending_lines() + summary, pending=[n for _, n in self.queue])
        if not self.queue:
            self.start_qa(out, fits)
            self.refitted_all = False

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
        # garments of this file off the preview after a change of base come back under their keys
        for n in [n for n, g in self.parked.items() if g.get('source') == file and n not in names]:
            del self.parked[n]
        used = {int(g['key'][3:]) for g in garments} | {int(g['key'][3:]) for g in self.parked.values()}
        for gname, role, layer, P, Fg, fits, _, opts in loaded:
            prev = by_name.get(gname) or self.parked.pop(gname, None)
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
        ex.layer_pairs(put, garments, self.converted, self.present_outfits(index), self.base, self.fams,
                       self.poses, involving=set(names))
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
        if version != self.version:
            return
        if not os.path.exists(report):
            print('watch: the QA tool ended without a report (the project not imported?)')
            self.write_state(qa={'failed': True})
            return
        r = json.load(open(report))
        rows = [{'family': row['family'], 'outfit': row['outfit'],
                 'poses': {p: [v['poke'], v['through'], v['hole']] for p, v in row['poses'].items()}}
                for row in r['rows']]
        self.write_state(qa={'rows': rows, 'over': r['over'], 'budget': r['budget']})
        print(f"watch: QA {'passed' if not r['over'] else 'OVER in %d places' % len(r['over'])}")

    def run(self):
        if self.rebase_on_start:
            self.changed_files()  # every file is refitted by the rebase's queue: none counts as changed
            self.rebase()
        else:
            for name in self.stale_on_start():
                self.convert(name)
        if self.version == 0:
            self.write_state(status='ready', dir=self.folder.replace('\\', '/'))
        print('watch: watching', authoring.GARMENTS)
        while not os.path.exists(os.path.join(self.live, 'stop')):  # live.py's request (the QA run stops too)
            if self.base_changed():
                self.rebase()
                continue
            changed = self.changed_files()
            for name in changed:
                self.queue = [job for job in self.queue if job != ('file', name)]
                self.convert(name)
            if not changed and self.queue and not self.base_error:
                kind, name = self.queue.pop(0)
                self.refitted_all = not self.queue
                self.convert(name, kind)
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
