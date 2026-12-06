// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TodoIsland",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .target(
            name: "TodoIslandCore",
            path: "Sources/TodoIslandCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "TodoIsland",
            dependencies: ["TodoIslandCore", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/TodoIsland",
            swiftSettings: [.swiftLanguageMode(.v5)],
            // build.sh embeds Sparkle.framework in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(
            name: "TodoIslandCoreTests",
            dependencies: ["TodoIslandCore"],
            path: "Tests/TodoIslandCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
