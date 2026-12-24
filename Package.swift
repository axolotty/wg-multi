// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "WGMulti",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "WGCore", targets: ["WGCore"]),
        .executable(name: "WGMulti", targets: ["WGMulti"]),
    ],
    targets: [
        .target(name: "WGCore"),
        .executableTarget(name: "WGMulti", dependencies: ["WGCore"]),
        .testTarget(name: "WGCoreTests", dependencies: ["WGCore"]),
    ]
)
