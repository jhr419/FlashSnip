#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mode="all"
if [[ $# -ge 1 ]]; then mode="$1"; fi
./build.sh Debug
app=$(cat .build/last-Debug.txt)
if [[ "$mode" == all || "$mode" == unit ]]; then
    if ! xcodebuild -project FlashSnip.xcodeproj -scheme FlashSnip -configuration Debug \
        -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/.build/DerivedData" \
        -parallel-testing-enabled NO -jobs 6 CODE_SIGN_IDENTITY=- ONLY_ACTIVE_ARCH=YES \
        test >.build/unit-tests.log 2>&1; then
        grep -E 'Test Case .*failed|: error:|TEST FAILED' .build/unit-tests.log | tail -25 || true
        echo "Inspect .build/unit-tests.log" >&2
        exit 1
    fi
    grep 'Executed .*tests' .build/unit-tests.log | tail -1
    if [[ "$mode" == unit ]]; then exit; fi
fi
if [[ "$mode" == integration ]]; then mode="all"; fi
dir=$(mktemp -d "$PWD/.build/integration-XXXXXXXX")
printf 'Synthetic fixtures and report: %s\n' "$dir"
QA_MODE="$mode" PINLOOM_QA_PATH="$dir" "$app/Contents/MacOS/FlashSnip" > "$dir/checks.log" 2>&1 || {
    tail -40 "$dir/checks.log"; exit 1;
}
cat "$dir/report.txt"; echo
if ! grep -q '^PASS ' "$dir/report.txt" || grep -q '^FAIL ' "$dir/report.txt"; then exit 1; fi
