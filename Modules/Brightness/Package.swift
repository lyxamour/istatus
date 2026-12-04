// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Brightness",
    platforms: [.macOS(.v13)],
    products: [.library(name: "Brightness", targets: ["Brightness"])],
    targets: [
        .target(name: "Brightness"),
        .testTarget(name: "BrightnessTests", dependencies: ["Brightness"]),
    ]
)
