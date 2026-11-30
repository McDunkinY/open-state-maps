`sample.osm` is a made-up block near downtown Seattle with one of everything the extra layers pick up.
It's the readable source for `sample.osm.pbf`, which the tests build. After editing it, regenerate with:

    osmium cat -O sample.osm -o sample.osm.pbf --output-header="osmosis_replication_timestamp=2026-11-29T00:00:00Z"

`sample.poly` is a small outline around the block that leaves out Far West Street, for the border test.
