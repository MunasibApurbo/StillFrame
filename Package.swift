// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "StillFrame",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "StillFrame", targets: ["StillFrame"])],
    dependencies: [.package(path: "SuiteColors")],
    targets: [
        .executableTarget(name: "StillFrame", dependencies: ["SuiteColors"], path: "Sources", resources: [.process("Assets")]),
        .testTarget(name: "StillFrameTests", dependencies: ["StillFrame"], path: "Tests")
    ]
)
