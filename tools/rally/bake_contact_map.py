"""Bake sparse 1 m XZ cells from export_contact_geometry.gd (NumPy)."""
import argparse
import hashlib
import json
from pathlib import Path
import struct

import numpy as np


def read_faces(path):
    with path.open("rb") as f:
        while size := f.read(4):
            info = json.loads(f.read(struct.unpack("<I", size)[0]))
            yield info, np.fromfile(f, "<f4", info[-1] * 9).reshape(info[-1], 3, 3)


def cells(tri):
    """Conservative coverage by projected triangle bounds, including thin faces."""
    lo = np.floor(tri.min(axis=1)[:, [0, 2]]).astype(np.int64)
    hi = np.floor(tri.max(axis=1)[:, [0, 2]]).astype(np.int64)
    if lo.min() < -32768 or hi.max() > 32767:
        raise ValueError("Cell coordinate overflow")
    dx, dz = (hi - lo + 1).T
    counts = dx * dz
    ids = np.repeat(np.arange(len(tri)), counts)
    offset = np.arange(len(ids)) - np.repeat(counts.cumsum() - counts, counts)
    x = lo[ids, 0] + offset // dz[ids]
    z = lo[ids, 1] + offset % dz[ids]
    return (x + 32768) * 65536 + z + 32768, ids


def bake(path, destination):
    sources = list(read_faces(path))
    road = [np.unique(cells(t)[0]) for meta, t in sources if meta[2]]
    keys = np.unique(np.concatenate(road))
    # Keep a eight metre apron. Unknown cells always request maximum detail.
    for _ in range(8):
        keys = np.unique((keys[:, None] + np.array([-65536, 65536, 0, -1, 1])).ravel())
    size = len(keys)
    lower = np.full((size, 4), np.inf)
    upper = -lower.copy()
    flags = np.zeros(size, dtype=np.uint8)
    seen = np.zeros(size, dtype=bool)
    for meta, faces in sources:
        touched = np.zeros(size, dtype=bool)
        for start in range(0, len(faces), 50000):
            tri = faces[start:start + 50000].astype(float)
            k, ids = cells(tri)
            idx = keys.searchsorted(k)
            valid = (idx < size) & (keys[idx.clip(max=size-1)] == k)
            idx, ids, k = idx[valid], ids[valid], k[valid]
            touched[idx] = True
            a, b, c = tri.transpose(1, 0, 2)
            n = np.cross(b - a, c - a)
            n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)
            n[n[:, 1] < 0] *= -1
            nx, ny, nz = n[ids].T
            flags[idx[ny < 0.5]] |= 1
            if meta[1] != "terrain":
                flags[idx] |= 2
            x, y, z = a[ids].T
            # Compare all triangle planes at one location to remove constant grade.
            dx = k // 65536 - 32767.5 - x
            dz = k % 65536 - 32767.5 - z
            h = y - (dx * nx + dz * nz) / np.maximum(ny, 0.01)
            data = np.column_stack((h, nx, ny, nz))
            np.minimum.at(lower, idx, data)
            np.maximum.at(upper, idx, data)
        flags[seen & touched] |= 4
        seen |= touched
    spans = upper[seen] - lower[seen]
    mm = spans[:, 0] * 1000
    deg = np.degrees(2 * np.arcsin(np.minimum(1, np.linalg.norm(spans[:, 1:], axis=1) / 2)))
    risk = np.maximum(np.searchsorted([2, 8, 25], mm), np.searchsorted([0.5, 2, 5], deg))
    risk[flags[seen] != 0] = 3
    records = np.empty((len(risk), 8), dtype=np.uint8)
    records[:, :4] = keys[seen].astype("<u4").view(np.uint8).reshape(-1, 4)
    records[:, 4] = risk
    records[:, 5] = np.minimum(255, np.ceil(mm * 10))
    records[:, 6] = np.minimum(255, np.ceil(deg * 10))
    records[:, 7] = flags[seen]
    destination.mkdir(parents=True, exist_ok=True)
    payload = records.tobytes()
    header = b"CCM1" + struct.pack("<II", int(path.stem[-1]), len(records))
    output = destination / (path.stem + ".bin")
    output.write_bytes(header + hashlib.sha256(payload).digest() + payload)
    print(path.stem, sum(m[-1] for m, _ in sources), len(records), np.bincount(risk, minlength=4))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("faces", nargs="+", type=Path)
    parser.add_argument("--out", type=Path, default=Path("game/data/contact_maps"))
    args = parser.parse_args()
    for source in args.faces:
        bake(source, args.out)
