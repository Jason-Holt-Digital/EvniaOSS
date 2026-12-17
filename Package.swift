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
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"),
    ],
    targets: [
        .target(name: "CDisplay"),
        .target(name: "EvniaKit", dependencies: ["CDisplay"]),
        .executableTarget(name: "Diagnostic", dependencies: ["EvniaKit", "CDisplay"]),
        .executableTarget(name: "EvniaApp",
                          dependencies: ["EvniaKit", .product(name: "Sparkle", package: "sparkle")],
                          swiftSettings: [.defaultIsolation(MainActor.self)],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(name: "EvniaKitTests", dependencies: ["EvniaKit"]),
        .testTarget(name: "EvniaAppTests", dependencies: ["EvniaApp", "EvniaKit", "CDisplay"]),
    ]
)
