// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ScreenIntelligence",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ScreenIntelligence", targets: ["ScreenIntelligence"])
    ],
    targets: [
        .executableTarget(
            name: "ScreenIntelligence",
            path: "Sources/ScreenIntelligence",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("Security"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit")
            ]
        )
    ]
)
