// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DeDupeCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DeDupeCore", targets: ["DeDupeCore"])
    ],
    targets: [
        .target(name: "DeDupeCore"),
        .testTarget(name: "DeDupeCoreTests", dependencies: ["DeDupeCore"]),
    ]
)
