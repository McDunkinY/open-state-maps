package io.github.mcdunkiny.weeklyatlas;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.onthegomap.planetiler.Planetiler;
import com.onthegomap.planetiler.VectorTile;
import com.onthegomap.planetiler.config.Arguments;
import com.onthegomap.planetiler.geo.TileCoord;
import com.onthegomap.planetiler.pmtiles.ReadablePmtiles;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.stream.Collectors;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.openmaptiles.OpenMapTilesProfile;

/** Builds the sample extract with the real profile and reads the tiles back. */
class SampleExtractTest {

  static final Path SAMPLE = Path.of("src", "test", "resources", "sample.osm.pbf");
  static final Path SAMPLE_POLY = Path.of("src", "test", "resources", "sample.poly");
  static final double LON = -122.3330;
  static final double LAT = 47.6095;

  @TempDir
  static Path tmp;
  static Path output;
  static Map<String, List<VectorTile.Feature>> z14;

  static Path build(String name, String... extraArgs) throws Exception {
    Path out = tmp.resolve(name + ".pmtiles");
    List<Object> args = new ArrayList<>(List.of(
      "tmpdir", tmp.resolve(name + "-tmp").toString(),
      "threads", "2",
      "maxzoom", "14"));
    args.addAll(List.of((Object[]) extraArgs));
    if (!args.contains("polygon")) {
      args.addAll(List.of("bounds", "-122.39,47.598,-122.325,47.618"));
    }
    Planetiler.create(Arguments.of(args.toArray()))
      .setProfile(StateProfile::new)
      .addOsmSource(OpenMapTilesProfile.OSM_SOURCE, SAMPLE)
      .setOutput(out)
      .run();
    return out;
  }

  @BeforeAll
  static void buildSample() throws Exception {
    output = build("sample");
    try (var archive = open(output)) {
      z14 = new java.util.LinkedHashMap<>();
      // the sample spans a few z14 tiles; gather all of them
      try (var it = archive.getAllTiles()) {
        while (it.hasNext()) {
          var tile = it.next();
          if (tile.coord().z() == 14) {
            Verify.decode(tile.bytes()).forEach((layer, features) ->
              z14.computeIfAbsent(layer, k -> new ArrayList<>()).addAll(features));
          }
        }
      }
    }
  }

  static ReadablePmtiles open(Path path) throws Exception {
    return new ReadablePmtiles(FileChannel.open(path, StandardOpenOption.READ));
  }

  static List<VectorTile.Feature> layer(String name) {
    return z14.getOrDefault(name, List.of());
  }

  static VectorTile.Feature byId(String layer, long osmId) {
    return layer(layer).stream()
      .filter(f -> ((Number) f.attrs().get("osm_id")).longValue() == osmId)
      .findFirst()
      .orElseThrow(() -> new AssertionError("no " + layer + " feature for osm_id " + osmId));
  }

  @Test
  void standardLayersStillThere() {
    assertFalse(layer("transportation").isEmpty());
    assertFalse(layer("transportation_name").isEmpty());
    assertFalse(layer("building").isEmpty());
  }

  @Test
  void parkingAreas() {
    var lot = byId("parking_area", 1006);
    assertEquals("surface", lot.attrs().get("parking"));
    assertEquals("Lot A", lot.attrs().get("name"));
    assertEquals("yes", lot.attrs().get("fee"));
    assertEquals("customers", lot.attrs().get("access"));
    assertEquals(50L, ((Number) lot.attrs().get("capacity")).longValue());
    assertEquals(3, lot.geometry().geomType().asByte());

    var garage = byId("parking_area", 2001);
    assertEquals("multi-storey", garage.attrs().get("parking"));
    assertEquals("Garage B", garage.attrs().get("name"));
    assertEquals(4L, ((Number) garage.attrs().get("levels")).longValue());
  }

  @Test
  void parkingEntrance() {
    var entrance = layer("parking_entrance").getFirst();
    assertEquals("underground", entrance.attrs().get("parking"));
    assertEquals("private", entrance.attrs().get("access"));
    assertEquals("-1", entrance.attrs().get("level"));
    assertEquals(1, entrance.geometry().geomType().asByte());
  }

