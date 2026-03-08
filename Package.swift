// swift-tools-version: 6.2.4
import PackageDescription

let package = Package(
    name: "afm",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "afm",
            path: "Sources/afm",
            swiftSettings: [
                .unsafeFlags(["-import-objc-header", "Sources/afm/readline_bridge.h"])
            ],
            linkerSettings: [
                .linkedLibrary("edit")
            ]
        ),
        .testTarget(
            name: "afmTests",
            dependencies: ["afm"],
            path: "Tests/afmTests"
        )
    ]
)
