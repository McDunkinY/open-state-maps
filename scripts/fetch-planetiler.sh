#!/usr/bin/env bash
# Downloads the pinned Planetiler release jar to build/planetiler.jar and checks its checksum.
set -euo pipefail

PLANETILER_VERSION="0.10.2"
PLANETILER_SHA256="f310bd0413e2e4512b27f4046d418664e8e1d3bf31603c2a70e23de06c167e4d"

root="$(cd "$(dirname "$0")/.." && pwd)"
jar="$root/build/planetiler.jar"
mkdir -p "$root/build"

if [ -f "$jar" ] && echo "$PLANETILER_SHA256  $jar" | sha256sum --check --status; then
  echo "planetiler $PLANETILER_VERSION already present"
  exit 0
fi

curl --fail --location --retry 4 --silent --show-error \
  -o "$jar.part" \
  "https://github.com/onthegomap/planetiler/releases/download/v${PLANETILER_VERSION}/planetiler.jar"
echo "$PLANETILER_SHA256  $jar.part" | sha256sum --check
mv "$jar.part" "$jar"
echo "planetiler $PLANETILER_VERSION downloaded"
