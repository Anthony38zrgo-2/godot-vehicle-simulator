"""Unit tests for geometria_vial.py (banking, crown runoff, vertical features, waterbars, grade solver)."""
import math
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))

from geometria_vial import (
    G_ACCEL,
    apply_banking,
    compute_banking_plan,
    cross_section_z_offset,
    crown_runoff_slopes,
    evaluate_vertical_features,
    evaluate_waterbar,
    resolve_vertical_feature_height,
    solve_variable_weight_grade,
    validate_vertical_deltas,
)


def _make_arc_corridor(n=120, ds=2.0, turn_radius=45.0):
    """Build a straight -> left turn -> straight 7-point corridor."""
    rows = []
    stations = [i * ds for i in range(n)]
    x, y, heading = 0.0, 0.0, math.pi / 2.0
    for i in range(n):
        if 30 <= i <= 80:
            heading += ds / turn_radius
        x += math.cos(heading) * ds
        y += math.sin(heading) * ds
        rx, ry = math.sin(heading), -math.cos(heading)
        row = []
        for lat in (-6.0, -4.0, -3.0, 0.0, 3.0, 4.0, 6.0):
            row.append([x + lat * rx, y + lat * ry, -0.025 * abs(lat)])
        rows.append(row)
    return rows, stations


class TestGeometriaVial(unittest.TestCase):
    def test_crown_runoff_eliminates_center_v_kink(self):
        c0 = 0.025
        # Straight: symmetric crown
        sl, sr = crown_runoff_slopes(0.0, c0)
        self.assertAlmostEqual(sl, c0)
        self.assertAlmostEqual(sr, -c0)
        # Halfway: outer (right) lane flat, inner (left) stays at crown
        sl, sr = crown_runoff_slopes(c0 * 0.5, c0)
        self.assertAlmostEqual(sl, c0)
        self.assertAlmostEqual(sr, 0.0)
        # At crown: single plane
        sl, sr = crown_runoff_slopes(c0, c0)
        self.assertAlmostEqual(sl, c0)
        self.assertAlmostEqual(sr, c0)
        # Full banking (6%): single plane, zero V-kink across entire width
        sl, sr = crown_runoff_slopes(0.06, c0)
        self.assertAlmostEqual(sl, 0.06)
        self.assertAlmostEqual(sr, 0.06)
        self.assertAlmostEqual(cross_section_z_offset(-3.0, sl, sr), -0.18, places=6)
        self.assertAlmostEqual(cross_section_z_offset(0.0, sl, sr), 0.0, places=6)
        self.assertAlmostEqual(cross_section_z_offset(3.0, sl, sr), 0.18, places=6)

    def test_banking_roll_rate_and_off_camber(self):
        rows, stations = _make_arc_corridor()
        cfg = {
            "crown_pct": 2.5,
            "max_auto_pct": 6.5,
            "curvature_gain": 2.5,
            "max_roll_rate_pct_per_m": 0.45,
            "smooth_window_m": 8.0,
            "zones": [
                {"range_m": [90.0, 140.0], "mode": "off_camber", "target_pct": 3.5, "fade_m": 12.0},
            ],
        }
        banked, plan = apply_banking(rows, stations, cfg)
        # Outer tie lines (0, 6) must never move.
        for orig, new in zip(rows, banked):
            self.assertEqual(orig[0], new[0])
            self.assertEqual(orig[6], new[6])
        # Roll rate stays bounded.
        self.assertLessEqual(max(plan["roll_rate"]) * 100.0, 0.50)
        # Inside off_camber zone of a left turn, bank is negative (left edge higher than right).
        mid = 57  # station 114 m
        self.assertLess(plan["target_bank"][mid], -0.02)
        self.assertGreater(banked[mid][2][2], banked[mid][4][2])

    def test_vertical_feature_target_unload_g(self):
        feat = {"type": "crest", "range_m": [100.0, 144.0], "target_unload_g": 0.45, "ref_speed_kmh": 95.0, "skew": 0.15}
        h = resolve_vertical_feature_height(feat)
        self.assertGreater(h, 0.35)
        self.assertLess(h, 0.70)
        progress = [float(i * 2) for i in range(120)]
        deltas, resolved = evaluate_vertical_features(progress, [feat], (0, 119))
        # Boundary continuity: zero outside [100, 144].
        self.assertEqual(deltas[50], 0.0)
        self.assertEqual(deltas[72], 0.0)
        # Check numerical peak unload g at 95 km/h matches target within 5%.
        v = 95.0 / 3.6
        d2_min = min((deltas[i + 1] - 2 * deltas[i] + deltas[i - 1]) / 4.0 for i in range(51, 72))
        achieved_g = (-d2_min * v * v) / G_ACCEL
        self.assertAlmostEqual(achieved_g, 0.45, delta=0.03)
        # Passes grade validation cleanly.
        validate_vertical_deltas([(s, 0.0) for s in progress], [0.0] * len(progress), deltas, 0.22, resolved)

    def test_oblique_waterbar_asymmetry_and_edge_seal(self):
        bar = {"station_m": 100.0, "length_m": 1.6, "depth_m": 0.055, "angle_deg": 20.0, "shape": "double_lip"}
        # At station 100, center is at trough bottom.
        z_center = evaluate_waterbar(100.0, 0.0, 3.0, bar)
        self.assertAlmostEqual(z_center, -0.055, places=4)
        # Left and right at station 100.4 are asymmetric because of angle_deg=20.
        z_left = evaluate_waterbar(100.4, -1.5, 3.0, bar)
        z_right = evaluate_waterbar(100.4, 1.5, 3.0, bar)
        self.assertNotAlmostEqual(z_left, z_right, places=3)
        # Strictly zero at road edge (seals cleanly with shoulder).
        self.assertEqual(evaluate_waterbar(100.0, 3.0, 3.0, bar), 0.0)
        self.assertEqual(evaluate_waterbar(100.0, -3.0, 3.0, bar), 0.0)

    def test_variable_weight_grade_solver_preserves_crest(self):
        n = 150
        xy = [(i * 2.0, 0.0) for i in range(n)]
        # Smooth slope with a real 1.2 m crest over 40 m + small DEM noise.
        raw_z = [
            0.05 * (i * 2.0)
            + (1.2 * math.exp(-((i * 2.0 - 150.0) / 14.0) ** 2))
            + (0.04 if i % 2 == 0 else -0.04)
            for i in range(n)
        ]
        solved = solve_variable_weight_grade(xy, raw_z, max_grade=0.22, base_smoothness=4000.0, terrain_feature_preservation=0.75)
        self.assertAlmostEqual(solved[0], raw_z[0], places=3)
        self.assertAlmostEqual(solved[-1], raw_z[-1], places=3)
        # Peak crest retained (> 0.75 m above linear trend).
        linear_mid = 0.05 * 150.0
        self.assertGreater(solved[75] - linear_mid, 0.75)
        # Max grade strictly <= 0.22.
        max_g = max(abs(solved[i + 1] - solved[i]) / 2.0 for i in range(n - 1))
        self.assertLessEqual(max_g, 0.2201)


if __name__ == "__main__":
    unittest.main()
