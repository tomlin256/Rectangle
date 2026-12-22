/// HelperTests.swift

import Foundation
import MCP
import System
import XCTest
@testable import ZectangleMCP

/// Stands in for the app: answers each connection with what `answer` makes of the request.
private final class StubApp: @unchecked Sendable {
    let path = NSTemporaryDirectory() + "zm-\(UUID().uuidString.prefix(8)).sock"
    private let listener = socket(AF_UNIX, SOCK_STREAM, 0)
    private let lock = NSLock()
    private var received: [Value] = []

    var requests: [Value] { lock.withLock { received } }

    init(answer: @escaping @Sendable (Value) -> String) throws {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(listener, 4) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let listener = listener
        Thread.detachNewThread { [weak self] in
            while case let connection = accept(listener, nil, nil), connection >= 0 {
                let handle = FileHandle(fileDescriptor: connection, closeOnDealloc: true)
                var line = Data()
                while let byte = try? handle.read(upToCount: 1), byte != Data("\n".utf8), !byte.isEmpty { line += byte }
                let request = (try? JSONDecoder().decode(Value.self, from: line)) ?? .null
                self?.record(request)
                try? handle.write(contentsOf: Data(answer(request).utf8))
            }
        }
    }

    private func record(_ request: Value) { lock.withLock { received.append(request) } }

    deinit {
        shutdown(listener, SHUT_RDWR)
        close(listener)
        unlink(path)
    }
}

/// The built helper, started as an assistant starts it.
private final class Helper {
    let client = Client(name: "test", version: "1")
    private let process = Process()
    private let input = Pipe(), output = Pipe()
    /// Gives the exit status once the process has ended. `waitUntilExit` turns the run loop of the thread it
    /// is called on, and an async function has no thread of its own.
    private let exits: AsyncStream<Int32>

    static var executable: URL {
        Bundle(for: HelperTests.self).bundleURL.deletingLastPathComponent().appending(component: "zectangle-mcp")
    }

    init(_ arguments: [String]) async throws {
        let (exits, exit) = AsyncStream.makeStream(of: Int32.self)
        self.exits = exits
        process.terminationHandler = {
            exit.yield($0.terminationStatus)
            exit.finish()
        }
        process.executableURL = Self.executable
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        try await client.connect(transport: StdioTransport(
            input: FileDescriptor(rawValue: output.fileHandleForReading.fileDescriptor),
            output: FileDescriptor(rawValue: input.fileHandleForWriting.fileDescriptor)))
    }

    /// Closes the helper's stdin, as an assistant does when it quits, and returns its exit status.
    func finish() async throws -> Int32? {
        await client.disconnect()
        try input.fileHandleForWriting.close()
        return await exits.first { _ in true }
    }
}

final class HelperTests: XCTestCase {

    /// The Finder is always running, and no app has the other identifier.
    private let running = "com.apple.finder", notRunning = "test.zectangle.nobody"

    private func text(_ result: CallTool.Result) -> String {
        result.content.compactMap(\.textValue).joined()
    }

    /// What the helper answers to a call of list_windows, by way of its process.
    private func answer(_ arguments: [String]) async throws -> CallTool.Result {
        let helper = try await Helper(arguments)
        let result = try await helper.client.callTool(name: "list_windows", arguments: [:])
        let status = try await helper.finish()
        XCTAssertEqual(status, 0)
        return result
    }

    func testTheToolsAreListedWithoutTheApp() async throws {
        let helper = try await Helper(["--bundle-id", notRunning])
        let tools = try await helper.client.listTools().tools
        XCTAssertEqual(tools.map(\.name),
                       ["list_screens", "list_windows", "list_positions", "move_windows", "undo_last_move", "set_snap_mode"])
        for tool in tools {
            XCTAssertEqual(tool.inputSchema.objectValue?["type"], "object", tool.name)
            XCTAssertEqual(tool.annotations.readOnlyHint, tool.name.hasPrefix("list_"), tool.name)
            XCTAssertNotNil(tool.description)
        }
        let status = try await helper.finish()
        XCTAssertEqual(status, 0, "it ends when its input does")
    }

