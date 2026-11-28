// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgyQuotaMonitor",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "AgyQuotaCore", targets: ["AgyQuotaCore"]),
        .executable(name: "agy-quota-statusline", targets: ["agy-quota-statusline"]),
        .executable(name: "AgyQuotaMonitorApp", targets: ["AgyQuotaMonitorApp"])
    ],
    targets: [
        .target(
            name: "AgyQuotaCore",
            path: "Sources/AgyQuotaCore"
        ),
        .executableTarget(
            name: "agy-quota-statusline",
            dependencies: ["AgyQuotaCore"],
            path: "Sources/agy-quota-statusline"
        ),
        .executableTarget(
            name: "AgyQuotaMonitorApp",
            dependencies: ["AgyQuotaCore"],
            path: "Sources/AgyQuotaMonitorApp"
        ),
        .testTarget(
            name: "AgyQuotaCoreTests",
            dependencies: ["AgyQuotaCore"],
            path: "Tests/AgyQuotaCoreTests"
        )
    ]
)
