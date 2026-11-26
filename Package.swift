// swift-tools-version: 5.9
import Foundation
import PackageDescription

let cltFrameworksPath = "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
let hasCLTTestingFramework = FileManager.default.fileExists(
    atPath: "\(cltFrameworksPath)/Testing.framework"
)

// 检查是否仅安装 CommandLineTools（无完整 Xcode 时才需要显式指向 CLT Testing.framework）
let xcodeDevPath = ProcessInfo.processInfo.environment["DEVELOPER_DIR"] ?? ""
let hasXcode = xcodeDevPath.contains("Xcode.app")
    || FileManager.default.fileExists(atPath: "/Applications/Xcode.app/Contents/Developer/usr/bin/xctest")

let testSwiftSettings: [SwiftSetting] = (!hasXcode && hasCLTTestingFramework)
    ? [.unsafeFlags(["-F", cltFrameworksPath])]
    : []

let testLinkerSettings: [LinkerSetting] = (!hasXcode && hasCLTTestingFramework)
    ? [
        .unsafeFlags([
            "-F", cltFrameworksPath,
            "-framework", "Testing",
            "-Xlinker", "-rpath",
            "-Xlinker", cltFrameworksPath
        ])
    ]
    : []

let package = Package(
    name: "WorkspaceHub",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "WorkspaceHubCore",
            targets: ["WorkspaceHubCore"]
        ),
        .executable(
            name: "WorkspaceHub",
            targets: ["WorkspaceHub"]
        )
    ],
    targets: [
        .target(
            name: "WorkspaceHubCore",
            dependencies: [],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("CoreServices"),
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "WorkspaceHub",
            dependencies: ["WorkspaceHubCore"],
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppKit"),
                .linkedFramework("Quartz")
            ]
        ),
        .testTarget(
            name: "WorkspaceHubCoreTests",
            dependencies: ["WorkspaceHubCore"],
            swiftSettings: testSwiftSettings,
            linkerSettings: testLinkerSettings
        )
    ]
)
