#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p build dist
MACSDK=$(xcrun --sdk macosx --show-sdk-path)
IOSSDK=$(xcrun --sdk iphoneos --show-sdk-path)
CLANG=$(xcrun --find clang)

"$CLANG" -isysroot "$MACSDK" -fobjc-arc -framework Foundation \
  -Wall -Wextra -Werror -Wno-unused-parameter \
  -I Sources Sources/MFDataExtractor.m Sources/MFAutoForwardStore.m Sources/MFPluginRegistration.m Tests/MomentsForwardTests.m \
  -o build/MomentsForwardTests
build/MomentsForwardTests

for ARCH in arm64 arm64e; do
  "$CLANG" -target "$ARCH-apple-ios15.0" -isysroot "$IOSSDK" \
    -fobjc-arc -fblocks -O2 -Wall -Wextra -Werror -Wno-unused-parameter \
    -dynamiclib -framework Foundation -framework UIKit -framework CoreGraphics -framework QuartzCore -framework AVFoundation -framework CoreMedia \
    -install_name @rpath/MomentsForward.dylib \
    Sources/MFDataExtractor.m Sources/MFAutoForwardStore.m Sources/MFPluginRegistration.m Sources/MFForwardPlugin.m Sources/MomentsForward.m \
    -o "build/MomentsForward-$ARCH.dylib"
done

xcrun lipo -create build/MomentsForward-arm64.dylib build/MomentsForward-arm64e.dylib \
  -output dist/MomentsForward.dylib

python3 package.py
