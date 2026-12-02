#!/usr/bin/env bash
# Brings a stored state extract up to date with a change file from OpenStreetMap's replication feed,
# then trims it back to the state's outline.
#   update-extract.sh <stored.osm.pbf> <outline.poly> <changes.osc.gz> <timestamp> <out.osm.pbf>
# The change file covers the whole planet, so applying it also pulls in new objects from everywhere;
# cutting again with the outline (complete ways, as when the extract was first made) drops them.
# <timestamp> is the time the change file runs to; it's written into the output's header, where
# the build reads the data date from.
set -euo pipefail
stored="$1"; poly="$2"; changes="$3"; timestamp="$4"; out="$5"
tmp="$out.applied.osm.pbf"
osmium apply-changes --overwrite -o "$tmp" "$stored" "$changes"
osmium extract --overwrite --strategy=complete_ways --polygon="$poly" \
  --output-header="osmosis_replication_timestamp=$timestamp" -o "$out" "$tmp"
rm -f "$tmp"
echo "$(basename "$out"): $(stat -c %s "$stored") -> $(stat -c %s "$out") bytes, data to $timestamp"
