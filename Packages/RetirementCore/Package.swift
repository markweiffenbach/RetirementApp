// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RetirementCore",
    defaultLocalization: "de",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "RetirementCore", targets: ["RetirementCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.19")
    ],
    targets: [
        .target(
            name: "RetirementCore",
            dependencies: [.product(name: "ZIPFoundation", package: "ZIPFoundation")]
        ),
        .testTarget(
            name: "RetirementCoreTests",
            dependencies: ["RetirementCore", .product(name: "ZIPFoundation", package: "ZIPFoundation")]
        )
    ]
)