  @Test
  void roadFeatures() {
    Map<String, Long> classes = layer("road_feature").stream()
      .collect(Collectors.groupingBy(f -> (String) f.attrs().get("class"), Collectors.counting()));
    assertEquals(Map.of("traffic_signals", 1L, "stop", 2L, "give_way", 1L, "rail_crossing", 3L), classes);

    var signals = layer("road_feature").stream().filter(f -> "traffic_signals".equals(f.attrs().get("class"))).findFirst().orElseThrow();
    assertEquals("forward", signals.attrs().get("direction"));

    var allWay = layer("road_feature").stream()
      .filter(f -> "stop".equals(f.attrs().get("class")) && Boolean.TRUE.equals(f.attrs().get("all_way")))
      .toList();
    assertEquals(1, allWay.size());
    assertEquals("both", allWay.getFirst().attrs().get("direction"));

    var giveWay = layer("road_feature").stream().filter(f -> "give_way".equals(f.attrs().get("class"))).findFirst().orElseThrow();
    assertEquals("backward", giveWay.attrs().get("direction"));
  }

  @Test
  void speedLimits() {
    var first = byId("speed_limit", 1001);
    assertEquals("primary", first.attrs().get("highway"));
    assertEquals("35 mph", first.attrs().get("maxspeed"));
    assertEquals(56.3, ((Number) first.attrs().get("maxspeed_kmh")).doubleValue(), 1e-6);
    assertEquals(1L, ((Number) first.attrs().get("oneway")).longValue());

    var second = byId("speed_limit", 1002);
    assertEquals(40L, ((Number) second.attrs().get("maxspeed_kmh")).longValue());
    assertNull(second.attrs().get("oneway"));

    var motorway = byId("speed_limit", 1003);
    assertNull(motorway.attrs().get("maxspeed"));
    assertNull(motorway.attrs().get("maxspeed_kmh"));
    assertEquals(96.6, ((Number) motorway.attrs().get("maxspeed_forward_kmh")).doubleValue(), 1e-6);
    assertEquals(50L, ((Number) motorway.attrs().get("maxspeed_backward_kmh")).longValue());
    assertEquals(1L, ((Number) motorway.attrs().get("oneway")).longValue(), "motorways are implied one-way");

    var service = byId("speed_limit", 1004);
    assertEquals("signals", service.attrs().get("maxspeed"));
    assertNull(service.attrs().get("maxspeed_kmh"));

    assertTrue(layer("speed_limit").stream().noneMatch(f -> ((Number) f.attrs().get("osm_id")).longValue() == 1005),
      "roads without maxspeed are left out");
  }

  @Test
  void extraLayersOnlyAtZoom14() throws Exception {
    try (var archive = open(output)) {
      try (var it = archive.getAllTiles()) {
        while (it.hasNext()) {
          var tile = it.next();
          Set<String> layers = Verify.layers(tile.bytes());
          if (tile.coord().z() < 14) {
            for (String extra : ExtraLayers.LAYERS) {
              assertFalse(layers.contains(extra), extra + " at " + tile.coord());
            }
          }
        }
      }
    }
  }

  @Test
  void verifySpotCheckPasses() throws Exception {
    try (var archive = open(output)) {
      // The building and First Avenue's traffic signal are in the tile at this point.
      assertEquals(List.of(), Verify.checkPlace(archive, LON, LAT - 0.001));
    }
  }

  @Test
  void verifySpotCheckFailsWhereThereIsNothing() throws Exception {
    try (var archive = open(output)) {
      assertEquals(3, Verify.checkPlace(archive, -122.0, 47.0).size());
    }
  }

  @Test
  void verifyReportsMissingLayers() throws Exception {
    var result = Verify.verify(output, "", 0);
    assertTrue(result.failures().contains("layer mountain_peak is missing"));
    assertTrue(result.failures().stream().noneMatch(f -> f.contains("road_feature")));
    assertEquals(0, result.minzoom());
    assertEquals(14, result.maxzoom());
    assertNotNull(result.schemaVersion());
  }

