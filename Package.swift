// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BetterComputerUse",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "BCUKit"),
        .executableTarget(name: "bcu", dependencies: ["BCUKit"]),
    ],
    swiftLanguageModes: [.v5]
)
