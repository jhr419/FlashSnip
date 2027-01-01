#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun clang -fobjc-arc -arch arm64 -mmacosx-version-min=15.0 -O2 Script/runner.m -framework Foundation -framework JavaScriptCore -o .build/FlashSnipScript
