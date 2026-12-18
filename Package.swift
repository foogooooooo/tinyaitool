// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TinyAITool",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "TinyAITool",
            path: "Sources/TinyAITool",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("WebKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices")
            ]
        )
    ]
)
