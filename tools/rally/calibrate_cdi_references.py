"""Calibrate physical reference times and per-sector terrain metadata for CDI stages 1-8.

Reads route polylines (`game/data/rally/cdi_stage{1..4}_route.json`) and DEM climate
profiles (`game/assets/rally/cdi_stage{1..4}/climate_route_profile.json`), integrates a
forward-backward traction/braking/curvature/altitude velocity profile for a baseline
170 CV/t historic rally car, and writes:
  - Updated `game/data/competition/stages/cdi_stage{1..4}_reference.json`
  - Enriched `sector_profiles` and terrain roughness/jump descriptors in
    `game/data/competition/stages/cdi_stage{1..8}.json`
"""

from __future__ import annotations

import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
STAGES_DIR = ROOT / "game" / "data" / "competition" / "stages"
ROUTES_DIR = ROOT / "game" / "data" / "rally"
ASSETS_DIR = ROOT / "game" / "assets" / "rally"

G = 9.81

SURFACE_PHYSICS = {
    "gravel": {
        "mu_lat": 0.62,
        "a_brake": 6.2,
        "v_max": 39.5,  # ~142 km/h
        "safety_corner": 0.85,
        "base_roughness": 0.62,
    },
    "asphalt": {
        "mu_lat": 0.94,
        "a_brake": 9.2,
        "v_max": 47.5,  # ~171 km/h
        "safety_corner": 0.86,
        "base_roughness": 0.18,
    },
    "asphalt_snow": {
        "mu_lat": 0.50,
        "a_brake": 4.6,
        "v_max": 32.0,  # ~115 km/h
        "safety_corner": 0.84,
        "base_roughness": 0.30,
    },
}


def load_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def save_json(path: Path, data: dict) -> None:
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def interp_altitude_and_snow(
    progress_m: float,
    samples: list[dict],
    snow_alt_m: float | None,
    stage_surface: str,
    map_num: int,
) -> tuple[float, str]:
    if not samples:
        return 4500.0, "gravel" if stage_surface == "gravel_mud" else "asphalt"
    if progress_m <= samples[0]["progress_m"]:
        alt = float(samples[0]["altitude_m"])
    elif progress_m >= samples[-1]["progress_m"]:
        alt = float(samples[-1]["altitude_m"])
    else:
        lo, hi = 0, len(samples) - 1
        while lo + 1 < hi:
            mid = (lo + hi) // 2
            if samples[mid]["progress_m"] <= progress_m:
                lo = mid
            else:
                hi = mid
        s0, s1 = samples[lo], samples[hi]
        span = max(1e-6, float(s1["progress_m"]) - float(s0["progress_m"]))
        t = (progress_m - float(s0["progress_m"])) / span
        alt = float(s0["altitude_m"]) * (1.0 - t) + float(s1["altitude_m"]) * t

    if stage_surface == "gravel_mud":
        surf = "gravel"
    elif map_num == 4 and snow_alt_m is not None and alt >= snow_alt_m:
        surf = "asphalt_snow"
    else:
        surf = "asphalt"
    return alt, surf


def compute_curvatures(points: list[list[float]], window: int = 3) -> list[float]:
    n = len(points)
    curv = [0.0] * n
    for i in range(window, n - window):
        p0 = points[i - window]
        p1 = points[i]
        p2 = points[i + window]
        ax, az = p1[0] - p0[0], p1[2] - p0[2]
        bx, bz = p2[0] - p1[0], p2[2] - p1[2]
        cx, cz = p2[0] - p0[0], p2[2] - p0[2]
        la = math.hypot(ax, az)
        lb = math.hypot(bx, bz)
        lc = math.hypot(cx, cz)
        denom = la * lb * lc
        if denom > 1e-6:
            area2 = abs(ax * bz - az * bx)
            curv[i] = (2.0 * area2) / denom
    # Fill edges
    for i in range(window):
        curv[i] = curv[window]
        curv[n - 1 - i] = curv[n - 1 - window]
    return curv


