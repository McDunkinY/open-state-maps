#!/usr/bin/env python3
"""Puts this week's release together in release/.

  assemble-release.py --tag 2026-12-07 --built 2026-12-07T06:00:00Z --ids "washington idaho oregon"

Reads dist/<id>.result.json and dist/<id>.pmtiles for every state that built and passed its
checks. A state that didn't is carried forward: last week's file is downloaded from the latest
release, checked against last week's index.json, and listed with its older osm_date. Writes
release/index.json, release/<id>.pmtiles, release/SHA256SUMS and release-notes.md.
release/states.geojson must already exist (it's written by `Main outlines`).

Routing packs (states/routing.txt) are handled the same way, on their own: dist/<id>.routing.json,
dist/<id>-valhalla.tar and dist/<id>-valhalla.json. A pack that failed is carried forward only if
last week's was built with the same Valhalla version (routing/valhalla.env), because apps must run
the version the pack was built with. Otherwise the state is published without one that week.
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


def read_env(path):
    env = {}
    for line in path.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            env[k] = v
    return env


def routing_states():
    ids = []
    for line in (ROOT / "states" / "routing.txt").read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if line:
            ids.append(line)
    return ids


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def fetch(url, dest=None):
    req = urllib.request.Request(url, headers={"User-Agent": "weekly-atlas release"})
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


def routing_part(sid, dist, out, latest, previous_entry, valhalla):
    """This week's routing pack for a state, last week's if this week's failed, or None."""
    result_file = dist / f"{sid}.routing.json"
    if result_file.exists():
        r = json.loads(result_file.read_text())
        if r["failures"]:
            print(f"::warning::{sid} routing pack failed its checks: {'; '.join(r['failures'])}")
        elif r["valhalla"] != valhalla:
            print(f"::warning::{sid} routing pack was built with Valhalla {r['valhalla']}, not {valhalla}")
        else:
            src = dist / r["file"]
            if sha256(src) != r["sha256"]:
                sys.exit(f"{sid}: routing pack checksum changed between build and publish")
            shutil.move(src, out / r["file"])
            shutil.move(dist / r["manifest"], out / r["manifest"])
            return {
                "file": r["file"],
                "bytes": r["bytes"],
                "sha256": r["sha256"],
                "format": "valhalla-tar",
                "valhalla": r["valhalla"],
                "osm_date": r["osm_date"],
                "tiles": r["tiles"],
                "buffer_km": r["buffer_km"],
                "manifest": r["manifest"],
            }
    else:
        print(f"::warning::{sid}: no routing pack was built this week")
    old = ((previous_entry or {}).get("parts") or {}).get("routing")
    if not old:
        print(f"::warning::{sid}: no earlier routing pack to carry forward; published without one")
        return None
    if old.get("valhalla") != valhalla:
        print(f"::warning::{sid}: last week's routing pack is Valhalla {old.get('valhalla')}, not {valhalla}; "
              "not carried forward, published without one")
        return None
    print(f"{sid}: carrying forward last week's {old['file']} ({old['osm_date']})")
    dest = out / old["file"]
    fetch(latest + old["file"], dest)
    if sha256(dest) != old["sha256"]:
        sys.exit(f"{sid}: last week's routing pack doesn't match last week's index.json")
    fetch(latest + old["manifest"], out / old["manifest"])
    old = dict(old)
    old["carried_forward"] = True
    return old


def routing_notes(states, previous, valhalla, base, tag, missing, catalog):
    with_routing = [s for s in states if "routing" in s["parts"]]
    if not with_routing and not missing:
        return [], []
    banner, notes = [], []
    old_versions = sorted({
        s["parts"]["routing"].get("valhalla")
        for s in (previous or {}).get("states", [])
        if "routing" in s.get("parts", {})
    } - {valhalla})
    if old_versions:
        banner += [
            f"> **Routing packs moved to Valhalla {valhalla}** (last release: {', '.join(old_versions)}). "
            f"Apps must route with Valhalla {valhalla} to read this week's packs. Keep last week's packs "
            "until the app is updated.",
            "",
        ]
    rows = []
    for s in with_routing:
        r = s["parts"]["routing"]
        note = " (last week's, this week's build failed)" if r.get("carried_forward") else ""
        rows.append(
            f"| {s['name']} | [`{r['file']}`]({base}/download/{tag}/{r['file']}) | "
            f"{human(r['bytes'])} ({r['bytes']:,} bytes) | {r['tiles']:,} | {r['osm_date']}{note} |"
        )
    notes += [
        f"### Routing packs (Valhalla {valhalla})",
        "",
        f"Offline routing tiles for [Valhalla](https://github.com/valhalla/valhalla) {valhalla}, one "
        "uncompressed tar per state, covering the state and about "
        f"{with_routing[0]['parts']['routing']['buffer_km'] if with_routing else 25} km into its neighbours. "
        "Each has a `<state>-valhalla.json` manifest. No elevation or transit.",
        "",
        "| State | File | Size | Tiles | OpenStreetMap data from |",
        "| --- | --- | --- | --- | --- |",
        *rows,
    ]
    if missing:
        notes += ["", "No routing pack this week (failed, nothing with this Valhalla version to carry forward): "
                  + ", ".join(catalog[m]["name"] for m in missing)]
    notes += [
        "",
        "Routing data © OpenStreetMap contributors, under the ODbL. Time zones from "
        "[timezone-boundary-builder](https://github.com/evansiroky/timezone-boundary-builder) (ODbL). "
        "Built with Valhalla (MIT licence). Directions come from volunteer-made data and can be wrong: "
        "**don't rely on them for navigation safety**.",
        "",
    ]
    return banner, notes


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--tag", required=True)
    p.add_argument("--built", required=True)
    p.add_argument("--ids", required=True)
    p.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", "McDunkinY/weekly-atlas"))
    p.add_argument("--dist", default="dist")
    p.add_argument("--out", default="release")
    args = p.parse_args()

    catalog = {s["id"]: s for s in json.loads((ROOT / "states" / "catalog.json").read_text())["states"]}
    out = Path(args.out)
    out.mkdir(exist_ok=True)
    dist = Path(args.dist)
    latest = f"https://github.com/{args.repo}/releases/latest/download/"

    valhalla = read_env(ROOT / "routing" / "valhalla.env")["VALHALLA_VERSION"]
    want_routing = routing_states()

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
    routing_built, routing_carried, routing_missing = [], [], []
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
            entry = json.loads(json.dumps(previous_states[sid]))
            entry["parts"].pop("routing", None)  # decided on its own below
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
        if sid in want_routing:
            routing = routing_part(sid, dist, out, latest, previous_states.get(sid), valhalla)
            if routing:
                entry["parts"]["routing"] = routing
                routing_built.append(sid) if not routing.get("carried_forward") else routing_carried.append(sid)
            else:
                routing_missing.append(sid)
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
    banner, routing_section = routing_notes(states, previous, valhalla, base, args.tag, routing_missing, catalog)
    after = next(i for i, l in enumerate(notes) if l.startswith("Apps should read")) + 2
    notes = banner + notes[:after] + routing_section + notes[after:]
    Path("release-notes.md").write_text("\n".join(notes) + "\n")

    print(json.dumps(index, indent=2))
    print(f"built: {built}, carried forward: {carried}, left out: {missing}")
    print(f"routing packs built: {routing_built}, carried forward: {routing_carried}, left out: {routing_missing}")


if __name__ == "__main__":
    main()
