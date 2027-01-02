// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HHTCore",
    platforms: [.iOS(.v17), .macOS(.v14), .watchOS(.v10)],
    products: [
        .library(name: "HHTCore", targets: ["HHTCore"]),
        // What the iPhone and Apple Watch apps say to each other (issue #98). The watch app links only this, so it has
        // no database, inference or location code to run.
        .library(name: "WatchLink", targets: ["WatchLink"]),
        .executable(name: "hht-calibrate", targets: ["hht-calibrate"]),
    ],
    targets: [
        .target(name: "HHTCore"),
        .target(name: "WatchLink"),
        .executableTarget(name: "hht-calibrate", dependencies: ["HHTCore"]),
        .testTarget(name: "HHTCoreTests", dependencies: ["HHTCore", "WatchLink"]),
    ]
)
