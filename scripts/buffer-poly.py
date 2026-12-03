#!/usr/bin/env python3
"""Widens a state's .poly outline by a distance, for cutting its routing extract.

  buffer-poly.py <state.poly> <km> <out.poly> [--probes out.json --check-point lon,lat]

The outline is buffered in metres, in an azimuthal equidistant projection centred on the state, so
the distance is close to true everywhere in it. The result is simplified to about 100 m and written
in the same Osmium .poly format. An outline that ends up crossing the 180th meridian (Alaska's
Aleutians) is split there, so each part is a plain longitude/latitude polygon.

--probes writes points 10 km outside the original outline (inside the buffer), nearest the check
point first. The routing check uses them to prove routes cross the state line.
"""
import argparse
import json
import sys

import numpy as np
import shapely
from pyproj import Transformer
from shapely.affinity import translate
from shapely.geometry import MultiPolygon, Point, Polygon, box
from shapely.ops import unary_union

PROBE_KM = 10
PROBE_COUNT = 24


def transform(t, geom):
    return shapely.transform(geom, lambda xy: np.column_stack(t.transform(xy[:, 0], xy[:, 1])))


def to_degrees(t, geom_m, lon0):
    """Projects back to longitude/latitude with longitudes kept continuous around lon0, then splits
    whatever lies past +-180 and moves it to the other side, so no ring jumps across the globe."""
    def ring(coords):
        xy = np.asarray(coords)
        lon, lat = t.transform(xy[:, 0], xy[:, 1])
        lon = np.unwrap(np.asarray(lon), period=360)
        lon += 360 * np.round((lon0 - lon.mean()) / 360)
        return np.column_stack([lon, lat])

    polys = list(geom_m.geoms) if isinstance(geom_m, MultiPolygon) else [geom_m]
    shape = unary_union([Polygon(ring(p.exterior.coords), [ring(r.coords) for r in p.interiors]) for p in polys])
    parts = [shape.intersection(box(-180, -90, 180, 90))]
    if shape.bounds[0] < -180:
        parts.append(translate(shape.intersection(box(-540, -90, -180, 90)), xoff=360))
    if shape.bounds[2] > 180:
        parts.append(translate(shape.intersection(box(180, -90, 540, 90)), xoff=-360))
    out = unary_union([g for g in parts if not g.is_empty])
    # Keep only areas (the intersections can leave stray lines or points on the cut).
    geoms = list(out.geoms) if hasattr(out, "geoms") else [out]
    return MultiPolygon([q for g in geoms if isinstance(g, (Polygon, MultiPolygon))
                         for q in (g.geoms if isinstance(g, MultiPolygon) else [g])])


def read_poly(path):
    """Osmium .poly: a name line, then sections of "lon lat" lines ending in END ("!" marks a hole)."""
    lines = [l.strip() for l in open(path) if l.strip()]
    outers, holes = [], []
    i = 1
    while i < len(lines) and lines[i] != "END":
        hole = lines[i].startswith("!")
        i += 1
        ring = []
        while lines[i] != "END":
            lon, lat = lines[i].split()[:2]
            ring.append((float(lon), float(lat)))
            i += 1
        i += 1
        (holes if hole else outers).append(ring)
    shape = unary_union([Polygon(r) for r in outers])
    for h in holes:
        shape = shape.difference(Polygon(h))
    return shape


def write_poly(shape, name, path):
    polys = list(shape.geoms) if isinstance(shape, MultiPolygon) else [shape]
    out = [name]
    n = 0
    for p in polys:
        for hole, ring in [(False, p.exterior)] + [(True, r) for r in p.interiors]:
            n += 1
            out.append(f"!{n}" if hole else str(n))
            out += [f"   {x:.7f}   {y:.7f}" for x, y in ring.coords]
            out.append("END")
    out.append("END")
    with open(path, "w") as f:
        f.write("\n".join(out) + "\n")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("poly")
    p.add_argument("km", type=float)
    p.add_argument("out")
    p.add_argument("--probes")
    p.add_argument("--check-point")
    args = p.parse_args()

    shape = read_poly(args.poly)
    if shape.is_empty:
        sys.exit(f"{args.poly}: no outline")
    c = shape.centroid
    to_m = Transformer.from_crs("EPSG:4326", f"+proj=aeqd +lat_0={c.y} +lon_0={c.x} +datum=WGS84 +units=m",
                                always_xy=True)
    to_deg = Transformer.from_crs(to_m.target_crs, "EPSG:4326", always_xy=True)
    shape_m = transform(to_m, shape)
    wide_m = shape_m.buffer(args.km * 1000, quad_segs=8).simplify(100)
    write_poly(to_degrees(to_deg, wide_m, c.x), f"{args.poly} + {args.km:g} km", args.out)
    print(f"{args.out}: {shape_m.area / 1e6:,.0f} km² -> {wide_m.area / 1e6:,.0f} km²")

    if args.probes:
        ring = shape_m.buffer(PROBE_KM * 1000, quad_segs=8)
        rings = list(ring.geoms) if isinstance(ring, MultiPolygon) else [ring]
        outline = max(rings, key=lambda g: g.area).exterior
        pts = [outline.interpolate(i / PROBE_COUNT, normalized=True) for i in range(PROBE_COUNT)]
        if args.check_point:
            lon, lat = (float(v) for v in args.check_point.split(","))
            cp = Point(to_m.transform(lon, lat))
            pts.sort(key=cp.distance)
        probes = [[round(v, 5) for v in to_deg.transform(pt.x, pt.y)] for pt in pts]
        with open(args.probes, "w") as f:
            json.dump(probes, f)


if __name__ == "__main__":
    main()
