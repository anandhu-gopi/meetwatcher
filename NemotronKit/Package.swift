// swift-tools-version: 6.0
import PackageDescription
// Trimmed from FluidAudio (Apache-2.0): only the Nemotron speech and speaker models, with all downloading code removed.
let package = Package(
    name: "NemotronKit", platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "NemotronKit", targets: ["NemotronKit"])],
    targets: [.target(name: "MachTaskSelfWrapper", publicHeadersPath: "include"), .target(name: "NemotronKit", dependencies: ["MachTaskSelfWrapper"], swiftSettings: [.define("Diarizer")]), .executableTarget(name: "score", dependencies: ["NemotronKit"])])
