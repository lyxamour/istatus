// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "KeepAwake",
    platforms: [.macOS(.v13)],
    products: [.library(name: "KeepAwake", targets: ["KeepAwake"])],
    targets: [
        .target(name: "KeepAwake"),
        .testTarget(name: "KeepAwakeTests", dependencies: ["KeepAwake"]),
    ]
)
