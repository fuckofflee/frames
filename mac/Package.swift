// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Frames",
    platforms: [.macOS(.v14)],
    dependencies: [
        // JPEG XL encoding, which macOS can read but not write.
        .package(url: "https://github.com/awxkee/jxl-coder-swift", exact: "2.0.1"),
    ],
    targets: [
        .target(name: "FramesCore", dependencies: [.product(name: "JxlCoder", package: "jxl-coder-swift")]),
        .executableTarget(name: "Frames", dependencies: ["FramesCore"]),
        .testTarget(name: "FramesCoreTests", dependencies: ["FramesCore"]),
    ]
)
