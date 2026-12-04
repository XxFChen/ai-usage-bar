// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "UsageBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "UsageBar", targets: ["UsageBar"]),
        .executable(name: "UsageBarSelfTest", targets: ["UsageBarSelfTest"]),
        .library(name: "UsageBarCore", targets: ["UsageBarCore"])
    ],
    targets: [
        .target(
            name: "UsageBarCore",
            path: "Sources/UsageBarCore"
        ),
        .executableTarget(
            name: "UsageBar",
            dependencies: ["UsageBarCore"],
            path: "Sources/UsageBar"
        ),
        .executableTarget(
            name: "UsageBarSelfTest",
            dependencies: ["UsageBarCore"],
            path: "Sources/UsageBarSelfTest"
        ),
        .testTarget(
            name: "UsageBarCoreTests",
            dependencies: ["UsageBarCore"],
            path: "Tests/UsageBarCoreTests"
        )
    ]
)
