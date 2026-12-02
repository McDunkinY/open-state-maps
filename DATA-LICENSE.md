# Data licence

The MIT licence in [LICENSE](LICENSE) covers this repository's code only.

The map files published in this project's releases (`*.pmtiles`, `index.json`, `states.geojson`) are
made from [OpenStreetMap](https://www.openstreetmap.org/) data and are published under the
[Open Database Licence 1.0 (ODbL)](https://opendatacommons.org/licenses/odbl/1-0/).
See [openstreetmap.org/copyright](https://www.openstreetmap.org/copyright).

The tiles follow the [OpenMapTiles](https://openmaptiles.org/) schema. OpenMapTiles licenses the schema
under [CC-BY 4.0](https://github.com/openmaptiles/openmaptiles/blob/master/LICENSE.md) and asks that maps
made with these tiles credit OpenMapTiles.

The ODbL is a share-alike licence. You may use, share and adapt the data, including commercially,
but if you publicly share an adapted database made from it, that database must also be under the
ODbL. Maps and other "produced works" made from the data may be under any terms, but must carry the
credit below.

Anyone showing a map made from these files must show this credit, with the links:

> [© OpenMapTiles](https://openmaptiles.org/) [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright)

The build also uses:

- [Natural Earth](https://www.naturalearthdata.com/) data, which is in the public domain.
- [OSM water polygons](https://osmdata.openstreetmap.de/data/water-polygons.html) from osmdata.openstreetmap.de, derived from OpenStreetMap data (ODbL).
- OpenMapTiles' lake centerlines, derived from OpenStreetMap data.
- State extracts and `.poly` outlines from [Geofabrik](https://download.geofabrik.de/), derived from OpenStreetMap data, kept up to date with
  OpenStreetMap's own [replication feed](https://planet.openstreetmap.org/replication/).
  `states.geojson` is simplified from those outlines.

OpenStreetMap is a trademark of the OpenStreetMap Foundation. This project is not endorsed by or
affiliated with the OpenStreetMap Foundation, OpenMapTiles, MapTiler, Geofabrik or GitHub.

The data is provided "as is", without warranty of any kind, and must not be relied on for
navigation safety.
