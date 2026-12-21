// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "NetScope",
    platforms: [
        .iOS(.v15),
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "NetScope",
            targets: ["NetScope"]
        )
    ],
    targets: [
        .target(
            name: "NetScope",
            path: "Sources/NetScope",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "NetScopeTests",
            dependencies: ["NetScope"],
            path: "Tests/NetScopeTests"
        )
    ]
)
