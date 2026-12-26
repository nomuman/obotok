// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ObotokLogic",
    platforms: [.iOS("18.0"), .macOS(.v13)],
    targets: [
        .target(name: "ObotokLogic", path: "Core/Logic"),
        .testTarget(name: "ObotokLogicTests", dependencies: ["ObotokLogic"], path: "CoreTests")
    ]
)
