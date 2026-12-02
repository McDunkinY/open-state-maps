#!/usr/bin/env bash
# Downloads OpenStreetMap's daily change files (planet.openstreetmap.org replication) covering
# everything since <since>, and merges them into one change file.
#   fetch-changes.sh <since, e.g. 2026-11-29T21:21:19Z> <out.osc.gz>
# Writes <out>.timestamp with the time the changes run to. Fetched once a week for all states: the
# replication feed exists to keep copies like ours up to date.
set -euo pipefail
since="$1"; out="$2"
base="https://planet.openstreetmap.org/replication/day"
ua="weekly-atlas weekly build (+https://github.com/${GITHUB_REPOSITORY:-McDunkinY/weekly-atlas})"
work="$(dirname "$out")/changes-days"
mkdir -p "$work"

get() {
  curl --fail --location --retry 8 --retry-delay 30 --retry-all-errors --connect-timeout 60 \
    --silent --show-error -A "$ua" "$@"
}
# 4567 -> 000/004/567, the replication directory layout
path() { printf '%03d/%03d/%03d' $(($1 / 1000000)) $(($1 / 1000 % 1000)) $(($1 % 1000)); }
# state.txt has lines like "sequenceNumber=4567" and "timestamp=2026-12-01T00\:00\:00Z"
field() { grep "^$1=" | cut -d= -f2 | tr -d '\\\r'; }
epoch() { date -u -d "$1" +%s; }

state="$(get "$base/state.txt")"
last="$(field sequenceNumber <<<"$state")"
until_ts="$(field timestamp <<<"$state")"
since_s="$(epoch "$since")"

# Walk back from the newest day to the first one that ends after <since>. Applying a day the data
# already has is harmless (objects only move to newer versions), so overlap is fine; a gap isn't.
first="$last"
while :; do
  prev_ts="$(get "$base/$(path $((first - 1))).state.txt" | field timestamp)"
  if [ "$(epoch "$prev_ts")" -le "$since_s" ]; then
    break
  fi
  first=$((first - 1))
  if [ $((last - first)) -gt 45 ]; then
    echo "::error::data from $since is more than 45 days old; seed the stored extracts again instead" >&2
    exit 1
  fi
done

files=()
for ((seq = first; seq <= last; seq++)); do
  f="$work/$seq.osc.gz"
  get -o "$f" "$base/$(path "$seq").osc.gz"
  files+=("$f")
done
osmium merge-changes --simplify --overwrite -o "$out" "${files[@]}"
rm -f "${files[@]}"
rmdir "$work"
echo "$until_ts" > "$out.timestamp"
echo "::notice::OpenStreetMap changes: days $first-$last ($since to $until_ts), $(stat -c %s "$out") bytes after merging"
