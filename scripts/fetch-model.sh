#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
curl -fL --retry 3 'https://huggingface.co/VincentGOURBIN/RealESRGAN-CoreML/resolve/main/RealESRGAN-x4v3-denoise.mlpackage.zip' -o "$TMP/model.zip"
echo "a577c31ccc3025d84807f7e124d71656fb2cbbdc57c4c44d3ac2d9980da9c9c4  $TMP/model.zip" | shasum -a 256 -c -
unzip -q "$TMP/model.zip" -d "$TMP"
PKG="$(find "$TMP" -type d -name '*.mlpackage' -print -quit)"
test -n "$PKG"
mkdir -p NeuralAssets
mkdir -p "$TMP/compiled"
xcrun coremlcompiler compile "$PKG" "$TMP/compiled"
COMPILED="$(find "$TMP/compiled" -maxdepth 1 -type d -name '*.mlmodelc' -print -quit)"
test -n "$COMPILED"
rm -rf NeuralAssets/RealESRGAN.mlmodelc
mv "$COMPILED" NeuralAssets/RealESRGAN.mlmodelc
cp THIRD_PARTY_LICENSES.txt NeuralAssets/LICENSE.txt
