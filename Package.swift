// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StarkLab",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "StarkLab", targets: ["StarkLab"]),
        .library(name: "StarkLabCore", targets: ["StarkLabCore"]),
    ],
    targets: [
        // Pure logic: no SwiftUI or AppKit, so it can be tested headlessly.
        .target(name: "StarkLabCore"),
        // The macOS application.
        .executableTarget(name: "StarkLab", dependencies: ["StarkLabCore"]),
        .testTarget(name: "StarkLabCoreTests", dependencies: ["StarkLabCore"]),
    ]
)
