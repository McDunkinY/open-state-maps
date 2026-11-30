#!/usr/bin/env python3
"""Puts this week's release together in release/.

  assemble-release.py --tag 2026-12-07 --built 2026-12-07T06:00:00Z --ids "washington idaho oregon"

Reads dist/<id>.result.json and dist/<id>.pmtiles for every state that built and passed its
checks. A state that didn't is carried forward: last week's file is downloaded from the latest
release, checked against last week's index.json, and listed with its older osm_date. Writes
release/index.json, release/<id>.pmtiles, release/SHA256SUMS and release-notes.md.
release/states.geojson must already exist (it's written by `Main outlines`).
"""
import argparse
import hashlib
import json
import os
import shutil
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ATTRIBUTION = "© OpenMapTiles © OpenStreetMap contributors"
FORMAT = 1


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def fetch(url, dest=None):
    req = urllib.request.Request(url, headers={"User-Agent": "open-state-maps release"})
    with urllib.request.urlopen(req, timeout=600) as resp:
        if dest is None:
            return resp.read()
        with open(dest, "wb") as f:
            shutil.copyfileobj(resp, f, 1 << 20)


def schema_name(version):
    if not version:
        return None
    major_minor = ".".join(version.split(".")[:2])
    return f"openmaptiles-{major_minor}"


def human(n):
    for unit in ["B", "KB", "MB", "GB"]:
        if n < 1024 or unit == "GB":
            return f"{n:.0f} {unit}" if unit in ("B", "KB") else f"{n:.1f} {unit}"
        n /= 1024


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--tag", required=True)
    p.add_argument("--built", required=True)
    p.add_argument("--ids", required=True)
    p.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", "McDunkinY/open-state-maps"))
    p.add_argument("--dist", default="dist")
    p.add_argument("--out", default="release")
    args = p.parse_args()

    catalog = {s["id"]: s for s in json.loads((ROOT / "states" / "catalog.json").read_text())["states"]}
    out = Path(args.out)
    out.mkdir(exist_ok=True)
    dist = Path(args.dist)
    latest = f"https://github.com/{args.repo}/releases/latest/download/"

    outlines = json.loads((out / "states.geojson").read_text())
    bbox = {f["properties"]["id"]: f["bbox"] for f in outlines["features"]}

    previous = None
    try:
        previous = json.loads(fetch(latest + "index.json"))
        print(f"last release built {previous.get('built')}")
    except Exception as e:  # first release, or GitHub unavailable
        print(f"no previous index.json ({e})")
    previous_states = {s["id"]: s for s in (previous or {}).get("states", [])}

    states, built, carried, missing = [], [], [], []
    for sid in args.ids.split():
        info = catalog[sid]
        result_file = dist / f"{sid}.result.json"
        if result_file.exists() and not json.loads(result_file.read_text())["failures"]:
            r = json.loads(result_file.read_text())
            src = dist / r["file"]
            if sha256(src) != r["sha256"]:
                sys.exit(f"{sid}: checksum changed between build and publish")
            shutil.move(src, out / r["file"])
            entry = {
                "id": sid,
                "name": info["name"],
                "iso": info["iso"],
                "osm_date": r["osm_date"],
                "bounds": bbox[sid],
                "parts": {
                    "map": {
                        "file": r["file"],
                        "bytes": r["bytes"],
                        "sha256": r["sha256"],
                        "schema": schema_name(r["schema_version"]),
                        "extras": r["extras"],
                        "minzoom": 0,
                        "maxzoom": 14,
                    }
                },
            }
            built.append(sid)
        elif sid in previous_states:
            entry = previous_states[sid]
            entry["carried_forward"] = True
            part = entry["parts"]["map"]
            dest = out / part["file"]
            print(f"{sid}: carrying forward last week's {part['file']} ({entry['osm_date']})")
            fetch(latest + part["file"], dest)
            if sha256(dest) != part["sha256"]:
                sys.exit(f"{sid}: last week's file doesn't match last week's index.json")
            if sid in bbox:
                entry["bounds"] = bbox[sid]
            carried.append(sid)
        else:
            print(f"::warning::{sid} failed and has no earlier release to carry forward; it is left out")
            missing.append(sid)
            continue
        states.append(entry)

    if not built:
        sys.exit("no state built this week; not publishing")

    # Outlines only for states that are in the release.
    included = {s["id"] for s in states}
    outlines["features"] = [f for f in outlines["features"] if f["properties"]["id"] in included]
    (out / "states.geojson").write_text(json.dumps(outlines, separators=(",", ":")))

    index = {
        "format": FORMAT,
        "built": args.built,
        "attribution": ATTRIBUTION,
        "states": states,
    }
    (out / "index.json").write_text(json.dumps(index, indent=2, ensure_ascii=False) + "\n")

    files = sorted(f for f in out.iterdir() if f.is_file() and f.name != "SHA256SUMS")
    (out / "SHA256SUMS").write_text("".join(f"{sha256(f)}  {f.name}\n" for f in files))

    base = f"https://github.com/{args.repo}/releases"
    rows = []
    for s in states:
        m = s["parts"]["map"]
        note = " (last week's, this week's build failed)" if s.get("carried_forward") else ""
        rows.append(
            f"| {s['name']} | [`{m['file']}`]({base}/download/{args.tag}/{m['file']}) | "
            f"{human(m['bytes'])} | {s['osm_date']}{note} |"
        )
    notes = [
        f"Weekly build of {args.tag}. Data © OpenStreetMap contributors, available under the "
        "[Open Database Licence](https://www.openstreetmap.org/copyright).",
        "",
        "| State | File | Size | OpenStreetMap data from |",
        "| --- | --- | --- | --- |",
        *rows,
        "",
        f"Apps should read [`index.json`]({base}/latest/download/index.json) from the latest release. "
        "Checksums are in `index.json` and `SHA256SUMS`.",
        "",
        "**Attribution.** Anyone showing these maps must show: "
        "[© OpenMapTiles](https://openmaptiles.org/) "
        "[© OpenStreetMap contributors](https://www.openstreetmap.org/copyright)",
        "",
        "Built with [Planetiler](https://github.com/onthegomap/planetiler) from "
        "[Geofabrik](https://download.geofabrik.de/) extracts, with "
        "[Natural Earth](https://www.naturalearthdata.com/) (public domain) and "
        "[OSM water polygons](https://osmdata.openstreetmap.de/data/water-polygons.html). "
        "See the [README](https://github.com/" + args.repo + "#credits) for full credits.",
        "",
        "_OpenStreetMap is a trademark of the OpenStreetMap Foundation. This project is not endorsed by "
        "or affiliated with the OpenStreetMap Foundation. Provided as is, with no warranty; don't rely "
        "on it for navigation safety._",
    ]
    if missing:
        notes += ["", "Not in this release (failed, nothing to carry forward): " + ", ".join(missing)]
    Path("release-notes.md").write_text("\n".join(notes) + "\n")

    print(json.dumps(index, indent=2))
    print(f"built: {built}, carried forward: {carried}, left out: {missing}")


if __name__ == "__main__":
    main()
