// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PhotoCollage",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "photos", targets: ["PhotosTool"]),
        .executable(name: "compose-collage", targets: ["ComposeCollage"]),
        .executable(name: "compose-reel", targets: ["ComposeReel"]),
    ],
    targets: [
        .target(name: "CollageCore"),
        .executableTarget(name: "PhotosTool", dependencies: ["CollageCore"]),
        .executableTarget(name: "ComposeCollage", dependencies: ["CollageCore"]),
        .executableTarget(name: "ComposeReel", dependencies: ["CollageCore"]),
        .testTarget(name: "CollageCoreTests", dependencies: ["CollageCore"]),
    ]
)
