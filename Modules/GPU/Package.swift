// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "GPU",
    platforms: [.macOS(.v13)],
    products: [.library(name: "GPU", targets: ["GPU"])],
    dependencies: [.package(path: "../../IstatusCore")],
    targets: [
        .target(name: "GPU", dependencies: ["IstatusCore"]),
        .testTarget(name: "GPUTests", dependencies: ["GPU"]),
    ]
)
