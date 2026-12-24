// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TinyAITool",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "TinyAITool",
            path: "Sources/TinyAITool",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "TinyAIToolTests",
            dependencies: ["TinyAITool"],
            path: "Tests/TinyAIToolTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
