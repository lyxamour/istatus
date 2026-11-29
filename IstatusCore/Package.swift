// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "IstatusCore",
    products: [.library(name: "IstatusCore", targets: ["IstatusCore"])],
    targets: [
        .target(name: "IstatusCore"),
        .testTarget(name: "IstatusCoreTests", dependencies: ["IstatusCore"]),
    ]
)
