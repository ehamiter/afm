// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "afm",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "afm",
            path: "Sources/afm",
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .unsafeFlags(["-import-objc-header", "Sources/afm/readline_bridge.h"], .when(platforms: [.macOS]))
            ],
            linkerSettings: [
                .linkedLibrary("edit", .when(platforms: [.macOS]))
            ]
        ),
        .testTarget(
            name: "afmTests",
            dependencies: ["afm"],
            path: "Tests/afmTests"
        )
    ]
)