  @Test
  void verifyChecksSizeAgainstLastWeek() throws Exception {
    long size = Files.size(output);
    assertTrue(Verify.verify(output, "", (long) (size * 1.2)).failures().stream().noneMatch(f -> f.startsWith("size")));
    assertTrue(Verify.verify(output, "", size * 2).failures().stream().anyMatch(f -> f.startsWith("size")));
  }

  @Test
  void polygonLimitsTilesButBorderTilesKeepEverything() throws Exception {
    Path limited = build("limited", "polygon", SAMPLE_POLY.toString());
    try (var full = open(output); var cut = open(limited)) {
      int kept = 0;
      try (var it = cut.getAllTiles()) {
        while (it.hasNext()) {
          var tile = it.next();
          kept++;
          // every tile that is kept is identical to the same tile built without the outline
          assertEquals(Verify.decode(full.getTile(tile.coord())).keySet(), Verify.decode(tile.bytes()).keySet(),
            "layers in " + tile.coord());
          assertEquals(
            Verify.decode(full.getTile(tile.coord())).values().stream().mapToInt(List::size).sum(),
            Verify.decode(tile.bytes()).values().stream().mapToInt(List::size).sum(),
            "features in " + tile.coord());
        }
      }
      long fullCount = 0;
      try (var it = full.getAllTileCoords()) {
        while (it.hasNext()) {
          it.next();
          fullCount++;
        }
      }
      assertTrue(kept > 0);
      assertTrue(kept < fullCount, "outline should drop tiles that don't touch it (" + kept + " of " + fullCount + ")");
      // Far West Street is in a z14 tile that does not touch the outline
      TileCoord west = TileCoord.aroundLngLat(-122.385, 47.6085, 14);
      assertNotNull(full.getTile(west));
      assertNull(cut.getTile(west));
    }
  }

  @Test
  void bordersMatchWhenBothFilesComeFromTheSameData() throws Exception {
    Path cut = build("borders-cut", "polygon", SAMPLE_POLY.toString());
    Path dir = tmp.resolve("borders");
    Files.createDirectories(dir);
    Files.copy(output, dir.resolve("north.pmtiles"));
    Files.copy(cut, dir.resolve("south.pmtiles"));
    Path catalog = tmp.resolve("borders-catalog.json");
    Files.writeString(catalog, """
      {"states": [
        {"id": "north", "neighbours": ["south"]},
        {"id": "south", "neighbours": ["north"]},
        {"id": "east", "neighbours": ["north"]}
      ]}
      """);
    Path report = tmp.resolve("borders.json");
    Borders.run(Arguments.of("catalog", catalog.toString(), "dir", dir.toString(), "ids", "north,south,east",
      "report", report.toString()));
    var pairs = new com.fasterxml.jackson.databind.ObjectMapper().readTree(report.toFile());
    assertEquals(1, pairs.size(), pairs.toString());
    assertTrue(pairs.get(0).get("shared").asLong() > 0);
    assertEquals(pairs.get(0).get("shared").asLong(), pairs.get(0).get("identical").asLong());
    assertEquals(0, pairs.get(0).get("streetDiffering").asLong());
  }

  @Test
  void bordersReportTilesThatDiffer() throws Exception {
    // The plain OpenMapTiles profile leaves out the extra layers, so its zoom 14 tiles differ in
    // layers that neighbours must agree on.
    Path plain = tmp.resolve("plain.pmtiles");
    Planetiler.create(Arguments.of("tmpdir", tmp.resolve("plain-tmp").toString(), "threads", "2", "maxzoom", "14",
        "bounds", "-122.39,47.598,-122.325,47.618"))
      .setProfile(p -> new OpenMapTilesProfile(p))
      .addOsmSource(OpenMapTilesProfile.OSM_SOURCE, SAMPLE)
      .setOutput(plain)
      .run();
    var pair = Borders.compare("ours", output, "plain", plain);
    assertTrue(pair.shared() > 0);
    assertFalse(pair.streetsMatch());
    assertFalse(pair.streetExamples().isEmpty());
    assertTrue(pair.streetExamples().size() <= Borders.MAX_EXAMPLES);
    assertTrue(pair.layerTiles().containsKey(ExtraLayers.ROAD_FEATURE), pair.layerTiles().toString());
    assertTrue(Borders.describe(pair).startsWith("::warning::"));
  }
}
