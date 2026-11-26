#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/workspacehub-clang-cache}"
export SWIFTPM_MODULECACHE_OVERRIDE="${SWIFTPM_MODULECACHE_OVERRIDE:-/tmp/workspacehub-swift-cache}"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$SWIFTPM_MODULECACHE_OVERRIDE"

DEVELOPER_PATH="$(xcode-select -p 2>/dev/null || true)"
if [[ "$DEVELOPER_PATH" == *"Xcode.app"* ]]; then
  echo "==> 检测到完整 Xcode，使用 swift test 运行单元测试..."
  swift test --disable-sandbox
  exit 0
fi

echo "==> [1/2] 编译 WorkspaceHubCore 单元测试..."
swift build --disable-sandbox --build-tests -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays

BIN_DIR="$(swift build --disable-sandbox --show-bin-path)"
TEST_BUNDLE_BIN="$BIN_DIR/WorkspaceHubPackageTests.xctest/Contents/MacOS/WorkspaceHubPackageTests"

if [[ ! -f "$TEST_BUNDLE_BIN" ]]; then
  echo "错误: 未找到测试包产物 $TEST_BUNDLE_BIN"
  exit 1
fi

echo "==> [2/2] 运行 WorkspaceHubCore 单元测试..."
WH_TEST_BUNDLE="$TEST_BUNDLE_BIN" swift -F /Library/Developer/CommandLineTools/Library/Developer/Frameworks -Xfrontend -disable-cross-import-overlays -e '
import Darwin
import Foundation
import Testing

guard let bundlePath = ProcessInfo.processInfo.environment["WH_TEST_BUNDLE"] else {
    fputs("Missing WH_TEST_BUNDLE\n", stderr)
    exit(1)
}
guard let handle = dlopen(bundlePath, RTLD_NOW) else {
    fputs("dlopen failed: \(String(cString: dlerror()))\n", stderr)
    exit(1)
}
_ = handle

var args = Testing.__CommandLineArguments_v0()
args.verbose = true
args.verbosity = 2
let code: CInt = await Testing.__swiftPMEntryPoint(passing: args)
exit(code)
'
