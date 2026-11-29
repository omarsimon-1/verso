// swift-tools-version: 6.0
import Foundation
import PackageDescription

let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let rustLibDir = "\(packageDir)/../../target/aarch64-apple-darwin/release"

let package = Package(
    name: "VersoMac",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .library(name: "VersoCore", targets: ["VersoCore"]),
        .executable(name: "Verso", targets: ["VersoApp"]),
    ],
    targets: [
        .target(
            name: "CVersoFFI",
            path: "Sources/CVersoFFI",
            publicHeadersPath: "include"
        ),
        .target(
            name: "VersoCore",
            dependencies: ["CVersoFFI"],
            path: "Sources/VersoCore",
            linkerSettings: [
                .unsafeFlags(["-L\(rustLibDir)", "-lverso_ffi"]),
            ]
        ),
        .executableTarget(
            name: "VersoApp",
            dependencies: ["VersoCore"],
            path: "Sources/VersoApp"
        ),
        .executableTarget(
            name: "SeedDemo",
            dependencies: ["VersoCore"],
            path: "Sources/SeedDemo"
        ),
        .testTarget(
            name: "VersoAppTests",
            dependencies: ["VersoApp", "VersoCore"],
            path: "Tests/VersoAppTests"
        ),
        .testTarget(
            name: "VersoCoreTests",
            dependencies: ["VersoCore"],
            path: "Tests/VersoCoreTests"
        ),
    ]
)
