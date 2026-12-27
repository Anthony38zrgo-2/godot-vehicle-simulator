"""Bake CDI visual-only sector proxies from exported GLBs (numpy, meshoptimizer 0.2.30a0, Godot)."""
import ctypes
import argparse
import json
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

import meshoptimizer as mo
import numpy as np

from generar_sectores import accessor, read_glb

GAME = Path(__file__).resolve().parents[4] / "game"



def boundary(faces):
    edges = np.sort(faces[:, [[0,1],[1,2],[2,0]]].reshape(-1,2), axis=1)
    edges, counts = np.unique(edges, axis=0, return_counts=True)
    return edges[counts == 1]


def reduce_surface(vertices, faces, ratio, tolerance, flat=False):
    # Weld split normals before simplification. Keep the original perimeter
    # even where a tile meets a different material or the full-detail road.
    xyz, first, remap = np.unique(vertices[:, :3], axis=0, return_index=True, return_inverse=True)
    indices = remap.ravel()[faces].astype(np.uint32)
    output = np.empty(indices.size, dtype=np.uint32)
    perimeter = boundary(indices)
    locks = np.zeros(len(xyz), dtype=np.uint8)
    locks[perimeter] = 1
    length = mo.simplify_with_attributes(output, indices.ravel(), np.ascontiguousarray(xyz),
                         np.ascontiguousarray(vertices[first,8:10]), np.array([0.5,0.02],dtype=np.float32),
                         vertex_lock=locks,
                         target_index_count=3*max(1,round(len(faces)*ratio)),
                         target_error=ctypes.c_float(tolerance),
                         options=mo.SIMPLIFY_LOCK_BORDER | mo.SIMPLIFY_ERROR_ABSOLUTE)
    reduced = output[:length].reshape(-1,3)
    if not length or not np.array_equal(perimeter, boundary(reduced)):
        return vertices, faces
    if flat:
        # Match the original DSM's split face normals after LOD simplification.
        a, b, c = xyz[reduced].transpose(1,0,2)
        normal = np.cross(b-a,c-a)
        length_m2 = np.linalg.norm(normal,axis=1)
        if (length_m2 < 1e-8).any():
            return vertices, faces
        attrs = vertices[first[reduced.ravel()]].copy()
        attrs[:,3:6] = np.repeat(normal / length_m2[:,None], 3, axis=0)
        return attrs, np.arange(len(attrs),dtype=np.int32).reshape(-1,3)
    used, local = np.unique(reduced, return_inverse=True)
    attrs = vertices[first[used]].copy()
    normals = np.zeros_like(xyz)
    np.add.at(normals, remap.ravel(), vertices[:,3:6])
    normals = normals[used]
    norms = np.linalg.norm(normals, axis=1)
    valid = norms > 1e-5
    attrs[valid,3:6] = normals[valid] / norms[valid,None]
    return attrs, local.reshape(-1,3)


def surfaces(path):
    doc, data = read_glb(path)
    groups = {}
    for mesh in doc["meshes"]:
        for prim in mesh["primitives"]:
            material = doc["materials"][prim["material"]]["name"]
            key = mesh["name"]
            if key == "Guardarrail" or material == "ticlio_v_drainage":
                key = material
            attrs = prim["attributes"]
            layers = [accessor(doc,data,attrs[k]) for k in ("POSITION","NORMAL","TEXCOORD_0")]
            layers.append(accessor(doc,data,attrs["TEXCOORD_1"]) if "TEXCOORD_1" in attrs else np.zeros_like(layers[2]))
            faces = accessor(doc,data,prim["indices"]).reshape(-1,3).astype(np.int32)
            groups.setdefault(key,[]).append((np.column_stack(layers),faces))
    for key, parts in groups.items():
        offsets = np.cumsum([0]+[len(v) for v,_ in parts])
        vertices = np.vstack([v for v,_ in parts])
        faces = np.vstack([f+offsets[i] for i,(_,f) in enumerate(parts)])
        if key in ("Road", "Ladera DSM"):
            yield "Far", key, reduce_surface(vertices,faces,0.035,0.45,flat=key == "Ladera DSM")
            yield "Ridge", key, reduce_surface(vertices,faces,0.14,0.08,flat=key == "Ladera DSM")
        elif key.startswith("arm_"):
            # The exported rail is already a two-sided visual ribbon.
            yield "Common", key, (vertices,faces)
        else:
            yield "Common", key, reduce_surface(vertices,faces,0.08,0.15)


def write_string(out, name):
    buf = name.encode()
    out.write(struct.pack("<I",len(buf))+buf)


def bake(number):
    stage_id = f"cdi_stage{number}"
    tag = f"ss{number:02d}"
    source = GAME / f"assets/rally/{stage_id}/sectores"
    sectors = json.loads((source/"index.json").read_text())["sectors"]
    totals = {"Common":0,"Far":0,"Ridge":0}
    with tempfile.TemporaryDirectory() as tmp:
        packet = Path(tmp)/"corridor.bin"
        with packet.open("wb") as out:
            out.write(struct.pack("<I",len(sectors)))
            for sector in sectors:
                path = source/sector["file"]
                write_string(out,path.stem)
                parts = list(surfaces(path))
                out.write(struct.pack("<I",len(parts)))
                for level,key,(attrs,faces) in parts:
                    totals[level] += len(faces)
                    write_string(out,level)
                    write_string(out,key)
                    out.write(struct.pack("<II",len(attrs),faces.size))
                    for layer in np.split(attrs,[3,6,8],axis=1):
                        layer.astype("<f4").tofile(out)
                    faces[:,[0,2,1]].astype("<i4").tofile(out)
        print(totals)
        subprocess.run([shutil.which("godot") or "godot","--headless","--path",str(GAME),
                        "--script","res://tests/rally/build_cdi_corridor.gd","--",str(packet),tag],check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--stage", type=int, choices=range(1,5), required=True)
    bake(parser.parse_args().stage)
