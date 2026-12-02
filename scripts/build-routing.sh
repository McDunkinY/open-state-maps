#!/usr/bin/env bash
# Builds and checks one state's two Valhalla routing packs.
#   build-routing.sh <id> "<neighbour ids>" "<lon,lat>"
# Expects:
#   data/extracts/<id>/<id>.osm.pbf and .poly, and each neighbour's .osm.pbf (the same files the map
#   is built from)
#   data/valhalla/timezones.sqlite, made by `valhalla_build_timezones` (built here if missing)
#   Docker, and python3 with routing/requirements.txt installed
# Writes to dist/:
#   <id>-valhalla.tar.gz        full pack: everything Valhalla routes on (car, foot, bicycle)
#   <id>-valhalla-drive.tar.gz  driving-only pack: leaves out ways only usable on foot or by bicycle
#   <id>-valhalla.json          manifest of both packs
#   <id>.routing.json           for assembling the release, with each pack's check failures
# Each archive holds a Valhalla tile directory as it is (0/, 1/, 2/ ... *.gph), so it unpacks straight
# into mjolnir.tile_dir. Exits non-zero if any check fails.
#
# The packs cover the state plus ROUTING_BUFFER_KM into its neighbours, cut from the state's extract
# merged with its neighbours'. Elevation and transit are left out.
#
# VALHALLA_LOCAL=1 runs the Valhalla tools from PATH instead of the pinned Docker image (for testing
# this script; packs for release are only built with the image).
set -euo pipefail
id="$1"
neighbours="$2"
check_point="$3"
repo="${GITHUB_REPOSITORY:-McDunkinY/weekly-atlas}"
built="${BUILT:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}"
here="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../routing/valhalla.env
. "$here/routing/valhalla.env"

extracts=data/extracts
out=dist
work="data/routing/$id"
rm -rf "$work"
mkdir -p "$out" "$work"

if [ -n "${VALHALLA_LOCAL:-}" ]; then
  dir="$(cd "$work" && pwd)"
  v() { (cd "$dir" && "$@"); }
else
  dir=/data
  v() {
    docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD/$work:/data" -w /data \
      "$VALHALLA_IMAGE" "$@"
  }
fi

osm_date="$(osmium fileinfo -g header.option.osmosis_replication_timestamp "$extracts/$id/$id.osm.pbf")"
echo "$id: OSM data from $osm_date, Valhalla $VALHALLA_VERSION"

echo "::group::cut the state plus $ROUTING_BUFFER_KM km"
python3 "$here/scripts/buffer-poly.py" "$extracts/$id/$id.poly" "$ROUTING_BUFFER_KM" "$work/area.poly" \
  --probes="$work/probes.json" --check-point="$check_point"
inputs=("$extracts/$id/$id.osm.pbf")
for n in $neighbours; do
  if [ -s "$extracts/$n/$n.osm.pbf" ]; then
    inputs+=("$extracts/$n/$n.osm.pbf")
  else
    echo "::error::$id: the extract for neighbour $n is missing"
    exit 1
  fi
done
# Extracts of different dates can hold two versions of the same border object; keep only the newest.
osmium merge --overwrite -o "$work/all-versions.osm.pbf" "${inputs[@]}"
osmium time-filter --overwrite -o "$work/merged.osm.pbf" "$work/all-versions.osm.pbf"
rm -f "$work/all-versions.osm.pbf"
# "smart" keeps multipolygons and boundaries whole where they cross the cut, so areas and the admin
# polygons Valhalla reads stay valid.
osmium extract --overwrite --strategy=smart -S types=multipolygon,boundary --polygon="$work/area.poly" \
  -o "$work/routing.osm.pbf" "$work/merged.osm.pbf"
rm -f "$work/merged.osm.pbf"
ls -la "$work/routing.osm.pbf"
echo "::endgroup::"

echo "::group::time zones"
if [ -s data/valhalla/timezones.sqlite ]; then
  cp data/valhalla/timezones.sqlite "$work/timezones.sqlite"
else
  echo "data/valhalla/timezones.sqlite is missing; building it"
  v valhalla_build_timezones > "$work/timezones.sqlite"
fi
ls -la "$work/timezones.sqlite"
echo "::endgroup::"

# config <name> <extra valhalla_build_config args...>: writes $work/<name>.json
config() {
  local name="$1"; shift
  v valhalla_build_config \
    --mjolnir-tile-dir "$dir/$name" \
    --mjolnir-tile-extract "" \
    --mjolnir-traffic-extract "" \
    --mjolnir-admin "$dir/admins.sqlite" \
    --mjolnir-timezone "$dir/timezones.sqlite" \
    --mjolnir-transit-dir "" \
    --mjolnir-concurrency "$(nproc)" \
    --additional-data-elevation "" \
    "$@" > "$work/$name.json"
}

