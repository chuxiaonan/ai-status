// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AIStatusKit",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "AIStatusKit",
            targets: ["AIStatusKit"]
        ),
        .executable(
            name: "AIStatusAppRunner",
            targets: ["AIStatusAppRunner"]
        )
    ],
    targets: [
        .target(
            name: "AIStatusKit",
            path: "Sources/AIStatusKit",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "AIStatusAppRunner",
            dependencies: ["AIStatusKit"],
            path: "Sources/AIStatusAppRunner",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "AIStatusKitTests",
            dependencies: ["AIStatusKit"],
            path: "Tests/AIStatusKitTests",
            resources: [
                .copy("Fixtures")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
