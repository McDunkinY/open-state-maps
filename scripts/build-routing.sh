#!/usr/bin/env bash
# Builds and checks one state's Valhalla routing pack.
#   build-routing.sh <id> "<neighbour ids>" "<lon,lat>"
# Expects:
#   data/extracts/<id>/<id>.osm.pbf and .poly, and each neighbour's .osm.pbf (the same files the map
#   is built from)
#   data/valhalla/timezones.sqlite, made by `valhalla_build_timezones` (built here if missing)
#   Docker, and python3 with routing/requirements.txt installed
# Writes dist/<id>-valhalla.tar (the tiles, uncompressed, with Valhalla's tar index),
# dist/<id>-valhalla.json (the pack's manifest) and dist/<id>.routing.json (for assembling the
# release), and exits non-zero if a check fails.
#
# The pack covers the state plus ROUTING_BUFFER_KM into its neighbours, cut from the state's extract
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
pack="$id-valhalla.tar"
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
osmium merge --overwrite -o "$work/merged.osm.pbf" "${inputs[@]}"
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

echo "::group::valhalla_build_config"
v valhalla_build_config \
  --mjolnir-tile-dir "$dir/tiles" \
  --mjolnir-tile-extract "$dir/$pack" \
  --mjolnir-traffic-extract "" \
  --mjolnir-admin "$dir/admins.sqlite" \
  --mjolnir-timezone "$dir/timezones.sqlite" \
  --mjolnir-transit-dir "" \
  --mjolnir-concurrency "$(nproc)" \
  --additional-data-elevation "" \
  > "$work/valhalla.json"
python3 - "$work/valhalla.json" <<'PY'
import json, sys
c = json.load(open(sys.argv[1]))
m = c["mjolnir"]
print(json.dumps({k: m[k] for k in ("tile_dir", "tile_extract", "admin", "timezone", "transit_dir")}, indent=2))
print("elevation:", repr(c["additional_data"]["elevation"]))
PY
echo "::endgroup::"

echo "::group::valhalla_build_admins"
v valhalla_build_admins -c "$dir/valhalla.json" "$dir/routing.osm.pbf"
echo "::endgroup::"

echo "::group::valhalla_build_tiles"
v valhalla_build_tiles -c "$dir/valhalla.json" "$dir/routing.osm.pbf"
echo "::endgroup::"

echo "::group::valhalla_build_extract"
v valhalla_build_extract -c "$dir/valhalla.json" --overwrite -v
echo "::endgroup::"

tiles="$(find "$work/tiles" -name '*.gph' | wc -l)"
levels="$(cd "$work/tiles" && for l in */; do printf '%s=%s ' "${l%/}" "$(find "$l" -name '*.gph' | wc -l)"; done)"
echo "$id: $tiles tiles ($levels)"
mv "$work/$pack" "$out/$pack"
rm -rf "$work/tiles" "$work/routing.osm.pbf"

previous_bytes=0
if curl --fail --location --silent --retry 3 -o data/previous-index.json \
  "https://github.com/$repo/releases/latest/download/index.json"; then
  previous_bytes="$(python3 - "$id" "$VALHALLA_VERSION" <<'PY'
import json, sys
idx = json.load(open("data/previous-index.json"))
for s in idx.get("states", []):
    r = s.get("parts", {}).get("routing")
    if s["id"] == sys.argv[1] and r and r.get("valhalla") == sys.argv[2]:
        print(r["bytes"])
        break
else:
    print(0)
PY
)"
fi
echo "$id: last week's pack $previous_bytes bytes (0 means none with this Valhalla version)"

# Check the packed tar, not the tile folder: a config with only tile_extract set, as on the phone.
echo "::group::checks"
python3 - "$work/valhalla.json" "$dir/$pack" > "$work/check.json" <<'PY'
import json, sys
c = json.load(open(sys.argv[1]))
c["mjolnir"]["tile_dir"] = "/nonexistent"
c["mjolnir"]["tile_extract"] = sys.argv[2]
print(json.dumps(c))
PY
ln -f "$out/$pack" "$work/$pack" 2>/dev/null || cp "$out/$pack" "$work/$pack"
route() { v valhalla_service "$dir/check.json" route "$1" 2>/dev/null || true; }
lon="${check_point%,*}"; lat="${check_point#*,}"
failures=()
cross_km=""
cross_to=""
# A short route at the state's check point.
local_req="{\"locations\":[{\"lon\":$lon,\"lat\":$lat},{\"lon\":$(python3 -c "print($lon+0.02)"),\"lat\":$(python3 -c "print($lat+0.01)")}],\"costing\":\"auto\",\"units\":\"kilometers\"}"
local_km="$(route "$local_req" | python3 -c 'import json,sys
try: print(json.load(sys.stdin)["trip"]["summary"]["length"])
except Exception: pass')"
if [ -n "$local_km" ]; then
  echo "$id: route at the check point ok ($local_km km)"
