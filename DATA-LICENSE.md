# Data licence

The MIT licence in [LICENSE](LICENSE) covers this repository's code only.

The map files published in this project's releases (`*.pmtiles`, `index.json`, `states.geojson`) are
made from [OpenStreetMap](https://www.openstreetmap.org/) data and are published under the
[Open Database Licence 1.0 (ODbL)](https://opendatacommons.org/licenses/odbl/1-0/).
See [openstreetmap.org/copyright](https://www.openstreetmap.org/copyright).

The tiles follow the [OpenMapTiles](https://openmaptiles.org/) schema. OpenMapTiles licenses the schema
under [CC-BY 4.0](https://github.com/openmaptiles/openmaptiles/blob/master/LICENSE.md) and asks that maps
made with these tiles credit OpenMapTiles.

Anyone showing a map made from these files must show this credit, with the links:

> [© OpenMapTiles](https://openmaptiles.org/) [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright)

The build also uses:

- [Natural Earth](https://www.naturalearthdata.com/) data, which is in the public domain.
- [OSM water polygons](https://osmdata.openstreetmap.de/data/water-polygons.html) from osmdata.openstreetmap.de, derived from OpenStreetMap data (ODbL).
- OpenMapTiles' lake centerlines, derived from OpenStreetMap data.
- State extracts and `.poly` outlines from [Geofabrik](https://download.geofabrik.de/), derived from OpenStreetMap data.
  `states.geojson` is simplified from those outlines.

Open State Maps is not run or endorsed by the OpenStreetMap Foundation, OpenMapTiles, MapTiler,
Geofabrik or GitHub.
