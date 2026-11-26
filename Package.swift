// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ScrollMode",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "ScrollModeCore",
            targets: ["ScrollModeCore"]
        ),
        .executable(
            name: "ScrollMode",
            targets: ["ScrollMode"]
        )
    ],
    targets: [
        .target(
            name: "ScrollModeCore",
            dependencies: [],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "ScrollMode",
            dependencies: ["ScrollModeCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("ApplicationServices")
            ]
        ),
        .testTarget(
            name: "ScrollModeTests",
            dependencies: ["ScrollModeCore"]
        )
    ]
)
