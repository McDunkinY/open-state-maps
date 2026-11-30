package io.github.mcdunkiny.openstatemaps;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import com.onthegomap.planetiler.config.Arguments;
import com.onthegomap.planetiler.reader.osm.PolyFileReader;
import java.io.IOException;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import org.locationtech.jts.geom.Coordinate;
import org.locationtech.jts.geom.Envelope;
import org.locationtech.jts.geom.Geometry;
import org.locationtech.jts.geom.Polygon;
import org.locationtech.jts.simplify.TopologyPreservingSimplifier;

/**
 * Writes states.geojson: one simplified outline per state, from the Geofabrik .poly file the state
 * was cut with. Each feature has {@code id}, {@code name}, {@code iso} and a {@code bbox}.
 */
public class Outlines {

  /** About 200 m, small next to the margin Geofabrik leaves around each state. */
  static final double TOLERANCE_DEGREES = 0.002;

  public static void run(Arguments args) throws IOException {
    Path catalog = args.inputFile("catalog", "states/catalog.json");
    List<String> ids = args.getList("ids", "state ids to include", List.of());
    Path polyDir = args.inputFile("poly_dir", "directory with <id>.poly files");
    Path output = args.file("output", "states.geojson to write");
    Files.writeString(output, toGeoJson(catalog, ids, polyDir));
  }

  static String toGeoJson(Path catalog, List<String> ids, Path polyDir) throws IOException {
    var mapper = new ObjectMapper();
    JsonNode states = mapper.readTree(catalog.toFile()).get("states");
    ObjectNode root = mapper.createObjectNode();
    root.put("type", "FeatureCollection");
    ArrayNode features = root.putArray("features");
    for (String id : ids) {
      JsonNode state = find(states, id);
      Geometry outline = PolyFileReader.parsePolyFile(polyDir.resolve(id + ".poly"));
      Geometry simple = TopologyPreservingSimplifier.simplify(outline, TOLERANCE_DEGREES);
      ObjectNode feature = features.addObject();
      feature.put("type", "Feature");
      feature.put("id", id);
      ObjectNode props = feature.putObject("properties");
      props.put("id", id);
      props.put("name", state.get("name").asText());
      props.put("iso", state.get("iso").asText());
      ArrayNode bbox = feature.putArray("bbox");
      for (double v : bounds(outline)) {
        bbox.add(v);
      }
      feature.set("geometry", geometry(mapper, simple));
    }
    return mapper.writeValueAsString(root);
  }

  /** [west, south, east, north] rounded outwards to 2 decimal places. */
  static double[] bounds(Geometry geometry) {
    Envelope e = geometry.getEnvelopeInternal();
    return new double[]{
      round(e.getMinX(), RoundingMode.FLOOR), round(e.getMinY(), RoundingMode.FLOOR),
      round(e.getMaxX(), RoundingMode.CEILING), round(e.getMaxY(), RoundingMode.CEILING)
    };
  }

  private static double round(double value, RoundingMode mode) {
    return BigDecimal.valueOf(value).setScale(2, mode).doubleValue();
  }

  private static JsonNode find(JsonNode states, String id) {
    for (JsonNode state : states) {
      if (state.get("id").asText().equals(id)) {
        return state;
      }
    }
    throw new IllegalArgumentException("state not in catalog: " + id);
  }

  private static ObjectNode geometry(ObjectMapper mapper, Geometry geometry) {
    ObjectNode node = mapper.createObjectNode();
    node.put("type", "MultiPolygon");
    ArrayNode polygons = node.putArray("coordinates");
    for (int i = 0; i < geometry.getNumGeometries(); i++) {
      Polygon polygon = (Polygon) geometry.getGeometryN(i);
      ArrayNode rings = polygons.addArray();
      ring(rings.addArray(), polygon.getExteriorRing().getCoordinates());
      for (int h = 0; h < polygon.getNumInteriorRing(); h++) {
        ring(rings.addArray(), polygon.getInteriorRingN(h).getCoordinates());
      }
    }
    return node;
  }

  private static void ring(ArrayNode out, Coordinate[] coordinates) {
    for (Coordinate c : coordinates) {
      ArrayNode point = out.addArray();
      point.add(BigDecimal.valueOf(c.x).setScale(5, RoundingMode.HALF_UP));
      point.add(BigDecimal.valueOf(c.y).setScale(5, RoundingMode.HALF_UP));
    }
  }
}
