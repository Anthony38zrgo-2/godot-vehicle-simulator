"""Apply authored CDI gravel zones to the shared road generator."""
from bisect import bisect_left, bisect_right
import json
import math
import random

from geometria_vial import (
    apply_banking as gv_apply_banking,
    dome,
    envelope,
    evaluate_vertical_features,
    evaluate_waterbar,
    smooth_abs,
    validate_vertical_deltas,
)
from relieve_piloto import ROAD_COLUMNS, RoadRelief, smoothstep


def cumulative_length(axis):
    distance = [0.0]
    for a, b in zip(axis, axis[1:]):
        distance.append(distance[-1] + (b - a).length)
    return distance


def interpolate_station(value, source, target):
    i = bisect_left(source, value)
    if i == 0:
        return target[0]
    if i == len(source):
        return target[-1]
    t = (value - source[i - 1]) / (source[i] - source[i - 1])
    return target[i - 1] + t * (target[i] - target[i - 1])


def set_pits(relief, pairs):
    ordered = sorted(pairs, key=lambda pair: pair[0][0])
    relief.pits = [pit for pit, _ in ordered]
    relief.features = [feature for _, feature in ordered]
    relief.centers = [pit[0] for pit in relief.pits]
    relief.longest = max((pit[2] for pit in relief.pits), default=0.0)