echo "::group::valhalla_build_admins"
config admins
v valhalla_build_admins -c "$dir/admins.json" "$dir/routing.osm.pbf"
echo "::endgroup::"

previous_index=""
if curl --fail --location --silent --retry 3 -o data/previous-index.json \
  "https://github.com/$repo/releases/latest/download/index.json"; then
  previous_index=data/previous-index.json
fi

lon="${check_point%,*}"; lat="${check_point#*,}"
lon2="$(python3 -c "print(round($lon + 0.02, 5))")"; lat2="$(python3 -c "print(round($lat + 0.01, 5))")"
km() { python3 -c 'import json,sys
try: print(json.load(sys.stdin)["trip"]["summary"]["length"])
except Exception: pass'; }

# pigz writes ordinary gzip on every core (single-threaded gzip took 5 minutes a pack for Washington,
# and would take 20 for California). Its output doesn't depend on the number of cores.
if command -v pigz >/dev/null; then
  gz=(pigz -n -9)
else
  echo "::warning::pigz isn't installed; compressing with gzip on one core"
  gz=(gzip -n -9)
fi

: > "$work/packs.jsonl"
status=0
for profile in full drive; do
  if [ "$profile" = full ]; then
    file="$id-valhalla.tar.gz"
    extra=()
  else
    file="$id-valhalla-drive.tar.gz"
    # Ways that only pedestrians or cyclists may use (footways, paths, cycleways, steps, pedestrian
    # streets) are left out; everything a car can use stays.
    extra=(--mjolnir-include-pedestrian False --mjolnir-include-bicycle False)
  fi
  echo "::group::$profile: valhalla_build_config and valhalla_build_tiles"
  config "$profile" "${extra[@]}"
  v valhalla_build_tiles -c "$dir/$profile.json" "$dir/routing.osm.pbf"
  echo "::endgroup::"

  # Only the tiles, in Valhalla's own layout, in a stable order with no owners or times, so the same
  # tiles always give the same archive.
  find "$work/$profile" -type f ! -name '*.gph' -print -delete
  tiles="$(find "$work/$profile" -name '*.gph' | wc -l)"
  unpacked="$(find "$work/$profile" -name '*.gph' -printf '%s\n' | awk '{s += $1} END {print s + 0}')"
  levels="$(cd "$work/$profile" && for l in */; do printf '%s=%s ' "${l%/}" "$(find "$l" -name '*.gph' | wc -l)"; done)"
  tar -C "$work/$profile" --sort=name --owner=0 --group=0 --numeric-owner --mtime="$osm_date" \
    -cf - . | "${gz[@]}" > "$out/$file"
  bytes="$(stat -c %s "$out/$file")"
  rm -rf "${work:?}/$profile"
  echo "$id $profile: $file, $bytes bytes ($unpacked unpacked), $tiles tiles ($levels)"

  echo "::group::$profile: checks"
  failures=()
  # Check the published archive: unpack it into a fresh tile directory, as the phone will.
  mkdir -p "$work/check"
  tar -xzf "$out/$file" -C "$work/check"
  python3 - "$work/$profile.json" "$dir/check" > "$work/check.json" <<'PY'
import json, sys
c = json.load(open(sys.argv[1]))
c["mjolnir"]["tile_dir"] = sys.argv[2]
print(json.dumps(c))
PY
  route() { v valhalla_service "$dir/check.json" route "$1" 2>/dev/null || true; }
  costings=(auto)
  [ "$profile" = full ] && costings+=(pedestrian bicycle)
  for costing in "${costings[@]}"; do
    d="$(route "{\"locations\":[{\"lon\":$lon,\"lat\":$lat},{\"lon\":$lon2,\"lat\":$lat2}],\"costing\":\"$costing\",\"units\":\"kilometers\"}" | km)"
    if [ -n "$d" ]; then
      echo "$id $profile: $costing route at the check point ok ($d km)"
    else
      failures+=("no $costing route at the check point $check_point")
    fi
  done
  # A route across the state line: from the check point to a road 8 km or more past the outline (the
  # probes are 10 km out, and the end may snap at most 2 km). Probes in the sea or in Canada or Mexico
  # find no road, so try them nearest first until one works. States with no neighbouring state
  # (Alaska, Hawaii, Puerto Rico) have nothing across the line to route to, so they skip this.
  cross=""
  [ -z "${neighbours// /}" ] && cross="none"
  while [ -z "$cross" ] && read -r plon plat; do
    d="$(route "{\"locations\":[{\"lon\":$lon,\"lat\":$lat},{\"lon\":$plon,\"lat\":$plat,\"search_cutoff\":2000}],\"costing\":\"auto\",\"units\":\"kilometers\"}" | km)"
    if [ -n "$d" ]; then
      cross="$d"
      echo "$id $profile: route across the state line ok, to $plon,$plat ($d km)"
      break
    fi
  done < <(python3 -c 'import json,sys; [print(*p) for p in json.load(open(sys.argv[1]))]' "$work/probes.json")
  [ -n "$cross" ] || failures+=("no route from the check point to any point 10 km past the state line")
  [ "$cross" = none ] && echo "$id $profile: no neighbouring state, so no route across the state line to check"
  [ "$tiles" -gt 0 ] || failures+=("no tiles")
  previous_bytes=0
  if [ -n "$previous_index" ]; then
    previous_bytes="$(python3 - "$previous_index" "$id" "$profile" "$VALHALLA_VERSION" <<'PY'
import json, sys
idx, sid, profile, version = json.load(open(sys.argv[1])), *sys.argv[2:]
for s in idx.get("states", []):
    if s["id"] == sid:
        for p in s.get("parts", {}).get("routing", []):
            if p.get("profile") == profile and p.get("valhalla") == version:
                print(p["bytes"])
                sys.exit()
print(0)
PY
)"
  fi
  if [ "$previous_bytes" -gt 0 ] && [ "$bytes" -lt $((previous_bytes * 70 / 100)) ]; then
    failures+=("$file is $bytes bytes, more than 30% smaller than last week's $previous_bytes")
  fi
  rm -rf "${work:?}/check"
  echo "::endgroup::"

  if [ "${#failures[@]}" -gt 0 ]; then
    status=1
    echo "::error::$id: $file failed its checks; last week's will be carried forward if it has the same Valhalla version"
    for f in "${failures[@]}"; do echo "::error::$f"; done
  fi
  python3 - "$out/$file" "$profile" "$tiles" "$levels" "$unpacked" "$work/packs.jsonl" "${failures[@]}" <<'PY'
