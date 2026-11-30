package io.github.mcdunkiny.openstatemaps;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;

import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;
import org.junit.jupiter.params.provider.ValueSource;

class MaxSpeedTest {

  @ParameterizedTest
  @CsvSource({
    "50, 50",
    "50 km/h, 50",
    "50kmh, 50",
    "80 kph, 80",
    "35 mph, 56.3",
    "35mph, 56.3",
    "25 MPH, 40.2",
    "50 mph, 80.5",
    "10 knots, 18.5",
    "12.5, 12.5",
  })
  void parsesNumbers(String tag, double expected) {
    assertEquals(expected, MaxSpeed.parseKmh(tag).doubleValue(), 1e-9);
  }

  @ParameterizedTest
  @ValueSource(strings = {"none", "signals", "walk", "variable", "US:urban", "50;30", "", "0", "-5", "fast"})
  void leavesOutNonNumbers(String tag) {
    assertNull(MaxSpeed.parseKmh(tag));
  }

  @org.junit.jupiter.api.Test
  void wholeNumbersAreIntegers() {
    assertEquals(Integer.valueOf(50), MaxSpeed.parseKmh("50"));
    assertEquals(Double.valueOf(56.3), MaxSpeed.parseKmh("35 mph"));
    assertNull(MaxSpeed.parseKmh(null));
  }
}
