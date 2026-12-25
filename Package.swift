// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "WGMulti",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "WGCore", targets: ["WGCore"]),
        .executable(name: "WGMulti", targets: ["WGMulti"]),
    ],
    targets: [
        .target(name: "WGCore", resources: [.process("Resources")]),
        .executableTarget(name: "WGMulti", dependencies: ["WGCore"]),
        .testTarget(name: "WGCoreTests", dependencies: ["WGCore"]),
    ]
)
