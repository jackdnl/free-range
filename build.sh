#!/bin/bash
# Sets up everything the film needs in ./bloodshot and builds it. Apple Silicon, macOS 15 or newer.
set -euo pipefail
cd "$(dirname "$0")"
ENGINE=42adf2e5c4960aa8da13e8fb3227081956ce3fec
PACK=https://github.com/jackdnl/free-range/releases/download/v1/free-range-assets.tar
PACK_SHA256=861beb1503fa1eb9d8e70ded0b681a95ccefc9e5352631c3959e54ef825d4abd
for t in git node ffmpeg clang curl; do command -v "$t" > /dev/null || { echo "missing: $t"; exit 1; }; done

if [ ! -d bloodshot ]; then
  rm -rf bloodshot.part && git init -q bloodshot.part
  git -C bloodshot.part fetch -q --depth 1 https://github.com/anomalyco/bloodshot "$ENGINE"
  git -C bloodshot.part checkout -q FETCH_HEAD
  git -C bloodshot.part apply ../engine/free-range.patch
  mv bloodshot.part bloodshot
fi
mkdir -p bloodshot/src/examples/flagship/free_range bloodshot/assets/free_range/labels
cp film/*.blood bloodshot/src/examples/flagship/free_range/
cp assets/*.png bloodshot/assets/free_range/labels/

if [ ! -d bloodshot/assets/free_range/models ]; then
  [ -f free-range-assets.tar ] || { curl -fL --retry 3 -o free-range-assets.tar.part "$PACK"; mv free-range-assets.tar.part free-range-assets.tar; }
  echo "$PACK_SHA256  free-range-assets.tar" | shasum -a 256 -c -
  tar -xf free-range-assets.tar -C bloodshot/assets/free_range
fi

clang -O2 -fobjc-arc bake/flour.m -o bake/flour -framework Foundation -framework Metal -framework CoreGraphics -framework ImageIO
clang -O3 -fobjc-arc render/steady.m -o render/steady -framework Foundation -framework Vision -framework CoreVideo -framework Accelerate -lz
cd bloodshot
./scripts/bloodshot setup
./scripts/bloodshot build free_range
