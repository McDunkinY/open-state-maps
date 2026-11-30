#!/usr/bin/env bash
# Downloads the non-OSM inputs the OpenMapTiles profile needs into $1 (default data/sources).
# The workflow caches this directory for a month.
set -euo pipefail
dir="${1:-data/sources}"
mkdir -p "$dir"

fetch() {
  local name="$1" url="$2"
  if [ -s "$dir/$name" ]; then
    echo "have $name"
    return
  fi
  echo "downloading $name"
  curl --fail --location --retry 6 --retry-delay 30 --retry-all-errors --connect-timeout 60 --silent --show-error -o "$dir/$name.part" "$url"
  mv "$dir/$name.part" "$dir/$name"
}

fetch water-polygons-split-3857.zip https://osmdata.openstreetmap.de/download/water-polygons-split-3857.zip
fetch natural_earth_vector.sqlite.zip https://dev.maptiler.download/geodata/omt/natural_earth_vector.sqlite.zip
fetch lake_centerline.shp.zip https://dev.maptiler.download/geodata/omt/lake_centerline.shp.zip
ls -la "$dir"
