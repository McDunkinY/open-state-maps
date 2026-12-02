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

# Fetches the extract, resuming after a stalled or dropped connection: a transfer slower than
# 50 kB/s for 2 minutes is dropped and picked up where it stopped, up to 30 times. Progress goes to
# the run's annotations, since a silent multi-hour download is otherwise impossible to diagnose.
fetch_pbf() {
  local start=$SECONDS try size reporter
  # Every 15 minutes, note how far the download has got.
  ( while sleep 900; do
      echo "::notice::whole-US download: $(stat -c %s "$dir/us.osm.pbf" 2>/dev/null || echo 0) bytes after $((SECONDS - start)) s"
    done ) &
  reporter=$!
  trap 'kill $reporter 2>/dev/null || true' RETURN
  for try in $(seq 1 30); do
    if get -C - --speed-limit 50000 --speed-time 120 -o "$dir/us.osm.pbf" "$url"; then
      size="$(stat -c %s "$dir/us.osm.pbf")"
      echo "::notice::whole-US download: $size bytes in $((SECONDS - start)) s ($((size / (SECONDS - start + 1) / 1000000)) MB/s), $try connection(s)"
      return 0
    fi
    size="$(stat -c %s "$dir/us.osm.pbf" 2>/dev/null || echo 0)"
    echo "::warning::whole-US download stalled or dropped after $((SECONDS - start)) s with $size bytes; resuming"
    sleep 30
  done
  return 1
}

for attempt in 1 2; do
  get -o "$dir/us.osm.pbf.md5" "$url.md5"
  fetch_pbf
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
