#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="NetPulseWidget"
EXT_NAME="NetPulseSystemWidget"
APP_BUNDLE_ID="local.netpulse.widget"
EXT_BUNDLE_ID="local.netpulse.widget.systemwidget"

# Default to ad-hoc signing (`-`) for open-source GitHub releases;
# override via `CODESIGN_IDENTITY="Developer ID Application: ..."` if desired.
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"

BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
PLUGINS_DIR="$CONTENTS_DIR/PlugIns"
EXT_BUNDLE="$PLUGINS_DIR/$EXT_NAME.appex"
EXT_CONTENTS="$EXT_BUNDLE/Contents"
EXT_MACOS="$EXT_CONTENTS/MacOS"

DMG_STAGING="$BUILD_DIR/dmg-staging"
DMG_PATH="$BUILD_DIR/$APP_NAME.dmg"

SDK_PATH="$(xcrun --show-sdk-path)"
ARCHS=("arm64" "x86_64")

echo "==> [1/6] Building Universal (arm64 + x86_64) host app $APP_NAME (release)..."
cd "$ROOT_DIR"
swift build -c release --arch arm64 --arch x86_64

BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/$APP_NAME"
if [[ ! -x "$BIN_PATH" ]]; then
    echo "Error: compiled binary not found at $BIN_PATH" >&2
    exit 1
fi
echo "    Host binary architectures: $(lipo -archs "$BIN_PATH")"

echo "==> [2/6] Building Universal macOS System Widget Extension ($EXT_NAME.appex)..."
EXT_WORK_DIR="$BUILD_DIR/ext-obj"
rm -rf "$EXT_WORK_DIR"
mkdir -p "$EXT_WORK_DIR"

# Generate modulemap for CNetMetrics import in swiftc
cat > "$EXT_WORK_DIR/module.modulemap" <<EOF
module CNetMetrics {
    header "$ROOT_DIR/Sources/CNetMetrics/include/CNetMetrics.h"
    export *
}
EOF

EXT_SLICES=()
for ARCH in "${ARCHS[@]}"; do
    TARGET="${ARCH}-apple-macos14.0"
    C_OBJ="$EXT_WORK_DIR/CNetMetrics_${ARCH}.o"
    SLICE_BIN="$EXT_WORK_DIR/${EXT_NAME}_${ARCH}"

    xcrun clang -O2 -target "$TARGET" -isysroot "$SDK_PATH" \
        -fapplication-extension \
        -I"$ROOT_DIR/Sources/CNetMetrics/include" \
        -c "$ROOT_DIR/Sources/CNetMetrics/CNetMetrics.c" \
        -o "$C_OBJ"

    # macOS WidgetKit .appex MUST enter via _NSExtensionMain (so ExtensionFoundation
    # initializes _EXRunningExtension before invoking Swift's @main WidgetBundle),
    # while `-u _main` prevents dead-stripping the Swift WidgetBundle symbols.
    xcrun swiftc -O \
        -target "$TARGET" \
        -sdk "$SDK_PATH" \
        -parse-as-library \
        -application-extension \
        -I "$EXT_WORK_DIR" \
        -Xcc -fmodule-map-file="$EXT_WORK_DIR/module.modulemap" \
        -framework Foundation \
        -framework Cocoa \
        -framework AppKit \
        -framework CoreGraphics \
        -framework QuartzCore \
        -framework Combine \
        -framework SwiftUI \
        -framework WidgetKit \
        -Xlinker -e -Xlinker _NSExtensionMain \
        -Xlinker -u -Xlinker _main \
        "$C_OBJ" \
        "$ROOT_DIR/Sources/NetPulseWidget/BandwidthSnapshot.swift" \
        "$ROOT_DIR/Sources/NetPulseSystemWidget/NetPulseSystemWidget.swift" \
        -o "$SLICE_BIN"

    EXT_SLICES+=("$SLICE_BIN")
done

lipo -create "${EXT_SLICES[@]}" -output "$EXT_WORK_DIR/$EXT_NAME"
echo "    Extension binary architectures: $(lipo -archs "$EXT_WORK_DIR/$EXT_NAME")"

echo "==> [3/6] Generating AppIcon.icns..."
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR" "$BUILD_DIR/AppIcon.icns"
xcrun swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$BUILD_DIR/AppIcon.icns"

