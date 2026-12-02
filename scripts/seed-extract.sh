#!/usr/bin/env bash
# Downloads one Geofabrik state extract and its outline into $2/<id>/ and checks it against
# Geofabrik's .md5.
#   seed-extract.sh washington data/extracts
# Only used to seed a state that has no stored extract yet: after that, the weekly build keeps the
# stored copy up to date with OpenStreetMap's change files and doesn't download it again.
set -euo pipefail
id="$1"
dir="${2:-data/extracts}/$id"
base="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["geofabrik_base"])' "$(dirname "$0")/../states/catalog.json")"
mkdir -p "$dir"
ua="weekly-atlas weekly build (+https://github.com/${GITHUB_REPOSITORY:-McDunkinY/weekly-atlas})"

# Geofabrik sometimes refuses connections for a few minutes; keep trying for up to ~15 minutes.
get() {
  curl --fail --location --retry 10 --retry-delay 60 --retry-all-errors --connect-timeout 60 --silent --show-error -A "$ua" -o "$2" "$1"
}

if [ -s "$dir/$id.osm.pbf" ] && [ -s "$dir/$id.poly" ]; then
  echo "$id already downloaded"
  exit 0
fi

get "$base$id.poly" "$dir/$id.poly"
for attempt in 1 2; do
  get "$base$id-latest.osm.pbf.md5" "$dir/$id.osm.pbf.md5"
  get "$base$id-latest.osm.pbf" "$dir/$id.osm.pbf"
  expected="$(cut -d' ' -f1 "$dir/$id.osm.pbf.md5")"
  actual="$(md5sum "$dir/$id.osm.pbf" | cut -d' ' -f1)"
  if [ "$expected" = "$actual" ]; then
    echo "$id: md5 ok ($actual), $(stat -c %s "$dir/$id.osm.pbf") bytes"
    exit 0
  fi
  # Geofabrik may have replaced the file between the two downloads; try once more.
  echo "$id: md5 mismatch (expected $expected, got $actual), attempt $attempt" >&2
  sleep 60
done
rm -f "$dir/$id.osm.pbf"
exit 1
