#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2019-Present Christian Kußowski
# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Adds per-scenario homeserver request counts to a results file.

  count_requests.py <flutter drive log> <results.json> [--container hc-synapse] [--user @alice:localhost]

Reads the PERF_MARK lines the benchmark prints, counts the Synapse access-log lines of the
benchmark user inside each scenario's time window and writes requests_total (without /sync
long polls), sync_requests and the busiest endpoints into the results JSON.
"""
import collections
import json
import re
import subprocess
import sys
import urllib.parse

args = sys.argv[1:]
log_path, res_path = args[0], args[1]
container = args[args.index("--container") + 1] if "--container" in args else "hc-synapse"
user = args[args.index("--user") + 1] if "--user" in args else "@alice:localhost"

marks = {}
for line in open(log_path, errors="replace"):
    if line.startswith("PERF_MARK "):
        _, name, start, end = line.split()
        marks[name] = (start, end)

LINE = re.compile(r'\{%s\} Processed request: .*? "(\w+) (\S+) HTTP' % re.escape(user))


def norm(path):
    path = urllib.parse.unquote(path.split("?")[0])
    path = re.sub(r"![^/]+", "!ROOM", path)
    path = re.sub(r"\$[^/]+", "$EVENT", path)
    path = re.sub(r"@[^/]+:[^/]+", "@USER", path)
    path = re.sub(r"/send/([^/]+)/[^/]+$", r"/send/\1/TXN", path)
    path = re.sub(r"/(download|thumbnail)/[^/]+/[^/?]+", r"/\1/MXC", path)
    return path


results = json.load(open(res_path))
for r in results["results"]:
    window = marks.get(r["name"])
    if not window:
        continue
    out = subprocess.run(
        ["docker", "logs", "--since", window[0], "--until", window[1], container],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True).stdout.splitlines()
    counter = collections.Counter()
    for line in out:
        m = LINE.search(line)
        if m:
            counter[f"{m.group(1)} {norm(m.group(2))}"] += 1
    sync = sum(c for k, c in counter.items() if "/sync" in k)
    r["sync_requests"] = sync
    r["requests_total"] = sum(counter.values()) - sync
    r["requests"] = dict(counter.most_common(8))
json.dump(results, open(res_path, "w"), indent=1)
print("merged request counts into", res_path)
