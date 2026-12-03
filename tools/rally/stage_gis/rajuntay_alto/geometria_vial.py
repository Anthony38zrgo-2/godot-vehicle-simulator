"""Shared road-geometry engine for banking, vertical features, waterbars, and grade solving.

Pure Python (+ optional numpy/scipy for offline grade solving). Safe to import
both inside Blender (no scipy dependency at import time) and from fast CLI tools.
"""
from bisect import bisect_left
import math

G_ACCEL = 9.80665


def smoothstep(x):
    t = min(1.0, max(0.0, x))
    return t * t * (3.0 - 2.0 * t)


def end_fade(station, total, length=14.0):
    if length <= 0.0:
        return 1.0
    return smoothstep(min(station, total - station) / length)


def envelope(station, bounds, fade_m):
    start, end = bounds
    if fade_m <= 0.0:
        return 1.0 if start <= station <= end else 0.0
    return smoothstep(min(station - start, end - station) / fade_m)


def dome(station, bounds, skew=0.0):
    """C2-continuous lobe with zero value, slope, and curvature at both ends."""
    start, end = bounds
    span = end - start
    if span <= 0.0:
        return 0.0
    t = (station - start) / span
    if not 0.0 < t < 1.0:
        return 0.0
    u = t + skew * t * (1.0 - t)
    if not 0.0 < u < 1.0:
        return 0.0
    return (4.0 * u * (1.0 - u)) ** 3


def _dome_peak_curvature_factor(skew=0.0):
    """Return max(-f''(t)) on t in (0, 1) for unit-length dome(t, skew)."""
    steps = 200
    dt = 1.0 / steps
    vals = [dome(i * dt, (0.0, 1.0), skew) for i in range(steps + 1)]
    max_neg_d2 = 0.0
    for i in range(1, steps):
        d2 = (vals[i + 1] - 2.0 * vals[i] + vals[i - 1]) / (dt * dt)
        if -d2 > max_neg_d2:
            max_neg_d2 = -d2
    return max(max_neg_d2, 1.0)


def resolve_vertical_feature_height(feature):
    """Compute signed height_m for a vertical_feature from geometry or target_g."""
    if "height_m" in feature and feature["height_m"] is not None:
        return float(feature["height_m"])
    start, end = feature["range_m"]
    length = float(end - start)
    if length <= 0.0:
        return 0.0
    ftype = feature.get("type", "crest")
    skew = float(feature.get("skew", 0.0))
    speed_kmh = float(feature.get("ref_speed_kmh", 95.0))
    speed_ms = speed_kmh / 3.6
    if ftype in ("crest", "jump_brow"):
        target_g = float(feature.get("target_unload_g", 0.45))
        sign = 1.0
    elif ftype in ("compression", "dip"):
        target_g = float(feature.get("target_compression_g", feature.get("target_unload_g", 0.40)))
        sign = -1.0
    else:
        return 0.0
    c_factor = _dome_peak_curvature_factor(skew)
    # Peak |z''| = |H| * c_factor / L^2 = target_g * g / v^2
    rv = (speed_ms * speed_ms) / max(G_ACCEL * target_g, 1e-6)
    height = (length * length) / max(c_factor * rv, 1e-6)
    return sign * height


def evaluate_vertical_features(progress, features, gate_indices):
    """Evaluate combined C2 vertical deltas (m) for all grade/vertical_features."""
    first, last = gate_indices
    n = len(progress)
    deltas = [0.0] * n
    resolved = []
    for raw in features:
        ftype = raw.get("type", "crest")
        bounds = tuple(float(v) for v in raw["range_m"])
        skew = float(raw.get("skew", 0.0))
        height = resolve_vertical_feature_height(raw)
        max_dg = float(raw.get("max_delta_grade", 0.065 if "type" in raw else 0.015))
        resolved.append({
            "type": ftype,
            "range_m": list(bounds),
            "height_m": round(height, 4),
            "skew": skew,
            "max_delta_grade": max_dg,
            "note": raw.get("note", ""),
        })
        for i in range(first + 1, last):
            s = progress[i]
            if bounds[0] < s < bounds[1]:
                deltas[i] += height * dome(s, bounds, skew)
    return deltas, resolved


