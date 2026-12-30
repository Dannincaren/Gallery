#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="${GALLERY_OUTPUT_DIR:-$PWD/dist}"
for arch in arm64 x86_64; do
    GALLERY_ARCH="$arch" GALLERY_OUTPUT_DIR="$out/$arch" bash Scripts/build.sh release
    mv -f "$out/$arch/Gallery-macOS-$arch.zip" "$out/Gallery-macOS-$arch.zip"
done
cd "$out"
shasum -a 256 Gallery-macOS-arm64.zip Gallery-macOS-x86_64.zip > SHA256SUMS.txt
shasum -a 256 -c SHA256SUMS.txt
