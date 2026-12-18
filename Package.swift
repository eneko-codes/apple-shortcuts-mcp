// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "apple-shortcuts-mcp",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "ShortcutsMCPCore"),
        .executableTarget(
            name: "apple-shortcuts-mcp",
            dependencies: ["ShortcutsMCPCore"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(
            name: "ShortcutsMCPCoreTests", dependencies: ["ShortcutsMCPCore"]),
    ]
)
