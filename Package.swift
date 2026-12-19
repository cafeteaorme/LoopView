// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "LoopView",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "LoopViewCore",
            targets: ["LoopViewCore"]
        ),
        .executable(
            name: "LoopView",
            targets: ["LoopView"]
        )
    ],
    targets: [
        .target(
            name: "LoopViewCore",
            path: "Sources/LoopView",
            exclude: ["App"],
            resources: [
                .copy("Resources/Locales")
            ],
            linkerSettings: [
                .linkedLibrary("z")
            ]
        ),
        .executableTarget(
            name: "LoopView",
            dependencies: ["LoopViewCore"],
            path: "Sources/LoopView/App"
        ),
        .testTarget(
            name: "LoopViewTests",
            dependencies: ["LoopViewCore"],
            path: "Tests/LoopViewTests"
        )
    ]
)