else
  failures+=("no route at the check point $check_point")
fi
# A route across the state line: from the check point to a road 8 km or more past the outline (the
# probes are 10 km out, and the end may snap at most 2 km). Probes in the sea or in Canada or Mexico
# find no road, so try them nearest first until one works.
while read -r plon plat; do
  req="{\"locations\":[{\"lon\":$lon,\"lat\":$lat},{\"lon\":$plon,\"lat\":$plat,\"search_cutoff\":2000}],\"costing\":\"auto\",\"units\":\"kilometers\"}"
  km="$(route "$req" | python3 -c 'import json,sys
try: print(json.load(sys.stdin)["trip"]["summary"]["length"])
except Exception: pass')"
  if [ -n "$km" ]; then
    cross_km="$km"; cross_to="$plon,$plat"
    echo "$id: route across the state line ok, to $cross_to ($km km)"
    break
  fi
done < <(python3 -c 'import json,sys; [print(*p) for p in json.load(open(sys.argv[1]))]' "$work/probes.json")
[ -n "$cross_km" ] || failures+=("no route from the check point to any point 10 km past the state line")
[ "$tiles" -gt 0 ] || failures+=("no tiles")
bytes="$(stat -c %s "$out/$pack")"
if [ "$previous_bytes" -gt 0 ] && [ "$bytes" -lt $((previous_bytes * 70 / 100)) ]; then
  failures+=("pack is $bytes bytes, more than 30% smaller than last week's $previous_bytes")
fi
rm -f "$work/$pack"
echo "::endgroup::"

printf '%s\n' "${failures[@]}" > "$work/failures.txt"
python3 - "$id" "$osm_date" "$out" "$tiles" "$levels" "$built" "$work/failures.txt" "$local_km" "$cross_km" "$cross_to" <<PY
import hashlib, json, sys
from pathlib import Path
sid, osm_date, out, tiles, levels, built, failures, local_km, cross_km, cross_to = sys.argv[1:]
out = Path(out)
pack = out / f"{sid}-valhalla.tar"
h = hashlib.sha256()
with open(pack, "rb") as f:
    for chunk in iter(lambda: f.read(1 << 20), b""):
        h.update(chunk)
manifest = {
    "id": sid,
    "valhalla": "$VALHALLA_VERSION",
    "built": built,
    "osm_date": osm_date,
    "tiles": int(tiles),
    "tiles_by_level": {k: int(v) for k, v in (p.split("=") for p in levels.split())},
    "buffer_km": $ROUTING_BUFFER_KM,
    "elevation": False,
    "transit": False,
    "timezones": "timezone-boundary-builder $TIMEZONES_VERSION",
    "file": pack.name,
    "bytes": pack.stat().st_size,
    "sha256": h.hexdigest(),
    "attribution": "© OpenStreetMap contributors",
    "licence": "ODbL-1.0",
}
(out / f"{sid}-valhalla.json").write_text(json.dumps(manifest, indent=2) + "\n")
result = dict(manifest)
result["manifest"] = f"{sid}-valhalla.json"
result["checks"] = {"local_route_km": local_km or None, "cross_border_route_km": cross_km or None,
                    "cross_border_to": cross_to or None}
result["failures"] = [l for l in Path(failures).read_text().splitlines() if l]
(out / f"{sid}.routing.json").write_text(json.dumps(result, indent=2))
print(json.dumps(result, indent=2))
PY

if [ "${#failures[@]}" -gt 0 ]; then
  echo "::error::$id routing pack failed its checks; last week's pack will be carried forward if it has the same Valhalla version"
  for f in "${failures[@]}"; do echo "::error::$f"; done
  exit 1
fi
rm -rf "$work"
echo "$id: routing pack $pack, $bytes bytes, all checks passed"
