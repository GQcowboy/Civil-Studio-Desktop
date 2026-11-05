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
        // laz-perf (Apache-2.0): LAZ point compression used by the LAS/COPC reader and writer.
        .target(
            name: "LazPerf",
            path: "Sources/LazPerf",
            exclude: ["LICENSE"],
            publicHeadersPath: "include",
            cxxSettings: [.headerSearchPath(".")]
        ),
        .target(name: "CivilCore", dependencies: ["LazPerf"], path: "Sources/CivilCore"),
        .executableTarget(name: "CivilStudioCLI", dependencies: ["CivilCore"], path: "Sources/CivilStudioCLI"),
        .testTarget(name: "CivilCoreTests", dependencies: ["CivilCore"], path: "Tests/CivilCoreTests"),
    ],
    cxxLanguageStandard: .cxx17
)