class GravelProfile:
    def __init__(self, path, reference_path):
        self.path = path
        self.config = json.loads(path.read_text(encoding="utf-8"))
        self.reference = json.loads(reference_path.read_text(encoding="utf-8"))
        self.banking_plan = None
        self.resolved_vertical_features = []

    def apply_grade(self, axis, gates, max_grade):
        first, last = gates
        stations = cumulative_length(axis)
        self.progress = [s - stations[first] for s in stations]
        legacy = list(self.config.get("grade", []))
        v2_features = list(self.config.get("vertical_features", []))
        all_features = legacy + v2_features
        deltas, self.resolved_vertical_features = evaluate_vertical_features(
            self.progress, all_features, gates
        )
        xy = [(p.x, p.y) for p in axis]
        zs = [p.z for p in axis]
        validate_vertical_deltas(xy, zs, deltas, max_grade, self.resolved_vertical_features)
        for point, delta in zip(axis, deltas):
            point.z += delta

    def apply_banking(self, rows, stations, gates, ground_fn=None):
        banking_cfg = self.config.get("banking")
        if not banking_cfg:
            return None
        first, last = gates
        axis_stations = stations[6:6 + len(self.progress)]
        gate_stations = (axis_stations[first], axis_stations[last])
        # Build a progress array matching `rows` (6 apron points before + timed_axis + 6 after).
        full_progress = (
            [self.progress[0] - (axis_stations[0] - s) for s in stations[:6]]
            + list(self.progress)
            + [self.progress[-1] + (s - axis_stations[-1]) for s in stations[6 + len(self.progress):]]
        )
        banked_rows, plan = gv_apply_banking(
            rows,
            stations,
            banking_cfg,
            progress=full_progress,
            ground_fn=ground_fn,
            gate_stations=gate_stations,
        )
        self.banking_plan = plan
        return banked_rows

    def build_relief(self, rows, stations, pk, gates):
        options = self.config
        first, last = gates
        axis_stations = stations[6:6 + len(pk)]

        def remap(bounds, target):
            return tuple(interpolate_station(s, self.progress, target) for s in bounds)

        # Recreate the legacy scatter before selecting the part retained verbatim.
        exclusions = [
            {"from_pk_m": 0, "to_pk_m": pk[first] + 15},
            {"from_pk_m": pk[last] - 10, "to_pk_m": pk[-1]},
        ]
        reference_config = dict(self.reference, seed=options.get("reference_seed", options["seed"]),
                                zones=[], manual_features=[],
                                exclusion_zones=[{"from_pk_m": 0, "to_pk_m": 65}, exclusions[1]])
        reference = None
        reference_bounds = (0.0, 0.0)
        reference_pairs = []
        if "reference_m" in options:
            reference = RoadRelief(rows, stations, pk, config=reference_config)
            reference_bounds = remap(options["reference_m"], axis_stations)
            reference_pk = remap(options["reference_m"], pk)
            exclusions.append({"from_pk_m": reference_pk[0] - 2, "to_pk_m": reference_pk[1] + 2})
            reference_pairs = [
                (pit, feature) for pit, feature in zip(reference.pits, reference.features)
                if reference_bounds[0] <= pit[0] - pit[2] and pit[0] + pit[2] <= reference_bounds[1]
            ]
            set_pits(reference, reference_pairs)

        profiles = {}
        for name, density, depth in (("good", [0, 1], [.012, .025]),
                                     ("light", [2, 4], [.023, .045]),
                                     ("worn", [5, 8], [.035, .065]),
                                     ("rough", [9, 12], [.04, .07])):
            if name == "rough" and not options.get("rough_m"):
                continue
            base = self.reference["profiles"]["desgastado" if name in ("worn", "rough") else "compactado"]
            profiles[name] = dict(base, density_per_100m=density, depth_m=depth)
        zones = [
            {"from_pk_m": a, "to_pk_m": b, "profile": name}
            for name in ("good", "worn", "rough") for interval in options.get(f"{name}_m", [])
            for a, b in [remap(interval, pk)]
        ]
        config = dict(reference_config, seed=options["seed"], zones=zones, profiles=profiles,
                      default_profile="light", corrugations=[], crests=[], settlements=[], undulation_m=.006,
                      exclusion_zones=exclusions)
        if "pit_patches" in options:
            rng = random.Random(options["seed"])
            pits = []
            for patch in options["pit_patches"]:
                start, end = patch["range_m"]
                interval = (end - start) / patch["count"]
                for i in range(patch["count"]):
                    progress = start + (i + rng.uniform(.18, .82)) * interval
                    pits.append(dict(
                        pk_m=interpolate_station(progress, self.progress, pk),
                        lateral_fraction=patch["lateral_fraction"] + rng.uniform(-.04, .04),
                        length_m=rng.uniform(.85, 1.55), width_m=rng.uniform(.55, .95),
                        depth_m=rng.uniform(*patch["depth_m"]),
                    ))
            config.update(manual_features=pits, undulation_m=0.0,
                          exclusion_zones=[*exclusions, {"from_pk_m": pk[0], "to_pk_m": pk[-1],
                                                         "procedural_only": True}])
        generated = RoadRelief(rows, stations, pk, config=config)
        if "pit_patches" in options and len(generated.pits) != len(pits):
            raise ValueError(f"{self.path.name}: one or more asphalt pits did not fit")
        # Check every 100 m window that would contain a candidate, including
        # windows spanning the transition out of the preserved opening.
        accepted = []
        occupied = sorted(pit[0] for pit, _ in reference_pairs)
        for pit, feature in zip(generated.pits, generated.features):
            s = pit[0]
            starts = occupied[bisect_left(occupied, s - 100):bisect_right(occupied, s)] + [s]
            if any(bisect_left(occupied, a + 100) - bisect_left(occupied, a)
                   >= options["maximum_pits_per_100m"] for a in starts if s < a + 100):
                continue
            occupied.insert(bisect_right(occupied, s), s)
            accepted.append((pit, feature))
        set_pits(generated, accepted)
        assert all(bisect_left(occupied, s + 100) - i <= options["maximum_pits_per_100m"]
                   for i, s in enumerate(occupied))
        waterbars = []
        for raw_bar in options.get("waterbars", []):
            bar = dict(raw_bar)
            bar["station_m"] = interpolate_station(float(raw_bar["station_m"]), self.progress, axis_stations)
            waterbars.append(bar)
        return ProfiledRoad(
            reference, generated, reference_bounds, axis_stations[first], axis_stations[last],
            [remap(bounds, axis_stations) for bounds in options.get("good_m", [])],
            [(remap(p["range_m"], axis_stations), p) for p in options.get("crown", [])],
            [(remap(p["range_m"], axis_stations), p) for p in options.get("settlement", [])],
            waterbars=waterbars,
            banking_plan=self.banking_plan,
            corridor_stations=stations,
        )


