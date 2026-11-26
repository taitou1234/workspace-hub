#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/workspacehub-clang-cache}"
export SWIFTPM_MODULECACHE_OVERRIDE="${SWIFTPM_MODULECACHE_OVERRIDE:-/tmp/workspacehub-swift-cache}"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$SWIFTPM_MODULECACHE_OVERRIDE"

MODE="debug"
ARCH_MODE="native" # native | arm64 | x86_64 | universal
SHOULD_RUN=0
APP_VERSION="${APP_VERSION:-0.1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"

for arg in "$@"; do
  case "$arg" in
    debug|release)
      MODE="$arg"
      ;;
    --universal)
      ARCH_MODE="universal"
      ;;
    --arm64)
      ARCH_MODE="arm64"
      ;;
    --x86_64)
      ARCH_MODE="x86_64"
      ;;
    --run)
      SHOULD_RUN=1
      ;;
    *)
      echo "未知参数: $arg"
      echo "用法: ./scripts/build.sh [debug|release] [--universal|--arm64|--x86_64] [--run]"
      exit 1
      ;;
  esac
done

APP_NAME="WorkspaceHub"
BUNDLE_ID="com.workspacehub.app"
DIST_DIR="$ROOT_DIR/dist/$MODE"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "==> [1/4] 编译 WorkspaceHub ($MODE, arch=$ARCH_MODE)..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

if [[ "$ARCH_MODE" == "universal" ]]; then
  echo "    -> 编译 arm64..."
  swift build --disable-sandbox -c "$MODE" --arch arm64 --product WorkspaceHub
  ARM64_BIN="$(swift build --disable-sandbox -c "$MODE" --arch arm64 --show-bin-path)/WorkspaceHub"

  echo "    -> 编译 x86_64..."
  swift build --disable-sandbox -c "$MODE" --arch x86_64 --product WorkspaceHub
  X86_BIN="$(swift build --disable-sandbox -c "$MODE" --arch x86_64 --show-bin-path)/WorkspaceHub"

  echo "    -> 合并 Universal 通用二进制..."
  lipo -create -output "$MACOS_DIR/$APP_NAME" "$ARM64_BIN" "$X86_BIN"
  lipo -info "$MACOS_DIR/$APP_NAME"
elif [[ "$ARCH_MODE" == "arm64" || "$ARCH_MODE" == "x86_64" ]]; then
  swift build --disable-sandbox -c "$MODE" --arch "$ARCH_MODE" --product WorkspaceHub
  BIN_DIR="$(swift build --disable-sandbox -c "$MODE" --arch "$ARCH_MODE" --show-bin-path)"
  cp "$BIN_DIR/WorkspaceHub" "$MACOS_DIR/$APP_NAME"
else
  swift build --disable-sandbox -c "$MODE" --product WorkspaceHub
  BIN_DIR="$(swift build --disable-sandbox -c "$MODE" --show-bin-path)"
  cp "$BIN_DIR/WorkspaceHub" "$MACOS_DIR/$APP_NAME"
fi

chmod +x "$MACOS_DIR/$APP_NAME"

echo "==> [2/4] 组装 ${APP_NAME}.app Bundle (v${APP_VERSION})..."
# 生成矢量级多尺寸应用图标 (.icns)
swift "$ROOT_DIR/scripts/generate_icon.swift" "$RESOURCES_DIR/AppIcon.icns"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Workspace Hub</string>
    <key>CFBundleDisplayName</key>
    <string>Workspace Hub</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
</dict>
</plist>
EOF

echo "==> [3/4] 执行本地 ad-hoc 签名..."
codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP_BUNDLE"
codesign --verify --verbose=2 "$APP_BUNDLE"

echo "==> [4/4] 构建完成: $APP_BUNDLE"

if [[ "$SHOULD_RUN" -eq 1 ]]; then
  echo "==> 启动应用..."
  open "$APP_BUNDLE"
fi
