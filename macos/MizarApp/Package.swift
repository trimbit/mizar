// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MizarApp",
    platforms: [
        .macOS(.v15)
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
                .linkedFramework("Network"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "Mizar",
            dependencies: ["MizarCore"],
            path: "Sources/Mizar",
            linkerSettings: [
                .linkedFramework("WebKit"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "MizarCoreTests",
            dependencies: ["MizarCore"],
            path: "Tests/MizarCoreTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
