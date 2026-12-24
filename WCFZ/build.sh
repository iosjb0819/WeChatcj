#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p build dist
MACSDK=$(xcrun --sdk macosx --show-sdk-path)
IOSSDK=$(xcrun --sdk iphoneos --show-sdk-path)
CLANG=$(xcrun --find clang)

"$CLANG" -isysroot "$MACSDK" -fobjc-arc -fblocks -framework Foundation \
  -Wall -Wextra -Werror -Wno-unused-parameter \
  -I Sources \
  Sources/WCFZSettings.m \
  Sources/WCFZRegistration.m \
  Sources/FEHooks.m \
  Sources/MFDataExtractor.m \
  Sources/MFAutoForwardStore.m \
  Sources/BSReadingHistory.m \
  Tests/WCFZTests.m \
  -o build/WCFZTests
build/WCFZTests

for ARCH in arm64 arm64e; do
  "$CLANG" -target "$ARCH-apple-ios15.0" -isysroot "$IOSSDK" \
    -fobjc-arc -fblocks -O2 -Wall -Wextra -Werror -Wno-unused-parameter -Wno-incompatible-pointer-types -Wno-deprecated-declarations \
    -dynamiclib \
    -framework Foundation -framework UIKit -framework CoreGraphics -framework QuartzCore -framework AVFoundation -framework CoreMedia \
    -install_name @rpath/WCFZ.dylib \
    Sources/WCFZSettings.m \
    Sources/WCFZRegistration.m \
    Sources/BSGestureGate.m \
    Sources/BSReadingHistory.m \
    Sources/BSReadingReturn.m \
    Sources/BSChatTitleProfile.m \
    Sources/BSChatSyncStatus.m \
    Sources/FEHooks.m \
    Sources/FESwipeFloat.m \
    Sources/MFDataExtractor.m \
    Sources/MFAutoForwardStore.m \
    Sources/MFForwardPlugin.m \
    Sources/WCFZ.m \
    -o "build/WCFZ-$ARCH.dylib"
done

xcrun lipo -create build/WCFZ-arm64.dylib build/WCFZ-arm64e.dylib \
  -output dist/WCFZ.dylib

python3 package.py
