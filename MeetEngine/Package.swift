// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeetEngine",
    platforms: [.iOS(.v17), .macOS(.v15)],
    products: [.library(name: "MeetEngine", targets: ["MeetEngine"])],
    dependencies: [.package(path: "../MeetCore"), .package(path: "../NemotronKit")],
    targets: [
        .target(name: "MeetEngine", dependencies: ["MeetCore", "NemotronKit", "llama"]),
        .binaryTarget(name: "llama", path: "llama.xcframework"),      // runs Gemma; no network code in it
        .executableTarget(name: "tryit", dependencies: ["MeetEngine"]),
        .testTarget(name: "MeetEngineTests", dependencies: ["MeetEngine"]),
    ]
)
