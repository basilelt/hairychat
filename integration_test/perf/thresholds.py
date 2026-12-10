#!/usr/bin/env python3
"""Regression gate for perf results.

  thresholds.py generate perf_out/run.json [--margin 2.0] > thresholds.json
  thresholds.py check perf_out/run.json thresholds.json

Gated metrics per scenario: wall_ms, build_p99_ms, build_worst_ms, missed_build_frames,
ui_thread_cpu_ms. Thresholds are baseline * margin (plus a floor so tiny numbers don't flap).
Scenarios that failed to run (wall_ms == -1) always fail the check.
"""
import json
import sys

GATED = {"wall_ms": 50, "build_p99_ms": 8, "build_worst_ms": 12, "missed_build_frames": 3,
         "ui_thread_cpu_ms": 200}


def load(path):
    data = json.load(open(path))
    return {r["name"]: r for r in data["results"]}


def generate(path, margin):
    out = {}
    for name, r in load(path).items():
        if r["wall_ms"] < 0:
            continue
        out[name] = {k: round(max(r.get(k, 0) * margin, r.get(k, 0) + floor), 1)
                     for k, floor in GATED.items() if k in r}
    json.dump(out, sys.stdout, indent=1, sort_keys=True)
    print()


def check(path, thr_path):
    results = load(path)
    thr = json.load(open(thr_path))
    bad = 0
    for name, limits in thr.items():
        r = results.get(name)
        if r is None or r["wall_ms"] < 0:
            print(f"FAIL {name}: scenario did not run")
            bad += 1
            continue
        for k, limit in limits.items():
            if r.get(k, 0) > limit:
                print(f"FAIL {name}.{k}: {r[k]} > {limit}")
                bad += 1
    print("perf gate:", "FAILED" if bad else "ok", f"({bad} violations)")
    return 1 if bad else 0


if __name__ == "__main__":
    if sys.argv[1] == "generate":
        margin = float(sys.argv[sys.argv.index("--margin") + 1]) if "--margin" in sys.argv else 2.0
        generate(sys.argv[2], margin)
    else:
        sys.exit(check(sys.argv[2], sys.argv[3]))
