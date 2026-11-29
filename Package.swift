// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "me_mo_raze",
    defaultLocalization: "ru",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "MeMoRazeCore", targets: ["MeMoRazeCore"]),
        .executable(name: "me_mo_raze", targets: ["me_mo_raze"])
    ],
    targets: [
        .target(
            name: "CMacMemory",
            path: "Sources/CMacMemory",
            publicHeadersPath: "include"
        ),
        .target(
            name: "MeMoRazeCore",
            dependencies: ["CMacMemory"],
            path: "Sources/MeMoRazeCore"
        ),
        .executableTarget(
            name: "me_mo_raze",
            dependencies: ["MeMoRazeCore"],
            path: "Sources/MeMoRazeApp",
            linkerSettings: [
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
                .linkedFramework("SwiftUI", .when(platforms: [.macOS])),
                .linkedFramework("UserNotifications", .when(platforms: [.macOS])),
                .linkedFramework("ServiceManagement", .when(platforms: [.macOS]))
            ]
        ),
        .testTarget(
            name: "MeMoRazeCoreTests",
            dependencies: ["MeMoRazeCore"],
            path: "Tests/MeMoRazeCoreTests"
        )
    ]
)
