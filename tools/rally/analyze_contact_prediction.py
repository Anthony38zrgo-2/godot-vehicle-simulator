"""Summarize contact_prediction_probe.gd paired traces using only the standard library."""
import argparse
import json
from collections import Counter
from math import ceil
from pathlib import Path


def describe(values):
    if not values:
        return {}
    ordered = sorted(values)
    return {f"p{p}": round(ordered[ceil(len(values) * p / 100) - 1], 5)
            for p in (50, 95, 99, 100)}


def summarize(rows, indices=range(4)):
    return summarize_samples([row[4][i] for row in rows for i in indices])


def summarize_samples(samples):
    # Wheel record: actual class, forecast outcome, plane mm, angle deg,
    # held-distance mm, hub x, hub z, surface, selected pass hit count.
    comparable = [s for s in samples if s[2] is not None]
    within = sum(s[1] == "within" for s in samples)
    held = sum(s[4] < 1 and s[3] < 1 for s in comparable)
    return dict(base=len(samples), within=within, held=held, comparable=len(comparable),
                outcomes=Counter(s[1] for s in samples), actual=Counter(s[0] for s in samples),
                plane_mm=describe([s[2] for s in comparable]),
                hold_mm=describe([s[4] for s in comparable]),
                normal_deg=describe([s[3] for s in comparable]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("audit", type=Path)
    parser.add_argument("control", type=Path)
    args = parser.parse_args()
    audit = json.loads(args.audit.read_text(encoding="utf8"))
    control = json.loads(args.control.read_text(encoding="utf8"))
    if control["rows"] or audit["car"] != control["car"] or len(audit["trace"]) != 2760:
        raise SystemExit("Incompatible probe runs")
    if audit["trace"] != control["trace"]:
        raise SystemExit("Control mismatch: inspect trace before interpreting predictions")
    rows = audit["rows"]
    if any(r[2] < 4 or len(r[4]) != 4 for r in rows):
        raise SystemExit("Missing base sweeps")
    phases = {}
    for name in ("start", "drive", "drop"):
        subset = [r for r in rows if r[0] == name]
        if not subset or (name == "drive" and len(subset) != 2040):
            raise SystemExit(f"Incomplete phase {name}")
        phases[name] = dict(summarize(subset), sweeps=sum(r[2] for r in subset),
                            overlaps=sum(r[3] for r in subset))
    drive = [r for r in rows if r[0] == "drive"]
    # Offline upper bound: skip only confirmed successes, never adjacent
    # steps on the same wheel. A real scheduler cannot see the next error.
    blocked = [False] * 4
    upper = 0
    for row in drive:
        for i, sample in enumerate(row[4]):
            blocked[i] = not blocked[i] and sample[1] == "within"
            upper += int(blocked[i])
    zones = sorted({int(s[6] // 20) * 20 for r in drive for s in r[4]})
    report = dict(car=audit["car"], matched_ticks=len(audit["trace"]), phases=phases,
                  max_speed_kmh=max(r[1] for r in drive), offline_upper_skips=upper,
                  wheels={i: summarize(drive, [i]) for i in range(4)},
                  speed={lo: summarize([r for r in drive if lo <= r[1] < lo + 20])
                         for lo in range(0, 80, 20)},
                  z_m={lo: summarize_samples([s for r in drive for s in r[4] if lo <= s[6] < lo + 20]) for lo in zones})
    if len(drive[0][4][0]) >= 11:
        for field, label in [(9, "cell"), (10, "corridor")]:
            report[label] = {risk: summarize_samples([s for r in drive for s in r[4] if s[field] == risk])
                             for risk in range(-1, 4)}
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
