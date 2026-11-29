// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Disk",
    platforms: [.macOS(.v13)],
    products: [.library(name: "Disk", targets: ["Disk"])],
    dependencies: [.package(path: "../../IstatusCore")],
    targets: [
        .target(name: "Disk", dependencies: ["IstatusCore"]),
        .testTarget(name: "DiskTests", dependencies: ["Disk"]),
    ]
)
