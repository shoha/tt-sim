#!/usr/bin/env python3
"""Deterministic generator for hand-painted matte gouache hair textures for tt-sim.

Generates (all tracked in Git LFS under assets/materials/):
  - hair_strands_albedo.png  (512x512 RGB, seamlessly tileable gouache lock & bristle brushwork)
  - hair_strands_normal.png  (512x512 RGB, matching sculpted cylindrical lock-ribbon normal map)
  - hair_card_albedo.png     (1024x1024 RGB, alpha-aligned gouache painted lock clusters for hair cards)
  - hair_card_ao_id.png      (1024x1024 RGB: R=lock/root AO, G=lock highlight phase, B=per-lock ID)

Preserves assets/materials/hair_card_alpha.png pixel-for-pixel so every hair-card cutout stays
100% aligned while replacing flat plastic grey strips with painterly storybook gouache locks.
"""

from __future__ import annotations

import math
import os
import numpy as np
from PIL import Image, ImageFilter

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAT_DIR = os.path.join(REPO_ROOT, "assets", "materials")


def _smoothstep(e0: float, e1: float, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - e0) / max(e1 - e0, 1e-8), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def _periodic_noise_2d(
    h: int, w: int, freq_u: int, freq_v: int, rng: np.random.Generator
) -> np.ndarray:
    """Smooth C1 seamlessly tileable 2D value noise on [0, 1]."""
    grid = rng.random((freq_v, freq_u), dtype=np.float64)
    ys = np.linspace(0.0, freq_v, h, endpoint=False)
    xs = np.linspace(0.0, freq_u, w, endpoint=False)
    y0 = np.floor(ys).astype(np.int32) % freq_v
    x0 = np.floor(xs).astype(np.int32) % freq_u
    y1 = (y0 + 1) % freq_v
    x1 = (x0 + 1) % freq_u
    fy = ys - np.floor(ys)
    fx = xs - np.floor(xs)
    sy = fy * fy * (3.0 - 2.0 * fy)
    sx = fx * fx * (3.0 - 2.0 * fx)

    v00 = grid[y0[:, None], x0[None, :]]
    v10 = grid[y0[:, None], x1[None, :]]
    v01 = grid[y1[:, None], x0[None, :]]
    v11 = grid[y1[:, None], x1[None, :]]
    top = v00 * (1.0 - sx[None, :]) + v10 * sx[None, :]
    bot = v01 * (1.0 - sx[None, :]) + v11 * sx[None, :]
    return top * (1.0 - sy[:, None]) + bot * sy[:, None]


