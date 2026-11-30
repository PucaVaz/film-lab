// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VelariumCore",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "VelariumCore", targets: ["VelariumCore"]),
    ],
    targets: [
        .target(
            name: "VelariumCore",
            // Xcode compiles every .metal file in here into default.metallib inside Bundle.module.
            resources: [.process("Shaders")]
        ),
        .testTarget(name: "VelariumCoreTests", dependencies: ["VelariumCore"]),
    ],
    swiftLanguageModes: [.v5]
)
