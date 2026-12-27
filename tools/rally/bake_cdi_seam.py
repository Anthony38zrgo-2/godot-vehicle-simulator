"""Bake CDI visual seams. Requires Godot, numpy, scipy and shapely >= 2.1."""
import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile

import numpy as np
import shapely as sh
from scipy.spatial import cKDTree


def boundary(faces):
    edges = faces[:, [[0, 1], [1, 2], [2, 0]]].reshape(-1, 2)
    unique, counts = np.unique(np.sort(edges, axis=1), axis=0, return_counts=True)
    assert counts.max() == 2
    return unique[counts == 1]


def interpolate(points, triangles, colors):
    """Use the actual regional diagonals, including points on a shared edge."""
    polygons = sh.polygons(triangles[:, :, ::2])
    ids, hits = sh.STRtree(polygons).query(sh.points(points), predicate="intersects")
    unique, first = np.unique(ids, return_index=True)
    assert len(unique) == len(points)
    a, b, c = triangles[hits[first]].transpose(1, 0, 2)
    basis = np.stack([(b - a)[:, ::2], (c - a)[:, ::2]], axis=2)
    uv = np.linalg.solve(basis, (points - a[:, ::2])[:, :, None])[:, :, 0]
    bary = np.column_stack([1 - uv.sum(1), uv])
    return ((bary * np.column_stack([a[:, 1], b[:, 1], c[:, 1]])).sum(1),
            np.einsum("ij,ijk->ik", bary, colors[hits[first]]))


def unit(v):
    lengths = np.linalg.norm(v, axis=-1, keepdims=True)
    assert np.all(lengths > 1e-10)
    return v / lengths


def smooth_slopes(folder, read, seam):
    """Use full-detail corners across tiles and materials without welding any mesh."""
    detail = read("Detail").astype(float)
    faces = read("detail_faces", "i4")
    positions, ids = np.unique(detail, axis=0, return_inverse=True)
    corners = ids.ravel()[faces].ravel()
    triangles = detail[faces]
    # Godot front faces wind clockwise. Corner angles avoid bias from long,
    # skinny triangles or multiple small triangles on one side of a cut.
    left = np.roll(triangles, 1, axis=1) - triangles
    right = np.roll(triangles, -1, axis=1) - triangles
    cross = np.cross(left, right).reshape(-1, 3)
    angles = np.arctan2(np.linalg.norm(cross, axis=1),
                        (left * right).sum(axis=2).ravel())
    normals = unit(cross)
    counts = np.bincount(corners)
    order = np.argsort(corners, kind="stable")
    start = np.cumsum(counts) - counts
    tree = cKDTree(positions)

    def sample(points, reference):
        delta, match = tree.query(points)
        assert delta.max() == 0
        result = np.empty_like(points)
        for degree in np.unique(counts):
            rows = np.flatnonzero(counts[match] == degree)
            if not len(rows):
                continue
            neighbors = order[start[match[rows], None] + np.arange(degree)]
            adjacent = normals[neighbors]
            # A simplified face may have rotated. Pick the closest original
            # face to select the correct side of a crease, then use only DSM data.
            dot = np.einsum("ijk,ik->ij", adjacent, reference[rows])
            anchor = adjacent[np.arange(len(rows)), dot.argmax(axis=1)]
            cos = np.einsum("ijk,ik->ij", adjacent, anchor)
            angle = np.degrees(np.arccos(np.clip(cos, -1, 1)))
            t = np.clip((angle - 25) / 35, 0, 1)
            weight = angles[neighbors] * (1 - t * t * (3 - 2 * t))
            result[rows] = unit(np.einsum("ij,ijk->ik", weight, adjacent))
        return result

    # The permanent strip has one normal per boundary vertex. Share the same
    # angle-weighted normal there, even when the DSM has several split corners.
    delta, rim = tree.query(seam)
    assert delta.max() == 0
    sums = np.zeros_like(positions)
    np.add.at(sums, corners, angles[:, None] * normals)
    sums[rim] = unit(sums[rim])
    for lod in ("Detail", "Ridge", "Far"):
        points = read(lod)
        original = read(lod + "Normals")
        smooth = sample(points, original)
        delta, indices = cKDTree(seam).query(points)
        smooth[delta == 0] = sums[rim[indices[delta == 0]]]
        assert np.isfinite(smooth).all() and np.allclose(np.linalg.norm(smooth, axis=1), 1)
        smooth.astype("f4").tofile(folder / (lod + "Smooth"))
    return sums[rim]


