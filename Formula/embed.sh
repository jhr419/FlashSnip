#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$1"
if [[ ! -x .build/FlashSnipFormula || Formula/recognize.mm -nt .build/FlashSnipFormula || Formula/build.sh -nt .build/FlashSnipFormula ]]; then ./Formula/build.sh; fi
if [[ ! -x .build/FlashSnipScript || Script/runner.m -nt .build/FlashSnipScript || Script/build.sh -nt .build/FlashSnipScript ]]; then ./Script/build.sh; fi
if [[ ! -x .build/FlashSnipReader || TextReader/read.mm -nt .build/FlashSnipReader || TextReader/build.sh -nt .build/FlashSnipReader ]]; then ./TextReader/build.sh; fi
cp -X .build/FlashSnipReader "$app/Contents/MacOS/"
mkdir -p "$app/Contents/Resources/TextModels"
cp -X Vendor/TextReader/*.onnx "$app/Contents/Resources/TextModels/"
# Ignore hidden metadata and conflict copies from cloud-managed source folders.
for doc in Documentation/*.html Documentation/Style.css Documentation/Images/*.png Documentation/Licenses/*; do
    case "$doc" in *" "*) continue ;; esac
    destination="$app/Contents/Resources/$doc"
    mkdir -p "$(dirname "$destination")"
    cp -X "$doc" "$destination"
done
cp -X Script/Prelude.js "$app/Contents/Resources/ScriptPrelude.js"
cp -X .build/FlashSnipScript "$app/Contents/MacOS/"
mkdir -p "$app/Contents/Frameworks"
cp -X Vendor/Formula/Runtime/libonnxruntime.1.22.0.dylib "$app/Contents/Frameworks/"
cp -X .build/FlashSnipFormula "$app/Contents/MacOS/"
xattr -dr com.apple.FinderInfo "$app" 2>/dev/null || true
xattr -dr com.apple.ResourceFork "$app" 2>/dev/null || true
codesign --force --sign - --timestamp=none "$app/Contents/Frameworks/libonnxruntime.1.22.0.dylib"
codesign --force --sign - --timestamp=none "$app/Contents/MacOS/FlashSnipReader"
codesign --force --sign - --timestamp=none "$app/Contents/MacOS/FlashSnipFormula"
codesign --force --sign - --timestamp=none "$app/Contents/MacOS/FlashSnipScript"
codesign --force --sign - --timestamp=none --entitlements FlashSnip/FlashSnip.entitlements "$app"
codesign --verify --strict --deep "$app"
