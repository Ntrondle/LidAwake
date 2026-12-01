#!/usr/bin/env bash
# Build LidAwake.app (release, ad-hoc signed).
#   --dmg      also create build/LidAwake.dmg (drag-to-Applications)
#   --install  copy to /Applications/LidAwake.app and refresh Finder icon cache
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="LidAwake"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"

cd "$ROOT_DIR"

echo "==> Running unit tests..."
swift test

echo "==> Building release binary..."
swift build -c release
BIN_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ROOT_DIR/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [[ -f "$ROOT_DIR/assets/$APP_NAME.icns" ]]; then
    cp "$ROOT_DIR/assets/$APP_NAME.icns" "$APP_BUNDLE/Contents/Resources/$APP_NAME.icns"
fi
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

echo "==> Ad-hoc code signing..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Built: $APP_BUNDLE"

if [[ " $* " == *" --dmg "* ]]; then
    echo "==> Building $BUILD_DIR/$APP_NAME.dmg..."
    STAGE="$(mktemp -d)"
    cp -R "$APP_BUNDLE" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    for i in 1 2 3 4 5; do
        hdiutil create -quiet -ov -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format ULMO "$BUILD_DIR/$APP_NAME.dmg" && break
        [[ $i == 5 ]] && exit 1
        sleep 3
    done
    rm -rf "$STAGE"
    echo "==> Built: $BUILD_DIR/$APP_NAME.dmg ($(du -k "$BUILD_DIR/$APP_NAME.dmg" | cut -f1) KB)"
fi

if [[ " $* " == *" --install "* ]]; then
    echo "==> Installing to /Applications/$APP_NAME.app..."
    rm -rf "/Applications/$APP_NAME.app"
    cp -R "$APP_BUNDLE" "/Applications/$APP_NAME.app"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/$APP_NAME.app" || true
    echo "==> Installed: /Applications/$APP_NAME.app"
fi
