// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Multitouch",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "Multitouch",
            targets: ["Multitouch"]
        )
    ],
    targets: [
        .target(
            name: "Multitouch"
        )
    ]
)
