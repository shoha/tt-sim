"""The slice's build: export, check, install. The assets reach the game only when the garment QA passes.

    python tools/character_pipeline/build_slice.py <out dir> [--project <godot project>] [--skip-export] [--force]

The project defaults to the tt-sim checkout this file is in.

1. export_slice.py in Blender writes the arrays and slice.json to <out dir> (--skip-export: check what is
   already there);
2. the project's tools/driver_slice_qa.gd checks that folder (data=<out dir>) with its BUDGET: every outfit
   on every family, at rest and in four held poses, no figure over the most of a defect the outfits that
   render clean show. The counts go to <out dir>/qa.json;
3. on a pass the folder replaces <project>/assets/driver_slice (files the new export no longer writes are
   removed; Godot's .import sidecars stay). Over budget, nothing is installed and the exit code is 1
   (--force installs anyway, for work in progress).

Blender and Godot are found on PATH, else BLENDER / GODOT in the environment, else Blender's default folder.
"""
import argparse
import json
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT = os.path.normpath(os.path.join(HERE, '..', '..')).replace('\\', '/')  # the checkout this sits in
BLENDER_DEFAULT = 'C:/Program Files/Blender Foundation/Blender 5.3/blender.exe'
SELF_CROSSINGS_NOTE = 10  # the authored garments cross themselves in 0-4 pairs, simplification's own slivers


def tool(name, default=None):
    return os.environ.get(name.upper()) or shutil.which(name) or default


def install(out, assets):
    new = set(os.listdir(out)) - {'qa.json'}
    for f in os.listdir(assets):
        if not f.endswith('.import') and f not in new:
            os.remove(os.path.join(assets, f))
    for f in new:
        shutil.copyfile(os.path.join(out, f), os.path.join(assets, f))
    return len(new)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('out')
    ap.add_argument('--project', default=PROJECT)
    ap.add_argument('--skip-export', action='store_true')
    ap.add_argument('--force', action='store_true')
    a = ap.parse_args()
    out = os.path.abspath(a.out).replace('\\', '/')
    os.makedirs(out, exist_ok=True)
    if not a.skip_export:
        blender = tool('blender', BLENDER_DEFAULT)
        r = subprocess.run([blender, '-b', '--factory-startup', '--python', os.path.join(HERE, 'export_slice.py'),
                            '--', out], cwd=HERE)
        if r.returncode != 0 or not os.path.exists(os.path.join(out, 'slice.json')):
            sys.exit('build: the export failed')
    godot = tool('godot')
    report = out + '/qa.json'
    r = subprocess.run([godot, '--headless', '--path', a.project, '--script', 'res://tools/driver_slice_qa.gd',
                        '--', 'data=' + out, 'budget', 'json=' + report], capture_output=True, text=True)
    for line in r.stdout.splitlines():
        if line.startswith('QA|'):
            print(line)
    if r.returncode not in (0, 1) or not os.path.exists(report):
        print(r.stderr[-2000:])
        sys.exit('build: the QA run failed')
    # garments authored with their own sheets passing through each other: shown, for the author to fix (the
    # converter cannot: garment_convert.self_crossings), not gated
    for g in json.load(open(out + '/slice.json'))['garments']:
        if g.get('self_crossings', 0) > SELF_CROSSINGS_NOTE:
            print(f"build: {g['name']} crosses itself in {g['self_crossings']} face pairs (fix at the source)")
    passed = not json.load(open(report))['over']
    if not passed and not a.force:
        sys.exit('build: over the QA budget, not installed (fix the asset, or --force)')
    n = install(out, os.path.join(a.project, 'assets', 'driver_slice'))
    print('build: installed %d files%s' % (n, '' if passed else ' (over budget, forced)'))


if __name__ == '__main__':
    main()
