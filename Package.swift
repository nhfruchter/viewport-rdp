// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Viewport",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "Viewport",
            targets: ["Viewport"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/steelbrain/RDPKit.git", branch: "main")
    ],
    targets: [
        .executableTarget(
            name: "Viewport",
            dependencies: [
                .product(name: "RDPKit", package: "RDPKit"),
                .product(name: "RDPKitAppKit", package: "RDPKit")
            ]
        ),
        .testTarget(
            name: "ViewportTests",
            dependencies: [
                "Viewport",
                .product(name: "RDPKit", package: "RDPKit")
            ]
        )
    ]
)