def build_tileable_hair_strands(size: int = 512) -> tuple[Image.Image, Image.Image]:
    """Synthesizes seamlessly tileable 512x512 hand-painted gouache hair locks + normal map."""
    rng = np.random.default_rng(20261225)
    u = np.linspace(0.0, 1.0, size, endpoint=False)[None, :]
    v = np.linspace(0.0, 1.0, size, endpoint=False)[:, None]

    # Gentle organic S-wave flow along V (wrapping seamlessly via integer 2*pi harmonics).
    wave_1 = 0.018 * np.sin(2.0 * math.pi * (1.0 * v + 0.13) + 0.6 * np.sin(2.0 * math.pi * u))
    wave_2 = 0.009 * np.sin(2.0 * math.pi * (2.0 * v + 0.41) - 2.0 * math.pi * u)
    wave_3 = 0.005 * (_periodic_noise_2d(size, size, 6, 3, rng) - 0.5)
    u_flow = (u + wave_1 + wave_2 + wave_3) % 1.0

    # 1. Macro lock bundles (5 broad plush painterly gouache lock ribbons across U).
    n_locks = 5
    lock_centers = np.linspace(0.0, 1.0, n_locks, endpoint=False) + rng.uniform(-0.022, 0.022, n_locks)
    lock_widths = rng.uniform(0.115, 0.145, n_locks)
    lock_vals = rng.uniform(0.88, 1.02, n_locks)
    lock_warms = rng.uniform(-0.038, 0.038, n_locks)  # subtle warm/cool pigment shift per lock

    macro_h = np.zeros((size, size), dtype=np.float64)
    macro_val = np.zeros((size, size), dtype=np.float64)
    macro_warm = np.zeros((size, size), dtype=np.float64)
    weight_sum = np.full((size, size), 1e-4, dtype=np.float64)

    for ci, wi, vi_l, warm_l in zip(lock_centers, lock_widths, lock_vals, lock_warms):
        # Periodic angular distance across U
        du = np.abs(((u_flow - ci + 0.5) % 1.0) - 0.5)
        # Rounded cylindrical lock profile (steep warm-dark valley crease, plush rounded crown)
        q = np.clip(1.0 - (du / wi) ** 2, 0.0, 1.0)
        profile = np.power(q, 0.85)
        # Subtle lock pressure undulation along V so strokes taper organically
        v_phase = rng.uniform(0.0, 1.0)
        v_mod = 0.88 + 0.12 * np.sin(2.0 * math.pi * (v + v_phase))
        contrib = profile * v_mod
        # Soft-max blending so neighboring locks carve crisp recessed valleys between them
        w = np.power(np.clip(contrib, 0.0, 1.0), 3.0)
        macro_h = np.maximum(macro_h, contrib)
        macro_val += w * vi_l
        macro_warm += w * warm_l
        weight_sum += w

    macro_val = np.where(weight_sum > 0.01, macro_val / weight_sum, 0.72)
    macro_warm = np.where(weight_sum > 0.01, macro_warm / weight_sum, 0.0)

    # 2. Medium gouache sub-lock brush strokes (28 overlapping strands inside the macro bundles).
    sub_h = np.zeros((size, size), dtype=np.float64)
    sub_val = np.zeros((size, size), dtype=np.float64)
    sub_w = np.full((size, size), 1e-4, dtype=np.float64)
    n_sub = 28
    for i in range(n_sub):
        cu = (i + 0.5) / n_sub + rng.uniform(-0.012, 0.012)
        wu = rng.uniform(0.018, 0.032)
        v_shift = rng.uniform(0.0, 1.0)
        # Individual brushstroke flows with slightly different harmonic sway
        sway = 0.010 * np.sin(2.0 * math.pi * (v + v_shift))
        du = np.abs(((u_flow + sway - cu + 0.5) % 1.0) - 0.5)
        prof = np.power(np.clip(1.0 - (du / wu) ** 2, 0.0, 1.0), 0.75)
        # Painterly pressure taper along V (breaks strokes into layered gouache dabs)
        len_mod = 0.72 + 0.28 * np.sin(2.0 * math.pi * (v * rng.choice([1.0, 2.0]) + v_shift))
        s_contrib = prof * len_mod
        s_tone = rng.uniform(-0.14, 0.12)
        sub_h = np.maximum(sub_h, s_contrib)
        sub_val += s_contrib * s_tone
        sub_w += s_contrib

    sub_tone_field = sub_val / np.maximum(sub_w, 0.35)

    # 3. Fine dry-brush gouache bristle grain (elongated 1:6 directional noise along V).
    bristle_1 = _periodic_noise_2d(size, size, 64, 10, rng)
    bristle_2 = _periodic_noise_2d(size, size, 128, 18, rng)
    bristle = (bristle_1 * 0.62 + bristle_2 * 0.38) - 0.5
    dab_broad = _periodic_noise_2d(size, size, 8, 4, rng) - 0.5

    # Combine macro lock valleys + sub-lock brushstroke ridges + dry-brush bristle grain.
    # Soft lush painterly gouache range (~0.68 in recessed lock valleys up to ~1.00 on sunlit crowns):
    # breaks up plastic completely without corrugated noodle stripes!
    valley_ao = 0.72 + 0.28 * np.power(np.clip(macro_h, 0.0, 1.0), 0.65)
    lum = valley_ao * (0.90 + 0.11 * macro_val) + sub_tone_field * 0.28 + bristle * 0.18 + dab_broad * 0.10
    # Soft sunlit lock-crown gouache highlight lift
    ridge_hi = _smoothstep(0.54, 0.94, sub_h) * _smoothstep(0.38, 0.90, macro_h) * 0.065
    lum = np.clip(lum + ridge_hi, 0.64, 1.0)

    # Subtle warm/cool gouache pigment richness:
    # Sunlit ridges lean gently warm ivory-ochre; lock valleys cool/deepen slightly for chromatic depth.
    valley_depth = 1.0 - _smoothstep(0.70, 0.96, valley_ao)
    r = np.clip(lum * (1.014 + macro_warm * 0.80 - valley_depth * 0.012), 0.0, 1.0)
    g = np.clip(lum * (0.996 + macro_warm * 0.15 - valley_depth * 0.036), 0.0, 1.0)
    b = np.clip(lum * (0.970 - macro_warm * 0.65 - valley_depth * 0.026), 0.0, 1.0)

    albedo_u8 = np.stack([r, g, b], axis=-1)
    albedo_img = Image.fromarray(np.round(albedo_u8 * 255.0).astype(np.uint8), mode="RGB")

    # Soft sculpted cylindrical lock-ribbon tangent-space normal map (painterly volume, zero corduroy!).
    height = macro_h * 0.74 + sub_h * 0.20 + bristle * 0.06
    # Tileable central finite differences
    dh_du = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * 0.5
    dh_dv = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * 0.5
    strength = 6.2
    nx = -dh_du * strength
    ny = -dh_dv * (strength * 0.45)
    nz = np.ones_like(nx)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz)
    nx *= inv_len
    ny *= inv_len
    nz *= inv_len
    nrm_rgb = np.stack([nx * 0.5 + 0.5, ny * 0.5 + 0.5, nz * 0.5 + 0.5], axis=-1)
    normal_img = Image.fromarray(np.round(np.clip(nrm_rgb, 0.0, 1.0) * 255.0).astype(np.uint8), mode="RGB")
    return albedo_img, normal_img


