#!/usr/bin/env python3
"""Generador de pacenotes CMR2 para Caminos del Inca (SS01-SS08).

Reutiliza la matemática de curvas, velocidad y planificación temporal de
`tools/pacenote-tooling/` (v2 + v3) adaptada a las etapas GIS/GLB de CDI,
con el contrato estricto de vocabulario CDI:
  - Curvas (kind 1..8, direction, length, tightens/opens, distance/link)
  - Cambios de rasante (over crest / over jump / jump_maybe, en curva y en recta)
  - Peligros (care / caution) ÚNICAMENTE por:
      1. Pendiente muy fuerte (bajada o subida) al aproximarse a un serpentín peligroso
         (una sola vez por entrada de serpentín, nunca repetido en cada curva).
      2. Abismo lateral sin guardarrail (solo `caution=1` / "cuidado").

Uso:
  python tools/rally/generate_cdi_pacenotes.py --all
  python tools/rally/generate_cdi_pacenotes.py --stage cdi_stage1 cdi_stage5
  python tools/rally/generate_cdi_pacenotes.py --check
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import numpy as np
from scipy.interpolate import CubicSpline
from scipy.signal import find_peaks
from scipy.spatial import cKDTree
import trimesh

ROOT = Path(__file__).resolve().parents[2]
TOOLING_ROOT = ROOT / "tools" / "pacenote-tooling"
for _p in (
    ROOT / "tools" / "rally",
    TOOLING_ROOT / "v3",
    TOOLING_ROOT / "v2",
    TOOLING_ROOT / "deps",
):
    if str(_p) not in sys.path:
        sys.path.insert(0, str(_p))

from pacenote_analyzer_v2 import decode_cmr2_slots, pack_cmr2_word  # noqa: E402
import pacenote_analyzer_v3 as v3  # noqa: E402
from pacenote_runtime import convert_notes  # noqa: E402
from road_centerline import build_centerline  # noqa: E402
from road_geometry_analyzer import analyze as analyze_geometry  # noqa: E402
from road_validator import build_road_geometry  # noqa: E402

GENERATOR_VERSION = 1
STEP_M = 2.0
G = 9.81

# Catálogo oficial CDI (cdi_rally.json / countries_stages.json): 4 ida + 4 reversa
CDI_STAGES: List[Dict[str, Any]] = [
    {"stage_id": "cdi_stage1", "map_id": "cdi_stage1", "reverse": False, "surface": "gravel"},
    {"stage_id": "cdi_stage2", "map_id": "cdi_stage2", "reverse": False, "surface": "gravel"},
    {"stage_id": "cdi_stage3", "map_id": "cdi_stage3", "reverse": False, "surface": "asphalt"},
    {"stage_id": "cdi_stage4", "map_id": "cdi_stage4", "reverse": False, "surface": "asphalt_snow"},
    {"stage_id": "cdi_stage5", "map_id": "cdi_stage4", "reverse": True,  "surface": "asphalt_snow"},
    {"stage_id": "cdi_stage6", "map_id": "cdi_stage3", "reverse": True,  "surface": "asphalt"},
    {"stage_id": "cdi_stage7", "map_id": "cdi_stage2", "reverse": True,  "surface": "gravel"},
    {"stage_id": "cdi_stage8", "map_id": "cdi_stage1", "reverse": True,  "surface": "gravel"},
]

# Espejo exacto de game/scripts/rally/cdi_stage_guardrails.gd (en coordenadas de ida)
RUNTIME_GUARDRAIL_SERPENTIN_ZONES: Dict[str, List[Tuple[float, float]]] = {
    "cdi_stage1": [(1320.0, 2060.0), (2320.0, 3160.0), (4020.0, 4660.0)],
    "cdi_stage2": [(380.0, 1520.0), (1880.0, 3260.0)],
}
RUNTIME_GUARDRAIL_EXPLICIT_RUNS: Dict[str, List[Tuple[float, float, int]]] = {
    "cdi_stage4": [
        (2895.0, 3300.0, -1),
        (3485.0, 3545.0, 1),
        (3765.0, 3825.0, -1),
        (3870.0, 3940.0, -1),
        (3990.0, 4075.0, 1),
        (4695.0, 4750.0, 1),
        (5258.0, 5325.0, 1),
    ],
}

ALLOWED_HAZARDS = {0, 1, 2, 14}


@dataclass
class CdiConfig:
    # Pendiente muy fuerte al aproximarse a un serpentín peligroso (bajada o subida)
    serpentin_curve_min_sev: int = 5         # two / one / openhairpin / hairpin
    serpentin_alt_angle_deg: float = 55.0
    serpentin_alt_radius_m: float = 45.0
    serpentin_cluster_gap_m: float = 350.0   # Una sola alerta por zona de serpentín
    serpentin_approach_before_m: float = 65.0
    serpentin_approach_after_m: float = 35.0
    steep_grade_care_pct: float = 11.5       # |grade| >= 11.5% -> caution=1 (cuidado)
    steep_grade_caution_pct: float = 15.0    # |grade| >= 15.0% -> caution=2 (peligro)
    # Abismo lateral sin guardarrail (solo caution=1 / cuidado, métrica calibrada con cdi_stage_guardrails.gd)
    abyss_step_m: float = 4.0
    abyss_edge_offset_m: float = 3.5
    abyss_near_offset_m: float = 8.5
    abyss_far_offset_m: float = 15.5
    abyss_drop_near_m: float = 1.4
    abyss_drop_far_m: float = 4.8
    abyss_drop_outer_m: float = 2.0
    abyss_bridge_gap_m: float = 20.0
    abyss_min_len_m: float = 14.0
    abyss_cooldown_m: float = 140.0
    # Rasantes
    crest_gamma: float = 0.35
    jump_gamma: float = 0.72
    crest_min_dist_m: float = 45.0
    crest_min_delta_grade_pct: float = 4.0
    manifest_match_radius_m: float = 40.0


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        while chunk := fh.read(65536):
            h.update(chunk)
    return h.hexdigest()


def compute_source_fingerprint(map_id: str) -> str:
    """Fingerprint determinista de generador + entradas del mapa."""
    h = hashlib.sha256()
    h.update(f"cdi_pacenotes_v{GENERATOR_VERSION}:".encode("utf-8"))
    files = [
        Path(__file__).resolve(),
        ROOT / "game" / "data" / "rally" / f"{map_id}_route.json",
        ROOT / "game" / "assets" / "rally" / map_id / "manifest.json",
        ROOT / "game" / "assets" / "rally" / map_id / f"{map_id}_collision.glb",
        ROOT / "game" / "scripts" / "rally" / "cdi_stage_guardrails.gd",
    ]
    for f in files:
        h.update(f.name.encode("utf-8"))
        if f.exists():
            h.update(_sha256_file(f).encode("ascii"))
    return h.hexdigest()


def _load_collision_meshes(map_id: str) -> Dict[str, Any]:
    """Carga vértices de calzada, terreno y guardarrailes bakeados desde collision.glb."""
    glb_path = ROOT / "game" / "assets" / "rally" / map_id / f"{map_id}_collision.glb"
    scene = trimesh.load(str(glb_path), force="scene")
    road_verts: List[np.ndarray] = []
    terrain_verts: List[np.ndarray] = []
    guardrail_verts: List[np.ndarray] = []

    for node_name in scene.graph.nodes_geometry:
        transform, geom_name = scene.graph[node_name]
        geom = scene.geometry[geom_name]
        verts = np.asarray(geom.vertices, dtype=np.float64)
        if len(verts) == 0:
            continue
        if transform is not None and not np.allclose(transform, np.eye(4)):
            verts = trimesh.transformations.transform_points(verts, transform)
        lname = f"{node_name} {geom_name}".lower()
        if "guardrail" in lname:
            guardrail_verts.append(verts)
        elif "barrier" in lname:
            continue
        elif "road" in lname:
            road_verts.append(verts)
        else:
            terrain_verts.append(verts)

    road_arr = np.vstack(road_verts) if road_verts else np.zeros((0, 3), dtype=np.float64)
    terr_arr = np.vstack(terrain_verts) if terrain_verts else np.zeros((0, 3), dtype=np.float64)
    rail_arr = np.vstack(guardrail_verts) if guardrail_verts else np.zeros((0, 3), dtype=np.float64)
    return {
        "road_verts": road_arr,
        "road_tree": cKDTree(road_arr[:, [0, 2]]) if len(road_arr) else None,
        "terrain_verts": terr_arr,
        "terrain_tree": cKDTree(terr_arr[:, [0, 2]]) if len(terr_arr) else None,
        "guardrail_verts": rail_arr,
        "guardrail_tree": cKDTree(rail_arr[:, [0, 2]]) if len(rail_arr) else None,
    }


def _query_surface_y(tree: Optional[cKDTree], verts: np.ndarray, x: float, z: float,
                     ref_y: float, max_dist_xz: float = 3.5, max_dy: float = 25.0) -> Optional[float]:
    if tree is None or len(verts) == 0:
        return None
    k = min(6, len(verts))
    dists, idxs = tree.query([x, z], k=k)
    dists = np.atleast_1d(dists)
    idxs = np.atleast_1d(idxs)
    ys = []
    for d, idx in zip(dists, idxs):
        if d <= max_dist_xz:
            yv = float(verts[int(idx), 1])
            if abs(yv - ref_y) <= max_dy:
                ys.append(yv)
    if not ys:
        return None
    return float(np.median(ys))


def _surface_material_at(s_m: float, total_len: float, surface_kind: str,
                         snow_start_fwd: Optional[float], reverse: bool) -> str:
    if surface_kind == "gravel":
        return "road_gravel_1"
    if surface_kind == "asphalt":
        return "road_tarmac_1"
    if surface_kind == "asphalt_snow":
        if snow_start_fwd is not None:
            fwd_s = (total_len - s_m) if reverse else s_m
            if fwd_s >= snow_start_fwd:
                return "road_snow_1"
        return "road_tarmac_1"
    return "road_gravel_1"


def build_cdi_road_geometry(
    stage_spec: Dict[str, Any],
    route_doc: Dict[str, Any],
    manifest: Dict[str, Any],
    meshes: Dict[str, Any],
) -> Tuple[Dict[str, Any], np.ndarray]:
    """Construye el documento `geo` compatible con v3 desde route.json + collision.glb."""
    stage_id = stage_spec["stage_id"]
    reverse = bool(stage_spec["reverse"])
    surface_kind = str(stage_spec["surface"])

    raw_pts = np.asarray(route_doc["points"], dtype=np.float64)
    if reverse:
        raw_pts = raw_pts[::-1].copy()

    seg_lens = np.linalg.norm(np.diff(raw_pts, axis=0), axis=1)
    cum_raw = np.concatenate([[0.0], np.cumsum(seg_lens)])
    total_len = float(cum_raw[-1])

    n_samples = max(2, int(math.floor(total_len / STEP_M)) + 1)
    s_grid = np.arange(n_samples, dtype=np.float64) * STEP_M
    s_grid[-1] = min(s_grid[-1], total_len)

    # Interpolación spline cúbica sobre la polilínea de ruta
    cs = CubicSpline(cum_raw, raw_pts, axis=0, bc_type="natural")
    sampled = cs(s_grid)

    # Refinar altura del eje con Collision_Road cuando exista cobertura cercana
    road_tree = meshes["road_tree"]
    road_verts = meshes["road_verts"]
    for i in range(n_samples):
        ry = _query_surface_y(road_tree, road_verts, sampled[i, 0], sampled[i, 2],
                              sampled[i, 1], max_dist_xz=2.5, max_dy=4.0)
        if ry is not None:
            sampled[i, 1] = ry

    # Ancho vial desde manifest
    rw = manifest.get("source", {}).get("road_width_m", [6.0, 6.0])
    half_width = float(np.median(rw)) * 0.5 if isinstance(rw, list) and rw else 3.0
    half_width = max(2.2, min(4.0, half_width))

    snow_start_fwd = manifest.get("source", {}).get("snow_start_m_from_start")
    snow_start_fwd = float(snow_start_fwd) if snow_start_fwd is not None else None

    # Tangentes horizontales y bordes L/R con altura real de la malla vial (captura peralte)
    solved_sections: List[Dict[str, Any]] = []
    mats: List[str] = []
    for i in range(n_samples):
        i0 = max(0, i - 1)
        i1 = min(n_samples - 1, i + 1)
        fwd = sampled[i1] - sampled[i0]
        fwd[1] = 0.0
        fn = float(np.linalg.norm(fwd))
        if fn < 1e-6:
            fwd = np.array([0.0, 0.0, -1.0])
        else:
            fwd /= fn
        # Vector derecha en espacio Godot (+X derecha, +Y arriba, -Z adelante)
        right_dir = np.array([-fwd[2], 0.0, fwd[0]], dtype=np.float64)

        left_pt = sampled[i] - right_dir * half_width
        right_pt = sampled[i] + right_dir * half_width
        ly = _query_surface_y(road_tree, road_verts, left_pt[0], left_pt[2],
                              sampled[i, 1], max_dist_xz=2.2, max_dy=2.5)
        ry = _query_surface_y(road_tree, road_verts, right_pt[0], right_pt[2],
                              sampled[i, 1], max_dist_xz=2.2, max_dy=2.5)
        if ly is not None:
            left_pt[1] = ly
        if ry is not None:
            right_pt[1] = ry

        mat = _surface_material_at(float(s_grid[i]), total_len, surface_kind, snow_start_fwd, reverse)
        mats.append(mat)
        solved_sections.append({
            "s_m": float(s_grid[i]),
            "has_corridor": True,
            "solved_left_edge": left_pt.tolist(),
            "solved_right_edge": right_pt.tolist(),
            "solved_width_m": round(2.0 * half_width, 3),
            "surface_center": mat,
            "is_junction": False,
            "anomaly_flags": [],
        })

    solved = {"step_m": STEP_M, "total_length_m": total_len, "sections": solved_sections}
    cl = build_centerline(solved_sections, obstacles=None, step_m=STEP_M)
    left_arr = np.array([s["solved_left_edge"] for s in solved_sections], dtype=np.float64)
    right_arr = np.array([s["solved_right_edge"] for s in solved_sections], dtype=np.float64)
    an = analyze_geometry(cl["center"], cl["opt_line"], left_arr, right_arr, mats, step_m=STEP_M)
    geo = build_road_geometry(stage_id, solved, cl, an, raw_pts)
    return geo, raw_pts


def detect_cdi_verticals(
    geo: Dict[str, Any],
    speeds: Dict[str, np.ndarray],
    manifest: Dict[str, Any],
    reverse: bool,
    cfg: CdiConfig,
) -> List[Dict[str, Any]]:
    """Detecta cambios de rasante (crest / jump) geométricos + cruce con manifest.json."""
    secs = geo["sections"]
    s_arr = np.array([x["s_m"] for x in secs], dtype=np.float64)
    kv = np.array([x["kappa_vertical"] for x in secs], dtype=np.float64)
    grade = np.array([x["grade_pct"] for x in secs], dtype=np.float64)
    v = speeds["fast"]
    total_len = float(s_arr[-1]) if len(s_arr) else 0.0

    convex_kv = np.where(kv < 0.0, -kv, 0.0)
    cos_grade = np.cos(np.arctan(grade / 100.0))
    gamma_arr = (v ** 2 * convex_kv) / np.maximum(G * cos_grade, 1e-6)

    min_dist_samples = max(1, int(round(cfg.crest_min_dist_m / STEP_M)))
    peaks, _ = find_peaks(gamma_arr, height=cfg.crest_gamma, distance=min_dist_samples)

    win_steps = max(2, int(round(12.0 / STEP_M)))
    evts: List[Dict[str, Any]] = []
    for idx in peaks:
        i = int(idx)
        s_in = float(np.max(grade[max(0, i - win_steps):i + 1]))
        s_out = float(np.min(grade[i:min(len(grade), i + win_steps + 1)]))
        delta_grade = s_in - s_out
        if delta_grade < cfg.crest_min_delta_grade_pct:
            continue
        gamma = float(gamma_arr[i])
        vtype = "jump" if (gamma >= cfg.jump_gamma and (delta_grade >= 7.0 or s_out <= -7.0)) else "crest"
        evts.append({
            "type": vtype,
            "s": float(s_arr[i]),
            "station": i,
            "gamma": round(gamma, 3),
            "delta_grade_pct": round(delta_grade, 2),
            "priority": 88 if vtype == "jump" else 72,
            "source": "geometry",
        })

    # Cruzar contra vertical_features del manifest (crest y jump_brow; omitir compression)
    src = manifest.get("source", {})
    timed_pk = src.get("timed_source_pk_m", [50.0, total_len + 50.0])
    pk_offset = float(timed_pk[0]) if isinstance(timed_pk, list) and timed_pk else 50.0

    for vf in src.get("vertical_features", []):
        ftype = str(vf.get("type", ""))
        if ftype not in ("crest", "jump_brow"):
            continue
        r0, r1 = float(vf["range_m"][0]), float(vf["range_m"][1])
        s_fwd = 0.5 * (r0 + r1) - pk_offset
        s_pos = (total_len - s_fwd) if reverse else s_fwd
        if not (25.0 <= s_pos <= total_len - 25.0):
            continue
        i = int(np.clip(round(s_pos / STEP_M), 0, len(secs) - 1))
        local_gamma = float(np.max(gamma_arr[max(0, i - 4):min(len(gamma_arr), i + 5)]))
        want_type = "jump" if ftype == "jump_brow" else "crest"

        # ¿Ya hay un pico geométrico cercano?
        near = [e for e in evts if abs(e["s"] - s_pos) <= cfg.manifest_match_radius_m]
        if near:
            best = min(near, key=lambda e: abs(e["s"] - s_pos))
            if want_type == "jump":
                best["type"] = "jump"
                best["priority"] = 88
            best["source"] = "geometry+manifest"
            best["manifest_note"] = vf.get("note", "")
        else:
            evts.append({
                "type": want_type,
                "s": float(s_arr[i]),
                "station": i,
                "gamma": round(local_gamma, 3),
                "delta_grade_pct": round(float(vf.get("max_delta_grade", 0.065)) * 100.0, 2),
                "priority": 88 if want_type == "jump" else 72,
                "source": "manifest",
                "manifest_note": vf.get("note", ""),
            })

    evts.sort(key=lambda e: e["s"])
    # Construir campos CMR2 sin caution (caution es exclusivo de pendiente/abismo)
    out: List[Dict[str, Any]] = []
    for k, e in enumerate(evts, 1):
        hz = 1 if e["type"] == "jump" else 2
        out.append({
            "id": f"VRT_{k:03d}",
            **e,
            "fields": {**v3.ZERO_FIELDS, "surface": 1, "hazard": hz},
            "modifiers": [],
            "review_reasons": [f"gamma={e['gamma']} src={e['source']}"],
            "linked_hazard_ids": [],
            "status": "pending",
        })
    return out


def detect_steep_serpentin_hazards(
    curves: List[Dict[str, Any]],
    geo: Dict[str, Any],
    cfg: CdiConfig,
) -> List[Dict[str, Any]]:
    """Detecta zonas de serpentín peligroso con pendiente muy fuerte (subida o bajada).

    Emite UNA sola alerta por serpentín al aproximarse a su entrada (nunca repetida
    en cada curva del serpentín).
    """
    secs = geo["sections"]
    s_arr = np.array([x["s_m"] for x in secs], dtype=np.float64)
    grade_arr = np.array([x["grade_pct"] for x in secs], dtype=np.float64)

    def _is_tight(c: Dict[str, Any]) -> bool:
        return (
            int(c.get("severity_effective", 1)) >= cfg.serpentin_curve_min_sev
            or (float(c.get("angle_deg", 0.0)) >= cfg.serpentin_alt_angle_deg
                and float(c.get("radius_geom", 999.0)) <= cfg.serpentin_alt_radius_m)
        )

    tight_curves = [c for c in sorted(curves, key=lambda x: x["s_start"]) if _is_tight(c)]
    if not tight_curves:
        return []

    # Filtrar curvas cerradas que entran en zona de pendiente muy fuerte (subida o bajada)
    steep_tight: List[Tuple[Dict[str, Any], float, str]] = []
    for c in tight_curves:
        s0 = max(0.0, float(c["s_start"]) - cfg.serpentin_approach_before_m)
        s1 = min(float(s_arr[-1]), float(c["s_end"]) + cfg.serpentin_approach_after_m)
        i0 = int(np.searchsorted(s_arr, s0))
        i1 = max(i0 + 1, int(np.searchsorted(s_arr, s1, side="right")))
        win_grades = grade_arr[i0:i1]
        if len(win_grades) == 0:
            continue
        min_g = float(np.percentile(win_grades, 10))
        max_g = float(np.percentile(win_grades, 90))
        abs_peak = max(abs(min_g), abs(max_g))
        if abs_peak >= cfg.steep_grade_care_pct:
            slope_dir = "downhill" if abs(min_g) >= abs(max_g) else "uphill"
            signed_peak = min_g if slope_dir == "downhill" else max_g
            steep_tight.append((c, signed_peak, slope_dir))

    if not steep_tight:
        return []

    # Agrupar curvas cerradas con pendiente fuerte en zonas de serpentín (1 sola alerta al entrar)
    clusters: List[List[Tuple[Dict[str, Any], float, str]]] = []
    for item in steep_tight:
        c = item[0]
        if clusters and (c["s_start"] - clusters[-1][-1][0]["s_end"]) <= cfg.serpentin_cluster_gap_m:
            clusters[-1].append(item)
        else:
            clusters.append([item])

    hazards: List[Dict[str, Any]] = []
    hid = 0
    for cl in clusters:
        entry_curve = cl[0][0]
        # Exigir serpentín real: >=2 curvas cerradas en el entorno o >=1 horquilla
        near_tight = [
            c for c in tight_curves
            if entry_curve["s_start"] - 40.0 <= c["s_start"] <= cl[-1][0]["s_end"] + 160.0
        ]
        has_hairpin = any(int(c.get("severity_effective", 1)) >= 7 for c in near_tight)
        if len(near_tight) < 2 and not has_hairpin:
            continue

        worst = max(cl, key=lambda it: abs(it[1]))
        signed_peak, slope_dir = worst[1], worst[2]
        caution_lvl = 2 if abs(signed_peak) >= cfg.steep_grade_caution_pct else 1

        hid += 1
        hazards.append({
            "id": f"SLP_{hid:03d}",
            "type": "steep_serpentin",
            "s": float(entry_curve["s_start"]),
            "s_start": float(entry_curve["s_start"]),
            "s_end": float(cl[-1][0]["s_end"]),
            "station": int(entry_curve["node_start"]),
            "slope_direction": slope_dir,
            "grade_pct": round(signed_peak, 2),
            "caution_level": caution_lvl,
            "serpentin_curve_ids": [it[0]["id"] for it in cl],
            "linked_curve": entry_curve["id"],
            "priority": 90 if caution_lvl == 2 else 82,
            "status": "pending",
            "review_reasons": [
                f"serpentin ({len(near_tight)} curvas cerradas) con pendiente {slope_dir} {signed_peak:+.1f}% -> caution={caution_lvl}"
            ],
        })
    return hazards


def _has_guardrail_at(
    s_m: float,
    total_len: float,
    side_sign: int,  # -1=left, +1=right (en el sentido de la etapa actual)
    edge_pt: np.ndarray,
    drop_near: float,
    drop_far: float,
    drop_outer: float,
    map_id: str,
    reverse: bool,
    meshes: Dict[str, Any],
) -> bool:
    """True si el borde está protegido por guardarrail bakeado o de runtime."""
    # 1) Guardarrail bakeado en collision.glb (Collision_Barrier_Guardrail)
    rtree = meshes["guardrail_tree"]
    rverts = meshes["guardrail_verts"]
    if rtree is not None and len(rverts) > 0:
        d, idx = rtree.query([edge_pt[0], edge_pt[2]], k=1)
        if float(d) <= 3.0 and abs(float(rverts[int(idx), 1]) - float(edge_pt[1])) <= 3.5:
            return True

    # 2) Guardarrail de runtime (cdi_stage_guardrails.gd) en coordenadas de ida
    fwd_pk = (total_len - s_m) if reverse else s_m
    fwd_side = -side_sign if reverse else side_sign

    for z0, z1 in RUNTIME_GUARDRAIL_SERPENTIN_ZONES.get(map_id, []):
        if z0 - 8.0 <= fwd_pk <= z1 + 8.0:
            # Mismo criterio de exposición de cdi_stage_guardrails.gd:
            # zc - zn >= 1.3 and zc - zf >= 4.5 and zn - zf >= 2.0
            if drop_near >= 1.3 and drop_far >= 4.5 and drop_outer >= 2.0:
                return True

    for z0, z1, rside in RUNTIME_GUARDRAIL_EXPLICIT_RUNS.get(map_id, []):
        if rside == fwd_side and (z0 - 6.0 <= fwd_pk <= z1 + 6.0):
            return True

    return False


def detect_unprotected_abyss_hazards(
    geo: Dict[str, Any],
    curves: List[Dict[str, Any]],
    map_id: str,
    reverse: bool,
    meshes: Dict[str, Any],
    cfg: CdiConfig,
) -> List[Dict[str, Any]]:
    """Detecta zonas de abismo lateral SIN guardarrail -> solo `caution=1` (cuidado)."""
    secs = geo["sections"]
    n = len(secs)
    if n < 3:
        return []
    center = np.array([x["center"] for x in secs], dtype=np.float64)
    s_arr = np.array([x["s_m"] for x in secs], dtype=np.float64)
    total_len = float(s_arr[-1])
    terr_tree = meshes["terrain_tree"]
    terr_verts = meshes["terrain_verts"]
    if terr_tree is None or len(terr_verts) == 0:
        return []

    step_idx = max(1, int(round(cfg.abyss_step_m / STEP_M)))
    sample_indices = list(range(1, n - 1, step_idx))
    raw_runs: List[Dict[str, Any]] = []

    for side_sign, side_name in ((-1, "left"), (1, "right")):
        flags: List[bool] = []
        metrics: List[Tuple[float, float, float]] = []
        for i in sample_indices:
            fwd = center[min(n - 1, i + 1)] - center[max(0, i - 1)]
            fwd[1] = 0.0
            fn = float(np.linalg.norm(fwd))
            if fn < 1e-6:
                flags.append(False)
                metrics.append((0.0, 0.0, 0.0))
                continue
            fwd /= fn
            right_dir = np.array([-fwd[2], 0.0, fwd[0]], dtype=np.float64)
            outward = right_dir * float(side_sign)

            p_edge = center[i] + outward * cfg.abyss_edge_offset_m
            p_near = center[i] + outward * cfg.abyss_near_offset_m
            p_far = center[i] + outward * cfg.abyss_far_offset_m

            y_edge = _query_surface_y(meshes["road_tree"], meshes["road_verts"], p_edge[0], p_edge[2],
                                      center[i, 1], max_dist_xz=3.0, max_dy=4.0)
            if y_edge is None:
                y_edge = float(center[i, 1])
            y_near = _query_surface_y(terr_tree, terr_verts, p_near[0], p_near[2],
                                      center[i, 1], max_dist_xz=5.5, max_dy=25.0)
            y_far = _query_surface_y(terr_tree, terr_verts, p_far[0], p_far[2],
                                     center[i, 1], max_dist_xz=7.0, max_dy=35.0)
            if y_edge is None or y_near is None or y_far is None:
                flags.append(False)
                metrics.append((0.0, 0.0, 0.0))
                continue

            d_near = y_edge - y_near
            d_far = y_edge - y_far
            d_outer = y_near - y_far
            is_abyss = (
                d_near >= cfg.abyss_drop_near_m
                and d_far >= cfg.abyss_drop_far_m
                and d_outer >= cfg.abyss_drop_outer_m
            )
            if is_abyss:
                edge_pt = np.array([p_edge[0], y_edge, p_edge[2]], dtype=np.float64)
                protected = _has_guardrail_at(
                    float(s_arr[i]), total_len, side_sign, edge_pt,
                    d_near, d_far, d_outer, map_id, reverse, meshes,
                )
                flags.append(not protected)
            else:
                flags.append(False)
            metrics.append((d_near, d_far, d_outer))

        # Puentear huecos pequeños <= abyss_bridge_gap_m
        max_gap = max(1, int(round(cfg.abyss_bridge_gap_m / cfg.abyss_step_m)))
        k = 0
        while k < len(flags):
            if flags[k]:
                j = k + 1
                while j < len(flags) and not flags[j]:
                    j += 1
                if j < len(flags) and 0 < (j - k - 1) <= max_gap:
                    for m_i in range(k + 1, j):
                        flags[m_i] = True
                k = j
            else:
                k += 1

        # Extraer tramos contiguos >= abyss_min_len_m
        k = 0
        while k < len(flags):
            if not flags[k]:
                k += 1
                continue
            j = k
            while j + 1 < len(flags) and flags[j + 1]:
                j += 1
            s0 = float(s_arr[sample_indices[k]])
            s1 = float(s_arr[sample_indices[j]])
            if (s1 - s0) >= cfg.abyss_min_len_m:
                max_far = max(metrics[m_i][1] for m_i in range(k, j + 1))
                max_near = max(metrics[m_i][0] for m_i in range(k, j + 1))
                raw_runs.append({
                    "side": side_name,
                    "s_start": s0,
                    "s_end": s1,
                    "station": sample_indices[k],
                    "max_drop_near_m": round(max_near, 2),
                    "max_drop_far_m": round(max_far, 2),
                })
            k = j + 1

    raw_runs.sort(key=lambda r: r["s_start"])
    # Deduplicar por cooldown para no repetir "cuidado" en la misma zona de barranco
    hazards: List[Dict[str, Any]] = []
    last_emitted_s = -1e9
    hid = 0
    for r in raw_runs:
        if r["s_start"] - last_emitted_s < cfg.abyss_cooldown_m:
            continue
        # Vincular a la primera curva que solapa la zona (priorizando exterior de curva)
        overlapping = [
            c for c in curves
            if c["s_start"] <= r["s_end"] + 10.0 and c["s_end"] >= r["s_start"] - 25.0
        ]
        linked_curve = None
        if overlapping:
            outside = [c for c in overlapping if c["direction"] != r["side"]]
            chosen = outside[0] if outside else overlapping[0]
            linked_curve = chosen["id"]

        hid += 1
        last_emitted_s = r["s_start"]
        hazards.append({
            "id": f"ABY_{hid:03d}",
            "type": "unprotected_abyss",
            "side": r["side"],
            "s": r["s_start"],
            "s_start": r["s_start"],
            "s_end": r["s_end"],
            "station": r["station"],
            "max_drop_near_m": r["max_drop_near_m"],
            "max_drop_far_m": r["max_drop_far_m"],
            "caution_level": 1,  # SIEMPRE cuidado (care), nunca peligro (caution=2)
            "linked_curve": linked_curve,
            "priority": 76,
            "status": "pending",
            "fields": {**v3.ZERO_FIELDS, "caution": 1},
            "review_reasons": [
                f"abismo sin guardarrail ({r['side']}, drop@8.5m={r['max_drop_near_m']}m, drop@15.5m={r['max_drop_far_m']}m) -> caution=1"
            ],
        })
    return hazards


def _assert_cdi_word_contract(word: int, stage_id: str, call_idx: int) -> None:
    """Contrato estricto de vocabulario CDI sobre la palabra CMR2 de 32 bits."""
    w = int(word) & 0xFFFFFFFF
    kind = w & 15
    direction = (w >> 4) & 3
    distance = (w >> 6) & 15
    length = (w >> 10) & 3
    turn = (w >> 12) & 7
    surface = (w >> 15) & 3
    hazard = (w >> 17) & 15
    caution = (w >> 21) & 3
    junction = (w >> 23) & 1
    no_cut = (w >> 24) & 1
    ending = (w >> 25) & 7
    side = (w >> 28) & 3

    if hazard not in ALLOWED_HAZARDS:
        raise ValueError(f"{stage_id} call {call_idx}: hazard={hazard} prohibido en CDI")
    if junction != 0:
        raise ValueError(f"{stage_id} call {call_idx}: junction prohibido en CDI")
    if turn not in (0, 1, 2):
        raise ValueError(f"{stage_id} call {call_idx}: turn={turn} prohibido en CDI")
    if surface not in (0, 1):
        raise ValueError(f"{stage_id} call {call_idx}: surface={surface} prohibido en CDI")
    if no_cut != 0:
        raise ValueError(f"{stage_id} call {call_idx}: no_cut prohibido en CDI")
    if side != 0:
        raise ValueError(f"{stage_id} call {call_idx}: side={side} prohibido en CDI")
    if ending != 0:
        raise ValueError(f"{stage_id} call {call_idx}: ending={ending} prohibido en CDI")
    if kind == 0 and hazard == 0 and caution == 0:
        raise ValueError(f"{stage_id} call {call_idx}: palabra vacía sin curva/rasante/peligro")
    slots = decode_cmr2_slots(w)
    if not slots or any(not (0 <= sl <= 58) for sl in slots):
        raise ValueError(f"{stage_id} call {call_idx}: slots inválidos {slots}")
    _ = (direction, distance, length)


def generate_stage_pacenotes(
    stage_spec: Dict[str, Any],
    meshes_cache: Dict[str, Dict[str, Any]],
    cdi_cfg: Optional[CdiConfig] = None,
) -> Dict[str, Any]:
    """Genera pacenotes runtime + authoring + candidates para una etapa CDI."""
    cdi_cfg = cdi_cfg or CdiConfig()
    stage_id = stage_spec["stage_id"]
    map_id = stage_spec["map_id"]
    reverse = bool(stage_spec["reverse"])

    route_path = ROOT / "game" / "data" / "rally" / f"{map_id}_route.json"
    manifest_path = ROOT / "game" / "assets" / "rally" / map_id / "manifest.json"
    route_doc = json.loads(route_path.read_text(encoding="utf-8"))
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))

    if map_id not in meshes_cache:
        meshes_cache[map_id] = _load_collision_meshes(map_id)
    meshes = meshes_cache[map_id]

    geo, oriented_route = build_cdi_road_geometry(stage_spec, route_doc, manifest, meshes)

    # Configurar v3 para vehículos clásicos andinos y cooldown limpio
    v3_cfg = v3.V3Config(
        vmax=(40.0, 46.0, 52.0),
        crest_gamma=cdi_cfg.crest_gamma,
        jump_gamma=cdi_cfg.jump_gamma,
        crest_min_dist_m=cdi_cfg.crest_min_dist_m,
        crest_min_delta_grade_pct=cdi_cfg.crest_min_delta_grade_pct,
        caution_cooldown_m=110.0,
        caution_cooldown_s=5.5,
    )

    # 1. Curvas + severidad efectiva
    curves = v3.detect_curves(geo, v3_cfg)
    for k, c in enumerate(curves, 1):
        c["id"] = f"EVT_{k:03d}"
    speeds = v3.compute_speed_profiles(geo, v3_cfg)
    v3.apply_effective_severity(curves, geo, speeds, v3_cfg)
    for c in curves:
        c["severity_effective"] = int(max(1, min(8, int(c["severity_effective"]))))
    detected_curves = curves
    curves, _grouped = v3.group_consecutive_curves(curves, gap_m=55.0)
    s_grid = np.arange(len(speeds["nominal"]), dtype=np.float64) * STEP_M
    for c in curves:
        c["severity_effective"] = int(max(1, min(8, int(c["severity_effective"]))))
        c["priority"] = min(95, 35 + 6 * int(c["severity_effective"]))
        c["kind_str"] = v3.SEVERITY_NAMES.get(int(c["severity_effective"]), "three")
        c["speed_ms"] = float(np.interp(c["s_start"], s_grid, speeds["nominal"]))
        c["speed_scenarios_ms"] = {
            "conservative": round(float(np.interp(c["s_apex"], s_grid, speeds["conservative"])), 1),
            "nominal": round(float(np.interp(c["s_apex"], s_grid, speeds["nominal"])), 1),
            "fast": round(float(np.interp(c["s_apex"], s_grid, speeds["fast"])), 1),
        }
        c["_hazards"] = []
        c["_cdi_caution"] = 0

    # 2. Cambios de rasante (en curva Y sueltos en recta)
    verticals = detect_cdi_verticals(geo, speeds, manifest, reverse, cdi_cfg)
    for v in verticals:
        for c in curves:
            if c["s_start"] - 35.0 <= v["s"] <= c["s_end"] + 15.0:
                hz = 1 if v["type"] == "jump" else 2
                c["_hazards"].append({
                    "id": v["id"],
                    "hz": hz,
                    "side": 0,
                    "no_cut": False,
                    "turn": 0,
                    "priority": v["priority"],
                    "label": v["type"],
                })
                if v["type"] == "jump":
                    c["jump_here"] = True
                else:
                    c["crest_here"] = True
                v["status"] = "absorbed"
                v["linked_curve"] = c["id"]
                break

    # 3. Peligros exclusivos CDI:
    #    A) Pendiente muy fuerte al aproximarse a un serpentín peligroso (1 vez por serpentín)
    #    B) Abismo sin guardarrail (solo caution=1 / cuidado)
    steep_hazards = detect_steep_serpentin_hazards(curves, geo, cdi_cfg)
    abyss_hazards = detect_unprotected_abyss_hazards(geo, curves, map_id, reverse, meshes, cdi_cfg)

    curve_by_id = {c["id"]: c for c in curves}
    for h in steep_hazards:
        host = curve_by_id.get(h["linked_curve"])
        if host is not None:
            host["_cdi_caution"] = max(int(host.get("_cdi_caution", 0)), int(h["caution_level"]))
            host["linked_hazard_ids"] = list(host.get("linked_hazard_ids", [])) + [h["id"]]
            h["status"] = "absorbed"

    standalone_abyss: List[Dict[str, Any]] = []
    for h in abyss_hazards:
        host = curve_by_id.get(h["linked_curve"]) if h.get("linked_curve") else None
        if host is not None:
            host["_cdi_caution"] = max(int(host.get("_cdi_caution", 0)), 1)
            host["linked_hazard_ids"] = list(host.get("linked_hazard_ids", [])) + [h["id"]]
            h["status"] = "absorbed"
        else:
            h["kind"] = "hazard"
            standalone_abyss.append(h)

    # 4. Secuencia principal: curvas + rasantes sueltos + abismos sueltos sin guardarrail
    seq: List[Dict[str, Any]] = []
    for c in curves:
        c["kind"] = "curve"
        seq.append(c)
    for v in verticals:
        if v.get("status") != "absorbed":
            v["kind"] = "hazard"
            seq.append(v)
    for h in standalone_abyss:
        seq.append(h)
    seq.sort(key=lambda e: (e.get("s_start", e.get("s", 0.0)), -e.get("priority", 0)))

    # Aplicar _cdi_caution en _compose_words mediante wrapper temporal o preparando fields
    # En v3, plan_and_emit llama a _compose_words(e). Inyectamos la composición CDI limpia:
    orig_compose = v3._compose_words

    def _compose_cdi_words(e: Dict[str, Any]) -> List[Dict[str, Any]]:
        if e.get("kind") == "curve":
            f = v3._curve_base_fields(e)
            # Asegurar solo turn in {0,1,2}
            if f.get("turn", 0) not in (0, 1, 2):
                f["turn"] = 0
            linked = list(e.get("_hazards", []))
            if linked:
                top = max(linked, key=lambda h: h.get("priority", 0))
                if top.get("hz") in (1, 2, 14):
                    f["hazard"] = int(top["hz"])
                    f["surface"] = 1
            elif e.get("crest_here"):
                f["hazard"] = 2
                f["surface"] = 1
            elif e.get("jump_here"):
                f["hazard"] = 1
                f["surface"] = 1
            if int(e.get("_cdi_caution", 0)) > 0:
                f["caution"] = int(e["_cdi_caution"])
            return [{
                "word": pack_cmr2_word(**{**f, "distance": e.get("distance", 0)}),
                "fields": dict(f),
                "event_id": e.get("id"),
                "s_start": e.get("s_start"),
                "s_end": e.get("s_end"),
            }]
        f = dict(v3.ZERO_FIELDS)
        f.update(e.get("fields", {}))
        return [{
            "word": pack_cmr2_word(**{**f, "distance": e.get("distance", 0)}),
            "fields": dict(f),
            "event_id": e.get("id"),
            "s_start": e.get("s_start", e.get("s")),
            "s_end": e.get("s_end", e.get("s")),
        }]

    cum_route = np.concatenate([[0.0], np.cumsum(np.linalg.norm(np.diff(oriented_route, axis=0), axis=1))])
    t_of_s = speeds["t"]
    for i, e in enumerate(seq):
        e.setdefault("deg_level", 0)
        e.setdefault("review_reasons", [])
        gap = e.get("gap_prev_m", 0.0) if i else 0.0
        bc = bool(i) and ("severity_effective" in seq[i - 1]) and ("severity_effective" in e)
        e["distance"] = 0 if i == 0 else v3._distance_class(gap, both_curves=bc)

    try:
        v3._compose_words = _compose_cdi_words
        runtime_calls, dropped = v3.plan_and_emit(seq, cum_route, t_of_s, s_grid, v3_cfg)
    finally:
        v3._compose_words = orig_compose

    # Enriquecer metadatos y validar contrato estricto CDI
    by_ev = {e.get("id", ""): e for e in seq}
    authoring_curves: List[Dict[str, Any]] = []
    for w in runtime_calls:
        _assert_cdi_word_contract(w["word"], stage_id, int(w["call_index"]))
        e = by_ev.get(w.get("event_id", ""), {})
        authoring_curves.append({
            "call_word_hex": f"0x{w['word'] & 0xFFFFFFFF:08x}",
            "call_index": int(w["call_index"]),
            "curve_id": e.get("id", f"EVT_{w['call_index']:03d}"),
            "advisory_gate_node": int(w["advisory_gate_node"]),
            "route_distance_m": round(float(w["route_distance_m"]), 2),
            "s_start": w.get("s_start", e.get("s_start", e.get("s", 0.0))),
            "s_end": w.get("s_end", e.get("s_end", e.get("s", 0.0))),
            "kind_str": e.get("kind_str", e.get("type", "hazard")),
            "direction": e.get("direction"),
            "link": w.get("link"),
        })

    # Convertir a formato runtime Godot (calls + gates 3D)
    oriented_route_doc = {"points": oriented_route.tolist()}
    runtime_doc = convert_notes({"curves": authoring_curves}, oriented_route_doc, stage_id)
    runtime_doc["map_id"] = map_id
    runtime_doc["reverse_route"] = reverse
    runtime_doc["generator"] = {
        "tool": "tools/rally/generate_cdi_pacenotes.py",
        "version": GENERATOR_VERSION,
        "source_fingerprint": compute_source_fingerprint(map_id),
        "vocabulary": "cdi_curves_crests_steep_serpentin_unprotected_abyss",
    }

    # Trazabilidad de eventos emitidos/absorbidos
    idx_by_event: Dict[str, List[int]] = {}
    for w in runtime_calls:
        idx_by_event.setdefault(str(w.get("event_id", "")), []).append(int(w["call_index"]))

    for h in verticals + steep_hazards + abyss_hazards:
        if h.get("linked_curve"):
            h["emitted_call_ids"] = list(idx_by_event.get(h["linked_curve"], []))
        else:
            h["emitted_call_ids"] = list(idx_by_event.get(h["id"], []))

    candidates: List[Dict[str, Any]] = []
    for c in detected_curves:
        candidates.append({
            "id": c["id"], "type": "curve",
            "s_start": c["s_start"], "s_apex": c["s_apex"], "s_end": c["s_end"],
            "direction": c["direction"], "angle_deg": c["angle_deg"],
            "radius_geom": c["radius_geom"],
            "grade_p85_down_pct": c.get("grade_p85_down_pct", 0.0),
            "severity_geometric": c["severity_geometric"],
            "severity_effective": c["severity_effective"],
            "modifiers": c["modifiers"],
            "linked_hazard_ids": c.get("linked_hazard_ids", []),
            "status": c.get("status", "pending"),
            "emitted_call_ids": c.get("emitted_call_ids", []),
            "review_reasons": c.get("review_reasons", []),
        })
    for h in verticals + steep_hazards + abyss_hazards:
        candidates.append({k: val for k, val in h.items() if k != "fields"})

    # Escribir artefactos runtime y documentación
    pace_out = ROOT / "game" / "data" / "rally" / "pacenotes" / f"{stage_id}.json"
    docs_dir = ROOT / "game" / "docs" / "rally" / "pacenotes"
    pace_out.parent.mkdir(parents=True, exist_ok=True)
    docs_dir.mkdir(parents=True, exist_ok=True)

    pace_out.write_text(
        json.dumps(runtime_doc, ensure_ascii=False, indent=2, default=v3._json_default) + "\n",
        encoding="utf-8",
    )
    (docs_dir / f"{stage_id}_authoring.json").write_text(
        json.dumps({
            "stage": stage_id,
            "map_id": map_id,
            "reverse_route": reverse,
            "generator": "generate_cdi_pacenotes.py",
            "version": GENERATOR_VERSION,
            "curves": authoring_curves,
        }, ensure_ascii=False, indent=2, default=v3._json_default) + "\n",
        encoding="utf-8",
    )
    (docs_dir / f"{stage_id}_candidates.json").write_text(
        json.dumps({
            "stage": stage_id,
            "map_id": map_id,
            "reverse_route": reverse,
            "generator": "generate_cdi_pacenotes.py",
            "version": GENERATOR_VERSION,
            "events": candidates,
        }, ensure_ascii=False, indent=2, default=v3._json_default) + "\n",
        encoding="utf-8",
    )

    n_curves = sum(1 for w in runtime_calls if 1 <= (w["word"] & 15) <= 8)
    n_crests = sum(1 for w in runtime_calls if ((w["word"] >> 17) & 15) in (1, 2, 14))
    n_care = sum(1 for w in runtime_calls if ((w["word"] >> 21) & 3) == 1)
    n_caut = sum(1 for w in runtime_calls if ((w["word"] >> 21) & 3) == 2)
    print(
        f"[CDI Pacenotes] {stage_id:10s} ({'REV' if reverse else 'FWD'}) -> "
        f"{len(runtime_calls):2d} llamadas "
        f"(curvas={n_curves}, rasantes={n_crests}, care={n_care}, caution={n_caut}, "
        f"serpentines={len(steep_hazards)}, abismos_sin_rail={len(abyss_hazards)}, dropped={len(dropped)})"
    )
    return runtime_doc


def check_freshness(stage_ids: List[str]) -> Tuple[bool, List[str]]:
    """Verifica si todos los pacenotes CDI existen, son válidos y coinciden con el fingerprint."""
    by_id = {s["stage_id"]: s for s in CDI_STAGES}
    stale: List[str] = []
    fp_cache: Dict[str, str] = {}
    for sid in stage_ids:
        spec = by_id[sid]
        map_id = spec["map_id"]
        if map_id not in fp_cache:
            fp_cache[map_id] = compute_source_fingerprint(map_id)
        path = ROOT / "game" / "data" / "rally" / "pacenotes" / f"{sid}.json"
        if not path.exists():
            stale.append(f"{sid} (ausente)")
            continue
        try:
            doc = json.loads(path.read_text(encoding="utf-8"))
        except Exception:
            stale.append(f"{sid} (JSON inválido)")
            continue
        gen = doc.get("generator", {})
        if (
            not doc.get("calls")
            or not doc.get("gates")
            or gen.get("version") != GENERATOR_VERSION
            or gen.get("source_fingerprint") != fp_cache[map_id]
        ):
            stale.append(f"{sid} (desactualizado)")
    return (len(stale) == 0), stale


def main() -> int:
    parser = argparse.ArgumentParser(description="Generador de pacenotes CMR2 para CDI (SS01-SS08)")
    parser.add_argument("--all", action="store_true", help="Generar todas las etapas CDI (cdi_stage1..8)")
    parser.add_argument("--stage", nargs="+", help="Lista específica de etapas (p. ej. cdi_stage1 cdi_stage5)")
    parser.add_argument("--check", action="store_true", help="Solo comprobar si los JSON están actualizados (exit 0=OK, 2=stale)")
    args = parser.parse_args()

    valid_ids = [s["stage_id"] for s in CDI_STAGES]
    if args.stage:
        unknown = [s for s in args.stage if s not in valid_ids]
        if unknown:
            print(f"Etapas desconocidas: {unknown}. Válidas: {valid_ids}", file=sys.stderr)
            return 1
        target_ids = args.stage
    else:
        target_ids = valid_ids

    if args.check:
        ok, stale = check_freshness(target_ids)
        if ok:
            print(f"[CDI Pacenotes] OK: {len(target_ids)} etapas actualizadas.")
            return 0
        print(f"[CDI Pacenotes] STALE: {', '.join(stale)}")
        return 2

    by_id = {s["stage_id"]: s for s in CDI_STAGES}
    meshes_cache: Dict[str, Dict[str, Any]] = {}
    for sid in target_ids:
        generate_stage_pacenotes(by_id[sid], meshes_cache)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
