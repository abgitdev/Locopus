#!/bin/bash
# Rebuild the macOS icon from the master PNG.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$ROOT/app/native/.build"
WORK="$(mktemp -d "$ROOT/app/native/.build/icon.XXXXXX")"
png="$ROOT/app/resources/Locopus-icon-1024.png"
iconset="$WORK/Locopus.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" "$png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$ROOT/app/resources/Locopus.icns"
echo "OK: app/resources/Locopus.icns"
