// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Arlanda",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Arlanda", targets: ["ArlandaApp"]),
        // Not "arlanda": it would overwrite "Arlanda" on case-insensitive filesystems.
        .executable(name: "arlanda-cli", targets: ["ArlandaCLI"]),
        .library(name: "ArlandaIPC", targets: ["ArlandaIPC"])
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.2.0")
    ],
    targets: [
        .target(
            name: "ArlandaIPC",
            path: "Sources/ArlandaIPC"
        ),
        .executableTarget(
            name: "ArlandaApp",
            dependencies: [
                "ArlandaIPC",
                .product(name: "SwiftTerm", package: "SwiftTerm")
            ],
            path: "Sources/ArlandaApp"
        ),
        .executableTarget(
            name: "ArlandaCLI",
            dependencies: ["ArlandaIPC"],
            path: "Sources/ArlandaCLI"
        ),
        .testTarget(
            name: "ArlandaTests",
            dependencies: ["ArlandaIPC"],
            path: "Tests/ArlandaTests"
        )
    ]
)
