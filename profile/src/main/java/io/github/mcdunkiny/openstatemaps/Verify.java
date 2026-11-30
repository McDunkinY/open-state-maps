package io.github.mcdunkiny.openstatemaps;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.SerializationFeature;
import com.onthegomap.planetiler.VectorTile;
import com.onthegomap.planetiler.archive.Tile;
import com.onthegomap.planetiler.config.Arguments;
import com.onthegomap.planetiler.geo.TileCoord;
import com.onthegomap.planetiler.pmtiles.Pmtiles;
import com.onthegomap.planetiler.pmtiles.ReadablePmtiles;
import com.onthegomap.planetiler.util.Gzip;
import java.io.IOException;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;

/**
 * Checks a built state file before it's published. Returns 0 when every check passes.
 *
 * <ul>
 *   <li>The file opens, is gzip-compressed MVT, zoom 0 to 14, and every tile decodes.</li>
 *   <li>Every OpenMapTiles layer and every extra layer appears somewhere in the file.</li>
 *   <li>The zoom 14 tile at {@code --check_point} has roads and buildings, and it or one of its 8
 *       neighbours has a {@code road_feature}.</li>
 *   <li>When {@code --previous_bytes} is given, the size is within 30% of it.</li>
 * </ul>
 */
public class Verify {

  public static final List<String> OPENMAPTILES_LAYERS = List.of(
    "aerodrome_label", "aeroway", "boundary", "building", "housenumber", "landcover", "landuse",
    "mountain_peak", "park", "place", "poi", "transportation", "transportation_name", "water",
    "water_name", "waterway");

  static final double MAX_SIZE_CHANGE = 0.30;

  public static int run(Arguments args) throws IOException {
    Path file = args.inputFile("file", "pmtiles file to check");
    String checkPoint = args.getString("check_point", "lon,lat of a city centre to spot-check", "");
    long previousBytes = args.getLong("previous_bytes", "size of last week's file, 0 to skip", 0);
    Path report = args.file("report", "where to write the JSON report", null);
    var result = verify(file, checkPoint, previousBytes);
    var mapper = new ObjectMapper().enable(SerializationFeature.INDENT_OUTPUT);
    String json = mapper.writeValueAsString(result);
    System.out.println(json);
    if (report != null) {
      Files.writeString(report, json);
    }
    return result.failures().isEmpty() ? 0 : 1;
  }

  public record Result(
    long bytes,
    long tiles,
    int minzoom,
    int maxzoom,
    String schemaVersion,
    int extrasVersion,
    Map<String, Long> layerTiles,
    List<String> failures
  ) {}

  public static Result verify(Path file, String checkPoint, long previousBytes) throws IOException {
    List<String> failures = new ArrayList<>();
    long bytes = Files.size(file);
    Map<String, Long> layerTiles = new TreeMap<>();
    long tiles = 0;
    int minzoom;
    int maxzoom;
    String version;
    try (var channel = FileChannel.open(file, StandardOpenOption.READ);
      var archive = new ReadablePmtiles(channel)) {
      Pmtiles.Header header = archive.getHeader();
      minzoom = header.minZoom();
      maxzoom = header.maxZoom();
      version = archive.metadata().version();
      if (header.tileType() != Pmtiles.TileType.MVT) {
        failures.add("tile type is " + header.tileType() + ", expected MVT");
      }
      if (header.tileCompression() != Pmtiles.Compression.GZIP) {
        failures.add("tile compression is " + header.tileCompression() + ", expected gzip");
      }
      if (minzoom != 0 || maxzoom != 14) {
        failures.add("zoom range is " + minzoom + "-" + maxzoom + ", expected 0-14");
      }

      try (var iterator = archive.getAllTiles()) {
        while (iterator.hasNext()) {
          Tile tile = iterator.next();
          tiles++;
          try {
            for (String layer : layers(tile.bytes())) {
              layerTiles.merge(layer, 1L, Long::sum);
            }
          } catch (Exception e) {
            if (failures.size() < 20) {
              failures.add("tile " + tile.coord() + " does not decode: " + e);
            }
          }
        }
      }
      if (tiles == 0) {
        failures.add("file has no tiles");
      }

      List<String> expected = new ArrayList<>(OPENMAPTILES_LAYERS);
      expected.addAll(new TreeSet<>(ExtraLayers.LAYERS));
      for (String layer : expected) {
        if (!layerTiles.containsKey(layer)) {
          failures.add("layer " + layer + " is missing");
        }
      }

      if (checkPoint != null && !checkPoint.isBlank()) {
        String[] parts = checkPoint.split(",");
        double lon = Double.parseDouble(parts[0].trim());
        double lat = Double.parseDouble(parts[1].trim());
        failures.addAll(checkPlace(archive, lon, lat));
      }
    } catch (IOException | RuntimeException e) {
      failures.add("file does not open: " + e);
      return new Result(bytes, tiles, -1, -1, null, ExtraLayers.VERSION, layerTiles, failures);
    }

    if (previousBytes > 0) {
      double change = Math.abs(bytes - previousBytes) / (double) previousBytes;
      if (change > MAX_SIZE_CHANGE) {
        failures.add(String.format("size changed %.0f%% from last week (%d -> %d bytes), limit is %.0f%%",
          change * 100, previousBytes, bytes, MAX_SIZE_CHANGE * 100));
      }
    }
    return new Result(bytes, tiles, minzoom, maxzoom, version, ExtraLayers.VERSION, layerTiles, failures);
  }

  static List<String> checkPlace(ReadablePmtiles archive, double lon, double lat) throws IOException {
    List<String> failures = new ArrayList<>();
    TileCoord center = TileCoord.aroundLngLat(lon, lat, 14);
    Set<String> centerLayers = layers(archive.getTile(center));
    String where = "check point " + lon + "," + lat + " (tile " + center + ")";
    if (!centerLayers.contains("transportation")) {
      failures.add(where + " has no roads");
    }
    if (!centerLayers.contains("building")) {
      failures.add(where + " has no buildings");
    }
    boolean roadFeature = false;
    for (int dx = -1; dx <= 1 && !roadFeature; dx++) {
      for (int dy = -1; dy <= 1 && !roadFeature; dy++) {
        roadFeature = layers(archive.getTile(center.x() + dx, center.y() + dy, 14)).contains(ExtraLayers.ROAD_FEATURE);
      }
    }
    if (!roadFeature) {
      failures.add(where + " has no road_feature in it or its neighbours");
    }
    return failures;
  }

  static Set<String> layers(byte[] gzipped) throws IOException {
    Set<String> result = new TreeSet<>();
    if (gzipped == null) {
      return result;
    }
    for (VectorTile.Feature feature : VectorTile.decode(Gzip.gunzip(gzipped))) {
      result.add(feature.layer());
    }
    return result;
  }

  /** Decodes a tile into layer name to features, for tests. */
  static Map<String, List<VectorTile.Feature>> decode(byte[] gzipped) throws IOException {
    Map<String, List<VectorTile.Feature>> result = new LinkedHashMap<>();
    if (gzipped != null) {
      for (VectorTile.Feature feature : VectorTile.decode(Gzip.gunzip(gzipped))) {
        result.computeIfAbsent(feature.layer(), k -> new ArrayList<>()).add(feature);
      }
    }
    return result;
  }
}
