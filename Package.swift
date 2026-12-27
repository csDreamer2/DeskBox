// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DeskBox",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "DeskBox", targets: ["DeskBox"])
    ],
    targets: [
        .target(name: "DeskBoxCore"),
        .executableTarget(name: "DeskBox", dependencies: ["DeskBoxCore"]),
        .testTarget(name: "DeskBoxCoreTests", dependencies: ["DeskBoxCore"])
    ]
)
