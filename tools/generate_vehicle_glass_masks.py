#!/usr/bin/env python3
"""
Standardize and generate uniform SDF-beveled glass reflection masks
(`game/assets/rally/liveries/<car_key>_glass_reflection.png`) for all shared-atlas
CDI vehicles so every car uses the same PSX stylized glass shader (`psx_glass_stylized.gdshaderinc`).

Channels of `<car_key>_glass_reflection.png`:
  R: Windshield / rear glass solid mask with 2.5px SDF rubber-gasket bevel at perimeter.
  G: Side window solid mask with 2.5px SDF rubber-gasket bevel at perimeter.
  B: 0

Note: Vehicles with dedicated glass-only materials (`lancia_fulvia`, `rt-saab-96-v4`,
`rt-volvo-amazon`, `ford_f100_1970`, and `rt-opel-kadett` exterior) use `glass_full_surface = true`
directly in the shader and do not depend on UV glass masks.

Usage:
  python tools/generate_vehicle_glass_masks.py
"""
from __future__ import annotations

import io
import json
import struct
from pathlib import Path

import cv2
import numpy as np
from PIL import Image, ImageDraw

REPO = Path(__file__).resolve().parent.parent
ASSETS_ROOT = Path(r"D:\RallyManiacAssets")
LIVERIES_DIR = REPO / "game" / "assets" / "rally" / "liveries"

# Exact Stratos polygons from D:\RallyManiacAssets\tools\cdi_stratos_road_atlas.py (512x512)
_STRATOS_SIDE = (
    (157, 58), (193, 61), (228, 64), (240, 65),
    (246, 67), (249, 71), (247, 76), (243, 79),
    (236, 81), (227, 82), (196, 82), (185, 81),
)
STRATOS_SIDE_WINDOWS = (_STRATOS_SIDE, tuple((u, round(322.7 - v)) for u, v in _STRATOS_SIDE))
STRATOS_WINDSCREEN = [
    (378, 53), (390, 12), (421, 17), (456, 17), (486, 12),
    (502, 53), (487, 72), (468, 82), (412, 82), (391, 72),
]


def _sdf_bevel(binary_mask: np.ndarray, bevel_px: float = 2.5) -> np.ndarray:
    """Return [0..255] uint8 mask with a smooth perimeter bevel for rubber gasket framing."""
    u8 = (binary_mask.astype(np.uint8)) * 255
    if not u8.any():
        return np.zeros_like(u8)
    dist = cv2.distanceTransform(u8, cv2.DIST_L2, 5)
    # 0.0 at outer edge -> 1.0 at `bevel_px` inside so shader renders crisp gasket rim + solid glass interior
    ramp = np.clip(dist / max(bevel_px, 0.5), 0.0, 1.0)
    return np.rint(ramp * 255.0).astype(np.uint8)


def _extract_glb_material_rgb(glb_path: Path, mat_name: str) -> np.ndarray:
    with open(glb_path, "rb") as f:
        f.read(12)
        clen, _ = struct.unpack("<II", f.read(8))
        gltf = json.loads(f.read(clen).decode("utf-8"))
        bhdr = f.read(8)
        bdata = f.read(struct.unpack("<I", bhdr[:4])[0])
    for m in gltf.get("materials", []):
        if m.get("name") == mat_name:
            si = gltf["textures"][m["pbrMetallicRoughness"]["baseColorTexture"]["index"]]["source"]
            bv = gltf["bufferViews"][gltf["images"][si]["bufferView"]]
            raw = bdata[bv.get("byteOffset", 0) : bv.get("byteOffset", 0) + bv["byteLength"]]
            return np.asarray(Image.open(io.BytesIO(raw)).convert("RGB"), dtype=np.float32)
    raise ValueError(f"Material '{mat_name}' not found in {glb_path}")


def _build_stratos_mask() -> Image.Image:
    size = (512, 512)
    r_bin = np.zeros((512, 512), dtype=bool)
    g_bin = np.zeros((512, 512), dtype=bool)

    im_w = Image.new("L", size, 0)
    ImageDraw.Draw(im_w).polygon(STRATOS_WINDSCREEN, fill=255)
    r_bin |= np.asarray(im_w) > 127

    for poly in STRATOS_SIDE_WINDOWS:
        im_s = Image.new("L", size, 0)
        ImageDraw.Draw(im_s).polygon(list(poly), fill=255)
        g_bin |= np.asarray(im_s) > 127

    out = np.zeros((512, 512, 3), dtype=np.uint8)
    out[..., 0] = _sdf_bevel(r_bin, bevel_px=2.8)
    out[..., 1] = _sdf_bevel(g_bin, bevel_px=2.2)
    return Image.fromarray(out, mode="RGB")


def _build_from_blue_albedo(glb_path: Path, mat_name: str) -> Image.Image:
    arr = _extract_glb_material_rgb(glb_path, mat_name)
    blue = (arr[..., 2] > arr[..., 0] * 1.45) & (arr[..., 2] > 45.0) & (arr[..., 0] < 65.0)
    # Close tiny 1px Bayer dither pinholes inside glass while keeping wiper cutouts intact
    blue_u8 = cv2.morphologyEx(blue.astype(np.uint8) * 255, cv2.MORPH_CLOSE, np.ones((3, 3), np.uint8))
    beveled = _sdf_bevel(blue_u8 > 127, bevel_px=3.0)
    out = np.zeros((arr.shape[0], arr.shape[1], 3), dtype=np.uint8)
    out[..., 0] = beveled
    return Image.fromarray(out, mode="RGB")


