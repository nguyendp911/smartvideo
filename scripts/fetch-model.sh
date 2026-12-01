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

# Pinned SkySegSmall model and weights from its MIT-licensed model card.
SKY_BASE="https://huggingface.co/twistlabs/fotometis-sky/resolve/97dfe50bf3fe4dc02badea287512afaf4ce857c2/SkySegSmall.mlpackage"
SKY="$TMP/SkySegSmall.mlpackage"
mkdir -p "$SKY/Data/com.apple.CoreML/weights"
for f in Manifest.json Data/com.apple.CoreML/model.mlmodel Data/com.apple.CoreML/weights/weight.bin; do
  curl -fL --retry 3 --connect-timeout 20 --max-time 300 "$SKY_BASE/$f" -o "$SKY/$f"
done
printf '%s  %s\n' f12a39fe104d0a5d2285820d322d9697de5a5011ee355132cbc01822e9d1a06f "$SKY/Data/com.apple.CoreML/model.mlmodel" 5df3feebcc15a77480fabb9896b96036e5acc38dc043af414f09dc5b1d296efb "$SKY/Data/com.apple.CoreML/weights/weight.bin" | shasum -a 256 -c -
xcrun coremlcompiler compile "$SKY" "$TMP/compiled"
rm -rf NeuralAssets/SkySegSmall.mlmodelc
mv "$TMP/compiled/SkySegSmall.mlmodelc" NeuralAssets/
# LaMa, pinned to a published SHA-256 from Core ML Zoo's model index.
mkdir -p "$TMP/lama"
curl -fL --retry 3 --connect-timeout 20 --max-time 900 'https://huggingface.co/mlboydaisuke/coreml-zoo/resolve/7f94c79542ae8ecc102c9c05af3bed2c738dfed6/lama/LaMa.mlpackage.zip' -o "$TMP/lama.zip"
echo "b57b8451a1a86c00aea52d75230fb5f49d3076eec67403192758c9d2b59c0e69  $TMP/lama.zip" | shasum -a 256 -c -
unzip -q "$TMP/lama.zip" -d "$TMP/lama"
LAMA="$(find "$TMP/lama" -type d -name '*.mlpackage' -not -path '*/__MACOSX/*' -print -quit)"
test -n "$LAMA"
xcrun coremlcompiler compile "$LAMA" "$TMP/compiled"
rm -rf NeuralAssets/LaMa.mlmodelc
mv "$TMP/compiled/LaMa.mlmodelc" NeuralAssets/
