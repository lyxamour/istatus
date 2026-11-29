// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Probe",
    platforms: [.macOS(.v13)],
    products: [.library(name: "Probe", targets: ["Probe"])],
    dependencies: [.package(path: "../../IstatusCore")],
    targets: [
        .target(name: "Probe", dependencies: ["IstatusCore"]),
        .testTarget(name: "ProbeTests", dependencies: ["Probe", "IstatusCore"]),
    ]
)
