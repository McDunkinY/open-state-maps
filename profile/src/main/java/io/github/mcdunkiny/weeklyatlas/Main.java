package io.github.mcdunkiny.weeklyatlas;

import com.onthegomap.planetiler.Planetiler;
import com.onthegomap.planetiler.config.Arguments;
import java.nio.file.Path;
import java.util.Arrays;
import org.openmaptiles.OpenMapTilesProfile;
import org.openmaptiles.generated.OpenMapTilesSchema;

/**
 * Command line entry point.
 *
 * <pre>
 *   build    --osm_path=merged.osm.pbf --polygon=state.poly --output=state.pmtiles --sources=dir [planetiler options]
 *   verify   see {@link Verify}
 *   outlines see {@link Outlines}
 *   borders  see {@link Borders}
 * </pre>
 */
public class Main {

  public static void main(String[] argv) throws Exception {
    if (argv.length == 0) {
      System.err.println("usage: build|verify|outlines|borders [--options]");
      System.exit(2);
    }
    String command = argv[0];
    Arguments args = Arguments.fromArgs(Arrays.copyOfRange(argv, 1, argv.length));
    switch (command) {
      case "build" -> build(args);
      case "verify" -> System.exit(Verify.run(args));
      case "outlines" -> Outlines.run(args);
      case "borders" -> Borders.run(args);
      default -> {
        System.err.println("unknown command: " + command);
        System.exit(2);
      }
    }
  }

  /**
   * Runs Planetiler with the OpenMapTiles profile and the extra layers. The sources directory must
   * already hold the water polygons, Natural Earth and lake centerline downloads (see
   * scripts/download-sources.sh); nothing is downloaded here.
   */
  static void build(Arguments args) throws Exception {
    Path sources = args.file("sources", "directory holding the water polygon, Natural Earth and lake files",
      Path.of("data", "sources"));
    Planetiler.create(args)
      .setDefaultLanguages(OpenMapTilesSchema.LANGUAGES)
      .setProfile(StateProfile::new)
      .addShapefileSource("EPSG:3857", OpenMapTilesProfile.LAKE_CENTERLINE_SOURCE,
        sources.resolve("lake_centerline.shp.zip"), null)
      .addShapefileSource(OpenMapTilesProfile.WATER_POLYGON_SOURCE,
        sources.resolve("water-polygons-split-3857.zip"), null)
      .addNaturalEarthSource(OpenMapTilesProfile.NATURAL_EARTH_SOURCE,
        sources.resolve("natural_earth_vector.sqlite.zip"), null)
      .addOsmSource(OpenMapTilesProfile.OSM_SOURCE, Path.of("data", "merged.osm.pbf"), null)
      .setOutput(Path.of("data", "output.pmtiles"))
      .run();
  }
}