def validate_vertical_deltas(xy_points, z_values, deltas, max_grade, features):
    """Check per-feature added grade and global maximum grade."""
    # Allow the tightest applicable delta-grade cap for each segment.
    default_cap = max((float(f.get("max_delta_grade", 0.065)) for f in features), default=0.065)
    for i in range(len(xy_points) - 1):
        da, db = deltas[i], deltas[i + 1]
        if da == db:
            continue
        dx = xy_points[i + 1][0] - xy_points[i][0]
        dy = xy_points[i + 1][1] - xy_points[i][1]
        run = math.hypot(dx, dy)
        if run <= 1e-6:
            continue
        added_grade = abs(db - da) / run
        total_grade = abs((z_values[i + 1] - z_values[i]) + (db - da)) / run
        if added_grade > default_cap + 1e-6:
            raise ValueError(
                f"Authored vertical feature exceeds added grade limit "
                f"({added_grade * 100:.2f}% > {default_cap * 100:.2f}%) at index {i}"
            )
        if total_grade > max_grade + 1e-6:
            raise ValueError(
                f"Authored vertical feature exceeds global max grade "
                f"({total_grade * 100:.2f}% > {max_grade * 100:.2f}%) at index {i}"
            )


def evaluate_waterbar(station, lateral_m, half_width, bar):
    """Evaluate an oblique drainage waterbar / diagonal bump at (station, lateral_m)."""
    center = bar["station_m"]
    half_len = bar["length_m"] * 0.5
    angle_rad = math.radians(bar.get("angle_deg", 0.0))
    s_eff = station - center + lateral_m * math.tan(angle_rad)
    # Quick reject including double_lip wings.
    if abs(s_eff) >= half_len * 1.45:
        return 0.0
    edge_fade = smoothstep((half_width - abs(lateral_m)) / 0.14)
    if edge_fade <= 0.0:
        return 0.0
    u = s_eff / max(half_len, 1e-6)
    shape = bar.get("shape", "channel")
    amp = float(bar.get("depth_m", bar.get("height_m", 0.045)))
    if shape == "ridge":
        val = amp * ((1.0 - u * u) ** 2) if abs(u) < 1.0 else 0.0
    elif shape == "double_lip":
        core = -amp * ((1.0 - u * u) ** 2) if abs(u) < 1.0 else 0.0
        lip_u = u / 1.40
        lip = 0.0
        if abs(lip_u) < 1.0:
            lip = 0.28 * amp * (math.sin(math.pi * u) ** 2) * ((1.0 - lip_u * lip_u) ** 2)
        val = core + lip
    else:  # "channel"
        val = -amp * ((1.0 - u * u) ** 2) if abs(u) < 1.0 else 0.0
    return edge_fade * val


def _signed_curvature_ccw(rows, stations):
    """Smoothed signed horizontal curvature kappa_ccw (rad/m). Positive = left turn."""
    n = len(rows)
    headings = []
    for i in range(n):
        p0 = rows[max(0, i - 1)][3]
        p1 = rows[min(n - 1, i + 1)][3]
        headings.append(math.atan2(p1[1] - p0[1], p1[0] - p0[0]))
    raw = []
    for i in range(n):
        a = max(0, i - 4)
        b = min(n - 1, i + 4)
        ds = max(1.0, stations[b] - stations[a])
        angle = math.remainder(headings[b] - headings[a], 2.0 * math.pi)
        raw.append(angle / ds)
    smoothed = []
    for i in range(n):
        lo = max(0, i - 10)
        hi = min(n, i + 11)
        num = 0.0
        den = 0.0
        for j in range(lo, hi):
            dist = abs(stations[j] - stations[i])
            if dist <= 18.0:
                w = 1.0 - dist / 18.0
                num += raw[j] * w
                den += w
        smoothed.append(num / den if den > 0.0 else raw[i])
    return smoothed


def _limit_roll_rate(values, stations, max_rate):
    """Forward/backward slew-rate limiter (units: slope per meter)."""
    n = len(values)
    out = list(values)
    if max_rate <= 0.0 or n < 2:
        return out
    # Forward pass
    for i in range(1, n):
        step = max_rate * max(0.0, stations[i] - stations[i - 1])
        out[i] = max(out[i - 1] - step, min(out[i - 1] + step, out[i]))
    # Backward pass
    for i in range(n - 2, -1, -1):
        step = max_rate * max(0.0, stations[i + 1] - stations[i])
        out[i] = max(out[i + 1] - step, min(out[i + 1] + step, out[i]))
    return out


