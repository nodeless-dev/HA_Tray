// swift-tools-version: 6.1

import PackageDescription

let package = Package(
    name: "HomeAssistantTray",
    defaultLocalization: "fr",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "HomeAssistantTray", targets: ["HomeAssistantTray"])
    ],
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
            dependencies: ["HomeAssistantCore"],
            resources: [
                .process("Resources")
            ],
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
