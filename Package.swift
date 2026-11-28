// swift-tools-version: 6.2

import PackageDescription

// Keep in step with the Swift settings of the app and launcher targets in
// App/ACP for Foundation Models.xcodeproj, so every module compiles with the same rules.
let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "fm-acp",
    platforms: [
        .macOS("27.0"),
    ],
    products: [
        .library(name: "ACPWire", targets: ["ACPWire"]),
        .library(name: "FMAgent", targets: ["FMAgent"]),
    ],
    targets: [
        // Pure Foundation: JSON-RPC framing, ACP v1 message types, request routing.
        .target(name: "ACPWire", swiftSettings: swiftSettings),
        // ACP session ↔ LanguageModelSession. The only module that imports FoundationModels.
        .target(name: "FMAgent", dependencies: ["ACPWire"], swiftSettings: swiftSettings),
        .testTarget(
            name: "ACPWireTests",
            dependencies: ["ACPWire"],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftSettings
        ),
        // Deterministic tool plumbing only (paths, caps) — never model output.
        .testTarget(name: "FMAgentTests", dependencies: ["FMAgent"], swiftSettings: swiftSettings),
    ],
    swiftLanguageModes: [.v6]
)
