// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PadFlow",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CMultitouch"),
        .target(
            name: "PadFlowCore",
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        ),
        .executableTarget(
            name: "PadFlow",
            dependencies: ["CMultitouch", "PadFlowCore"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        ),
        .testTarget(
            name: "PadFlowTests",
            dependencies: ["PadFlowCore"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        )
    ]
)
