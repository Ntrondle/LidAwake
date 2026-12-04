// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LidAwake",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "LidAwakeCore", targets: ["LidAwakeCore"]),
        .executable(name: "LidAwake", targets: ["LidAwake"])
    ],
    targets: [
        .target(
            name: "LidAwakeCore",
            path: "Sources/LidAwakeCore"
        ),
        .executableTarget(
            name: "LidAwake",
            dependencies: ["LidAwakeCore"],
            path: "Sources/LidAwake",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "LidAwakeTests",
            dependencies: ["LidAwakeCore"],
            path: "Tests/LidAwakeTests"
        )
    ]
)
