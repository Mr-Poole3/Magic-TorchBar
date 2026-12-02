// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MagicTorchBar",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "MagicTorchBar", targets: ["MagicTorchBar"])
    ],
    targets: [
        .target(
            name: "CTouchBarBridge",
            path: "Sources/CTouchBarBridge",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "MagicTorchBar",
            dependencies: ["CTouchBarBridge"],
            path: "Sources/MagicTorchBar"
        )
    ]
)
