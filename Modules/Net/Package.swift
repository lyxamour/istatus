// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Net",
    platforms: [.macOS(.v13)],
    products: [.library(name: "Net", targets: ["Net"])],
    dependencies: [.package(path: "../../IstatusCore")],
    targets: [
        .target(name: "Net", dependencies: ["IstatusCore"]),
        .testTarget(name: "NetTests", dependencies: ["Net"]),
    ]
)
