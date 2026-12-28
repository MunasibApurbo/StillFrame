// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SuiteColors",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "SuiteColors", targets: ["SuiteColors"])
    ],
    targets: [
        .target(name: "SuiteColors"),
        .testTarget(
            name: "SuiteColorsTests",
            dependencies: ["SuiteColors"]
        )
    ]
)