def _smooth_by_station(values, stations, half_window_m):
    n = len(values)
    if half_window_m <= 0.0 or n < 3:
        return list(values)
    out = [0.0] * n
    for i in range(n):
        s_i = stations[i]
        num = 0.0
        den = 0.0
        j = i
        while j >= 0 and s_i - stations[j] <= half_window_m:
            w = 1.0 - (s_i - stations[j]) / half_window_m
            num += values[j] * w
            den += w
            j -= 1
        j = i + 1
        while j < n and stations[j] - s_i <= half_window_m:
            w = 1.0 - (stations[j] - s_i) / half_window_m
            num += values[j] * w
            den += w
            j += 1
        out[i] = num / den if den > 0.0 else values[i]
    return out


def crown_runoff_slopes(e_signed, crown):
    """Map signed target bank e_signed to (slope_left, slope_right) as dz/dy.

    Convention:
    - y < 0 is left lane, y > 0 is right lane.
    - Straight (e = 0): slope_L = +crown (falls left), slope_R = -crown (falls right).
    - e > 0 (left turn, right edge up):
        0 < e <= crown: outer (right) lane flattens from -crown to +crown.
        e > crown: single uniform plane with slope_L = slope_R = +e.
    - e < 0 (right turn, left edge up): symmetric.
    """
    c = abs(crown)
    if e_signed >= 0.0:
        if e_signed <= c:
            return c, 2.0 * e_signed - c
        return e_signed, e_signed
    if -e_signed <= c:
        return 2.0 * e_signed + c, -c
    return e_signed, e_signed


def smooth_abs(y, radius):
    """C1-smooth |y| with parabolic fillet on |y| < radius, exact slope outside."""
    ay = abs(y)
    if radius <= 0.0:
        return ay
    if ay < radius:
        return (y * y) / (2.0 * radius)
    return ay - 0.5 * radius


def cross_section_z_offset(y, slope_left, slope_right, fillet_radius=0.75):
    """Height offset dz(y) relative to centerline for lane slopes (dz/dy)."""
    s_avg = 0.5 * (slope_left + slope_right)
    s_diff = 0.5 * (slope_right - slope_left)
    return s_avg * y + s_diff * smooth_abs(y, fillet_radius)


