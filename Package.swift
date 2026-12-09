// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "SimpleRDP",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "SimpleRDP",
            targets: ["SimpleRDP"]
        )
    ],
    dependencies: [
        .package(name: "RDPKit", path: "../RDPKit")
    ],
    targets: [
        .executableTarget(
            name: "SimpleRDP",
            dependencies: [
                .product(name: "RDPKit", package: "RDPKit"),
                .product(name: "RDPKitAppKit", package: "RDPKit")
            ]
        ),
        .testTarget(
            name: "SimpleRDPTests",
            dependencies: [
                "SimpleRDP",
                .product(name: "RDPKit", package: "RDPKit")
            ]
        )
    ]
)
