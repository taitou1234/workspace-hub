#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_VERSION="${1:-${APP_VERSION:-0.1.0}}"
APP_VERSION="${APP_VERSION#v}"
export APP_VERSION

echo "==> [1/4] 构建 Universal 通用版 Release 应用 (v${APP_VERSION})..."
./scripts/build.sh release --universal

RELEASE_DIR="$ROOT_DIR/dist/release"
APP_BUNDLE="$RELEASE_DIR/WorkspaceHub.app"
BASE_NAME="WorkspaceHub-v${APP_VERSION}-universal"
ZIP_PATH="$RELEASE_DIR/${BASE_NAME}.zip"
DMG_PATH="$RELEASE_DIR/${BASE_NAME}.dmg"
CHECKSUM_PATH="$RELEASE_DIR/SHA256SUMS.txt"

rm -f "$ZIP_PATH" "$DMG_PATH" "$CHECKSUM_PATH"

echo "==> [2/4] 打包 .zip 安装包..."
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

echo "==> [3/4] 打包 .dmg 镜像安装包..."
STAGING_DIR="$(mktemp -d /tmp/workspacehub-dmg-staging.XXXXXX)"
trap 'rm -rf "$STAGING_DIR"' EXIT
cp -R "$APP_BUNDLE" "$STAGING_DIR/WorkspaceHub.app"
ln -s /Applications "$STAGING_DIR/Applications"

hdiutil create \
  -volname "Workspace Hub ${APP_VERSION}" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

echo "==> [4/4] 生成 SHA-256 校验和..."
(
  cd "$RELEASE_DIR"
  shasum -a 256 "${BASE_NAME}.dmg" "${BASE_NAME}.zip" > "$CHECKSUM_PATH"
)

echo "打包完成:"
ls -lh "$DMG_PATH" "$ZIP_PATH" "$CHECKSUM_PATH"
cat "$CHECKSUM_PATH"
