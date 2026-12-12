// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "AutoMatte",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AutoMatteCore", targets: ["AutoMatteCore"]),
        .executable(name: "automatte", targets: ["automatte"]),
    ],
    targets: [
        .target(name: "AutoMatteCore"),
        .executableTarget(name: "automatte", dependencies: ["AutoMatteCore"]),
        .testTarget(name: "AutoMatteCoreTests", dependencies: ["AutoMatteCore"]),
    ]
)
