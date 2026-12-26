"""Bake CDI visual relief. Run with Python from the repo after preparing the stage.
Requires NumPy, SciPy and godot on PATH. Does not modify the authored GLBs.
"""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

import numpy as np
from scipy.interpolate import RegularGridInterpolator
from scipy.spatial import cKDTree

from generar_sectores import accessor, read_glb

HERE = Path(__file__).resolve().parent
GAME = HERE.parents[3] / "game"


def refine(vertices, faces, selected):
    """Split selected faces in four. Share edge IDs and stitch the unselected side."""
    active = faces[selected]
    edges = np.sort(active[:, [[0, 1], [1, 2], [2, 0]]], axis=2)
    pairs, ids = np.unique(edges.reshape(-1, 2), axis=0, return_inverse=True)
    mids = np.arange(len(pairs)) + len(vertices)
    vertices = np.vstack([vertices, vertices[pairs].mean(axis=1)])
    a, b, c = active.T
    d, e, f = mids[ids.reshape(-1, 3)].T
    result = [np.array(t).T for t in [(a,d,f),(d,b,e),(f,e,c),(d,e,f)]]
    rest = faces[~selected]
    # Look up shared edges, including both sides of a cell diagonal.
    keys = pairs[:, 0] * len(vertices) + pairs[:, 1]
    sides = np.sort(rest[:, [[0,1],[1,2],[2,0]]], axis=2)
    query = sides[:,:,0] * len(vertices) + sides[:,:,1]
    idx = np.searchsorted(keys, query).clip(max=len(keys)-1)
    cuts = np.where(keys[idx] == query, mids[idx], -1)
    stitch = (cuts >= 0).any(axis=1)
    result.append(rest[~stitch])
    centers = vertices[rest[stitch]].mean(axis=1)
    for center, tri, mid in zip(range(len(vertices), len(vertices)+len(centers)), rest[stitch], cuts[stitch]):
        ring = [v for pair in zip(tri, mid) for v in pair if v >= 0]
        result.append([(center, v, ring[(i+1) % len(ring)]) for i,v in enumerate(ring)])
    return np.vstack([vertices, centers]), np.vstack(result)


def smooth(a, b, x):
    t = np.clip((x-a)/(b-a), 0, 1)
    return t*t*(3-2*t)


def bake(number):
    stage_id = f"cdi_stage{number}"
    tag = f"ss{number:02d}"
    stage = json.loads((HERE / "output" / (tag if number > 1 else "") / "scene_input.json").read_text())
    route = cKDTree(np.array(stage["route"])[:, :2] * [1,-1])
    doc, data = read_glb(GAME / f"assets/rally/{stage_id}/{stage_id}_visual.glb")
    prim, = next(m["primitives"] for m in doc["meshes"] if m["name"] == "Rajuntay Regional DEM")
    v = np.column_stack([accessor(doc,data,prim["attributes"][key]) for key in
                         ("POSITION","NORMAL","COLOR_0")]).astype(float)
    faces = accessor(doc,data,prim["indices"]).reshape(-1,3).astype(np.int64)
    # Every new point stays on its parent plane at full morph, including colors.
    for radius, steep_radius in [(540,620),(360,460),(155,300),(80,125)]:
        centers = v[faces].mean(axis=1)
        dist = route.query(centers[:,[0,2]])[0]
        refine_here = (dist < radius) | ((centers[:,4] < 0.88) & (dist < steep_radius))
        v, faces = refine(v, faces, refine_here)

    pos = v[:, :3].copy()
    xz = pos[:,[0,2]]
    dist = route.query(xz)[0]
    # The original 5 m grid surrounds the 58 m driving corridor. The second
    # grid also contains irregular outer samples; isolate its regular 25 m part.
    height = pos[:,1].copy()
    for field, step, fade in [("distant_terrain",25,45),("terrain",5,20)]:
        samples = np.array(stage[field])
        samples[:,1] *= -1
        ij = (samples[:,:2]-samples[0,:2])/step
        regular = (np.abs(ij-np.round(ij)) < 1e-5).all(axis=1)
        samples = samples[regular]
        axes = [np.unique(samples[:,k]) for k in (0,1)]
        grid = np.full(tuple(map(len,axes)), np.nan)
        grid[tuple(np.searchsorted(axis,samples[:,k]) for k,axis in enumerate(axes))] = samples[:,2]
        assert np.isfinite(grid).all()
        local = RegularGridInterpolator(axes,grid,bounds_error=False)(xz)
        margin = np.minimum(xz-samples[:,:2].min(0),samples[:,:2].max(0)-xz).min(1)
        height += np.nan_to_num(local-height)*smooth(0,fade,margin)
    # Tuck the surface beneath the playable cut. Preserve regional clearance
    # under the road and let the 5 m slope take over before the corridor ends.
    delta = (height-pos[:,1])*smooth(33,54,dist)*(1-smooth(370,500,dist))
    # The permanent corridor reaches 58 m on both sides. Anchor its join
    # even when the camera is on the opposite side of the valley.
    anchor = 1-smooth(80,170,dist)
    pos[:,1] += delta
    a,b,c = pos[faces].transpose(1,0,2)
    cross = np.cross(b-a,c-a)
    assert (cross[:,1]>0).all()
    normals = np.zeros_like(pos)
    for corner in faces.T:
        np.add.at(normals,corner,cross)
    normals /= np.linalg.norm(normals,axis=1)[:,None]
    # Check for cracks, isolated faces and non-manifold joins.
    edges = np.sort(faces[:,[[0,1],[1,2],[2,0]]].reshape(-1,2),axis=1)
    pairs, counts = np.unique(edges,axis=0,return_counts=True)
    boundary = xz[pairs[counts==1]]
    assert counts.max()==2 and np.all(((boundary==xz.min(0)) | (boundary==xz.max(0))).all(axis=1).any(axis=1))
    longest = np.linalg.norm(xz[pairs[:,0]]-xz[pairs[:,1]],axis=1)
    assert longest.max()<78
    print(len(v),len(faces),"max edge",longest.max(),"within 150m",longest[dist[pairs].max(1)<150].max())
    with tempfile.TemporaryDirectory() as tmp:
        packet = Path(tmp)/"relief.bin"
        with packet.open("wb") as out:
            np.array([len(v),faces.size],dtype="<i4").tofile(out)
            for arr in (v[:,:3],v[:,3:6],v[:,6:],np.column_stack([delta,anchor]),normals[:,[0,2]]):
                arr.astype("<f4").tofile(out)
            # GLB winding is reversed by Godot's standard scene importer.
            faces[:,[0,2,1]].astype("<i4").tofile(out)
        subprocess.run([shutil.which("godot") or "godot","--headless","--path",str(GAME),"--script",
                        "res://tests/rally/build_cdi_dem.gd","--",str(packet),tag],check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--stage", type=int, choices=range(1,5), required=True)
    bake(parser.parse_args().stage)
