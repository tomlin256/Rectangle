/// HelperServer.swift

import Dispatch
import Foundation
import MCP

public enum HelperServer {
    /// An MCP server whose tools are answered by the app at `connection`.
    public static func make(connection: AppConnection, version: String) async -> Server {
        let server = Server(info: Implementation(name: "zectangle", version: version, title: "Zectangle"),
                            instructions: Tools.instructions)
        for tool in Tools.all {
            await server.addTool(tool) { arguments, _ in
                await result(of: tool.name, arguments: arguments, connection: connection)
            }
        }
        return server
    }

    /// The app's result as JSON text and as structured content, or its error as a tool error, which the
    /// model reads.
    static func result(of tool: String, arguments: [String: Value], connection: AppConnection) async -> CallTool.Result {
        let answer: Result<Value, AppError> = await withCheckedContinuation { continuation in
            // Off Swift's own threads: the call blocks until the app answers.
            DispatchQueue.global().async {
                continuation.resume(returning: Result { () throws(AppError) in try connection.call(tool, arguments: arguments) })
            }
        }
        switch answer {
        case .success(let value):
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let text = (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            return CallTool.Result(content: [.text(text)], structuredContent: value)
        case .failure(let error):
            return CallTool.Result(content: [.text("\(error.code): \(error.message)")], isError: true)
        }
    }
}