import hashlib, json, sys
from pathlib import Path
path, profile, tiles, levels, unpacked, jsonl, *failures = sys.argv[1:]
h = hashlib.sha256()
with open(path, "rb") as f:
    for chunk in iter(lambda: f.read(1 << 20), b""):
        h.update(chunk)
pack = {
    "profile": profile,
    "file": Path(path).name,
    "bytes": Path(path).stat().st_size,
    "unpacked_bytes": int(unpacked),
    "sha256": h.hexdigest(),
    "tiles": int(tiles),
    "tiles_by_level": {k: int(v) for k, v in (p.split("=") for p in levels.split())},
    "failures": failures,
}
with open(jsonl, "a") as f:
    f.write(json.dumps(pack) + "\n")
PY
done
rm -f "$work/routing.osm.pbf"

python3 - "$id" "$osm_date" "$built" "$out" "$work/packs.jsonl" "$VALHALLA_VERSION" "$ROUTING_BUFFER_KM" "$TIMEZONES_VERSION" <<'PY'
import json, sys
from pathlib import Path
sid, osm_date, built, out, jsonl, version, buffer_km, tz = sys.argv[1:]
out = Path(out)
packs = [json.loads(l) for l in open(jsonl)]
common = {
    "valhalla": version,
    "built": built,
    "osm_date": osm_date,
    "buffer_km": float(buffer_km) if "." in buffer_km else int(buffer_km),
}
manifest = {
    "id": sid,
    **common,
    "elevation": False,
    "transit": False,
    "timezones": f"timezone-boundary-builder {tz}",
    "attribution": "© OpenStreetMap contributors",
    "licence": "ODbL-1.0",
    "packs": [{k: v for k, v in p.items() if k != "failures"} for p in packs],
}
(out / f"{sid}-valhalla.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")
result = {"id": sid, **common, "manifest": f"{sid}-valhalla.json", "packs": packs}
(out / f"{sid}.routing.json").write_text(json.dumps(result, indent=2, ensure_ascii=False))
print(json.dumps(result, indent=2, ensure_ascii=False))
PY

if [ "$status" -ne 0 ]; then
  exit 1
fi
rm -rf "$work"
echo "$id: both routing packs passed their checks"