class ProfiledRoad(RoadRelief):
    def __init__(
        self, reference, generated, reference_bounds, start, finish, good, crowns, settlements,
        *, waterbars=None, banking_plan=None, corridor_stations=None,
    ):
        self.reference = reference
        self.generated = generated
        self.reference_bounds = reference_bounds
        self.race_bounds = (start, finish)
        self.good = good
        self.crowns = crowns
        self.settlements = settlements
        self.waterbars = waterbars or []
        self.banking_plan = banking_plan
        self.corridor_stations = corridor_stations
        self.start_station = generated.start_station
        self.seed = generated.seed
        self.max_depth = generated.max_depth
        start, end = reference_bounds
        self.corrugations = [p for p in (reference.corrugations if reference else [])
                             if start < p["end_m"] + self.start_station
                             and p["start_m"] + self.start_station < end]
        self.crests = [p for p in (reference.crests if reference else [])
                       if start < p["center_m"] + self.start_station < end]
        reference_pairs = list(zip(reference.pits, reference.features)) if reference else []
        set_pits(self, reference_pairs + list(zip(generated.pits, generated.features)))

    def height(self, station, t, half_width):
        blend = envelope(station, self.reference_bounds, 12.0)
        if blend == 1.0:
            z = self.reference.height(station, t, half_width)
        else:
            good = max((envelope(station, bounds, 25.0) for bounds in self.good), default=0.0)
            race_fade = envelope(station, self.race_bounds, 15.0)
            z = race_fade * (1 - .55 * good) * self.generated.height(station, t, half_width)
            if blend:
                z = z * (1 - blend) + blend * self.reference.height(station, t, half_width)
        if self.waterbars:
            lateral_m = t * half_width
            for bar in self.waterbars:
                z += evaluate_waterbar(station, lateral_m, half_width, bar)
        return z

    def _crown_fillet_diff(self, station):
        if not self.banking_plan or not self.corridor_stations:
            return 0.0, 0.0
        sl = interpolate_station(station, self.corridor_stations, self.banking_plan["slope_left"])
        sr = interpolate_station(station, self.corridor_stations, self.banking_plan["slope_right"])
        return 0.5 * (sr - sl), self.banking_plan["fillet_radius"]

    def section(self, row, station):
        points = super().section(row, station)
        active_crowns = [(envelope(station, bounds, 35.0), p) for bounds, p in self.crowns
                         if bounds[0] < station < bounds[1]]
        s_diff, fillet_r = self._crown_fillet_diff(station)
        center = points[ROAD_COLUMNS // 2]
        left_width = (points[0] - center).xy.length
        right_width = (points[-1] - center).xy.length
        for i, point in enumerate(points):
            t = 2 * i / ROAD_COLUMNS - 1
            fraction = abs(t)
            half_width = left_width if t < 0 else right_width
            if abs(s_diff) > 1e-7 and fillet_r > 0.0 and half_width > fillet_r:
                # Apply C1 crown fillet across centerline with exact 0 error at center & edges.
                y = t * half_width
                point.z += s_diff * (smooth_abs(y, fillet_r) - fraction * (half_width - 0.5 * fillet_r))
            # Round the existing 2.5% centre-to-edge crown. Heights at both
            # road edges and at the centre match the shared corridor.
            for weight, patch in active_crowns:
                rounded = .025 * half_width * fraction * (1 - fraction) ** 2
                drift = patch["bias_m"] * t * (1 - t * t) ** 2
                point.z += weight * (rounded + drift)
            for bounds, patch in self.settlements:
                u = (t - patch["lateral_fraction"]) / patch["half_width_fraction"]
                if abs(u) < 1:
                    point.z += patch["height_m"] * dome(station, bounds) * (1 - u * u) ** 2
        return points
