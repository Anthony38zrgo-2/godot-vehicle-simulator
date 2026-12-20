"""Check paired contact traces and summarize per-tick wheel result costs."""
import json
import math
import statistics
import sys
from pathlib import Path


def timing(samples):
    xs = sorted(samples)
    return dict(mean=round(statistics.mean(xs), 2),
                p95=xs[math.ceil(len(xs) * .95) - 1],
                p99=xs[math.ceil(len(xs) * .99) - 1])


def physical(row):
    # Index 6 counts queries including possible safety repeats.
    return row[:6] + row[7:]


def same_physics(a, b):
    # Contact power is summed in floating point. Report exact differences
    # separately, tolerating one representable step only on this aggregate.
    if a[:6] != b[:6] or a[7:9] != b[7:9] or a[10:] != b[10:]:
        return False
    left, right = a[9].copy(), b[9].copy()
    x = left.pop("ground_drag_power_w", 0.0)
    y = right.pop("ground_drag_power_w", 0.0)
    return left == right and abs(x - y) <= max(math.ulp(x), math.ulp(y))


def analyze(run, reference):
    if run["mode"] != "original" or len(run["trace"]) != 2760:
        raise ValueError("Expected 2760 ticks and the original schedule")
    rows = [r for r in run["schedule"] if 361 <= r[0] <= 2400]
    if len(rows) != 2040 or len({r[8] for r in rows}) != 2040:
        raise ValueError("Incomplete driving sample")
    for r in rows:
        if any(r[4:7]) or r[3] < 4 or sum(r[9][:17]) != r[3]:
            raise ValueError(f"Unexpected sweep count at tick {r[0]}")
    mismatches = [i for i, (a, b) in enumerate(zip(run["trace"], reference["trace"]))
                  if physical(a) != physical(b)]
    exact = len(mismatches)
    mismatches = [i for i in mismatches if not same_physics(run["trace"][i], reference["trace"][i])]
    counts = [sum(r[9][i] for r in rows) for i in range(17)]
    return dict(limit=run["limit"], retry=run["retry"],
                exact_difference_ticks=exact, mismatch_ticks=len(mismatches), first_mismatch=next(iter(mismatches), None),
                sweeps=sum(counts), hits={i: n for i, n in enumerate(counts) if n},
                retries=sum(r[9][17] for r in rows),
                casts_us=timing(r[9][18] for r in rows),
                contact_us=timing(r[2] for r in rows), vehicle_us=timing(r[1] for r in rows))


def main():
    paths = list(map(Path, sys.argv[1:]))
    reference = json.loads(paths[0].read_text(encoding="utf8"))
    if reference["limit"] != 16:
        raise ValueError("First argument must be a 16-result baseline")
    results = {}
    for path in paths:
        data = json.loads(path.read_text(encoding="utf8"))
        if data["car"] != reference["car"]:
            raise ValueError("Different vehicles")
        results[path.stem] = analyze(data, reference)
    print(json.dumps(results, indent=2))
    return int(any(r["mismatch_ticks"] for r in results.values()))


if __name__ == "__main__":
    sys.exit(main())
