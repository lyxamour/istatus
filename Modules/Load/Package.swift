// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Load",
    platforms: [.macOS(.v13)],
    products: [.library(name: "Load", targets: ["Load"])],
    dependencies: [.package(path: "../../IstatusCore")],
    targets: [
        .target(name: "Load", dependencies: ["IstatusCore"]),
        .testTarget(name: "LoadTests", dependencies: ["Load"]),
    ]
)
