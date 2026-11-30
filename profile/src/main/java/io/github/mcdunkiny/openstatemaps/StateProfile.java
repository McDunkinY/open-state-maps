package io.github.mcdunkiny.openstatemaps;

import com.onthegomap.planetiler.Planetiler;
import org.openmaptiles.OpenMapTilesProfile;

/** Planetiler's OpenMapTiles profile, unchanged, plus the extra layers from {@link ExtraLayers}. */
public class StateProfile extends OpenMapTilesProfile {

  private final String name;
  private final String description;

  public StateProfile(Planetiler planetiler) {
    super(planetiler);
    var args = planetiler.arguments();
    this.name = args.getString("tileset_name", "name written to the file's metadata", "Open State Maps");
    this.description = args.getString("tileset_description", "description written to the file's metadata",
      "OpenMapTiles schema plus parking_area, parking_entrance, road_feature and speed_limit layers");
    registerSourceHandler(OSM_SOURCE, new ExtraLayers());
  }

  @Override
  public String name() {
    return name;
  }

  @Override
  public String description() {
    return description;
  }
}
