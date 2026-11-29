// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DeckMixCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v13),
    ],
    products: [
        .library(name: "DeckMixCore", targets: ["DeckMixCore"]),
    ],
    targets: [
        .target(name: "DeckMixCore"),
        .testTarget(name: "DeckMixCoreTests", dependencies: ["DeckMixCore"]),
    ]
)
