// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CPU",
    platforms: [.macOS(.v13)],
    products: [.library(name: "CPU", targets: ["CPU"])],
    dependencies: [.package(path: "../../IstatusCore")],
    targets: [
        .target(name: "CPU", dependencies: ["IstatusCore"]),
        .testTarget(name: "CPUTests", dependencies: ["CPU"]),
    ]
)
