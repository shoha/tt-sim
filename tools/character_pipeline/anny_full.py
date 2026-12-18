"""Writes data/anny_full.npz: Anny's neutral body in its full-resolution toeless topology (notoes: 12272
vertices, 12250 quads and 40 triangles, one closed surface), the start of a base file modeled from Anny
(base_mesh.py -- write-anny).

    <python with anny 0.6.2> -W ignore tools/character_pipeline/anny_full.py

Needs the `anny` package (NAVER LABS Europe, Apache 2.0, MakeHuman's CC0 assets; THIRD_PARTY_LICENSES.md),
which the pipeline itself does not: install it in a venv of its own, as the research spike did
(docs/research/2026-12-01-avatars/spikes/anny/NOTES.md, "Setup"). The parameters are the driver's
(that spike's anny_gen.py NEUTRAL), so this is the driver's own body before its topology was collapsed:
measured 2026-12-18, bone heads identical and the surface a median 1.2 mm, at most 1.2 cm (the ears)
off the driver's. Written in the kit frame with the driver's floor offset (cd.FLOOR).
"""
import os
import sys

import numpy as np
import anny

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, 'lib'))
import cd  # noqa: E402

OUT = os.path.join(HERE, 'data', 'anny_full.npz')
NEUTRAL = {"gender": 0.5, "age": 0.67, "muscle": 0.5, "weight": 0.5, "height": 0.5, "proportions": 0.5}
TOPOLOGY = 'notoes'


def main() -> None:
    m = anny.Anny(topology=TOPOLOGY, rig='game_engine', local_changes='none', extrapolate_phenotypes=True)
    r = m(phenotype_kwargs=NEUTRAL)
    a = r['rest_vertices'][0].cpu().numpy()
    V = np.stack([a[:, 0], a[:, 2] + cd.FLOOR, -a[:, 1]], axis=1)  # Anny (Z up, front -Y) to the kit frame
    obj = os.path.join(os.path.dirname(anny.__file__), 'data', 'topology', TOPOLOGY + '.obj')
    polys = [[int(t.split('/')[0]) - 1 for t in ln.split()[1:]] for ln in open(obj) if ln.startswith('f ')]
    assert max(max(p) for p in polys) < len(V), 'the topology file does not match the model'
    np.savez_compressed(OUT, V=V.astype(np.float32), P=np.concatenate(polys).astype(np.int32),
                        C=np.array([len(p) for p in polys], np.int8))
    print(f'wrote {OUT}: {len(V)} vertices, {len(polys)} faces, {np.ptp(V[:, 1]):.3f} m tall')


if __name__ == '__main__':
    main()