def simulate_stage_profile(
    points: list[list[float]],
    samples: list[dict],
    snow_alt_m: float | None,
    stage_surface: str,
    map_num: int,
    sector_indices: list[int],
    reverse: bool = False,
) -> tuple[list[float], list[dict]]:
    pts = list(reversed(points)) if reverse else list(points)
    n = len(pts)

    # Cumulative 3D distance along driving direction and original progress_m
    ds = [0.0] * n
    cum = [0.0] * n
    for i in range(1, n):
        dx = pts[i][0] - pts[i - 1][0]
        dy = pts[i][1] - pts[i - 1][1]
        dz = pts[i][2] - pts[i - 1][2]
        ds[i] = math.sqrt(dx * dx + dy * dy + dz * dz)
        cum[i] = cum[i - 1] + ds[i]
    total_m = cum[-1]

    curv = compute_curvatures(pts, window=3)
    alts = [0.0] * n
    surfs = ["gravel"] * n
    grades = [0.0] * n

    for i in range(n):
        orig_prog = (total_m - cum[i]) if reverse else cum[i]
        alt, surf = interp_altitude_and_snow(orig_prog, samples, snow_alt_m, stage_surface, map_num)
        alts[i] = alt
        surfs[i] = surf

    for i in range(1, n):
        horiz = max(0.5, math.hypot(pts[i][0] - pts[i - 1][0], pts[i][2] - pts[i - 1][2]))
        grades[i] = max(-0.22, min(0.22, (alts[i] - alts[i - 1]) / horiz))
    grades[0] = grades[1] if n > 1 else 0.0

    # Corner-limited speed ceiling
    v_lim = [0.0] * n
    for i in range(n):
        sp = SURFACE_PHYSICS[surfs[i]]
        k = max(1e-5, curv[i])
        v_corner = math.sqrt(sp["mu_lat"] * G / k) * sp["safety_corner"]
        v_lim[i] = min(sp["v_max"], max(7.5, v_corner))

    # Forward pass (standing start -> acceleration with altitude & grade)
    v_fwd = [0.0] * n
    v_fwd[0] = 4.0  # launch average over first few meters
    for i in range(1, n):
        sp = SURFACE_PHYSICS[surfs[i]]
        air_density = math.exp(-alts[i] / 8500.0)
        # Baseline 170 CV/t rally car at high Andean altitude
        a_engine = 5.1 * (0.35 + 0.65 * air_density)
        a_traction = sp["mu_lat"] * G * 0.70
        v_prev = v_fwd[i - 1]
        a_drag = 0.00055 * v_prev * v_prev
        a_net = min(a_engine, a_traction) - G * grades[i] - a_drag
        a_net = max(0.35, a_net)
        v_next = math.sqrt(max(1.0, v_prev * v_prev + 2.0 * a_net * ds[i]))
        v_fwd[i] = min(v_lim[i], v_next)

    # Backward pass (braking for upcoming corners)
    v_prof = list(v_fwd)
    for i in range(n - 2, -1, -1):
        sp = SURFACE_PHYSICS[surfs[i + 1]]
        a_brk = sp["a_brake"] + G * grades[i + 1]
        a_brk = max(2.2, a_brk)
        v_allow = math.sqrt(max(1.0, v_prof[i + 1] * v_prof[i + 1] + 2.0 * a_brk * ds[i + 1]))
        if v_allow < v_prof[i]:
            v_prof[i] = v_allow

    # Map sector boundaries in driving order
    if reverse:
        # Original boundaries: [0, idx0, idx1, idx2, idx3]
        # Reversed driving boundaries: map (n - 1 - idx)
        orig_bounds = [0] + list(sector_indices)
        orig_bounds[-1] = n - 1
        rev_bounds = [n - 1 - b for b in reversed(orig_bounds)]
        bounds = rev_bounds
    else:
        bounds = [0] + list(sector_indices)
        bounds[-1] = n - 1

    sector_times: list[float] = []
    sector_profiles: list[dict] = []

    for s_idx in range(len(bounds) - 1):
        i0 = max(0, bounds[s_idx])
        i1 = min(n - 1, bounds[s_idx + 1])
        t_sec = 0.0
        dist_m = 0.0
        alt_sum = 0.0
        curv_sum = 0.0
        steep_down_m = 0.0
        steep_up_m = 0.0
        snow_m = 0.0
        gravel_m = 0.0
        count = 0

        for i in range(i0 + 1, i1 + 1):
            v_avg = max(3.5, 0.5 * (v_prof[i - 1] + v_prof[i]))
            seg_d = ds[i]
            t_sec += seg_d / v_avg
            dist_m += seg_d
            alt_sum += alts[i]
            curv_sum += curv[i]
            if grades[i] < -0.035:
                steep_down_m += seg_d
            elif grades[i] > 0.035:
                steep_up_m += seg_d
            if surfs[i] == "asphalt_snow":
                snow_m += seg_d
            elif surfs[i] == "gravel":
                gravel_m += seg_d
            count += 1

        avg_alt = alt_sum / max(1, count)
        net_elev = alts[i1] - alts[i0]
        avg_curv = curv_sum / max(1, count)
        # Curvature index normalized ~0.0 (fast/straight) to 1.0 (very twisty/hairpins)
        curv_index = min(1.0, max(0.0, (avg_curv - 0.004) / 0.022))
        snow_frac = snow_m / max(1.0, dist_m)
        gravel_frac = gravel_m / max(1.0, dist_m)
        if gravel_frac >= 0.5:
            dom_surface = "gravel_mud"
            roughness = round(0.62 + 0.14 * curv_index, 3)
            jumps = round(0.25 if map_num == 1 else 0.18, 2)
        elif snow_frac >= 0.25:
            dom_surface = "asphalt_snow"
            roughness = round(0.28 + 0.10 * snow_frac, 3)
            jumps = 0.05
        else:
            dom_surface = "asphalt"
            roughness = round(0.18 + 0.06 * curv_index, 3)
            jumps = 0.05

        sector_times.append(round(t_sec, 4))
        sector_profiles.append(
            {
                "surface": dom_surface,
                "snow_fraction": round(snow_frac, 3),
                "avg_altitude_m": round(avg_alt, 1),
                "net_elevation_m": round(net_elev, 1),
                "steep_up_fraction": round(steep_up_m / max(1.0, dist_m), 3),
                "steep_down_fraction": round(steep_down_m / max(1.0, dist_m), 3),
                "curvature_index": round(curv_index, 3),
                "roughness": roughness,
                "jumps": jumps,
                "reference_avg_kmh": round((dist_m / max(0.1, t_sec)) * 3.6, 1),
            }
        )

    return sector_times, sector_profiles


