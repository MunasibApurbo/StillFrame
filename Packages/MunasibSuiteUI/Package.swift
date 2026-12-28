// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MunasibSuiteUI",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "MunasibSuiteUI", targets: ["MunasibSuiteUI"])
    ],
    targets: [
        .target(name: "MunasibSuiteUI"),
        .testTarget(
            name: "MunasibSuiteUITests",
            dependencies: ["MunasibSuiteUI"]
        )
    ]
)
