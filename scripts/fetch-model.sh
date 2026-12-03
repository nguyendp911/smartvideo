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

# Pinned MIT-licensed BiSeNet conversion; verify each compiled asset by Git blob hash.
FACE_REF="dcc97f1082533c1469cbe98b40f9394461cd5293"
FACE_BASE="https://raw.githubusercontent.com/john-rocky/CoreML-Face-Parsing/$FACE_REF/Face-Segmentation-CoreML/faceParsing.mlmodelc"
FACE="NeuralAssets/FaceParsing.mlmodelc"
rm -rf "$FACE"
mkdir -p "$FACE"
while read -r sha file; do
  mkdir -p "$FACE/$(dirname "$file")"
  curl -fL --retry 3 --max-time 300 "$FACE_BASE/$file" -o "$FACE/$file"
  test "$(git hash-object "$FACE/$file")" = "$sha"
done <<'FACE_FILES'
b3b3452307a2b262f8cd5f5c71a5b3e19ce23ebc analytics/coremldata.bin
00ad491b7fe2eabf1e5e52d5b120eec8e4977354 coremldata.bin
9a129ee365b2c821d5126cf5fd548d6d09447232 metadata.json
d42f56563fa9d4ef3bc46eed5b8d710a3ea25c93 model.espresso.net
22c899d49a837053f8ae2557da3a2ebe1c64e50a model.espresso.shape
f8ed756e7942f4b3dddffb392314227a84b1e565 model.espresso.weights
480c3e7aeb3c4de56b468b02ca0b97fbf1b4a498 model/coremldata.bin
43f65327944a434d36d3e342c2b1a9aebfd18d49 neural_network_optionals/coremldata.bin
FACE_FILES

# MediaPipe multiclass skin model, Apache-2.0 Core ML conversion. SHA-256 pins the exact archive.
mkdir -p "$TMP/body"
curl -fL --retry 3 --max-time 300 'https://huggingface.co/massimoYao/supershot-beauty-coreml/resolve/main/BeautyModels.mlpackage.zip' -o "$TMP/body.zip"
echo "8bf15090f38ffab66f18d249789acf59d458de154d802bb2ae3ec004558a4c62  $TMP/body.zip" | shasum -a 256 -c -
unzip -q "$TMP/body.zip" -d "$TMP/body"
find "$TMP/body" -name '*.mlpackage' -print
BODY="$(find "$TMP/body" -type d \( -iname '*selfie*.mlpackage' -o -iname '*segment*.mlpackage' -o -iname '*skin*.mlpackage' \) -not -path '*/__MACOSX/*' -print -quit)"
test -n "$BODY"
mkdir -p "$TMP/bodycompiled"
xcrun coremlcompiler compile "$BODY" "$TMP/bodycompiled"
BODY_COMPILED="$(find "$TMP/bodycompiled" -maxdepth 1 -type d -name '*.mlmodelc' -print -quit)"
test -n "$BODY_COMPILED"
rm -rf NeuralAssets/BodySkin.mlmodelc
mv "$BODY_COMPILED" NeuralAssets/BodySkin.mlmodelc

# RealPLKSR 1xDeJPG — Philip Hofmann (Phips), Core ML conversion 333i, CC BY 4.0.
mkdir -p "$TMP/dejpeg"
curl -fL --retry 3 --max-time 300 'https://huggingface.co/333i/1xDeJPG_realplksr_otf-coreml-ios/resolve/2f82085/1xDeJPG_realplksr_otf_512_coreml_compiled.zip' -o "$TMP/dejpeg.zip"
echo "35f0a40a72a949b63b7f83cbb2426571e2d0cbb9309d8f800af6dc085d66bc03  $TMP/dejpeg.zip" | shasum -a 256 -c -
unzip -q "$TMP/dejpeg.zip" -d "$TMP/dejpeg"
DEJPEG="$(find "$TMP/dejpeg" -type d -name '*.mlmodelc' -not -path '*/__MACOSX/*' -print -quit)"
test -n "$DEJPEG"
rm -rf NeuralAssets/DeJPEG.mlmodelc
mv "$DEJPEG" NeuralAssets/DeJPEG.mlmodelc
cp THIRD_PARTY_LICENSES.txt NeuralAssets/LICENSE.txt