def _build_from_part_mask(part_mask_path: Path, size: tuple[int, int] = (1024, 1024)) -> Image.Image:
    pm = np.asarray(Image.open(part_mask_path).convert("RGB").resize(size, Image.Resampling.NEAREST), dtype=np.int16)
    blue = (pm[..., 0] < 40) & (pm[..., 1] < 40) & (pm[..., 2] > 215)
    beveled = _sdf_bevel(blue, bevel_px=3.0)
    out = np.zeros((size[1], size[0], 3), dtype=np.uint8)
    out[..., 0] = beveled
    return Image.fromarray(out, mode="RGB")


def _solidify_existing_mask(mask_path: Path, threshold: int = 2, bevel_px: float = 2.5) -> Image.Image:
    arr = np.asarray(Image.open(mask_path).convert("RGB"), dtype=np.uint8)
    r_bin = arr[..., 0] > threshold
    g_bin = arr[..., 1] > threshold
    # Close tiny 1px seams inside gradient fades so there are no dark holes in window centers
    kernel = np.ones((3, 3), np.uint8)
    r_bin = cv2.morphologyEx(r_bin.astype(np.uint8) * 255, cv2.MORPH_CLOSE, kernel) > 127
    g_bin = cv2.morphologyEx(g_bin.astype(np.uint8) * 255, cv2.MORPH_CLOSE, kernel) > 127

    out = np.zeros_like(arr)
    out[..., 0] = _sdf_bevel(r_bin, bevel_px=bevel_px)
    out[..., 1] = _sdf_bevel(g_bin, bevel_px=bevel_px)
    return Image.fromarray(out, mode="RGB")


def main() -> None:
    LIVERIES_DIR.mkdir(parents=True, exist_ok=True)
    generated = []

    # 1. Stratos: full windscreen + side windows from exact UV polygons (fixes center black hole)
    stratos_path = LIVERIES_DIR / "rt-lancia-stratos_glass_reflection.png"
    _build_stratos_mask().save(stratos_path, optimize=True)
    generated.append(("rt-lancia-stratos", stratos_path))

    # 2. Three previously missing vehicles: Alfa Giulia GTA, Fiat Abarth 1000, Lotus Cortina
    alfa_path = LIVERIES_DIR / "rt-alfa-giulia-gta_glass_reflection.png"
    _build_from_blue_albedo(
        REPO / "game/assets/rally/rt/rt-alfa-giulia-gta/chassis.glb",
        "Alfa1750_Details_PSX",
    ).save(alfa_path, optimize=True)
    generated.append(("rt-alfa-giulia-gta", alfa_path))

    fiat500_path = LIVERIES_DIR / "rt-fiat-abarth-1000_glass_reflection.png"
    _build_from_part_mask(
        ASSETS_ROOT / "fiat500_negro_psx" / "fiat500_details_part_mask.png",
        size=(1024, 1024),
    ).save(fiat500_path, optimize=True)
    generated.append(("rt-fiat-abarth-1000", fiat500_path))

    cortina_path = LIVERIES_DIR / "rt-lotus-cortina_glass_reflection.png"
    _build_from_part_mask(
        ASSETS_ROOT / "lotus_cortina_mk1_psx" / "cortina_chassis_part_mask.png",
        size=(1024, 1024),
    ).save(cortina_path, optimize=True)
    generated.append(("rt-lotus-cortina", cortina_path))

    # 3. Solidify all other shared-atlas vehicles so window centers never drop out of PSX glass shading
    solidify_targets = [
        ("escort", "escort_glass_reflection.png", 2, 2.5),
        ("fiat131", "fiat131_glass_reflection.png", 2, 2.0),
        ("gaz24", "gaz24_glass_reflection.png", 10, 2.5),
        ("golfmk1", "golfmk1_glass_reflection.png", 10, 2.5),
        ("mustang67", "mustang67_glass_reflection.png", 10, 2.5),
        ("porsche911", "porsche911_glass_reflection.png", 10, 2.5),
        ("rt-alpine-a110", "rt-alpine-a110_glass_reflection.png", 2, 2.0),
        ("rt-mini-cooper-s", "rt-mini-cooper-s_glass_reflection.png", 2, 2.0),
        ("rt-porsche-356b-2000gs", "rt-porsche-356b-2000gs_glass_reflection.png", 10, 2.5),
    ]
    for car_key, fname, thr, bev in solidify_targets:
        p = LIVERIES_DIR / fname
        _solidify_existing_mask(p, threshold=thr, bevel_px=bev).save(p, optimize=True)
        generated.append((car_key, p))

    for car_key, p in generated:
        arr = np.asarray(Image.open(p).convert("RGB"))
        r_cov = (arr[..., 0] > 40).mean() * 100.0
        g_cov = (arr[..., 1] > 40).mean() * 100.0
        print(f"OK {car_key:24s} -> {p.name:44s} {arr.shape[1]}x{arr.shape[0]} R={r_cov:5.2f}% G={g_cov:5.2f}%")
    print(f"STANDARDIZED {len(generated)} GLASS REFLECTION MASKS")


if __name__ == "__main__":
    main()
