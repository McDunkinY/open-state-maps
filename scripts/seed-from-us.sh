#!/usr/bin/env bash
# Seeds many states at once: downloads Geofabrik's whole-US extract a single time, cuts each state
# from it with its Geofabrik .poly outline, and stores each one in the osm-data release.
#   seed-from-us.sh <work dir> <id> [<id> ...]
# Needs GH_TOKEN, GITHUB_REPOSITORY and DATA_RELEASE.
#
# Geofabrik refuses GitHub's runners after a few downloads, so seeding dozens of states one by one
# (seed-extract.sh) would fail part way. One large download, plus a small outline file per state, is
# a single heavy request instead. Geofabrik cuts its state extracts from this same US extract, with
# these same outlines.
set -euo pipefail
work="$1"; shift
ids=("$@")
here="$(dirname "$0")"
base="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["geofabrik_base"])' "$here/../states/catalog.json")"
us_url="${base%/}-latest.osm.pbf" # .../north-america/us/ -> .../north-america/us-latest.osm.pbf
ua="weekly-atlas weekly build (+https://github.com/${GITHUB_REPOSITORY:-McDunkinY/weekly-atlas})"
# osmium extract keeps an id set per extract (up to about 2 GB each for US-wide node ids with
# complete_ways), so cut a few states per pass over the file to stay inside 16 GB of memory.
batch="${SEED_BATCH:-6}"
mkdir -p "$work/polys" "$work/out"
work="$(realpath "$work")" # osmium reads the paths in its config file relative to the config file

get() {
  curl --fail --location --retry 10 --retry-delay 60 --retry-all-errors --connect-timeout 60 --silent --show-error -A "$ua" "$@"
}

echo "::group::outlines"
for id in "${ids[@]}"; do
  get -o "$work/polys/$id.poly" "$base$id.poly"
  sleep 2
done
echo "::endgroup::"

us="$work/us.osm.pbf"
get -o "$us.md5" "$us_url.md5"
for attempt in 1 2 3 4 5 6; do
  # -C - resumes a download that was cut off.
  if curl --fail --location --connect-timeout 60 --silent --show-error -A "$ua" -C - -o "$us" "$us_url"; then
    break
  fi
  [ "$attempt" -lt 6 ] || { echo "::error::could not download the US extract"; exit 1; }
  echo "::warning::US extract download interrupted (attempt $attempt); resuming in 2 minutes"
  sleep 120
done
expected="$(cut -d' ' -f1 "$us.md5")"
actual="$(md5sum "$us" | cut -d' ' -f1)"
if [ "$expected" != "$actual" ]; then
  echo "::error::US extract md5 mismatch (expected $expected, got $actual); Geofabrik may have replaced it mid-download"
  exit 1
fi
ts="$(osmium fileinfo -g header.option.osmosis_replication_timestamp "$us")"
echo "::notice::US extract: $(stat -c %s "$us") bytes, data to $ts"
df -h "$work"

for ((i = 0; i < ${#ids[@]}; i += batch)); do
  part=("${ids[@]:i:batch}")
  echo "::group::cut ${part[*]}"
  python3 - "$work" "$ts" "${part[@]}" > "$work/extracts.json" <<'PY'
import json, sys
work, ts, ids = sys.argv[1], sys.argv[2], sys.argv[3:]
print(json.dumps({
    "directory": f"{work}/out",
    "extracts": [{
        "output": f"{i}.osm.pbf",
        "polygon": {"file_name": f"{work}/polys/{i}.poly", "file_type": "poly"},
        "output_header": {"osmosis_replication_timestamp": ts},
    } for i in ids],
}))
PY
  osmium extract --overwrite --strategy=complete_ways --config="$work/extracts.json" "$us"
  echo "::endgroup::"
  for id in "${part[@]}"; do
    pbf="$work/out/$id.osm.pbf"
    test -s "$pbf" || { echo "::error::$id: nothing was cut"; exit 1; }
    echo "$id: $(stat -c %s "$pbf") bytes"
    gh release upload "$DATA_RELEASE" --repo "$GITHUB_REPOSITORY" --clobber "$pbf#$id $ts" "$work/polys/$id.poly"
    rm -f "$pbf"
  done
done
echo "::notice::Seeded ${#ids[@]} states from the US extract: ${ids[*]}"
