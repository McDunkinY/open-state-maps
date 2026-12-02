#!/usr/bin/env bash
# Seeds many states at once: streams the OpenStreetMap planet file from AWS Open Data, keeps the US
# (Geofabrik's US outline), cuts each state from that with its Geofabrik .poly outline, and stores
# each one in the osm-data release.
#   seed-from-planet.sh <work dir> <id> [<id> ...]
# Needs GH_TOKEN, GITHUB_REPOSITORY and DATA_RELEASE.
#
# Geofabrik refuses GitHub's runners after a few downloads and slowed a whole-US download to a crawl,
# so only the small outline files come from Geofabrik. The planet copy on AWS Open Data is meant for
# bulk downloads; it is made weekly, and the next build brings the stored extracts up to date from the
# replication feed as usual.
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

get -o "$work/us.poly" "${base%/}.poly"

# The newest weekly planet file (planet/pbf/<year>/planet-<yymmdd>.osm.pbf), about 100 GB. It is too
# big for the runner's disk, so it streams straight through osmium, which keeps only the US.
bucket="https://osm-planet-us-west-2.s3.amazonaws.com"
key="$(for year in $(date -u +%Y) $(( $(date -u +%Y) - 1 )); do
  curl --fail --silent --show-error --retry 5 "$bucket/?list-type=2&prefix=planet/pbf/$year/"
done | python3 -c '
import re, sys
keys = sorted(k for k in re.findall(r"<Key>([^<]+)</Key>", sys.stdin.read()) if k.endswith(".osm.pbf"))
print(keys[-1] if keys else "")')"
[ -n "$key" ] || { echo "::error::no planet file found on AWS Open Data"; exit 1; }
echo "::notice::Seeding from $bucket/$key"
expected="$(curl --fail --silent --show-error --retry 5 "$bucket/$key.md5" | cut -d' ' -f1)"

us="$work/us.osm.pbf"
for attempt in 1 2 3; do
  if curl --fail --location --silent --show-error --retry 5 --connect-timeout 60 --speed-time 300 --speed-limit 1000000 "$bucket/$key" |
      tee >(md5sum | cut -d' ' -f1 > "$work/planet.md5") |
      osmium extract --overwrite --strategy=simple --polygon="$work/us.poly" -F pbf -o "$us" -; then
    sleep 5 # let md5sum finish
    if [ "$(cat "$work/planet.md5")" = "$expected" ]; then
      break
    fi
    echo "::warning::planet md5 mismatch (attempt $attempt)"
  else
    echo "::warning::planet stream failed (attempt $attempt)"
  fi
  [ "$attempt" -lt 3 ] || { echo "::error::could not stream the planet file"; exit 1; }
  sleep 60
done
ts="$(osmium fileinfo -g header.option.osmosis_replication_timestamp "$us")"
if [ -z "$ts" ]; then
  # Planet files are dated by the day their data runs to (planet-261123 -> 2026-11-23T00:00:00Z).
  d="$(basename "$key" .osm.pbf)"; d="${d#planet-}"
  ts="20${d:0:2}-${d:2:2}-${d:4:2}T00:00:00Z"
fi
echo "::notice::US cut from the planet: $(stat -c %s "$us") bytes, data to $ts"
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
echo "::notice::Seeded ${#ids[@]} states from the planet file: ${ids[*]}"
