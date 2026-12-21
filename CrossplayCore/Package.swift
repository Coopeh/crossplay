// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CrossplayCore",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "CrossplayCore", targets: ["CrossplayCore"]),
    ],
    targets: [
        .target(name: "CrossplayCore"),
        .testTarget(name: "CrossplayCoreTests", dependencies: ["CrossplayCore"]),
    ]
)
