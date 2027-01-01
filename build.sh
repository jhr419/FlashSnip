#!/bin/bash
# Build, stage and ad-hoc sign an offline app. Never installs or starts the GUI.
set -euo pipefail
cd "$(dirname "$0")"
root="$PWD"
configuration="${1:-Release}"
case "$configuration" in Release|Debug) ;; *) echo "usage: ./build.sh [Release|Debug]" >&2; exit 2 ;; esac
if [[ "$(uname -m)" != arm64 ]]; then echo "A native Apple Silicon environment is required." >&2; exit 1; fi
if ! xcrun --sdk macosx --find swiftc >/dev/null || ! xcodebuild -version >/dev/null; then echo "Select full Xcode first." >&2; exit 1; fi
(cd Vendor/TextReader && shasum -a 256 -c ../TextReader-SHA256SUMS >/dev/null)
(cd Vendor/Formula && shasum -a 256 -c ../Formula-SHA256SUMS >/dev/null)
tmp=$(mktemp -d -t pinloom-build)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$root/.build"
data="$root/.build/DerivedData"
log="$root/.build/xcode-$configuration.log"
echo "Compiling FlashSnip ($configuration)…"
if ! xcodebuild -project FlashSnip.xcodeproj -scheme FlashSnip -configuration "$configuration" \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$data" -jobs 6 \
    CODE_SIGN_IDENTITY=- ONLY_ACTIVE_ARCH=YES build >"$log" 2>&1; then
    grep -E 'error:|^ld:' "$log" | tail -15 || true
    echo "Full log: $log" >&2
    exit 1
fi
./Formula/build.sh
./TextReader/build.sh
./Script/build.sh
app="$tmp/FlashSnip.app"
ditto --noextattr --norsrc "$data/Build/Products/$configuration/FlashSnip.app" "$app"
if [[ "$configuration" == Release ]];then
    # Keep local symbols and source paths in the dSYMs, not the distributed app.
    service="$app/Contents/XPCServices/FlashSnipOCR.xpc"
    xcrun strip -S -x -no_code_signature_warning "$app/Contents/MacOS/FlashSnip"
    xcrun strip -S -x -no_code_signature_warning "$service/Contents/MacOS/FlashSnipOCR"
    # Xcode development builds give XPC services get-task-allow. Ship without it.
    codesign --force --sign - --timestamp=none "$service"
fi
./Formula/embed.sh "$app"
"$app/Contents/MacOS/FlashSnip" --self-test
# A file provider can attach FinderInfo *after* a successful verification.
# Keep the final product off synced volumes by default. The build tree and
# path file stay beside the source. Explicit output folders remain supported.
codesign --verify --strict --deep "$app"
result=""
verify_log="$root/.build/copy-$configuration.log"
: > "$verify_log"
if [[ -n "${PINLOOM_BUILD_LOCATION:-}" ]];then
    mkdir -p "$PINLOOM_BUILD_LOCATION"
    directory=$(cd "$PINLOOM_BUILD_LOCATION" && pwd -P)
    candidate=$(mktemp -d "$directory/$configuration-XXXXXXXX")
    ditto --noextattr --norsrc "$app" "$candidate/FlashSnip.app"
    if codesign --verify --strict --deep "$candidate/FlashSnip.app" 2>"$verify_log"; then
        result="$candidate"
    elif grep -q "resource fork, Finder information" "$verify_log"; then
        echo "Finder attributes detected, staging in the system temporary directory."
        rm -rf -- "$candidate/FlashSnip.app"
        rmdir "$candidate" 2>/dev/null || true
    else
        cat "$verify_log" >&2
        exit 1
    fi
fi
if [[ -z "$result" ]]; then
    result=$(mktemp -d -t pinloom-product)
    mv "$app" "$result/FlashSnip.app"
    codesign --verify --strict --deep "$result/FlashSnip.app"
fi
printf '%s\n' "$result/FlashSnip.app" > "$root/.build/last-$configuration.txt"
printf 'Built %s\n' "$result/FlashSnip.app"
