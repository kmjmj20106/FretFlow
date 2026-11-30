// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FretFlow",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "FretFlow", targets: ["FretFlow"]),
        .executable(name: "FretServer", targets: ["FretServer"]),
        .executable(name: "FretCoreChecks", targets: ["FretCoreChecks"])
    ],
    targets: [
        .target(name: "FretCore"),
        .executableTarget(name: "FretServer", dependencies: ["FretCore"]),
        .executableTarget(name: "FretFlow", dependencies: ["FretCore"]),
        .executableTarget(name: "FretCoreChecks", dependencies: ["FretCore"], path: "Tests/FretCoreTests")
    ]
)
