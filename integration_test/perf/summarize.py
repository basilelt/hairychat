#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2019-Present Christian Kußowski
# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Median of several result files as a markdown table.

  summarize.py out/final_a.json out/final_b.json out/final_c.json
  summarize.py --max out/final_*.json     # worst value per metric (used for thresholds)
"""
import json
import statistics
import sys

METRICS = ["wall_ms", "build_p50_ms", "build_p90_ms", "build_p99_ms", "build_worst_ms",
           "missed_build_frames", "frames", "ui_thread_cpu_ms", "requests_total"]


def load(paths):
    runs = []
    for p in paths:
        runs.append({r["name"]: r for r in json.load(open(p))["results"]})
    return runs


def aggregate(runs, fn):
    names = []
    for run in runs:
        for n in run:
            if n not in names:
                names.append(n)
    out = {}
    for n in names:
        rows = [run[n] for run in runs if n in run and run[n]["wall_ms"] >= 0]
        if not rows:
            continue
        out[n] = {m: fn([r[m] for r in rows if m in r] or [0]) for m in METRICS}
    return out


def main():
    args = sys.argv[1:]
    use_max = "--max" in args
    paths = [a for a in args if not a.startswith("--")]
    agg = aggregate(load(paths), max if use_max else statistics.median)
    if "--json" in args:
        json.dump(agg, sys.stdout, indent=1, sort_keys=True)
        return
    print("| scenario | wall ms | build p50 | p90 | p99 | worst | missed | frames | UI cpu ms | requests |")
    print("|---|---|---|---|---|---|---|---|---|---|")
    for n, r in agg.items():
        print(f"| {n} | {r['wall_ms']:.0f} | {r['build_p50_ms']:.1f} | {r['build_p90_ms']:.1f} | "
              f"{r['build_p99_ms']:.1f} | {r['build_worst_ms']:.1f} | {r['missed_build_frames']:.0f} | "
              f"{r['frames']:.0f} | {r['ui_thread_cpu_ms']:.0f} | {r['requests_total']:.0f} |")


if __name__ == "__main__":
    main()
