"""Fast (<1s) offline physical auditor for road banking, crests, compressions, and waterbars.

Runs in system Python (numpy/scipy/PIL) without launching Blender, sharing exact
geometry math with `geometria_vial.py`.
"""
import argparse
from bisect import bisect_left
import json
import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

from geometria_vial import (
    G_ACCEL,
    apply_banking,
    cross_section_z_offset,
    evaluate_vertical_features,
    solve_variable_weight_grade,
    validate_vertical_deltas,
)

BASE = Path(__file__).resolve().parent


def _tri_smooth(values, radius, pin_ends=False):
    n = len(values)
    out = [0.0] * n
    for i in range(n):
        if pin_ends and i in (0, n - 1):
            out[i] = values[i]
            continue
        num = 0.0
        den = 0.0
        for j in range(max(0, i - radius), min(n, i + radius + 1)):
            w = radius + 1 - abs(i - j)
            num += values[j] * w
            den += w
        out[i] = num / den
    return out


def _build_ground_sampler(terrain, origin):
    grid = {}
    for x, y, z in terrain:
        ox, oy, oz = x - origin[0], y - origin[1], z - origin[2]
        grid[(round(ox, 3), round(oy, 3))] = oz
    xs = sorted({k[0] for k in grid})
    ys = sorted({k[1] for k in grid})
    dx = xs[1] - xs[0]
    dy = ys[1] - ys[0]
    nx, ny = len(xs), len(ys)

    def ground(x, y):
        gx = max(0.0, min(nx - 1.001, (x - xs[0]) / dx))
        gy = max(0.0, min(ny - 1.001, (y - ys[0]) / dy))
        ix, iy = int(math.floor(gx)), int(math.floor(gy))
        fx, fy = gx - ix, gy - iy
        z00 = grid.get((xs[ix], ys[iy]), 0.0)
        z10 = grid.get((xs[ix + 1], ys[iy]), z00)
        z01 = grid.get((xs[ix], ys[iy + 1]), z00)
        z11 = grid.get((xs[ix + 1], ys[iy + 1]), z00)
        return (1 - fy) * ((1 - fx) * z00 + fx * z10) + fy * ((1 - fx) * z01 + fx * z11)

    return ground


def _sample_stage(scene_data):
    route = scene_data["route"]
    distances = [0.0]
    for a, b in zip(route, route[1:]):
        distances.append(distances[-1] + math.hypot(b[0] - a[0], b[1] - a[1]))
    sample_pks = [min(distances[-1], 2.0 * i) for i in range(math.ceil(distances[-1] / 2.0) + 1)]
    source_pks = scene_data["source_pks"]
    gate_indices = []
    for gate_pk in scene_data["timing_pks"]:
        k = bisect_left(source_pks, gate_pk)
        w = (gate_pk - source_pks[k - 1]) / (source_pks[k] - source_pks[k - 1])
        gate_dist = distances[k - 1] + w * (distances[k] - distances[k - 1])
        idx = min(range(1, len(sample_pks) - 1), key=lambda i: abs(sample_pks[i] - gate_dist))
        sample_pks[idx] = gate_dist
        gate_indices.append(idx)

    samples = []
    j = 0
    for pk in sample_pks:
        while distances[j + 1] < pk:
            j += 1
        span = distances[j + 1] - distances[j]
        t = (pk - distances[j]) / span if span > 0 else 0.0
        a, b = route[j], route[j + 1]
        samples.append([a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t])
    return samples, tuple(gate_indices)


def _legacy_elevations(samples):
    ref = _tri_smooth([p[2] for p in samples], 20)
    elev = _tri_smooth(_tri_smooth(ref, 35), 18)
    for end, direction in ((0, 1), (-1, -1)):
        corr = ref[end] - elev[end]
        for i in range(40):
            elev[end + direction * i] += corr * ((1.0 - i / 40.0) ** 2)
    return _tri_smooth(elev, 10, pin_ends=True)


def _build_rows(axis, ground):
    n = len(axis)
    rows = []
    for i, p in enumerate(axis):
        p0 = axis[max(0, i - 1)]
        p1 = axis[min(n - 1, i + 1)]
        fx, fy = p1[0] - p0[0], p1[1] - p0[1]
        fl = max(math.hypot(fx, fy), 1e-6)
        rx, ry = fy / fl, -fx / fl
        row = []
        for lat in (-6.0, -4.0, -3.0, 0.0, 3.0, 4.0, 6.0):
            x, y = p[0] + lat * rx, p[1] + lat * ry
            z = p[2] - 0.025 * abs(lat)
            if abs(lat) == 6.0:
                inner_z = p[2] - 0.025 * 4.0
                reach = 0.60 * 2.0
                z = max(inner_z - reach, min(ground(x, y), inner_z + reach))
            row.append([x, y, z])
        rows.append(row)
    return rows


