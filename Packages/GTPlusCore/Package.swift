// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GTPlusCore",
    platforms: [
        .iOS("27.0"),
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "GTPlusCore",
            targets: ["GTPlusCore"]
        )
    ],
    targets: [
        .target(
            name: "GTPlusCore"
        ),
        .testTarget(
            name: "GTPlusCoreTests",
            dependencies: ["GTPlusCore"]
        )
    ]
)
