// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DeepalKit",
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [
        .library(name: "DeepalKit", targets: ["DeepalKit"]),
    ],
    targets: [
        .target(name: "DeepalKit"),
        .testTarget(name: "DeepalKitTests", dependencies: ["DeepalKit"]),
    ]
)
