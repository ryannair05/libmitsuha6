#!/bin/sh
# Builds the library and its tests for the Simulator and runs them on a booted one, or
# on the one whose UDID is given.
set -e
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
target=arm64-apple-ios15.0-simulator
for file in *.m Tests/ConfigTests.m; do
    xcrun --sdk iphonesimulator clang -target $target -isysroot "$sdk" -fobjc-arc -O1 -g \
        '-DTHEOS_PACKAGE_INSTALL_PREFIX=""' -c "$file" -o "$build/$(basename "$file").o"
done
xcrun swiftc -target $target -sdk "$sdk" -O -module-name libmitsuhaforever \
    -import-objc-header libmitsuhaforever-Bridging-Header.h -parse-as-library \
    -whole-module-optimization -emit-executable *.swift "$build"/*.o \
    -framework UIKit -framework QuartzCore -framework ImageIO -o "$build/ConfigTests"
xcrun simctl spawn "${1:-booted}" "$build/ConfigTests"
