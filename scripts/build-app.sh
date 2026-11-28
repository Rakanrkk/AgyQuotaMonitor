#!/bin/bash
set -euo pipefail

# 用法：
#   ./scripts/build-app.sh                                   编译并安装到 /Applications/AgyQuotaMonitor.app
#   ./scripts/build-app.sh --universal                       编译 arm64 + x86_64 Universal 二进制
#   ./scripts/build-app.sh --no-install                      只在 build/AgyQuotaMonitor.app 组装签名，不安装
#   ./scripts/build-app.sh --zip dist/AgyQuotaMonitor.zip    额外打出可发布压缩包（含 .sha256 校验和）
#   APP_VERSION=1.2.0 APP_BUILD=5 ./scripts/build-app.sh     自定义 Bundle 版本号（默认 1.0.0 / 1）

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DEST="/Applications/AgyQuotaMonitor.app"
BUILD_STAGE="$ROOT_DIR/build/AgyQuotaMonitor.app"
ICONSET_DIR="$ROOT_DIR/build/AppIcon.iconset"
BASE_ICON_PNG="$ROOT_DIR/build/icon_1024.png"

APP_VERSION="${APP_VERSION:-1.0.0}"
APP_BUILD="${APP_BUILD:-1}"

UNIVERSAL=0
NO_INSTALL=0
ZIP_PATH=""

while [ $# -gt 0 ]; do
    case "$1" in
        --universal)
            UNIVERSAL=1
            ;;
        --no-install)
            NO_INSTALL=1
            ;;
        --zip)
            if [ $# -lt 2 ]; then
                echo "错误：--zip 需要一个输出路径参数" >&2
                exit 2
            fi
            ZIP_PATH="$2"
            shift
            ;;
        *)
            echo "未知参数：$1（支持 --universal / --no-install / --zip <output_zip_path>）" >&2
            exit 2
            ;;
    esac
    shift
done

cd "$ROOT_DIR"

BUILD_FLAGS=(-c release)
if [ "$UNIVERSAL" -eq 1 ]; then
    echo "==> 1. Release 编译（Universal：arm64 + x86_64）..."
    BUILD_FLAGS+=(--arch arm64 --arch x86_64)
else
    echo "==> 1. Release 编译..."
fi
swift build "${BUILD_FLAGS[@]}"
BIN_DIR="$(swift build "${BUILD_FLAGS[@]}" --show-bin-path)"

echo "==> 2. 生成应用图标..."
rm -rf "$BUILD_STAGE" "$ICONSET_DIR"
mkdir -p "$BUILD_STAGE/Contents/MacOS" "$BUILD_STAGE/Contents/Helpers" "$BUILD_STAGE/Contents/Resources" "$ICONSET_DIR"

swift "$ROOT_DIR/scripts/generate_icon.swift" "$BASE_ICON_PNG"

sips -z 16 16     "$BASE_ICON_PNG" --out "$ICONSET_DIR/icon_16x16.png" >/dev/null
sips -z 32 32     "$BASE_ICON_PNG" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null
sips -z 32 32     "$BASE_ICON_PNG" --out "$ICONSET_DIR/icon_32x32.png" >/dev/null
sips -z 64 64     "$BASE_ICON_PNG" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null
sips -z 128 128   "$BASE_ICON_PNG" --out "$ICONSET_DIR/icon_128x128.png" >/dev/null
sips -z 256 256   "$BASE_ICON_PNG" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
sips -z 256 256   "$BASE_ICON_PNG" --out "$ICONSET_DIR/icon_256x256.png" >/dev/null
sips -z 512 512   "$BASE_ICON_PNG" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null
sips -z 512 512   "$BASE_ICON_PNG" --out "$ICONSET_DIR/icon_512x512.png" >/dev/null
cp "$BASE_ICON_PNG" "$ICONSET_DIR/icon_512x512@2x.png"

iconutil -c icns "$ICONSET_DIR" -o "$BUILD_STAGE/Contents/Resources/AppIcon.icns"

echo "==> 3. 组装 Bundle 与可执行文件..."
cp "$BIN_DIR/AgyQuotaMonitorApp" "$BUILD_STAGE/Contents/MacOS/AgyQuotaMonitorApp"
cp "$BIN_DIR/agy-quota-statusline" "$BUILD_STAGE/Contents/Helpers/agy-quota-statusline"
chmod +x "$BUILD_STAGE/Contents/MacOS/AgyQuotaMonitorApp" "$BUILD_STAGE/Contents/Helpers/agy-quota-statusline"

cat > "$BUILD_STAGE/Contents/Info.plist" << PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>Antigravity 额度监视器</string>
    <key>CFBundleExecutable</key>
    <string>AgyQuotaMonitorApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.rakanrkk.agy-quota-monitor</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>AgyQuotaMonitor</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$APP_VERSION</string>
    <key>CFBundleVersion</key>
    <string>$APP_BUILD</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST_EOF

echo "==> 4. Ad-hoc 签名 $BUILD_STAGE ..."
codesign --force --deep --sign - "$BUILD_STAGE"

if [ "$NO_INSTALL" -eq 0 ]; then
    echo "==> 5. 安装到 $APP_DEST ..."
    rm -rf "$APP_DEST"
    cp -R "$BUILD_STAGE" "$APP_DEST"
    codesign --force --deep --sign - "$APP_DEST"
    echo "==> 完成：$APP_DEST"
else
    echo "==> 完成（--no-install，未安装）：$BUILD_STAGE"
fi

if [ -n "$ZIP_PATH" ]; then
    echo "==> 6. 打包压缩档..."
    mkdir -p "$(dirname "$ZIP_PATH")"
    rm -f "$ZIP_PATH" "$ZIP_PATH.sha256"
    ditto -c -k --sequesterRsrc --keepParent "$BUILD_STAGE" "$ZIP_PATH"
    shasum -a 256 "$ZIP_PATH" > "$ZIP_PATH.sha256"
    echo "==> 压缩包：${ZIP_PATH}（校验和：${ZIP_PATH}.sha256）"
fi