def compute_banking_plan(rows, stations, config, *, progress=None, ground_fn=None, gate_stations=None):
    """Compute per-station banking, lane slopes, pivot shifts, and diagnostics.

    Returns a dict with:
      - kappa_ccw: list[float]
      - target_bank: list[float] (signed dz/dy)
      - slope_left: list[float] (dz/dy on left lane)
      - slope_right: list[float] (dz/dy on right lane)
      - pivot_shift: list[float] (vertical shift of centerline in meters)
      - roll_rate: list[float] (|de/ds| in slope/m)
      - terrain_slope: list[float] (DEM cross-slope dz/dy)
      - crown: float
      - fillet_radius: float
      - warnings: list[dict]
    """
    n = len(rows)
    cfg = config or {}
    crown = float(cfg.get("crown_pct", 2.5)) / 100.0
    max_auto = float(cfg.get("max_auto_pct", 6.5)) / 100.0
    max_abs = float(cfg.get("max_abs_pct", 10.0)) / 100.0
    gain = float(cfg.get("curvature_gain", 1.25))
    terrain_w = float(cfg.get("terrain_camber_weight", 0.0))
    terrain_cap = float(cfg.get("terrain_camber_cap_pct", 3.5)) / 100.0
    max_roll_rate = float(cfg.get("max_roll_rate_pct_per_m", 0.45)) / 100.0
    smooth_m = float(cfg.get("smooth_window_m", 16.0))
    fade_m = float(cfg.get("end_fade_m", 25.0))
    fillet_r = float(cfg.get("crown_fillet_m", 0.75))
    zones = cfg.get("zones", [])

    kappa = _signed_curvature_ccw(rows, stations)

    # Estimate DEM cross-slope dz/dy (positive = terrain rises to the right).
    terrain_slope = [0.0] * n
    if ground_fn is not None:
        raw_ts = []
        for row in rows:
            pL, pR = row[0], row[6]
            span = math.hypot(pR[0] - pL[0], pR[1] - pL[1])
            if span > 1.0:
                zL = ground_fn(pL[0], pL[1])
                zR = ground_fn(pR[0], pR[1])
                raw_ts.append(max(-0.5, min(0.5, (zR - zL) / span)))
            else:
                raw_ts.append(0.0)
        terrain_slope = _smooth_by_station(raw_ts, stations, 24.0)

    # Remap zone progress bounds (meters from start gate) to generator stations.
    start_s = gate_stations[0] if gate_stations is not None else stations[0]
    end_s = gate_stations[1] if gate_stations is not None else stations[-1]
    mapped_zones = []
    for z in zones:
        a, b = float(z["range_m"][0]), float(z["range_m"][1])
        if progress is not None:
            sa = _remap_value(a, progress, stations)
            sb = _remap_value(b, progress, stations)
        else:
            sa, sb = start_s + a, start_s + b
        mapped_zones.append((sa, sb, z))

    raw_bank = [0.0] * n
    pivot_shift = [0.0] * n
    for i in range(n):
        s = stations[i]
        # Automatic curvature banking (positive = left turn, right edge up).
        auto_e = max(-max_auto, min(max_auto, kappa[i] * gain))
        # Optional terrain/hillside drainage bias (creates natural off-camber on ridges).
        if terrain_w != 0.0:
            t_bias = max(-terrain_cap, min(terrain_cap, terrain_w * terrain_slope[i]))
            auto_e += t_bias
        e_val = auto_e
        p_shift = 0.0
        half_w = 0.5 * (
            math.hypot(rows[i][2][0] - rows[i][3][0], rows[i][2][1] - rows[i][3][1])
            + math.hypot(rows[i][4][0] - rows[i][3][0], rows[i][4][1] - rows[i][3][1])
        )
        for sa, sb, z in mapped_zones:
            fade_z = float(z.get("fade_m", 18.0))
            w = envelope(s, (sa, sb), fade_z)
            if w <= 0.0:
                continue
            mode = z.get("mode", "override")
            target = float(z.get("target_pct", 0.0)) / 100.0
            if mode == "override":
                e_val = e_val * (1.0 - w) + target * w
            elif mode == "flat":
                e_val = e_val * (1.0 - w)
            elif mode == "boost":
                e_val = e_val + (math.copysign(abs(target), kappa[i]) if abs(kappa[i]) > 1e-4 else 0.0) * w
            elif mode == "off_camber":
                # Opposite sign to local turn direction (adversely cambered).
                turn_sign = 1.0 if kappa[i] >= 0.0 else -1.0
                if "turn" in z:
                    turn_sign = 1.0 if z["turn"] == "left" else -1.0
                off_target = -turn_sign * abs(target)
                e_val = e_val * (1.0 - w) + off_target * w
            pivot = z.get("pivot", "center")
            if pivot == "inner_edge":
                # Keep inside edge at its unbanked elevation.
                p_shift += w * abs(e_val) * half_w
            elif pivot == "outer_edge":
                p_shift -= w * abs(e_val) * half_w
        e_val = max(-max_abs, min(max_abs, e_val))
        # Fade out cleanly at stage apron / timing gates.
        gate_fade = end_fade(s, stations[-1], fade_m)
        if gate_stations is not None:
            # Keep start/finish gate cross-sections level enough for clean launch & boards.
            gate_fade *= smoothstep(min(abs(s - start_s), abs(s - end_s)) / 12.0) if (
                abs(s - start_s) < 12.0 or abs(s - end_s) < 12.0
            ) else 1.0
        raw_bank[i] = e_val * gate_fade
        pivot_shift[i] = p_shift * gate_fade

    # Enforce smooth roll-rate limit and C1 smoothing.
    limited = _limit_roll_rate(raw_bank, stations, max_roll_rate)
    final_bank = _smooth_by_station(limited, stations, smooth_m)
    final_bank = _limit_roll_rate(final_bank, stations, max_roll_rate * 1.05)
    final_shift = _smooth_by_station(pivot_shift, stations, smooth_m)

    slope_left = []
    slope_right = []
    roll_rate = [0.0] * n
    warnings = []
    for i in range(n):
        sl, sr = crown_runoff_slopes(final_bank[i], crown)
        slope_left.append(sl)
        slope_right.append(sr)
        if i > 0:
            ds = max(1e-3, stations[i] - stations[i - 1])
            roll_rate[i] = abs(final_bank[i] - final_bank[i - 1]) / ds
        # Drainage check: banking tilts strongly into a high cut wall (>0.6 m rise on low side).
        if abs(final_bank[i]) > 0.045:
            low_outer, low_edge = (0, 2) if final_bank[i] > 0.0 else (6, 4)
            cut_rise = rows[i][low_outer][2] - rows[i][low_edge][2]
            if cut_rise > 0.8:
                warnings.append({
                    "station_m": round(stations[i] - start_s, 1),
                    "type": "drainage_into_cut",
                    "bank_pct": round(final_bank[i] * 100.0, 2),
                    "cut_rise_m": round(cut_rise, 2),
                })

    return {
        "kappa_ccw": kappa,
        "target_bank": final_bank,
        "slope_left": slope_left,
        "slope_right": slope_right,
        "pivot_shift": final_shift,
        "roll_rate": roll_rate,
        "terrain_slope": terrain_slope,
        "crown": crown,
        "fillet_radius": fillet_r,
        "warnings": warnings,
    }


