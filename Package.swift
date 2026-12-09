// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NetPulseWidget",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "NetPulseWidget", targets: ["NetPulseWidget"])
    ],
    targets: [
        .target(
            name: "CNetMetrics",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "NetPulseWidget",
            dependencies: ["CNetMetrics"]
        )
    ]
)
