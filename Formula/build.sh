#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
rt=Vendor/Formula/Runtime
mkdir -p .build
xcrun clang++ -std=c++17 -arch arm64 -mmacosx-version-min=15.0 -O2 -fobjc-arc -I"$rt/include" Formula/recognize.mm "$rt"/libonnxruntime.1.22.0.dylib -framework Foundation -framework ImageIO -framework CoreGraphics -framework Accelerate -Wl,-rpath,@executable_path/../Frameworks -o .build/FlashSnipFormula
