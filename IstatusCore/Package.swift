// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "IstatusCore",
    products: [.library(name: "IstatusCore", targets: ["IstatusCore"])],
    targets: [
        .target(name: "IstatusCore", resources: [.process("Resources")]),
        .testTarget(name: "IstatusCoreTests", dependencies: ["IstatusCore"]),
    ]
)
