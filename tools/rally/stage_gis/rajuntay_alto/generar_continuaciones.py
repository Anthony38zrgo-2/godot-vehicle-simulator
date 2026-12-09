"""Project the adjacent CDI roads onto the exported terrain without moving the timed road."""
import argparse
from collections import defaultdict
import csv
import hashlib
import json
from pathlib import Path

import numpy as np
from rasterio.warp import transform
from scipy.spatial import cKDTree
from shapely import STRtree, constrained_delaunay_triangles, get_parts, orient_polygons, polygons, union_all
from shapely.geometry import LineString, MultiPoint
from shapely.ops import split, substring

from generar_sectores import accessor, read_glb, write_glb


ASSETS = Path(__file__).resolve().parents[4] / "game/assets/rally"
COLLISION_REACH_M = 32.0
ROAD_HALF_WIDTH_M = 3.0
MATERIALS = [
    {"name": "road_gravel_cdi", "pbrMetallicRoughness": {"metallicFactor": 0}},
    {"name": "road_asphalt_cdi", "pbrMetallicRoughness": {"metallicFactor": 0}},
]


def stage_axis(source, stage):
    file, = source.glob(f"SS0{stage}_*/*/SS0{stage}_Carretera_Spline_3D_Nodes.csv")
    with file.open(encoding="utf-8-sig", newline="") as stream:
        rows = list(csv.DictReader(stream))
    axis = np.array([[float(row[key]) for key in ("x_utm_corr", "y_utm_corr")] for row in rows])
    last_osm = tuple(float(rows[-1][key]) for key in ("lon_wgs84", "lat_wgs84"))
    return axis, last_osm, file.parent


def central_descent(source, start):
    network = json.loads((source / "SS04_OSM_Red_Vial_WGS84.geojson").read_text(encoding="utf-8"))
    adjacent = defaultdict(set)
    for feature in network["features"]:
        if feature["properties"].get("name") != "Carretera Central":
            continue
        coords = [tuple(p[:2]) for p in feature["geometry"]["coordinates"]]
        for a, b in zip(coords, coords[1:]):
            adjacent[a].add(b)
            adjacent[b].add(a)
    # The approved axis enters this OSM node from the southwest.
    previous = min(adjacent[start], key=lambda vertex: vertex[0])
    path = [start]
    distance = 0.0
    while distance < 1850.0:
        current = path[-1]
        options = adjacent[current] - {previous}
        if not options and distance >= 350.0:
            break  # The supplied OSM extract ends on this side of the pass.
        if len(options) != 1:
            raise ValueError(f"Resolve the Carretera Central alignment at {current}: {options}")
        following = options.pop()
        distance += float(np.linalg.norm(np.subtract(following, current))) * 110000.0
        path.append(following)
        previous = current
    lon, lat = zip(*path)
    return np.column_stack(transform("EPSG:4326", "EPSG:32718", lon, lat))


def mesh_triangles(path, selected, bounds):
    doc, binary = read_glb(path)
    result = []
    for node in doc["nodes"]:
        if not selected(node["name"]):
            continue
        if set(node) - {"name", "mesh"}:
            raise ValueError(f"Expected baked coordinates in {path}: {node['name']}")
        for primitive in doc["meshes"][node["mesh"]]["primitives"]:
            vertex = accessor(doc, binary, primitive["attributes"]["POSITION"])
            faces = accessor(doc, binary, primitive["indices"]).reshape((-1, 3))
            xyz = vertex[faces]
            xz = xyz[:, :, [0, 2]]
            keep = np.all((xz.max(axis=1) >= bounds[:2]) & (xz.min(axis=1) <= bounds[2:]), axis=1)
            xyz = xyz[keep].astype(np.float64)
            # Discard vertical faces before using XZ as the interpolation plane.
            cross = np.cross(xyz[:, 1] - xyz[:, 0], xyz[:, 2] - xyz[:, 0])
            result.append(xyz[np.abs(cross[:, 1]) > 1e-7])
    return np.concatenate(result) if result else np.empty((0, 3, 3))


def ground_plane(triangle):
    a, b, c = triangle
    normal = np.cross(b - a, c - a)
    normal *= np.sign(normal[1])
    normal /= np.linalg.norm(normal)
    gradient = -normal[[0, 2]] / normal[1]
    return gradient, a[1] - gradient @ a[[0, 2]], normal


