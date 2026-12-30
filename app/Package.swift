// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GeminiNekoPet",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "NekoCore", targets: ["NekoCore"]),
        .library(name: "NekoIPC", targets: ["NekoIPC"]),
        .library(name: "NekoAssets", targets: ["NekoAssets"]),
        .executable(name: "GeminiNekoPet", targets: ["GeminiNekoPet"])
    ],
    targets: [
        .target(
            name: "NekoCore",
            path: "Sources/NekoCore"
        ),
        .target(
            name: "NekoIPC",
            dependencies: ["NekoCore"],
            path: "Sources/NekoIPC"
        ),
        .target(
            name: "NekoAssets",
            dependencies: ["NekoCore"],
            path: "Sources/NekoAssets"
        ),
        .executableTarget(
            name: "GeminiNekoPet",
            dependencies: ["NekoCore", "NekoIPC", "NekoAssets"],
            path: "Sources/GeminiNekoPet"
        ),
        .testTarget(
            name: "NekoCoreTests",
            dependencies: ["NekoCore"],
            path: "Tests/NekoCoreTests"
        ),
        .testTarget(
            name: "NekoIPCTests",
            dependencies: ["NekoIPC", "NekoCore"],
            path: "Tests/NekoIPCTests"
        ),
        .testTarget(
            name: "NekoAssetsTests",
            dependencies: ["NekoAssets", "NekoCore"],
            path: "Tests/NekoAssetsTests"
        )
    ]
)
