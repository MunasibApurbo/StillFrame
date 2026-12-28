// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Stillframe",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Stillframe", targets: ["Stillframe"])],
    dependencies: [
        .package(path: "Packages/MunasibSuiteUI")
    ],
    targets: [
        .executableTarget(
            name: "Stillframe",
            dependencies: ["MunasibSuiteUI"],
            resources: [.process("Assets")]
        ),
        .testTarget(name: "StillframeTests", dependencies: ["Stillframe"])
    ]
)
