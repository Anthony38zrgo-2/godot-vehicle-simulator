"""Bake satellite previews from Earth Search RGB COGs and the timed Godot routes.

Requires numpy, Pillow and rasterio. Run from any directory with Python.
"""
import json
from pathlib import Path
from urllib.request import urlopen

import numpy as np
from PIL import Image
import rasterio
from rasterio.enums import Resampling
from rasterio.transform import from_bounds
from rasterio.vrt import WarpedVRT

GAME = Path(__file__).resolve().parents[3] / "game"
OUTPUT = GAME / "ui/assets/stage_maps"
CATALOG = "https://earth-search.aws.element84.com/v1/collections/sentinel-2-l2a/items/"
SCENE = "S2B_18LUN_20260807_0_L2A"
WIDTH, HEIGHT = 768, 576
MARGIN = 0.10


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def bake_route(route_path, source):
    route_id = route_path.stem.removesuffix("_route")
    profile = read_json(GAME / "assets/rally" / route_id / "climate_route_profile.json")
    geography = profile["geography"]
    east, north = geography["utm_origin_xy"]
    # The game exports its timed axis in Godot axes (+X east, -Z north).
    points = np.asarray(read_json(route_path)["points"])[:, [0, 2]]
    points = points * [1, -1] + [east, north]

    lo, hi = points.min(axis=0), points.max(axis=0)
    center = (lo + hi) / 2
    span = (hi - lo) * (1 + 2 * MARGIN)
    metres_per_pixel = max(span / [WIDTH, HEIGHT])
    half = metres_per_pixel * np.array([WIDTH, HEIGHT]) / 2
    west, south = center - half
    east, north = center + half

    affine = from_bounds(west, south, east, north, WIDTH, HEIGHT)
    with WarpedVRT(source, crs=geography["crs"], transform=affine, width=WIDTH,
                   height=HEIGHT, resampling=Resampling.bilinear, nodata=0) as crop:
        rgb = crop.read([1, 2, 3]).transpose(1, 2, 0)
    if np.any(np.all(rgb == 0, axis=2)):
        raise ValueError(f"{route_id}: satellite scene does not cover the entire crop")

    filename = route_id + ".webp"
    Image.fromarray(rgb).save(OUTPUT / filename, quality=90)
    uv = (points - [west, north]) / [east - west, south - north]
    return {
        "texture": filename,
        "crs": geography["crs"],
        "bounds": [west, south, east, north],
        "points": uv.round(6).tolist(),
    }


def main():
    with urlopen(CATALOG + SCENE, timeout=30) as response:
        item = json.load(response)
    year = item["properties"]["datetime"][:4]
    output = {
        "scene": SCENE,
        "attribution": f"Contains modified Copernicus Sentinel data {year}",
        "routes": {},
        "stages": {},
    }
    OUTPUT.mkdir(parents=True, exist_ok=True)
    configs = sorted((GAME / "data/competition/stages").glob("cdi_stage[1-8].json"))
    with rasterio.Env(GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR", GDAL_HTTP_TIMEOUT="30"):
        with rasterio.open(item["assets"]["visual"]["href"]) as source:
            for config_path in configs:
                config = read_json(config_path)
                route_path = GAME / config["route_path"].removeprefix("res://")
                route_key = route_path.stem.removesuffix("_route")
                if route_key not in output["routes"]:
                    output["routes"][route_key] = bake_route(route_path, source)
                output["stages"][config_path.stem] = {
                    "route": route_key, "reverse": config.get("reverse_route", False),
                }
    (OUTPUT / "manifest.json").write_text(
        json.dumps(output, separators=(",", ":")) + "\n", encoding="utf-8"
    )


if __name__ == "__main__":
    main()
