#!/usr/bin/env python3
import argparse
import json
import os

p = argparse.ArgumentParser()
p.add_argument("--existing")
p.add_argument("--out", required=True)
p.add_argument("--repo", required=True)
p.add_argument("--version", required=True)
p.add_argument("--build", required=True)
p.add_argument("--date", required=True)
p.add_argument("--url", required=True)
p.add_argument("--size", type=int, required=True)
p.add_argument("--notes", default="")
p.add_argument("--bundle-id", required=True)
p.add_argument("--min-os", default="15.0")
p.add_argument("--paid", action="store_true")
a = p.parse_args()

owner, name = a.repo.split("/")
raw = f"https://raw.githubusercontent.com/{a.repo}"
suffix = "-paid" if a.paid else ""

if a.existing and os.path.exists(a.existing):
    with open(a.existing) as f:
        src = json.load(f)
else:
    src = {
        "name": "HairyChat (paid Apple ID)" if a.paid else "HairyChat",
        "subtitle": "A fork of FluffyChat, the cute Matrix client",
        "description": (
            "HairyChat with the share and notification extensions, for paid Apple developer accounts."
            if a.paid
            else "Unofficial HairyChat builds for sideloading with SideStore."
        ),
        "iconURL": f"{raw}/main/ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png",
        "website": f"https://github.com/{a.repo}",
        "tintColor": "#5625BA",
        "apps": [],
        "news": [],
    }

src["identifier"] = f"io.github.{owner.lower()}.{name.lower()}.source{suffix}"
src["sourceURL"] = f"{raw}/sidestore/source{suffix}.json"

app = next((x for x in src["apps"] if x.get("bundleIdentifier") == a.bundle_id), None)
if app is None:
    app = {
        "name": "HairyChat",
        "bundleIdentifier": a.bundle_id,
        "developerName": owner,
        "subtitle": "Matrix client",
        "localizedDescription": (
            "HairyChat is a Matrix client forked from FluffyChat. Includes the share and notification extensions; push needs a paid Apple ID and an APNs-enabled push gateway."
            if a.paid
            else "HairyChat is a Matrix client forked from FluffyChat. Push notifications are not available on this build."
        ),
        "iconURL": src["iconURL"],
        "tintColor": src["tintColor"],
        "screenshotURLs": [],
        "versions": [],
    }
    src["apps"].append(app)

entry = {
    "version": a.version,
    "buildVersion": a.build,
    "date": a.date,
    "downloadURL": a.url,
    "localizedDescription": a.notes or f"HairyChat {a.version}",
    "size": a.size,
    "minOSVersion": a.min_os,
}
app["versions"] = [entry] + [
    v for v in app["versions"]
    if (v.get("version"), v.get("buildVersion")) != (a.version, a.build)
]

with open(a.out, "w") as f:
    json.dump(src, f, indent=2)
    f.write("\n")
