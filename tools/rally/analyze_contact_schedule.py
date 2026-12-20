"""Compare contact_prediction_probe.gd original, shadow and adaptive runs."""
import json
import math
import re
from pathlib import Path
import sys
from statistics import mean


def stats(xs):
    values = sorted(xs)
    if not values:
        return {}
    return dict(mean=round(mean(xs), 4), p95=round(values[math.ceil(.95*len(xs))-1], 4),
                p99=round(values[math.ceil(.99*len(xs))-1], 4), maximum=round(max(values), 4))


def position(row):
    return [float(s) for s in re.findall(r"[-+]?\d*\.?\d+(?:e[-+]?\d+)?", row[0])[-3:]]


def summarize(run):
    rows = [r for r in run["schedule"] if 361 <= r[0] <= 2400]
    assert len(rows) == 2040 and len(set(r[8] for r in rows)) == 2040
    last = 0
    for r in run["schedule"]:
        assert not (r[4] & last) and r[4].bit_count() <= 2
        assert r[3] >= 4 - r[5].bit_count()
        assert r[5] == (r[4] if run["mode"] == "adaptive" else 0)
        last = r[4]
    errors = [e for r in rows for e in r[7]]
    return dict(selected=sum(r[4].bit_count() for r in rows),
                skipped=sum(r[5].bit_count() for r in rows),
                per_wheel=[sum(bool(r[4] & (1 << i)) for r in rows) for i in range(4)],
                sweeps=sum(r[3] for r in rows), guards=sum(r[6] for r in rows),
                contact_us=stats([r[2] for r in rows]), total_us=stats([r[1] for r in rows]),
                shadow_within=sum(0 <= mm < 1 and 0 <= deg < 1 for mm, deg in errors),
                shadow_ambiguous=sum(mm < 0 for mm, deg in errors),
                error_mm=stats([mm for mm, deg in errors if mm >= 0]),
                error_deg=stats([deg for mm, deg in errors if mm >= 0]))


def main():
    original, shadow, adaptive = [json.loads(Path(p).read_text(encoding="utf8")) for p in sys.argv[1:]]
    assert [r["mode"] for r in (original, shadow, adaptive)] == ["original", "shadow", "adaptive"]
    assert original["trace"] == shadow["trace"], "Shadow affected the baseline"
    assert len(original["trace"]) == len(adaptive["trace"]) == 2760
    paired = list(zip(original["trace"][361:2401], adaptive["trace"][361:2401]))
    report = {run["mode"]: summarize(run) for run in (original, shadow, adaptive)}
    report["trajectory_m"] = stats([math.dist(position(a), position(b)) for a, b in paired])
    report["load_delta_n"] = stats([abs(x-y) for a, b in paired for x, y in zip(a[3], b[3])])
    report["surface_mismatch_ticks"] = sum(a[5] != b[5] for a, b in paired)
    report["barrier_mismatch_ticks"] = sum(a[8] != b[8] for a, b in paired)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
