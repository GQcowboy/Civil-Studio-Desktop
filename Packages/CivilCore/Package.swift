// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CivilCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CivilCore", targets: ["CivilCore"]),
        .executable(name: "civilstudio", targets: ["CivilStudioCLI"]),
    ],
    targets: [
        .target(name: "CivilCore", path: "Sources/CivilCore"),
        .executableTarget(name: "CivilStudioCLI", dependencies: ["CivilCore"], path: "Sources/CivilStudioCLI"),
        .testTarget(name: "CivilCoreTests", dependencies: ["CivilCore"], path: "Tests/CivilCoreTests"),
    ]
)
