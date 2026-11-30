package io.github.mcdunkiny.openstatemaps;

import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Parses OpenStreetMap {@code maxspeed} values into km/h. */
public final class MaxSpeed {

  private static final double KMH_PER_MPH = 1.609344;
  private static final double KMH_PER_KNOT = 1.852;
  private static final Pattern VALUE =
    Pattern.compile("^\\s*(\\d+(?:\\.\\d+)?)\\s*(km/h|kmh|kph|mph|knots|kn)?\\s*$");

  private MaxSpeed() {}

  /**
   * Returns the speed in km/h, or {@code null} when the value isn't a single number with an optional
   * unit (for example {@code none}, {@code signals}, {@code walk}, {@code US:urban}, or {@code 50;30}).
   *
   * <p>Whole numbers come back as {@link Integer}, anything else as a {@link Double} rounded to one
   * decimal place (35 mph is 56.3 km/h).
   */
  public static Number parseKmh(Object tag) {
    if (tag == null) {
      return null;
    }
    Matcher m = VALUE.matcher(tag.toString().toLowerCase(Locale.ROOT));
    if (!m.matches()) {
      return null;
    }
    double value = Double.parseDouble(m.group(1));
    String unit = m.group(2);
    if ("mph".equals(unit)) {
      value *= KMH_PER_MPH;
    } else if ("knots".equals(unit) || "kn".equals(unit)) {
      value *= KMH_PER_KNOT;
    }
    if (value <= 0 || value > 400) {
      return null;
    }
    double rounded = Math.round(value * 10) / 10.0;
    if (rounded == Math.rint(rounded)) {
      return (int) rounded;
    }
    return rounded;
  }
}
