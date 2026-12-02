#!/usr/bin/env bash
# Downloads Geofabrik's .poly outline for each state id into $1, skipping ones already there.
# Outlines rarely change, so the workflow caches this directory for a month. Requests are spaced
# out to go easy on Geofabrik.
#   fetch-polys.sh data/polys washington idaho oregon
set -euo pipefail
dir="$1"; shift
base="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["geofabrik_base"])' "$(dirname "$0")/../states/catalog.json")"
ua="weekly-atlas weekly build (+https://github.com/${GITHUB_REPOSITORY:-McDunkinY/weekly-atlas})"
mkdir -p "$dir"
for id in "$@"; do
  if [ -s "$dir/$id.poly" ]; then
    continue
  fi
  curl --fail --location --retry 10 --retry-delay 60 --retry-all-errors --connect-timeout 60 \
    --silent --show-error -A "$ua" -o "$dir/$id.poly.part" "$base$id.poly"
  mv "$dir/$id.poly.part" "$dir/$id.poly"
  echo "fetched $id.poly"
  sleep 2
done
