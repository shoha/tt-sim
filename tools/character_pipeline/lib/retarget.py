"""Rotation-only retargeting by world deltas, with a rest-pose alignment per bone.

Source: world matrices per bone (Blender world, Z up, figure facing -Y) for the rest pose and each frame.
Target: a family Shape (kit frame). For bone b:
    Rw_b(t) = C (Ws_b(t) Ws_b(rest)^-1) C^T  @  D_b
where C maps Blender to the kit frame and D_b is the smallest rotation taking the target's rest bone
direction onto the source's rest bone direction (the source rests in a T-pose, the driver in an A-pose).
The pelvis translation is the source's, scaled by the ratio of pelvis heights.
"""
from __future__ import annotations

import numpy as np

import cd

C = np.array([[1.0, 0, 0], [0, 0, 1.0], [0, -1.0, 0]])  # Blender (x, y, z) -> kit (x, z, -y)


def ortho(M: np.ndarray) -> np.ndarray:
    U, _, Vt = np.linalg.svd(M)
    R = U @ Vt
    if np.linalg.det(R) < 0:
        U[:, -1] *= -1; R = U @ Vt
    return R


def min_rot(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    a = a / np.linalg.norm(a); b = b / np.linalg.norm(b)
    v = np.cross(a, b); c = float(a @ b)
    if c < -0.9999:
        p = np.cross(a, [1.0, 0, 0]) if abs(a[0]) < 0.9 else np.cross(a, [0, 1.0, 0])
        p /= np.linalg.norm(p)
        return 2 * np.outer(p, p) - np.eye(3)
    K = np.array([[0, -v[2], v[1]], [v[2], 0, -v[0]], [-v[1], v[0], 0]])
    return np.eye(3) + K + K @ K / (1 + c)


def axis_angle(axis, ang):
    a = np.asarray(axis, float); a /= np.linalg.norm(a)
    K = np.array([[0, -a[2], a[1]], [a[2], 0, -a[0]], [-a[1], a[0], 0]])
    return np.eye(3) + np.sin(ang) * K + (1 - np.cos(ang)) * K @ K


class Source:
    def __init__(self, npz_path: str):
        d = np.load(npz_path)
        self.names = [str(n) for n in d['names']]
        self.idx = {n.lower(): i for i, n in enumerate(self.names)}
        self.rest = d['rest']
        self.clips = {k[5:]: d[k] for k in d.files if k.startswith('clip_')}
        self.rest_rot = np.array([ortho(m[:3, :3]) for m in self.rest])

    def src_index(self, bone: str) -> int | None:
        return self.idx.get(bone.lower())

    def pelvis_height(self) -> float:
        return float(self.rest[self.idx['pelvis'], 2, 3])


class Retarget:
    CHAIN_ROOTS = ('upperarm_l', 'upperarm_r', 'thigh_l', 'thigh_r')

    def __init__(self, src: Source, shape: cd.Shape, align: str = 'chain'):
        """align 'bone': every bone's rest direction is turned onto the source's (imposes the source's
        anatomy: its clavicle, elbow and wrist angles). 'chain': only the pose-defining bones (upper
        arms, thighs) are turned, and their descendants inherit the same turn, so the target keeps its
        own clavicles, elbows, wrists and spine."""
        self.src, self.shape = src, shape
        drv = shape.drv
        nb = len(drv.bones)
        self.map = [src.src_index(b if b != 'Root' else 'root') for b in drv.bones]
        self.D = np.tile(np.eye(3), (nb, 1, 1))
        for i in drv.order:
            s = self.map[i]
            name = drv.bones[i]
            own = s is not None and name != 'Root' and (align == 'bone' or name in self.CHAIN_ROOTS)
            if own:
                src_dir = C @ src.rest_rot[s][:, 1]  # Blender bones point along local +Y
                tgt_dir = shape.T[i] - shape.H[i]
                if np.linalg.norm(tgt_dir) > 1e-6:
                    self.D[i] = min_rot(tgt_dir, src_dir)
            elif align == 'chain' and drv.parents[i] >= 0 and drv.bones[drv.parents[i]] not in ('Root', 'pelvis', 'spine_01', 'spine_02', 'spine_03'):
                self.D[i] = self.D[drv.parents[i]]
        p = drv.index['pelvis']
        self.hip_ratio = shape.H[p, 1] / src.pelvis_height()  # thigh-joint heights measured slightly worse

    def frame(self, clip: str, t: int, extra: dict | None = None):
        """World delta rotations (nb,3,3) and pelvis translation for one frame.
        extra: bone -> rotation premultiplied onto that bone and its descendants (the correction layer)."""
        src, drv = self.src, self.shape.drv
        W = src.clips[clip][t]
        nb = len(drv.bones)
        Rw = np.zeros((nb, 3, 3))
        for i in drv.order:
            s = self.map[i]
            if s is None:
                Rw[i] = Rw[drv.parents[i]] if drv.parents[i] >= 0 else np.eye(3)
                continue
            delta = ortho(W[s][:3, :3]) @ src.rest_rot[s].T
            Rw[i] = C @ delta @ C.T @ self.D[i]
        if extra:
            for i in drv.order:
                # find the nearest ancestor-or-self carrying a correction
                j = i
                while j >= 0 and drv.bones[j] not in extra:
                    j = drv.parents[j]
                if j >= 0:
                    Rw[i] = extra[drv.bones[j]] @ Rw[i]
        p = src.idx['pelvis']
        tr = C @ (W[p][:3, 3] - src.rest[p][:3, 3]) * self.hip_ratio
        return Rw, tr

    def frames(self, clip: str) -> int:
        return len(self.src.clips[clip])