def visible_ground(patch, gradient, intercept, other_surfaces, other_index, prefer_other):
    """Keep only the upper of the mid-distance and regional terrain surfaces."""
    for index in other_index.query(patch, predicate="intersects"):
        other_polygon, other_gradient, other_intercept = other_surfaces[index]
        overlap = patch.intersection(other_polygon)
        if overlap.area < 1e-7:
            continue
        delta = other_gradient - gradient
        distance = other_intercept - intercept
        if np.linalg.norm(delta) < 1e-9:
            if distance > 1e-7 or (prefer_other and abs(distance) <= 1e-7):
                patch = patch.difference(overlap)
            continue
        xmin, ymin, xmax, ymax = overlap.bounds
        corners = np.array([[xmin, ymin], [xmin, ymax], [xmax, ymin], [xmax, ymax]])
        heights = corners @ delta + distance
        if heights.max() <= 0.0:
            continue
        if heights.min() >= 0.0:
            patch = patch.difference(overlap)
            continue
        origin = corners.mean(axis=0)
        boundary = origin - delta * (origin @ delta + distance) / (delta @ delta)
        along = delta[::-1] * [1, -1]
        along *= (np.hypot(xmax - xmin, ymax - ymin) + 1.0) / np.linalg.norm(along)
        divider = LineString([boundary - along, boundary + along])
        for polygon in get_parts(overlap):
            if polygon.area < 1e-7:
                continue
            for side in get_parts(split(polygon, divider)):
                if np.asarray(side.representative_point().coords[0]) @ delta + distance > 0.0:
                    patch = patch.difference(side)
    return patch


def drape(triangles, ribbon, line, forward, station_offset, occluders=(), prefer_other=False):
    positions, normals = [], []
    if not len(triangles) or ribbon.is_empty:
        return None
    other_surfaces = []
    if len(occluders):
        for polygon, triangle in zip(polygons(occluders[:, :, [0, 2]]), occluders):
            if polygon.intersects(ribbon):
                gradient, intercept, _ = ground_plane(triangle)
                other_surfaces.append((polygon, gradient, intercept))
    other_index = STRtree([surface[0] for surface in other_surfaces])
    terrain_polygons = polygons(triangles[:, :, [0, 2]])
    for terrain, ground in zip(terrain_polygons, triangles):
        if not terrain.intersects(ribbon):
            continue
        clipped = terrain.intersection(ribbon)
        if clipped.area < 1e-7:
            continue
        gradient, intercept, normal = ground_plane(ground)
        if other_surfaces:
            clipped = visible_ground(clipped, gradient, intercept, other_surfaces, other_index, prefer_other)
        # Clipping first makes every road face follow the exact source triangle.
        for face in get_parts(constrained_delaunay_triangles(clipped)):
            if face.area < 1e-7:
                continue
            xz = np.asarray(orient_polygons(face, exterior_cw=True).exterior.coords)[:3]
            y = xz @ gradient + intercept
            positions.extend(np.column_stack((xz[:, 0], y + 0.045, xz[:, 1])))
            normals.extend([normal] * 3)
    if not positions:
        return None
    positions = np.asarray(positions, dtype="<f4")
    knots = np.asarray(line.coords)
    stations = np.r_[0.0, np.cumsum(np.linalg.norm(np.diff(knots, axis=0), axis=1))]
    xz = positions[:, [0, 2]]
    _, near = cKDTree(knots).query(xz, k=2)
    segments = np.clip(np.column_stack((near - 1, near)), 0, len(knots) - 2)
    origins = knots[segments]
    delta = knots[segments + 1] - origins
    span = np.linalg.norm(delta, axis=2)
    fraction = np.clip(((xz[:, None] - origins) * delta).sum(axis=2) / span**2, 0, 1)
    residual = xz[:, None] - origins - delta * fraction[:, :, None]
    closest = np.argmin(np.sum(residual**2, axis=2), axis=1)
    row = np.arange(len(positions))
    segment = segments[row, closest]
    along = stations[segment] + span[row, closest] * fraction[row, closest]
    direction = delta[row, closest]
    across = (direction[:, 0] * residual[row, closest, 1] -
              direction[:, 1] * residual[row, closest, 0]) / span[row, closest]
    lateral = np.clip(0.5 + forward * across / (2 * ROAD_HALF_WIDTH_M), 0.0, 1.0)
    station = station_offset + forward * along
    attributes = {"POSITION": positions, "NORMAL": np.asarray(normals, dtype="<f4"),
                  "TEXCOORD_0": np.column_stack((lateral, station / 4.0)).astype("<f4"),
                  "TEXCOORD_1": np.column_stack((lateral, station)).astype("<f4")}
    return attributes, np.arange(len(positions), dtype="<u4").reshape((-1, 3))


