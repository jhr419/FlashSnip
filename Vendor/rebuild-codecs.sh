#!/bin/bash
# Build all native still-image dependencies from the bundled upstream archives.
set -eu
cd "$(dirname "$0")"
vendor="$PWD"
mkdir -p Page WebP/webp
work=$(mktemp -d -t pinloom-codecs)
trap 'rm -rf "$work"' EXIT
(cd Sources; shasum -a 256 -c SHA256SUMS)
export MACOSX_DEPLOYMENT_TARGET=15.0
export CMAKE_BUILD_PARALLEL_LEVEL=5
export CMAKE_OSX_ARCHITECTURES=arm64
export CMAKE_POLICY_VERSION_MINIMUM=3.5
for pkg in libpng-1.6.59 libjpeg-turbo-3.2.1 libwebp-1.6.0; do
    cd "$work"
    mkdir -p "$pkg/src" "$pkg/obj" "$pkg/opt"
    cd "$pkg"
    tar xzf "$vendor/Sources/$pkg.tar.gz" -C src --strip-components 1
    prefix="$PWD/opt"
    opts=()
    case "$pkg" in
      libpng-*) opts=(-DPNG_SHARED=OFF -DPNG_STATIC=ON -DPNG_TESTS=OFF -DPNG_TOOLS=OFF -DPNG_FRAMEWORK=OFF) ;;
      libjpeg-*) opts=(-DENABLE_SHARED=OFF -DENABLE_STATIC=ON -DWITH_TOOLS=OFF -DWITH_TESTS=OFF -DWITH_TURBOJPEG=OFF) ;;
      libwebp-*) opts=(-DBUILD_SHARED_LIBS=OFF -DWEBP_BUILD_ANIM_UTILS=OFF -DWEBP_BUILD_CWEBP=OFF -DWEBP_BUILD_DWEBP=OFF -DWEBP_BUILD_GIF2WEBP=OFF -DWEBP_BUILD_IMG2WEBP=OFF -DWEBP_BUILD_VWEBP=OFF -DWEBP_BUILD_WEBPINFO=OFF -DWEBP_BUILD_WEBPMUX=OFF -DWEBP_BUILD_LIBWEBPMUX=ON -DWEBP_BUILD_EXTRAS=OFF -DWEBP_BUILD_WEBP_JS=OFF) ;;
    esac
    cmake -S src -B obj -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_FIND_FRAMEWORK=FIRST -DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew -DZLIB_LIBRARY="$(xcrun --show-sdk-path)/usr/lib/libz.tbd" -DZLIB_INCLUDE_DIR="$(xcrun --show-sdk-path)/usr/include" "${opts[@]}"
    cmake --build obj --config Release
    cmake --install obj
    case "$pkg" in
      libpng-*) cp -L opt/include/png*.h opt/lib/libpng16.a "$vendor"/Page/;cp src/LICENSE "$vendor"/Page/LICENSE-png.txt ;;
      libjpeg-*) cp -L opt/include/j*.h opt/lib/libjpeg.a "$vendor"/Page/;cp src/{LICENSE.md,README.ijg} "$vendor"/Page/ ;;
      libwebp-*) cp -f opt/lib/{libwebp.a,libwebpmux.a,libsharpyuv.a} "$vendor"/WebP/;cp -f opt/include/webp/*.h "$vendor"/WebP/webp/;cp -f src/COPYING "$vendor"/WebP/LICENSE.txt ;;
    esac
done
