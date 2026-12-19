// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OpenRUM",
    platforms: [
        .iOS(.v15),
        .macOS(.v12),
    ],
    products: [
        .library(
            name: "OpenRUM",
            targets: ["OpenRUM"]
        ),
        .library(
            name: "OpenRUMCore",
            targets: ["OpenRUMCore"]
        ),
        .library(
            name: "OpenRUMSwiftUI",
            targets: ["OpenRUMSwiftUI"]
        ),
    ],
    targets: [
        .target(
            name: "OpenRUMCore",
            dependencies: [],
            linkerSettings: [
                .linkedLibrary("z")
            ]
        ),
        .target(
            name: "OpenRUM",
            dependencies: ["OpenRUMCore"],
            resources: [
                .process("Resources/PrivacyInfo.xcprivacy")
            ]
        ),
        .target(
            name: "OpenRUMSwiftUI",
            dependencies: ["OpenRUM"]
        ),
        .testTarget(
            name: "OpenRUMCoreTests",
            dependencies: ["OpenRUMCore"]
        ),
        .testTarget(
            name: "OpenRUMTests",
            dependencies: ["OpenRUM", "OpenRUMCore"]
        ),
    ]
)
