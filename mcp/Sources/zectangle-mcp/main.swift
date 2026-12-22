/// main.swift

import Foundation
import MCP
import ZectangleMCP

// An assistant starts this program and speaks MCP with it over stdin and stdout; nothing else may be
// written to stdout. It ends when stdin closes.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("zectangle-mcp: \(message)\n".utf8))
    exit(2)
}

var options: [String: String] = [:]
var remaining = CommandLine.arguments.dropFirst()
while let option = remaining.popFirst() {
    guard ["--bundle-id", "--socket"].contains(option), let value = remaining.popFirst() else {
        fail("usage: zectangle-mcp [--bundle-id <id>] [--socket <path>]")
    }
    options[option] = value
}

let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
guard let bundleId = options["--bundle-id"] ?? AppConnection.enclosingBundleId(of: executable) else {
    fail("this program is not inside Zectangle.app: name the app with --bundle-id")
}

let server = await HelperServer.make(connection: AppConnection(bundleId: bundleId, socketPath: options["--socket"]),
                                     version: "\(AppConnection.version)")
do {
    try await server.start(transport: StdioTransport())
    try await server.waitUntilFinished()
} catch {
    fail("\(error)")
}
