#!/usr/bin/env python3
"""Turns states/build.txt and states/catalog.json into the build matrix.

TRY_STATES (ids separated by commas or spaces) adds states for a dry run; the workflow sets it only
when nothing will be published.

Prints JSON with:
  states:   the states to build, with neighbours, check point and runner
  extracts: every Geofabrik extract those builds need (states plus neighbours), each once
Also writes them to $GITHUB_OUTPUT when set.
"""
import json
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_RUNNER = "ubuntu-latest"


def load():
    catalog = json.loads((ROOT / "states" / "catalog.json").read_text())
    by_id = {s["id"]: s for s in catalog["states"]}
    wanted = []
    for line in (ROOT / "states" / "build.txt").read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        if line not in by_id:
            sys.exit(f"states/build.txt: {line!r} is not in states/catalog.json")
        if line in wanted:
            sys.exit(f"states/build.txt: {line!r} is listed twice")
        wanted.append(line)
    if not wanted:
        sys.exit("states/build.txt lists no states")
    # A dry run can try more states without listing them in build.txt.
    for extra in os.environ.get("TRY_STATES", "").replace(",", " ").split():
        if extra not in by_id:
            sys.exit(f"TRY_STATES: {extra!r} is not in states/catalog.json")
        if extra not in wanted:
            wanted.append(extra)
    return catalog, by_id, wanted


def artifact_pattern(ids):
    names = sorted(ids)
    if len(names) == 1:
        return f"extract-{names[0]}"
    return "extract-{" + ",".join(names) + "}"


def main():
    catalog, by_id, wanted = load()
    states = []
    extracts = []
    for sid in wanted:
        s = by_id[sid]
        needed = [sid] + s["neighbours"]
        for e in needed:
            if e not in extracts:
                extracts.append(e)
        states.append({
            "id": sid,
            "name": s["name"],
            "neighbours": " ".join(s["neighbours"]),
            "check_point": ",".join(str(v) for v in s["check_point"]),
            "runner": s.get("runner", DEFAULT_RUNNER),
            "extracts_pattern": artifact_pattern(needed),
        })
    plan = {"states": states, "extracts": extracts, "ids": " ".join(wanted)}
    print(json.dumps(plan, indent=2))
    out = os.environ.get("GITHUB_OUTPUT")
    if out:
        with open(out, "a") as f:
            f.write(f"states={json.dumps(states)}\n")
            f.write(f"extracts={json.dumps(extracts)}\n")
            f.write(f"ids={plan['ids']}\n")


if __name__ == "__main__":
    main()