def main() -> None:
    stage_summaries = []
    for stage_num in range(1, 9):
        stage_path = STAGES_DIR / f"cdi_stage{stage_num}.json"
        stage_cfg = load_json(stage_path)
        reverse = bool(stage_cfg.get("reverse_route", False))
        map_num = stage_num if stage_num <= 4 else (9 - stage_num)

        route_doc = load_json(ROUTES_DIR / f"cdi_stage{map_num}_route.json")
        climate_doc = load_json(ASSETS_DIR / f"cdi_stage{map_num}" / "climate_route_profile.json")
        points = route_doc["points"]
        samples = climate_doc.get("samples", [])
        snow_alt = climate_doc.get("snow_transition_altitude_m")
        if snow_alt is not None:
            snow_alt = float(snow_alt)

        times, profiles = simulate_stage_profile(
            points=points,
            samples=samples,
            snow_alt_m=snow_alt,
            stage_surface=stage_cfg["surface"],
            map_num=map_num,
            sector_indices=stage_cfg["sector_checkpoint_indices"],
            reverse=reverse,
        )

        # Write reference file for forward stages 1..4 (reverse stages 5..8 use their own reference file!)
        ref_path = STAGES_DIR / f"cdi_stage{stage_num}_reference.json"
        ref_values = {f"CPUSplit{i}": [times[i]] for i in range(len(times))}
        ref_doc = {
            "basis": (
                f"Physics curvature/grade/altitude/surface velocity integration "
                f"(baseline 170 CV/t LSD rally car, CDI stage {stage_num}, "
                f"{'reverse' if reverse else 'forward'})"
            ),
            "values_seconds": ref_values,
        }
        save_json(ref_path, ref_doc)

        # Update stage config with dedicated directional reference & real terrain profile
        stage_cfg["fallback_path"] = f"res://data/competition/stages/cdi_stage{stage_num}_reference.json"
        stage_cfg["directional_reference"] = True
        stage_cfg["roughness"] = round(sum(p["roughness"] for p in profiles) / len(profiles), 3)
        stage_cfg["jumps"] = round(sum(p["jumps"] for p in profiles) / len(profiles), 2)
        stage_cfg["sector_profiles"] = profiles
        save_json(stage_path, stage_cfg)

        total_s = sum(times)
        total_km = sum(stage_cfg["sector_lengths_km"])
        avg_kmh = (total_km / (total_s / 3600.0)) if total_s > 0 else 0.0
        stage_summaries.append(
            f"SS0{stage_num} ({'REV' if reverse else 'FWD'}): {total_km:.2f} km | "
            f"{total_s:.1f}s ({int(total_s//60)}:{total_s%60:04.1f}) | avg {avg_kmh:.1f} km/h | "
            f"rough={stage_cfg['roughness']} | surfs={[p['surface'] for p in profiles]} | "
            f"elev={[p['net_elevation_m'] for p in profiles]}"
        )

    for line in stage_summaries:
        print(line)


if __name__ == "__main__":
    main()
