#!/usr/bin/env bash
# Downloads Geofabrik's whole-US extract to $1/us.osm.pbf (default data/us) and checks it against
# Geofabrik's .md5. One file a week replaces one download per state, which Geofabrik was starting to
# refuse. An interrupted download resumes where it stopped.
#   download-us.sh data/us
set -euo pipefail
dir="${1:-data/us}"
url="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["geofabrik_us_extract"])' "$(dirname "$0")/../states/catalog.json")"
mkdir -p "$dir"
ua="weekly-atlas weekly build (+https://github.com/${GITHUB_REPOSITORY:-McDunkinY/weekly-atlas})"

# Geofabrik sometimes refuses connections for a few minutes; keep trying for up to ~15 minutes.
get() {
  curl --fail --location --retry 10 --retry-delay 60 --retry-all-errors --connect-timeout 60 \
    --silent --show-error -A "$ua" "$@"
}

for attempt in 1 2; do
  get -o "$dir/us.osm.pbf.md5" "$url.md5"
  # -C - resumes a partial file left by a failed attempt.
  get -C - -o "$dir/us.osm.pbf" "$url"
  expected="$(cut -d' ' -f1 "$dir/us.osm.pbf.md5")"
  actual="$(md5sum "$dir/us.osm.pbf" | cut -d' ' -f1)"
  if [ "$expected" = "$actual" ]; then
    echo "::notice::whole-US extract: $(stat -c %s "$dir/us.osm.pbf") bytes, md5 ok"
    exit 0
  fi
  # Geofabrik may have replaced the file between the two downloads; start again once.
  echo "us: md5 mismatch (expected $expected, got $actual), attempt $attempt" >&2
  rm -f "$dir/us.osm.pbf"
  sleep 60
done
exit 1