echo "==> [4/6] Assembling $APP_BUNDLE (with embedded WidgetKit extension)..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$EXT_MACOS"

cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
strip -S -x "$MACOS_DIR/$APP_NAME"
cp "$BUILD_DIR/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"

cp "$EXT_WORK_DIR/$EXT_NAME" "$EXT_MACOS/$EXT_NAME"
chmod +x "$EXT_MACOS/$EXT_NAME"
strip -S -x "$EXT_MACOS/$EXT_NAME"

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>NetPulseWidget</string>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$APP_BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1.0</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

cat > "$EXT_CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>NetPulse 实时监控</string>
    <key>CFBundleExecutable</key>
    <string>$EXT_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$EXT_BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$EXT_NAME</string>
    <key>CFBundlePackageType</key>
    <string>XPC!</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1.0</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>MacOSX</string>
    </array>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>DTPlatformName</key>
    <string>macosx</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionPointIdentifier</key>
        <string>com.apple.widgetkit-extension</string>
    </dict>
</dict>
</plist>
PLIST

EXT_ENTITLEMENTS="$EXT_WORK_DIR/ext.entitlements"
cat > "$EXT_ENTITLEMENTS" <<'ENT'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key>
    <true/>
    <key>com.apple.security.temporary-exception.files.home-relative-path.read-only</key>
    <array>
        <string>/Library/Application Support/NetPulseWidget/</string>
    </array>
</dict>
</plist>
ENT

echo "==> [5/6] Signing extension and app bundle (identity: $CODESIGN_IDENTITY)..."
SIGN_FLAGS=(--force --sign "$CODESIGN_IDENTITY")
if [[ "$CODESIGN_IDENTITY" != "-" ]]; then
    SIGN_FLAGS+=(--options runtime --timestamp)
fi
codesign "${SIGN_FLAGS[@]}" --entitlements "$EXT_ENTITLEMENTS" "$EXT_BUNDLE"
codesign "${SIGN_FLAGS[@]}" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> [6/6] Packaging Universal DMG installer at $DMG_PATH..."
rm -rf "$DMG_STAGING" "$DMG_PATH"
mkdir -p "$DMG_STAGING"
cp -R "$APP_BUNDLE" "$DMG_STAGING/"
ln -s /Applications "$DMG_STAGING/Applications"

cat > "$DMG_STAGING/ReadMe (首次打开说明).txt" <<'TXT'
NetPulseWidget — Installation & First Launch Guide
==================================================

[English]
1. Drag NetPulseWidget.app into the Applications folder.
2. Since this open-source app is distributed without paid Apple notarization,
   if macOS shows "unverified developer" or "is damaged" on first launch, run
   this command in Terminal once to clear the browser quarantine attribute:

       xattr -cr /Applications/NetPulseWidget.app

   Alternatively, open System Settings -> Privacy & Security and click "Open Anyway".
3. Quick Tips:
   - Drag widgets freely; they snap magnetically to macOS desktop widgets (hold Option to bypass).
   - Double-click the card in Single Card mode to switch between Network and Memory.
   - Right-click the widget or click the menu bar values to open Preferences & Language switcher.

--------------------------------------------------

[简体中文]
1. 将 NetPulseWidget.app 拖入右侧的 Applications（应用程序）文件夹。
2. 由于本开源软件未接入苹果付费公证，从浏览器下载后首次打开如提示「无法验证开发者」
   或「已损坏，无法打开」，在「终端 (Terminal)」执行以下一行命令即可放行：

       xattr -cr /Applications/NetPulseWidget.app

   或在被拦截后打开「系统设置 -> 隐私与安全性」拉到底部点击「仍要打开」。
3. 常用提示：
   - 自由拖动桌面卡片，靠近系统桌面小组件自动磁吸对齐（按住 Option 键临时取消）。
   - 单卡片模式下双击卡片可在「实时网速」与「内存占用」之间快速切换。
   - 右键卡片或点击右上角菜单栏数值可打开设置与中/英文语言切换。
TXT

hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$DMG_STAGING" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

rm -rf "$DMG_STAGING" "$EXT_WORK_DIR" "$ICONSET_DIR"

echo "==> Done!"
echo "    App: $APP_BUNDLE"
echo "    DMG: $DMG_PATH"
