// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "AutoMatte",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AutoMatteCore", targets: ["AutoMatteCore"]),
        .executable(name: "automatte", targets: ["automatte"]),
        // The window app. Its binary is AutoMatteApp so it does not collide with `automatte` on a
        // case-insensitive disk; Scripts/build-app.sh wraps it into AutoMatte.app.
        .executable(name: "AutoMatteApp", targets: ["AutoMatteApp"]),
    ],
    targets: [
        .target(name: "AutoMatteCore"),
        .executableTarget(name: "automatte", dependencies: ["AutoMatteCore"]),
        .executableTarget(name: "AutoMatteApp", dependencies: ["AutoMatteCore"]),
        .testTarget(name: "AutoMatteCoreTests", dependencies: ["AutoMatteCore"]),
        // The window app's own behaviour (chamber charge, dry-fire click, touch-up, rendering), through the executable target.
        .testTarget(name: "AutoMatteAppTests", dependencies: ["AutoMatteApp"]),
    ]
)
