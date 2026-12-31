// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "FreeUse",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "FreeUse", swiftSettings: [.swiftLanguageMode(.v5), .defaultIsolation(MainActor.self)]),
        .testTarget(name: "FreeUseTests", dependencies: ["FreeUse"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
