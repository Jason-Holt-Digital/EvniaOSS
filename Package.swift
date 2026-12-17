// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "EvniaKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "EvniaKit", targets: ["EvniaKit"]),
        .executable(name: "evnia", targets: ["Diagnostic"]),
        .executable(name: "EvniaMenu", targets: ["EvniaApp"]),
    ],
    targets: [
        .target(name: "CDisplay"),
        .target(name: "EvniaKit", dependencies: ["CDisplay"]),
        .executableTarget(name: "Diagnostic", dependencies: ["EvniaKit", "CDisplay"]),
        .executableTarget(name: "EvniaApp", dependencies: ["EvniaKit"],
                          swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "EvniaKitTests", dependencies: ["EvniaKit"]),
        .testTarget(name: "EvniaAppTests", dependencies: ["EvniaApp", "EvniaKit", "CDisplay"]),
    ]
)
