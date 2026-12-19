// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeetCore",
    platforms: [.iOS(.v17), .macOS(.v15)],
    products: [.library(name: "MeetCore", targets: ["MeetCore"])],
    targets: [
        .target(name: "MeetCore", resources: [.copy("Sample")]),
        .testTarget(name: "MeetCoreTests", dependencies: ["MeetCore"]),
    ]
)
