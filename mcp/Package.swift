// swift-tools-version:6.2
// The helper that lets an AI assistant control Zectangle: an MCP server over stdio that passes each call
// to the running app. tools/own_build.py builds it and puts it into Zectangle.app.

import PackageDescription

let package = Package(
    name: "zectangle-mcp",
    // The MCP SDK needs macOS 15; the app itself runs on 14.
    platforms: [.macOS("15.0")],
    products: [.executable(name: "zectangle-mcp", targets: ["zectangle-mcp"])],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk", exact: "1.0.0")
    ],
    targets: [
        .target(name: "ZectangleMCP", dependencies: [.product(name: "MCP", package: "swift-sdk")]),
        .executableTarget(name: "zectangle-mcp", dependencies: ["ZectangleMCP"]),
        .testTarget(name: "ZectangleMCPTests",
                    dependencies: ["ZectangleMCP", "zectangle-mcp", .product(name: "MCP", package: "swift-sdk")]),
    ]
)