def _render_report_png(path, progress, z_legacy, z_new, dg_95, bank_pct, eff_bank_pct, kappa, pk_bounds):
    w, h = 1400, 920
    img = Image.new("RGB", (w, h), (18, 20, 24))
    draw = ImageDraw.Draw(img)

    p_arr = np.asarray(progress)
    lo, hi = pk_bounds if pk_bounds else (float(p_arr[0]), float(p_arr[-1]))
    mask = (p_arr >= lo) & (p_arr <= hi)
    idx = np.flatnonzero(mask)
    if len(idx) < 4:
        img.save(path)
        return

    px = p_arr[idx]
    span_x = max(1.0, float(px[-1] - px[0]))

    def draw_panel(y0, y1, title, series, y_min, y_max, zero_line=True, shade_neg=None):
        x0, x1 = 75, w - 30
        draw.rectangle([x0, y0, x1, y1], fill=(26, 29, 36), outline=(58, 64, 76))
        draw.text((x0 + 8, y0 + 6), title, fill=(225, 230, 240))
        y_span = max(1e-6, y_max - y_min)

        def to_xy(s_val, y_val):
            cx = x0 + (s_val - px[0]) / span_x * (x1 - x0)
            cy = y1 - 14 - (y_val - y_min) / y_span * (y1 - y0 - 34)
            return cx, max(y0 + 20, min(y1 - 8, cy))

        if zero_line and y_min < 0 < y_max:
            _, zy = to_xy(px[0], 0.0)
            draw.line([(x0, zy), (x1, zy)], fill=(80, 86, 98), width=1)
        if shade_neg is not None:
            _, zy = to_xy(px[0], 0.0)
            for k in range(0, len(idx) - 1):
                v = shade_neg[idx[k]]
                if v < -0.5:
                    cx0, cy0 = to_xy(px[k], v)
                    cx1, _ = to_xy(px[k + 1], v)
                    draw.rectangle([cx0, min(zy, cy0), cx1, max(zy, cy0)], fill=(120, 38, 42))
        for vals, color, width in series:
            pts = [to_xy(px[k], vals[idx[k]]) for k in range(len(idx))]
            if len(pts) >= 2:
                draw.line(pts, fill=color, width=width)
        draw.text((8, y0 + 22), f"{y_max:.2f}", fill=(160, 168, 182))
        draw.text((8, y1 - 22), f"{y_min:.2f}", fill=(160, 168, 182))

    # Panel 1: Elevation delta vs legacy smooth (m)
    dz = np.asarray(z_new) - np.asarray(z_legacy)
    dz_lim = max(0.5, float(np.max(np.abs(dz[idx]))) * 1.15)
    draw_panel(
        20, 280,
        f"Rasante: delta Z vs suavizado clasico (m)  [PK {lo:.0f}..{hi:.0f} m]",
        [(dz, (92, 196, 255), 2)],
        -dz_lim, dz_lim,
    )

    # Panel 2: Vertical load delta at 95 km/h (+ = unload/crest, - = compression)
    dg = np.asarray(dg_95)
    dg_lim = max(0.75, float(np.max(np.abs(dg[idx]))) * 1.15)
    draw_panel(
        305, 585,
        "Dinamica vertical a 95 km/h: +descarga cresta / -compresion (g)",
        [(dg, (255, 196, 78), 2)],
        -dg_lim, dg_lim,
    )

    # Panel 3: Signed banking (%) & effective camber (%, red = off-camber)
    b_arr = np.asarray(bank_pct)
    e_arr = np.asarray(eff_bank_pct)
    k_scaled = np.asarray(kappa) * 200.0  # visual guide
    draw_panel(
        610, 895,
        "Peralte (%): cian=peralte firmado, verde=apoyo efectivo, rojo=contraperalte (off-camber), gris=curvatura",
        [(k_scaled, (95, 102, 118), 1), (b_arr, (96, 200, 255), 2), (e_arr, (104, 224, 134), 2)],
        -9.0, 9.0,
        shade_neg=e_arr,
    )
    img.save(path)