def align_apron(line, road):
    """Start on the exact exported cap, then ease onto the shared GIS axis."""
    origin = np.asarray(line.coords[0])
    heading = np.asarray(line.interpolate(7).coords[0]) - origin
    heading /= np.linalg.norm(heading)
    lateral = heading[::-1] * [1, -1]
    axes = np.stack((heading, lateral), axis=1)
    points = (road[:, :, [0, 2]].reshape(-1, 2) - origin) @ axes
    window = points[np.all(abs(points) < [22, 7], axis=1)]
    hull = MultiPoint(window).convex_hull.simplify(0.012)
    cap = np.asarray(hull.exterior.coords)[:-1]
    cap = cap[cap[:, 0] > 10.0]
    if len(cap) != 2 or not np.isclose(np.linalg.norm(cap[1] - cap[0]), 6.0, atol=0.05):
        raise ValueError(f"Could not locate the exported road cap at {origin}: {cap}")
    cap = cap @ axes.T + origin
    start = cap.mean(axis=0)
    tangent = (cap[1] - cap[0])[::-1] * [1, -1]
    tangent *= np.sign(tangent @ heading) / np.linalg.norm(tangent)
    join = 48.0
    end = np.asarray(line.interpolate(join).coords[0])
    end_tangent = np.asarray(line.interpolate(join + 2).coords[0]) - np.asarray(line.interpolate(join - 2).coords[0])
    end_tangent /= np.linalg.norm(end_tangent)
    handle = np.linalg.norm(end - start) / 3.0
    start_handle = start + tangent * handle
    end_handle = end - end_tangent * handle
    t = np.linspace(0.0, 1.0, 73)[:, None]
    curve = (1 - t)**3 * start + 3 * (1 - t)**2 * t * start_handle + 3 * (1 - t) * t**2 * end_handle + t**3 * end
    return LineString([*curve, *list(substring(line, join, line.length).coords)[1:]])


def add_context(meshes, folder, track, line, surface, forward, offset):
    collision = folder / f"{track}_collision.glb"
    visual = folder / f"{track}_visual.glb"
    # Only the first metres approach the existing apron. Cut against the actual
    # exported road footprint so the two road materials never overlap there.
    seam = substring(line, 0.0, 32.0).buffer(12.0)
    road = mesh_triangles(collision, lambda name: name.startswith("Collision_Road"), np.asarray(seam.bounds))
    main = union_all(polygons(road[:, :, [0, 2]]), grid_size=0.001)
    line = align_apron(line, road)
    ribbon = line.buffer(ROAD_HALF_WIDTH_M, cap_style="flat", join_style="round").difference(main)
    bounds = np.asarray(ribbon.bounds)
    detail = mesh_triangles(collision, lambda name: name.startswith("Collision_Terrain_Dirt"), bounds)
    backdrop = mesh_triangles(visual, lambda name: name == "Rajuntay DEM fondo", bounds)
    detailed_coverage = union_all(polygons(detail[:, :, [0, 2]]), grid_size=0.001)
    regional = mesh_triangles(visual, lambda name: name == "Rajuntay Regional DEM", bounds)
    # The 12 m generated apron already occupies part of the reachable corridor.
    reachable = substring(line, 0, COLLISION_REACH_M - 12.0).buffer(ROAD_HALF_WIDTH_M, cap_style="flat")
    group = "Asphalt" if surface == 1 else "Gravel"
    distant = ribbon.difference(detailed_coverage)
    pieces = ((detail, ribbon.intersection(reachable), "Drive", ()),
              (detail, ribbon.difference(reachable), "Terrain", ()),
              (backdrop, distant, "Backdrop", regional),
              (regional, distant, "Regional", backdrop))
    for faces, polygon, part, occluders in pieces:
        result = drape(faces, polygon, line, forward, offset + 12.0 * forward, occluders, part == "Regional")
        if result is not None:
            end = "After" if forward > 0 else "Before"
            meshes[f"RoadContext{group}{part}{end}"] = [(*result, surface)]
    print(f"{track} {group} {line.length:.0f} m source, {len(meshes)} meshes")


def build(source):
    routes = {stage: stage_axis(source, stage) for stage in (2, 3, 4)}
    descent = central_descent(routes[4][2], routes[4][1])
    plans = {
        2: [(routes[3][0], 450.0, 1, 1)],
        3: [(routes[2][0][::-1], 250.0, 0, -1), (routes[4][0], 700.0, 1, 1)],
        4: [(routes[3][0][::-1], 950.0, 1, -1), (descent, 1850.0, 1, 1)],
    }
    for stage, plan in plans.items():
        track = f"cdi_stage{stage}"
        folder = ASSETS / track
        origin = routes[stage][0][0]
        route = json.loads((ASSETS.parents[1] / "data/rally" / f"{track}_route.json").read_text(encoding="utf-8"))
        finish = route["total_route_length_m"]
        meshes = {}
        for axis, distance, surface, forward in plan:
            line = LineString((axis - origin) * [1, -1])
            line = substring(line, 0, min(distance, line.length))
            add_context(meshes, folder, track, line, surface, forward, 0.0 if forward < 0 else finish + 50)
        path = folder / "road_context.glb"
        count = write_glb(path, meshes, {"materials": MATERIALS})
        manifest_path = folder / "manifest.json"
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        manifest["road_context"] = {"path": path.name, "generator": "generar_continuaciones.py",
                                    "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
                                    "size_bytes": path.stat().st_size, "triangles": count}
        manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="RallyManiacAssets/stages directory")
    build(parser.parse_args().source)
