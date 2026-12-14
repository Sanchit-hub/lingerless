// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Lingerless",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LingerlessCore", targets: ["LingerlessCore"]),
        .executable(name: "lingerless", targets: ["lingerless"]),
        .executable(name: "LingerlessApp", targets: ["LingerlessApp"]),
    ],
    targets: [
        .target(name: "LingerlessCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "lingerless", dependencies: ["LingerlessCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "LingerlessApp", dependencies: ["LingerlessCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "LingerlessCoreTests", dependencies: ["LingerlessCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