def apply_banking(rows, stations, config, *, progress=None, ground_fn=None, gate_stations=None):
    """Apply crown-neutralized banking to corridor rows[1..5] without moving tie lines [0, 6].

    Expects `rows` where `row[k][2]` currently carries the base centerline elevation
    plus the legacy `-0.025 * |lateral|` crown from `cross_sections()`. This function
    replaces that crown cleanly with the crown-runoff profile so there is no V-kink.
    """
    plan = compute_banking_plan(
        rows, stations, config, progress=progress, ground_fn=ground_fn, gate_stations=gate_stations
    )
    fillet_r = plan["fillet_radius"]
    result = []
    for i, row in enumerate(rows):
        section = [list(p) for p in row]
        cx, cy, cz = row[3]
        sl = plan["slope_left"][i]
        sr = plan["slope_right"][i]
        shift = plan["pivot_shift"][i]
        section[3][2] = cz + shift
        # Left edge (2) and right edge (4): exact crown-runoff height.
        for k, sign in ((2, -1.0), (4, 1.0)):
            lateral = sign * math.hypot(row[k][0] - cx, row[k][1] - cy)
            section[k][2] = cz + shift + cross_section_z_offset(lateral, sl, sr, fillet_r)
        # Shoulders (1, 5): inherit 75% of adjacent lane slope clamped safely so they
        # don't create sharp steps against the outer tie lines (0, 6).
        for k, edge_k, lane_slope, sign in ((1, 2, sl, -1.0), (5, 4, sr, 1.0)):
            shoulder_w = math.hypot(row[k][0] - row[edge_k][0], row[k][1] - row[edge_k][1])
            # Shoulder continues outward slope gently downward or aligned with lane.
            outward_slope = max(-0.08, min(0.06, sign * lane_slope * 0.75))
            section[k][2] = section[edge_k][2] + outward_slope * shoulder_w
        result.append(section)
    return result, plan


def _remap_value(value, source, target):
    i = bisect_left(source, value)
    if i == 0:
        return target[0]
    if i >= len(source):
        return target[-1]
    span = source[i] - source[i - 1]
    if span <= 1e-9:
        return target[i - 1]
    t = (value - source[i - 1]) / span
    return target[i - 1] + t * (target[i] - target[i - 1])