def run_audit(stage_num, pk_bounds=None, list_curves=False):
    stage_id = f"SS{stage_num:02d}"
    out_dir = BASE / "output"
    if stage_num > 1:
        out_dir /= stage_id.lower()
    surface_profile = "grava" if stage_num <= 2 else "asfalto"
    profile_path = BASE / f"perfil_{surface_profile}_{stage_id.lower()}.json"
    scene_path = out_dir / "scene_input.json"

    scene_data = json.loads(scene_path.read_text(encoding="utf-8"))
    profile_cfg = json.loads(profile_path.read_text(encoding="utf-8"))

    samples, gate_indices = _sample_stage(scene_data)
    first, last = gate_indices
    xs = _tri_smooth([p[0] for p in samples], 8)
    ys = _tri_smooth([p[1] for p in samples], 8)
    z_legacy = _legacy_elevations(samples)

    solver_cfg = profile_cfg.get("grade_solver")
    if solver_cfg:
        preserve = list(solver_cfg.get("preserve_ranges", []))
        for feat in profile_cfg.get("vertical_features", []):
            preserve.append(feat["range_m"])
        z_base = solve_variable_weight_grade(
            list(zip(xs, ys)),
            [p[2] for p in samples],
            max_grade=float(solver_cfg.get("max_grade", 0.22)),
            base_smoothness=float(solver_cfg.get("base_smoothness", 8500.0)),
            terrain_feature_preservation=float(solver_cfg.get("terrain_feature_preservation", 0.65)),
            preserve_ranges=preserve,
            gate_indices=gate_indices,
        )
    else:
        z_base = list(z_legacy)

    axis = [[x, y, z] for x, y, z in zip(xs, ys, z_base)]
    stations = [0.0]
    for a, b in zip(axis, axis[1:]):
        stations.append(stations[-1] + math.sqrt((b[0] - a[0]) ** 2 + (b[1] - a[1]) ** 2 + (b[2] - a[2]) ** 2))
    progress = [s - stations[first] for s in stations]

    all_features = list(profile_cfg.get("grade", [])) + list(profile_cfg.get("vertical_features", []))
    deltas, resolved_vf = evaluate_vertical_features(progress, all_features, gate_indices)
    max_grade = float((solver_cfg or {}).get("max_grade", 0.22))
    validate_vertical_deltas([(p[0], p[1]) for p in axis], [p[2] for p in axis], deltas, max_grade, resolved_vf)
    for p, d in zip(axis, deltas):
        p[2] += d

    # Shift to local origin matching generar_stage2.py
    origin = list(axis[0])
    local_axis = [[p[0] - origin[0], p[1] - origin[1], p[2] - origin[2]] for p in axis]
    ground = _build_ground_sampler(scene_data["terrain"], origin)
    rows = _build_rows(local_axis, ground)

    # Recompute 3D stations on final axis.
    final_stations = [0.0]
    for a, b in zip(local_axis, local_axis[1:]):
        final_stations.append(final_stations[-1] + math.sqrt((b[0] - a[0]) ** 2 + (b[1] - a[1]) ** 2 + (b[2] - a[2]) ** 2))
    final_progress = [s - final_stations[first] for s in final_stations]

    banking_cfg = profile_cfg.get("banking", {
        "crown_pct": 2.5,
        "max_auto_pct": 4.0,
        "curvature_gain": 0.9,
        "terrain_camber_weight": 0.0,
        "max_roll_rate_pct_per_m": 0.45,
        "zones": [],
    })
    _, bank_plan = apply_banking(
        rows,
        final_stations,
        banking_cfg,
        progress=final_progress,
        ground_fn=ground,
        gate_stations=(final_stations[first], final_stations[last]),
    )

    # Compute longitudinal grade, vertical curvature, and dynamic g-loads.
    s_arr = np.asarray(final_stations)
    z_arr = np.asarray([p[2] for p in local_axis])
    ds = np.maximum(np.diff(s_arr), 1e-3)
    grade = np.gradient(z_arr, s_arr)
    kv = np.gradient(grade, s_arr)
    # Smooth kv slightly over ~6 m (3 samples) to avoid 2m discretization spikes.
    kernel = np.array([0.25, 0.5, 0.25])
    kv_s = np.convolve(np.pad(kv, 1, mode="edge"), kernel, mode="valid")

    def unload_g(speed_kmh):
        v = speed_kmh / 3.6
        # Negative kv = convex crest -> positive unload_g.
        return (-kv_s * (v * v)) / G_ACCEL

    dg_80 = unload_g(80.0)
    dg_95 = unload_g(95.0)
    dg_120 = unload_g(120.0)

    kappa = bank_plan["kappa_ccw"]
    bank_pct = [b * 100.0 for b in bank_plan["target_bank"]]
    eff_bank_pct = [
        (math.copysign(1.0, k) * b * 100.0) if abs(k) >= 0.004 else 0.0
        for k, b in zip(kappa, bank_plan["target_bank"])
    ]
    roll_pct_m = [r * 100.0 for r in bank_plan["roll_rate"]]

    # Detect notable vertical events (|dg_95| >= 0.22 g) inside timed stage.
    vertical_events = []
    i = first + 5
    while i < last - 5:
        if abs(dg_95[i]) >= 0.22:
            sign = 1 if dg_95[i] > 0 else -1
            j = i
            while j < last - 5 and dg_95[j] * sign >= 0.14:
                j += 1
            peak_idx = int(i + np.argmax(np.abs(dg_95[i:j])))
            rv = 1.0 / max(abs(kv_s[peak_idx]), 1e-6)
            vertical_events.append({
                "kind": "crest" if sign > 0 else "compression",
                "pk_m": round(final_progress[peak_idx], 1),
                "range_m": [round(final_progress[i], 1), round(final_progress[j], 1)],
                "min_rv_m": round(float(rv), 1),
                "dg_80kmh": round(float(dg_80[peak_idx]), 2),
                "dg_95kmh": round(float(dg_95[peak_idx]), 2),
                "dg_120kmh": round(float(dg_120[peak_idx]), 2),
                "airborne_risk_95": bool(dg_95[peak_idx] >= 0.85),
            })
            i = j + 3
        else:
            i += 1

    # Detect notable corners for diagnostics / authoring guidance.
    corners = []
    i = first + 5
    while i < last - 5:
        if abs(kappa[i]) >= 0.010:
            sign = 1 if kappa[i] > 0 else -1
            j = i
            while j < last - 5 and kappa[j] * sign >= 0.006:
                j += 1
            if final_progress[j] - final_progress[i] >= 12.0:
                peak = max(range(i, j), key=lambda k: abs(kappa[k]))
                radius = 1.0 / max(abs(kappa[peak]), 1e-5)
                corners.append({
                    "pk_m": round(final_progress[peak], 1),
                    "range_m": [round(final_progress[i], 1), round(final_progress[j], 1)],
                    "turn": "left" if sign > 0 else "right",
                    "min_radius_m": round(radius, 1),
                    "bank_pct": round(bank_pct[peak], 2),
                    "effective_camber_pct": round(eff_bank_pct[peak], 2),
                    "terrain_slope_pct": round(bank_plan["terrain_slope"][peak] * 100.0, 2),
                })
            i = j + 2
        else:
            i += 1

    # Bidirectional (forward & reverse) safety check for authored jump_brow / crests.
    reverse_map = {1: "SS08", 2: "SS07", 3: "SS06", 4: "SS05"}
    reverse_id = reverse_map.get(stage_num, f"{stage_id}_REV")
    total_len = final_progress[last]
    jump_checks = []
    for vf in resolved_vf:
        if vf["type"] not in ("jump_brow", "crest"):
            continue
        a, b = vf["range_m"]
        mid = 0.5 * (a + b)
        # Straight clearance forward (distance from end of brow to next corner)
        next_corner = next((c["range_m"][0] for c in corners if c["range_m"][0] >= b - 2.0), total_len)
        prev_corner = next((c["range_m"][1] for c in reversed(corners) if c["range_m"][1] <= a + 2.0), 0.0)
        fwd_clear = max(0.0, next_corner - b)
        rev_clear = max(0.0, a - prev_corner)
        # Peak unload_g inside [a, b]
        i0 = bisect_left(final_progress, a)
        i1 = min(len(dg_95) - 1, bisect_left(final_progress, b))
        peak_dg95 = float(np.max(dg_95[i0:i1 + 1])) if i1 >= i0 else 0.0
        jump_checks.append({
            "type": vf["type"],
            "fwd_pk_m": round(mid, 1),
            "rev_pk_m": round(total_len - mid, 1),
            "dg_95kmh": round(peak_dg95, 2),
            "fwd_landing_clear_m": round(fwd_clear, 1),
            "rev_landing_clear_m": round(rev_clear, 1),
            "reverse_stage": reverse_id,
            "safe_both_directions": bool(vf["type"] != "jump_brow" or (fwd_clear >= 70.0 and rev_clear >= 70.0)),
        })

    report = {
        "stage": stage_id,
        "reverse_stage": reverse_id,
        "profile": profile_path.name,
        "timed_length_3d_m": round(total_len, 2),
        "grade_solver_active": bool(solver_cfg),
        "summary": {
            "max_abs_grade_pct": round(float(np.max(np.abs(grade[first:last])) * 100.0), 2),
            "max_unload_g_95kmh": round(float(np.max(dg_95[first:last])), 2),
            "max_compression_g_95kmh": round(float(np.min(dg_95[first:last])), 2),
            "max_abs_bank_pct": round(max(abs(v) for v in bank_pct[first:last]), 2),
            "worst_off_camber_pct": round(min(eff_bank_pct[first:last]), 2),
            "max_roll_rate_pct_per_m": round(max(roll_pct_m[first:last]), 3),
            "drainage_warnings": len(bank_plan["warnings"]),
            "authored_vertical_features": len(resolved_vf),
            "authored_waterbars": len(profile_cfg.get("waterbars", [])),
            "reverse_jumps_safe": all(j["safe_both_directions"] for j in jump_checks),
        },
        "resolved_vertical_features": resolved_vf,
        "bidirectional_jump_checks": jump_checks,
        "vertical_events": vertical_events,
        "corners": corners,
        "drainage_warnings": bank_plan["warnings"][:30],
    }

    report_json = out_dir / "auditoria_vial.json"
    report_png = out_dir / "auditoria_vial.png"
    report_json.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    _render_report_png(
        report_png, final_progress, z_legacy, [p[2] for p in axis],
        dg_95, bank_pct, eff_bank_pct, kappa, pk_bounds,
    )

    s = report["summary"]
    print(
        f"AUDITORIA_VIAL {stage_id}/{reverse_id} ({profile_path.name}) | "
        f"len={report['timed_length_3d_m']}m | max_grade={s['max_abs_grade_pct']}% | "
        f"bank_max={s['max_abs_bank_pct']}% | off_camber_min={s['worst_off_camber_pct']}% | "
        f"roll_max={s['max_roll_rate_pct_per_m']}%/m | "
        f"dg95=[{s['max_compression_g_95kmh']:+.2f}g, {s['max_unload_g_95kmh']:+.2f}g] | "
        f"events={len(vertical_events)} | corners={len(corners)} | rev_safe={s['reverse_jumps_safe']}"
    )
    if jump_checks:
        print(f"  Bidirectional crest/jump check ({stage_id} <-> {reverse_id}):")
        for jc in jump_checks:
            status = "OK" if jc["safe_both_directions"] else "WARN_SHORT_LANDING"
            print(
                f"    {jc['type']:9s} fwd_PK={jc['fwd_pk_m']:6.1f}m rev_PK={jc['rev_pk_m']:6.1f}m "
                f"dg95={jc['dg_95kmh']:+.2f}g  clear_fwd={jc['fwd_landing_clear_m']:5.1f}m  "
                f"clear_rev={jc['rev_landing_clear_m']:5.1f}m  [{status}]"
            )
    if vertical_events:
        print("  Vertical events (95 km/h):")
        for ev in vertical_events:
            print(
                f"    PK {ev['pk_m']:6.1f}m  {ev['kind']:11s}  Rv={ev['min_rv_m']:5.1f}m  "
                f"dg80={ev['dg_80kmh']:+.2f}g  dg95={ev['dg_95kmh']:+.2f}g  dg120={ev['dg_120kmh']:+.2f}g"
            )
    if list_curves:
        print("  Notable corners:")
        for c in corners:
            tag = "OFF-CAMBER" if c["effective_camber_pct"] < -0.5 else "support"
            print(
                f"    PK {c['pk_m']:6.1f}m [{c['range_m'][0]:6.1f}..{c['range_m'][1]:6.1f}] "
                f"{c['turn']:5s} R={c['min_radius_m']:5.1f}m bank={c['bank_pct']:+5.2f}% "
                f"eff={c['effective_camber_pct']:+5.2f}% terrain={c['terrain_slope_pct']:+5.2f}% ({tag})"
            )
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ss01", action="store_true")
    parser.add_argument("--ss02", action="store_true")
    parser.add_argument("--ss03", action="store_true")
    parser.add_argument("--ss04", action="store_true")
    parser.add_argument("--pk", type=str, default=None, help="Optional PK zoom range 'start:end' for PNG")
    parser.add_argument("--list-curves", action="store_true", help="Print detected corners and camber metrics")
    args = parser.parse_args()
    stage = 2 if args.ss02 else 3 if args.ss03 else 4 if args.ss04 else 1
    pk_bounds = tuple(float(v) for v in args.pk.split(":")) if args.pk else None
    run_audit(stage, pk_bounds=pk_bounds, list_curves=args.list_curves)


if __name__ == "__main__":
    main()
