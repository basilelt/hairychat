#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2019-Present Christian Kußowski
# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Regression gate for perf results.

  thresholds.py generate out/final_a.json out/final_b.json out/final_c.json [--margin 1.5] [--keys frames,requests_total] > thresholds.json
  thresholds.py check out/run.json thresholds.json

Gated metrics per scenario: wall_ms, build_p99_ms, build_worst_ms, missed_build_frames,
ui_thread_cpu_ms, frames (idle scenarios must not tick) and requests_total.
Thresholds are the worst value of the baseline runs * margin (plus a floor so tiny numbers
don't flap). Frame-time metrics are noisy on a shared box: gate on ui_thread_cpu_ms,
frames and requests_total in CI and treat p99 as advisory.
Scenarios that failed to run (wall_ms == -1) always fail the check.
"""
import json
import sys

GATED = {"wall_ms": 100, "build_p99_ms": 15, "build_worst_ms": 25, "missed_build_frames": 6,
         "ui_thread_cpu_ms": 250, "frames": 5, "requests_total": 5}


def load(path):
    data = json.load(open(path))
    return {r["name"]: r for r in data["results"]}


def generate(paths, margin, keys=None):
    runs = [load(p) for p in paths]
    out = {}
    for name in runs[0]:
        rows = [run[name] for run in runs if name in run and run[name]["wall_ms"] >= 0]
        if not rows:
            continue
        out[name] = {}
        for k, floor in GATED.items():
            if keys and k not in keys:
                continue
            worst = max(r.get(k, 0) for r in rows)
            if any(k in r for r in rows):
                out[name][k] = round(max(worst * margin, worst + floor), 1)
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
        margin = float(sys.argv[sys.argv.index("--margin") + 1]) if "--margin" in sys.argv else 1.5
        keys = sys.argv[sys.argv.index("--keys") + 1].split(",") if "--keys" in sys.argv else None
        generate([a for a in sys.argv[2:] if a.endswith(".json")], margin, keys)
    else:
        sys.exit(check(sys.argv[2], sys.argv[3]))