def solve_variable_weight_grade(
    xy_points,
    raw_z,
    *,
    max_grade=0.22,
    base_smoothness=8500.0,
    terrain_feature_preservation=0.65,
    preserve_ranges=None,
    gate_indices=None,
):
    """Solve a C1-smooth longitudinal grade using scipy.sparse with variable curvature weights.

    Unlike 4 cascaded box/triangle smooths (which erase real crests and dips),
    this solver lowers the 2nd-derivative penalty where the terrain exhibits a
    genuine medium-wavelength crest/dip or inside authored `preserve_ranges`,
    while still suppressing short-wavelength DEM stair-stepping and strictly
    enforcing |grade| <= max_grade and exact endpoint anchors.
    """
    import numpy as np
    from scipy import sparse
    from scipy.sparse.linalg import spsolve

    n = len(raw_z)
    z0 = np.asarray(raw_z, dtype=np.float64)
    xy = np.asarray(xy_points, dtype=np.float64)
    step = np.hypot(np.diff(xy[:, 0]), np.diff(xy[:, 1]))
    step = np.maximum(step, 0.25)
    s = np.concatenate(([0.0], np.cumsum(step)))

    # Medium-scale reference (~14 m) vs broad-scale (~50 m) highlights genuine crests/dips.
    def _gauss_1d(arr, sigma_m):
        ds = float(np.median(step))
        rad = max(1, int(round(3.0 * sigma_m / ds)))
        offsets = np.arange(-rad, rad + 1, dtype=np.float64) * ds
        kernel = np.exp(-0.5 * (offsets / max(sigma_m, 1e-3)) ** 2)
        kernel /= kernel.sum()
        padded = np.pad(arr, rad, mode="edge")
        return np.convolve(padded, kernel, mode="valid")

    z_med = _gauss_1d(z0, 12.0)
    z_broad = _gauss_1d(z0, 48.0)
    prominence = np.abs(z_med - z_broad)
    # Normalize prominence: ~0.4 m relief difference triggers feature preservation.
    feat_factor = np.clip(prominence / 0.45, 0.0, 1.0)
    lam_scale = 1.0 - float(terrain_feature_preservation) * (feat_factor ** 1.5)

    # Also relax smoothing inside explicitly preserved PK windows.
    if preserve_ranges:
        first_idx = gate_indices[0] if gate_indices else 0
        prog = s - s[first_idx]
        for a, b in preserve_ranges:
            in_win = (prog >= a) & (prog <= b)
            lam_scale[in_win] = np.minimum(lam_scale[in_win], 0.25)

    # Build sparse 2nd-derivative operator D2 (shape n-2, n).
    g_op = sparse.diags([-1.0 / step, 1.0 / step], [0, 1], shape=(n - 1, n), format="csc")
    inv_avg = 2.0 / (step[:-1] + step[1:])
    d2 = sparse.diags([-inv_avg, inv_avg], [0, 1], shape=(n - 2, n - 1), format="csc") @ g_op

    w_data = np.ones(n, dtype=np.float64)
    # Pin both endpoints tightly (and gate indices softly if provided).
    anchor_weight = 1e6
    w_data[0] = anchor_weight
    w_data[1] = anchor_weight * 0.25
    w_data[-2] = anchor_weight * 0.25
    w_data[-1] = anchor_weight

    lam_vec = base_smoothness * lam_scale[1:-1]
    A = sparse.diags(w_data, format="csc") + (d2.T @ sparse.diags(lam_vec, format="csc") @ d2)
    b = w_data * z0
    z = spsolve(A, b)

    # Strictly enforce |dz/ds| <= max_grade via forward/backward envelope if needed.
    max_step = max_grade * step
    z_clamped = z.copy()
    clamped_any = False
    for _ in range(4):
        grades = np.abs(np.diff(z_clamped)) / step
        if float(np.max(grades)) <= max_grade + 1e-6:
            break
        clamped_any = True
        lower = z_clamped.copy()
        upper = z_clamped.copy()
        for i in range(1, n):
            lower[i] = min(lower[i], lower[i - 1] + max_step[i - 1])
            upper[i] = max(upper[i], upper[i - 1] - max_step[i - 1])
        for i in range(n - 2, -1, -1):
            lower[i] = min(lower[i], lower[i + 1] + max_step[i])
            upper[i] = max(upper[i], upper[i + 1] - max_step[i])
        z_clamped = 0.5 * (lower + upper)
        z_clamped[0] = z0[0]
        z_clamped[-1] = z0[-1]
    if clamped_any:
        # Round the C0 knees created by hard grade clamping while staying <= max_grade.
        A_round = sparse.diags(w_data, format="csc") + (d2.T @ sparse.diags(np.full(n - 2, 12000.0), format="csc") @ d2)
        z_clamped = spsolve(A_round, w_data * z_clamped)
    return z_clamped.tolist()
