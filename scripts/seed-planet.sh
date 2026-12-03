#!/usr/bin/env bash
# First half of seeding many states at once: streams the OpenStreetMap planet file from AWS Open Data
# through osmium and keeps only the states in each group.
#   seed-planet.sh <work dir> <group file> [<group file> ...]
# Each group file (<n>.ids) holds state ids separated by spaces. For each it writes
# <work>/group-<n>/ with group.osm.pbf, each state's Geofabrik .poly outline, ids and timestamp, for
# seed-cut.sh to cut into states in its own job.
#
# Geofabrik refuses GitHub's runners after a few downloads and slowed a whole-US download to a crawl,
# so only the small outline files come from Geofabrik. The planet copy on AWS Open Data is meant for
# bulk downloads. It is made weekly; the next build brings the stored extracts up to date from the
# replication feed as usual. The planet (about 100 GB) is too big for the runner's disk, so it is
# never stored: one pass with the simple strategy and one small extract per group keeps memory low.
# Needs python3 with routing/requirements.txt (to merge each group's outlines).
set -euo pipefail
work="$1"; shift
mkdir -p "$work"
work="$(realpath "$work")"
here="$(dirname "$0")"
base="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["geofabrik_base"])' "$here/../states/catalog.json")"
ua="weekly-atlas weekly build (+https://github.com/${GITHUB_REPOSITORY:-McDunkinY/weekly-atlas})"
get() {
  curl --fail --location --retry 10 --retry-delay 60 --retry-all-errors --connect-timeout 60 --silent --show-error -A "$ua" "$@"
}

# The newest weekly planet file (planet/pbf/<year>/planet-<yymmdd>.osm.pbf).
bucket="https://osm-planet-us-west-2.s3.amazonaws.com"
key="$(for year in $(date -u +%Y) $(( $(date -u +%Y) - 1 )); do
  curl --fail --silent --show-error --retry 5 "$bucket/?list-type=2&prefix=planet/pbf/$year/"
done | python3 -c '
import re, sys
keys = sorted(k for k in re.findall(r"<Key>([^<]+)</Key>", sys.stdin.read()) if k.endswith(".osm.pbf"))
print(keys[-1] if keys else "")')"
[ -n "$key" ] || { echo "::error::no planet file found on AWS Open Data"; exit 1; }
expected="$(curl --fail --silent --show-error --retry 5 "$bucket/$key.md5" | cut -d' ' -f1)"
# Planet files are named for the day their data runs to (planet-261123 -> 2026-11-23T00:00:00Z).
d="$(basename "$key" .osm.pbf)"; d="${d#planet-}"
ts="20${d:0:2}-${d:2:2}-${d:4:2}T00:00:00Z"
echo "Seeding from $bucket/$key (data to $ts)"

config="$work/extracts.json"
groups=()
for gf in "$@"; do
  n="$(basename "$gf" .ids)"
  g="$work/group-$n"
  mkdir -p "$g"
  cp "$gf" "$g/ids"
  echo "$ts" > "$g/timestamp"
  # One .poly with every state of the group, each outline as its own section.
  { echo "group-$n"
    for id in $(cat "$gf"); do
      get -o "$g/$id.poly" "$base$id.poly"
      sleep 1
      sed -e '1d' -e '$d' "$g/$id.poly" # drop the name line and the final END; osmium ignores section names
    done
    echo "END"; } > "$work/group-$n.sections.poly"
  # Neighbouring outlines overlap along their shared border, and osmium counts a point covered by two
  # sections as outside (even-odd), which would drop every node near a border between two states of
  # the same group. So merge the sections into one outline first, widened by 1 km to be safe.
  python3 "$here/buffer-poly.py" "$work/group-$n.sections.poly" 1 "$work/group-$n.poly"
  groups+=("$n")
  echo "group $n: $(cat "$gf")"
done
python3 - "$work" "$ts" "${groups[@]}" > "$config" <<'PY'
import json, sys
work, ts, groups = sys.argv[1], sys.argv[2], sys.argv[3:]
print(json.dumps({
    "directory": work,
    "extracts": [{
        "output": f"group-{n}/group.osm.pbf",
        "polygon": {"file_name": f"{work}/group-{n}.poly", "file_type": "poly"},
        "output_header": {"osmosis_replication_timestamp": ts},
    } for n in groups],
}))
PY
free -g; df -h "$work"

start=$(date +%s)
for attempt in 1 2 3; do
  if curl --fail --location --silent --show-error --retry 5 --connect-timeout 60 --speed-time 300 --speed-limit 1000000 "$bucket/$key" |
      tee >(md5sum | cut -d' ' -f1 > "$work/planet.md5") |
      osmium extract --overwrite --strategy=simple --config="$config" -F pbf -; then
    sleep 5 # let md5sum finish
    [ "$(cat "$work/planet.md5")" = "$expected" ] && break
    echo "::warning::planet md5 mismatch (attempt $attempt)"
  else
    echo "::warning::planet stream failed (attempt $attempt)"
  fi
  [ "$attempt" -lt 3 ] || { echo "::error::could not stream the planet file"; exit 1; }
  sleep 60
done
echo "Planet streamed in $(( ($(date +%s) - start) / 60 )) minutes"
for n in "${groups[@]}"; do
  echo "group $n: $(stat -c %s "$work/group-$n/group.osm.pbf") bytes"
done
free -g; df -h "$work"