def build_hair_card_textures() -> tuple[Image.Image, Image.Image]:
    """Upgrades hair_card_albedo.png & hair_card_ao_id.png while keeping hair_card_alpha.png exact."""
    alpha_path = os.path.join(MAT_DIR, "hair_card_alpha.png")
    alpha_img = Image.open(alpha_path).convert("L")
    w, h = alpha_img.size  # 1024 x 1024
    alpha = np.asarray(alpha_img, dtype=np.float64) / 255.0

    # Preserve original card AO structure where helpful, then paint crisp rich gouache locks over all 4 strips!
    rng = np.random.default_rng(20261226)
    u = np.linspace(0.0, 1.0, w, endpoint=False)[None, :]
    v = np.linspace(0.0, 1.0, h, endpoint=False)[:, None]

    # Soft wave flow along each hair card (vertical V = root 0 -> tip 1)
    sway_broad = 0.008 * np.sin(2.0 * math.pi * (v * 1.5 + 0.12) + 8.0 * u)
    sway_fine = 0.003 * (_periodic_noise_2d(h, w, 16, 4, rng) - 0.5)
    uf = u + sway_broad + sway_fine

    # Paint dense multi-bundle painted locks across the entire 1024 width (especially rich in
    # u=0.00..0.50 where hair_short_crop, hair_long_flowing, and beard_full sample their UVs!).
    n_major = 26  # ~6-7 distinct readable painted lock clusters inside each of the 4 card strips!
    major_centers = np.linspace(0.018, 0.982, n_major) + rng.uniform(-0.005, 0.005, n_major)
    major_widths = rng.uniform(0.015, 0.024, n_major)
    major_tones = rng.uniform(0.80, 1.04, n_major)
    major_warms = rng.uniform(-0.055, 0.055, n_major)
    major_phases = rng.uniform(0.0, 1.0, n_major)
    major_ids = rng.uniform(0.08, 0.96, n_major)

    lock_h = np.zeros((h, w), dtype=np.float64)
    lock_tone = np.zeros((h, w), dtype=np.float64)
    lock_warm = np.zeros((h, w), dtype=np.float64)
    lock_phase = np.zeros((h, w), dtype=np.float64)
    lock_id = np.zeros((h, w), dtype=np.float64)
    w_sum = np.full((h, w), 1e-4, dtype=np.float64)

    for ci, wi, ti, wmi, phi, idi in zip(
        major_centers, major_widths, major_tones, major_warms, major_phases, major_ids
    ):
        du = np.abs(uf - ci)
        q = np.clip(1.0 - (du / wi) ** 2, 0.0, 1.0)
        prof = np.power(q, 0.65)
        wgt = np.power(prof, 3.2)
        lock_h = np.maximum(lock_h, prof)
        lock_tone += wgt * ti
        lock_warm += wgt * wmi
        lock_phase += wgt * phi
        lock_id += wgt * idi
        w_sum += wgt

    lock_tone /= w_sum
    lock_warm /= w_sum
    lock_phase /= w_sum
    lock_id /= w_sum

    # Finer painted sub-strands (~88 fine tapered gouache brush strands across width)
    sub_h = np.zeros((h, w), dtype=np.float64)
    sub_tone = np.zeros((h, w), dtype=np.float64)
    sub_w = np.full((h, w), 1e-4, dtype=np.float64)
    n_sub = 88
    for i in range(n_sub):
        cu = (i + 0.5) / n_sub + rng.uniform(-0.003, 0.003)
        wu = rng.uniform(0.0045, 0.0085)
        du = np.abs(uf - cu + 0.0025 * np.sin(2.0 * math.pi * (v * 2.0 + rng.uniform(0, 1))))
        prof = np.power(np.clip(1.0 - (du / wu) ** 2, 0.0, 1.0), 0.72)
        sub_h = np.maximum(sub_h, prof)
        sub_tone += prof * rng.uniform(-0.15, 0.13)
        sub_w += prof
    sub_tone /= np.maximum(sub_w, 0.35)

    # Dry-brush bristle streaks along V
    bristle = (_periodic_noise_2d(h, w, 144, 14, rng) - 0.5) * 0.22
    dab = (_periodic_noise_2d(h, w, 16, 6, rng) - 0.5) * 0.08

    # Root-to-tip & edge-to-ridge painted AO + value contrast
    # (Warm soft recessed lock crevices ~0.64, plush sunlit lock crowns ~1.00 — silky on silver & chestnut!)
    valley_ao = 0.70 + 0.30 * np.power(np.clip(lock_h, 0.0, 1.0), 0.68)
    root_ao = 0.82 + 0.18 * _smoothstep(0.02, 0.28, v)
    tip_lift = 1.0 + 0.06 * _smoothstep(0.62, 0.94, v)

    lum = (valley_ao * (0.89 + 0.12 * lock_tone) + sub_tone * 0.30 + bristle * 0.82 + dab) * tip_lift
    ridge_hi = _smoothstep(0.54, 0.94, sub_h) * _smoothstep(0.38, 0.90, lock_h) * 0.07
    lum = np.clip(lum + ridge_hi, 0.62, 1.0)

    # Warm/cool chromatic gouache richness across neighboring locks
    v_depth = 1.0 - _smoothstep(0.54, 0.90, valley_ao)
    r = np.clip(lum * (1.02 + lock_warm * 0.90 - v_depth * 0.015), 0.0, 1.0)
    g = np.clip(lum * (0.995 + lock_warm * 0.15 - v_depth * 0.048), 0.0, 1.0)
    b = np.clip(lum * (0.960 - lock_warm * 0.75 - v_depth * 0.032), 0.0, 1.0)

    # Subtle darkening right near transparent feather edges only via alpha-dilated ambient cushion
    # Keep background RGB filled cleanly with the painted locks (0 black halos on mipmaps!).
    albedo_rgb = np.stack([r, g, b], axis=-1)
    albedo_img = Image.fromarray(np.round(albedo_rgb * 255.0).astype(np.uint8), mode="RGB")

    # hair_card_ao_id.png:
    #   R = combined root + lock-valley AO [0.35..1.0]
    #   G = per-lock staggered phase [0..1] for organic broken crown highlight ribbon!
    #   B = per-lock strand ID [0..1] for subtle lock-to-lock value & warmth separation!
    ao_r = np.clip(valley_ao * root_ao * (0.92 + 0.08 * alpha), 0.30, 1.0)
    phase_g = np.clip(lock_phase * 0.75 + 0.25 * _periodic_noise_2d(h, w, 32, 4, rng), 0.0, 1.0)
    id_b = np.clip(lock_id * 0.72 + (sub_tone + 0.15) * 0.85, 0.0, 1.0)
    ao_id_rgb = np.stack([ao_r, phase_g, id_b], axis=-1)
    ao_id_img = Image.fromarray(np.round(ao_id_rgb * 255.0).astype(np.uint8), mode="RGB")
    # Smooth tiny pixel steps slightly so BC7 compression stays silky
    ao_id_img = ao_id_img.filter(ImageFilter.GaussianBlur(radius=0.6))
    return albedo_img, ao_id_img


def main() -> None:
    s_alb, s_nrm = build_tileable_hair_strands(512)
    s_alb.save(os.path.join(MAT_DIR, "hair_strands_albedo.png"), optimize=True)
    s_nrm.save(os.path.join(MAT_DIR, "hair_strands_normal.png"), optimize=True)

    c_alb, c_aoid = build_hair_card_textures()
    c_alb.save(os.path.join(MAT_DIR, "hair_card_albedo.png"), optimize=True)
    c_aoid.save(os.path.join(MAT_DIR, "hair_card_ao_id.png"), optimize=True)

    print("Generated hand-painted gouache hair textures:")
    for name in (
        "hair_strands_albedo.png",
        "hair_strands_normal.png",
        "hair_card_albedo.png",
        "hair_card_ao_id.png",
    ):
        p = os.path.join(MAT_DIR, name)
        im = Image.open(p)
        arr = np.asarray(im)
        print(f"  {name:26s} {im.size} {im.mode} min={arr.min()} max={arr.max()} mean={arr.mean():.1f} bytes={os.path.getsize(p)}")


if __name__ == "__main__":
    main()
