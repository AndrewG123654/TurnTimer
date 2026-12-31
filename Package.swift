// swift-tools-version:6.0
import PackageDescription
let package = Package(
    name: "TurnTimer",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "TurnUI", targets: ["TurnCore", "TurnUI"])],
    targets: [
        .target(name: "TurnCore"),
        .target(name: "TurnUI", dependencies: ["TurnCore"]),
        .executableTarget(name: "TurnTimerApp", dependencies: ["TurnUI"]),
        .executableTarget(name: "turnsim", dependencies: ["TurnUI"]),
    ],
    swiftLanguageModes: [.v5]
)
