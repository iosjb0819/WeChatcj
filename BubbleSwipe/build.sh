#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p build dist
MACSDK=$(xcrun --sdk macosx --show-sdk-path)
IOSSDK=$(xcrun --sdk iphoneos --show-sdk-path)
CLANG=$(xcrun --find clang)
"$CLANG" -isysroot "$MACSDK" -fobjc-arc -fblocks -Wall -Wextra -Wno-unused-parameter -Wno-incompatible-pointer-types -I Sources -framework Foundation Sources/BSSettings.m Tests/SettingsTests.m -o build/SettingsTests
build/SettingsTests
"$CLANG" -isysroot "$MACSDK" -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter -I Sources -framework Foundation Sources/BSPluginRegistration.m Tests/RegistrationTests.m -o build/RegistrationTests
build/RegistrationTests
"$CLANG" -isysroot "$MACSDK" -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter -I Sources -framework Foundation Sources/BSGestureGate.m Tests/GestureGateTests.m -o build/GestureGateTests
build/GestureGateTests
"$CLANG" -isysroot "$MACSDK" -Wall -Wextra -Werror -I Sources Tests/MotionTests.c -o build/MotionTests
build/MotionTests
"$CLANG" -isysroot "$MACSDK" -fobjc-arc -Wall -Wextra -Werror -I Sources -framework Foundation Sources/BSReadingHistory.m Tests/ReadingHistoryTests.m -o build/ReadingHistoryTests
build/ReadingHistoryTests
"$CLANG" -isysroot "$MACSDK" -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter -I Sources -framework Foundation Sources/BSSettings.m Sources/BSChatTitleProfile.m Tests/ChatTitleProfileTests.m -o build/ChatTitleProfileTests
build/ChatTitleProfileTests
"$CLANG" -isysroot "$MACSDK" -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter -I Sources -framework Foundation Sources/BSSettings.m Sources/BSChatSyncStatus.m Tests/ChatSyncStatusTests.m -o build/ChatSyncStatusTests
build/ChatSyncStatusTests
for ARCH in arm64 arm64e; do
  "$CLANG" -target "$ARCH-apple-ios15.0" -isysroot "$IOSSDK" -fobjc-arc -fblocks -O2 -Wall -Wextra -Werror -Wno-unused-parameter -Wno-incompatible-pointer-types -Wno-deprecated-declarations -dynamiclib -framework Foundation -framework UIKit -framework CoreGraphics -framework QuartzCore -install_name @rpath/BubbleSwipe.dylib Sources/BSSettings.m Sources/BSPluginRegistration.m Sources/BSGestureGate.m Sources/BSReadingHistory.m Sources/BSReadingReturn.m Sources/BSChatTitleProfile.m Sources/BSChatSyncStatus.m Sources/BubbleSwipe.m -o "build/BubbleSwipe-$ARCH.dylib"
done
xcrun lipo -create build/BubbleSwipe-arm64.dylib build/BubbleSwipe-arm64e.dylib -output dist/BubbleSwipe.dylib
python3 package.py
