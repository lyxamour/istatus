// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RAM",
    platforms: [.macOS(.v13)],
    products: [.library(name: "RAM", targets: ["RAM"])],
    dependencies: [.package(path: "../../IstatusCore")],
    targets: [
        .target(name: "RAM", dependencies: ["IstatusCore"]),
        .testTarget(name: "RAMTests", dependencies: ["RAM"]),
    ]
)
