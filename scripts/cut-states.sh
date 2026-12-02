#!/usr/bin/env bash
# Cuts state extracts out of the whole-US extract, the way Geofabrik cuts its own state files: one
# .osm.pbf per state, inside the state's Geofabrik .poly outline, with complete ways.
#   cut-states.sh <us.osm.pbf> <poly dir> <out dir> <id>...
# Writes <out dir>/<id>/<id>.osm.pbf and <out dir>/<id>/<id>.poly for each id, carrying over the
# OSM data timestamp so the build can report it.
# osmium holds a set of ids for each extract it writes at once, so states are cut a few at a time
# (CUT_BATCH, default 4) to stay inside a standard runner's memory.
set -euo pipefail
us="$1"; polys="$2"; out="$3"; shift 3
batch="${CUT_BATCH:-4}"
mkdir -p "$out"
timestamp="$(osmium fileinfo -g header.option.osmosis_replication_timestamp "$us")"
echo "whole-US extract: OSM data from $timestamp"

ids=("$@")
for ((i = 0; i < ${#ids[@]}; i += batch)); do
  group=("${ids[@]:i:batch}")
  config="$out/cut-$i.json"
  python3 - "$config" "$out" "$polys" "$timestamp" "${group[@]}" <<'PY'
import json, os, sys
config, out, polys, timestamp, *ids = sys.argv[1:]
json.dump({
    "directory": os.path.abspath(out),
    "extracts": [{
        "output": f"{i}.osm.pbf",
        "polygon": {"file_name": os.path.abspath(os.path.join(polys, f"{i}.poly")), "file_type": "poly"},
        "output_header": {"osmosis_replication_timestamp": timestamp},
    } for i in ids],
}, open(config, "w"), indent=1)
PY
  start=$SECONDS
  osmium extract --verbose --strategy=complete_ways --config="$config" --overwrite "$us" 2>&1 |
    tee "$out/cut-$i.log" | grep -E "Peak memory|Writing|Done" || true
  test "${PIPESTATUS[0]}" -eq 0
  peak="$(grep -oE 'Peak memory used: [0-9]+ MBytes' "$out/cut-$i.log" | grep -oE '[0-9]+' || echo '?')"
  echo "::notice::cut ${group[*]} in $((SECONDS - start)) s, peak memory ${peak} MB"
  for id in "${group[@]}"; do
    mkdir -p "$out/$id"
    mv "$out/$id.osm.pbf" "$out/$id/$id.osm.pbf"
    cp "$polys/$id.poly" "$out/$id/$id.poly"
    echo "$id: $(stat -c %s "$out/$id/$id.osm.pbf") bytes"
  done
  rm -f "$config" "$out/cut-$i.log"
done