def bake(folder, normals_only):
    def read(name, dtype="f4"):
        return np.fromfile(folder / name, dtype).reshape(-1, 3)

    if normals_only:
        vertices = read("seam0")
        delta, _ = cKDTree(read("Detail")).query(vertices)
        ids = np.flatnonzero(delta == 0)
        assert len(ids) > 0
        for lod in ("Far", "Ridge"):
            assert np.array_equal(cKDTree(read(lod)).query(vertices)[0] == 0, delta == 0)
        normals = smooth_slopes(folder, read, vertices[ids])
        ids.astype("i4").tofile(folder / "rim_ids")
        normals.astype("f4").tofile(folder / "rim_normals")
        print(f"Updated normals on {len(ids)} shared DSM vertices", flush=True)
        return

    # Weld split normals before recovering the single DSM outline around all bends.
    mid, faces = np.unique(read("mid0")[read("mid12", "i4").ravel()], axis=0, return_inverse=True)
    faces = faces.reshape(-1, 3)
    xz = mid[:, ::2].astype(float)
    footprint = sh.union_all(sh.polygons(xz[faces]))
    assert footprint.geom_type == "Polygon" and len(footprint.interiors) == 1
    hole = sh.Polygon(footprint.interiors[0])
    regional = read("far0").astype(float)
    far_faces = read("far12", "i4")
    rx = regional[:, ::2]
    # Distance from the actual DSM edge (~58 m from the axis) also covers route ends.
    extent = hole.buffer(107, quad_segs=64)
    cells = sh.polygons(rx[far_faces])
    sh.prepare(extent)
    cut = sh.intersects(extent, cells)
    patch = sh.union_all(cells[cut])
    assert patch.geom_type == "Polygon" and not patch.interiors and patch.contains(hole)

    # Keep the native near triangulation. Fill only the last ring up to complete
    # regional edges, leaving no partial triangles or independently rounded cuts.
    distances = sh.distance(sh.points(xz), hole)
    kept = faces[(distances[faces] < 100).all(axis=1)]
    gap = patch - sh.union_all(sh.polygons(xz[kept])) - hole
    fill = sh.get_parts(sh.constrained_delaunay_triangles(gap))
    extra = sh.get_coordinates(fill).reshape(-1, 4, 2)[:, :3]
    coords, indices = np.unique(np.concatenate([xz[kept], extra]).reshape(-1, 2),
                                axis=0, return_inverse=True)
    indices = indices.reshape(-1, 3)
    signed = sh.is_ccw(sh.linearrings(coords[indices]))
    indices[~signed] = indices[~signed, ::-1]
    triangles = sh.polygons(coords[indices])
    assert sh.area(triangles).min() > 0
    assert sh.coverage_is_valid(triangles) and sh.coverage_union_all(triangles).equals(patch - hole)
    # Compare every exposed edge, including subdivisions (coverage alone can miss T joints).
    lookup = {tuple(point): i for i, point in enumerate(coords)}
    expected = set()
    for ring in [hole.exterior, patch.exterior]:
        ids = [lookup[point] for point in ring.coords]
        expected.update(tuple(sorted(pair)) for pair in zip(ids, ids[1:]))
    assert set(map(tuple, boundary(indices))) == expected
    assert {tuple(sorted((lookup[tuple(rx[i])], lookup[tuple(rx[j])]))) for i, j in
            boundary(far_faces[cut])} == {edge for edge in expected if
            not hole.intersects(sh.Point(coords[edge[0]]))}

    distance = sh.distance(sh.points(coords), hole)
    # Identify the rim topologically. Buffer arcs are polygonal approximations,
    # so a regional vertex on the boundary may be just shy of 107 metres.
    outer = np.zeros(len(coords), dtype=bool)
    outer[[lookup[point] for point in patch.exterior.coords]] = True
    assert distance[outer].min() > 106.9
    t = np.clip((distance - 42) / 65, 0, 1)
    t[outer] = 1.0
    weight = t * t * (3 - 2 * t)
    delta, source = cKDTree(xz).query(coords)
    assert np.all(delta[weight < 1] == 0)
    vertices = mid[source].astype(float)
    vertices[:, ::2] = coords
    palette = np.fromfile(folder / "colors", "f4").reshape(-1, 4)
    heights, colors = interpolate(coords, regional[far_faces[cut]], palette[far_faces[cut]])
    vertices[:, 1] += weight * (heights - vertices[:, 1])
    delta, source = cKDTree(rx).query(coords[outer])
    assert np.all(delta == 0)
    vertices[outer] = regional[source]
    colors[outer] = palette[source]
    colors.astype("f4").tofile(folder / "stripcolors")
    a, b, c = vertices[indices].transpose(1, 0, 2)
    face_normals = np.cross(c - a, b - a)
    assert np.all(face_normals[:, 1] > 0)
    normals = np.zeros_like(vertices)
    for column in indices.T:
        np.add.at(normals, column, face_normals)
    normals /= np.linalg.norm(normals, axis=1)[:, None]
    normals[outer] = read("far1")[source]
    inner = distance == 0
    for lod in ["Far", "Ridge", "Detail"]:
        delta, source = cKDTree(read(lod)).query(vertices[inner])
        assert delta.max() == 0, (lod, delta.max())
    normals[inner] = smooth_slopes(folder, read, vertices[inner])
    assert np.isfinite(normals).all()
    vertices.astype("f4").tofile(folder / "strippositions")
    normals.astype("f4").tofile(folder / "stripnormals")
    np.column_stack([weight, np.zeros(len(weight))]).astype("f4").tofile(folder / "weights")
    indices.astype("i4").tofile(folder / "stripfaces")
    far_faces[~cut].tofile(folder / "remaining")
    print(f"DSM {inner.sum()} exact at all LODs, regional {outer.sum()} exact, "
          f"strip {len(indices)} triangles, removed {cut.sum()} regional triangles")


def generate(stage, normals_only):
    print(stage, flush=True)
    script = Path(__file__).resolve()
    with tempfile.TemporaryDirectory() as temp:
        command = [shutil.which("godot"), "--headless", "--path", script.parents[2] / "game",
                   "--script", script.with_suffix(".gd"), "--"]
        suffix = "_normals" if normals_only else ""
        subprocess.run([*command, "extract" + suffix, temp, stage], check=True)
        bake(Path(temp), normals_only)
        subprocess.run([*command, "pack" + suffix, temp, stage], check=True)

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stages", nargs="+", choices=["ss01", "ss02", "ss03", "ss04"])
    parser.add_argument("--normals-only", action="store_true", help="Reuse the existing strip and regional geometry")
    args = parser.parse_args()
    for stage in args.stages:
        generate(stage, args.normals_only)
