// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sweep",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "SweepCore", targets: ["SweepCore"]),
        .executable(name: "sweepctl", targets: ["sweepctl"]),
    ],
    targets: [
        .target(
            name: "SweepCore",
            resources: [.copy("Resources/Rules")]
        ),
        .executableTarget(
            name: "sweepctl",
            dependencies: ["SweepCore"]
        ),
        .target(
            name: "SweepUI",
            dependencies: ["SweepCore"],
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "SweepApp",
            dependencies: ["SweepUI"]
        ),
        .testTarget(
            name: "SweepCoreTests",
            dependencies: ["SweepCore"]
        ),
        .testTarget(
            name: "SweepUITests",
            dependencies: ["SweepUI", "SweepCore"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
