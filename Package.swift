// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "LooooooPictures",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "LooooooPicturesCore",
            targets: ["LooooooPicturesCore"]
        ),
        .executable(
            name: "LooooooPictures",
            targets: ["LooooooPictures"]
        )
    ],
    targets: [
        .target(
            name: "LooooooPicturesCore",
            path: "Sources/LooooooPictures",
            exclude: ["App"],
            resources: [
                .copy("Resources/Locales")
            ],
            linkerSettings: [
                .linkedLibrary("z")
            ]
        ),
        .executableTarget(
            name: "LooooooPictures",
            dependencies: ["LooooooPicturesCore"],
            path: "Sources/LooooooPictures/App"
        ),
        .testTarget(
            name: "LooooooPicturesTests",
            dependencies: ["LooooooPicturesCore"],
            path: "Tests/LooooooPicturesTests"
        )
    ]
)
