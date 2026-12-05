"""Bake the offline Peru and regional satellite images for the CDI intro."""
from io import BytesIO
import json
from urllib.parse import urlencode
from urllib.request import urlopen

import numpy as np
from PIL import Image
import rasterio
from rasterio.enums import Resampling
from rasterio.transform import from_bounds
from rasterio.vrt import WarpedVRT

from bake_stage_previews import CATALOG, OUTPUT, read_json

PERU_BOUNDS = (-89, -23, -59, -2)
PERU_WMS = "https://gibs.earthdata.nasa.gov/wms/epsg4326/best/wms.cgi"


def main():
    maps = read_json(OUTPUT / "manifest.json")
    routes = maps["routes"]
    crs, = {route["crs"] for route in routes.values()}
    whole_route = []
    for route in routes.values():
        west, south, east, north = route["bounds"]
        whole_route.extend(np.asarray(route["points"]) * [east - west, south - north] + [west, north])
    lo, hi = np.min(whole_route, axis=0), np.max(whole_route, axis=0)
    center = (lo + hi) / 2
    width, height = 1440, 960
    scale = max((hi - lo) * 1.28 / [width, height])
    half = scale * np.array([width, height]) / 2
    bounds = [*(center - half), *(center + half)]
    warp = from_bounds(*bounds, width, height)
    with urlopen(CATALOG + maps["scene"], timeout=30) as response:
        item = json.load(response)
    with rasterio.Env(GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR", GDAL_HTTP_TIMEOUT="30"):
        with rasterio.open(item["assets"]["visual"]["href"]) as source:
            with WarpedVRT(source, crs=crs, transform=warp, width=width, height=height,
                           resampling=Resampling.bilinear, nodata=0) as crop:
                image = crop.read([1, 2, 3]).transpose(1, 2, 0)
    if np.mean(np.all(image == 0, axis=2)) > 0.001:
        raise ValueError("Sentinel scene does not cover the regional crop")
    Image.fromarray(image).save(OUTPUT / "cdi_itinerary.webp", quality=89)

    params = dict(service="WMS", version="1.1.1", request="GetMap", styles="",
                  srs="EPSG:4326", bbox=",".join(map(str, PERU_BOUNDS)), width=1500, height=1050,
                  format="image/jpeg", layers="BlueMarble_NextGeneration", time="2004-08-01")
    with urlopen(PERU_WMS + "?" + urlencode(params), timeout=40) as response:
        Image.open(BytesIO(response.read())).convert("RGB").save(OUTPUT / "cdi_peru.webp", quality=90)

    west, south, east, north = PERU_BOUNDS
    lima = [(-77.0428 - west) / (east - west), (-12.0464 - north) / (south - north)]
    (OUTPUT / "cdi_intro.json").write_text(json.dumps({
        "regional_bounds": bounds,
        "lima_uv": lima,
        "peru_attribution": "NASA Earth Observatory / NASA GIBS",
    }, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
