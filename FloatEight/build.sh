#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p build dist
MACSDK=$(xcrun --sdk macosx --show-sdk-path)
IOSSDK=$(xcrun --sdk iphoneos --show-sdk-path)
CLANG=$(xcrun --find clang)
"$CLANG" -isysroot "$MACSDK" -fobjc-arc -framework Foundation -Wall -Wextra -Werror -Wno-unused-parameter -I Sources Sources/FEHooks.m Tests/HookTests.m -o build/HookTests
build/HookTests
SIMSDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
"$CLANG" -target arm64-apple-ios15.0-simulator -isysroot "$SIMSDK" -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter -I Sources -framework UIKit -framework Foundation Sources/FESwipeFloat.m Tests/SwipeFloatTests.m -o build/SwipeFloatTests
# UIKit mock host; run automatically if an iOS simulator is booted.
if xcrun simctl list devices booted 2>/dev/null | grep -q "(Booted)"; then
  xcrun simctl spawn booted "$PWD/build/SwipeFloatTests"
else
  echo "SKIP: SwipeFloatTests (no booted iOS simulator; compiled cleanly)"
fi
for ARCH in arm64 arm64e; do
  "$CLANG" -target "$ARCH-apple-ios15.0" -isysroot "$IOSSDK" -fobjc-arc -fblocks -O2 -Wall -Wextra -Werror -Wno-unused-parameter -dynamiclib -framework Foundation -framework UIKit -install_name @rpath/FloatEight.dylib Sources/FEHooks.m Sources/FloatEight.m Sources/FESwipeFloat.m -o "build/FloatEight-$ARCH.dylib"
done
xcrun lipo -create build/FloatEight-arm64.dylib build/FloatEight-arm64e.dylib -output dist/FloatEight.dylib
python3 package.py
