#!/usr/bin/env bash
# Second half of seeding many states at once: cuts each state of one group made by seed-planet.sh
# with its outline, and stores it in the osm-data release, as the extracts jobs would.
#   seed-cut.sh <group dir>
# Needs GH_TOKEN, GITHUB_REPOSITORY and DATA_RELEASE.
set -euo pipefail
g="$(realpath "$1")"
ts="$(cat "$g/timestamp")"
read -r -a ids < "$g/ids"
# With complete_ways osmium keeps id sets per extract of up to about 2 GB each (node ids run to
# about 13 billion), so cut a few states per pass to stay well inside the runner's 16 GB.
batch="${SEED_BATCH:-3}"
mkdir -p "$g/out"
for ((i = 0; i < ${#ids[@]}; i += batch)); do
  part=("${ids[@]:i:batch}")
  echo "::group::cut ${part[*]}"
  python3 - "$g" "$ts" "${part[@]}" > "$g/extracts.json" <<'PY'
import json, sys
g, ts, ids = sys.argv[1], sys.argv[2], sys.argv[3:]
print(json.dumps({
    "directory": f"{g}/out",
    "extracts": [{
        "output": f"{i}.osm.pbf",
        "polygon": {"file_name": f"{g}/{i}.poly", "file_type": "poly"},
        "output_header": {"osmosis_replication_timestamp": ts},
    } for i in ids],
}))
PY
  osmium extract --overwrite --strategy=complete_ways --config="$g/extracts.json" "$g/group.osm.pbf"
  echo "::endgroup::"
  for id in "${part[@]}"; do
    pbf="$g/out/$id.osm.pbf"
    test -s "$pbf" || { echo "::error::$id: nothing was cut"; exit 1; }
    echo "$id: $(stat -c %s "$pbf") bytes, data to $ts"
    gh release upload "$DATA_RELEASE" --repo "$GITHUB_REPOSITORY" --clobber "$pbf#$id $ts" "$g/$id.poly"
    rm -f "$pbf"
  done
done
