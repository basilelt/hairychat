#!/bin/sh
set -eu
src="$PROJECT_DIR/HairyUpdater"
helper="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers/HairyUpdater.app"
rm -rf "$helper"
mkdir -p "$helper/Contents/MacOS"
cp "$src/Info.plist" "$helper/Contents/Info.plist"
cp "$src/HairyUpdater" "$helper/Contents/MacOS/HairyUpdater"
chmod 755 "$helper/Contents/MacOS/HairyUpdater"
if [ "${CODE_SIGNING_ALLOWED:-YES}" = YES ]; then
  codesign --force --options runtime --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$helper"
fi
