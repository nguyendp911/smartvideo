#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Tests/Fixtures
base="https://raw.githubusercontent.com/scikit-image/scikit-image/v0.25.2/skimage/data"
for file in astronaut.png rocket.jpg; do
  curl -fL --retry 3 "$base/$file" -o "Tests/Fixtures/$file"
done
test "$(git hash-object Tests/Fixtures/astronaut.png)" = 834cda0012478c5edc8d43bade96d315dedeaab4
test "$(git hash-object Tests/Fixtures/rocket.jpg)" = 32bdd33960c60d012fc71b5fd80a7ccc24d3b906
