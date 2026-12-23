// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "CrispShot",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "CrispShotCore", targets: ["CrispShotCore"]),
        .executable(name: "CrispShot", targets: ["CrispShot"])
    ],
    targets: [
        .target(
            name: "CrispShotCore",
            path: "Sources/CrispShotCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Carbon"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "CrispShot",
            dependencies: ["CrispShotCore"],
            path: "Sources/CrispShot"
        ),
        .executableTarget(
            name: "CrispShotVerify",
            dependencies: ["CrispShotCore"],
            path: "Sources/CrispShotVerify"
        )
    ]
)
