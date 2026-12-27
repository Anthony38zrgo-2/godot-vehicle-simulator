#!/usr/bin/env python3
"""Generate an offline long-range horizontal distance-to-road mask (FORMAT_RH)
for CDI rally stages so DSM, mid DEM, and far regional DEM can blend smoothly
from 0 m to 900+ m without altering the existing 192x192 near ichu mask.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import numpy as np


def compute_distance_grid(
    points_xz: np.ndarray,
    min_x: float,
    min_z: float,
    size_x: float,
    size_z: float,
    width: int,
    height: int,
    chunk_size: int = 64,
) -> np.ndarray:
    """Exact 2D Euclidean distance from each texel center to the route polyline."""
    xs = min_x + (np.arange(width, dtype=np.float32) + 0.5) * (size_x / float(width))
    zs = min_z + (np.arange(height, dtype=np.float32) + 0.5) * (size_z / float(height))
    gx, gz = np.meshgrid(xs, zs)  # (H, W)
    px = gx.ravel()
    pz = gz.ravel()

    a = points_xz[:-1]  # (S, 2)
    b = points_xz[1:]   # (S, 2)
    ab = b - a          # (S, 2)
    ab_len_sq = np.maximum(np.sum(ab * ab, axis=1), 1e-6)  # (S,)

    best_d2 = np.full(px.shape, np.inf, dtype=np.float32)
    seg_count = a.shape[0]
    for start in range(0, seg_count, chunk_size):
        end = min(start + chunk_size, seg_count)
        ax = a[start:end, 0][None, :]      # (1, C)
        az = a[start:end, 1][None, :]      # (1, C)
        abx = ab[start:end, 0][None, :]    # (1, C)
        abz = ab[start:end, 1][None, :]    # (1, C)
        inv_l2 = (1.0 / ab_len_sq[start:end])[None, :]

        apx = px[:, None] - ax
        apz = pz[:, None] - az
        t = np.clip((apx * abx + apz * abz) * inv_l2, 0.0, 1.0)
        dx = apx - t * abx
        dz = apz - t * abz
        d2 = dx * dx + dz * dz
        chunk_min = np.min(d2, axis=1)
        np.minimum(best_d2, chunk_min, out=best_d2)

    return np.sqrt(best_d2).reshape((height, width))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage", default="cdi_stage4", help="Stage id (default: cdi_stage4)")
    parser.add_argument("--width", type=int, default=512, help="Mask width in texels")
    parser.add_argument("--height", type=int, default=512, help="Mask height in texels")
    parser.add_argument("--pad-m", type=float, default=1600.0, help="Padding around route AABB in meters")
    parser.add_argument("--max-dist-m", type=float, default=1500.0, help="Max encoded distance in meters")
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parents[4]
    route_path = repo_root / "game" / "data" / "rally" / f"{args.stage}_route.json"
    out_dir = repo_root / "game" / "assets" / "rally" / args.stage / "puna_seca"
    out_dir.mkdir(parents=True, exist_ok=True)

    route_data = json.loads(route_path.read_text(encoding="utf-8"))
    pts = np.asarray([[p[0], p[2]] for p in route_data["points"]], dtype=np.float32)
    if pts.shape[0] < 2:
        raise ValueError(f"Route has fewer than 2 points: {route_path}")

    min_x = float(np.min(pts[:, 0]) - args.pad_m)
    max_x = float(np.max(pts[:, 0]) + args.pad_m)
    min_z = float(np.min(pts[:, 1]) - args.pad_m)
    max_z = float(np.max(pts[:, 1]) + args.pad_m)
    size_x = max_x - min_x
    size_z = max_z - min_z

    dist_m = compute_distance_grid(pts, min_x, min_z, size_x, size_z, args.width, args.height)
    norm = np.clip(dist_m / float(args.max_dist_m), 0.0, 1.0).astype("<f2")

    raw_path = out_dir / "road_distance_wide.f16"
    meta_path = out_dir / "road_distance_wide.json"
    raw_path.write_bytes(norm.tobytes())
    meta = {
        "bounds": [min_x, min_z, size_x, size_z],
        "width": args.width,
        "height": args.height,
        "max_dist_m": float(args.max_dist_m),
        "format": "RH",
        "source_route": f"res://data/rally/{args.stage}_route.json",
    }
    meta_path.write_text(json.dumps(meta, indent=2) + "\n", encoding="utf-8")

    print(
        f"Wrote {raw_path.name} ({raw_path.stat().st_size} bytes) and {meta_path.name} | "
        f"bounds=({min_x:.1f}, {min_z:.1f}, {size_x:.1f}, {size_z:.1f}) | "
        f"texel=({size_x / args.width:.2f}m x {size_z / args.height:.2f}m) | "
        f"min={float(dist_m.min()):.2f}m max={float(dist_m.max()):.1f}m"
    )


if __name__ == "__main__":
    main()
