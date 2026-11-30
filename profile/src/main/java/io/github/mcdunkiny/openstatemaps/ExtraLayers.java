package io.github.mcdunkiny.openstatemaps;

import com.onthegomap.planetiler.FeatureCollector;
import com.onthegomap.planetiler.ForwardingProfile;
import com.onthegomap.planetiler.expression.Expression;
import com.onthegomap.planetiler.reader.SourceFeature;
import java.util.Locale;
import java.util.Set;

/**
 * Adds the layers the OpenMapTiles schema leaves out: {@code parking_area}, {@code parking_entrance},
 * {@code road_feature} and {@code speed_limit}. All of them are written at zoom 14 only.
 *
 * <p>Every attribute is documented in the README. Changing a layer or attribute here is a format
 * change: bump {@link #VERSION} and note it in the README.
 */
public class ExtraLayers implements ForwardingProfile.FeatureProcessor {

  /** Version of the extra layers, published as {@code extras} in index.json. */
  public static final int VERSION = 1;

  public static final int ZOOM = 14;

  public static final String PARKING_AREA = "parking_area";
  public static final String PARKING_ENTRANCE = "parking_entrance";
  public static final String ROAD_FEATURE = "road_feature";
  public static final String SPEED_LIMIT = "speed_limit";

  public static final Set<String> LAYERS = Set.of(PARKING_AREA, PARKING_ENTRANCE, ROAD_FEATURE, SPEED_LIMIT);

  private static final Set<String> DIRECTIONS = Set.of("forward", "backward", "both");

  @Override
  public Expression filter() {
    return Expression.or(
      Expression.matchAny("amenity", "parking", "parking_entrance"),
      Expression.matchAny("highway", "traffic_signals", "stop", "give_way"),
      Expression.matchAny("railway", "level_crossing", "crossing"),
      Expression.and(
        Expression.matchField("highway"),
        Expression.or(
          Expression.matchField("maxspeed"),
          Expression.matchField("maxspeed:forward"),
          Expression.matchField("maxspeed:backward"))));
  }

  @Override
  public void processFeature(SourceFeature feature, FeatureCollector features) {
    if (feature.isPoint()) {
      processPoint(feature, features);
    } else {
      if (feature.hasTag("amenity", "parking") && feature.canBePolygon()) {
        features.polygon(PARKING_AREA)
          .setMinZoom(ZOOM)
          .setAttr("osm_id", feature.id())
          .setAttr("parking", string(feature, "parking"))
          .setAttr("name", string(feature, "name"))
          .setAttr("access", string(feature, "access"))
          .setAttr("fee", string(feature, "fee"))
          .setAttr("capacity", integer(feature, "capacity"))
          .setAttr("levels", integer(feature, "parking:levels", "building:levels"));
      }
      if (feature.hasTag("highway") && feature.canBeLine() && !feature.hasTag("area", "yes")) {
        processRoad(feature, features);
      }
    }
  }

  private static void processPoint(SourceFeature feature, FeatureCollector features) {
    if (feature.hasTag("amenity", "parking_entrance")) {
      features.point(PARKING_ENTRANCE)
        .setMinZoom(ZOOM)
        .setAttr("osm_id", feature.id())
        .setAttr("parking", string(feature, "parking"))
        .setAttr("access", string(feature, "access"))
        .setAttr("level", string(feature, "level"));
    }
    if (feature.hasTag("highway", "traffic_signals")) {
      roadFeature(feature, features, "traffic_signals", "traffic_signals:direction");
    }
    if (feature.hasTag("highway", "stop")) {
      roadFeature(feature, features, "stop", "stop:direction")
        .setAttr("all_way", feature.hasTag("stop", "all"));
    }
    if (feature.hasTag("highway", "give_way")) {
      roadFeature(feature, features, "give_way", "give_way:direction");
    }
    if (feature.hasTag("railway", "level_crossing", "crossing")) {
      roadFeature(feature, features, "rail_crossing", null);
    }
  }

  private static FeatureCollector.Feature roadFeature(SourceFeature feature, FeatureCollector features,
    String clazz, String specificDirectionKey) {
    String direction = direction(feature.getString("direction"));
    if (direction == null && specificDirectionKey != null) {
      direction = direction(feature.getString(specificDirectionKey));
    }
    return features.point(ROAD_FEATURE)
      .setMinZoom(ZOOM)
      .setAttr("osm_id", feature.id())
      .setAttr("class", clazz)
      .setAttr("direction", direction);
  }

  private static void processRoad(SourceFeature feature, FeatureCollector features) {
    String maxspeed = string(feature, "maxspeed");
    features.line(SPEED_LIMIT)
      .setMinZoom(ZOOM)
      .setMinPixelSize(0)
      .setAttr("osm_id", feature.id())
      .setAttr("highway", string(feature, "highway"))
      .setAttr("maxspeed", maxspeed)
      .setAttr("maxspeed_kmh", MaxSpeed.parseKmh(maxspeed))
      .setAttr("maxspeed_forward_kmh", MaxSpeed.parseKmh(feature.getTag("maxspeed:forward")))
      .setAttr("maxspeed_backward_kmh", MaxSpeed.parseKmh(feature.getTag("maxspeed:backward")))
      .setAttr("oneway", oneway(feature));
  }

  /** 1 when traffic may only go in the way's direction, -1 when only against it, otherwise null. */
  static Integer oneway(SourceFeature feature) {
    String tag = feature.getString("oneway");
    if (tag != null) {
      switch (tag.toLowerCase(Locale.ROOT)) {
        case "yes", "true", "1" -> {
          return 1;
        }
        case "-1", "reverse" -> {
          return -1;
        }
        case "no", "false", "0" -> {
          return null;
        }
        default -> {
          // "reversible", "alternating" and anything else: not a fixed one-way.
          return null;
        }
      }
    }
    if (feature.hasTag("junction", "roundabout", "circular") || feature.hasTag("highway", "motorway")) {
      return 1;
    }
    return null;
  }

  private static String direction(String value) {
    if (value == null) {
      return null;
    }
    String lower = value.toLowerCase(Locale.ROOT).trim();
    return DIRECTIONS.contains(lower) ? lower : null;
  }

  private static String string(SourceFeature feature, String key) {
    String value = feature.getString(key);
    return value == null || value.isBlank() ? null : value;
  }

  private static Integer integer(SourceFeature feature, String... keys) {
    for (String key : keys) {
      String value = feature.getString(key);
      if (value != null) {
        try {
          int parsed = Integer.parseInt(value.trim());
          if (parsed >= 0) {
            return parsed;
          }
        } catch (NumberFormatException e) {
          // not a plain whole number, try the next key
        }
      }
    }
    return null;
  }
}