    func testACallIsPassedOnAndItsResultReturned() async throws {
        let app = try StubApp { _ in #"{"version":1,"result":{"moves":[{"window_id":7,"status":"placed"}]}}"# + "\n" }
        let helper = try await Helper(["--bundle-id", notRunning, "--socket", app.path])
        let moves: Value = [["window_id": 7, "frame": ["x": 1.5, "y": -2, "width": 300, "height": 200]]]
        let result = try await helper.client.callTool(name: "move_windows", arguments: ["moves": moves])
        _ = try await helper.finish()
        XCTAssertFalse(result.isError)
        XCTAssertEqual(result.structuredContent, ["moves": [["window_id": 7, "status": "placed"]]])
        XCTAssertEqual(text(result), #"{"moves":[{"status":"placed","window_id":7}]}"#)
        XCTAssertEqual(app.requests, [["version": 1, "tool": "move_windows", "arguments": ["moves": moves]]])
    }

    func testTheAppsErrorReachesTheModel() async throws {
        let app = try StubApp { _ in #"{"version":1,"error":{"code":"unknown_window","message":"There is no window 9."}}"# + "\n" }
        let result = try await answer(["--bundle-id", notRunning, "--socket", app.path])
        XCTAssertTrue(result.isError)
        XCTAssertEqual(text(result), "unknown_window: There is no window 9.")
    }

    func testAnAppThatIsNotRunningAndOneThatIsSwitchedOffAreToldApart() async throws {
        let missing = NSTemporaryDirectory() + "zm-none.sock"
        let closed = try await answer(["--bundle-id", notRunning, "--socket", missing])
        XCTAssertTrue(closed.isError)
        XCTAssertTrue(text(closed).hasPrefix("app_not_running"), text(closed))
        let off = try await answer(["--bundle-id", running, "--socket", missing])
        XCTAssertTrue(off.isError)
        XCTAssertTrue(text(off).hasPrefix("control_off"), text(off))
        XCTAssertTrue(text(off).contains("Allow AI assistants to control windows"))
    }

    func testAnotherVersionAndAnUnreadableAnswerAreReported() async throws {
        for (reply, code) in [(#"{"version":2,"result":{}}"#, "version_mismatch"), ("nonsense", "bad_reply"),
                              ("", "bad_reply"), (#"{"version":1}"#, "bad_reply")] {
            let app = try StubApp { _ in reply }
            let result = try await answer(["--bundle-id", notRunning, "--socket", app.path])
            XCTAssertTrue(result.isError)
            XCTAssertTrue(text(result).hasPrefix(code), "\(reply): \(text(result))")
        }
    }

    func testTheEnclosingAppNamesTheSocket() throws {
        let app = URL(filePath: NSTemporaryDirectory()).appending(component: "zm-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        let helpers = app.appending(path: "Contents/Helpers")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        let helper = helpers.appending(component: "zectangle-mcp")
        XCTAssertNil(AppConnection.enclosingBundleId(of: helper))
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "test.app"], format: .xml, options: 0)
            .write(to: app.appending(path: "Contents/Info.plist"))
        XCTAssertEqual(AppConnection.enclosingBundleId(of: helper), "test.app")
        XCTAssertTrue(AppConnection(bundleId: "test.app").socketPath.hasSuffix("/Library/Application Support/test.app/control.sock"))
    }

    func testWrongArgumentsAndNoAppStopTheProgram() throws {
        for arguments in [["--port", "80"], ["--socket"], []] {
            let process = Process(), errors = Pipe()
            process.executableURL = Helper.executable
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardError = errors
            try process.run()
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 2, "\(arguments)")
            XCTAssertTrue(message.hasPrefix("zectangle-mcp: "), message)
        }
    }
}
