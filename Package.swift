// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PadFlow",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CMultitouch"),
        .executableTarget(
            name: "PadFlow",
            dependencies: ["CMultitouch"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        )
    ]
)
