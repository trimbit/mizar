// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MizarApp",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MizarCore", targets: ["MizarCore"]),
        .executable(name: "Mizar", targets: ["Mizar"])
    ],
    targets: [
        .target(
            name: "MizarCore",
            path: "Sources/MizarCore",
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreImage"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "Mizar",
            dependencies: ["MizarCore"],
            path: "Sources/Mizar",
            linkerSettings: [
                .linkedFramework("WebKit")
            ]
        ),
        .testTarget(
            name: "MizarCoreTests",
            dependencies: ["MizarCore"],
            path: "Tests/MizarCoreTests"
        )
    ]
)
