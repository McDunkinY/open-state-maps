package io.github.mcdunkiny.weeklyatlas;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.SerializationFeature;
import com.onthegomap.planetiler.VectorTile;
import com.onthegomap.planetiler.archive.Tile;
import com.onthegomap.planetiler.config.Arguments;
import com.onthegomap.planetiler.geo.TileCoord;
import com.onthegomap.planetiler.pmtiles.ReadablePmtiles;
import com.onthegomap.planetiler.util.Gzip;
import java.io.IOException;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;

/**
 * Checks that neighbouring states agree on their shared border tiles.
 *
 * <p>Each state is built from its own extract merged with its neighbours', so a street-zoom tile
 * that is in two neighbouring files should show the same roads, buildings, addresses, points of
 * interest and extra-layer features in both. For every pair of neighbours (from
 * {@code catalog.json}) that both have a file in {@code --dir}, this compares every tile from zoom
 * {@link #MIN_ZOOM} up that is in both files, layer by layer.
 *
 * <p>Only the {@link #STREET_LAYERS} must match. The other layers can differ a little for reasons
 * that have nothing to do with a missing neighbour: a highway's list of routes comes from route
 * relations that run through other states, lake labels and ocean polygons come from files cut to
 * each state's bounds, and a polygon can start at a different vertex. Those differences are
 * counted in the report but don't raise a warning.
 *
 * <p>Prints a GitHub Actions warning for each pair whose street layers disagree and writes a JSON
 * report. It reports rather than fails: the files are still worth publishing.
 */
public class Borders {

  static final int MIN_ZOOM = 12;
  static final int MAX_EXAMPLES = 5;

  /** Layers made one feature per OpenStreetMap element, which neighbours must agree on exactly. */
  static final Set<String> STREET_LAYERS;

  static {
    Set<String> layers = new TreeSet<>(Set.of("building", "housenumber", "poi", "transportation", "aeroway",
      "aerodrome_label", "mountain_peak"));
    layers.addAll(ExtraLayers.LAYERS);
    STREET_LAYERS = Collections.unmodifiableSet(layers);
  }

  /**
   * One pair of neighbours. {@code layerTiles} counts, per layer, the shared tiles where that layer
   * differs; {@code streetExamples} names a few {@code z/x/y} tiles whose street layers differ.
   */
  public record Pair(
    String a,
    String b,
    long shared,
    long identical,
    long streetDiffering,
    Map<String, Long> layerTiles,
    List<String> streetExamples
  ) {

    public boolean streetsMatch() {
      return streetDiffering == 0;
    }
  }

  public static void run(Arguments args) throws IOException {
    Path catalog = args.inputFile("catalog", "states/catalog.json");
    Path dir = args.inputFile("dir", "directory holding <id>.pmtiles files");
    List<String> ids = args.getList("ids", "state ids to compare (those without a file are skipped)", List.of());
    Path report = args.file("report", "where to write the JSON report", null);

    Set<String> present = new HashSet<>();
    for (String id : ids) {
      if (Files.isRegularFile(dir.resolve(id + ".pmtiles"))) {
        present.add(id);
      }
    }
    List<Pair> pairs = new ArrayList<>();
    Set<String> done = new HashSet<>();
    for (JsonNode state : new ObjectMapper().readTree(catalog.toFile()).get("states")) {
      String a = state.get("id").asText();
      if (!present.contains(a)) {
        continue;
      }
      for (JsonNode n : state.get("neighbours")) {
        String b = n.asText();
        if (present.contains(b) && done.add(a.compareTo(b) < 0 ? a + "/" + b : b + "/" + a)) {
          Pair pair = compare(a, dir.resolve(a + ".pmtiles"), b, dir.resolve(b + ".pmtiles"));
          pairs.add(pair);
          System.out.println(describe(pair));
        }
      }
    }
    if (report != null) {
      Files.writeString(report, new ObjectMapper().enable(SerializationFeature.INDENT_OUTPUT).writeValueAsString(pairs));
    }
  }

  /** One line per pair; a line that needs attention starts with {@code ::warning::}. */
  static String describe(Pair p) {
    String names = p.a() + " / " + p.b();
    if (p.shared() == 0) {
      return String.format("::warning::%s are neighbours but share no tiles at zoom %d-14", names, MIN_ZOOM);
    }
    if (!p.streetsMatch()) {
      return String.format("::warning::%s: roads, buildings or other street layers differ in %,d of %,d shared "
        + "border tiles, e.g. %s (tiles per layer: %s)", names, p.streetDiffering(), p.shared(),
        String.join(", ", p.streetExamples()), p.layerTiles());
    }
    if (p.identical() == p.shared()) {
      return String.format("%s: %,d shared border tiles, all identical", names, p.shared());
    }
    return String.format("%s: %,d shared border tiles, street layers identical; labels or shapes differ in %,d "
      + "(tiles per layer: %s)", names, p.shared(), p.shared() - p.identical(), p.layerTiles());
  }

  /** Compares every tile at zoom {@link #MIN_ZOOM} and above that is in both files. */
  public static Pair compare(String a, Path fileA, String b, Path fileB) throws IOException {
    long shared = 0;
    long identical = 0;
    long streetDiffering = 0;
    Map<String, Long> layerTiles = new TreeMap<>();
    List<String> examples = new ArrayList<>();
    try (var archiveA = open(fileA); var archiveB = open(fileB); var tiles = archiveA.getAllTiles()) {
      while (tiles.hasNext()) {
        Tile tile = tiles.next();
        TileCoord coord = tile.coord();
        if (coord.z() < MIN_ZOOM) {
          continue;
        }
        byte[] other = archiveB.getTile(coord);
        if (other == null) {
          continue;
        }
        shared++;
        if (Arrays.equals(tile.bytes(), other)) {
          identical++;
          continue;
        }
        var contentA = content(tile.bytes());
        var contentB = content(other);
        Set<String> layers = new TreeSet<>(contentA.keySet());
        layers.addAll(contentB.keySet());
        boolean same = true;
        boolean street = false;
        for (String layer : layers) {
          if (!Objects.equals(contentA.get(layer), contentB.get(layer))) {
            same = false;
            street |= STREET_LAYERS.contains(layer);
            layerTiles.merge(layer, 1L, Long::sum);
          }
        }
        if (same) {
          identical++;
        }
        if (street) {
          streetDiffering++;
          if (examples.size() < MAX_EXAMPLES) {
            examples.add(coord.z() + "/" + coord.x() + "/" + coord.y());
          }
        }
      }
    }
    return new Pair(a, b, shared, identical, streetDiffering, layerTiles, examples);
  }

  /**
   * What a tile shows, ignoring feature ids and order: per layer, the sorted features' tags and
   * geometry. Ids are left out because features from the water polygon and Natural Earth files are
   * numbered in the order they're read, which depends on the state's bounds.
   */
  static Map<String, List<String>> content(byte[] gzipped) throws IOException {
    Map<String, List<String>> layers = new TreeMap<>();
    for (VectorTile.Feature f : VectorTile.decode(Gzip.gunzip(gzipped))) {
      layers.computeIfAbsent(f.layer(), k -> new ArrayList<>())
        .add(new TreeMap<>(f.tags()) + " " + f.geometry().geomType() + " " + Arrays.toString(f.geometry().commands()));
    }
    layers.values().forEach(Collections::sort);
    return layers;
  }

  static ReadablePmtiles open(Path path) throws IOException {
    return new ReadablePmtiles(FileChannel.open(path, StandardOpenOption.READ));
  }
}
