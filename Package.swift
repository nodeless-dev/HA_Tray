// swift-tools-version: 6.1

import Foundation
import PackageDescription

let buildsWithSparkle = ProcessInfo.processInfo.environment["HA_TRAY_ENABLE_SPARKLE"] == "1"
let trayDependencies: [Target.Dependency] = ["HomeAssistantCore"] + (buildsWithSparkle
    ? [.product(name: "Sparkle", package: "Sparkle")]
    : [])

let package = Package(
    name: "HomeAssistantTray",
    defaultLocalization: "fr",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "HomeAssistantTray", targets: ["HomeAssistantTray"])
    ],
    dependencies: buildsWithSparkle
        ? [.package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.11.0")]
        : [],
    targets: [
        .target(
            name: "HomeAssistantCore",
            linkerSettings: [
                .linkedFramework("Network"),
                .linkedFramework("Security")
            ]
        ),
        .executableTarget(
            name: "HomeAssistantTray",
            dependencies: trayDependencies,
            resources: [
                .process("Resources")
            ],
            swiftSettings: buildsWithSparkle ? [.define("HA_TRAY_SPARKLE")] : [],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "HomeAssistantCoreTests",
            dependencies: ["HomeAssistantCore"]
        )
    ]
)
