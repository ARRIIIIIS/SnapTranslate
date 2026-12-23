// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SnapTranslate",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SnapTranslate", targets: ["SnapTranslate"])
    ],
    targets: [
        .executableTarget(
            name: "SnapTranslate",
            path: "Sources/SnapTranslate",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("Vision"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("QuartzCore")
            ]
        )
    ]
)
