// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Spickzettel",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Spickzettel",
            path: "Sources/Spickzettel",
            swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")],
            linkerSettings: [.linkedFramework("Carbon")]
        )
    ],
    swiftLanguageModes: [.v5]
)
